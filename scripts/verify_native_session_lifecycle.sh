#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
package=com.milanium.intercity
platform="${1:?android or ios}"
target=integration_test/session_install_device_probe.dart
marker=""
previous_marker=""
ios_pid=""
case_log=""

cd "$root/apps/mobile_flutter"
flutter pub get

cleanup_ios() {
  if [[ -n "$ios_pid" ]]; then
    xcrun simctl terminate "$device" "$package" >/dev/null 2>&1 || true
    ios_pid=""
  fi
}
trap cleanup_ios EXIT

await_android() {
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

case "$platform" in
  android)
    device="$(adb devices | awk '/^emulator-/ {print $1; exit}')"
    [[ -n "$device" ]] || { adb devices -l; exit 1; }
    await_android
    flutter build apk --debug --target "$target"
    artifact=build/app/outputs/flutter-apk/app-debug.apk
    adb -s "$device" install -r "$artifact"
    ;;
  ios)
    device="${IOS_SESSION_QA_DEVICE:?explicit simulator id required}"
    flutter build ios --simulator --debug --target "$target"
    # PRODUCT_NAME can differ from Runner; verify the exact bundle ID and
    # executable instead of guessing its filesystem name.
    shopt -s nullglob
    bundles=()
    for candidate in build/ios/iphonesimulator/*.app; do
      plist="$candidate/Info.plist"
      [[ -f "$plist" ]] || continue
      identifier="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist" 2>/dev/null || true)"
      [[ "$identifier" == "$package" ]] || continue
      executable="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$plist" 2>/dev/null || true)"
      if [[ -z "$executable" || ! -x "$candidate/$executable" ]]; then
        echo "Simulator bundle $candidate has no valid executable" >&2
        exit 1
      fi
      bundles+=("$candidate")
    done
    if [[ ${#bundles[@]} -ne 1 ]]; then
      echo "Expected exactly one compiled simulator bundle for $package; found ${#bundles[@]}" >&2
      ls -la build/ios/iphonesimulator >&2
      exit 1
    fi
    artifact="${bundles[0]}"
    echo "Installing verified simulator bundle: $artifact ($package)"
    xcrun simctl install "$device" "$artifact"
    ;;
  *) exit 2 ;;
esac

# The installed probe prints what actual native secure storage contains, not
# which answer the host expects. On an empty install it seeds a fake pair for
# the next check. The runner never rebuilds/reinstalls to simulate a restart.
run_case() {
  local label="$1" expected="$2" relation="$3" line="" attempt observed
  echo "Verifying $platform lifecycle: $label"
  case_log="$(mktemp)"
  if [[ "$platform" == android ]]; then
    await_android
    adb -s "$device" shell am force-stop "$package"
    adb -s "$device" logcat -c
    adb -s "$device" shell am start -W -n "$package/.MainActivity"
  else
    cleanup_ios
    # Flutter on iOS 26 writes debugPrint into the simulator unified log,
    # not the host stdout returned by simctl --console. Capture the PID of
    # exactly this launch and query only messages from that process.
    local launch
    launch="$(xcrun simctl launch --terminate-running-process "$device" "$package")"
    ios_pid="${launch##*: }"
    if [[ ! "$ios_pid" =~ ^[0-9]+$ ]]; then
      echo "Could not identify the launched simulator process: $launch" >&2
      return 1
    fi
  fi
  for attempt in $(seq 1 90); do
    if [[ "$platform" == android ]]; then
      adb -s "$device" logcat -d -s flutter:V AndroidRuntime:E ActivityManager:W >"$case_log" 2>&1 || true
    else
      xcrun simctl spawn "$device" log show --last 3m --style compact \
        --predicate "processIdentifier == $ios_pid AND (eventMessage CONTAINS 'INTERCITY_SESSION_QA_RESULT' OR eventMessage CONTAINS 'INTERCITY_SESSION_QA_ERROR')" >"$case_log" 2>&1 || true
    fi
    line="$(tr -d '\r' <"$case_log" | sed -n 's/.*INTERCITY_SESSION_QA_RESULT:\([^[:space:]]*\).*/\1/p' | tail -1)"
    if [[ -n "$line" ]]; then
      break
    fi
    sleep 1
  done
  observed="${line%%:*}"
  marker="${line#*:}"
  if [[ -z "$line" || "$observed" != "$expected" ||
       ! "$marker" =~ ^[0-9a-fA-F-]{36}$ ]]; then
    echo "Native session assertion failed for $label: expected $expected, observed ${observed:-NO_RESULT}" >&2
    tail -150 "$case_log" >&2
    if [[ "$platform" == android ]]; then adb devices -l >&2 || true; fi
    cleanup_ios
    rm -f "$case_log"
    return 1
  fi
  if [[ "$relation" == same && "$marker" != "$previous_marker" ]]; then
    echo "Installation marker changed on ordinary process restart" >&2
    cleanup_ios
    rm -f "$case_log"
    return 1
  fi
  if [[ "$relation" == changed && "$marker" == "$previous_marker" ]]; then
    echo "Installation marker survived explicit data deletion/uninstall" >&2
    cleanup_ios
    rm -f "$case_log"
    return 1
  fi
  previous_marker="$marker"
  cleanup_ios
  if [[ "$platform" == android ]]; then adb -s "$device" shell am force-stop "$package"; fi
  rm -f "$case_log"
  echo "PASS: $platform / $label ($observed)"
}

run_case initial-install EMPTY_AND_SEEDED first
run_case ordinary-restart RETAINED same
if [[ "$platform" == android ]]; then
  adb -s "$device" shell pm clear "$package" | grep -q '^Success'
  run_case clear-app-data EMPTY_AND_SEEDED changed
  adb -s "$device" uninstall "$package" | grep -q '^Success'
  adb -s "$device" install "$artifact"
else
  xcrun simctl uninstall "$device" "$package"
  xcrun simctl install "$device" "$artifact"
fi
run_case uninstall-and-reinstall EMPTY_AND_SEEDED changed
