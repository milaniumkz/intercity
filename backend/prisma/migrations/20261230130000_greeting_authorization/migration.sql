-- AlterTable
ALTER TABLE "GreetingWindow" ADD COLUMN     "authorizationId" TEXT;

-- CreateTable
CREATE TABLE "GreetingAuthorization" (
    "runId" TEXT NOT NULL,
    "nonceHash" TEXT NOT NULL,
    "actorId" TEXT NOT NULL,
    "release" TEXT NOT NULL,
    "revision" TEXT NOT NULL,
    "scope" TEXT NOT NULL,
    "approvedAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "expiresAt" TIMESTAMPTZ(3) NOT NULL,
    "revokedAt" TIMESTAMPTZ(3),

    CONSTRAINT "GreetingAuthorization_pkey" PRIMARY KEY ("runId")
);

-- CreateTable
CREATE TABLE "GreetingOperatorLog" (
    "id" TEXT NOT NULL,
    "runId" TEXT NOT NULL,
    "action" TEXT NOT NULL,
    "target" TEXT NOT NULL,
    "details" JSONB NOT NULL,
    "createdAt" TIMESTAMPTZ(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "GreetingOperatorLog_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "GreetingAuthorization_nonceHash_key" ON "GreetingAuthorization"("nonceHash");

-- CreateIndex
CREATE UNIQUE INDEX "GreetingOperatorLog_runId_action_target_key" ON "GreetingOperatorLog"("runId", "action", "target");

-- AddForeignKey
ALTER TABLE "GreetingWindow" ADD CONSTRAINT "GreetingWindow_authorizationId_fkey" FOREIGN KEY ("authorizationId") REFERENCES "GreetingAuthorization"("runId") ON DELETE RESTRICT ON UPDATE CASCADE;
