#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/scripts/lib/flutter_release_helpers.sh"
resolve_flutter_bin

INTERCITY_API_BASE_URL="${INTERCITY_API_BASE_URL:-https://api.intercity.89-207-255-27.sslip.io/api}"
if [[ "$INTERCITY_API_BASE_URL" != https://* || "$INTERCITY_API_BASE_URL" == *'.invalid'* ]]; then
  echo "Release requires a real HTTPS API URL" >&2
  exit 1
fi
# Probe the backend itself, rather than Caddy's static /health response.
curl --fail --silent --show-error --max-time 30 \
  "${INTERCITY_API_BASE_URL%/}/geo/cities" > /dev/null

cd "$ROOT_DIR/apps/mobile_flutter"
"$FLUTTER_BIN" pub get
review_args=()
if [[ -n "${INTERCITY_REVIEW_PASSWORD_SHA256:-}" ]]; then
  review_args+=("--dart-define=INTERCITY_REVIEW_PASSWORD_SHA256=$INTERCITY_REVIEW_PASSWORD_SHA256")
fi
"$FLUTTER_BIN" build ipa --release \
  "--dart-define=INTERCITY_API_BASE_URL=$INTERCITY_API_BASE_URL" ${review_args[@]+"${review_args[@]}"} "$@"
