import { BadRequestException } from '@nestjs/common';
import { Order, Prisma } from '@prisma/client';
import { consumeLockedBonus, moneyField } from './currency';
import { russiaCommissionPromotionActive } from './russia-commission-promotion';

export async function debitOrderCommission(
    tx: Prisma.TransactionClient,
    order: Pick<Order, 'id' | 'currency' | 'commissionAmount' | 'price'>,
    driverUserId: string,
    accepting: boolean,
) {
    const field = moneyField(order.currency);
    await tx.wallet.updateMany({ where: { userId: driverUserId }, data: { [field]: { increment: 0 } } });
    const idempotencyKey = `order-commission:${order.id}:driver:${driverUserId}`;
    if (await tx.walletTransaction.findFirst({ where: { idempotencyKey }, select: { id: true } })) return;
    if (await russiaCommissionPromotionActive(tx, order.currency)) {
        if (order.commissionAmount !== 0) await tx.order.update({ where: { id: order.id }, data: { commissionAmount: 0 } });
        order.commissionAmount = 0;
        return;
    }

    let amount = order.commissionAmount;
    if (amount == null || amount < 0) {
        const setting = await tx.appSettings.findUnique({ where: { key: 'orderCommissionPercent' } });
        amount = Math.round(order.price * Number(setting?.value ?? '10')) / 100;
    }
    if (!Number.isFinite(amount) || amount <= 0) return;
    const wallet = await tx.wallet.findUnique({ where: { userId: driverUserId } });
    if (accepting && (!wallet || wallet[field] < amount)) {
        throw new BadRequestException('Недостаточно средств на балансе для комиссии');
    }
    if (!wallet) return;

    if (amount !== order.commissionAmount) {
        await tx.order.update({ where: { id: order.id }, data: { commissionAmount: amount } });
    }
    await tx.wallet.update({ where: { id: wallet.id }, data: { [field]: { decrement: amount } } });
    await consumeLockedBonus(tx, wallet.id, order.currency, amount);
    await tx.walletTransaction.create({
        data: {
            walletId: wallet.id,
            type: 'ORDER_COMMISSION_DEBIT',
            direction: 'DEBIT',
            balanceSource: 'MONEY',
            amount,
            currency: order.currency,
            actorUserId: driverUserId,
            orderId: order.id,
            idempotencyKey,
            note: accepting ? 'Комиссия за принятие заказа' : 'Комиссия за выполненный заказ',
        },
    });
}
