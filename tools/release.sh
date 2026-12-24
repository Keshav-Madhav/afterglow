#!/bin/bash
# Ships a new version:   tools/release.sh 1.1.1
#   1. checks you're on a clean main that's in sync with GitHub, that the version is newer (or VERSION's own, not yet
#      tagged: the first release of 1.1.0), that CHANGELOG.md has a "## [1.1.1]" section and the tag doesn't exist,
#      and that GitHub has the secrets the workflow signs with (their names only); then tools/test.sh --all: both
#      builds with no warnings, every offline check, the Tidewall contract test and the update test
#   2. writes VERSION, commits "Release 1.1.1", tags v1.1.1 and pushes both
#   3. GitHub Actions (.github/workflows/release.yml) builds, signs and publishes the release; every installed copy
#      picks it up on its next check (launch, or every 6 h) and installs it while you're away.
# The secrets the workflow needs come from tools/setup-secrets.sh (once). Until they exist Afterglow ships from this
# Mac with tools/release-local.sh, and this refuses before it tags anything: on 2026-12-22 it pushed v1.2.3 to a CI
# with no signing secrets, which could only fail. Every gh call runs as Keshav-Madhav, whichever account gh has active.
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
# the workflow's secrets, by name: without them the tag would go out to a CI that can only fail
REPO=Keshav-Madhav/afterglow
gh() { GH_TOKEN=$(command gh auth token --user Keshav-Madhav) command gh "$@"; }
names() { gh secret list -R "$REPO" --env "$1" --json name --jq '.[].name' 2>/dev/null || true; }   # (none if gh can't say)
sign=$(names codesign) update=$(names release) missing=""
for s in AFTERGLOW_SIGN_P12 AFTERGLOW_SIGN_PASS; do grep -qx "$s" <<<"$sign" || missing+=" codesign/$s"; done
grep -qx AFTERGLOW_UPDATE_KEY <<<"$update" || missing+=" release/AFTERGLOW_UPDATE_KEY"
if [ -n "$missing" ]; then
  echo "✗ GitHub can't sign a release: no$missing (tools/setup-secrets.sh). Nothing was tagged."
  bump=""; [ "$v" != "$cur" ] && bump="commit VERSION $v as \"Release $v\", push, then "
  echo "  Ship it from this Mac: ${bump}tools/release-local.sh $v"
  exit 1
fi
echo "✓ GitHub has the signing secrets"
tools/test.sh --all || { echo "✗ the tests failed: no release"; exit 1; }     # (--all: addon's test copy shows its icon for moments)
if [ "$v" != "$cur" ]; then
  echo "$v" > VERSION
  git add VERSION && git commit -q -m "Release $v"
fi
git tag -a "v$v" -m "Afterglow $v"
git push -q origin main "v$v"
echo "✓ v$v pushed. GitHub Actions is building and publishing it:"
echo "  https://github.com/$(git remote get-url origin | sed -E 's#.*github.com[:/](.*)\.git#\1#')/actions"
