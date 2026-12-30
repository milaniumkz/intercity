#!/usr/bin/env bash
set -euo pipefail
umask 077
test "$#" = 1
mkdir -p "$1"/{client,dist/src/admin,dist/src/notifications,sql}
cp node_modules/.prisma/client/{schema.prisma,package.json,index.js,default.js,libquery_engine-linux-musl-openssl-3.0.x.so.node} "$1/client/"
npx --no-install prisma migrate diff --from-schema-datamodel prisma/schema.prisma --to-schema-datamodel "$1/client/schema.prisma" --exit-code
cp dist/src/admin/{greeting-plan,greeting-operator,greeting.service,greeting-activate.cli,greeting-report.cli,greeting-worker.cli,notification-dispatch.service}.js "$1/dist/src/admin/"
cp dist/src/notifications/push.service.js "$1/dist/src/notifications/"
cp ops/greeting/boot.cjs "$1/"
cp prisma/migrations/20261230125000_greeting_windows/migration.sql "$1/sql/windows.sql"
cp prisma/migrations/20261230130000_greeting_authorization/migration.sql "$1/sql/authorization.sql"
cp ops/greeting/revoke.sql "$1/sql/"
cp ops/greeting/acl.sql "$1/sql/"
cp ops/greeting/sidecar.sh "$1/"
cd "$1"
find . -type f -print0 | sort -z | xargs -0 sha256sum > ../checksums
mv ../checksums .
