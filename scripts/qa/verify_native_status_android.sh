#!/usr/bin/env bash
set -euo pipefail
device="$(adb devices | awk '/^emulator-/ && $2=="device" {print $1; exit}')"
test -n "$device"
adb -s "$device" shell svc wifi disable
adb -s "$device" shell svc data disable
adb -s "$device" shell wm size 600x1100
adb -s "$device" shell wm density 160
cd apps/mobile_flutter
flutter pub get
flutter test --no-pub --reporter expanded -d "$device" --dart-define=INTERCITY_API_BASE_URL=http://127.0.0.1:9/api --dart-define=INTERCITY_PUBLIC_WEB_URL=https://fixture.invalid integration_test/intercity_status_response_native.dart
