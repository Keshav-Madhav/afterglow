#!/bin/bash
# Tests the updater end to end, without touching the Afterglow you use: a throwaway key signs a pretend 9.9.9 made from
# build/Afterglow.app, and the development build fetches it from a file, checks it, stages it beside build/, refuses
# tampered copies of it, and runs the install helper's swap and roll-back on copies. Nothing is installed or opened.
#   tools/update-test.sh          (builds first if there's no build/Afterglow.app)
set -euo pipefail
cd "$(dirname "$0")/.."
APP=build/Afterglow.app
[ -x "$APP/Contents/MacOS/Afterglow" ] || ./build.sh >/dev/null
T=$(mktemp -d "${TMPDIR:-/tmp}/afterglow-update-test.XXXXXX")
trap 'rm -rf "$T"' EXIT
swift tools/update-sign.swift keygen "$T/test.key" > "$T/keygen.txt"
pub=$(sed -n 's/^public key: *//p' "$T/keygen.txt")
mkdir "$T/release"
ditto "$APP" "$T/release/Afterglow.app"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString 9.9.9" "$T/release/Afterglow.app/Contents/Info.plist"
codesign --force --sign - -r='designated => identifier "app.afterglow"' "$T/release/Afterglow.app" 2>/dev/null
(cd "$T/release" && ditto -c -k --keepParent Afterglow.app "$T/Afterglow-v9.9.9.zip")
echo "A test release." > "$T/notes.md"
AFTERGLOW_UPDATE_KEY=$(cat "$T/test.key") swift tools/update-sign.swift sign "$T/Afterglow-v9.9.9.zip" 9.9.9 "file://$T/Afterglow-v9.9.9.zip" "$T/notes.md" > "$T/update.json"
swift tools/update-sign.swift verify "$T/Afterglow-v9.9.9.zip" "$T/update.json" "$pub"
AFTERGLOW_UPDATE_FEED="file://$T/update.json" AFTERGLOW_UPDATE_TESTKEY="$pub" "$APP/Contents/MacOS/Afterglow" --check update "$T"
