ALTER TABLE "DriverProfile" ADD COLUMN "orderDiscoveryPush" BOOLEAN NOT NULL DEFAULT TRUE;
ALTER TABLE "Order" ADD COLUMN "marketPushSentAt" TIMESTAMP(3);
ALTER TABLE "IntercityRequest" ADD COLUMN "marketPushSentAt" TIMESTAMP(3);
