#!/usr/bin/env bash
# Checks the files in release/ and publishes them as one version.
# Stops without publishing if a file is missing, changed or not signed for 1ON.
set -euo pipefail
cd "$(dirname "$0")/../release" 2>/dev/null || { echo "No release folder, nothing to publish."; exit 0; }
stop() { echo "::error::$1"; exit 1; }

for f in 1ON-Setup.exe THIRD-PARTY-NOTICES.txt SHA256SUMS update.json; do
  [ -f "$f" ] || stop "$f is missing. Nothing was published."
done
# An older, unrelated app installs any file with this exact name.
[ ! -e 1ON.exe ] || stop "The program file must not be called 1ON.exe. Nothing was published."

# The signature is the one that installed copies check before they update.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
python3 -I - update.json "$tmp" <<'PY' || stop "update.json can't be read. Nothing was published."
import json, pathlib, re, sys
envelope = json.load(open(sys.argv[1]))
m = json.loads(envelope["manifest"])
out = pathlib.Path(sys.argv[2])
assert m["app"] == "1ON" and re.fullmatch(r"\d+\.\d+\.\d+", m["version"]) and re.fullmatch(r"[0-9a-f]{64}", m["sha256"])
(out / "signed").write_bytes(b"1ON update v1\n" + envelope["manifest"].encode())
(out / "signature").write_bytes(bytes.fromhex(envelope["signature"]))
(out / "key.der").write_bytes(bytes.fromhex(
    "302a300506032b6570032100" "76957eb1d10ea11e126b7a10b6e3cde1cee88bcb76aa1a917c0d0ec041164873"))
(out / "version").write_text(m["version"])
(out / "sha256").write_text(m["sha256"])
(out / "notes").write_text(m.get("notes", "") + "\n\nEarly preview, not signed with a Windows certificate. To install, download 1ON-Setup.exe.\n")
PY
openssl pkeyutl -verify -rawin -pubin -keyform DER -inkey "$tmp/key.der" -in "$tmp/signed" -sigfile "$tmp/signature" >/dev/null 2>&1 \
  || stop "update.json isn't signed for 1ON. Nothing was published."
version=$(cat "$tmp/version")
tag="v$version"

sha256sum --strict --quiet -c SHA256SUMS || stop "A file doesn't match SHA256SUMS. Nothing was published."
grep -q ' [ *]\?1ON-Setup\.exe$' SHA256SUMS || stop "SHA256SUMS doesn't list the installer. Nothing was published."
program=$(sha256sum -- *.exe | grep "^$(cat "$tmp/sha256") " || true)
[ -n "$program" ] || stop "No program file matches update.json. Nothing was published."

# Ask GitHub for the whole list, so a failed question is never taken for "not out yet".
tags=$(git ls-remote --tags origin) || stop "Couldn't read the published versions. Nothing was published."
if grep -q "refs/tags/$tag\$" <<<"$tags"; then
  echo "::notice::$tag is already out, so nothing was changed."
  exit 0
fi

gh release create "$tag" --repo "$GITHUB_REPOSITORY" --target "$GITHUB_SHA" --title "1ON $version" --notes-file "$tmp/notes" --latest -- *
echo "1ON $version is published."
