#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
sdk="${ANDROID_SDK_ROOT:-${ANDROID_HOME:?Android SDK required}}"
tools="$sdk/build-tools/35.0.0"
output="${1:?Output directory required}"
private_key="${PANEL_SIGNING_KEY:?Private PKCS8 key required}"
certificate="${PANEL_CERTIFICATE:?Signing certificate required}"
: "${INTERCITY_API_BASE_URL:?Production API origin required}"
mkdir -p "$output"
output="$(cd "$output" && pwd)"
cd "$root/apps/admin_web"
flutter pub get

case "${2:-both}" in
  both) panels=(admin technical) ;;
  admin|technical) panels=("$2") ;;
  *) echo 'Unknown panel' >&2; exit 1 ;;
esac

for panel in "${panels[@]}"; do
  target=lib/main.dart
  version=2.0
  build=3
  if [[ "$panel" == technical ]]; then
    target=lib/technical_main.dart
    version=2.2
    build=5
  fi
  flutter build apk --release --no-pub --flavor "$panel" --target "$target" \
    --dart-define="INTERCITY_API_BASE_URL=$INTERCITY_API_BASE_URL" \
    --build-name "$version" --build-number "$build"
  apk="$output/intercity-$panel.apk"
  "$tools/apksigner" sign --key "$private_key" --cert "$certificate" --out "$apk" \
    "build/app/outputs/flutter-apk/app-$panel-release.apk"
  "$tools/apksigner" verify "$apk"
  "$tools/aapt2" dump badging "$apk" | awk '/^package:|^application-label:|^launchable-activity:/'
  unzip -Z1 "$apk" | grep -Fx 'lib/arm64-v8a/libflutter.so' >/dev/null
done
