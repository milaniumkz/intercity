#!/usr/bin/env bash
set -euo pipefail
[[ "$NY_TEST_CONTAINER" =~ ^[0-9a-f]{64}$ ]]
[[ "$DATABASE_URL" == postgresql://postgres@127.0.0.1:5432/ny2027_test ]]
base=50e4728150e4dc9460913f56da4936dab184f5e8
candidate=$(git rev-parse HEAD)
[[ "$candidate" == "$GITHUB_SHA" ]]
git merge-base --is-ancestor "$base" "$candidate"
for db in ny2027_operator ny2027_reference ny2027_restore_check; do
  docker exec "$NY_TEST_CONTAINER" createdb -U postgres "$db"
  if [[ "$db" != ny2027_restore_check ]]; then
    DATABASE_URL="postgresql://postgres@127.0.0.1:5432/$db" npx --no-install prisma db push --schema /tmp/baseline.prisma --skip-generate
  fi
done
d=$NY_TEST_CONTAINER
docker exec "$d" mkdir -p /tmp/nybench/ops/greeting /tmp/nybench/prisma/migrations
docker cp ops/greeting/stage.sh "$d:/tmp/nybench/ops/greeting/"
for path in prisma/migrations/20261230*greeting*; do docker cp "$path" "$d:/tmp/nybench/prisma/migrations/"; done
stage(){
  docker exec -e PGHOST=/var/run/postgresql -e PGUSER=postgres -e NY_MODE=isolated -e NY_BASE="$base" -e NY_RUNTIME="$1" -e NY_SOURCE="$candidate" -e NY_APPROVED="$GITHUB_SHA" "$d" bash /tmp/nybench/ops/greeting/stage.sh ny2027_operator ny2027_reference ny2027_restore_check "$2"
}
if stage invalid /tmp/refused; then exit 1; fi
docker exec "$d" psql -U postgres -d ny2027_reference -c 'CREATE TABLE fixture_drift(x int)'
if stage "$base" /tmp/drift; then exit 1; fi
docker exec "$d" psql -U postgres -d ny2027_reference -c 'DROP TABLE fixture_drift'
docker exec "$d" psql -U postgres -d ny2027_operator -c "INSERT INTO \"NotificationCampaign\"(id,title,body,\"updatedAt\") VALUES('fixture','fixture','fixture',now())"
stage "$base" /tmp/verified
docker exec "$d" bash -c 'sha256sum -c /tmp/verified/base.sha256; head -c 32 /tmp/verified/base.dump >/tmp/corrupted; ! pg_restore -l /tmp/corrupted >/dev/null 2>&1'
docker exec -i "$d" psql -Xq -v ON_ERROR_STOP=1 -U postgres ny2027_operator <ops/greeting/test-roles.sql
DATABASE_URL=postgresql://postgres@127.0.0.1:5432/ny2027_operator node --test test/ny-operator.test.js
