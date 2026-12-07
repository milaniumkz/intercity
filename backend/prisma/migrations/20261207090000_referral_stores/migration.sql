-- The public App Store entry is now available. Preserve customized store URLs.
INSERT INTO "AppSettings" ("id", "key", "value", "updatedAt")
VALUES (gen_random_uuid()::text, 'appStoreUrl', 'https://apps.apple.com/app/id6754872589', NOW())
ON CONFLICT ("key") DO UPDATE SET "value" = EXCLUDED."value", "updatedAt" = NOW()
WHERE "AppSettings"."value" = '';

INSERT INTO "AppSettings" ("id", "key", "value", "updatedAt")
VALUES (gen_random_uuid()::text, 'iosDistributionMode', 'appstore', NOW())
ON CONFLICT ("key") DO UPDATE SET "value" = EXCLUDED."value", "updatedAt" = NOW()
WHERE "AppSettings"."value" = 'web';

-- Do not send installs straight to Play until the referrer-capable build is live.
INSERT INTO "AppSettings" ("id", "key", "value", "updatedAt")
VALUES (gen_random_uuid()::text, 'androidInstallReferrerEnabled', 'false', NOW())
ON CONFLICT ("key") DO NOTHING;
