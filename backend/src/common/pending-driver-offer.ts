import { BadRequestException } from '@nestjs/common';
import { Prisma } from '@prisma/client';

export const INTERCITY_OFFER_WINDOW_MS = 30_000;

export function pendingMarketOfferWhere(driverUserId: string, now: Date): Prisma.IntercityOfferWhereInput {
    return {
        driverId: driverUserId,
        status: 'PENDING',
        request: { status: 'OPEN' },
        OR: [
            { isDirect: true },
            { request: { requestType: { not: 'INTERCITY' } } },
            { updatedAt: { gt: new Date(now.getTime() - INTERCITY_OFFER_WINDOW_MS) } },
        ],
    };
}

// Call under the shared dispatch/accounting transaction lock before writing an offer.
export async function requireNoOtherDriverOffer(
    tx: Prisma.TransactionClient,
    driver: { id: string; userId: string },
    currentMarketRequestId?: string,
): Promise<void> {
    const now = new Date();
    const cityOffer = await tx.orderOffer.findFirst({
        where: { driverId: driver.id, status: 'PENDING', expiresAt: { gt: now }, order: { status: 'SEARCHING_DRIVER' } },
        select: { id: true },
    });
    const marketOffer = await tx.intercityOffer.findFirst({
        where: {
            ...pendingMarketOfferWhere(driver.userId, now),
            ...(currentMarketRequestId ? { requestId: { not: currentMarketRequestId } } : {}),
        },
        select: { id: true },
    });
    if (cityOffer || marketOffer) throw new BadRequestException('Дождитесь ответа на предыдущее предложение или отзовите его');
}
