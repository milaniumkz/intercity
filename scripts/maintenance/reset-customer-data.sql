BEGIN;
SET LOCAL lock_timeout = '10s';

CREATE TEMP TABLE "PreservedAdmin" ON COMMIT DROP AS
SELECT id FROM "User" WHERE role = 'ADMIN';

DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM "PreservedAdmin") THEN
    RAISE EXCEPTION 'Refusing reset without an administrator';
  END IF;
END $$;

CREATE TEMP TABLE "RemovedEntity" (id text PRIMARY KEY) ON COMMIT DROP;
INSERT INTO "RemovedEntity"
SELECT id FROM "User" WHERE id NOT IN (SELECT id FROM "PreservedAdmin")
UNION SELECT id FROM "DriverProfile"
UNION SELECT id FROM "Order"
UNION SELECT id FROM "IntercityRequest"
UNION SELECT id FROM "RideSharingTrip"
UNION SELECT id FROM "Wallet"
UNION SELECT id FROM "TopupRequest"
UNION SELECT id FROM "PayoutRequest";

TRUNCATE
  "AccountDeletionFileJob", "AdminAttentionReceipt", "AdminAttention",
  "CardBinding", "CardPaymentAttempt", "Complaint", "DriverActivityEvent",
  "DriverDailyParticipation", "DriverIntercityRoute", "DriverOnline",
  "DriverPartnerFuelBonus", "DriverPriorityFlags", "DriverRating",
  "DriverServiceStats", "DriverProfile", "IntercityChatMessage",
  "IntercityOffer", "IntercityRoutePriorityWindow", "IntercityRequest",
  "NotificationDispatchJob", "NotificationCampaign", "OrderAuctionInvitation",
  "OrderChatMessage", "OrderOffer", "Order", "PayoutRequest", "PromoUsage",
  "RecoveryRevocation", "RideEvent", "RideSharingBooking", "RideSharingTrip",
  "SavedPaymentCard", "TaxAccountingIdentity", "TaxIncomeEntry",
  "TaxPeriodBasis", "TaxProfile", "TaxRemittance", "TopupRequest",
  "TripCardPayment", "TripVerification", "Vehicle", "VtbSandboxPayment",
  "WalletTransaction", "Wallet"
RESTRICT;

DELETE FROM "AdminAuditLog"
WHERE "adminId" NOT IN (SELECT id FROM "PreservedAdmin")
   OR "targetId" IN (SELECT id FROM "RemovedEntity")
   OR split_part("targetId", ':', 2) IN (SELECT id FROM "RemovedEntity")
   OR action ~ '^(user|driver|order|trip|payment|wallet|topup|payout|tax|identity|refund)\.';
DELETE FROM "TechEvent"
WHERE "userId" NOT IN (SELECT id FROM "PreservedAdmin")
   OR "objectId" IN (SELECT id FROM "RemovedEntity");
DELETE FROM "TechFile" WHERE "userId" NOT IN (SELECT id FROM "PreservedAdmin");
DELETE FROM "BiometricChallenge"
WHERE "userId" IS NULL OR "userId" NOT IN (SELECT id FROM "PreservedAdmin");
DELETE FROM "BiometricProfile" WHERE "userId" NOT IN (SELECT id FROM "PreservedAdmin");
DELETE FROM "RecoveryIdentity" WHERE "userId" NOT IN (SELECT id FROM "PreservedAdmin");
DELETE FROM "RecoveryProof"
WHERE ("userId" IS NULL OR "userId" NOT IN (SELECT id FROM "PreservedAdmin"))
  AND ("resultUserId" IS NULL OR "resultUserId" NOT IN (SELECT id FROM "PreservedAdmin"));
DELETE FROM "WhatsappCode" WHERE "userId" NOT IN (SELECT id FROM "PreservedAdmin");
DELETE FROM "RefreshToken" WHERE "userId" NOT IN (SELECT id FROM "PreservedAdmin");
DELETE FROM "AdminUserRole" WHERE "userId" NOT IN (SELECT id FROM "PreservedAdmin");

UPDATE "User" SET "referredBy" = NULL
WHERE "referredBy" IN (SELECT "refCode" FROM "User" WHERE role <> 'ADMIN');
DELETE FROM "User" WHERE role <> 'ADMIN';

INSERT INTO "AppSettings" (id, key, value, "updatedAt")
VALUES ('disable-kaspi-certification-account-provisioning',
        'disableKaspiCertificationAccountProvisioning', 'true', now())
ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, "updatedAt" = now();

DO $$
BEGIN
  IF EXISTS (SELECT FROM "User" WHERE role <> 'ADMIN')
    OR (SELECT count(*) FROM "User") <> (SELECT count(*) FROM "PreservedAdmin")
    OR EXISTS (SELECT FROM "DriverProfile")
    OR EXISTS (SELECT FROM "Order")
    OR EXISTS (SELECT FROM "IntercityRequest")
    OR EXISTS (SELECT FROM "RideSharingTrip") THEN
    RAISE EXCEPTION 'Reset verification failed';
  END IF;
END $$;

COMMIT;

SELECT count(*) FILTER (WHERE role = 'ADMIN') AS administrators,
       count(*) FILTER (WHERE role <> 'ADMIN') AS other_users
FROM "User";
