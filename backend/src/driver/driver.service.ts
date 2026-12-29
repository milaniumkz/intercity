import { driverReviewDocuments } from '../common/driver-review-documents';
import { APP_UI_KEY, requireAppBookingEnabled } from '../common/app-ui-settings';
import { intercityRouteCityFilters, intercityRouteCityKey, intercityRouteEndpointFilters, intercityRouteEndpointsMatch } from '../common/intercity-route-city';
import { debitOrderCommission } from '../common/order-commission';
import { RUSSIA_COMMISSION_PROMOTION_KEY, russiaCommissionPromotionActive, russiaCommissionPromotionAt } from '../common/russia-commission-promotion';
import { CITY_NOTIFICATION_RADIUS_KM, cityOfferDistanceKm } from '../common/city-order-notification';
import { pendingMarketOfferWhere, requireNoOtherDriverOffer } from '../common/pending-driver-offer';
import { DRIVER_ORDER_FEED_LATITUDE_RANGE, DRIVER_ORDER_FEED_RADIUS_KM } from '../common/driver-order-feed';
import { directPaymentSelect, kaspiPayLink, transferPhone } from '../common/direct-ride-payment';
import { DriverPaymentDetailsDto } from './dto/driver.dto';
import { DRIVER_FIO_REQUIRED, normalizeDriverFio } from '../common/driver-fio';
import { CardPaymentsService } from '../payments/card-payments.service';
import {requireNoDuplicateDeparture} from '../common/intercity-departure-duplicate';
import { driverTaxChecksEnabled } from '../tax/driver-tax-mode';
import {routeRequestTimeRange, routeMatchesRequestSchedule} from '../common/driver-route-schedule';
import { intercityOriginPositionBounds, matchesIntercityOrigin, recentIntercityPosition } from '../common/intercity-origin-expansion';
import { Optional } from '@nestjs/common';
import { TechnicalService } from '../technical/technical.service';
import { ROUTE_TOP_POLICY_KEY, DEFAULT_ROUTE_TOP_POLICY, parseRouteTopPolicy, routeTopPrice, ensureRouteTopWindow, canSeePriorityRequest } from '../common/driver-route-top';
import { appendTripPoint } from '../common/trip-verification';
import { driverDailyBonusProgress, serviceDay } from '../common/driver-daily-bonus';
import { applyDriverActivity, driverOfferActivityKey } from '../common/driver-activity';
import { driverActivityEnabled, driverPerformance, DRIVER_ACTIVITY_RULES } from '../common/driver-performance';
import { AutoDispatchService } from '../orders/auto-dispatch.service';
import { currencyForCountry, moneyField, consumeLockedBonus } from '../common/currency';
import { Injectable, NotFoundException, BadRequestException } from '@nestjs/common';
import { promises as fs } from 'fs';
import { extname, join } from 'path';
import { PrismaService } from '../prisma.service';
import { CreateDriverProfileDto, UpdateLocationDto, SetOnlineDto, DriverDocsUploadUrlDto, CompleteDriverDocsDto, DriverIntercityRouteDto, PromoteDriverRouteDto } from './dto/driver.dto';
import { v4 as uuidv4 } from 'uuid';
import { GeoService } from '../geo/geo.service';
import { RealtimeService } from '../realtime/realtime.service';
import { clientUserSelect, orderPreviewUserSelect } from '../common/public-user-select';
import { PushService } from '../notifications/push.service';
import { TaxService } from '../tax/tax.service';
import { lockIncomeAccounting } from '../tax/tax-ledger';
import { canWorkInKazakhstan, isIndividual } from '../tax/tax-profile-policy';

@Injectable()
export class DriverService {
    constructor(
        private prisma: PrismaService,
        private geoService: GeoService,
        private realtimeService: RealtimeService,
        private pushService: PushService,
        private autoDispatchService: AutoDispatchService,
        private taxService: TaxService,
        @Optional() private technicalService?: TechnicalService,
        @Optional() private cardPayments?: CardPaymentsService,
    ) { }

    async createProfile(userId: string, dto: CreateDriverProfileDto) {
        return this.prisma.$transaction(async tx => {
            await tx.$executeRaw`SELECT id FROM "User" WHERE id=${userId} FOR UPDATE`;
            const existingProfile = await tx.driverProfile.findUnique({ where: { userId } });
            const rollout = await driverTaxChecksEnabled(tx);
            if (rollout && !dto.taxCountry && !existingProfile) throw new BadRequestException('Укажите страну налогового статуса');
            if (rollout && dto.taxCountry === 'KZ') {
                const tax = await tx.taxProfile.findUnique({ where: { userId } });
                if (!tax || tax.status === 'REJECTED') throw new BadRequestException('Выберите и сохраните статус: самозанятый, ИП или физическое лицо');
            }
            let fullName: string | null = null;
            if (!existingProfile || dto.fullName !== undefined) {
                const user = await tx.user.findUniqueOrThrow({ where: { id: userId } });
                fullName = normalizeDriverFio(dto.fullName ?? user.name);
                if (!fullName) throw new BadRequestException(DRIVER_FIO_REQUIRED);
            }
            await tx.user.update({
                where: { id: userId },
                data: { role: 'DRIVER', ...(fullName ? { name: fullName } : {}) },
            });

            if (existingProfile) {
                const carChanged = existingProfile.carModel !== dto.carModel ||
                    existingProfile.carNumber !== dto.carNumber;
                const preserveApproval = !carChanged && ['ACTIVE', 'APPROVED'].includes(existingProfile.status);
                return tx.driverProfile.update({
                    where: { userId },
                    data: {
                        carModel: dto.carModel,
                        carNumber: dto.carNumber,
                        ...(preserveApproval || existingProfile.status === 'REJECTED'
                            ? {} : { status: 'PENDING', rejectionReason: null, manuallyApprovedAt: null }),
                        ...(carChanged ? { vehicleClass: null } : {}),
                        ...this.driverAcceptModesData(dto),
                    },
                });
            }

            const profile = await tx.driverProfile.create({
                data: {
                    userId,
                    carModel: dto.carModel,
                    carNumber: dto.carNumber,
                    status: 'PENDING',
                    rejectionReason: null,
                    ...this.driverAcceptModesData(dto),
                },
            });

            // Create related records
            await tx.driverOnline.create({
                data: { driverId: profile.id, isOnline: false },
            });
            await tx.driverRating.create({
                data: { driverId: profile.id, ratingAvg: 5.0, ratingCount: 0 },
            });
            await tx.driverPriorityFlags.create({
                data: { driverId: profile.id, hasCheckers: false, hasBranding: false },
            });
            await tx.driverServiceStats.create({
                data: { driverId: profile.id },
            });
            await tx.driverPartnerFuelBonus.create({
                data: { driverId: profile.id },
            });

            return profile;
        });
    }

    async getPaymentDetails(userId: string) {
        const profile = await this.prisma.driverProfile.findUnique({
            where: { userId },
            select: { paymentDetails: { select: directPaymentSelect }, user: { select: { city: { select: { countryCode: true } } } } },
        });
        if (!profile) throw new NotFoundException('Анкета водителя не найдена');
        return {
            kaspiPhone: null, halykPhone: null, kaspiPayUrl: null,
            tbankPhone: null, sberPhone: null, vtbPhone: null,
            ...profile.paymentDetails,
            countryCode: profile.user.city?.countryCode ?? null,
        };
    }

    async updatePaymentDetails(userId: string, dto: DriverPaymentDetailsDto) {
        const profile = await this.prisma.driverProfile.findUnique({ where: { userId }, select: { id: true } });
        if (!profile) throw new NotFoundException('Анкета водителя не найдена');
        const data = {
            ...(dto.kaspiPhone !== undefined ? { kaspiPhone: transferPhone(dto.kaspiPhone) } : {}),
            ...(dto.halykPhone !== undefined ? { halykPhone: transferPhone(dto.halykPhone) } : {}),
            ...(dto.tbankPhone !== undefined ? { tbankPhone: transferPhone(dto.tbankPhone) } : {}),
            ...(dto.sberPhone !== undefined ? { sberPhone: transferPhone(dto.sberPhone) } : {}),
            ...(dto.vtbPhone !== undefined ? { vtbPhone: transferPhone(dto.vtbPhone) } : {}),
            ...(dto.kaspiPayUrl !== undefined ? { kaspiPayUrl: kaspiPayLink(dto.kaspiPayUrl) } : {}),
        };
        return this.prisma.driverPaymentDetails.upsert({
            where: { driverId: profile.id },
            create: { driverId: profile.id, ...data },
            update: data,
            select: directPaymentSelect,
        });
    }

    async updateServiceModes(userId: string, dto: Partial<CreateDriverProfileDto>) {
        const profile = await this.prisma.driverProfile.findUnique({where: {userId}, select: {id: true}});
        if (!profile) throw new NotFoundException('Профиль водителя не найден');
        return this.prisma.driverProfile.update({where: {id: profile.id}, data: this.driverAcceptModesData(dto)});
    }

    private driverAcceptModesData(dto: Partial<CreateDriverProfileDto>) {
        const data: Record<string, boolean> = {};
        for (const key of [
            'acceptCityFixed',
            'acceptCityAuction',
            'acceptIntercity',
            'acceptDelivery',
            'acceptCargo',
            'orderDiscoveryPush',
        ] as const) {
            if (typeof dto[key] === 'boolean') data[key] = dto[key]!;
        }
        return data;
    }

    private normalizeRouteCity(value: string) {
        return value.trim().replace(/\s+/g, ' ');
    }

    private routeKey(value: string) {
        return intercityRouteCityKey(value);
    }

    async getIntercityRoutes(driverUserId: string) {
        const profile=await this.prisma.driverProfile.findUnique({where:{userId:driverUserId},select:{id:true}});
        if(!profile) throw new NotFoundException('Driver profile not found');
        const routes=await this.prisma.driverIntercityRoute.findMany({where:{driverId:profile.id,isActive:true},orderBy:{createdAt:'desc'}});
        const policy=parseRouteTopPolicy((await this.prisma.appSettings.findUnique({where:{key:ROUTE_TOP_POLICY_KEY}}))?.value);
        return Promise.all(routes.map(async route=>{
            const currency=await this.geoService.departureCurrency(null,null,route.fromCity);
            return {...route,currency,topPrice:routeTopPrice(policy,currency),topDurationHours:policy.durationHours,firstAccessSeconds:policy.firstAccessSeconds};
        }));
    }

    async promoteIntercityRoute(driverUserId: string,routeId: string,dto: PromoteDriverRouteDto) {
        const route=await this.prisma.driverIntercityRoute.findFirst({where:{id:routeId,driver:{userId:driverUserId},isActive:true}});
        if(!route) throw new NotFoundException('Маршрут не найден');
        if (!routeRequestTimeRange(route)) throw new BadRequestException('Укажите будущую дату и время отправления перед поднятием маршрута в топ');
        const currency=await this.geoService.departureCurrency(null,null,route.fromCity);
        const result=await this.prisma.$transaction(async tx=>{
            await lockIncomeAccounting(tx);
            await tx.$executeRaw`SELECT id FROM "User" WHERE id=${driverUserId} FOR UPDATE`;
            await tx.$executeRaw`SELECT id FROM "DriverIntercityRoute" WHERE id=${routeId} FOR UPDATE`;
            const fresh=await tx.driverIntercityRoute.findFirst({where:{id:routeId,driver:{userId:driverUserId},isActive:true},include:{driver:{include:{serviceStats:true}}}});
            if(!fresh) throw new BadRequestException('Маршрут удалён или отключён. Обновите список маршрутов');
            if(!['ACTIVE','APPROVED'].includes(fresh.driver.status)) throw new BadRequestException('Профиль водителя ещё не одобрен. Дождитесь проверки в админке');
            if(fresh.seatsAvailable<=0) throw new BadRequestException('На маршруте нет свободных мест');
            if(driverPerformance(fresh.driver).activity.blocked) throw new BadRequestException('Поднятие в топ недоступно: водитель заблокирован по активности');
            const wallet=await tx.wallet.findUnique({where:{userId:driverUserId}});
            if(!wallet) throw new BadRequestException('Пополните баланс для поднятия маршрута в топ');
            await tx.$executeRaw`SELECT id FROM "Wallet" WHERE id=${wallet.id} FOR UPDATE`;
            const key=`driver-route-top:${routeId}:${dto.requestKey}`;
            if(await tx.walletTransaction.findFirst({where:{walletId:wallet.id,idempotencyKey:key}})) return fresh;
            if(fresh.topUntil && fresh.topUntil>new Date()) throw new BadRequestException('Маршрут уже в топе. Повторная оплата до окончания срока не нужна');
            await tx.appSettings.upsert({where:{key:ROUTE_TOP_POLICY_KEY},create:{key:ROUTE_TOP_POLICY_KEY,value:JSON.stringify(DEFAULT_ROUTE_TOP_POLICY)},update:{}});
            await tx.$queryRaw`SELECT key FROM "AppSettings" WHERE key=${ROUTE_TOP_POLICY_KEY} FOR SHARE`;
            const policy=parseRouteTopPolicy((await tx.appSettings.findUnique({where:{key:ROUTE_TOP_POLICY_KEY}}))?.value);
            const price=routeTopPrice(policy,currency);
            if(currency!==dto.currency || price!==dto.expectedPrice) throw new BadRequestException('Стоимость изменилась. Обновите маршрут и подтвердите актуальную цену');
            const current=await tx.wallet.findUniqueOrThrow({where:{id:wallet.id}});
            const field=moneyField(currency);
            if(current[field]<price) throw new BadRequestException('Недостаточно средств на балансе');
            await tx.wallet.update({where:{id:wallet.id},data:{[field]:{decrement:price}}});
            await consumeLockedBonus(tx,wallet.id,currency,price);
            await tx.walletTransaction.create({data:{walletId:wallet.id,type:'DRIVER_ROUTE_TOP',direction:'DEBIT',balanceSource:'MONEY',currency,amount:price,
                actorUserId:driverUserId,idempotencyKey:key,note:`Маршрут ${route.fromCity} → ${route.toCity}: ${policy.durationHours} ч, базовая цена ${policy.priceKzt} KZT, курс ${policy.kztPerRub} KZT/RUB`}});
            return tx.driverIntercityRoute.update({where:{id:routeId},data:{topUntil:new Date(Date.now()+policy.durationHours*3600000)}});
        });
        this.realtimeService?.publish?.({type:'driver.route.top.updated',entity:'driver',entityId:route.driverId,at:new Date().toISOString(),payload:{routeId,topUntil:result.topUntil}});
        return result;
    }

    async addIntercityRoute(driverUserId: string, dto: DriverIntercityRouteDto) {
        const appUi = await this.prisma.appSettings.findUnique({ where: { key: APP_UI_KEY } });
        requireAppBookingEnabled(appUi?.value, 'DRIVER_ROUTE');
        const profile = await this.prisma.driverProfile.findUnique({
            where: { userId: driverUserId },
            select: { id: true },
        });
        if (!profile) throw new NotFoundException('Driver profile not found');
        const fromCity = this.normalizeRouteCity(dto.fromCity);
        const toCity = this.normalizeRouteCity(dto.toCity);
        if (fromCity.length < 2 || toCity.length < 2) {
            throw new BadRequestException('Укажите город отправления и город назначения');
        }
        if (this.routeKey(fromCity) === this.routeKey(toCity)) {
            throw new BadRequestException('Города маршрута должны отличаться');
        }
        const departureAt = new Date(dto.departureAt ?? NaN);
        if (!Number.isFinite(departureAt.getTime()) || departureAt <= new Date()) throw new BadRequestException('Укажите будущую дату и время отправления');
        if (!Number.isInteger(dto.departureOffsetMinutes) || dto.departureOffsetMinutes < -720 || dto.departureOffsetMinutes > 840) throw new BadRequestException('Не удалось определить часовой пояс отправления');
        const seatsAvailable = Number.isFinite(Number(dto.seatsAvailable))
            ? Math.max(1, Math.min(8, Math.trunc(Number(dto.seatsAvailable))))
            : 4;
        const [fromPoint, toPoint] = await Promise.all([
            this.intercityRoutePoint(fromCity, dto.fromLat, dto.fromLng),
            this.intercityRoutePoint(toCity, dto.toLat, dto.toLng),
        ]);
        return this.prisma.$transaction(async tx => {
            await lockIncomeAccounting(tx);
            await requireNoDuplicateDeparture(tx,driverUserId,'DRIVER',{fromCity,toCity,date:departureAt,offset:dto.departureOffsetMinutes,driverProfileId:profile.id});
            return tx.driverIntercityRoute.create({data: { driverId: profile.id, fromCity, toCity, seatsTotal: seatsAvailable, seatsAvailable,
                fromLat: fromPoint?.lat, fromLng: fromPoint?.lng, toLat: toPoint?.lat, toLng: toPoint?.lng,
                isActive: true, departureAt, departureOffsetMinutes: dto.departureOffsetMinutes }});
        });
    }

    private async intercityRoutePoint(city: string, lat?: number, lng?: number) {
        if (lat != null && lng != null) return { lat, lng };
        if (lat != null || lng != null) throw new BadRequestException('Укажите обе координаты города');
        const points = await this.prisma.city.findMany({
            where: { isActive: true, OR: intercityRouteCityFilters(city).map(name => ({ name })) },
            select: { lat: true, lng: true },
            take: 2,
        });
        return points.length === 1 ? points[0] : null;
    }

    async deleteIntercityRoute(driverUserId: string, routeId: string) {
        const profile = await this.prisma.driverProfile.findUnique({
            where: { userId: driverUserId },
            select: { id: true },
        });
        if (!profile) throw new NotFoundException('Driver profile not found');
        const route = await this.prisma.driverIntercityRoute.findFirst({
            where: { id: routeId, driverId: profile.id },
        });
        if (!route) throw new NotFoundException('Route application not found');
        return this.prisma.driverIntercityRoute.update({
            where: { id: routeId },
            data: { isActive: false },
        });
    }

    async updateLocation(driverUserId: string, dto: UpdateLocationDto) {
        const profile = await this.prisma.driverProfile.findUnique({
            where: { userId: driverUserId },
            include: { online: true },
        });

        if (!profile) {
            throw new NotFoundException('Driver profile not found');
        }
        let cityId = dto.cityId || null;
        if (!cityId) {
            const reverse = await this.geoService.reverseGeocode(dto.lat, dto.lng);
            cityId = reverse.cityId;
        }

        if (profile.online?.isOnline) {
            await this.ensureDriverCanStayOnline(driverUserId, profile.id, cityId ?? undefined);
        }
        const freshGps = dto.accuracy != null && dto.accuracy <= 100 && !!dto.sampledAt && Math.abs(Date.now()-Date.parse(dto.sampledAt)) <= 30000;
        const updated = await this.prisma.driverOnline.upsert({
            where: { driverId: profile.id },
            create: {
                driverId: profile.id,
                isOnline: false,
                lastAccuracy: freshGps ? dto.accuracy : null,
                lastLat: dto.lat,
                lastLng: dto.lng,
                lastLocationAt: new Date(),
                cityId,
            },
            update: {
                lastAccuracy: freshGps ? dto.accuracy : null,
                lastLat: dto.lat,
                lastLng: dto.lng,
                lastLocationAt: new Date(),
                cityId,
            },
        });
        if (cityId) {
            await this.prisma.user.updateMany({ where: { id: driverUserId, cityId: null }, data: { cityId } });
        }
        const now = new Date();
        if (freshGps) {
            await this.prisma.$transaction(tx => appendTripPoint(tx, profile.id, {lat:dto.lat,lng:dto.lng,accuracy:dto.accuracy!,at:now.toISOString()}));
        }
        this.realtimeService.publish({
            type: 'driver.location.updated',
            entity: 'driver',
            entityId: profile.id,
            at: new Date().toISOString(),
            payload: {
                lat: dto.lat,
                lng: dto.lng,
                cityId: cityId ?? null,
            },
        });
        return updated;
    }

    async setOnline(driverUserId: string, dto: SetOnlineDto) {
        const profile = await this.prisma.driverProfile.findUnique({
            where: { userId: driverUserId },
            include: {
                online: true,
                user: true,
            },
        });

        if (!profile) {
            throw new NotFoundException('Driver profile not found');
        }

        if (profile.status !== 'ACTIVE' && profile.status !== 'APPROVED') {
            throw new BadRequestException('Driver profile not approved');
        }
        if (dto.isOnline) {
            const city = await this.prisma.city.findUnique({ where: { id: dto.cityId ?? profile.online?.cityId ?? profile.user?.cityId ?? '' } });
            const rollout = await driverTaxChecksEnabled(this.prisma);
            if (rollout && city?.countryCode === 'KZ') {
                const tax = await this.prisma.taxProfile.findUnique({ where: { userId: driverUserId } });
                if (!canWorkInKazakhstan(tax)) throw new BadRequestException('Для работы в Казахстане подтвердите налоговый статус в профиле');
                if (!isIndividual(tax)) {
                    await this.taxService.collectDebt(driverUserId);
                    const totals = await this.prisma.taxIncomeEntry.aggregate({ where: { ownerKey: driverUserId, status: 'ACCOUNTED', currency: 'KZT' },
                        _sum: { opv: true, opvr: true, so: true, osms: true, withheld: true } });
                    const debt = ['opv','opvr','so','osms'].reduce((sum,key) => sum + Number(totals._sum[key] ?? 0), 0) - Number(totals._sum.withheld ?? 0);
                    if (debt > 0.005) throw new BadRequestException('Пополните основной баланс для удержания социальных платежей за прошлые поездки');
                }
            }
            const stats = await this.ensureDriverActivityState(profile.id);
            if (stats.activityScore <= 0 || (stats.activityBlockedUntil && stats.activityBlockedUntil > new Date())) throw new BadRequestException('Driver temporarily blocked due to low activity');
            await this.ensureDriverCanStayOnline(driverUserId, profile.id, dto.cityId);
        }

        const resolvedCityId = dto.cityId ?? profile.online?.cityId ?? profile.user?.cityId ?? null;
        const updateOnline = (db: any) => db.driverOnline.update({
            where: { driverId: profile.id },
            data: {
                isOnline: dto.isOnline,
                cityId: resolvedCityId,
            },
        });
        const updated = dto.isOnline ? await this.prisma.$transaction(async tx => {
            await lockIncomeAccounting(tx);
            const city = resolvedCityId ? await tx.city.findUnique({ where: { id: resolvedCityId } }) : null;
            const enabled = await driverTaxChecksEnabled(tx);
            if (enabled && city?.countryCode === 'KZ') {
                const tax = await tx.taxProfile.findUnique({ where: { userId: driverUserId } });
                if (!canWorkInKazakhstan(tax)) throw new BadRequestException('Для работы в Казахстане подтвердите налоговый статус в профиле');
            }
            return updateOnline(tx);
        }) : await updateOnline(this.prisma);
        this.realtimeService.publish({
            type: 'driver.online.changed',
            entity: 'driver',
            entityId: profile.id,
            at: new Date().toISOString(),
            payload: {
                isOnline: dto.isOnline,
                cityId: resolvedCityId,
            },
        });
        return updated;
    }

    async getMyProfile(driverUserId: string) {
        const profile = await this.prisma.driverProfile.findUnique({
            where: { userId: driverUserId },
            include: {
                online: {
                    include: { city: true },
                },
                rating: true,
                priorityFlags: true,
                serviceStats: true,
                fuelBonus: true,
                orderOffers: {where: {status: 'PENDING', expiresAt: {gt: new Date()}, order: {status: 'SEARCHING_DRIVER'}}, take: 1},
            },
        });
        if (!profile) return profile;

        const startOfDay = serviceDay().start;
        const [completedCityTrips, completedIntercityTrips, todayCityTrips, todayIntercityTrips, pendingMarketOffer, queuedCityOrder] = await Promise.all([
            this.prisma.order.count({
                where: { driverId: profile.id, status: 'COMPLETED' },
            }),
            this.prisma.intercityRequest.count({
                where: { selectedDriverId: driverUserId, status: 'COMPLETED' },
            }),
            this.prisma.order.count({
                where: {
                    driverId: profile.id,
                    status: 'COMPLETED',
                    OR: [
                        { completedAt: { gte: startOfDay } },
                        { updatedAt: { gte: startOfDay } },
                    ],
                },
            }),
            this.prisma.intercityRequest.count({
                where: {
                    selectedDriverId: driverUserId,
                    status: 'COMPLETED',
                    updatedAt: { gte: startOfDay },
                },
            }),
            this.prisma.intercityOffer.findFirst({
                where: pendingMarketOfferWhere(driverUserId, new Date()),
                orderBy: { updatedAt: 'desc' },
                select: { id: true, requestId: true },
            }),
            this.prisma.order.findFirst({
                where: { driverId: profile.id, status: 'DRIVER_QUEUED' },
                select: { id: true, fromAddress: true, toAddress: true },
            }),
        ]);
        return {
            ...profile,
            pendingAuctionOffer: profile.orderOffers?.[0] ?? null,
            pendingMarketOffer,
            queuedCityOrder,
            performance: driverPerformance(profile),
            completedTrips: completedCityTrips + completedIntercityTrips,
            todayCompletedOrders: todayCityTrips + todayIntercityTrips,
            dailyBonus: await driverDailyBonusProgress(this.prisma, profile.id, driverUserId,
                profile.online?.city?.countryCode === 'RU' ? 'RUB' : 'KZT'),
        };
    }

    async getRuntimeSettings() {
        const settings = await this.prisma.appSettings.findMany({
            where: {
                key: {
                    in: ['driverAutoAcceptEnabled', 'driverAutoAcceptRadiusKm', 'searchRadiusKm', 'driverMinOnlineBalance'],
                },
            },
        });
        const byKey = new Map(settings.map((item) => [item.key, item.value]));
        const fallbackRadius = parseFloat(byKey.get('searchRadiusKm') || '5');
        const radius = parseFloat(byKey.get('driverAutoAcceptRadiusKm') || `${fallbackRadius || 5}`);
        const enabledRaw = (byKey.get('driverAutoAcceptEnabled') || 'true').toLowerCase();
        return {
            autoAcceptEnabled: enabledRaw !== 'false' && enabledRaw !== '0' && enabledRaw !== 'off',
            autoAcceptRadiusKm: Number.isFinite(radius) && radius > 0 ? radius : 5,
            driverMinOnlineBalance: this.parsePositiveNumber(byKey.get('driverMinOnlineBalance'), 100),
        };
    }

    async getActiveOrder(driverUserId: string) {
        const profile = await this.prisma.driverProfile.findUnique({where:{userId:driverUserId},select:{id:true}});
        if (!profile) return null;
        const order = await this.prisma.order.findFirst({where:{driverId:profile.id,status:{in:['DRIVER_ASSIGNED','DRIVER_EN_ROUTE','DRIVER_ARRIVED','IN_PROGRESS']}},include:{passenger:{select:clientUserSelect}},orderBy:{createdAt:'desc'}});
        if (order && this.cardPayments) return {...order,cardPayment:await this.cardPayments.state('CITY',order.id)};
        return order;
    }

    async getNearbyOrders(driverUserId: string, auctionBoard = false) {
        const profile = await this.prisma.driverProfile.findUnique({
            where: { userId: driverUserId },
            include: {
                online: { include: { city: true } },
                rating: true,
                serviceStats: true,
            },
        });

        if (!profile || !profile.online?.isOnline) {
            throw new BadRequestException('Driver is not online');
        }
        await this.ensureDriverCanStayOnline(driverUserId, profile.id);

        const stats = await this.ensureDriverActivityState(profile.id);
        if (stats.activityBlockedUntil && stats.activityBlockedUntil > new Date()) {
            throw new BadRequestException('Driver temporarily blocked due to low activity');
        }
        if (stats.activityScore <= 0) {
            throw new BadRequestException('Driver activity is zero');
        }

        if (!auctionBoard) {
            const waitingAuctionOffer = await (this.prisma as any).orderOffer.findFirst({
                where: {
                    driverId: profile.id,
                    status: 'PENDING',
                    expiresAt: { gt: new Date() },
                    order: {
                        requestType: 'CITY_AUCTION',
                        status: 'SEARCHING_DRIVER',
                    },
                },
                select: { id: true },
            });
            if (waitingAuctionOffer) {
                return [];
            }
        }

        if (auctionBoard && (!['ACTIVE', 'APPROVED'].includes(profile.status) || (!profile.acceptCityAuction && !profile.acceptCargo) ||
            profile.online.lastLat == null || profile.online.lastLng == null)) return [];
        if (auctionBoard && await this.prisma.intercityRequest.count({ where: {
            selectedDriverId: driverUserId,
            status: { in: ['ACCEPTED', 'DRIVER_ASSIGNED', 'DRIVER_EN_ROUTE', 'DRIVER_ARRIVED', 'IN_PROGRESS'] },
        }})) return [];

        const settings = await this.prisma.appSettings.findMany();
        const searchRadiusKm = parseFloat(settings.find(s => s.key === 'searchRadiusKm')?.value || '5');
        const freshnessSeconds = Number(settings.find(s => s.key === 'minDriverLocationFreshSec')?.value ?? 60);
        const activeOrder = await this.prisma.order.findFirst({
            where: { driverId: profile.id, status: { in: ['DRIVER_ASSIGNED', 'DRIVER_EN_ROUTE', 'DRIVER_ARRIVED', 'IN_PROGRESS', 'DRIVER_QUEUED'] } },
            orderBy: { createdAt: 'desc' },
        });
        const minLocationTime = new Date(Date.now() - freshnessSeconds * 1000);

        if (auctionBoard && (!profile.online.lastLocationAt || profile.online.lastLocationAt < minLocationTime)) return [];

        const offerAcceptSec = await this.getOfferAcceptWindowSec();
        const nowMs = Date.now();
        const orderModeFilters: any[] = [];
        const cityRequestTypes: string[] = [];
        if (profile.acceptCityFixed) cityRequestTypes.push('CITY_FIXED');
        if (profile.acceptCityAuction) cityRequestTypes.push('CITY_AUCTION');
        if (cityRequestTypes.length > 0) {
            orderModeFilters.push({ mode: 'CITY', requestType: { in: cityRequestTypes } });
        }
        if (profile.acceptCargo) orderModeFilters.push({ mode: 'CARGO' });
        if (profile.acceptDelivery) orderModeFilters.push({ mode: 'DELIVERY' });

        const cityWhere: any = auctionBoard ? {
            status: 'SEARCHING_DRIVER',
            OR: [
                ...(profile.acceptCityAuction ? [{mode:'CITY',requestType:'CITY_AUCTION'}] : []),
                ...(profile.acceptCargo ? [{mode:'CARGO',priceSource:'DRIVER_OFFER'}] : []),
            ],
            fromLat: {
                gte: (profile.online.lastLat ?? 0) - DRIVER_ORDER_FEED_LATITUDE_RANGE,
                lte: (profile.online.lastLat ?? 0) + DRIVER_ORDER_FEED_LATITUDE_RANGE,
            },
            driverId: null,
            passengerId: { not: driverUserId },
            auctionInvitations: { none: {
                driverId: profile.id, status: 'PRICE_SENT',
            }},
            ...(activeOrder ? {
                mode: 'CITY',
                requestType: 'CITY_AUCTION',
                auctionInvitations: { some: { driverId: profile.id, status: 'DECLINED' } },
            } : {}),
        } : {
            status: 'SEARCHING_DRIVER',
            OR: orderModeFilters,
            AND: [{ OR: [
                {priceSource: 'DRIVER_OFFER', auctionInvitations: {some: {driverId: profile.id, status: 'PENDING', expiresAt: {gt: new Date()}}}},
                { dispatchDriverId: profile.id, dispatchExpiresAt: { gt: new Date() } },
            ] }],
        };

        if (!auctionBoard) {
            const rejectedOrderEvents = await (this.prisma as any).rideEvent.findMany({
                where: {
                    actorUserId: driverUserId,
                    actorRole: 'DRIVER',
                    reason: 'Driver rejected order',
                },
                select: { orderId: true },
            });
            const rejectedOrderIds = Array.from(new Set(
                rejectedOrderEvents
                    .map((event: { orderId?: string | null }) => event.orderId)
                    .filter((orderId: string | null | undefined): orderId is string => Boolean(orderId)),
            ));
            if (rejectedOrderIds.length > 0) {
                cityWhere.AND.push({ OR: [
                    { requestType: null }, { requestType: { not: 'CITY_AUCTION' } },
                    { id: { notIn: rejectedOrderIds } },
                ] });
            }
        }

        const orders = orderModeFilters.length === 0 ? [] : await this.prisma.order.findMany({
            where: cityWhere,
            include: {
                passenger: { select: orderPreviewUserSelect },
                auctionInvitations: {where: {driverId: profile.id, status: 'PENDING'}},
            },
        });

        const driverLat = profile.online.lastLat ?? profile.online.city?.lat ?? null;
        const driverLng = profile.online.lastLng ?? profile.online.city?.lng ?? null;
        if (driverLat == null || driverLng == null) {
            return [];
        }

        const ratingAvg = profile.rating?.ratingAvg || 5.0;
        const activityScore = driverActivityEnabled() ? stats.activityScore || 0 : 0;
        const withDistance = orders.map((order) => {
            const offerExpiresAt = order.auctionInvitations?.[0]?.expiresAt ?? order.dispatchExpiresAt ?? new Date(nowMs + offerAcceptSec * 1000);
            const offerExpiresInSec = Math.max(0, Math.ceil((offerExpiresAt.getTime() - nowMs) / 1000));
            const hasCoords = order.fromLat != null && order.fromLng != null;
            const distanceKm = hasCoords
                ? this.haversine(driverLat, driverLng, order.fromLat, order.fromLng)
                : 0;
            const rankScore = (ratingAvg * 10) + activityScore - (distanceKm * 5);
            return {
                ...order,
                ...(russiaCommissionPromotionAt(settings.find(setting => setting.key === RUSSIA_COMMISSION_PROMOTION_KEY)?.value, order.currency) ? { commissionAmount: 0 } : {}),
                deliveryRecipientContact: null,
                hasUnconfirmedLocation: !hasCoords || (order as any).hasUnconfirmedLocation === true,
                distanceKm,
                rankScore,
                driverActivityScore: activityScore,
                driverRatingAvg: ratingAvg,
                offerExpiresAt,
                offerExpiresInSec,
            };
        });

        const nearbyOrders = withDistance
            .filter(order => {
                if (auctionBoard && !activeOrder) return order.distanceKm <= DRIVER_ORDER_FEED_RADIUS_KM;
                if (order.mode === 'CITY') {
                    const distance = cityOfferDistanceKm(profile.online!, order, activeOrder, minLocationTime);
                    return distance != null && distance <= CITY_NOTIFICATION_RADIUS_KM;
                }
                return !activeOrder && (order.priceSource !== 'DRIVER_OFFER' || order.hasUnconfirmedLocation || order.distanceKm <= searchRadiusKm);
            })
            .map(order => ({ ...order, isNextCityOffer: !!activeOrder && order.mode === 'CITY' }))
            .sort((a, b) => b.rankScore - a.rankScore);

        if (auctionBoard) return nearbyOrders.map(order => ({
            id: order.id,
            requestType: order.requestType,
            mode: order.mode,
            priceSource: order.priceSource,
            noBargain: order.noBargain,
            price: order.price,
            currency: order.currency,
            paymentMethod: order.paymentMethod,
            fromAddress: order.fromAddress,
            toAddress: order.toAddress,
            distanceKm: order.distanceKm,
        }));
        const intercityRequests = profile.acceptIntercity && !activeOrder
            ? await this.getNearbyIntercityRequestsForDriver(profile.id, driverLat, driverLng, searchRadiusKm, offerAcceptSec, nowMs, driverUserId)
            : [];

        return [...nearbyOrders, ...intercityRequests]
            .sort((a: any, b: any) => (b.rankScore ?? 0) - (a.rankScore ?? 0));
    }

    async getMatchingIntercityRequests(driverUserId: string) {
        const profile = await this.prisma.driverProfile.findUnique({ where: { userId: driverUserId },include:{serviceStats:true,online:{include:{city:true}},user:{select:{blockedAt:true,city:{select:{name:true}}}}} });
        if (!profile || profile.user.blockedAt || !['ACTIVE','APPROVED'].includes(profile.status) || driverPerformance(profile).activity.blocked) return [];
        const routes = await this.prisma.driverIntercityRoute.findMany({
            where: { driverId: profile.id, isActive: true, seatsAvailable: { gt: 0 } },
        });
        const routeTypes = [...(profile.acceptIntercity ? ['INTERCITY'] : []), ...(profile.acceptDelivery ? ['DELIVERY_INTERCITY','DELIVERY_RF'] : [])];
        const filters: any[] = routeTypes.length ? routes.filter(route => routeRequestTimeRange(route)).map(route => ({requestType:{in:routeTypes},
            date:routeRequestTimeRange(route)!,
            AND: [
                { OR: intercityRouteEndpointFilters(route, 'from') },
                { OR: intercityRouteEndpointFilters(route, 'to') },
            ],
            seats: { lte: route.seatsAvailable },
        })) : [];
        const localTypes = [...(profile.acceptDelivery ? ['DELIVERY_CITY'] : []), ...(profile.acceptCityAuction ? ['CITY_AUCTION'] : [])];
        const online = profile.online;
        const driverLat = online?.lastLat ?? online?.city?.lat;
        const driverLng = online?.lastLng ?? online?.city?.lng;
        if (localTypes.length && online?.isOnline && driverLat != null && driverLng != null) {
            filters.push({
                requestType: { in: localTypes },
                fromLat: {
                    gte: driverLat - DRIVER_ORDER_FEED_LATITUDE_RANGE,
                    lte: driverLat + DRIVER_ORDER_FEED_LATITUDE_RANGE,
                },
                fromLng: { not: null },
            });
        }
        const now = new Date();
        const position = recentIntercityPosition(online, now);
        const homeCity = online?.city?.name ?? profile.user.city?.name;
        const nearbyBounds = position && intercityOriginPositionBounds(position);
        const deliveryTypes = ['DELIVERY_CITY', 'DELIVERY_INTERCITY', 'DELIVERY_RF'];
        const cityMarketTypes = [
            ...(profile.acceptDelivery ? deliveryTypes : []),
            ...(profile.acceptCityAuction ? ['CITY_AUCTION'] : []),
        ];
        if (homeCity && cityMarketTypes.length) filters.push({
            requestType: { in: cityMarketTypes }, date: { gt: now }, passengerId: { not: driverUserId },
            OR: intercityRouteCityFilters(homeCity).map(fromCity => ({ fromCity })),
        });
        if (profile.acceptDelivery && nearbyBounds) filters.push({
            requestType: { in: deliveryTypes }, date: { gt: now }, passengerId: { not: driverUserId },
            fromLat: nearbyBounds.lat, fromLng: nearbyBounds.lng,
        });
        if (profile.acceptIntercity) {
            const origins = routes.filter(route => routeRequestTimeRange(route, now))
                .flatMap(route => intercityRouteEndpointFilters(route, 'from'));
            filters.push({
                requestType: 'INTERCITY', date: { gt: now },
                passengerId: { not: driverUserId },
                OR: [
                    ...(homeCity ? [{ AND: [
                        { OR: intercityRouteCityFilters(homeCity).map(fromCity => ({ fromCity })) },
                        ...(position ? [{ OR: [{ fromLat: null }, { fromLng: null }] }] : []),
                    ] }] : []),
                    ...(nearbyBounds ? [{ fromLat: nearbyBounds.lat, fromLng: nearbyBounds.lng }] : []),
                    ...(origins.length ? [{ originExpandedAt: { not: null }, OR: origins }] : []),
                    { originAlerts: { some: { driverUserId, dismissedAt: null } } },
                ],
            });
        }
        if (!filters.length) return [];
        const requests = await this.prisma.intercityRequest.findMany({
            where: { status: 'OPEN', OR: filters },
            include: { originAlerts: { where: { driverUserId }, select: { dismissedAt: true } }, offers: { where: { driverId: driverUserId, OR: [{status:{in:['INVITED','INVITE_DECLINED']}}, {status:'PENDING',isDirect:true}, {status:'PENDING',updatedAt:{gt:new Date(Date.now()-30000)}}] },
                select: { id: true, price: true, seats: true, status: true } } },
            orderBy: [{ date: 'asc' }, { createdAt: 'desc' }],
        });
        const visible=[];
        for(const {offers,originAlerts,...request} of requests) {
            const distanceKm = driverLat != null && driverLng != null && request.fromLat != null && request.fromLng != null
                ? this.haversine(driverLat, driverLng, request.fromLat, request.fromLng)
                : null;
            const cityMarket = cityMarketTypes.includes(request.requestType) && request.date > now &&
                request.passengerId !== driverUserId &&
                ((!!homeCity && intercityRouteCityKey(request.fromCity) === intercityRouteCityKey(homeCity)) ||
                    (deliveryTypes.includes(request.requestType) && matchesIntercityOrigin(request, [], online, now)));
            if (!cityMarket && localTypes.includes(request.requestType) &&
                (distanceKm == null || distanceKm > DRIVER_ORDER_FEED_RADIUS_KM)) continue;
            const notified = originAlerts.some(alert => !alert.dismissedAt);
            const broadened = request.originExpandedAt != null;
            const expanded = request.requestType === 'INTERCITY' &&
                request.date > now && request.passengerId !== driverUserId &&
                (notified || matchesIntercityOrigin(request, broadened ? routes : [], online, now, homeCity));
            if (routeTypes.includes(request.requestType)) {
                const exactRoutes = routes.filter(route => routeMatchesRequestSchedule(route, request) &&
                    intercityRouteEndpointsMatch(route, request));
                if (!cityMarket && (!expanded || exactRoutes.length > 0) &&
                    !exactRoutes.some(route => route.seatsAvailable >= request.seats)) continue;
            }
            const invited = offers.some(offer => offer.status === 'INVITED') ||
                (expanded && notified);
            const wasInvited = invited || offers.some(offer => offer.status === 'INVITE_DECLINED');
            const window = wasInvited || broadened ? null : await this.prisma.$transaction(tx => ensureRouteTopWindow(tx, request));
            if (wasInvited || canSeePriorityRequest(window, profile.id)) {
                visible.push({...request, ...(request.requestType === 'INTERCITY' ? { comment: null, recipientContact: null } : {}), ...(distanceKm == null ? {} : {distanceKm}), invited, myOffer:offers.find(offer => offer.status === 'PENDING') ?? null,
                    priorityAccessUntil:window?.activeDriverIds?.includes(profile.id) && window.expiresAt>new Date()?window.expiresAt:null});
            }
        }
        return visible;
    }

    async getActiveIntercity(driverUserId: string) {
        const acceptedRequests = await this.prisma.intercityRequest.findMany({
            where: {
                selectedDriverId: driverUserId,
                status: { in: ['ACCEPTED', 'DRIVER_ASSIGNED', 'DRIVER_EN_ROUTE', 'DRIVER_ARRIVED', 'IN_PROGRESS'] },
            },
            include: {
                offers: {
                    where: { status: 'ACCEPTED' },
                    take: 1,
                },
            },
            orderBy: { acceptedAt: 'desc' },
            take: 10,
        });

        const passengerIds = Array.from(new Set(
            acceptedRequests
                .map((request) => request.passengerId?.toString() ?? '')
                .filter((id) => id.length > 0),
        ));
        const passengers = passengerIds.length === 0 ? [] : await this.prisma.user.findMany({
            where: { id: { in: passengerIds } },
            select: clientUserSelect,
        });
        const passengersById = new Map(passengers.map((passenger) => [passenger.id, passenger]));

        const payments = this.prisma.tripCardPayment ? await this.prisma.tripCardPayment.findMany({where:{kind:'INTERCITY',tripId:{in:acceptedRequests.map(r=>r.id)}},select:{tripId:true,status:true,attempts:true,lastError:true}}) : [];
        const paymentsById = new Map(payments.map(p=>[p.tripId,p]));
        return acceptedRequests.map((request: any) => {
            const offer = Array.isArray(request.offers) ? request.offers[0] : null;
            const seats = Number(offer?.seats ?? request.seats ?? 1);
            const passenger = passengersById.get(request.passengerId);
            const passengerDetails = passenger && request.requestType === 'INTERCITY'
                ? { id: passenger.id, name: passenger.name, phone: passenger.phone }
                : passenger;
            return {
                id: request.id,
                sourceType: 'INTERCITY_REQUEST',
                mode: 'INTERCITY',
                requestType: request.requestType ?? 'INTERCITY',
                status: request.status,
                fromAddress: request.fromManualAddress ?? request.fromAddressLabel ?? request.fromCity,
                toAddress: request.toManualAddress ?? request.toAddressLabel ?? request.toCity,
                fromCity: request.fromCity,
                toCity: request.toCity,
                fromLat: request.fromLat,
                fromLng: request.fromLng,
                toLat: request.toLat,
                toLng: request.toLng,
                paymentMethod: request.paymentMethod,
                itemDescription: request.itemDescription,
                itemWeightKg: request.itemWeightKg,
                itemDimensions: request.itemDimensions,
                recipientContact: request.recipientContact,
                comment: request.comment,
                cardPayment: paymentsById.get(request.id) ?? null,
                date: request.date,
                seats,
                price: offer?.price ?? request.price ?? null,
                currency: request.currency,
                passenger: passengerDetails ?? null,
                acceptedAt: request.acceptedAt,
            };
        });
    }

    private async getNearbyIntercityRequestsForDriver(
        driverId: string,
        driverLat: number,
        driverLng: number,
        searchRadiusKm: number,
        offerAcceptSec: number,
        nowMs: number,
        driverUserId: string,
    ) {
        const routeApplications = await this.prisma.driverIntercityRoute.findMany({
            where: { driverId, isActive: true },
            select: { fromCity: true, toCity: true, fromLat: true, fromLng: true, toLat: true, toLng: true,
                seatsAvailable: true, departureAt: true, departureOffsetMinutes: true },
        });
        const scheduledRoutes = routeApplications.filter(route => routeRequestTimeRange(route));
        if (scheduledRoutes.length === 0) return [];
        const matchingRoute = (request: any) => scheduledRoutes.find(route =>
            intercityRouteEndpointsMatch(route, request) &&
            route.seatsAvailable >= Math.max(1,Math.trunc(Number(request.seats ?? 1))) && routeMatchesRequestSchedule(route,request));

        const allRequests = await this.prisma.intercityRequest.findMany({
            where: {
                status: 'OPEN',
                requestType: { in: ['INTERCITY', 'DELIVERY_INTERCITY', 'DELIVERY_RF'] },
                OR: scheduledRoutes.map(route => ({
                    date: routeRequestTimeRange(route)!,
                    AND: [
                        { OR: intercityRouteEndpointFilters(route, 'from') },
                        { OR: intercityRouteEndpointFilters(route, 'to') },
                    ],
                })),
                offers: { none: { driverId: driverUserId, status: { in: ['PENDING', 'ACCEPTED'] } } },
            },
            take: 50,
            orderBy: { createdAt: 'desc' },
        });
        const requests=[];
        for(const request of allRequests) {
            const route=matchingRoute(request);
            if(!route || route.seatsAvailable<request.seats || !routeMatchesRequestSchedule(route,request)) continue;
            const window=await this.prisma.$transaction(tx=>ensureRouteTopWindow(tx,request));
            if(canSeePriorityRequest(window,driverId)) requests.push(request);
        }
        return requests
            .filter((request: any) => {
                const route = matchingRoute(request);
                if (!route) return false;
                const seatsNeeded = Math.max(1, Math.trunc(Number(request.seats ?? 1)));
                return route.seatsAvailable >= seatsNeeded;
            })
            .map((request: any) => {
                const route = matchingRoute(request);
                const hasCoords = request.fromLat != null && request.fromLng != null;
                const distanceKm = hasCoords
                    ? this.haversine(driverLat, driverLng, request.fromLat, request.fromLng)
                    : 0;
                const offerExpiresAt = new Date(nowMs + offerAcceptSec * 1000);
                const offerExpiresInSec = offerAcceptSec;
                return {
                    id: request.id,
                    sourceType: 'INTERCITY_REQUEST',
                    mode: 'INTERCITY',
                    requestType: request.requestType ?? 'INTERCITY',
                    status: 'SEARCHING_DRIVER',
                    fromLat: request.fromLat,
                    fromLng: request.fromLng,
                    toLat: request.toLat,
                    toLng: request.toLng,
                    fromAddress: request.fromManualAddress ?? request.fromAddressLabel ?? request.fromCity,
                    toAddress: request.toManualAddress ?? request.toAddressLabel ?? request.toCity,
                    hasUnconfirmedLocation: !hasCoords || request.hasUnconfirmedLocation === true,
                    paymentMethod: request.paymentMethod,
                    comment: request.requestType === 'INTERCITY' ? null : request.comment,
                    price: null,
                    currency: request.currency,
                    seats: request.seats ?? 1,
                    driverRouteSeatsAvailable: route?.seatsAvailable ?? null,
                    distanceKm,
                    rankScore: 100 - distanceKm,
                    offerExpiresAt,
                    offerExpiresInSec,
                };
            })
            .filter((request: any) => request.hasUnconfirmedLocation || request.distanceKm <= Math.max(searchRadiusKm, 50));
    }

    async acceptOrder(driverUserId: string, orderId: string) {
        const profile = await this.prisma.driverProfile.findUnique({
            where: { userId: driverUserId },
            include: { serviceStats: true },
        });

        if (!profile) {
            throw new NotFoundException('Driver profile not found');
        }
        await this.ensureDriverCanStayOnline(driverUserId, profile.id);

        const stats = await this.ensureDriverActivityState(profile.id);
        if (stats.activityBlockedUntil && stats.activityBlockedUntil > new Date()) {
            throw new BadRequestException('Driver temporarily blocked due to low activity');
        }
        if (stats.activityScore <= 0) {
            throw new BadRequestException('Driver activity is zero');
        }

        const order = await this.prisma.order.findUnique({
            where: { id: orderId },
        });

        if (!order || order.status !== 'SEARCHING_DRIVER') {
            throw new BadRequestException('Order not available');
        }
        if (!['ACTIVE','APPROVED'].includes(profile.status) || (order.mode === 'CARGO' && !profile.acceptCargo) || (order.mode === 'DELIVERY' && !profile.acceptDelivery) || (order.mode === 'CITY' && order.requestType !== 'CITY_AUCTION' && !profile.acceptCityFixed)) throw new BadRequestException('Включите нужный режим приёма заказов в профиле');
        if ((order.requestType || '').toUpperCase() === 'CITY_AUCTION') {
            throw new BadRequestException('Для аукциона отправьте своё предложение цены');
        }

        const result = await this.prisma.$transaction(async (tx) => {
        await tx.$executeRaw`SELECT pg_advisory_xact_lock(741302091)`;
        await requireNoOtherDriverOffer(tx, profile);
        const activeOrder = await tx.order.findFirst({
            where: { driverId: profile.id, status: { in: ['DRIVER_ASSIGNED', 'DRIVER_EN_ROUTE', 'DRIVER_ARRIVED', 'IN_PROGRESS', 'DRIVER_QUEUED'] } },
            orderBy: { createdAt: 'desc' },
        });
        if (await tx.intercityRequest.findFirst({ where: { selectedDriverId: driverUserId, status: { in: ['ACCEPTED', 'DRIVER_ASSIGNED', 'DRIVER_EN_ROUTE', 'DRIVER_ARRIVED', 'IN_PROGRESS'] } }, select: { id: true } })) {
            throw new BadRequestException('У вас уже есть активный заказ');
        }
        if (order.mode === 'CITY') {
            const online = await tx.driverOnline.findUnique({ where: { driverId: profile.id } });
            const freshSeconds = Number((await tx.appSettings.findUnique({ where: { key: 'minDriverLocationFreshSec' } }))?.value ?? 60);
            const distance = online?.isOnline
                ? cityOfferDistanceKm(online, order, activeOrder, new Date(Date.now() - freshSeconds * 1000))
                : null;
            if (distance == null || distance > CITY_NOTIFICATION_RADIUS_KM) {
                throw new BadRequestException('Это предложение больше не в радиусе 1 км');
            }
        } else if (activeOrder) {
            throw new BadRequestException('У вас уже есть активный заказ');
        }
        const accepted = await tx.order.updateMany({
            where: { id: orderId, status: 'SEARCHING_DRIVER', driverId: null,
                dispatchDriverId: profile.id, dispatchExpiresAt: { gt: new Date() } },
            data: { driverId: profile.id, status: activeOrder ? 'DRIVER_QUEUED' : 'DRIVER_EN_ROUTE',
                queuedAfterOrderId: activeOrder?.id ?? null,
                dispatchDriverId: null, dispatchExpiresAt: null, dispatchRetryAt: null },
        });
        if (accepted.count !== 1) throw new BadRequestException('Время ответа истекло или заказ предложен другому водителю');
        if (this.cardPayments?.prepareAcceptedTrip) await this.cardPayments.prepareAcceptedTrip(tx, 'CITY', order, driverUserId);
        const activity = await applyDriverActivity(tx, profile.id, `accept:city:${orderId}:${profile.id}`, DRIVER_ACTIVITY_RULES.acceptReward);
        await debitOrderCommission(tx, order, driverUserId, true);
        return { order: await tx.order.findUnique({ where: { id: orderId } }), activity };

        });
        const updated = result.order;
        if (updated?.status !== 'DRIVER_QUEUED' && order.currency === 'RUB' && order.paymentMethod === 'CARD') this.cardPayments?.startAcceptedPayment?.('CITY', order.id);
        if (driverActivityEnabled()) this.realtimeService.publish({ type: 'driver.activity.updated', entity: 'driver', entityId: profile.id, at: new Date().toISOString(), payload: { activityScore: result.activity.activityScore } });
        await this.recordRideEventSafe({
            orderId: order.id,
            fromStatus: order.status,
            toStatus: updated?.status ?? 'DRIVER_EN_ROUTE',
            actorUserId: driverUserId,
            actorRole: 'DRIVER',
            source: 'DRIVER_APP',
            reason: 'Driver accepted order',
        });
        this.realtimeService.publish({
            type: 'order.status.changed',
            entity: 'order',
            entityId: order.id,
            at: new Date().toISOString(),
            payload: {
                fromStatus: order.status,
                toStatus: updated?.status ?? 'DRIVER_EN_ROUTE',
                driverUserId: driverUserId,
            },
        });
        await this.pushService.sendOrderStatusToPassenger(order.id, updated?.status ?? 'DRIVER_EN_ROUTE');
        return updated;
    }

    async rejectOrder(driverUserId: string, orderId: string) {
        const profile = await this.prisma.driverProfile.findUnique({
            where: { userId: driverUserId },
        });

        if (!profile) {
            throw new NotFoundException('Driver profile not found');
        }

        const order = await this.prisma.order.findUnique({ where: { id: orderId } });
        if (!order || order.status !== 'SEARCHING_DRIVER') {
            throw new BadRequestException('Order not available');
        }

        const dismissedInvitation = order.mode === 'CITY' && order.requestType === 'CITY_AUCTION' &&
            order.priceSource === 'DRIVER_OFFER';
        const updatedStats = (await this.prisma.$transaction(async (tx) => {
            let activityKey = driverOfferActivityKey(order, profile.id);
            await tx.$executeRaw`SELECT pg_advisory_xact_lock(741302091)`;
            if (order.priceSource === 'DRIVER_OFFER') {
                const invitation = await tx.orderAuctionInvitation.findUnique({where: {orderId_driverId: {orderId, driverId: profile.id}}});
                if (!invitation || invitation.status !== 'PENDING' || invitation.expiresAt <= new Date()) throw new BadRequestException('Время ответа истекло');
                const declined = await tx.orderAuctionInvitation.updateMany({
                    where: { id: invitation.id, status: 'PENDING', expiresAt: { gt: new Date() },
                        order: { status: 'SEARCHING_DRIVER', driverId: null } },
                    data: { status: 'DECLINED' },
                });
                if (declined.count !== 1) throw new BadRequestException('Заказ уже недоступен');
                if (dismissedInvitation) return null;
                activityKey = `auction-invite:${invitation.id}`;
            } else {
                const declined = await tx.order.updateMany({
                    where: { id: orderId, status: 'SEARCHING_DRIVER', driverId: null,
                        dispatchDriverId: profile.id, dispatchExpiresAt: { gt: new Date() } },
                    data: { dispatchDriverId: null, dispatchExpiresAt: null, dispatchRetryAt: null },
                });
                if (declined.count !== 1) throw new BadRequestException('Время ответа истекло или заказ предложен другому водителю');
            }
            const stats = await applyDriverActivity(tx, profile.id, activityKey, -DRIVER_ACTIVITY_RULES.rejectPenalty);
            if (stats.activityScore <= 0) await tx.driverOnline.updateMany({where:{driverId:profile.id},data:{isOnline:false}});
            return stats;
        })) ?? await this.ensureDriverActivityState(profile.id);
        if (!dismissedInvitation && driverActivityEnabled()) {
            this.realtimeService.publish({ type: 'driver.activity.updated', entity: 'driver', entityId: profile.id, at: new Date().toISOString(), payload: { activityScore: updatedStats.activityScore } });
            if (updatedStats.activityScore <= 0) this.realtimeService.publish({type:'driver.online.changed',entity:'driver',entityId:profile.id,at:new Date().toISOString(),payload:{isOnline:false,reason:'ACTIVITY_BLOCKED'}});
        }
        await this.recordRideEventSafe({
            orderId: order.id,
            fromStatus: order.status,
            toStatus: order.status,
            actorUserId: driverUserId,
            actorRole: 'DRIVER',
            source: 'DRIVER_APP',
            reason: 'Driver rejected order',
            payload: {
                activityScore: updatedStats.activityScore,
                blockedUntil: updatedStats.activityBlockedUntil?.toISOString?.() ?? null,
            },
        });
        this.realtimeService.publish({
            type: 'order.offer.rejected',
            entity: 'order',
            entityId: order.id,
            at: new Date().toISOString(),
            payload: {
                driverUserId,
                activityScore: updatedStats.activityScore,
                blockedUntil: updatedStats.activityBlockedUntil?.toISOString?.() ?? null,
            },
        });
        await this.autoDispatchService.assignCityOrder(orderId);
        return {
            ok: true,
            orderId,
            dismissedInvitation,
            activityScore: updatedStats.activityScore,
            blockedUntil: updatedStats.activityBlockedUntil,
        };
    }

    async getUploadUrl(driverUserId: string, dto: DriverDocsUploadUrlDto) {
        const profile = await this.prisma.driverProfile.findUnique({
            where: { userId: driverUserId },
        });

        if (!profile) {
            throw new NotFoundException('Driver profile not found');
        }

        const docType = dto.docType || 'document';
        const safeFileName = dto.fileName
            ? dto.fileName.replace(/[^a-zA-Z0-9._-]/g, '_')
            : `${docType}_${uuidv4()}`;
        const fileName = `${profile.id}/${safeFileName}`;
        const bucket = process.env.GCS_BUCKET;

        if (bucket) {
            // GCS upload URL
            return {
                uploadUrl: `https://storage.googleapis.com/${bucket}/${fileName}`,
                fileName,
            };
        } else {
            // Local storage
            return {
                uploadUrl: `/uploads/${fileName}`,
                fileName,
            };
        }
    }

    async uploadDoc(driverUserId: string, docTypeRaw: string | undefined, file: any) {
        const profile = await this.prisma.driverProfile.findUnique({
            where: { userId: driverUserId },
        });

        if (!profile) {
            throw new NotFoundException('Driver profile not found');
        }
        if (!file?.buffer?.length) {
            throw new BadRequestException('Document file is required');
        }

        const docType = docTypeRaw || 'passport';
        const updateField = this.driverDocUrlField(docType);
        if (!this.technicalService) throw new BadRequestException('Закрытое хранилище документов недоступно');
        const stored = await this.technicalService.saveFile(driverUserId, profile.id, docType, file.buffer);
        if (stored.verdict === 'REJECT') throw new BadRequestException(stored.reason);
        const url = `/api/driver/docs/files/${stored.id}`;
        await this.prisma.$transaction(async tx => {
            await tx.$executeRaw`SELECT id FROM "User" WHERE id=${driverUserId} FOR UPDATE`;
            if (!await tx.user.findUnique({where:{id:driverUserId}})) throw new NotFoundException('Аккаунт удалён');
            const current = await tx.driverProfile.findUniqueOrThrow({ where: { id: profile.id } });
            if (current.status === 'REJECTED' &&
                (profile.status !== 'REJECTED' || profile.rejectionReason !== current.rejectionReason)) {
                throw new BadRequestException('Администратор вернул анкету на исправление. Загрузите документ повторно.');
            }
            await tx.driverProfile.update({
                where: { id: profile.id },
                data: {
                    [updateField]: url,
                    ...(current.status === 'REJECTED' || (current.status === 'ACTIVE' && current.manuallyApprovedAt)
                        ? {} : { status: 'PENDING', rejectionReason: null, manuallyApprovedAt: null }),
                },
            });
        });
        return {ok:true,docType,url,quality:stored.verdict,qualityReason:stored.reason};
    }

    private driverDocUrlField(docType: string) {
        switch (docType) {
            case 'selfie':
                return 'selfieUrl';
            case 'techPassportFront':
                return 'techPassportFrontUrl';
            case 'techPassportBack':
            case 'osago':
                return 'techPassportBackUrl';
            case 'driverLicense':
                return 'driverLicenseUrl';
            case 'passport':
            default:
                return 'passportUrl';
        }
    }

    async completeDocs(driverUserId: string, dto: CompleteDriverDocsDto) {
        const profile = await this.prisma.driverProfile.findUnique({
            where: { userId: driverUserId },
        });

        if (!profile) {
            throw new NotFoundException('Driver profile not found');
        }

        for (const key of ['selfieUrl','techPassportFrontUrl','techPassportBackUrl','driverLicenseUrl','passportUrl']) {
            const value=dto[key]; if(!value || value===profile[key]) continue;
            const match=String(value).match(/^\/api\/driver\/docs\/files\/([a-f0-9]{32})$/);
            const stored=match?await this.prisma.techFile.findUnique({where:{id:match[1]}}):null;
            if(!stored||stored.userId!==driverUserId||stored.verdict==='REJECT'||stored.deletedAt) throw new BadRequestException('Документ должен быть загружен владельцем и пройти проверку');
        }

        const updated = await this.prisma.$transaction(async tx => {
            await tx.$executeRaw`SELECT id FROM "User" WHERE id=${driverUserId} FOR UPDATE`;
            const current = await tx.driverProfile.findUniqueOrThrow({ where: { userId: driverUserId } });
            if (current.status === 'REJECTED') {
                if (Object.values(driverReviewDocuments).some(field => !current[field])) {
                    throw new BadRequestException('Загрузите все документы, отмеченные для повторной проверки');
                }
                if (Object.values(driverReviewDocuments).some(field => dto[field] && dto[field] !== current[field])) {
                    throw new BadRequestException('Для повторной проверки загрузите документы заново');
                }
            }
            return tx.driverProfile.update({
                where: { userId: driverUserId },
                data: {
                    selfieUrl: dto.selfieUrl ?? undefined,
                    techPassportFrontUrl: dto.techPassportFrontUrl ?? undefined,
                    techPassportBackUrl: dto.techPassportBackUrl ?? undefined,
                    driverLicenseUrl: dto.driverLicenseUrl ?? undefined,
                    passportUrl: dto.passportUrl ?? undefined,
                    ...(current.status === 'ACTIVE' && current.manuallyApprovedAt
                        ? {} : { status: 'PENDING', rejectionReason: null, manuallyApprovedAt: null }),
                },
            });
        });
        return updated;
    }

    private haversine(lat1: number, lng1: number, lat2: number, lng2: number): number {
        const R = 6371;
        const dLat = this.toRad(lat2 - lat1);
        const dLng = this.toRad(lng2 - lng1);
        const a =
            Math.sin(dLat / 2) * Math.sin(dLat / 2) +
            Math.cos(this.toRad(lat1)) * Math.cos(this.toRad(lat2)) *
            Math.sin(dLng / 2) * Math.sin(dLng / 2);
        const c = 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
        return R * c;
    }

    private toRad(deg: number): number {
        return deg * (Math.PI / 180);
    }

    private parsePositiveNumber(value: string | undefined | null, fallback: number): number {
        const parsed = parseFloat(value || '');
        return Number.isFinite(parsed) && parsed > 0 ? parsed : fallback;
    }

    private async getDriverMinOnlineBalance(currency = 'KZT'): Promise<number> {
        if (await russiaCommissionPromotionActive(this.prisma, currency)) return 0;
        const setting = await this.prisma.appSettings.findUnique({
            where: { key: currency === 'RUB' ? 'driverMinOnlineBalanceRub' : 'driverMinOnlineBalance' },
        });
        return this.parsePositiveNumber(setting?.value, 100);
    }

    private async ensureDriverCanStayOnline(driverUserId: string, driverId: string, selectedCityId?: string) {
        const online = await this.prisma.driverOnline.findUnique({ where: { driverId }, include: { city: true } });
        const user = await this.prisma.user.findUnique({ where: { id: driverUserId }, select: { cityId: true } });
        const cityId = selectedCityId ?? online?.cityId ?? user?.cityId;
        const city = cityId ? await this.prisma.city.findUnique({ where: { id: cityId } }) : null;
        const currency = currencyForCountry(city?.countryCode);
        const symbol = currency === 'RUB' ? '₽' : '₸';
        const minBalance = await this.getDriverMinOnlineBalance(currency);
        if (minBalance <= 0) return;

        const wallet = await this.prisma.wallet.findUnique({
            where: { userId: driverUserId },
            select: { money: true, moneyRub: true },
        });
        const balance = wallet?.[moneyField(currency)] ?? 0;
        if (balance >= minBalance) return;

        await this.prisma.driverOnline.update({
            where: { driverId },
            data: { isOnline: false },
        }).catch(() => null);
        this.realtimeService.publish({
            type: 'driver.online.changed',
            entity: 'driver',
            entityId: driverId,
            at: new Date().toISOString(),
            payload: {
                isOnline: false,
                reason: 'LOW_BALANCE',
                balance,
                minBalance,
            },
        });
        throw new BadRequestException(
            `Для выхода на линию нужен баланс не меньше ${minBalance} ${symbol}. Сейчас доступно ${balance} ${symbol}. Пополните баланс.`,
        );
    }

    private async recordRideEventSafe(input: {
        orderId: string;
        fromStatus?: string | null;
        toStatus: string;
        actorUserId?: string | null;
        actorRole?: string | null;
        source?: string | null;
        reason?: string | null;
        payload?: Record<string, unknown>;
    }) {
        try {
            await (this.prisma as any).rideEvent.create({
                data: {
                    orderId: input.orderId,
                    fromStatus: input.fromStatus ?? null,
                    toStatus: input.toStatus,
                    actorUserId: input.actorUserId ?? null,
                    actorRole: input.actorRole ?? null,
                    source: input.source ?? null,
                    reason: input.reason ?? null,
                    payload: input.payload ?? undefined,
                },
            });
        } catch (_) {
            // Ignore until ride_events migration is applied.
        }
    }

    private async ensureDriverActivityState(driverId: string) {
        if (!driverActivityEnabled()) {
            return { activityScore: DRIVER_ACTIVITY_RULES.initialScore, activityBlockedUntil: null };
        }
        const stats = await this.prisma.driverServiceStats.findUnique({
            where: { driverId },
        });
        if (!stats) {
            return this.prisma.driverServiceStats.create({
                data: { driverId, activityScore: DRIVER_ACTIVITY_RULES.initialScore },
            });
        }

        if (
            stats.activityScore <= 0 &&
            stats.activityBlockedUntil &&
            stats.activityBlockedUntil <= new Date()
        ) {
            return this.prisma.driverServiceStats.update({
                where: { driverId },
                data: {
                    activityScore: DRIVER_ACTIVITY_RULES.restoredScore,
                    activityBlockedUntil: null,
                },
            });
        }

        return stats;
    }

    private async getOfferAcceptWindowSec(): Promise<number> {
        const setting = await this.prisma.appSettings.findUnique({
            where: { key: 'driverOfferAcceptSec' },
        });
        const sec = parseInt(setting?.value || '30', 10);
        if (!Number.isFinite(sec) || sec <= 0) return 30;
        return sec;
    }
}
