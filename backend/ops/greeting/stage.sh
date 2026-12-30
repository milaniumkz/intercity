#!/usr/bin/env bash
# Offline stage only. Caller supplies a clean reference, source and empty restore DB.
# No SSH, credentials, application restart, shell hooks, or campaign activation.
set -euo pipefail
umask 077
export LC_ALL=C
base=50e4728150e4dc9460913f56da4936dab184f5e8
[[ "$#" == 4 && "$1" == ny2027_operator && "$2" == ny2027_reference && "$3" == ny2027_restore_check ]]
[[ "$4" == /* && ! -e "$4" && -d "$(dirname "$4")" ]]
[[ "$NY_BASE" == "$base" && "$NY_RUNTIME" == "$base" && "$NY_SOURCE" == "$NY_APPROVED" && "$NY_SOURCE" =~ ^[0-9a-f]{40}$ ]]
[[ "$NY_MODE" == isolated && "$PGHOST" == /var/run/postgresql ]]
source_db=$1
ref_db=$2
verify_db=$3
out=$4
mkdir -m 700 "$out"
sql(){ psql -X -v ON_ERROR_STOP=1 -qAt -d "$1" -c "$2"; }
shape(){ pg_dump -s --no-owner --no-privileges -n public "$1" | sed -E '/^\\(un)?restrict /d' | sha256sum | cut -d' ' -f1; }
[[ "$(sql "$verify_db" "select count(*) from pg_tables where schemaname='public'")" == 0 ]]
[[ "$(sql "$source_db" "select current_setting('server_version_num')::int/10000")" == 15 ]]
[[ "$(sql "$source_db" "select count(*) from pg_tables where schemaname='public' and tablename in ('NotificationCampaign','NotificationDispatchJob','User','City','DriverProfile')")" == 5 ]]
[[ "$(shape "$source_db")" == "$(shape "$ref_db")" ]]
cd "$(dirname "$0")/../../prisma/migrations"
one=20261230125000_greeting_windows/migration.sql
two=20261230130000_greeting_authorization/migration.sql
echo "78e0daf2e40311fa1e198509e21fa7cfdc85d20497ff02246852dddf4190a12b  $one" | sha256sum -c -
echo "36575dc266edcd9d1ca5021c52d53d2c440216b06934df8670928ad3c57d9bd8  $two" | sha256sum -c -
pg_dump -Fc -f "$out/base.dump" "$source_db"
sha256sum "$out/base.dump" > "$out/base.sha256"
pg_restore -l "$out/base.dump" > "$out/contents"
grep -q 'TABLE DATA public NotificationCampaign ' "$out/contents"
pg_restore -e --single-transaction -d "$verify_db" "$out/base.dump"
[[ "$(shape "$verify_db")" == "$(shape "$source_db")" ]]
for table in NotificationCampaign NotificationDispatchJob User City DriverProfile; do
  check="SELECT count(*) FROM \"$table\""
  [[ "$(sql "$verify_db" "$check")" == "$(sql "$source_db" "$check")" ]]
done
sha256sum -c "$out/base.sha256"
apply_additions(){
  psql -X -v ON_ERROR_STOP=1 -q --single-transaction -d "$1" -c "set local lock_timeout='2s'; set local statement_timeout='20s';" -f "$one" -f "$two"
}
apply_additions "$verify_db"
[[ "$(shape "$source_db")" == "$(shape "$ref_db")" ]]
apply_additions "$source_db"
[[ "$(shape "$source_db")" == "$(shape "$verify_db")" ]]
echo 'Backup restored and additive migration verified. Worker remains off.'
