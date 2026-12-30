-- Execute after stopping the dedicated worker. Never restore over live receipts.
BEGIN;
SET LOCAL lock_timeout='2s';
WITH stopped AS (
  UPDATE "GreetingAuthorization" SET "revokedAt"=clock_timestamp()
  WHERE "runId"=:'approved_run' AND "revokedAt" IS NULL
  RETURNING "runId",scope
)
INSERT INTO "GreetingOperatorLog" (id,"runId",action,target,details)
  SELECT gen_random_uuid()::text, "runId",'revoke',scope,'{}'::jsonb FROM stopped;
SELECT EXISTS(SELECT 1 FROM "GreetingAuthorization" WHERE "runId"=:'approved_run' AND "revokedAt" IS NOT NULL) AS revoked \gset
\if :revoked
COMMIT;
\else
ROLLBACK;
SELECT 1/0;
\endif
