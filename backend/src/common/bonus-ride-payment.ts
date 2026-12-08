import { BadRequestException } from '@nestjs/common';
import { bonusField, moneyField } from './currency';

export function bonusPart(method: string, price: number, available: number) {
    if (method === 'CASH_BONUS') return Math.max(0, Math.min(price, Math.floor((available + 1e-9) * 100) / 100));
    if (available < price) throw new BadRequestException('Insufficient bonus balance');
    return price;
}

export async function lockPassengerBonusWallet(tx: any, userId: string, currency: string) {
    await tx.$executeRaw`SELECT id FROM "Wallet" WHERE "userId" = ${userId} FOR UPDATE`;
    const wallet = await tx.wallet.findUnique({ where: { userId } });
    return { wallet, available: wallet?.[bonusField(currency)] ?? 0 };
}

/** Convert a passenger's already-debited bonus fare into the driver's earned money. */
export async function settleBonusRidePayment(tx: any, kind: 'CITY' | 'INTERCITY', ride: any, driverUserId: string, gross: number) {
    if (ride.paymentMethod === 'CASH_BONUS' && !ride.bonusUsedAmount) return;
    if (ride.paymentMethod !== 'CASH_BONUS' && !ride.paidWithBonus && !['BONUS','BONUSES'].includes(ride.paymentMethod)) return;
    if (!Number.isFinite(gross) || gross <= 0) throw new BadRequestException('Некорректная бонусная оплата поездки');
    const link = kind === 'CITY' ? { orderId: ride.id } : { intercityRequestId: ride.id };
    const debit = await tx.walletTransaction.findFirst({where:{...link,type:kind === 'CITY' ? 'ORDER_BONUS_USED' : 'INTERCITY_OFFER_BONUS_USED',direction:'DEBIT',currency:ride.currency,wallet:{userId:ride.passengerId}}});
    const reimbursement = ride.paymentMethod === 'CASH_BONUS' ? Number(ride.bonusUsedAmount) : gross;
    if (!debit || reimbursement <= 0 || reimbursement > gross || Math.abs(debit.amount-reimbursement)>0.005) throw new BadRequestException('Не подтверждена бонусная оплата поездки');
    const key = `bonus-ride-payment:${kind}:${ride.id}:driver:${driverUserId}`;
    if (await tx.walletTransaction.findFirst({where:{idempotencyKey:key}})) return;
    const wallet = await tx.wallet.upsert({where:{userId:driverUserId},create:{userId:driverUserId},update:{}});
    await tx.wallet.update({where:{id:wallet.id},data:{[moneyField(ride.currency)]:{increment:reimbursement}}});
    await tx.walletTransaction.create({data:{...link,walletId:wallet.id,type:'RIDE_BONUS_PAYMENT_CREDIT',direction:'CREDIT',balanceSource:'MONEY',amount:reimbursement,currency:ride.currency,idempotencyKey:key,actorUserId:driverUserId,note:'Оплата завершённой поездки бонусами пассажира'}});
}
