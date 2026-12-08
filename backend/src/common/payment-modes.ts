import { BadRequestException } from '@nestjs/common';
import { Prisma } from '@prisma/client';

type SettingsReader = Pick<Prisma.TransactionClient, 'appSettings'>;

const keys = ['onlineCardPaymentsEnabled', 'legacyPayoutEnabled', 'manualKaspiPayoutEnabled'];
export const cardPaymentsPausedMessage = 'Онлайн-оплата картой временно отключена';

export async function paymentModes(db: SettingsReader) {
    const rows = await db.appSettings.findMany({ where: { key: { in: keys } } });
    const values = new Map(rows.map(row => [row.key, row.value]));
    return {
        onlineCardPaymentsEnabled: values.get(keys[0]) !== 'false',
        legacyPayoutEnabled: values.get(keys[1]) !== 'false',
        manualKaspiPayoutEnabled: values.get(keys[2]) === 'true',
    };
}

export async function requireOnlineCards(db: SettingsReader) {
    if (!(await paymentModes(db)).onlineCardPaymentsEnabled) throw new BadRequestException(cardPaymentsPausedMessage);
}
