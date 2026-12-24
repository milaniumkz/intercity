-- Preserves existing sessions; converted on their next valid rotation.
ALTER TABLE "RefreshToken"
    ADD COLUMN "sessionId" TEXT,
    ADD COLUMN "retryHash" TEXT;
CREATE INDEX "RefreshToken_userId_sessionId_rotatedAt_idx"
    ON "RefreshToken"("userId", "sessionId", "rotatedAt");
