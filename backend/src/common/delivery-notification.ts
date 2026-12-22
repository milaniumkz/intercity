import type { IntercityRequest } from '@prisma/client';
import { PrismaService } from '../prisma.service';
import { PushService } from '../notifications/push.service';
import { driverPerformance } from './driver-performance';
import { routeMatchesRequestSchedule } from './driver-route-schedule';
import { driverHomeCity, marketSummary, marketTitle, sendMarketPushes } from './driver-market-push';
import { intercityRouteCityKey, intercityRouteEndpointFilters, intercityRouteEndpointsMatch } from './intercity-route-city';
import { intercityOriginPositionBounds, intercityPositionMaxAgeMs, matchesIntercityOrigin } from './intercity-origin-expansion';

type DeliveryDriver = {
    userId: string;
    acceptDelivery: boolean;
    status: string;
    user?: { city?: { name: string } | null };
    online?: (Parameters<typeof matchesIntercityOrigin>[2] & { city?: { name: string } | null }) | null;
    intercityRoutes?: Array<Parameters<typeof matchesIntercityOrigin>[1][number] & {
        isActive: boolean; seatsAvailable: number;
    }>;
};

export function deliveryDriverEligible(profile: DeliveryDriver, request: IntercityRequest, now = new Date()) {
    if (!profile.acceptDelivery || !['ACTIVE', 'APPROVED'].includes(profile.status) ||
        profile.userId === request.passengerId || driverPerformance(profile, now).activity.blocked) return false;
    const city = intercityRouteCityKey(profile.online?.city?.name ?? profile.user?.city?.name);
    return (!!city && city === intercityRouteCityKey(request.fromCity)) ||
        matchesIntercityOrigin(request, [], profile.online ?? null, now) ||
        (request.requestType !== 'DELIVERY_CITY' && (profile.intercityRoutes ?? []).some(route =>
            route.isActive && route.seatsAvailable > 0 && intercityRouteEndpointsMatch(route, request) &&
            routeMatchesRequestSchedule(route, request, now)));
}

export async function notifyDeliveryDrivers(prisma: PrismaService, push: PushService, request: IntercityRequest) {
    if (!request.requestType.startsWith('DELIVERY') || !push?.sendToUser) return;
    const now = new Date();
    const nearby = intercityOriginPositionBounds(request);
    const intercity = request.requestType !== 'DELIVERY_CITY';
    const routeFilter = {
        isActive: true,
        seatsAvailable: { gt: 0 },
        AND: [
            { OR: intercityRouteEndpointFilters(request, 'from') },
            { OR: intercityRouteEndpointFilters(request, 'to') },
        ],
    };
    const profiles = await prisma.driverProfile.findMany({
        where: {
            acceptDelivery: true, orderDiscoveryPush: true, status: { in: ['ACTIVE', 'APPROVED'] },
            userId: { not: request.passengerId },
            user: { blockedAt: null, pushToken: { not: null } },
            OR: [
                ...driverHomeCity(request.fromCity),
                ...(nearby ? [{ online: {
                    lastLat: nearby.lat, lastLng: nearby.lng,
                    lastLocationAt: { gte: new Date(now.getTime() - intercityPositionMaxAgeMs) },
                } }] : []),
                ...(intercity ? [{ intercityRoutes: { some: routeFilter } }] : []),
            ],
        },
        include: {
            serviceStats: true,
            user: { select: { city: { select: { name: true } } } },
            online: { include: { city: { select: { name: true } } } },
            intercityRoutes: { where: routeFilter },
        },
    });
    const recipients = profiles.filter(profile => deliveryDriverEligible(profile, request, now));
    const destination = intercity ? ` → ${request.toCity}` : '';
    const sent = await sendMarketPushes(push, recipients, {
        title: marketTitle(`${request.fromCity}${destination}: доставка`, request.price, request.currency),
        body: marketSummary(request.fromManualAddress ?? request.fromAddressLabel ?? request.fromCity,
            request.toManualAddress ?? request.toAddressLabel ?? request.toCity,
            request.price, request.currency, !request.noBargain, request.noBargain),
        data: { type: 'delivery_available', requestId: request.id, route: '/driver/trip-create' },
    });
    if (sent) await prisma.intercityRequest.updateMany({ where: { id: request.id, marketPushSentAt: null }, data: { marketPushSentAt: new Date() } });
}
