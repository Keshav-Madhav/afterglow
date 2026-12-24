#!/bin/bash
# Ships a version from this Mac, for when GitHub has no signing secrets yet (tools/setup-secrets.sh): the first releases.
#   tools/release-local.sh 1.1.0
# The same checks as tools/release.sh, then:
#   - builds the release app here, signed ad hoc with Afterglow's fixed requirement (identifier "app.afterglow", as every
#     local build: macOS keys the sound permission to it, so it holds across updates made this way)
#   - zips it and checks the zip the way the updater will
#   - signs update.json with the update key in ~/.config/afterglow/update-signing.key (it never leaves this Mac) and
#     verifies it against the public key the app ships
#   - publishes the release with gh (as a draft first, so the tag and the release appear together, assets and all).
#     The release workflow then finds the release already there and stands down.
# A tag already at this commit with no release yet (tools/release.sh pushed it, and CI couldn't sign it: 1.2.3 on
# 2026-12-22) is picked up where it stopped: the release is published on that tag. A tag anywhere else is refused.
# Moving to CI releases (signed with Tidewall's certificate) later changes the signing identity: macOS asks once more
# for the sound permission. Every gh call runs as Keshav-Madhav, whichever account gh has active.
set -euo pipefail
cd "$(dirname "$0")/.."
v="${1:-}"; [[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "usage: tools/release-local.sh X.Y.Z"; exit 1; }
REPO=Keshav-Madhav/afterglow
gh() { GH_TOKEN=$(command gh auth token --user Keshav-Madhav) command gh "$@"; }
KEY="${AFTERGLOW_UPDATE_KEY_FILE:-$HOME/.config/afterglow/update-signing.key}"
[ -r "$KEY" ] || { echo "✗ no update key at $KEY"; exit 1; }
cur=$(tr -d ' \n' < VERSION)
[ "$v" = "$cur" ] || { echo "✗ VERSION says $cur: commit VERSION $v as \"Release $v\" and push it first, or release $cur"; exit 1; }
[ "$(git branch --show-current)" = main ] || { echo "✗ not on main"; exit 1; }
[ -z "$(git status --porcelain --untracked-files=no)" ] || { echo "✗ uncommitted changes"; exit 1; }
git fetch -q origin main --tags && [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || { echo "✗ main isn't in sync with origin/main"; exit 1; }
grep -q "^## \[$v\]" CHANGELOG.md || { echo "✗ add a '## [$v]' section to CHANGELOG.md first"; exit 1; }
! gh release view "v$v" -R "$REPO" >/dev/null 2>&1 || { echo "✗ release v$v already exists"; exit 1; }
tagged=""        # a tag at HEAD with no release: publish on it (the fetch above brought GitHub's tags)
if git rev-parse -q --verify "refs/tags/v$v" >/dev/null; then
  [ "$(git rev-parse "v$v^{commit}")" = "$(git rev-parse HEAD)" ] || { echo "✗ tag v$v already exists, at another commit"; exit 1; }
  git ls-remote --exit-code -q --tags origin "refs/tags/v$v" >/dev/null || { echo "✗ tag v$v is only on this Mac: delete it (git tag -d v$v) and run this again"; exit 1; }
  tagged=1
  echo "• tag v$v is already at HEAD with no release: publishing it on that tag"
fi

# both builds with no warnings, and every offline check on each
tools/test.sh --all || { echo "✗ the tests failed: no release"; exit 1; }     # (--all: addon's test copy shows its icon for moments)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# the release build, zipped and checked the way the updater will
out=$(RELEASE=1 ./build.sh 2>&1) || { echo "$out"; echo "✗ the release build failed"; exit 1; }
! grep -q "warning:" <<<"$out" || { grep "warning:" <<<"$out"; echo "✗ the release build has warnings"; exit 1; }
z="Afterglow-v$v.zip"
ditto -c -k --keepParent build/Afterglow.app "$work/$z"
mkdir "$work/check" && ditto -x -k "$work/$z" "$work/check"
c="$work/check/Afterglow.app"
codesign --verify --deep --strict "$c" || { echo "✗ the code signature doesn't verify after the zip round trip"; exit 1; }
codesign --verify -R='identifier "app.afterglow"' "$c" || { echo "✗ not signed as app.afterglow"; exit 1; }
lipo -archs "$c/Contents/MacOS/Afterglow" | grep -q arm64 || { echo "✗ no Apple-silicon code"; exit 1; }
[ -f "$c/Contents/Resources/TidewallAddon.json" ] || { echo "✗ no Tidewall manifest"; exit 1; }
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$c/Contents/Info.plist")" = "$v" ] || { echo "✗ the app isn't version $v"; exit 1; }
echo "✓ release build zipped and checked"

# the signed update.json
awk -v v="$v" '$0 ~ "^## \\[?"v {f=1; next} /^## / {f=0} f' CHANGELOG.md > "$work/notes.md"
url="https://github.com/$REPO/releases/download/v$v/$z"
AFTERGLOW_UPDATE_KEY="$(cat "$KEY")" swift tools/update-sign.swift sign "$work/$z" "$v" "$url" "$work/notes.md" > "$work/update.json"
pub=$(sed -n 's/.*static let publicKey = "\([^"]*\)".*/\1/p' Sources/Update.swift)
[ -n "$pub" ] || { echo "✗ no public key in Sources/Update.swift"; exit 1; }
swift tools/update-sign.swift verify "$work/$z" "$work/update.json" "$pub" >/dev/null || { echo "✗ update.json doesn't verify"; exit 1; }
echo "✓ update.json signed and verified"

# Afterglow.zip: the same zip under a name that never changes, so releases/latest/download/Afterglow.zip (the website's
# Download buttons) always gets the newest. update.json and the updater keep using the versioned name.
cp "$work/$z" "$work/Afterglow.zip"

# publish: a draft with its files, then out (the tag is made as it goes out, at this commit, or is the one already there)
on=(--target "$(git rev-parse HEAD)"); [ -n "$tagged" ] && on=(--verify-tag)
gh release create "v$v" "$work/$z" "$work/Afterglow.zip" "$work/update.json" -R "$REPO" --draft "${on[@]}" \
  --title "Afterglow $v" --notes-file "$work/notes.md" >/dev/null
gh release edit "v$v" -R "$REPO" --draft=false --latest >/dev/null
git fetch -q origin --tags
echo "✓ Afterglow $v published: https://github.com/$REPO/releases/tag/v$v"
