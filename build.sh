#!/bin/bash
# Builds build/Afterglow.app. `./build.sh install` also copies it to ~/Applications and starts it.
# Ad-hoc signed, but with a fixed requirement, so macOS keeps the sound permission across rebuilds.
# The catch: another program on this Mac could call itself app.afterglow and inherit that permission.
# SIGN_ID="My Certificate" ./build.sh closes that gap by signing with a certificate of yours.
set -euo pipefail
cd "$(dirname "$0")"
VERSION=$(tr -d ' \n' < VERSION)          # the one place the version lives (tools/release.sh bumps it)
APP=build/Afterglow.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
clang -fobjc-arc -O2 -Wall -dynamiclib -arch arm64 -arch arm64e -fvisibility=hidden \
  -framework Foundation -framework CoreFoundation Helper/nowplaying.m -o "$APP/Contents/Frameworks/libnowplaying.dylib"
# RELEASE=1 (the release workflow) makes a release build; anything else is a development build, which never updates
# itself and is the only kind that honours the AFTERGLOW_UPDATE_* test variables
DEV="-D AFTERGLOW_DEV"; [ "${RELEASE:-}" = 1 ] && DEV=""
swiftc -O -swift-version 5 -target arm64-apple-macos15.0 $DEV Sources/*.swift -o "$APP/Contents/MacOS/Afterglow"
cp Resources/Info.plist "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string $VERSION" \
  -c "Add :CFBundleVersion string $(git rev-list --count HEAD 2>/dev/null || echo 1)" "$APP/Contents/Info.plist"
cp Resources/Shaders.metal "$APP/Contents/Resources/"
# the app's icon, and the menu bar's glyph (a template: macOS colours it); their sources are in assets/icon
cp Resources/AppIcon.icns Resources/MenuBarTemplate.pdf "$APP/Contents/Resources/"
# Tidewall reads this to show Afterglow on its Add-ons page (its keys must match Settings.swift: --check manifest)
plutil -convert json -o /dev/null Resources/TidewallAddon.json
cp Resources/TidewallAddon.json Resources/Preview.jpg "$APP/Contents/Resources/"   # (Preview.jpg: --check preview draws it)
# (releases: SIGN_ID is the certificate's SHA-1, SIGN_KEYCHAIN the workflow's throwaway keychain that holds it)
KC=(); [ -n "${SIGN_KEYCHAIN:-}" ] && KC=(--keychain "$SIGN_KEYCHAIN")
codesign --force --timestamp=none ${KC[@]+"${KC[@]}"} --sign "${SIGN_ID:--}" "$APP/Contents/Frameworks/libnowplaying.dylib"
if [ -n "${SIGN_ID:-}" ]; then codesign --force --timestamp=none ${KC[@]+"${KC[@]}"} --sign "$SIGN_ID" "$APP"
else codesign --force --sign - -r='designated => identifier "app.afterglow"' "$APP"; fi
echo "Built $APP ($VERSION)"
if [ "${1:-}" = install ]; then
  # (local.afterglow: Afterglow before 1.1)
  for id in app.afterglow local.afterglow; do osascript -e "quit app id \"$id\"" >/dev/null 2>&1 || true; done
  sleep 1
  mkdir -p ~/Applications
  rm -rf ~/Applications/Afterglow.app
  cp -R "$APP" ~/Applications/
  open ~/Applications/Afterglow.app
  echo "Installed and started ~/Applications/Afterglow.app"
fi
