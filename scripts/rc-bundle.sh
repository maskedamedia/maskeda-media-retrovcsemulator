#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=${1:?staged app}
bin="$app/Contents/MacOS/Retro7800"
res="$app/Contents/Resources"
libs="$app/Contents/Frameworks"
mkdir "$libs"
# Only opt in for a local Developer ID test. Do not contact a timestamp service.
identity=${RC_LOCAL_IDENTITY:-}
sign_local() {
  if [[ -z "$identity" ]]; then
    codesign --force --sign - "$1"
    return
  fi
  [[ "$identity" =~ ^[a-fA-F0-9]{40}$ ]] || exit 1
  codesign --force --timestamp=none --options runtime --sign "$identity" "$1"
  codesign --verify --strict "$1"
  local details
  details=$(codesign -dvvv "$1" 2>&1)
  grep -q '^Authority=Developer ID Application:' <<<"$details"
  grep -q 'flags=0x10000(runtime)' <<<"$details"
  grep -E '^TeamIdentifier=[A-Z0-9]{10}$' <<<"$details"
}
paths=$(otool -l "$bin" | awk '/cmd LC_RPATH/{getline; getline; print $2}' | sort -u)
while IFS= read -r path; do
  case "$path" in
    ""|/usr/lib/swift|@loader_path) ;;
    /Applications/Xcode*.app/*/usr/lib/swift*/macosx|/var/run/com.apple.security.cryptexd/*/usr/lib/swift*/macosx)
      install_name_tool -delete_rpath "$path" "$bin" ;;
    *) echo "Unreviewed path $path" >&2; exit 1 ;;
  esac
done <<< "$paths"
for name in stella a5200 fceumm; do
  cp ".build/cores/$name.dylib" "$libs/"
  cp ".build/cores/$name-license.txt" "$res/"
  sign_local "$libs/$name.dylib"
done
cp .build/cores/fceumm-{authors,ntsc-license}.txt "$res/"
head -15 .build/cores/a5200-*-arm64/emu/altirra_5200_os.c >"$res/Altirra.txt"
python3 scripts/rc-kit.py notices "$app"
sign_local "$app"
codesign --verify --deep --strict --all-architectures "$app"
"$bin" --check-window
"$bin" --check-consoles
"$bin" --check-library
