ALTER TABLE "IntercityRequest" ADD COLUMN "originExpandedAt" TIMESTAMP(3);
ALTER TABLE "IntercityOffer" ADD COLUMN "originOnly" BOOLEAN NOT NULL DEFAULT false;

CREATE TABLE "IntercityOriginAlert" (
    "requestId" TEXT NOT NULL,
    "driverUserId" TEXT NOT NULL,
    "attemptedAt" TIMESTAMP(3),
    "attempts" INTEGER NOT NULL DEFAULT 0,
    "sentAt" TIMESTAMP(3),
    "dismissedAt" TIMESTAMP(3),
    CONSTRAINT "IntercityOriginAlert_pkey" PRIMARY KEY ("requestId", "driverUserId"),
    CONSTRAINT "IntercityOriginAlert_requestId_fkey" FOREIGN KEY ("requestId")
        REFERENCES "IntercityRequest"(id) ON DELETE CASCADE ON UPDATE CASCADE
);
CREATE INDEX "IntercityOriginAlert_sentAt_attemptedAt_idx" ON "IntercityOriginAlert"("sentAt", "attemptedAt");
CREATE INDEX "IntercityOriginAlert_driverUserId_dismissedAt_idx" ON "IntercityOriginAlert"("driverUserId", "dismissedAt");
CREATE INDEX "IntercityRequest_origin_expansion_idx" ON "IntercityRequest"("requestType", "status", "originExpandedAt", "createdAt");
