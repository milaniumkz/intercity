ALTER TABLE "User" ADD COLUMN "adminLoginPhone" TEXT;
CREATE UNIQUE INDEX "User_adminLoginPhone_key" ON "User"("adminLoginPhone");
