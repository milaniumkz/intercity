#!/usr/bin/env bash
set -euo pipefail
mode="${1:-inspect}"
expected="8271589d77f0826e2817eda601a444ca799f71cd0093d5279ad1f9d8a28b27d0"
live="f59a5cf0d71baf202759768d2b71a7e03085f379"
[[ "$mode" = inspect || "$mode" = recover || "$mode" = quarantine ]]
[[ "$(cat /opt/intercity/current_commit)" = "$live" && "$(readlink -f /opt/intercity/current)" = "/opt/intercity/releases/$live" ]]
[[ "$(docker inspect -f '{{.Id}}' intercity-postgres)" = "$expected" ]]
LC_ALL=C df -Pk /opt/intercity /var/lib/docker | awk 'NR>1 {print "STORAGE_KIB_FREE", $4}'
docker inspect -f 'PG_STATE {{.State.Status}} OOM {{.State.OOMKilled}} EXIT {{.State.ExitCode}} FINISHED {{.State.FinishedAt}} RESTARTS {{.RestartCount}}' "$expected"
docker ps -a --filter label=com.docker.compose.project="$(docker inspect -f '{{ index .Config.Labels "com.docker.compose.project" }}' "$expected")" --format 'SERVICE {{.Names}} {{.State}}'
mount="$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/var/lib/postgresql/data"}}{{.Source}}{{end}}{{end}}' "$expected")"
[[ "$mount" = /* && "$(readlink -f "$mount")" = "$mount" && -s "$mount/PG_VERSION" ]]
printf 'PG_EXISTING_DATA_MOUNT verified\n'
set +e
docker logs --since=12h --tail 150 "$expected" 2>&1 | python3 -c 'import re, sys; t=sys.stdin.read(); print("PG_LOG_CLASSES", {k:len(re.findall(p,t,re.I)) for k,p in {"disk_full":"no space left on device|disk full","interrupted":"database system was interrupted|not properly shut down","ready":"ready to accept connections","shutdown":"shut down","panic":"PANIC","fatal":"FATAL","wal_checkpoint":"invalid checkpoint|could not locate a valid checkpoint"}.items()})'
set -e
if [[ "$mode" = quarantine ]]; then
  candidate="/opt/intercity/releases/124bbf212e4bf4a719d471069dca3ef1e1ac9c58"
  retained="/opt/intercity/releases/.aborted-124bbf212e4bf4a719d471069dca3ef1e1ac9c58-run48995182815-attempt2"
  [[ -d "$candidate" && ! -L "$candidate" && "$(readlink -f "$candidate")" = "$candidate" ]]
  [[ ! -e "$retained" && ! -L "$retained" && -s "$candidate/.release-manifest.json" && ! -e "$candidate/infra/vps/.env" && ! -L "$candidate/infra/vps/.env" && ! -e "$candidate/uploads" && ! -L "$candidate/uploads" ]]
  [[ "$(docker inspect -f '{{.State.Status}}' "$expected")" = running ]]
  docker exec "$expected" pg_isready -q
  probe() {
    curl -fsS --max-time 12 'https://api.intercity.89-207-255-27.sslip.io/api/geo/cities' | python3 -c 'import json,sys; d=json.load(sys.stdin); assert isinstance(d,list) and len(d)>0; print("DATABASE_BACKED_API_OK",len(d))'
  }
  probe
  [[ "$(LC_ALL=C df -Pk /opt/intercity | awk 'NR==2 {print $4}')" -ge 6291456 ]]
  ids="$(docker ps -q)"
  [[ -n "$ids" ]]
  mapfile -t active_ids <<<"$ids"
  all_mounts="$(docker inspect -f '{{range .Mounts}}{{println .Source}}{{end}}' "${active_ids[@]}")"
  if grep -Fq "$candidate" <<<"$all_mounts"; then echo 'Candidate directory has active mounts'; exit 1; fi
  dirs="$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "${active_ids[@]}")"
  if grep -Fq "$candidate" <<<"$dirs"; then echo 'Candidate directory is a live compose workdir'; exit 1; fi
  [[ "$(cat /opt/intercity/current_commit)" = "$live" && "$(readlink -f /opt/intercity/current)" = "/opt/intercity/releases/$live" ]]
  mv -T -- "$candidate" "$retained"
  [[ -d "$retained" && ! -e "$candidate" && "$(cat /opt/intercity/current_commit)" = "$live" ]]
  echo FAILED_RELEASE_EXTRACTION_RETAINED_WITHOUT_DELETION
  probe
  exit 0
fi

if [[ "$mode" = inspect ]]; then exit 0; fi
free="$(LC_ALL=C df -Pk "$mount" | awk 'NR==2 {print $4}')"
ram="$(awk '$1=="MemAvailable:" {print $2}' /proc/meminfo)"
[[ "$free" =~ ^[0-9]+$ && "$ram" =~ ^[0-9]+$ ]]
(( free >= 4194304 && ram >= 650000 ))
state="$(docker inspect -f '{{.State.Status}}' "$expected")"
case "$state" in
  exited) docker start "$expected" >/dev/null; echo PG_STARTED_EXISTING_CONTAINER;;
  running) echo PG_ALREADY_RUNNING;;
  *) echo 'Unexpected database state, no change made'; exit 1;;
esac
for n in {1..30}; do
  if docker exec "$expected" pg_isready -q && curl -fsS --max-time 6 'https://api.intercity.89-207-255-27.sslip.io/api/geo/cities' | python3 -c 'import json,sys; x=json.load(sys.stdin); assert isinstance(x,list) and len(x)>0; print("DATABASE_BACKED_API_OK",len(x))'; then
    [[ "$(cat /opt/intercity/current_commit)" = "$live" ]]
    exit 0
  fi
  sleep 2
done
echo 'PostgreSQL startup/read-only API verification did not become ready'
exit 1
