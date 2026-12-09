#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
sdk="${ANDROID_SDK_ROOT:-${ANDROID_HOME:?Android SDK required}}"
tools="$sdk/build-tools/35.0.0"
output="${1:?Output directory required}"
private_key="${PANEL_SIGNING_KEY:?Private PKCS8 key required}"
certificate="${PANEL_CERTIFICATE:?Signing certificate required}"
mkdir -p "$output"
gradle --no-daemon -p "$root/apps/panel_android" assembleAdminRelease assembleTechnicalRelease

for panel in admin technical; do
  apk="$output/intercity-$panel.apk"
  "$tools/apksigner" sign --key "$private_key" --cert "$certificate" --out "$apk" \
    "$root/apps/panel_android/build/outputs/apk/$panel/release/panel_android-$panel-release-unsigned.apk"
  "$tools/apksigner" verify "$apk"
  "$tools/aapt2" dump badging "$apk" | awk '/^package:|^application-label:|^launchable-activity:/'
  fingerprint="$(openssl x509 -in "$certificate" -noout -fingerprint -sha256 | cut -d= -f2)"
  mkdir -p "$output/links/$panel"
  jq -n --arg name "kz.intercity.panel.$panel" --arg fingerprint "$fingerprint" \
    '[{relation:["delegate_permission/common.handle_all_urls"],target:{namespace:"android_app",package_name:$name,sha256_cert_fingerprints:[$fingerprint]}}]' \
    > "$output/links/$panel/assetlinks.json"
done
