#!/usr/bin/env bash
set -euo pipefail

APP_ROOT="${APP_ROOT:-/opt/intercity}"
BUNDLE_PATH="${1:?Usage: vps_deploy_release.sh bundle.tar.gz commit_sha}"
COMMIT_SHA="${2:?commit sha is required}"
GEOCODER_CONFIG="${3:-}"
[[ "$COMMIT_SHA" =~ ^[a-f0-9]{40}$ ]] || { echo 'Invalid release commit' >&2; exit 1; }
[[ -z "$GEOCODER_CONFIG" || "$GEOCODER_CONFIG" == "/tmp/intercity-yandex-$COMMIT_SHA.json" ]] || { echo 'Invalid geocoder configuration path' >&2; exit 1; }
trap 'if [[ -n "$GEOCODER_CONFIG" ]]; then rm -f "$GEOCODER_CONFIG"; fi' EXIT
RELEASE_DIR="$APP_ROOT/releases/$COMMIT_SHA"
SHARED_DIR="$APP_ROOT/shared"
BACKUP_DIR="$APP_ROOT/backups/$(date +%Y%m%d-%H%M%S)-$COMMIT_SHA"
PREVIOUS_RELEASE="$(readlink -f "$APP_ROOT/current")"
[[ -d "$PREVIOUS_RELEASE" && -f "$SHARED_DIR/.env" ]] || { echo 'Current release or shared environment is missing' >&2; exit 1; }
[[ ! -e "$RELEASE_DIR" ]] || { echo 'Release directory already exists; refusing to overwrite it' >&2; exit 1; }
PROJECT_NAME="$(docker inspect --format '{{ index .Config.Labels "com.docker.compose.project" }}' intercity-postgres)"
[[ -n "$PROJECT_NAME" ]] || { echo 'Cannot identify the existing database Compose project' >&2; exit 1; }
PREVIOUS_IMAGE="$(docker inspect --format '{{.Image}}' intercity-backend)"
PREVIOUS_IDENTITY_IMAGE="$(docker inspect --format '{{.Image}}' intercity-identity 2>/dev/null || true)"
PREVIOUS_ROUTING_IMAGE="$(docker inspect --format '{{.Image}}' intercity-routing 2>/dev/null || true)"

mkdir -p "$RELEASE_DIR"
tar -xzf "$BUNDLE_PATH" -C "$RELEASE_DIR" --strip-components=1
python3 "$RELEASE_DIR/scripts/vps_release_manifest.py" check \
  "$RELEASE_DIR/.release-manifest.json" "$PREVIOUS_RELEASE" "$COMMIT_SHA"

# Keep backups on the VPS; never include runtime secrets in the release bundle.
BACKUP_CREATED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"
cp "$SHARED_DIR/.env" "$BACKUP_DIR/env.backup"
chmod 600 "$BACKUP_DIR/env.backup"
printf '%s\n' "$PREVIOUS_RELEASE" > "$BACKUP_DIR/previous-release"
docker exec intercity-postgres sh -c 'exec pg_dump -U "$POSTGRES_USER" "$POSTGRES_DB"' > "$BACKUP_DIR/postgres.sql"
test -s "$BACKUP_DIR/postgres.sql"
rg_footer='PostgreSQL database dump complete'
grep -q "$rg_footer" "$BACKUP_DIR/postgres.sql"
tar -C "$SHARED_DIR" -czf "$BACKUP_DIR/uploads.tar.gz" uploads
if [[ -d "$SHARED_DIR/technical-data" ]]; then
  # Map tiles are a regenerable cache and can change during normal traffic.
  tar -C "$SHARED_DIR" -czf "$BACKUP_DIR/technical-data.tar.gz" \
    --exclude=technical-data/owner-access.json --exclude=technical-data/map-tiles technical-data
  tar -tzf "$BACKUP_DIR/technical-data.tar.gz" >/dev/null
fi
tar -tzf "$BACKUP_DIR/uploads.tar.gz" >/dev/null
printf 'Verified database and uploads backups: %s\n' "$BACKUP_DIR"

cp "$SHARED_DIR/.env" "$RELEASE_DIR/infra/vps/.env"
chmod 600 "$RELEASE_DIR/infra/vps/.env"
ln -s "$SHARED_DIR/uploads" "$RELEASE_DIR/uploads"
mkdir -p "$SHARED_DIR/panel-links/admin" "$SHARED_DIR/panel-links/technical"
chmod 755 "$SHARED_DIR/panel-links" "$SHARED_DIR/panel-links/admin" "$SHARED_DIR/panel-links/technical"
ln -s "$SHARED_DIR/panel-links" "$RELEASE_DIR/panel-links"
mkdir -p "$SHARED_DIR/technical-data"
chmod 700 "$SHARED_DIR/technical-data"
ln -s "$SHARED_DIR/technical-data" "$RELEASE_DIR/technical-data"

compose() {
  docker compose -p "$PROJECT_NAME" -f docker-compose.prod.yml "$@"
}

env_changed=0
switch_started=0
response_file=""
rollback_on_failure() {
  status=$?
  trap - EXIT
  if [[ -n "$GEOCODER_CONFIG" ]]; then rm -f "$GEOCODER_CONFIG"; fi
  if [[ "$status" -ne 0 && "$env_changed" -eq 1 ]]; then cp "$BACKUP_DIR/env.backup" "$SHARED_DIR/.env"; fi
  if [[ -n "$response_file" ]]; then rm -f "$response_file"; fi
  if [[ "$status" -ne 0 && "$switch_started" -eq 1 ]]; then
    echo 'Release health check failed; restoring the previous application release' >&2
    docker tag "$PREVIOUS_IMAGE" intercity-backend:prod
    if [[ -n "$PREVIOUS_IDENTITY_IMAGE" ]]; then docker tag "$PREVIOUS_IDENTITY_IMAGE" intercity-identity:prod; fi
    if [[ -n "$PREVIOUS_ROUTING_IMAGE" ]]; then
      docker tag "$PREVIOUS_ROUTING_IMAGE" intercity-routing:prod
    else
      docker stop intercity-routing >/dev/null 2>&1 || true
    fi
    cd "$PREVIOUS_RELEASE/infra/vps"
    compose up -d --no-build backend caddy
    ln -sfn "$PREVIOUS_RELEASE" "$APP_ROOT/current"
  fi
  exit "$status"
}
trap rollback_on_failure EXIT

if ! grep -q '^WHATSAPP_CHANNEL_KEY=.' "$SHARED_DIR/.env"; then
  env_changed=1
  python3 - "$SHARED_DIR/.env" <<'PYWA'
import secrets,sys
from pathlib import Path
p=Path(sys.argv[1])
lines=[line for line in p.read_text().splitlines() if not line.startswith('WHATSAPP_CHANNEL_KEY=')]
lines.append('WHATSAPP_CHANNEL_KEY='+secrets.token_hex(32))
p.write_text('\n'.join(lines)+'\n')
PYWA
fi
cp "$SHARED_DIR/.env" "$RELEASE_DIR/infra/vps/.env"
chmod 600 "$RELEASE_DIR/infra/vps/.env"

# VTB sandbox credentials are sealed to a private key held only by this VPS.
vtb_sealed="$RELEASE_DIR/infra/vps/vtb-sandbox.sealed.json"
vtb_key="$SHARED_DIR/vtb-sandbox-secrets/private.pem"
if [[ -f "$vtb_sealed" ]]; then
  test -f "$vtb_key" || { echo 'VTB server decryption key is missing' >&2; exit 1; }
  cp "$vtb_key" "$BACKUP_DIR/vtb-private.pem"
  chmod 600 "$BACKUP_DIR/vtb-private.pem"
  env_changed=1
  python3 "$RELEASE_DIR/scripts/configure_vtb_sandbox.py" "$vtb_sealed" "$vtb_key" "$SHARED_DIR/.env"
  cp "$SHARED_DIR/.env" "$RELEASE_DIR/infra/vps/.env"
  chmod 600 "$RELEASE_DIR/infra/vps/.env"
fi

# Optional credential is transported separately, never bundled or printed.
if [[ -n "$GEOCODER_CONFIG" && -f "$GEOCODER_CONFIG" ]]; then
  env_changed=1
  python3 - "$GEOCODER_CONFIG" "$SHARED_DIR/.env" <<'PYKEY'
import base64, json, os, re, sys, uuid
from pathlib import Path
from urllib.parse import urlencode
from urllib.request import HTTPRedirectHandler, Request, build_opener

config = json.loads(Path(sys.argv[1]).read_text())
key = config.get('key', '').strip()
if key and not re.fullmatch(r'[a-zA-Z0-9._-]{10,250}', key):
    raise SystemExit('Invalid geocoder credential format')
path = Path(sys.argv[2]); lines = path.read_text().splitlines()
if key:
    lines = [line for line in lines if not re.match(r'^\s*YANDEX_GEOCODER_API_KEY\s*=', line)]
    lines.append('YANDEX_GEOCODER_API_KEY=' + key)
firebase = config.get('firebase', '').strip()
if firebase:
    credentials = json.loads(firebase)
    if not all(credentials.get(field) for field in ('project_id', 'client_email', 'private_key')):
        raise SystemExit('Incomplete Firebase service account')
    lines = [line for line in lines if not re.match(r'^\s*FIREBASE_SERVICE_ACCOUNT_JSON\s*=', line)]
    encoded = json.dumps(credentials, separators=(',', ':'))
    if "'" in encoded:
        raise SystemExit('Unsupported Firebase credential quoting')
    lines.append("FIREBASE_SERVICE_ACCOUNT_JSON='" + encoded + "'")
recovery = config.get('recovery', {})
allowed = {'GOOGLE_RECOVERY_CLIENT_IDS', 'GOOGLE_RECOVERY_CLIENT_SECRET',
           'APPLE_RECOVERY_CLIENT_IDS', 'APPLE_RECOVERY_PRIVATE_KEY_BASE64',
           'APPLE_RECOVERY_KEY_ID', 'APPLE_RECOVERY_TEAM_ID',
           'RECOVERY_TOKEN_ENCRYPTION_KEY', 'RECOVERY_OAUTH_CALLBACK'}
if not isinstance(recovery, dict) or set(recovery) - allowed:
    raise SystemExit('Unsupported recovery configuration fields')
for name, value in recovery.items():
    if not isinstance(value, str) or not value or len(value) > 16000 or any(c in value for c in "'\r\n\x00"):
        raise SystemExit('Invalid recovery credential format')
    if name == 'RECOVERY_TOKEN_ENCRYPTION_KEY':
        if len(value) < 32:
            raise SystemExit('Recovery encryption key is too short')
        old = next((line.split('=', 1)[1].strip().strip("'\"") for line in lines if line.startswith(name + '=')), '')
        if old and old != value:
            raise SystemExit('Recovery encryption key rotation requires a separate migration')
    lines = [line for line in lines if not re.match(r'^\s*' + name + r'\s*=', line)]
    lines.append(name + "='" + value + "'")
password = config.get('vtb_production_password', '')
if password:
    if not isinstance(password, str) or len(password) > 1024 or any(c in password for c in '\r\n\x00'):
        raise SystemExit('Invalid VTB production password format')
    username = config.get('vtb_production_username', '')
    if not isinstance(username, str) or not re.fullmatch(r'[A-Za-z0-9_.@-]{1,128}', username):
        raise SystemExit('Missing or invalid VTB production API username')
    encoded = base64.b64encode(password.encode()).decode()
    entries = {
        'VTB_PRODUCTION_USER_NAME': username,
        'VTB_PRODUCTION_PASSWORD_B64': encoded,
        'VTB_PRODUCTION_ENABLED': 'true',
    }
    current = dict(line.split('=', 1) for line in lines if re.match(r'^VTB_PRODUCTION_[A-Z_0-9]+=', line))
    if any(current.get(name) != value for name, value in entries.items()) or current.get('VTB_PRODUCTION_PASSWORD'):
        class NoRedirect(HTTPRedirectHandler):
            def redirect_request(self, *args, **kwargs):
                return None

        # A random order must return "order not found"; this endpoint cannot register or charge a payment.
        body = urlencode({'userName': username, 'password': password, 'orderId': str(uuid.uuid4()), 'language': 'ru'}).encode()
        probe = Request('https://payment.vtb.kz/payment/rest/getOrderStatusExtended.do', data=body)
        try:
            with build_opener(NoRedirect()).open(probe, timeout=20) as response:
                result = json.loads(response.read(65536))
            code = str(result.get('errorCode', ''))
        except Exception:
            raise SystemExit('VTB production status endpoint could not be verified') from None
        if code != '6':
            safe_code = code if re.fullmatch(r'[0-9]{1,3}', code) else 'unknown'
            raise SystemExit('VTB production credential check failed, bank code: ' + safe_code)
        print('VTB production credentials verified with a read-only bank request')
    lines = [line for line in lines if not re.match(r'^\s*VTB_PRODUCTION_(USER_NAME|PASSWORD(?:_B64)?|ENABLED)\s*=', line)]
    lines.extend(name + '=' + value for name, value in entries.items())

temporary = path.with_suffix('.geocoder.tmp')
fd = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
with os.fdopen(fd, 'w') as file:
    file.write('\n'.join(lines) + '\n')
os.replace(temporary, path)
PYKEY
  cp "$SHARED_DIR/.env" "$RELEASE_DIR/infra/vps/.env"
  chmod 600 "$RELEASE_DIR/infra/vps/.env"
  rm -f "$GEOCODER_CONFIG"
  echo 'Optional service credentials configured'
fi

printf '\nRELEASE_SHA=%s\n' "$COMMIT_SHA" >> "$RELEASE_DIR/infra/vps/.env"
cd "$RELEASE_DIR/infra/vps"
# Build while the previous backend continues running. Additive migrations run
# before the new application starts; never fall back to an unrestricted db push.
compose build backend identity routing
compose run --rm --no-deps backend npx prisma migrate deploy
compose run --rm --no-deps backend node dist/src/geo/import-city-catalog.js
# Downloads run while the previous application is still serving traffic.
ROUTING_STATUS="$(docker inspect --format '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{end}}' intercity-routing 2>/dev/null || true)"
python3 "$RELEASE_DIR/scripts/prepare_brouter_data.py" "$RELEASE_DIR/services/routing/segments-manifest.json" "$SHARED_DIR/brouter/segments4" "$ROUTING_STATUS"
ln -s "$SHARED_DIR/brouter/segments4" "$RELEASE_DIR/routing-data"
switch_started=1
compose up -d --no-build identity routing backend caddy
# Keep the WhatsApp browser and its linked session running during app releases.
compose --profile whatsapp up -d --no-recreate whatsapp

if grep -qx 'VTB_PRODUCTION_ENABLED=true' "$SHARED_DIR/.env"; then
  docker exec intercity-backend node -e '
    if (process.env.VTB_PRODUCTION_ENABLED !== "true" ||
        !process.env.VTB_PRODUCTION_USER_NAME ||
        !process.env.VTB_PRODUCTION_PASSWORD_B64) process.exit(1);
    console.log("VTB production is configured in the running backend");
  '
fi

# Verify a real private car route before accepting the new release.
docker exec -i intercity-backend node <<'JSROUTING'
(async()=>{
 for (const [name,points,minMetres] of [['KZ','82.6279,49.9489%7C83.5129,50.3444',80000],['RU','37.6034,55.7663%7C37.6385,55.7602',1000]]) {
  const r=await fetch('http://routing:17777/brouter?lonlats='+points+'&profile=car-fast-nocost&alternativeidx=0&format=geojson',{signal:AbortSignal.timeout(25000)});
  if(!r.ok)throw Error('Private routing HTTP '+r.status);
  const f=(await r.json()).features?.[0];
  if(!f || f.geometry?.coordinates?.length<10 || Number(f.properties?.['track-length'])<minMetres)throw Error('Invalid private road route');
  console.log('Private car route '+name+' verified: '+f.properties['track-length']+' metres');
 }
})().catch(e=>{console.error(e.message);process.exit(1)});
JSROUTING

# /health is a Caddy response. Verify an actual API/database request as well.
response_file="$(mktemp)"
curl -fsS --retry 20 --retry-delay 2 --retry-all-errors --max-time 10 \
  https://api.intercity.89-207-255-27.sslip.io/api/geo/cities > "$response_file"
python3 - "$response_file" <<'PY'
import json, sys
assert isinstance(json.load(open(sys.argv[1])), list), 'Invalid cities API response'
PY
for site in intercity.89-207-255-27.sslip.io admin.intercity.89-207-255-27.sslip.io; do
  curl -fsS --retry 10 --retry-delay 2 --retry-all-errors --max-time 10 \
    "https://$site/version.json" > "$response_file"
  python3 - "$response_file" "$COMMIT_SHA" <<'PY'
import json, sys
assert json.load(open(sys.argv[1]))['commit'] == sys.argv[2], 'Wrong published web release'
PY
done
# Save factual reports only after the normal API and published-version checks pass.
if [[ -f "$RELEASE_DIR/backend/scripts/technical-report.cjs" ]]; then
  docker exec intercity-backend node scripts/technical-owner.cjs --if-empty
  printf '{"kind":"BACKUP","status":"SUCCESS","version":"%s","at":"%s","databaseVerified":true,"filesVerified":true,"note":"Pre-deployment backup verified"}' "$COMMIT_SHA" "$BACKUP_CREATED_AT" | docker exec -i intercity-backend node scripts/technical-report.cjs
  printf '{"kind":"DEPLOYMENT","status":"SUCCESS","version":"%s","note":"API and published web version checks passed"}' "$COMMIT_SHA" | docker exec -i intercity-backend node scripts/technical-report.cjs
fi

docker exec intercity-backend node -e 'fetch("http://identity:8080/health").then(r=>r.json()).then(r=>{if(!r.ready||!r.liveness||r.externalServices!==false)process.exit(1);console.log("Private identity engine verified: "+r.model)}).catch(()=>process.exit(1))'

test -s "$SHARED_DIR/technical-data/identity/key.bin"
test -s "$SHARED_DIR/technical-data/admin-webpush.json"
tar -C "$SHARED_DIR" -czf "$BACKUP_DIR/identity-keys.tar.gz" technical-data/identity/key.bin technical-data/admin-webpush.json
chmod 600 "$BACKUP_DIR/identity-keys.tar.gz"
tar -tzf "$BACKUP_DIR/identity-keys.tar.gz" >/dev/null
printf 'Verified private identity key backup: %s/identity-keys.tar.gz\n' "$BACKUP_DIR"

ln -sfn "$RELEASE_DIR" "$APP_ROOT/current"
printf '%s\n' "$COMMIT_SHA" > "$APP_ROOT/current_commit"
docker exec intercity-backend node -e 'console.log("Firebase server credentials configured: " + Boolean(process.env.FIREBASE_SERVICE_ACCOUNT_JSON || process.env.GOOGLE_APPLICATION_CREDENTIALS))'
if ! docker exec -i intercity-backend node - --run < "$RELEASE_DIR/scripts/verify_firebase_configuration.js"; then
  echo 'Optional Firebase validation unavailable; web release remains published'
fi
compose ps
docker exec intercity-backend node scripts/provision-kaspi-test.cjs

printf 'Published and verified release: %s\n' "$COMMIT_SHA"
