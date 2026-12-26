#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-run}"
case "$mode" in
  run|--debug|--verify|--logs|--telemetry) ;;
  *) echo "Usage: $0 [--debug|--verify|--logs|--telemetry]" >&2; exit 2 ;;
esac
export BUILD_TIMESTAMP
BUILD_TIMESTAMP=$(date +%Y%m%d%H%M%S)
make package
folder="dist/RetroVCS-1.0.0-rc1-arm64-$BUILD_TIMESTAMP"
ditto -x -k "$folder/RetroVCS-1.0.0-rc1-arm64-$BUILD_TIMESTAMP.zip" "$folder/local"
app="$PWD/$folder/local/RetroVCS Emulator.app"
binary="$app/Contents/MacOS/Retro7800"
if [[ "$mode" == --debug ]]; then exec lldb "$binary"; fi
open -n "$app"
case "$mode" in
  --verify) sleep 2; pgrep -x Retro7800 ;;
  --logs|--telemetry) exec /usr/bin/log stream --level debug --predicate 'process == "Retro7800"' ;;
esac
