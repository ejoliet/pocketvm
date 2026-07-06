#!/usr/bin/env bash
# Fetch the Buildroot Linux guest image used by v86's own test suite.
# ~7 MB, boots to a serial shell in seconds. Run once after clone.
set -euo pipefail

cd "$(dirname "$0")"
mkdir -p images

IMG="images/buildroot-bzimage68.bin"
URL="https://i.copy.sh/buildroot-bzimage68.bin"

if [[ -f "$IMG" ]]; then
  echo "already present: $IMG"
  exit 0
fi

echo "downloading $URL ..."
curl --compressed -fL -o "$IMG" "$URL"
echo "done: $(du -h "$IMG" | cut -f1)"
