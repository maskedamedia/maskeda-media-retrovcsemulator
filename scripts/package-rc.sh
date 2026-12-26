#!/bin/bash
# A new staging tree for every run. Never install or replace an existing build.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $(uname -m) == arm64 ]] || exit 1
export BUILD_TIMESTAMP=${BUILD_TIMESTAMP:-$(date +%Y%m%d%H%M%S)}
[[ "$BUILD_TIMESTAMP" =~ ^[0-9]{14}$ ]] || exit 1
export RC1=1 BUILD_CONFIG=release
tag="RetroVCS-1.0.0-rc1-arm64-$BUILD_TIMESTAMP"
out="$PWD/dist/$tag"
mkdir -p dist
mkdir "$out"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
payload="$tmp/package"
mkdir "$payload"
source_dir="$payload/Source"
python3 scripts/source-package.py
python3 scripts/rc-kit.py stage "$source_dir"
ditto "$source_dir" "$tmp/build"
cd "$tmp/build"
mkdir -p .build/cores
cp RCInputs/*.tgz .build/cores/
bash scripts/build-cores.sh
bash scripts/package-app.sh
app="RetroVCS Emulator.app"
mv dist/Retro7800.app "$payload/$app"
cp README.md LICENSE.txt "$payload/"
cp "$payload/$app/Contents/Resources/ThirdPartyNotices.txt" "$payload/"
python3 scripts/rc-kit.py inventory "$payload"
cd "$payload"
COPYFILE_DISABLE=1 /usr/bin/zip -qry "$out/$tag.zip" .
unzip -tq "$out/$tag.zip"
ditto -x -k "$out/$tag.zip" "$tmp/extracted"
verify() {
  codesign --verify --deep --strict --all-architectures "$1/$app"
  (cd "$1" && shasum -a 256 -c SHA256SUMS.txt >/dev/null)
  "$1/$app/Contents/MacOS/Retro7800" --check-window
  "$1/$app/Contents/MacOS/Retro7800" --check-consoles
  "$1/$app/Contents/MacOS/Retro7800" --check-library
}
verify "$tmp/extracted"
hdiutil create -quiet -fs HFS+ -format UDZO -volname "RetroVCS RC1" \
  -srcfolder "$payload" "$out/$tag.dmg"
hdiutil verify "$out/$tag.dmg"
mount="$tmp/mounted"
mkdir "$mount"
hdiutil attach "$out/$tag.dmg" -readonly -nobrowse -noautoopen -mountpoint "$mount"
trap 'hdiutil detach "$mount" && rm -rf "$tmp"' EXIT
verify "$mount"
hdiutil detach "$mount"
trap 'rm -rf "$tmp"' EXIT
cd "$out"
cp "$payload/Components.cdx.json" .
shasum -a 256 "$tag.zip" "$tag.dmg" Components.cdx.json >SHA256SUMS.txt
shasum -a 256 -c SHA256SUMS.txt
echo "$out"
