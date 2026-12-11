#!/usr/bin/env bash
set -euo pipefail
apks="${1:?APK directory required}"

case "${2:-both}" in
  both) panels=(admin technical) ;;
  admin|technical) panels=("$2") ;;
  *) echo 'Unknown panel' >&2; exit 1 ;;
esac

for panel in "${panels[@]}"; do
  apk="$apks/intercity-$panel.apk"
  package="kz.intercity.panel.$panel"
  expected='Используйте учётную запись администратора'
  if [[ "$panel" == technical ]]; then expected='Войти в техническую панель'; fi
  adb install -r "$apk"
  adb shell am force-stop "$package"
  adb shell am start -W -n "$package/kz.intercity.panel_mobile.MainActivity"
  ready=false
  for attempt in {1..12}; do
    if adb shell uiautomator dump /sdcard/intercity-ui.xml >/dev/null 2>&1 &&
       adb shell cat /sdcard/intercity-ui.xml | grep -F "$expected" >/dev/null; then
      ready=true
      break
    fi
    sleep 2
  done
  if [[ "$ready" != true ]]; then
    adb logcat -d -s AndroidRuntime:E flutter:E
    printf 'The native sign-in screen did not appear for %s.\n' "$package" >&2
    exit 1
  fi
  printf 'Verified native Android sign-in screen for %s.\n' "$package"
done
