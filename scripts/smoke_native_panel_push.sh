#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
apks="${1:?Debug probe APK directory required}"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
chmod 700 "$scratch"

read_screen() {
  adb shell uiautomator dump /sdcard/panel-fcm-test.xml >/dev/null 2>&1 &&
    adb shell cat /sdcard/panel-fcm-test.xml > "$scratch/screen.xml"
}

for panel in admin technical; do
  package="kz.intercity.panel.$panel"
  if [[ "$panel" == admin ]]; then
    app_id=1:176647550231:android:826eea70a823938e6d7352
    route=/kaspi-payouts
  else
    app_id=1:176647550231:android:8317c8cf44372d8e6d7352
    route=/issues/push-probe
  fi
  title="InterCity FCM $panel $(openssl rand -hex 5)"
  adb uninstall "$package" >/dev/null 2>&1 || true
  adb install "$apks/app-$panel-debug.apk" >/dev/null
  adb shell pm grant "$package" android.permission.POST_NOTIFICATIONS
  adb shell am start -W -n "$package/kz.intercity.panel_mobile.MainActivity" >/dev/null
  for attempt in {1..50}; do
    if adb shell run-as "$package" cat files/panel-fcm-probe.json > "$scratch/token.json" 2>/dev/null &&
       [[ -s "$scratch/token.json" ]]; then break; fi
    sleep 2
  done
  if [[ ! -s "$scratch/token.json" ]]; then
    adb logcat -d -s flutter:I AndroidRuntime:E |
      grep -E 'PANEL_FCM_PROBE_|FATAL EXCEPTION' || true
    echo "No FCM registration token was obtained for $panel" >&2
    exit 1
  fi
  adb shell input keyevent KEYCODE_HOME
  node "$root/scripts/send_panel_fcm_probe.mjs" "$scratch/token.json" "$app_id" "$title" "$route"
  rm -f "$scratch/token.json"

  received=false
  for attempt in {1..24}; do
    if adb shell dumpsys notification --noredact | grep -F "$title" >/dev/null; then
      received=true
      break
    fi
    sleep 2
  done
  if [[ "$received" != true ]]; then
    echo "The Android notification tray did not receive the FCM probe for $panel" >&2
    exit 1
  fi
  echo "Android received the background FCM notification for $panel"

  adb shell cmd statusbar expand-notifications
  coordinates=''
  for attempt in {1..8}; do
    if read_screen; then
      coordinates=$(python3 - "$scratch/screen.xml" "$title" <<'PY'
import re
import sys
from xml.etree import ElementTree
for node in ElementTree.parse(sys.argv[1]).iter('node'):
    if any(sys.argv[2] in (node.get(attribute) or '') for attribute in ('text','content-desc')):
        box = [int(n) for n in re.findall(r'\d+', node.get('bounds', ''))]
        if len(box) == 4:
            print((box[0]+box[2])//2, (box[1]+box[3])//2)
            break
PY
)
    fi
    if [[ -n "$coordinates" ]]; then break; fi
    sleep 1
  done
  [[ "$coordinates" =~ ^[0-9]+\ [0-9]+$ ]]
  read -r x y <<< "$coordinates"
  adb shell input tap "$x" "$y"
  opened=false
  for attempt in {1..10}; do
    if read_screen && grep -F "$route" "$scratch/screen.xml" >/dev/null; then
      opened=true
      break
    fi
    sleep 2
  done
  if [[ "$opened" != true ]]; then
    echo "The notification tap did not hand off the expected route for $panel" >&2
    exit 1
  fi
  echo "Notification tap handed off $route for $panel"
done
