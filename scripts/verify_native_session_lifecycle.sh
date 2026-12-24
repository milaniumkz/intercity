#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
package=com.milanium.intercity
platform="${1:?android or ios}"
cd "$root/apps/mobile_flutter"
flutter pub get
case "$platform" in
  android)
    device="$(adb devices | awk '/^emulator-/ {print $1; exit}')"
    if [[ -z "$device" ]]; then
      echo "Android emulator was not enumerated" >&2
      adb devices -l >&2 || true
      exit 1
    fi
    ;;
  ios)
    device="${IOS_SESSION_QA_DEVICE:?explicit simulator id required}"
    ;;
  *) exit 2 ;;
esac

await_android() {
  # An ADB device can appear before Android has finished booting. Check both
  # state and boot completion for every lifecycle case, not only initial boot.
  local attempt state boot
  for attempt in $(seq 1 45); do
    state="$(adb -s "$device" get-state 2>/dev/null || true)"
    if [[ "$state" == device ]]; then
      boot="$(adb -s "$device" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r' || true)"
      if [[ "$boot" == 1 ]]; then
        return 0
      fi
    fi
    sleep 2
  done
  echo "Android emulator did not become ready" >&2
  adb devices -l >&2 || true
  return 1
}

run_case() {
  local mode="$1" result
  echo "Verifying native session lifecycle: $platform / $mode"
  if [[ "$platform" == android ]]; then
    await_android
    # Flutter 3.41.1's integration runner can use the VM service directly.
    # DDS failed to start on the hosted emulator before any test executed.
    # Do not hide actual test/VM failures: preserve the exit status and collect
    # bounded emulator diagnostics when they occur.
    if flutter test integration_test/session_install_device_test.dart \
      -d "$device" --no-dds --reporter expanded \
      --dart-define="SESSION_INSTALL_QA_MODE=$mode"; then
      return 0
    else
      result=$?
      adb -s "$device" logcat -d -t 250 -s AndroidRuntime:E flutter:V ActivityManager:W >&2 || true
      adb devices -l >&2 || true
      return "$result"
    fi
  fi
  flutter test integration_test/session_install_device_test.dart -d "$device" \
    --reporter expanded --dart-define="SESSION_INSTALL_QA_MODE=$mode"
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
