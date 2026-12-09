CREATE TABLE "PanelNativePush" (
    "id" TEXT NOT NULL,
    "audience" TEXT NOT NULL,
    "actorId" TEXT NOT NULL,
    "token" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "PanelNativePush_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "PanelNativePush_audience_check" CHECK ("audience" IN ('ADMIN', 'TECHNICAL'))
);
CREATE UNIQUE INDEX "PanelNativePush_token_key" ON "PanelNativePush"("token");
CREATE INDEX "PanelNativePush_audience_actorId_idx" ON "PanelNativePush"("audience", "actorId");
