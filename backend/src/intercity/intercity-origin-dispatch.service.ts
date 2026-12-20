import { Injectable, Logger, OnModuleDestroy, OnModuleInit } from '@nestjs/common';
import type { Prisma } from '@prisma/client';
import { driverPerformance } from '../common/driver-performance';
import { routeMatchesRequestSchedule } from '../common/driver-route-schedule';
import {
    intercityExpansionDelayMs, intercityOriginPositionBounds, intercityPositionMaxAgeMs, matchesIntercityOrigin,
} from '../common/intercity-origin-expansion';
import { intercityRouteEndpointFilters, intercityRouteEndpointsMatch } from '../common/intercity-route-city';
import { PushService } from '../notifications/push.service';
import { PrismaService } from '../prisma.service';
import { RealtimeService } from '../realtime/realtime.service';

@Injectable()
export class IntercityOriginDispatchService implements OnModuleInit, OnModuleDestroy {
    private readonly logger = new Logger(IntercityOriginDispatchService.name);
    private timer?: ReturnType<typeof setInterval>;
    private running = false;

    constructor(
        private readonly prisma: PrismaService,
        private readonly push: PushService,
        private readonly realtime: RealtimeService,
    ) {}

    onModuleInit() {
        if (process.env.NODE_ENV === 'test') return;
        this.timer = setInterval(() => void this.tick(), 30_000);
        this.timer.unref();
    }

    onModuleDestroy() {
        clearInterval(this.timer);
    }

    private async tick() {
        if (this.running) return;
        this.running = true;
        try {
            const now = new Date();
            const due: Prisma.IntercityRequestWhereInput = {
                requestType: 'INTERCITY',
                status: 'OPEN',
                originExpandedAt: null,
                date: { gt: now },
                createdAt: { lte: new Date(now.getTime() - intercityExpansionDelayMs) },
                offers: { none: { status: { notIn: ['INVITED', 'INVITE_DECLINED'] } } },
            };
            const requests = await this.prisma.intercityRequest.findMany({
                where: due, select: { id: true }, orderBy: { createdAt: 'asc' }, take: 30,
            });
            let changed = false;
            for (const { id } of requests) {
                changed = await this.expand(id, due, now) || changed;
            }
            if (changed) this.realtime.publish({ type: 'intercity.requests.changed', entity: 'system', at: now.toISOString() });
            await this.sendAlerts();
        } catch {
            this.logger.warn('Intercity origin dispatch will retry');
        } finally {
            this.running = false;
        }
    }

    private expand(id: string, due: Prisma.IntercityRequestWhereInput, now: Date) {
        return this.prisma.$transaction(async tx => {
            await tx.$executeRaw`SELECT id FROM "IntercityRequest" WHERE id=${id} FOR UPDATE`;
            const request = await tx.intercityRequest.findFirst({ where: { ...due, id } });
            if (!request) return false;

            const routeFilter = {
                isActive: true, seatsAvailable: { gt: 0 },
                OR: intercityRouteEndpointFilters(request, 'from'),
            };
            const nearby = intercityOriginPositionBounds(request);
            const drivers = await tx.driverProfile.findMany({
                where: {
                    status: { in: ['ACTIVE', 'APPROVED'] },
                    acceptIntercity: true,
                    userId: { not: request.passengerId },
                    user: { blockedAt: null, pushToken: { not: null } },
                    OR: [
                        { intercityRoutes: { some: routeFilter } },
                        ...(nearby ? [{ online: {
                            lastLat: nearby.lat,
                            lastLng: nearby.lng,
                            lastLocationAt: { gte: new Date(now.getTime() - intercityPositionMaxAgeMs) },
                        } }] : []),
                    ],
                },
                include: { intercityRoutes: { where: routeFilter }, online: true, serviceStats: true },
            });
            const data = drivers.filter(driver => {
                if (driverPerformance(driver, now).activity.blocked ||
                    !matchesIntercityOrigin(request, driver.intercityRoutes, driver.online, now)) return false;
                const exactRoutes = driver.intercityRoutes.filter(route => routeMatchesRequestSchedule(route, request, now) &&
                    intercityRouteEndpointsMatch(route, request));
                return !exactRoutes.length || exactRoutes.some(route => route.seatsAvailable >= request.seats);
            }).map(driver => ({ requestId: id, driverUserId: driver.userId }));
            if (data.length) await tx.intercityOriginAlert.createMany({ data });
            await tx.intercityRequest.update({ where: { id }, data: { originExpandedAt: now } });
            return true;
        });
    }

    private async sendAlerts() {
        const now = new Date();
        const pending: Prisma.IntercityOriginAlertWhereInput = {
            sentAt: null, dismissedAt: null, attempts: { lt: 3 },
            OR: [{ attemptedAt: null }, { attemptedAt: { lt: new Date(now.getTime() - 60_000) } }],
            request: { status: 'OPEN', date: { gt: now } },
        };
        const alerts = await this.prisma.intercityOriginAlert.findMany({
            where: pending, take: 100, orderBy: [{ requestId: 'asc' }, { driverUserId: 'asc' }],
            include: { request: { select: { fromCity: true, toCity: true } } },
        });
        for (let index = 0; index < alerts.length; index += 10) {
            await Promise.all(alerts.slice(index, index + 10).map(async alert => {
                const { requestId, driverUserId, request } = alert;
                const claim = await this.prisma.intercityOriginAlert.updateMany({
                    where: { ...pending, requestId, driverUserId },
                    data: { attemptedAt: new Date(), attempts: { increment: 1 } },
                });
                if (!claim.count) return;
                const sent = await this.push.sendToUser(driverUserId, {
                    title: 'Междугородний заказ рядом',
                    body: `${request.fromCity} → ${request.toCity}. Откройте заявку, чтобы откликнуться.`,
                    data: { type: 'intercity_invitation', orderId: requestId, route: '/driver/home?feed=intercity' },
                }).catch(() => false);
                if (sent) await this.prisma.intercityOriginAlert.update({
                    where: { requestId_driverUserId: { requestId, driverUserId } },
                    data: { sentAt: new Date() },
                });
            }));
        }
    }
}
