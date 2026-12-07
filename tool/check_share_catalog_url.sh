#!/usr/bin/env bash
# Gate for RELEASE builds: the share-catalog base URL must be real.
#
# The default value of BuildConfig.shareCatalogBaseUrl in
# lib/config/build_config.dart is a PLACEHOLDER
# (https://YOUR_PROJECT_ID.web.app). A release APK/AAB carrying that
# placeholder would share DEAD links to customers - every /c/<token>
# link would 404. This script fails (exit 1) when the URL is missing or
# still contains the placeholder, so a release build cannot ship it.
#
# Usage:
#   SHARE_CATALOG_BASE_URL="https://outlet-xxxxx.web.app" \
#     bash tool/check_share_catalog_url.sh
#   bash tool/check_share_catalog_url.sh "https://outlet-xxxxx.web.app"
set -euo pipefail

URL="${1:-${SHARE_CATALOG_BASE_URL:-}}"

fail() {
  echo "ERROR: $1"
  echo "Set the SHARE_CATALOG_BASE_URL repository secret to the Firebase"
  echo "Hosting domain (Firebase console -> Hosting), e.g."
  echo "  https://<project-id>.web.app"
  echo "Release builds refuse to ship the YOUR_PROJECT_ID placeholder."
  exit 1
}

if [ -z "$URL" ]; then
  fail "SHARE_CATALOG_BASE_URL is not set."
fi

if printf '%s' "$URL" | grep -q "YOUR_PROJECT_ID"; then
  fail "SHARE_CATALOG_BASE_URL still contains the YOUR_PROJECT_ID placeholder."
fi

if ! printf '%s' "$URL" | grep -qE '^https://[A-Za-z0-9._~-]+\.[A-Za-z]{2,}'; then
  fail "SHARE_CATALOG_BASE_URL does not look like an https:// domain ('$URL')."
fi

echo "OK: share catalog base URL is set ('$URL')."
