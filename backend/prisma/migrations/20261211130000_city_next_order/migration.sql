ALTER TYPE "OrderStatus" ADD VALUE 'DRIVER_QUEUED';
ALTER TABLE "Order" ADD COLUMN "queuedAfterOrderId" TEXT;
CREATE UNIQUE INDEX "Order_queuedAfterOrderId_key" ON "Order"("queuedAfterOrderId");
