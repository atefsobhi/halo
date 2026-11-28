#!/bin/bash
# Builds Halo.app into ./build and optionally launches it (pass --run).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release

APP=build/Halo.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Halo "$APP/Contents/MacOS/Halo"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP" >/dev/null 2>&1
echo "Built $PWD/$APP"

if [[ "${1:-}" == "--run" ]]; then
  pkill -x Halo 2>/dev/null || true
  sleep 0.3
  open "$APP"
fi
