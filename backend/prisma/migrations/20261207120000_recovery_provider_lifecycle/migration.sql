ALTER TABLE "RecoveryIdentity" ADD COLUMN "providerTokenCiphertext" TEXT;
ALTER TABLE "RecoveryProof" ADD COLUMN "status" TEXT NOT NULL DEFAULT 'PENDING';
ALTER TABLE "RecoveryProof" ADD COLUMN "providerTokenCiphertext" TEXT;
ALTER TABLE "RecoveryProof" ADD COLUMN "resultUserId" TEXT;
ALTER TABLE "RecoveryProof" ADD COLUMN "resultAuthVersion" INTEGER;
CREATE TABLE "RecoveryRevocation" (
    "id" TEXT NOT NULL PRIMARY KEY,
    "provider" TEXT NOT NULL,
    "tokenCiphertext" TEXT NOT NULL,
    "attempts" INTEGER NOT NULL DEFAULT 0,
    "nextAttemptAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX "RecoveryRevocation_nextAttemptAt_idx" ON "RecoveryRevocation"("nextAttemptAt");
