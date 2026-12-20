ALTER TABLE "IntercityRequest" ADD COLUMN "nearbyNotifiedAt" TIMESTAMP(3);
CREATE INDEX "IntercityRequest_nearby_notification_idx"
    ON "IntercityRequest"("requestType", "status", "nearbyNotifiedAt", "date");
