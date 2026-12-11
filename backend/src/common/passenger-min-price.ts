import { BadRequestException } from '@nestjs/common';
import type { Prisma } from '@prisma/client';

export const PASSENGER_MIN_PRICE_KZT_KEY = 'passengerMinPriceKzt';
const DEFAULT_PASSENGER_MIN_PRICE_KZT = 500;

export function isPassengerMinPriceKzt(value: string | undefined): boolean {
    return value !== undefined && /^\d+$/.test(value) && Number(value) > 0 && Number(value) <= 10_000_000;
}

export function passengerMinPriceKzt(value?: string): number {
    return isPassengerMinPriceKzt(value) ? Number(value) : DEFAULT_PASSENGER_MIN_PRICE_KZT;
}

export async function readPassengerMinPrice(db: Pick<Prisma.TransactionClient, 'appSettings'>, currency: string): Promise<number> {
    if (currency !== 'KZT') return 0;
    const setting = await db.appSettings.findUnique({ where: { key: PASSENGER_MIN_PRICE_KZT_KEY } });
    return passengerMinPriceKzt(setting?.value);
}

export async function requirePassengerMinPrice(db: Pick<Prisma.TransactionClient, 'appSettings'>, currency: string, price: number): Promise<void> {
    const minimum = await readPassengerMinPrice(db, currency);
    if (price < minimum) throw new BadRequestException(`Минимальная цена заказа — ${minimum} ₸`);
}
