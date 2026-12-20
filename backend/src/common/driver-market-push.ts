import type { IntercityRequest, Order, Prisma } from '@prisma/client';
import { PushService } from '../notifications/push.service';
import { PrismaService } from '../prisma.service';
import { driverPerformance } from './driver-performance';
import { intercityRouteCityFilters } from './intercity-route-city';

const approvedDrivers = ['ACTIVE', 'APPROVED'];

export function driverHomeCity(name: string): Prisma.DriverProfileWhereInput[] {
    const city = { OR: intercityRouteCityFilters(name).map(filter => ({ name: filter })) };
    return [
        { online: { city } },
        { AND: [{ OR: [{ online: null }, { online: { cityId: null } }] }, { user: { city } }] },
    ];
}

function orderMode(order: Order) {
    if (order.mode === 'CARGO') return { acceptCargo: true };
    if (order.mode === 'DELIVERY') return { acceptDelivery: true };
    if (order.mode !== 'CITY') return null;
    return order.requestType === 'CITY_AUCTION' ? { acceptCityAuction: true } : { acceptCityFixed: true };
}

export function marketSummary(from: string, to: string, price: number, currency: string, allowPriceOffer: boolean) {
    const fare = `${price.toLocaleString('ru-RU')} ${currency === 'RUB' ? '₽' : '₸'}`;
    const action = allowPriceOffer ? 'Примите цену или предложите свою.' : 'Откройте заказ, чтобы откликнуться.';
    return `${from} → ${to}. Цена: ${fare}. ${action}`;
}

export async function sendMarketPushes(
    push: PushService,
    drivers: Array<{ userId: string }>,
    payload: Parameters<PushService['sendToUser']>[1],
) {
    for (let index = 0; index < drivers.length; index += 8) {
        await Promise.allSettled(drivers.slice(index, index + 8).map(driver => push.sendToUser(driver.userId, payload)));
    }
}

export async function notifyCityOrderDrivers(prisma: PrismaService, push: PushService, order: Order) {
    const mode = orderMode(order);
    if (!mode || !order.cityId || !push?.sendToUser) return;
    const [current, invited] = await Promise.all([
        prisma.order.findUnique({
            where: { id: order.id }, select: { status: true, driverId: true, dispatchDriverId: true },
        }),
        prisma.orderAuctionInvitation.findMany({
            where: { orderId: order.id, status: 'PENDING', expiresAt: { gt: new Date() } },
            select: { driverId: true },
        }),
    ]);
    if (!current || current.driverId || !['CREATED', 'SEARCHING_DRIVER'].includes(current.status)) return;

    const drivers = await prisma.driverProfile.findMany({
        where: {
            ...mode, status: { in: approvedDrivers },
            userId: { not: order.passengerId },
            user: { blockedAt: null, pushToken: { not: null } },
            id: { notIn: [...invited.map(row => row.driverId), ...(current.dispatchDriverId ? [current.dispatchDriverId] : [])] },
            OR: [
                { online: { cityId: order.cityId } },
                { AND: [{ OR: [{ online: null }, { online: { cityId: null } }] }, { user: { cityId: order.cityId } }] },
            ],
        },
        include: { serviceStats: true },
    });
    await sendMarketPushes(push, drivers.filter(driver => !driverPerformance(driver).activity.blocked), {
        title: order.mode === 'CARGO' ? 'Грузовой заказ в вашем городе' :
            order.mode === 'DELIVERY' ? 'Доставка в вашем городе' : 'Новый заказ в вашем городе',
        body: marketSummary(order.fromAddress, order.toAddress, order.price, order.currency,
            order.priceSource === 'DRIVER_OFFER' && !order.noBargain),
        data: { type: 'market_order_available', orderId: order.id, route: '/driver/home' },
    });
}

export async function notifyCityMarketDrivers(prisma: PrismaService, push: PushService, request: IntercityRequest) {
    if (request.requestType !== 'CITY_AUCTION' || !push?.sendToUser) return;
    const drivers = await prisma.driverProfile.findMany({
        where: {
            acceptCityAuction: true, status: { in: approvedDrivers },
            userId: { not: request.passengerId },
            user: { blockedAt: null, pushToken: { not: null } },
            OR: driverHomeCity(request.fromCity),
        },
        include: { serviceStats: true },
    });
    await sendMarketPushes(push, drivers.filter(driver => !driverPerformance(driver).activity.blocked), {
        title: 'Новый заказ в вашем городе',
        body: marketSummary(request.fromManualAddress ?? request.fromAddressLabel ?? request.fromCity,
            request.toManualAddress ?? request.toAddressLabel ?? request.toCity,
            request.price, request.currency, !request.noBargain),
        data: { type: 'market_order_available', orderId: request.id, route: '/driver/home' },
    });
}
