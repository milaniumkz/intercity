-- CreateTable
CREATE TABLE "GreetingWindow" (
    "slot" TEXT NOT NULL,
    "purpose" TEXT NOT NULL,
    "localDate" TEXT NOT NULL,
    "due" TIMESTAMPTZ(3) NOT NULL,
    "campaignId" TEXT NOT NULL,
    "closedAt" TIMESTAMP(3),

    CONSTRAINT "GreetingWindow_pkey" PRIMARY KEY ("slot")
);

-- CreateTable
CREATE TABLE "GreetingAttempt" (
    "id" TEXT NOT NULL,
    "slot" TEXT NOT NULL,
    "purpose" TEXT NOT NULL,
    "localDate" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "deviceHash" TEXT NOT NULL,
    "state" TEXT NOT NULL DEFAULT 'UNKNOWN',
    "claimedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "finishedAt" TIMESTAMP(3),

    CONSTRAINT "GreetingAttempt_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "GreetingWindow_campaignId_key" ON "GreetingWindow"("campaignId");

-- CreateIndex
CREATE INDEX "GreetingAttempt_slot_state_idx" ON "GreetingAttempt"("slot", "state");

-- CreateIndex
CREATE UNIQUE INDEX "GreetingAttempt_purpose_localDate_userId_key" ON "GreetingAttempt"("purpose", "localDate", "userId");

-- CreateIndex
CREATE UNIQUE INDEX "GreetingAttempt_purpose_localDate_deviceHash_key" ON "GreetingAttempt"("purpose", "localDate", "deviceHash");

-- AddForeignKey
ALTER TABLE "GreetingWindow" ADD CONSTRAINT "GreetingWindow_campaignId_fkey" FOREIGN KEY ("campaignId") REFERENCES "NotificationCampaign"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "GreetingAttempt" ADD CONSTRAINT "GreetingAttempt_slot_fkey" FOREIGN KEY ("slot") REFERENCES "GreetingWindow"("slot") ON DELETE RESTRICT ON UPDATE CASCADE;

