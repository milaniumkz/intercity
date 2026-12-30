#!/usr/bin/env bash
# No public socket, no restart of application services, no changes to existing logins.
set -euo pipefail
trap 'echo "STOP line=$LINENO"' ERR
umask 077
export LC_ALL=C
base=50e4728150e4dc9460913f56da4936dab184f5e8
root=/opt/intercity
dir=$(cd "$(dirname "$0")" && pwd)
cd "$dir"
action=$1
sha=$2
owner=$3
run=$4
[[ "$sha" =~ ^[0-9a-f]{40}$ && "$owner" =~ ^[1-9][0-9]+$ && "$run" =~ ^[1-9][0-9]+$ ]]
[[ "$dir" == "$root/ny2027/$sha" && "$(id -u)" == 0 ]]
case "$action" in rehearse|stage|launch|report|stop) ;; *) exit 2;; esac
exec 9>"$dir/lock"
flock -n 9
sha256sum -c --quiet checksums
[[ "$(cat "$root/current_commit")" == "$base" && "$(readlink -f "$root/current")" == "$root/releases/$base" ]]
[[ "$(docker exec intercity-backend printenv RELEASE_SHA)" == "$base" ]]
(cd "$root/current/backend"; sha256sum -c --quiet <<'HASH'
fbdb8958e458066c15943d870e37bb84f7f326a3b9abf25126427d3a8cf299ac  prisma/schema.prisma
a24675ff762263d9fea5e30563320d4118bef7d2c3d35bec8a6f66434d758bc2  package-lock.json
8ad71b0028ce39548550a1e81cd1b56d3a62dfc5fb8438553b34f45e7741887e  src/notifications/push.service.ts
3a6592c17eed910a60fe9689e6f8847c93f5a94c485c5893943770bad2b70e8b  src/admin/notification-dispatch.service.ts
HASH
)
pg=intercity-postgres
image=$(docker inspect -f '{{.Image}}' intercity-backend)
pgimage=$(docker inspect -f '{{.Image}}' "$pg")
network=$(docker inspect -f '{{range $n,$v := .NetworkSettings.Networks}}{{$n}}{{end}}' "$pg")
[[ "$network" =~ ^[A-Za-z0-9._-]+$ ]]
db=$(docker exec "$pg" printenv POSTGRES_DB)
[[ "$db" =~ ^[a-zA-Z0-9_]+$ ]]
[[ "$(stat -f -c %T /run)" == tmpfs ]]
ram=/run/intercity-ny2027-$sha
worker=intercity-ny2027-worker
restore=intercity-ny2027-verify-$run
real(){
  docker exec -i "$pg" sh -c 'exec psql -X -v ON_ERROR_STOP=1 -qAt -U "$POSTGRES_USER" -d "$POSTGRES_DB"'
}
copydb(){
  docker exec -i "$restore" psql -X -v ON_ERROR_STOP=1 -qAt -U postgres -d "$db"
}
shape(){
  docker exec "$1" sh -c 'exec pg_dump -s --no-owner --no-privileges -n public -U "$POSTGRES_USER" "$POSTGRES_DB"' | sed -E '/^\\(un)?restrict /d' |sha256sum|cut -d' ' -f1
}
mounts=(--read-only --cap-drop ALL --security-opt no-new-privileges --pids-limit 80 --memory 192m --cpus 0.6 --tmpfs /tmp:rw,noexec,nosuid,size=12m
  -v "$dir/client:/app/node_modules/.prisma/client:ro" -v "$dir/boot.cjs:/ny/boot.cjs:ro")
for js in dist/src/admin/*.js dist/src/notifications/*.js; do mounts+=(-v "$dir/$js:/app/$js:ro"); done
component(){
  local namespace=$1 mode=$2 connection=$3
  shift 3
  docker run "$@" "${mounts[@]}" --network "$connection" -v "$ram/$namespace/$mode:/run/ny:ro" --entrypoint node "$image" /ny/boot.cjs "$mode"
}
make_policy(){
  local folder="$ram/$1"
  mkdir -m 700 "$folder"
  python3 - "$folder" "$2" "$db" <<'PY'
import pathlib,sys,json,secrets
root,host,db=sys.argv[1:]
for mode,role in [('report','inspect'),('activate','issue'),('worker','worker')]:
    d=pathlib.Path(root)/mode
    d.mkdir(mode=0o700)
    url='postgresql://ny2027_'+role+':'+secrets.token_hex(32)+'@'+host+':5432/'+db+'?connection_limit=3&pool_timeout=5'
    (d/'policy.json').write_text(json.dumps(dict(mode=mode,db=url)))
PY
}
# The SQL stream is local to the server. Create new expiring service logins only.
migration(){
  echo "BEGIN; SET LOCAL lock_timeout='2s'; SET LOCAL statement_timeout='25s';"
  cat sql/windows.sql sql/authorization.sql
  python3 - "$ram/$1" <<'PY'
from pathlib import Path
import json,sys,urllib.parse
for mode in ['report','activate','worker']:
    url=urllib.parse.urlsplit(json.loads((Path(sys.argv[1])/mode/'policy.json').read_text())['db'])
    print("CREATE ROLE %s LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOREPLICATION NOBYPASSRLS CONNECTION LIMIT 5 PASSWORD '%s' VALID UNTIL '2027-01-01 01:00:00+00';"%(url.username,url.password))
PY
  cat sql/acl.sql
  echo COMMIT\;
}
preflight(){
  [[ "$(real <<'SQL'
BEGIN READ ONLY;
SELECT (current_setting('server_version_num')::int/10000=15 AND clock_timestamp() >= '2026-12-29 19:00+00' AND clock_timestamp() < '2026-12-31 22:00+00' AND
  NOT EXISTS(SELECT FROM pg_roles WHERE rolname LIKE 'ny2027%') AND NOT EXISTS(SELECT FROM pg_tables WHERE tablename LIKE 'Greeting%') AND
  NOT EXISTS(SELECT FROM "_prisma_migrations" WHERE finished_at IS NULL AND rolled_back_at IS NULL) AND
  NOT EXISTS(SELECT FROM "NotificationCampaign" WHERE title LIKE '%2027%' OR body LIKE '%2027%') AND
  (SELECT migration_name FROM "_prisma_migrations" WHERE finished_at IS NOT NULL ORDER BY finished_at DESC LIMIT 1)='20261229103000_russian_driver_bank_transfers');
ROLLBACK;
SQL
)" == t ]]
  [[ $(df -Pm "$root/backups"|awk 'END{print $4}') -gt 5000 ]]
  [[ $(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo) -gt 480 ]]
}
case "$action" in
rehearse|stage)
  preflight
  if [[ "$action" == stage ]]; then
    [[ "$(cat rehearsal)" == "$image $pgimage $sha" ]]
    [[ ! -e staged && ! -d "$ram/live" ]]
  fi
  mkdir -m 700 -p "$ram"
  backup="$root/backups/ny2027-$run"
  mkdir -m 700 "$backup"
  echo 'BACKUP_BEGIN'
  docker exec "$pg" sh -c 'exec pg_dump -Fc -U "$POSTGRES_USER" "$POSTGRES_DB"' > "$backup/backup.dump"
  test -s "$backup/backup.dump"
  sha256sum "$backup/backup.dump" > "$backup/hash"
  printf '%s\n' "$base $image $pgimage $sha" > "$backup/release"
  before=$(shape "$pg")
  docker run -d --rm --name "$restore" --network none --memory 320m --cpus 0.55 -e POSTGRES_USER=postgres -e POSTGRES_DB="$db" -e POSTGRES_HOST_AUTH_METHOD=trust "$pgimage" -c shared_buffers=32MB -c max_connections=24 -c work_mem=2MB >/dev/null
  trap 'docker stop -t 8 "$restore" >/dev/null 2>&1 || true' EXIT
  for n in {1..45}; do
    if docker exec "$restore" pg_isready -q -h 127.0.0.1 -U postgres -d "$db"; then break; fi
    sleep 1
  done
  docker exec -i "$restore" pg_restore --single-transaction --exit-on-error --no-owner --no-privileges -U postgres -d "$db" < "$backup/backup.dump"
  sha256sum -c --quiet "$backup/hash"
  [[ "$(shape "$restore")" == "$before" ]]
  echo 'RESTORE_VERIFIED'
  make_policy "test$run" 127.0.0.1
  migration "test$run" | copydb
  echo 'ADDITIVE_MIGRATION_REHEARSED'
  component "test$run" report "container:$restore" --rm > "$backup/preview.json"
  python3 - "$backup/preview.json" <<'PY'
import json,sys
x=json.load(open(sys.argv[1]))
if x['existing'] or x['saved'] or not x['slots']:raise SystemExit(1)
print('PREVIEW_VERIFIED')
PY
  # Exercise only the denial branch of the activation CLI in the isolated network.
  if printf 'invalid' | component "test$run" activate "container:$restore" --rm -i; then exit 1; fi
  [[ "$(echo 'SELECT count(*) FROM "GreetingAuthorization"' |copydb)" == 0 ]]
  [[ "$(docker inspect -f '{{.Image}}' intercity-backend)" == "$image" ]]
  printf '%s\n' "$image $pgimage $sha" > rehearsal
  if [[ "$action" == rehearse ]]; then echo 'REHEARSAL_ONLY'; exit 0; fi
  preflight
  [[ "$(shape "$pg")" == "$before" ]]
  make_policy live intercity-postgres
  migration live | real
  [[ "$(shape "$pg")" == "$(shape "$restore")" ]]
  printf '%s\n' "$image $pgimage $sha" > staged
  echo 'STAGED_DISABLED'
  ;;
report)
  [[ "$(cat staged)" == "$image $pgimage $sha" ]]
  component live report "$network" --rm
  ;;
launch)
  [[ "$(cat staged)" == "$image $pgimage $sha" && ! -e activated ]]
  if docker inspect "$worker" >/dev/null 2>&1; then exit 1; fi
  component live report "$network" --rm >"$ram/live/fresh.json"
  revision=$(python3 - "$ram/live" "$sha" "$owner" "$run" <<'PYCFG'
import json,sys,pathlib,re
root=pathlib.Path(sys.argv[1])
data=json.loads((root/'fresh.json').read_text())
if data['existing'] or data['saved'] or not data['slots'] or data['operatorAudit']: raise SystemExit(1)
if {row['cc'] for row in data['countries']}!={'RU','KZ'}: raise SystemExit(1)
if any(row['shared'] for row in data['countries']+data['slots']): raise SystemExit(1)
revision=data['revision']
if not re.fullmatch(r'[0-9]{13}[.][a-f0-9]{64}',revision):raise SystemExit(1)
for mode in ['activate','worker']:
    p=root/mode/'policy.json'
    cfg=json.loads(p.read_text())
    cfg.update(NY_RELEASE=sys.argv[2],NY_ACTOR_ID=sys.argv[3],NY_RUN_ID=sys.argv[4],NY_REPO_ID='1405844620',NY_REVISION=revision)
    p.write_text(json.dumps(cfg))
print(revision)
PYCFG
)
  # Only the worker sees a server-local provider credential, held in a private tmpfs.
  docker exec intercity-backend node -e 'const raw=process.env.FIREBASE_SERVICE_ACCOUNT_JSON;const c=JSON.parse(raw);if(!c.private_key||!c.client_email||c.project_id!=="inter-city-pkzpps")process.exit(1);process.stdout.write(raw)' > "$ram/live/worker/provider.json"
  component live worker "$network" -d --name "$worker" --label "intercity.greeting=$sha" --restart on-failure:4 >/dev/null
  sleep 2
  [[ "$(docker inspect -f '{{.State.Running}}:{{.RestartCount}}' "$worker")" == true:0 ]]
  printf '%s %s\n' "$run" "$revision" > activated
  printf 'READY %s\n' "$revision"
  IFS= read -r -t 25 assertion
  printf '%s' "$assertion" | component live activate "$network" --rm -i
  unset assertion
  sleep 12
  component live report "$network" --rm
  echo "WORKER $(docker inspect -f '{{.State.Running}}:{{.RestartCount}}' "$worker")"
  ;;
stop)
  [[ "$(docker inspect -f '{{index .Config.Labels "intercity.greeting"}}' "$worker")" == "$sha" ]]
  docker stop --time 20 "$worker" >/dev/null
  read -r approved_run _ < activated
  [[ "$approved_run" =~ ^[0-9]+$ ]]
  docker exec -i "$pg" sh -c 'exec psql -X -v ON_ERROR_STOP=1 -qAt -U "$POSTGRES_USER" -d "$POSTGRES_DB" -v "approved_run=$1"' sh "$approved_run" < sql/revoke.sql
  echo 'STOPPED_AND_REVOKED'
  ;;
*) exit 2;;
esac
