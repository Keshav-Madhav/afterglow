#!/bin/bash
# Ships a new version:   tools/release.sh 1.1.1
#   1. checks you're on a clean main that's in sync with GitHub, that the version is newer (or VERSION's own, not yet
#      tagged: the first release of 1.1.0), that CHANGELOG.md has a "## [1.1.1]" section and the tag doesn't exist;
#      builds with no warnings, and runs the offline checks, the Tidewall contract test and the update test
#   2. writes VERSION, commits "Release 1.1.1", tags v1.1.1 and pushes both
#   3. GitHub Actions (.github/workflows/release.yml) builds, signs and publishes the release; every installed copy
#      picks it up on its next check (launch, or every 6 h) and installs it while you're away.
# The secrets the workflow needs come from tools/setup-secrets.sh (once).
set -euo pipefail
cd "$(dirname "$0")/.."
v="${1:-}"; [[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "usage: tools/release.sh X.Y.Z"; exit 1; }
cur=$(tr -d ' \n' < VERSION)
git rev-parse -q --verify "refs/tags/v$v" >/dev/null && { echo "✗ tag v$v already exists"; exit 1; }
if [ "$v" != "$cur" ]; then
  [ "$(printf '%s\n%s\n' "$cur" "$v" | sort -V | tail -1)" = "$v" ] || { echo "✗ $v isn't newer than $cur"; exit 1; }
fi
[ "$(git branch --show-current)" = main ] || { echo "✗ not on main"; exit 1; }
[ -z "$(git status --porcelain --untracked-files=no)" ] || { echo "✗ uncommitted changes"; exit 1; }
git fetch -q origin main && [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || { echo "✗ main isn't in sync with origin/main"; exit 1; }
grep -q "^## \[$v\]" CHANGELOG.md || { echo "✗ add a '## [$v]' section to CHANGELOG.md first"; exit 1; }
out=$(./build.sh 2>&1) || { echo "$out"; echo "✗ the build failed"; exit 1; }
! grep -q "warning:" <<<"$out" || { grep "warning:" <<<"$out"; echo "✗ the build has warnings"; exit 1; }
echo "✓ builds"
a=build/Afterglow.app/Contents/MacOS/Afterglow log=$(mktemp)
trap 'rm -f "$log"' EXIT
for c in manifest move words songs addon nowplaying light; do       # (addon starts a test copy, switched off: its icon shows for moments)
  "$a" --check "$c" >"$log" 2>&1 || { cat "$log"; echo "✗ --check $c failed: no release"; exit 1; }
done
tools/update-test.sh >"$log" 2>&1 || { cat "$log"; echo "✗ the update test failed: no release"; exit 1; }
echo "✓ checks pass (manifest, settings move, words, songs, Tidewall contract, now playing, the light, updates)"
if [ "$v" != "$cur" ]; then
  echo "$v" > VERSION
  git add VERSION && git commit -q -m "Release $v"
fi
git tag -a "v$v" -m "Afterglow $v"
git push -q origin main "v$v"
echo "✓ v$v pushed. GitHub Actions is building and publishing it:"
echo "  https://github.com/$(git remote get-url origin | sed -E 's#.*github.com[:/](.*)\.git#\1#')/actions"
