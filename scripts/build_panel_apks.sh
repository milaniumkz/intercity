#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
sdk="${ANDROID_SDK_ROOT:-${ANDROID_HOME:?Android SDK required}}"
tools="$sdk/build-tools/35.0.0"
platform="$sdk/platforms/android-35/android.jar"
output="${1:?Output directory required}"
mkdir -p "$output"
output="$(cd "$output" && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT

if [[ -n "${PANEL_KEYSTORE:-}" ]]; then
  keystore="$PANEL_KEYSTORE"
  alias="${PANEL_KEY_ALIAS:?Signing alias required}"
  export PANEL_KEYSTORE_PASSWORD PANEL_KEY_PASSWORD
else
  keystore="$scratch/panels.jks"
  alias=intercity-panel
  PANEL_KEYSTORE_PASSWORD="$(openssl rand -hex 20)"
  PANEL_KEY_PASSWORD="$PANEL_KEYSTORE_PASSWORD"
  export PANEL_KEYSTORE_PASSWORD PANEL_KEY_PASSWORD
  keytool -genkeypair -keystore "$keystore" -storepass:env PANEL_KEYSTORE_PASSWORD \
    -keypass:env PANEL_KEY_PASSWORD -alias "$alias" -keyalg RSA -keysize 2048 \
    -validity 10000 -dname 'CN=InterCity panel distribution' >/dev/null 2>&1
fi

build_panel() {
  local kind="$1" label="$2" url="$3" dir="$scratch/$1"
  mkdir -p "$dir"/{res/values,res/drawable,java,classes,dex}
  cp "$root/apps/admin_web/web/icons/Icon-192.png" "$dir/res/drawable/panel_icon.png"
  printf '<resources><string name="app_name">%s</string><string name="panel_url">%s</string></resources>\n' \
    "$label" "$url" > "$dir/res/values/panel.xml"
  "$tools/aapt2" compile --dir "$dir/res" -o "$dir/res.zip"
  "$tools/aapt2" link -I "$platform" --rename-manifest-package "kz.intercity.panel.$kind" \
    --manifest "$root/apps/panel_android/AndroidManifest.xml" --java "$dir/java" \
    -o "$dir/resources.apk" "$dir/res.zip"
  javac --release 8 -implicit:none -cp "$platform" -d "$dir/classes" \
    "$root/apps/panel_android/src/PanelActivity.java" "$dir/java/kz/intercity/panel/R.java"
  jar cf "$dir/classes.jar" -C "$dir/classes" .
  "$tools/d8" --lib "$platform" --min-api 23 --output "$dir/dex" "$dir/classes.jar"
  (cd "$dir/dex" && zip -q "$dir/resources.apk" classes.dex)
  "$tools/zipalign" -f 4 "$dir/resources.apk" "$dir/aligned.apk"
  local apk="$output/intercity-$kind.apk"
  "$tools/apksigner" sign --ks "$keystore" --ks-key-alias "$alias" \
    --ks-pass env:PANEL_KEYSTORE_PASSWORD --key-pass env:PANEL_KEY_PASSWORD \
    --out "$apk" "$dir/aligned.apk"
  "$tools/apksigner" verify "$apk"
  "$tools/aapt2" dump badging "$apk" | awk '/^package:|^application-label:|^launchable-activity:/'
}

build_panel admin 'InterCity Админка' 'https://admin.intercity.89-207-255-27.sslip.io/'
build_panel technical 'InterCity Техническая' 'https://api.intercity.89-207-255-27.sslip.io/api/technical/panel/'
