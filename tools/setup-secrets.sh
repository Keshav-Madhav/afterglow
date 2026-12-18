#!/bin/bash
# Sets up what .github/workflows/release.yml needs on GitHub. Run it yourself, once (again to replace a secret):
#   tools/setup-secrets.sh <certificate.p12>
#
# - environment "codesign" (only v* tags may use it): AFTERGLOW_SIGN_P12 (the .p12, base64) and AFTERGLOW_SIGN_PASS
#   (its password, asked for here and never shown). Use Tidewall's certificate (SHA-1 1873ADED…5F7A): the workflow
#   refuses any other, and every release must carry the same identity or macOS asks for the sound permission again.
# - environment "release" (only v* tags): AFTERGLOW_UPDATE_KEY, read from ~/.config/afterglow/update-signing.key
#   (AFTERGLOW_UPDATE_KEY_FILE for another path), after checking that its public half is the one in Sources/Update.swift.
#
# Every gh command runs as the Keshav-Madhav account, whichever account gh has active.
set -euo pipefail
cd "$(dirname "$0")/.."
REPO=Keshav-Madhav/afterglow
SHA1=1873ADEDF0C5887F95CACECD56B3083687235F7A
KEY=${AFTERGLOW_UPDATE_KEY_FILE:-$HOME/.config/afterglow/update-signing.key}
p12=${1:-}
[ -n "$p12" ] && [ -f "$p12" ] || { echo "usage: tools/setup-secrets.sh <certificate.p12>"; exit 1; }
[ -f "$KEY" ] || { echo "✗ no update key at $KEY"; exit 1; }
GH_TOKEN=$(gh auth token --user Keshav-Madhav) gh auth status >/dev/null 2>&1 || { echo "✗ gh has no login for Keshav-Madhav (gh auth login)"; exit 1; }

# the update key must be the one the app trusts: a different one would make every installed copy refuse the release
want=$(sed -n 's/.*static let publicKey = "\([^"]*\)".*/\1/p' Sources/Update.swift)
have=$(swift tools/update-sign.swift public "$KEY")
[ -n "$want" ] && [ "$have" = "$want" ] || { echo "✗ $KEY isn't the key Sources/Update.swift trusts ($want)"; exit 1; }
echo "✓ the update key matches the app's public key"

# the certificate: its password, and that it's the one the workflow expects
read -r -s -p "Password of $p12: " pass; echo
fp=$( { openssl pkcs12 -in "$p12" -nokeys -passin fd:3 3<<<"$pass" 2>/dev/null || openssl pkcs12 -legacy -in "$p12" -nokeys -passin fd:3 3<<<"$pass" 2>/dev/null; } \
      | openssl x509 -noout -fingerprint -sha1 2>/dev/null | sed 's/.*=//; s/://g' || true)
if [ "$fp" = "$SHA1" ]; then echo "✓ the certificate is $SHA1"
elif [ -z "$fp" ]; then
  read -r -p "Couldn't open $p12 to check it (wrong password, or a format this openssl can't read). Set it anyway? [y/N] " ok
  [ "$ok" = y ] || [ "$ok" = Y ] || exit 1
else echo "✗ $p12 holds certificate $fp, not $SHA1 (release.yml would refuse it)"; exit 1; fi

# both environments, usable only from v* tags
for env in codesign release; do
  GH_TOKEN=$(gh auth token --user Keshav-Madhav) gh api -X PUT "repos/$REPO/environments/$env" \
    -F "deployment_branch_policy[protected_branches]=false" -F "deployment_branch_policy[custom_branch_policies]=true" >/dev/null
  if ! GH_TOKEN=$(gh auth token --user Keshav-Madhav) gh api "repos/$REPO/environments/$env/deployment-branch-policies" --jq '.branch_policies[].name' | grep -qx 'v\*'; then
    GH_TOKEN=$(gh auth token --user Keshav-Madhav) gh api -X POST "repos/$REPO/environments/$env/deployment-branch-policies" -f name='v*' -f type=tag >/dev/null
  fi
  echo "✓ environment $env (v* tags only)"
done

base64 -i "$p12" | GH_TOKEN=$(gh auth token --user Keshav-Madhav) gh secret set AFTERGLOW_SIGN_P12 --env codesign --repo "$REPO"
printf '%s' "$pass" | GH_TOKEN=$(gh auth token --user Keshav-Madhav) gh secret set AFTERGLOW_SIGN_PASS --env codesign --repo "$REPO"
tr -d ' \n' < "$KEY" | GH_TOKEN=$(gh auth token --user Keshav-Madhav) gh secret set AFTERGLOW_UPDATE_KEY --env release --repo "$REPO"
unset pass
echo "✓ secrets set:"
GH_TOKEN=$(gh auth token --user Keshav-Madhav) gh secret list --env codesign --repo "$REPO"
GH_TOKEN=$(gh auth token --user Keshav-Madhav) gh secret list --env release --repo "$REPO"
echo "Next: tools/release.sh $(tr -d ' \n' < VERSION)"
