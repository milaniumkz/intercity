ALTER TABLE "PayoutRequest"
  ADD COLUMN "kaspiPhone" TEXT,
  ADD COLUMN "recipientName" TEXT;

INSERT INTO "AppSettings" ("id", "key", "value", "updatedAt") VALUES
  ('payment-mode-online-card', 'onlineCardPaymentsEnabled', 'false', CURRENT_TIMESTAMP),
  ('payment-mode-legacy-payout', 'legacyPayoutEnabled', 'false', CURRENT_TIMESTAMP),
  ('payment-mode-kaspi-payout', 'manualKaspiPayoutEnabled', 'true', CURRENT_TIMESTAMP)
ON CONFLICT ("key") DO NOTHING;
