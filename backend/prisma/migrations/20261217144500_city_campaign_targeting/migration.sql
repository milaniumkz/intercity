ALTER TABLE "NotificationCampaign" ADD COLUMN "targeting" JSONB;

UPDATE "User" u SET "cityId" = location."cityId"
FROM "DriverProfile" driver JOIN "DriverOnline" location ON location."driverId" = driver.id
WHERE u.id = driver."userId" AND u."cityId" IS NULL AND u.role <> 'ADMIN' AND location."cityId" IS NOT NULL;

WITH latest AS (
  SELECT DISTINCT ON ("passengerId") "passengerId", "cityId"
  FROM "Order" WHERE "cityId" IS NOT NULL ORDER BY "passengerId", "createdAt" DESC, id DESC
)
UPDATE "User" u SET "cityId" = latest."cityId" FROM latest
WHERE u.id = latest."passengerId" AND u."cityId" IS NULL AND u.role <> 'ADMIN';
