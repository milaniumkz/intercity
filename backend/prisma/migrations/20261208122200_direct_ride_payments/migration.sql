CREATE TABLE "DriverPaymentDetails" (
  "driverId" TEXT PRIMARY KEY REFERENCES "DriverProfile"("id") ON DELETE CASCADE ON UPDATE CASCADE,
  "kaspiPhone" TEXT,
  "halykPhone" TEXT,
  "kaspiPayUrl" TEXT
);

ALTER TABLE "IntercityRequest" ADD COLUMN "bonusUsedAmount" DOUBLE PRECISION NOT NULL DEFAULT 0;

INSERT INTO "AppSettings" ("id", "key", "value", "updatedAt") VALUES
  ('payment-mode-referral-only', 'referralPayoutOnly', 'true', CURRENT_TIMESTAMP),
  ('driver-daily-promotion-toggle', 'driverDailyPromotionEnabled', 'false', CURRENT_TIMESTAMP)
ON CONFLICT ("key") DO NOTHING;
