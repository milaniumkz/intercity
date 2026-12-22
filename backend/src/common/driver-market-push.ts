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

function marketFare(price: number, currency: string) {
    return `${price.toLocaleString('ru-RU')} ${currency === 'RUB' ? '₽' : '₸'}`;
}

export function marketTitle(label: string, price: number, currency: string) {
    return `${label} · ${marketFare(price, currency)}`;
}

export function marketSummary(from: string, to: string, price: number, currency: string, allowPriceOffer: boolean, noBargain = false) {
    const fare = marketFare(price, currency);
    const action = noBargain ? 'Без торга.' : allowPriceOffer
        ? 'Примите цену или предложите свою.' : 'Откройте заказ, чтобы откликнуться.';
    return `${from} → ${to}. Цена: ${fare}. ${action}`;
}

export async function sendMarketPushes(
    push: PushService,
    drivers: Array<{ userId: string }>,
    payload: Parameters<PushService['sendToUser']>[1],
) {
    let accepted = false;
    for (let index = 0; index < drivers.length; index += 8) {
        const results = await Promise.allSettled(drivers.slice(index, index + 8).map(driver => push.sendToUser(driver.userId, payload)));
        accepted = results.some(result => result.status === 'fulfilled' && result.value === true) || accepted;
    }
    return accepted;
}

export async function notifyCityOrderDrivers(prisma: PrismaService, push: PushService, order: Order) {
    const mode = orderMode(order);
    if (!mode || !order.cityId || !push?.sendToUser) return;
    const [current, invited] = await Promise.all([
        prisma.order.findUnique({
            where: { id: order.id }, select: { status: true, driverId: true, dispatchDriverId: true, city: { select: { name: true } } },
        }),
        prisma.orderAuctionInvitation.findMany({
            where: { orderId: order.id, status: 'PENDING', expiresAt: { gt: new Date() } },
            select: { driverId: true },
        }),
    ]);
    if (!current || current.driverId || !['CREATED', 'SEARCHING_DRIVER'].includes(current.status)) return;

    const drivers = await prisma.driverProfile.findMany({
        where: {
            ...mode, orderDiscoveryPush: true, status: { in: approvedDrivers },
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
    const kind = order.mode === 'CARGO' ? 'Грузовой заказ' : order.mode === 'DELIVERY' ? 'Доставка' : 'Поездка';
    const sent = await sendMarketPushes(push, drivers.filter(driver => !driverPerformance(driver).activity.blocked), {
        title: marketTitle(current.city?.name ? `${current.city.name}: ${kind}` : kind, order.price, order.currency),
        body: marketSummary(order.fromAddress, order.toAddress, order.price, order.currency,
            order.priceSource === 'DRIVER_OFFER' && !order.noBargain, order.noBargain),
        data: { type: 'market_order_available', orderId: order.id, route: '/driver/home' },
    });
    if (sent) await prisma.order.updateMany({ where: { id: order.id, marketPushSentAt: null }, data: { marketPushSentAt: new Date() } });
}

export async function notifyCityMarketDrivers(prisma: PrismaService, push: PushService, request: IntercityRequest) {
    if (request.requestType !== 'CITY_AUCTION' || !push?.sendToUser) return;
    const drivers = await prisma.driverProfile.findMany({
        where: {
            acceptCityAuction: true, orderDiscoveryPush: true, status: { in: approvedDrivers },
            userId: { not: request.passengerId },
            user: { blockedAt: null, pushToken: { not: null } },
            OR: driverHomeCity(request.fromCity),
        },
        include: { serviceStats: true },
    });
    const sent = await sendMarketPushes(push, drivers.filter(driver => !driverPerformance(driver).activity.blocked), {
        title: marketTitle(`${request.fromCity}: поездка`, request.price, request.currency),
        body: marketSummary(request.fromManualAddress ?? request.fromAddressLabel ?? request.fromCity,
            request.toManualAddress ?? request.toAddressLabel ?? request.toCity,
            request.price, request.currency, !request.noBargain, request.noBargain),
        data: { type: 'market_order_available', orderId: request.id, route: '/driver/home' },
    });
    if (sent) await prisma.intercityRequest.updateMany({ where: { id: request.id, marketPushSentAt: null }, data: { marketPushSentAt: new Date() } });
}
