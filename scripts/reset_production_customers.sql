BEGIN;

CREATE TEMP TABLE reset_customers ON COMMIT DROP AS
SELECT "id", "refCode" FROM "User" WHERE "role" <> 'ADMIN';

CREATE TEMP TABLE reset_targets ON COMMIT DROP AS
SELECT "id" FROM reset_customers
UNION SELECT "id" FROM "DriverProfile"
UNION SELECT "id" FROM "Order"
UNION SELECT "id" FROM "IntercityRequest"
UNION SELECT "id" FROM "RideSharingTrip"
UNION SELECT "id" FROM "Complaint"
UNION SELECT "id" FROM "TripVerification"
UNION SELECT "id" FROM "Wallet"
UNION SELECT "id" FROM "WalletTransaction"
UNION SELECT "id" FROM "TopupRequest"
UNION SELECT "id" FROM "PayoutRequest"
UNION SELECT "id" FROM "TripCardPayment";

CREATE TEMP TABLE reset_admins ON COMMIT DROP AS
SELECT "id" FROM "User" WHERE "role" = 'ADMIN';

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM reset_admins) THEN
    RAISE EXCEPTION 'Expected at least one administrator';
  END IF;
END $$;

DELETE FROM "RecoveryIdentity" WHERE "userId" IN (SELECT "id" FROM reset_customers);
DELETE FROM "RecoveryProof" WHERE "userId" IN (SELECT "id" FROM reset_customers)
  OR "resultUserId" IN (SELECT "id" FROM reset_customers);
DELETE FROM "WhatsappCode" WHERE "userId" IN (SELECT "id" FROM reset_customers);
DELETE FROM "RefreshToken" WHERE "userId" IN (SELECT "id" FROM reset_customers);
DELETE FROM "AdminUserRole" WHERE "userId" IN (SELECT "id" FROM reset_customers);
DELETE FROM "AdminAuditLog" WHERE "adminId" IN (SELECT "id" FROM reset_customers)
  OR "targetId" IN (SELECT "id" FROM reset_targets);
DELETE FROM "TechEvent" WHERE "userId" IN (SELECT "id" FROM reset_customers)
  OR "actorId" IN (SELECT "id" FROM reset_customers) OR "objectId" IN (SELECT "id" FROM reset_targets);
DELETE FROM "TechFile" WHERE "userId" IN (SELECT "id" FROM reset_customers)
  OR "objectId" IN (SELECT "id" FROM reset_targets);
DELETE FROM "AdminAttention" WHERE "category" IN
  ('driver', 'identity-failed', 'identity-review', 'topup', 'topup-completed', 'payout', 'complaint', 'trip-review')
  OR "sourceId" IN (SELECT "id" FROM reset_targets);

-- Keep configuration, administrative history unrelated to customers, and administrator access.
TRUNCATE
  "Order", "OrderOffer", "OrderAuctionInvitation", "OrderChatMessage", "RideEvent",
  "IntercityRequest", "IntercityOffer", "IntercityChatMessage", "IntercityRoutePriorityWindow",
  "RideSharingTrip", "RideSharingBooking", "TripVerification", "TripCardPayment", "CardPaymentAttempt",
  "DriverProfile", "DriverPaymentDetails", "DriverOnline", "DriverRating", "DriverPriorityFlags", "DriverServiceStats",
  "DriverActivityEvent", "DriverPartnerFuelBonus", "DriverDailyParticipation", "DriverIntercityRoute",
  "Vehicle", "Complaint", "PromoUsage", "Wallet", "WalletTransaction", "TopupRequest", "PayoutRequest",
  "SavedPaymentCard", "CardBinding", "VtbSandboxPayment", "TaxProfile", "TaxAccountingIdentity",
  "TaxIncomeEntry", "TaxRemittance", "TaxPeriodBasis", "AccountDeletionFileJob";

UPDATE "User" SET "referredBy" = NULL WHERE "referredBy" IN (SELECT "refCode" FROM reset_customers);
DELETE FROM "User" WHERE "id" IN (SELECT "id" FROM reset_customers);

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM "User" WHERE "role" <> 'ADMIN') OR
     (SELECT count(*) FROM "User" WHERE "role" = 'ADMIN') <> (SELECT count(*) FROM reset_admins) THEN
    RAISE EXCEPTION 'Account verification failed';
  END IF;
END $$;

SELECT json_build_object(
  'admins', (SELECT count(*) FROM "User" WHERE "role" = 'ADMIN'),
  'settings', (SELECT count(*) FROM "AppSettings"),
  'customers', (SELECT count(*) FROM "User" WHERE "role" <> 'ADMIN'),
  'driverProfiles', (SELECT count(*) FROM "DriverProfile"),
  'orders', (SELECT count(*) FROM "Order"),
  'intercityRequests', (SELECT count(*) FROM "IntercityRequest"),
  'ridesharingTrips', (SELECT count(*) FROM "RideSharingTrip"),
  'wallets', (SELECT count(*) FROM "Wallet"),
  'walletTransactions', (SELECT count(*) FROM "WalletTransaction"),
  'tripPayments', (SELECT count(*) FROM "TripCardPayment"),
  'topups', (SELECT count(*) FROM "TopupRequest"),
  'payouts', (SELECT count(*) FROM "PayoutRequest")
);

COMMIT;
