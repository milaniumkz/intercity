#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
package=com.milanium.intercity
platform="${1:?android or ios}"
cd "$root/apps/mobile_flutter"
flutter pub get
case "$platform" in
  android)
    device="$(adb devices | awk '/^emulator-.*[[:space:]]device$/ {print $1; exit}')"
    [[ -n "$device" ]]
    ;;
  ios)
    device="${IOS_SESSION_QA_DEVICE:?explicit simulator id required}"
    ;;
  *) exit 2 ;;
esac

run_case() {
  flutter test integration_test/session_install_device_test.dart -d "$device" \
    --dart-define="SESSION_INSTALL_QA_MODE=$1"
}

run_case seed
if [[ "$platform" == android ]]; then
  adb -s "$device" shell am force-stop "$package"
else
  xcrun simctl terminate "$device" "$package" || true
fi
run_case retain
if [[ "$platform" == android ]]; then
  adb -s "$device" shell pm clear "$package" | grep -q '^Success'
  run_case clean-and-seed
  adb -s "$device" uninstall "$package" | grep -q '^Success'
else
  xcrun simctl uninstall "$device" "$package"
fi
run_case clean
