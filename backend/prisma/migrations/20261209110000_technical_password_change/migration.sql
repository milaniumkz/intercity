ALTER TABLE "TechAccount" ADD COLUMN "mustChangePassword" BOOLEAN NOT NULL DEFAULT false;
ALTER TABLE "TechAccount" ADD COLUMN "temporaryPasswordExpiresAt" TIMESTAMP(3);
ALTER TABLE "User" ADD COLUMN "temporaryPasswordExpiresAt" TIMESTAMP(3);
ALTER TABLE "TechAccount" ADD COLUMN "loginPhone" TEXT;
CREATE UNIQUE INDEX "TechAccount_loginPhone_key" ON "TechAccount"("loginPhone");
