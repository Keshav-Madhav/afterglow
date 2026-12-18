#!/bin/bash
# Builds build/Afterglow.app. `./build.sh install` also copies it to ~/Applications and starts it.
# Ad-hoc signed, but with a fixed requirement, so macOS keeps the sound permission across rebuilds.
# The catch: another program on this Mac could call itself local.afterglow and inherit that permission.
# SIGN_ID="My Certificate" ./build.sh closes that gap by signing with a certificate of yours.
set -euo pipefail
cd "$(dirname "$0")"
APP=build/Afterglow.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
clang -fobjc-arc -O2 -Wall -dynamiclib -arch arm64 -arch arm64e -fvisibility=hidden \
  -framework Foundation -framework CoreFoundation Helper/nowplaying.m -o "$APP/Contents/Frameworks/libnowplaying.dylib"
swiftc -O -swift-version 5 -target arm64-apple-macos15.0 Sources/*.swift -o "$APP/Contents/MacOS/Afterglow"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/Shaders.metal "$APP/Contents/Resources/"
codesign --force --sign "${SIGN_ID:--}" "$APP/Contents/Frameworks/libnowplaying.dylib"
if [ -n "${SIGN_ID:-}" ]; then codesign --force --sign "$SIGN_ID" "$APP"
else codesign --force --sign - -r='designated => identifier "local.afterglow"' "$APP"; fi
echo "Built $APP"
if [ "${1:-}" = install ]; then
  osascript -e 'quit app id "local.afterglow"' >/dev/null 2>&1 || true
  sleep 1
  mkdir -p ~/Applications
  rm -rf ~/Applications/Afterglow.app
  cp -R "$APP" ~/Applications/
  open ~/Applications/Afterglow.app
  echo "Installed and started ~/Applications/Afterglow.app"
fi
