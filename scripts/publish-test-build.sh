#!/usr/bin/env bash
# Uploads an ad-hoc IPA to the admin's install page (/install on the site) through the app-builds function.
# Runs inside GitHub Actions with `permissions: id-token: write`: the function accepts only this repository's
# workflow identity, so no secret is needed. Usage: scripts/publish-test-build.sh path/to/App.ipa
set -euo pipefail
IPA=${1:?usage: publish-test-build.sh App.ipa}
FN="https://ogoxwhebqxjligxeqnqd.supabase.co/functions/v1/app-builds"
: "${ACTIONS_ID_TOKEN_REQUEST_URL:?needs permissions: id-token: write}"

TOKEN=$(curl -fsS -H "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=smart-home-app-builds" | jq -r .value)
WORK=$(mktemp -d)
unzip -q -o "$IPA" 'Payload/*.app/Info.plist' -d "$WORK"
PLIST=$(find "$WORK/Payload" -maxdepth 2 -name Info.plist | head -1)
read_key() { plutil -extract "$1" raw -o - "$PLIST"; }

BODY=$(jq -n --arg version "$(read_key CFBundleShortVersionString)" --arg build "$(read_key CFBundleVersion)" \
  --arg bundleId "$(read_key CFBundleIdentifier)" --arg sha "${BUILD_SHA:?}" --arg branch "${BUILD_BRANCH:-}" \
  --arg title "${BUILD_TITLE:-}" --argjson pr "${BUILD_PR:-null}" \
  '{action:"upload",version:$version,build:$build,bundleId:$bundleId,sha:$sha,branch:$branch,title:$title,pr:$pr}')
RESPONSE=$(curl -fsS -X POST "$FN" -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" -d "$BODY")
ID=$(jq -r .id <<<"$RESPONSE")
UPLOAD=$(jq -r .uploadUrl <<<"$RESPONSE")
curl -fsS -X PUT "$UPLOAD" -H "Content-Type: application/octet-stream" --data-binary @"$IPA" >/dev/null
curl -fsS -X POST "$FN" -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" -d "{\"action\":\"publish\",\"id\":\"$ID\"}" >/dev/null
echo "Published test build $ID to the install page."
