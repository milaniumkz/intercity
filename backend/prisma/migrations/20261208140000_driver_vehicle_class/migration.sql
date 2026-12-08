ALTER TABLE "DriverProfile" ADD COLUMN "vehicleClass" TEXT;

UPDATE "AppSettings" SET value = 'false', "updatedAt" = now() WHERE key = 'identityVerificationEnabled';
UPDATE "AdminAttention" SET "resolvedAt" = now() WHERE category IN ('identity', 'identity-failed') AND "resolvedAt" IS NULL;
