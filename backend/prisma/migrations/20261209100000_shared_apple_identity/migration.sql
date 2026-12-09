ALTER TABLE "RecoveryIdentity" DROP CONSTRAINT "RecoveryIdentity_pkey",
  ADD CONSTRAINT "RecoveryIdentity_pkey" PRIMARY KEY ("provider", "subject", "userId");
CREATE UNIQUE INDEX "RecoveryIdentity_google_subject_key"
  ON "RecoveryIdentity" ("provider", "subject") WHERE "provider" = 'GOOGLE';
