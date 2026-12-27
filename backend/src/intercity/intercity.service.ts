import { APP_UI_KEY, requireAppBookingEnabled } from '../common/app-ui-settings';
import { intercityRouteEndpointFilters, intercityRouteEndpointsMatch } from '../common/intercity-route-city';
import { INTERCITY_OFFER_WINDOW_MS, requireNoOtherDriverOffer } from '../common/pending-driver-offer';
import type { IntercityRequest, Prisma } from '@prisma/client';
import { readPassengerMinPrice, requirePassengerMinPrice } from '../common/passenger-min-price';
import { directPaymentFor, directPaymentMethods, directPaymentSelect } from '../common/direct-ride-payment';
import { requireNoDuplicateDeparture, departureDay } from '../common/intercity-departure-duplicate';
import {notifyDeliveryDrivers} from '../common/delivery-notification';
import { notifyCityMarketDrivers } from '../common/driver-market-push';
import {notifyTripChat} from '../common/trip-chat-notification';
import {reviseDriverRating,ratingReviewHint} from '../common/driver-rating-review';
import {routeMatchesRequestSchedule} from '../common/driver-route-schedule';
import { matchesIntercityOrigin } from '../common/intercity-origin-expansion';
import { intercityCityPoint } from '../common/intercity-city-point';
import { russiaCommissionPromotionActive } from '../common/russia-commission-promotion';
import { bonusPart, lockPassengerBonusWallet, settleBonusRidePayment } from '../common/bonus-ride-payment';
import { driverPerformance } from '../common/driver-performance';
import { ensureRouteTopWindow, canSeePriorityRequest } from '../common/driver-route-top';
import { lockIncomeAccounting, recordCashDriverIncome } from '../tax/tax-ledger';
import { passengerLeaving } from '../common/passenger-leaving';
import { RealtimeService } from '../realtime/realtime.service';
import { PushService } from '../notifications/push.service';
import { CardPaymentsService } from '../payments/card-payments.service';
import { startTripVerification, finishTripVerification } from '../common/trip-verification';
import { consumeLockedBonus } from '../common/currency';
import { creditDriverDailyBonus } from '../common/driver-daily-bonus';
import { applyDriverActivity } from '../common/driver-activity';
import { DRIVER_ACTIVITY_RULES } from '../common/driver-performance';
import { creditRideReferrals } from '../common/referral-bonus';
import { moneyField, bonusField } from '../common/currency';
import { requireNoActivePassengerOrder } from '../common/active-passenger-order';
import { GeoService } from '../geo/geo.service';
import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from "@nestjs/common";
import { PrismaService } from "../prisma.service";
import { normalizeClientDateTime } from "../common/date-time.util";

@Injectable()
export class IntercityService {
  constructor(private prisma: PrismaService, private geoService: GeoService, private cardPayments: CardPaymentsService, private realtime: RealtimeService, private push: PushService) {}

  private async chatParticipant(db: any, requestId: string, userId: string) {
    const request = await db.intercityRequest.findUnique({where:{id:requestId}});
    if (!request) throw new NotFoundException('Заявка не найдена');
    if (request.passengerId !== userId && request.selectedDriverId !== userId) throw new ForbiddenException('Нет доступа к этому чату');
    if (!request.selectedDriverId || request.status === 'OPEN') throw new BadRequestException('Чат доступен после подтверждения заказа');
    return request;
  }

  async getChat(requestId: string, userId: string) {
    const request = await this.chatParticipant(this.prisma,requestId,userId);
    const messages = await this.prisma.intercityChatMessage.findMany({where:{requestId},orderBy:{createdAt:'desc'},take:200,include:{sender:{select:{publicId:true,name:true}}}});
    return messages.reverse().map(message=>({...message,isMine:message.senderId===userId,participantRole:message.senderId===request.passengerId?'PASSENGER':'DRIVER'}));
  }

  async sendChat(requestId: string, userId: string, text: unknown) {
    if (typeof text !== 'string' || !text.trim()) throw new BadRequestException('Введите сообщение');
    if (text.trim().length > 1000) throw new BadRequestException('Сообщение слишком длинное');
    const result = await this.prisma.$transaction(async tx=>{
      await tx.$executeRaw`SELECT id FROM "IntercityRequest" WHERE id=${requestId} FOR UPDATE`;
      const request = await this.chatParticipant(tx,requestId,userId);
      if (!['ACCEPTED','DRIVER_ASSIGNED','DRIVER_EN_ROUTE','DRIVER_ARRIVED','IN_PROGRESS'].includes(request.status)) throw new BadRequestException('Чат закрыт для этого заказа');
      const message=await tx.intercityChatMessage.create({data:{requestId,senderId:userId,text:text.trim()},include:{sender:{select:{publicId:true,name:true}}}});
      return {message:{...message,isMine:true,participantRole:request.passengerId===userId?'PASSENGER':'DRIVER'},request};
    });
    const passengerSender=result.request.passengerId===userId;
    notifyTripChat(this.realtime,this.push,{kind:'INTERCITY',tripId:requestId,messageId:result.message.id,recipientUserId:passengerSender?result.request.selectedDriverId!:result.request.passengerId,recipientRole:passengerSender?'DRIVER':'PASSENGER'});
    return result.message;
  }

  async rateDriver(requestId: string, userId: string, rating: unknown, reason: unknown) {
    if (!Number.isInteger(rating) || Number(rating)<1 || Number(rating)>5) throw new BadRequestException('Выберите оценку от 1 до 5');
    const value=Number(rating),explanation=typeof reason==='string'?reason.trim():'';
    const low=value<=2;
    if(low && (explanation.length<10 || explanation.length>2000)) throw new BadRequestException('Для низкой оценки опишите случившееся: от 10 до 2000 символов');
    const driverId=await this.prisma.$transaction(async tx=>{
      const request=await tx.intercityRequest.findUnique({where:{id:requestId}});
      if(!request || request.passengerId!==userId) throw new ForbiddenException('Нет доступа к этой поездке');
      if(request.status!=='COMPLETED' || !request.selectedDriverId) throw new BadRequestException('Оценить водителя можно после завершения поездки');
      const profile=await tx.driverProfile.findUnique({where:{userId:request.selectedDriverId},select:{id:true}});
      if(!profile) throw new BadRequestException('Профиль водителя не найден');
      await tx.$executeRaw`SELECT id FROM "DriverProfile" WHERE id=${profile.id} FOR UPDATE`;
      const changed=await tx.intercityRequest.updateMany({where:{id:requestId,passengerId:userId,status:'COMPLETED',driverRating:null},data:{driverRating:value,driverRatingStatus:low?'PENDING':'COUNTED',driverRatingReason:low?explanation:null}});
      if(changed.count!==1) throw new BadRequestException('Оценка уже отправлена');
      if(low) await tx.complaint.create({data:{type:'LOW_DRIVER_RATING',status:'NEW',text:JSON.stringify({rating:value,reason:explanation,automation:ratingReviewHint(explanation)}),userId,driverId:profile.id,intercityRequestId:requestId}});
      else await reviseDriverRating(tx,profile.id,null,value);
      return profile.id;
    });
    this.realtime?.publish?.({type:'driver.rating.updated',entity:'driver',entityId:driverId,at:new Date().toISOString(),payload:{driverId,intercityRequestId:requestId}});
    return {success:true,pendingReview:low};
  }

  async passengerLeaving(requestId: string, userId: string) {
    return passengerLeaving(this.prisma, 'INTERCITY', requestId, userId, this.realtime, this.push);
  }

  private toRad(value: number) {
    return (value * Math.PI) / 180;
  }

  private haversineKm(
    fromLat?: number | null,
    fromLng?: number | null,
    toLat?: number | null,
    toLng?: number | null,
  ) {
    if (
      fromLat == null ||
      fromLng == null ||
      toLat == null ||
      toLng == null
    ) {
      return 0;
    }
    const radiusKm = 6371;
    const dLat = this.toRad(toLat - fromLat);
    const dLng = this.toRad(toLng - fromLng);
    const a =
      Math.sin(dLat / 2) * Math.sin(dLat / 2) +
      Math.cos(this.toRad(fromLat)) *
        Math.cos(this.toRad(toLat)) *
        Math.sin(dLng / 2) *
        Math.sin(dLng / 2);
    return radiusKm * (2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a)));
  }

  private normalizeRequestType(raw?: string | null) {
    const normalized = (raw || "").trim().toUpperCase();
    if (
      [
        "INTERCITY",
        "CITY_AUCTION",
        "DELIVERY_CITY",
        "DELIVERY_INTERCITY",
        "DELIVERY_RF",
      ].includes(normalized)
    ) {
      return normalized;
    }
    if (normalized) throw new BadRequestException("Invalid request type");
    return "INTERCITY";
  }

  private normalizePaymentMethod(raw?: string | null, requestType?: string) {
    const normalizedRaw = (raw || "").trim().toUpperCase();
    const normalized = normalizedRaw === "BONUS" ? "BONUSES" : normalizedRaw;
    if (["BONUSES", "CASH_BONUS"].includes(normalized) && requestType?.startsWith("DELIVERY")) {
      throw new BadRequestException("Bonuses are not available for delivery");
    }
    if (["CASH", "CARD", "CARD_TRANSFER", "BONUSES", "CASH_BONUS", ...directPaymentMethods].includes(normalized)) {
      return normalized;
    }
    return "CASH";
  }

  private normalizeLocationSource(raw?: string | null) {
    const normalized = (raw || "").trim().toUpperCase();
    if (["GEOCODED", "MANUAL", "MAP_PIN"].includes(normalized)) {
      return normalized;
    }
    return "GEOCODED";
  }

  private coerceNullableNumber(value: unknown) {
    if (value == null || value === "") return null;
    const parsed =
      typeof value === "number" ? value : Number.parseFloat(String(value));
    return Number.isFinite(parsed) ? parsed : null;
  }

  private coerceNonEmptyString(value: unknown) {
    const text = typeof value === "string" ? value.trim() : "";
    return text.length > 0 ? text : null;
  }

  private requestDisplayRoute(data: {
    requestType: string;
    fromAddressLabel?: string | null;
    toAddressLabel?: string | null;
    fromManualAddress?: string | null;
    toManualAddress?: string | null;
    fromCity?: string | null;
    toCity?: string | null;
  }) {
    const from =
      data.fromManualAddress ||
      data.fromAddressLabel ||
      data.fromCity ||
      "Точка A";
    const to =
      data.toManualAddress || data.toAddressLabel || data.toCity || "Точка B";
    return { from, to };
  }

  async createRequest(
    userId: string,
    data: {
      requestType?: string;
      noBargain?: boolean;
      departureOffsetMinutes?: number;
      fromCity?: string;
      toCity?: string;
      fromLat?: number | null;
      fromLng?: number | null;
      toLat?: number | null;
      toLng?: number | null;
      fromAddressLabel?: string;
      toAddressLabel?: string;
      fromManualAddress?: string;
      toManualAddress?: string;
      fromAddressSource?: string;
      toAddressSource?: string;
      paymentMethod?: string;
      comment?: string;
      baggage?: string;
      seats?: number;
      price?: number;
      date: Date | string;
      hasUnconfirmedLocation?: boolean;
      itemDescription?: string;
      itemWeightKg?: number;
      itemDimensions?: string;
      recipientContact?: string;
    },
  ) {
    const requestType = this.normalizeRequestType(data.requestType);
    const appUi = await this.prisma.appSettings.findUnique({ where: { key: APP_UI_KEY } });
    requireAppBookingEnabled(appUi?.value, requestType === 'CITY_AUCTION' ? 'CITY' : requestType);
    if (![data.fromCity, data.fromAddressLabel, data.fromManualAddress].some(value => typeof value === 'string' && value.trim().length >= 2) || ![data.toCity, data.toAddressLabel, data.toManualAddress].some(value => typeof value === 'string' && value.trim().length >= 2)) throw new BadRequestException('From and to locations are required');
    if (data.itemWeightKg != null && (typeof data.itemWeightKg !== 'number' || !Number.isFinite(data.itemWeightKg) || data.itemWeightKg <= 0 || data.itemWeightKg > 100000)) throw new BadRequestException('Укажите корректный вес груза');
    for (const [key,limit] of [['fromLat',90],['toLat',90],['fromLng',180],['toLng',180]] as const) {
      if (data[key] != null && (typeof data[key] !== 'number' || !Number.isFinite(data[key]) || Math.abs(data[key]!) > limit)) throw new BadRequestException('Invalid coordinates');
    }

    const requestDate = normalizeClientDateTime(data.date, "date");
    const departureOffsetMinutes = data.departureOffsetMinutes ?? 300;
    departureDay(requestDate, departureOffsetMinutes);
    const paymentMethod = this.normalizePaymentMethod(
      data.paymentMethod,
      requestType,
    );
    const cityPoint = requestType === 'INTERCITY' && (data.fromLat == null || data.fromLng == null)
      ? intercityCityPoint(data.fromCity) : null;
    const fromLat = cityPoint?.lat ?? this.coerceNullableNumber(data.fromLat);
    const fromLng = cityPoint?.lng ?? this.coerceNullableNumber(data.fromLng);
    if (requestType === 'INTERCITY' && (fromLat == null || fromLng == null)) {
      throw new BadRequestException('Выберите город отправления из списка или укажите точку подачи на карте');
    }
    const toLat = this.coerceNullableNumber(data.toLat);
    const toLng = this.coerceNullableNumber(data.toLng);
    const fromAddressLabel =
      this.coerceNonEmptyString(data.fromAddressLabel) ??
      this.coerceNonEmptyString(data.fromCity);
    const toAddressLabel =
      this.coerceNonEmptyString(data.toAddressLabel) ??
      this.coerceNonEmptyString(data.toCity);
    const fromManualAddress = this.coerceNonEmptyString(data.fromManualAddress);
    const toManualAddress = this.coerceNonEmptyString(data.toManualAddress);
    const fromSource = this.normalizeLocationSource(data.fromAddressSource);
    const toSource = this.normalizeLocationSource(data.toAddressSource);
    const route = this.requestDisplayRoute({
      requestType,
      fromAddressLabel,
      toAddressLabel,
      fromManualAddress,
      toManualAddress,
      fromCity: data.fromCity ?? null,
      toCity: data.toCity ?? null,
    });
    if (!route.from || !route.to) {
      throw new BadRequestException("From and to locations are required");
    }
    if (requestType.startsWith("DELIVERY") && paymentMethod === "BONUSES") {
      throw new BadRequestException("Bonuses are not available for delivery");
    }
    if (
      requestType.startsWith("DELIVERY") &&
      !this.coerceNonEmptyString(data.itemDescription)
    ) {
      throw new BadRequestException("Delivery item description is required");
    }
    const hasUnconfirmedLocation =
      cityPoint != null ||
      data.hasUnconfirmedLocation === true ||
      fromSource === "MANUAL" ||
      toSource === "MANUAL" ||
      fromLat == null ||
      fromLng == null ||
      toLat == null ||
      toLng == null;
    const seats =
      Number.isFinite(data.seats as number) && (data.seats as number) > 0
        ? Math.max(1, Math.trunc(data.seats as number))
        : 1;
    const price =
      Number.isFinite(data.price as number) && (data.price as number) >= 0
        ? Number(data.price)
        : 0;

    if (data.noBargain === true && (price <= 0 || price > 10000000)) throw new BadRequestException('Укажите корректную цену без торга');

    // Delivery address labels may omit the city. Keep route matching on canonical cities,
    // while retaining the full pickup/drop-off labels for the trip itself.
    const deliveryRouteCities = requestType.startsWith('DELIVERY') && this.geoService.cityNameAtPoint
      ? await Promise.all([fromLat != null && fromLng != null ? this.geoService.cityNameAtPoint(fromLat, fromLng, data.fromCity) : null, toLat != null && toLng != null ? this.geoService.cityNameAtPoint(toLat, toLng, data.toCity) : null])
      : [null, null];
    const currency = await this.geoService.departureCurrency(fromLat, fromLng, data.fromCity);
    if (requestType === 'CITY_AUCTION') {
      await requirePassengerMinPrice(this.prisma, currency, price);
    } else if (price <= 0) {
      throw new BadRequestException('Укажите желаемую цену заказа');
    }
    if (currency !== 'KZT' && (directPaymentMethods as readonly string[]).includes(paymentMethod)) {
      throw new BadRequestException('Переводы Kaspi и Halyk доступны для поездок в тенге');
    }
    const paymentCardId = paymentMethod === 'CARD' ? await this.cardPayments.cardForOrder(userId, currency) : null;
    const createdRequest = await this.prisma.$transaction(async (tx) => {
      if (requestType === 'INTERCITY') await requireNoDuplicateDeparture(tx,userId,'PASSENGER',{
        fromCity:this.coerceNonEmptyString(data.fromCity) || route.from,toCity:this.coerceNonEmptyString(data.toCity) || route.to,
        date:requestDate,offset:departureOffsetMinutes});
      await requireNoActivePassengerOrder(tx, userId, requestType === 'INTERCITY');
      const created = await tx.intercityRequest.create({
      data: {
        passengerId: userId,
        noBargain: data.noBargain === true,
        departureOffsetMinutes: data.departureOffsetMinutes ?? null,
        currency,
        requestType,
        fromCity: requestType === 'INTERCITY' ? this.coerceNonEmptyString(data.fromCity) || route.from : deliveryRouteCities[0] || this.coerceNonEmptyString(data.fromCity) || route.from,
        toCity: requestType === 'INTERCITY' ? this.coerceNonEmptyString(data.toCity) || route.to : deliveryRouteCities[1] || this.coerceNonEmptyString(data.toCity) || route.to,
        fromLat,
        fromLng,
        toLat,
        toLng,
        fromAddressLabel,
        toAddressLabel,
        fromManualAddress,
        toManualAddress,
        fromAddressSource: fromSource,
        toAddressSource: toSource,
        paymentMethod,
        paymentCardId,
        comment: this.coerceNonEmptyString(data.comment),
        baggage: this.coerceNonEmptyString(data.baggage),
        seats,
        price,
        date: requestDate,
        hasUnconfirmedLocation,
        itemDescription: this.coerceNonEmptyString(data.itemDescription),
        itemWeightKg: this.coerceNullableNumber(data.itemWeightKg),
        itemDimensions: this.coerceNonEmptyString(data.itemDimensions),
        recipientContact: this.coerceNonEmptyString(data.recipientContact),
        status: "OPEN",
      },
      });
      await ensureRouteTopWindow(tx,created);
      return created;
    });
    this.realtime?.publish?.({type:'intercity.requests.changed',entity:'system',at:new Date().toISOString()});
    void notifyDeliveryDrivers(this.prisma,this.push,createdRequest).catch(error=>console.warn('Delivery notification failed:',error?.name || 'Error'));
    void notifyCityMarketDrivers(this.prisma, this.push, createdRequest).catch(() => undefined);
    return createdRequest;
  }

  async getOpenRequests() {
    return this.prisma.intercityRequest.findMany({
      where: { status: 'OPEN' },
      select: { id: true, requestType: true, fromCity: true, toCity: true, date: true, seats: true, price: true, currency: true },
      orderBy: [{ date: 'asc' }, { createdAt: 'desc' }],
    });
  }

  async getMyRequests(passengerId: string) {
    return this.prisma.intercityRequest.findMany({
      where: { passengerId },
      include: {
        offers: true,
      },
      orderBy: { createdAt: "desc" },
    });
  }

  async getRequest(passengerId: string, requestId: string) {
    const request = await this.requireOwnedRequest(passengerId, requestId);
    if (request.requestType === 'INTERCITY' && request.status === 'OPEN') {
      await this.prisma.intercityOffer.updateMany({where:{requestId,status:'PENDING',isDirect:false,updatedAt:{lte:new Date(Date.now()-30000)}},data:{status:'EXPIRED'}});
    }

    const offers = await this.prisma.intercityOffer.findMany({
      where: { requestId, status: { notIn: ['INVITED', 'INVITE_DECLINED'] } },
      orderBy: [{ price: "asc" }, { createdAt: "asc" }],
    });

    const route = request.reservedRouteId ? await this.prisma.driverIntercityRoute.findUnique({where:{id:request.reservedRouteId},select:{departureAt:true,departureOffsetMinutes:true,seatsTotal:true,seatsAvailable:true}}) : null;
    const online = request.selectedDriverId && ['ACCEPTED','DRIVER_ASSIGNED','DRIVER_EN_ROUTE','DRIVER_ARRIVED','IN_PROGRESS'].includes(request.status)
      ? await this.prisma.driverOnline.findFirst({where:{driver:{userId:request.selectedDriverId}},select:{lastLat:true,lastLng:true,lastLocationAt:true,lastAccuracy:true}}) : null;
    const freshLocation = online?.lastAccuracy != null && online.lastAccuracy <= 100 && online.lastLocationAt && online.lastLocationAt.getTime() > Date.now()-120000 && online.lastLat != null && online.lastLng != null ? {lat:online.lastLat,lng:online.lastLng,at:online.lastLocationAt} : null;
    const details = request.selectedDriverId &&
      ['ACCEPTED','DRIVER_ASSIGNED','DRIVER_EN_ROUTE','DRIVER_ARRIVED','IN_PROGRESS'].includes(request.status) &&
      (directPaymentMethods as readonly string[]).includes(request.paymentMethod)
      ? directPaymentFor(request.paymentMethod, (await this.prisma.driverProfile.findUnique({
          where: { userId: request.selectedDriverId },
          select: { paymentDetails: { select: directPaymentSelect } },
        }))?.paymentDetails) : null;
    return {
      ...request,
      directPayment: details,
      paymentFare: offers.find(offer => offer.id === request.selectedOfferId)?.price ?? request.price,
      pickupProgress: {route,driverLocation:freshLocation,
        agreedDepartureAt: offers.find(offer => offer.id === request.selectedOfferId)?.departureAt ?? null},
      cardPayment: this.cardPayments ? await this.cardPayments.state('INTERCITY',request.id) : null,
      offers: await this.enrichOffers(offers, request.requestType),
    };
  }

  private validateDepartureOffer(request: IntercityRequest, departureAt: Date) {
    if (request.requestType !== 'INTERCITY' ||
        !Number.isFinite(departureAt.getTime()) || departureAt <= new Date()) {
      throw new BadRequestException('Предложите будущее время отправления для межгорода');
    }
    const offset = request.departureOffsetMinutes ?? 300;
    if (departureDay(departureAt, offset) !== departureDay(request.date, offset)) {
      throw new BadRequestException('Предложите другое время в день поездки');
    }
  }

  async createOffer(
    driverId: string,
    requestId: string,
    data: { price: number; seats?: number; comment?: string; departureAt?: string },
    notifyPassenger = true,
  ) {
    const request = await this.prisma.intercityRequest.findUnique({
      where: { id: requestId },
    });

    if (!request || request.status !== "OPEN") {
      throw new NotFoundException("Request not found or not open");
    }
    const requestedPrice = Number(data.price);
    const price = notifyPassenger && !request.noBargain && requestedPrice !== request.price
      ? this.roundOfferPrice(requestedPrice)
      : requestedPrice;
    const seats = Number(data.seats);
    if (!Number.isFinite(price) || price <= 0) {
      throw new BadRequestException("Offer price must be valid");
    }
    const requestType = this.normalizeRequestType(
      request.requestType?.toString(),
    );
    if (
      requestType === "INTERCITY" &&
      (!Number.isFinite(seats) || seats <= 0)
    ) {
      throw new BadRequestException("Seats must be valid");
    }
    const requestSeats = Math.max(1, Math.trunc(Number(request.seats ?? 1)));
    const normalizedSeats =
      requestType === "INTERCITY"
        ? Math.max(requestSeats, Math.trunc(seats))
        : 1;
    const comment = this.coerceNonEmptyString(data.comment);
    await this.ensureDriverCanHandleRequest(driverId, request);
    const profile = await this.prisma.driverProfile.findUnique({where:{userId:driverId},include:{serviceStats:true}});
    if(!profile || !['ACTIVE','APPROVED'].includes(profile.status) || (requestType==='INTERCITY' && !profile.acceptIntercity) || (requestType.startsWith('DELIVERY') && !profile.acceptDelivery) || (requestType==='CITY_AUCTION' && !profile.acceptCityAuction) || driverPerformance(profile).activity.blocked) throw new BadRequestException('Водителю нужен активный одобренный профиль и включённый режим этого заказа');

    const result=await this.prisma.$transaction(async tx=>{
      await lockIncomeAccounting(tx);
      await tx.$executeRaw`SELECT id FROM "IntercityRequest" WHERE id=${requestId} FOR UPDATE`;
      const fresh=await tx.intercityRequest.findUnique({where:{id:requestId}});
      if(!fresh || fresh.status!=='OPEN') throw new BadRequestException('Этот заказ уже принят другим водителем или закрыт');
      await requireNoOtherDriverOffer(tx, profile, requestId);
      if (!notifyPassenger && (fresh.noBargain || fresh.price !== price)) {
        throw new BadRequestException('Цена или условия заказа изменились. Обновите заявку');
      }
      const departureAt = data.departureAt != null ? new Date(data.departureAt) : null;
      if (departureAt) this.validateDepartureOffer(fresh, departureAt);
      if (fresh.passengerId === driverId) throw new BadRequestException('Нельзя откликнуться на свой заказ');
      const proposedTrip = { ...fresh, date: departureAt ?? fresh.date };
      const needsNewRoute = requestType === 'INTERCITY' && await this.ensureDriverRouteHasSeats(
        driverId, proposedTrip, normalizedSeats, tx,
        fresh.date > new Date(),
      );
      const previousOffers = await tx.intercityOffer.findMany({
        where: { requestId, driverId, status: { in: ['PENDING', 'INVITED', 'INVITE_DECLINED'] } },
      });
      const existing = previousOffers.find(offer => offer.status !== 'INVITE_DECLINED');
      const wasInvited = existing?.isDirect || previousOffers.some(offer => offer.status === 'INVITE_DECLINED');
      if (fresh.noBargain && price !== fresh.price) throw new BadRequestException('Без торга: укажите цену пассажира');
      if (!wasInvited && !fresh.originExpandedAt) {
        const window = await ensureRouteTopWindow(tx, fresh);
        if (!canSeePriorityRequest(window, profile.id)) throw new BadRequestException('Заказ сначала предложен водителю в топе. Повторите после окончания первого доступа');
      }
      if (needsNewRoute) await this.publishRouteFromOffer(tx, profile, proposedTrip, normalizedSeats);
      const payload = { price, seats: normalizedSeats, comment, departureAt, status: 'PENDING', isDirect: existing?.isDirect ?? false, originOnly: false };
      if (notifyPassenger && existing?.status === 'PENDING' &&
          (existing.isDirect || requestType !== 'INTERCITY' ||
           existing.updatedAt.getTime() + INTERCITY_OFFER_WINDOW_MS > Date.now()) &&
          !needsNewRoute && !existing.originOnly && existing.price === price && existing.seats === normalizedSeats && existing.comment === comment &&
          existing.departureAt?.getTime() === departureAt?.getTime()) {
        return { offer: existing, changed: false };
      }
      const offer = existing
        ? await tx.intercityOffer.update({where:{id:existing.id},data:payload})
        : await tx.intercityOffer.create({data:{requestId,driverId,...payload}});
      if (!notifyPassenger) {
        await this.confirmOffer(tx, offer.id, fresh.passengerId, price, price);
      }
      return { offer, changed: true };
    });
    if (result.changed) {
      this.realtime?.publish?.({type:'intercity.requests.changed',entity:'system',at:new Date().toISOString()});
      if (notifyPassenger) {
        void this.push?.sendToUser?.(
          request.passengerId,
          {title:'Водитель предложил цену',body:`Новое предложение: ${result.offer.price} ${request.currency==='RUB'?'руб.':'тг'}`,data:{type:'intercity_offer',orderId:requestId,route:`/intercity/request/${requestId}`}},
        ).catch(()=>false);
      } else {
        this.notifyAcceptedOffer(request, driverId);
      }
    }
    return result.offer;
  }

  private async matchingDrivers(request: IntercityRequest) {
    const routes = await this.prisma.driverIntercityRoute.findMany({
      where: {
        isActive: true,
        seatsAvailable: { gte: request.seats },
        driver: { userId: { not: request.passengerId }, status: { in: ['ACTIVE', 'APPROVED'] }, acceptIntercity: true, user: { blockedAt: null } },
        AND: [
          { OR: intercityRouteEndpointFilters(request, 'from') },
          { OR: intercityRouteEndpointFilters(request, 'to') },
        ],
      },
      include: { driver: { select: { userId: true, carModel: true, user: { select: { name: true } } } } },
      orderBy: { departureAt: 'asc' },
    });
    const now = Date.now();
    return routes.filter(route => intercityRouteEndpointsMatch(route, request) && routeMatchesRequestSchedule(route, request))
      .sort((a, b) => {
        const priority = Number((b.topUntil?.getTime() ?? 0) > now) - Number((a.topUntil?.getTime() ?? 0) > now);
        return priority || b.createdAt.getTime() - a.createdAt.getTime();
      });
  }

  async invitationDrivers(passengerId: string, requestId: string) {
    const request = await this.requireOwnedRequest(passengerId, requestId);
    if (request.status !== 'OPEN' || request.requestType !== 'INTERCITY') return [];
    const routes = await this.matchingDrivers(request);
    const responses = await this.prisma.intercityOffer.findMany({
      where: { requestId },
      orderBy: { updatedAt: 'desc' },
      distinct: ['driverId'],
      select: { driverId: true, status: true },
    });
    const statuses = new Map(responses.map(offer => [offer.driverId, offer.status]));
    const drivers = new Map<string, object>();
    for (const route of routes) {
      const {userId, carModel, user} = route.driver;
      if (!drivers.has(userId)) drivers.set(userId, {
        driverId: userId, name: user.name, carModel, departureAt: route.departureAt,
        departureOffsetMinutes: route.departureOffsetMinutes, seatsAvailable: route.seatsAvailable,
        status: statuses.get(userId) ?? null,
      });
    }
    return [...drivers.values()];
  }

  async inviteDriver(passengerId: string, requestId: string, driverId: string) {
    const request = await this.requireOwnedRequest(passengerId, requestId);
    if (request.status !== 'OPEN' || request.requestType !== 'INTERCITY' || request.price <= 0) {
      throw new BadRequestException('Для приглашения нужна открытая заявка с вашей ценой');
    }
    if (!(await this.matchingDrivers(request)).some(route => route.driver.userId === driverId)) {
      throw new BadRequestException('Маршрут водителя больше не подходит к заявке');
    }
    const created = await this.prisma.$transaction(async tx => {
      await tx.$executeRaw`SELECT id FROM "IntercityRequest" WHERE id=${requestId} FOR UPDATE`;
      const fresh = await tx.intercityRequest.findUniqueOrThrow({ where: { id: requestId } });
      if (fresh.status !== 'OPEN') throw new BadRequestException('Заявка уже закрыта');
      const previous = await tx.intercityOffer.findFirst({
        where: { requestId, driverId, status: { in: ['INVITED', 'INVITE_DECLINED', 'PENDING', 'ACCEPTED'] } },
      });
      if (previous) return false;
      await this.ensureDriverRouteHasSeats(driverId, fresh, fresh.seats, tx);
      await tx.intercityOffer.create({
        data: { requestId, driverId, price: fresh.price, seats: fresh.seats, isDirect: true, status: 'INVITED' },
      });
      return true;
    });
    if (created) {
      this.realtime?.publish?.({type:'intercity.requests.changed',entity:'system',at:new Date().toISOString()});
      void this.push?.sendToUser?.(driverId, {
        title: 'Пассажир предложил вам заказ',
        body: `${request.fromCity} → ${request.toCity}`,
        data: { type: 'intercity_invitation', orderId: requestId, route: '/driver/home?feed=intercity' },
      }).catch(() => false);
    }
    return {success:true};
  }

  async declineInvitation(driverId: string, requestId: string) {
    await this.prisma.$transaction(async tx => {
      await tx.$executeRaw`SELECT id FROM "IntercityRequest" WHERE id=${requestId} FOR UPDATE`;
      await tx.intercityOffer.updateMany({
        where: { requestId, driverId, status: 'INVITED', request: { status: 'OPEN' } },
        data: { status: 'INVITE_DECLINED' },
      });
      await tx.intercityOriginAlert.updateMany({
        where: { requestId, driverUserId: driverId, dismissedAt: null, request: { status: 'OPEN' } },
        data: { dismissedAt: new Date() },
      });
    });
    this.realtime?.publish?.({type:'intercity.requests.changed',entity:'system',at:new Date().toISOString()});
    return {success:true};
  }

  async increaseRequestPrice(passengerId: string, requestId: string) {
    const result = await this.prisma.$transaction(async tx => {
      await tx.$executeRaw`SELECT id FROM "IntercityRequest" WHERE id=${requestId} FOR UPDATE`;
      const request = await tx.intercityRequest.findUnique({where:{id:requestId}});
      if (!request || request.passengerId !== passengerId || request.status !== 'OPEN' || request.price + 100 > 10000000) {
        throw new BadRequestException('Цена этой заявки уже не может быть изменена');
      }
      const increase = request.price + 100;
      const price = request.requestType === 'CITY_AUCTION'
        ? Math.max(increase, await readPassengerMinPrice(tx, request.currency))
        : increase;
      const updated = await tx.intercityRequest.update({where:{id:requestId},data:{price}});
      if (request.noBargain) {
        await tx.intercityOffer.updateMany({
          where:{requestId,status:'PENDING',isDirect:false},
          data:{status:'EXPIRED'},
        });
        await tx.intercityOffer.updateMany({
          where:{requestId,status:'PENDING',isDirect:true},
          data:{status:'INVITED',price:updated.price},
        });
      }
      return {price: updated.price};
    });
    this.realtime?.publish?.({type:'intercity.requests.changed',entity:'system',at:new Date().toISOString()});
    return result;
  }

  async acceptPassengerPrice(driverUserId: string,requestId: string) {
    const request=await this.prisma.intercityRequest.findUnique({where:{id:requestId}});
    if(request?.selectedDriverId===driverUserId && ['DRIVER_ASSIGNED','DRIVER_EN_ROUTE','DRIVER_ARRIVED','IN_PROGRESS'].includes(request.status)) return {success:true,alreadyAccepted:true};
    if(!request || request.requestType!=='INTERCITY' || request.status!=='OPEN') throw new BadRequestException('Этот заказ уже принят другим водителем или закрыт');
    if(!(request.price>0)) throw new BadRequestException('Пассажир не указал цену. Отправьте своё предложение');
    // Exact published price: no client amount, no rounding that changes the
    // passenger's consent. Counteroffers still require passenger confirmation.
    try {
      await this.createOffer(driverUserId,requestId,{price:request.price,seats:request.seats},false);
      return {success:true};
    } catch (error) {
      const updated = await this.prisma.intercityRequest.findUnique({where:{id:requestId}});
      if (updated?.selectedDriverId === driverUserId &&
          ['DRIVER_ASSIGNED','DRIVER_EN_ROUTE','DRIVER_ARRIVED','IN_PROGRESS'].includes(updated.status)) {
        return {success:true,alreadyAccepted:true};
      }
      throw error;
    }
  }

  private roundOfferPrice(price: number) {
    if (!Number.isFinite(price) || price <= 0) return 0;
    const step = 50;
    return Math.ceil(price / step) * step;
  }

  async getOffers(passengerId: string, requestId: string) {
    const request = await this.requireOwnedRequest(passengerId, requestId);
    const offers = await this.prisma.intercityOffer.findMany({
      where: { requestId, status: { notIn: ['INVITED', 'INVITE_DECLINED'] } },
      include: { request: true },
    });
    return this.enrichOffers(offers, request.requestType);
  }

  async rejectOffer(passengerId: string, offerId: string) {
    const offer=await this.prisma.intercityOffer.findUnique({where:{id:offerId},include:{request:true}});
    if(!offer || offer.request.passengerId!==passengerId) throw new NotFoundException('Предложение не найдено');
    await this.prisma.$transaction(async tx=>{
      await lockIncomeAccounting(tx);
      await tx.$executeRaw`SELECT id FROM "IntercityRequest" WHERE id=${offer.requestId} FOR UPDATE`;
      const request=await tx.intercityRequest.findUniqueOrThrow({where:{id:offer.requestId}});
      if(request.status!=='OPEN') throw new BadRequestException('Заказ уже принят или закрыт');
      await tx.intercityOffer.updateMany({where:{id:offerId,status:'PENDING'},data:{status:'REJECTED'}});
    });
    this.realtime?.publish?.({type:'intercity.requests.changed',entity:'system',at:new Date().toISOString()});
    return {success:true};
  }

  async acceptOffer(passengerId: string, offerId: string, expectedOfferPrice?: number, expectedDepartureAt?: string | null) {
    const offer = await this.prisma.intercityOffer.findUnique({
      where: { id: offerId },
      include: { request: true },
    });

    if (!offer || offer.request.passengerId !== passengerId) {
      throw new NotFoundException("Offer not found");
    }
    if (
      ["ACCEPTED", "DRIVER_ASSIGNED", "DRIVER_EN_ROUTE", "DRIVER_ARRIVED", "IN_PROGRESS", "COMPLETED"].includes(offer.request.status) &&
      offer.request.selectedOfferId === offerId
    ) {
      return { success: true, alreadyAccepted: true };
    }
    if (offer.request.status !== "OPEN") {
      throw new BadRequestException("Этот заказ уже принят другим водителем или закрыт");
    }

    if (expectedDepartureAt !== undefined && (expectedDepartureAt === null ? null : new Date(expectedDepartureAt).getTime()) !==
        (offer.departureAt?.getTime() ?? null)) {
      throw new BadRequestException('Время отправления изменилось. Обновите предложение');
    }
    const result = await this.prisma.$transaction(async (tx) => {
      await lockIncomeAccounting(tx);
      await tx.$executeRaw`SELECT id FROM "IntercityRequest" WHERE id=${offer.requestId} FOR UPDATE`;
      return this.confirmOffer(tx, offerId, passengerId, expectedOfferPrice ?? offer.price, undefined, offer.departureAt);
    });
    this.realtime?.publish?.({type:'intercity.requests.changed',entity:'system',at:new Date().toISOString()});
    if (!('alreadyAccepted' in result)) this.notifyAcceptedOffer(offer.request, offer.driverId);
    return result;
  }

  private async confirmOffer(
    tx: Prisma.TransactionClient, offerId: string, passengerId: string,
    expectedOfferPrice: number, exactPassengerPrice?: number, expectedDeparture?: Date | null,
  ) {
    const freshOffer = await tx.intercityOffer.findUnique({
      where: { id: offerId },
      include: { request: true },
    });
    if (!freshOffer || freshOffer.request.passengerId !== passengerId) {
      throw new NotFoundException("Offer not found");
    }
    if (
      ["ACCEPTED", "DRIVER_ASSIGNED", "DRIVER_EN_ROUTE", "DRIVER_ARRIVED", "IN_PROGRESS", "COMPLETED"].includes(freshOffer.request.status) &&
      freshOffer.request.selectedOfferId === offerId
    ) {
      return { success: true, alreadyAccepted: true };
    }
    if (freshOffer.request.status !== "OPEN") {
      throw new BadRequestException("Этот заказ уже принят другим водителем или закрыт");
    }

    if(freshOffer.request.noBargain && freshOffer.price!==freshOffer.request.price) throw new BadRequestException('Цена пассажира изменилась');
    if (freshOffer.price !== expectedOfferPrice ||
        (exactPassengerPrice !== undefined && freshOffer.request.price !== exactPassengerPrice)) {
      throw new BadRequestException('Цена предложения изменилась. Обновите заказ');
    }
    if(freshOffer.request.requestType==='INTERCITY' && !freshOffer.isDirect && new Date(freshOffer.updatedAt).getTime()+INTERCITY_OFFER_WINDOW_MS<=Date.now()) throw new BadRequestException('Время предложения истекло. Выберите актуальное предложение');
    if(freshOffer.status!=='PENDING') throw new BadRequestException('Предложение уже отклонено или недоступно');

    if (expectedDeparture !== undefined && expectedDeparture?.getTime() !== freshOffer.departureAt?.getTime()) {
      throw new BadRequestException('Время отправления изменилось. Обновите предложение');
    }
    if (freshOffer.departureAt) this.validateDepartureOffer(freshOffer.request, freshOffer.departureAt);

    const selectedProfile = await tx.driverProfile.findUnique({where:{userId:freshOffer.driverId}});
    const selectedType = freshOffer.request.requestType;
    if (!selectedProfile || !['ACTIVE','APPROVED'].includes(selectedProfile.status) || (selectedType === 'INTERCITY' && !selectedProfile.acceptIntercity) || (selectedType.startsWith('DELIVERY') && !selectedProfile.acceptDelivery) || (selectedType === 'CITY_AUCTION' && !selectedProfile.acceptCityAuction)) throw new BadRequestException('Водитель больше не принимает этот тип заказа');
    const activeCity = await tx.order.findFirst({
      where: { driverId: selectedProfile.id, status: { in: ['DRIVER_ASSIGNED', 'DRIVER_EN_ROUTE', 'DRIVER_ARRIVED', 'IN_PROGRESS'] } },
      select: { id: true },
    });
    if (activeCity) throw new BadRequestException('У водителя уже есть активный заказ');
    await this.chargeDriverForAcceptedIntercityRequest(
      tx,
      freshOffer.request,
      freshOffer.driverId,
    );
    const bonusUsedAmount = await this.chargePassengerBonusForAcceptedOffer(
      tx,
      passengerId,
      freshOffer.request,
      freshOffer.price,
    );
    if (!freshOffer.originOnly) {
      await this.reserveDriverRouteSeatsForAcceptedOffer(
        tx,
        freshOffer.driverId,
        { ...freshOffer.request, date: freshOffer.departureAt ?? freshOffer.request.date },
        freshOffer.seats,
      );
    } else if (freshOffer.request.date <= new Date()) {
      throw new BadRequestException('Время отправления уже прошло');
    }

    await tx.intercityOffer.update({
      where: { id: offerId },
      data: { status: "ACCEPTED" },
    });
    await tx.intercityRequest.update({
      where: { id: freshOffer.requestId },
      data: {
        status: "DRIVER_ASSIGNED",
        selectedOfferId: offerId,
        selectedDriverId: freshOffer.driverId,
        bonusUsedAmount,
        ...(freshOffer.departureAt ? { date: freshOffer.departureAt } : {}),
        acceptedAt: new Date(),
      },
    });
    await this.chargeDriverForMarketRequest(
      tx, { ...freshOffer.request, selectedOfferId: offerId }, freshOffer.driverId, true,
    );
    if (this.cardPayments?.prepareAcceptedTrip) await this.cardPayments.prepareAcceptedTrip(tx, 'INTERCITY', { ...freshOffer.request, price: freshOffer.price }, freshOffer.driverId);
    await tx.intercityOffer.updateMany({
      where: { requestId: freshOffer.requestId, id: { not: offerId } },
      data: { status: "REJECTED" },
    });
    const profile = await tx.driverProfile.findUnique({ where: { userId: freshOffer.driverId } });
    if (profile) await applyDriverActivity(tx, profile.id, `accept:intercity:${freshOffer.requestId}:${profile.id}`, DRIVER_ACTIVITY_RULES.acceptReward);
    return { success: true };
  }

  private notifyAcceptedOffer(request: IntercityRequest, driverId: string) {
    if (request.currency === 'RUB' && request.paymentMethod === 'CARD') this.cardPayments?.startAcceptedPayment?.('INTERCITY', request.id);
    void this.push?.sendIntercityStatusToPassenger(request.id, 'DRIVER_ASSIGNED').catch(() => false);
    void this.push?.sendToUser?.(driverId, {
      title:'Заказ подтверждён',
      body:'Место забронировано. Откройте принятую заявку.',
      data:{type:'order_status',status:'INTERCITY_ACCEPTED',isIntercity:true,orderId:request.id,route:'/driver/home?intercityRequestId='+request.id},
    }).catch(()=>false);
  }

  async withdrawOffer(driverUserId: string, offerId: string) {
    await this.prisma.$transaction(async tx => {
      await lockIncomeAccounting(tx);
      const offer = await tx.intercityOffer.findUnique({ where: { id: offerId }, include: { request: true } });
      if (!offer || offer.driverId !== driverUserId) throw new NotFoundException('Предложение не найдено');
      if (offer.status === 'CANCELLED' || (offer.isDirect && offer.status === 'INVITED')) return;
      if (offer.request.status !== 'OPEN' || offer.status !== 'PENDING') {
        throw new BadRequestException('Предложение уже недоступно');
      }
      const changed = await tx.intercityOffer.updateMany({
        where: { id: offerId, status: 'PENDING' },
        data: { status: offer.isDirect ? 'INVITED' : 'CANCELLED' },
      });
      if (!changed.count) throw new BadRequestException('Предложение уже недоступно');
    });
    this.realtime?.publish?.({type:'intercity.requests.changed',entity:'system',at:new Date().toISOString()});
    return { success: true };
  }

  async cancelRequest(passengerId: string, requestId: string) {
    const request = await this.requireOwnedRequest(passengerId, requestId);

    if (request.status === "CANCELLED") {
      return request;
    }
    if (["IN_PROGRESS", "COMPLETED"].includes(request.status)) throw new BadRequestException('Завершённую поездку нельзя отменить');

    return this.prisma.$transaction(async (tx) => {
      await lockIncomeAccounting(tx);
      await tx.$queryRaw`SELECT id FROM "User" WHERE id=${passengerId} FOR UPDATE`;
      await tx.$executeRaw`SELECT id FROM "IntercityRequest" WHERE id=${requestId} FOR UPDATE`;
      const current = await tx.intercityRequest.findUniqueOrThrow({where:{id:requestId}});
      if (current.status === 'CANCELLED') return current;
      if (['IN_PROGRESS', 'COMPLETED'].includes(current.status)) throw new BadRequestException('Завершённую поездку нельзя отменить');
      await this.restoreCancelledRouteSeats(tx, current);
      await tx.tripVerification.updateMany({where:{id:`INTERCITY:${requestId}`,status:'PENDING'},data:{status:'CANCELLED'}});
      await this.refundPassengerBonusForCancelledRequest(
        tx,
        passengerId,
        requestId,
      );
      await tx.intercityOffer.updateMany({
        where: {
          requestId,
          status: "PENDING",
        },
        data: {
          status: "REJECTED",
        },
      });

      return tx.intercityRequest.update({
        where: { id: requestId },
        data: { status: "CANCELLED" },
      });
    });
  }

  async updateDriverRequestStatus(
    driverUserId: string,
    requestId: string,
    status: string,
  ) {
    const target = (status || "").toString().toUpperCase();
    const allowedTargets = new Set([
      "DRIVER_EN_ROUTE",
      "DRIVER_ARRIVED",
      "IN_PROGRESS",
      "COMPLETED",
      "CANCELLED",
    ]);
    if (!allowedTargets.has(target)) {
      throw new BadRequestException("Invalid intercity request status");
    }

    const request = await this.prisma.intercityRequest.findUnique({
      where: { id: requestId },
    });
    if (!request || request.selectedDriverId !== driverUserId) {
      throw new NotFoundException("Request not found");
    }

    const current = (request.status || "").toString().toUpperCase();
    if (["COMPLETED", "CANCELLED"].includes(current)) {
      return request;
    }

    const transitions: Record<string, Set<string>> = {
      ACCEPTED: new Set(["DRIVER_EN_ROUTE", "DRIVER_ARRIVED", "CANCELLED"]),
      DRIVER_ASSIGNED: new Set(["DRIVER_EN_ROUTE", "DRIVER_ARRIVED", "CANCELLED"]),
      DRIVER_EN_ROUTE: new Set(["DRIVER_ARRIVED", "CANCELLED"]),
      DRIVER_ARRIVED: new Set(["IN_PROGRESS", "CANCELLED"]),
      IN_PROGRESS: new Set(["COMPLETED"]),
    };
    if (!transitions[current]?.has(target)) {
      throw new BadRequestException(
        "Invalid intercity request status transition",
      );
    }

    if (target === "COMPLETED") {
      const completedAt = new Date();
      return this.prisma.$transaction(async (tx) => {
        await lockIncomeAccounting(tx);
        const changed = await tx.intercityRequest.updateMany({ where: { id: requestId, status: request.status }, data: { status: target, completedAt } });
        if (changed.count !== 1) return tx.intercityRequest.findUniqueOrThrow({ where: { id: requestId } });
        const paymentOffer = request.selectedOfferId ? await tx.intercityOffer.findUnique({where:{id:request.selectedOfferId}}) : null;
        if (this.cardPayments?.settleInTransaction) await this.cardPayments.settleInTransaction(tx, 'INTERCITY', {...request, price: paymentOffer?.price ?? request.price, completedAt}, driverUserId);
        await this.chargeDriverForMarketRequest(
          tx,
          request,
          driverUserId,
        );
        const profile = await tx.driverProfile.findUnique({ where: { userId: driverUserId } });
        const verification = profile ? await finishTripVerification(tx, 'INTERCITY', request, profile.id, driverUserId, completedAt) : 'REVIEW';
        if (verification === 'VERIFIED') await creditRideReferrals(tx, {
          id: requestId, currency: request.currency,
          commissionAmount: await this.completionCommission(tx, request, driverUserId),
          passengerId: request.passengerId, driverUserId, intercity: true,
        });
        const acceptedOffer = request.selectedOfferId ? await tx.intercityOffer.findUnique({ where: { id: request.selectedOfferId } }) : null;
        await settleBonusRidePayment(tx, 'INTERCITY', request, driverUserId, acceptedOffer?.price ?? request.price);
        await recordCashDriverIncome(tx, 'INTERCITY', request, driverUserId, acceptedOffer?.price ?? request.price, completedAt);
        if (profile) await creditDriverDailyBonus(tx, profile.id, driverUserId, request.currency, completedAt);
        return tx.intercityRequest.update({
          where: { id: requestId },
          data: { status: target },
        });
      });
    }

    const updated = await this.prisma.$transaction(async tx => {
      if (request.requestType === 'INTERCITY') {
        await lockIncomeAccounting(tx);
        if (target === 'CANCELLED') await tx.$queryRaw`SELECT id FROM "User" WHERE id=${request.passengerId} FOR UPDATE`;
      }
      if (request.requestType === 'INTERCITY' && ['DRIVER_EN_ROUTE','DRIVER_ARRIVED','IN_PROGRESS'].includes(target)) {
        try { await requireNoActivePassengerOrder(tx,request.passengerId,true,requestId); }
        catch (error) {
          if (error instanceof ConflictException) throw new BadRequestException('У пассажира уже есть текущая поездка. Начать эту поездку можно после её завершения.');
          throw error;
        }
      }
      const changed = await tx.intercityRequest.updateMany({ where: { id: requestId, status: current }, data: { status: target } });
      if (changed.count !== 1) throw new BadRequestException('Request status changed. Refresh the request.');
      if (target === 'IN_PROGRESS') {
        const profile = await tx.driverProfile.findUnique({where:{userId:driverUserId}});
        if (profile) await startTripVerification(tx,'INTERCITY',request,profile.id,driverUserId);
        if (request.paymentMethod === 'CARD') {
          const offer=request.selectedOfferId ? await tx.intercityOffer.findUnique({where:{id:request.selectedOfferId}}) : null;
          if (!offer || offer.requestId!==request.id || offer.driverId!==driverUserId || offer.status!=='ACCEPTED') throw new BadRequestException('Не удалось подтвердить согласованную стоимость поездки');
          await this.cardPayments.schedule(tx,'INTERCITY',{...request,price:offer.price},driverUserId);
        }
      }
      if (target === 'CANCELLED') {
        await this.refundPassengerBonusForCancelledRequest(tx, request.passengerId, requestId);
        await this.restoreCancelledRouteSeats(tx, request);
        await tx.tripVerification.updateMany({where:{id:`INTERCITY:${requestId}`,status:'PENDING'},data:{status:'CANCELLED'}});
      }
      return tx.intercityRequest.findUniqueOrThrow({where:{id:requestId}});
    });
    void this.push?.sendIntercityStatusToPassenger(requestId, target).catch(() => false);
    return updated;
  }

  private async restoreCancelledRouteSeats(tx: any, request: Record<string, any>) {
    if (request.requestType !== 'INTERCITY' || !request.reservedRouteId || request.reservedSeats <= 0) return;
    await tx.$executeRaw`SELECT id FROM "DriverIntercityRoute" WHERE id=${request.reservedRouteId} FOR UPDATE`;
    const route = await tx.driverIntercityRoute.findUnique({where:{id:request.reservedRouteId}});
    if (!route) return;
    const seats = Math.min(route.seatsTotal, route.seatsAvailable + request.reservedSeats);
    await tx.driverIntercityRoute.update({where:{id:route.id},data:{seatsAvailable:seats,isActive:route.isActive || (route.seatsAvailable === 0 && seats > 0)}});
    await tx.intercityRequest.update({where:{id:request.id},data:{reservedSeats:0}});
  }

  private async completionCommission(tx: any, request: Record<string, any>, driverUserId: string) {
    const debit = await tx.walletTransaction.findFirst({
      where: {
        intercityRequestId: request.id,
        type: request.requestType === 'INTERCITY' ? 'DEBIT_INTERCITY_ACCEPTED_REQUEST' : 'DEBIT_INTERCITY_COMPLETED_REQUEST',
        wallet: { userId: driverUserId },
      },
      select: { amount: true },
    });
    if (debit || request.requestType === 'INTERCITY') return Number(debit?.amount ?? 0);
    if (await russiaCommissionPromotionActive(tx, request.currency, request.acceptedAt ?? new Date())) return 0;
    const offer = request.selectedOfferId ? await tx.intercityOffer.findUnique({where:{id:request.selectedOfferId}}) : null;
    const price = Number(offer?.price ?? request.price);
    const setting = await tx.appSettings.findUnique({where:{key:'orderCommissionPercent'}});
    const percent = Number(setting?.value ?? '10');
    if (!Number.isFinite(percent) || percent < 0 || percent > 100) throw new BadRequestException('Некорректная настройка комиссии. Обратитесь в поддержку');
    return Math.round(price * percent) / 100;
  }

  private async chargeDriverForMarketRequest(
    tx: Prisma.TransactionClient,
    request: IntercityRequest,
    driverUserId: string,
    accepting = false,
  ) {
    if (request.requestType === 'INTERCITY') return;
    const field = moneyField(request.currency);
    await tx.wallet.updateMany({ where: { userId: driverUserId }, data: { [field]: { increment: 0 } } });
    const idempotencyKey = `intercity-complete:${request.id}:driver:${driverUserId}`;
    if (await tx.walletTransaction.findFirst({ where: { idempotencyKey }, select: { id: true } })) return;

    const fee = await this.completionCommission(tx, request, driverUserId);
    if (fee <= 0) return;
    const wallet = await tx.wallet.findUnique({ where: { userId: driverUserId } });
    if (accepting && (!wallet || wallet[field] < fee)) {
      throw new BadRequestException('Недостаточно средств на балансе для комиссии');
    }
    if (!wallet) return;

    await tx.wallet.update({ where: { id: wallet.id }, data: { [field]: { decrement: fee } } });
    await consumeLockedBonus(tx, wallet.id, request.currency, fee);
    await tx.walletTransaction.create({
      data: {
        walletId: wallet.id,
        type: 'DEBIT_INTERCITY_COMPLETED_REQUEST',
        direction: 'DEBIT',
        balanceSource: 'MONEY',
        amount: fee,
        currency: request.currency,
        actorUserId: driverUserId,
        intercityRequestId: request.id,
        note: accepting ? 'Комиссия за принятие заявки' : 'Комиссия за выполненную заявку',
        idempotencyKey,
      },
    });
  }

  private async requireOwnedRequest(passengerId: string, requestId: string) {
    const request = await this.prisma.intercityRequest.findUnique({
      where: { id: requestId },
    });

    if (!request || request.passengerId !== passengerId) {
      throw new NotFoundException("Request not found");
    }

    return request;
  }

  private async ensureDriverCanHandleRequest(
    driverUserId: string,
    request: Record<string, any>,
  ) {
    const requestType = this.normalizeRequestType(
      request["requestType"]?.toString(),
    );
    if (requestType !== "INTERCITY") {
      return;
    }
    const fee = await this.getIntercityAcceptedRequestFee(request);
    if (fee <= 0) return;
    const wallet = await this.prisma.wallet.findUnique({
      where: { userId: driverUserId },
      select: { money: true, moneyRub: true },
    });
    if (!wallet || wallet[moneyField(request["currency"])] < fee) {
      throw new BadRequestException(
        "Недостаточно средств на балансе для отклика на межгород. Пополните кошелёк.",
      );
    }
  }

  private async ensureDriverRouteHasSeats(
    driverUserId: string,
    request: IntercityRequest,
    seats: number,
    db: Prisma.TransactionClient,
    allowOriginOnly = false,
  ) {
    const profile = await db.driverProfile.findUnique({
      where: { userId: driverUserId },
      select: { id: true, online: { include: { city: true } }, user: { select: { blockedAt: true, city: true } } },
    });
    if (!profile) throw new NotFoundException("Driver profile not found");
    const routes = await db.driverIntercityRoute.findMany({
      where: {
        driverId: profile.id,
        isActive: true,
      },
      select: { fromCity: true, toCity: true, fromLat: true, fromLng: true, toLat: true, toLng: true,
        seatsAvailable: true, departureAt: true, departureOffsetMinutes: true },
    });
    if (profile.user.blockedAt) throw new BadRequestException('Профиль водителя заблокирован');
    const routesForTrip = routes.filter(item =>
      intercityRouteEndpointsMatch(item, request) && routeMatchesRequestSchedule(item, request),
    );
    if (routesForTrip.length) {
      if (!routesForTrip.some(route => route.seatsAvailable >= seats)) {
        throw new BadRequestException("Недостаточно свободных мест на этом маршруте");
      }
      return false;
    }
    if (allowOriginOnly) {
      const alert = await db.intercityOriginAlert.findUnique({
        where: { requestId_driverUserId: { requestId: request.id, driverUserId } },
      });
      if ((alert && !alert.dismissedAt) ||
          matchesIntercityOrigin(request,
            request.originExpandedAt ? routes.filter(route => route.seatsAvailable > 0) : [],
            profile.online, new Date(), profile.online?.city?.name ?? profile.user.city?.name)) {
        return true;
      }
    }
    throw new BadRequestException("Нет подходящего маршрута на выбранную дату отправления");
  }

  private async publishRouteFromOffer(
    tx: Prisma.TransactionClient,
    profile: { id: string; userId: string },
    request: IntercityRequest,
    seats: number,
  ) {
    const appUi = await tx.appSettings.findUnique({ where: { key: APP_UI_KEY } });
    requireAppBookingEnabled(appUi?.value, 'DRIVER_ROUTE');
    if (request.date <= new Date()) throw new BadRequestException('Время отправления уже прошло');

    const departureOffsetMinutes = request.departureOffsetMinutes ?? 300;
    await requireNoDuplicateDeparture(tx, profile.userId, 'DRIVER', {
      fromCity: request.fromCity,
      toCity: request.toCity,
      date: request.date,
      offset: departureOffsetMinutes,
      driverProfileId: profile.id,
    });
    await tx.driverIntercityRoute.create({ data: {
      driverId: profile.id,
      fromCity: request.fromCity,
      toCity: request.toCity,
      fromLat: request.fromLat,
      fromLng: request.fromLng,
      toLat: request.toLat,
      toLng: request.toLng,
      departureAt: request.date,
      departureOffsetMinutes,
      seatsTotal: seats,
      seatsAvailable: seats,
      isActive: true,
    } });
  }

  private async reserveDriverRouteSeatsForAcceptedOffer(
    tx: any,
    driverUserId: string,
    request: IntercityRequest,
    seats: number,
  ) {
    if (request.requestType !== 'INTERCITY') return;
    const profile = await tx.driverProfile.findUnique({
      where: { userId: driverUserId },
      select: { id: true },
    });
    if (!profile) throw new NotFoundException("Driver profile not found");

    const routes = await tx.driverIntercityRoute.findMany({
      where: {
        driverId: profile.id,
        isActive: true,
      },
      orderBy: { updatedAt: "desc" },
    });
    const seatsToReserve = Math.max(1, Math.trunc(Number(request.seats || seats || 1)));
    const route = routes.find((item: any) => item.seatsAvailable >= seatsToReserve &&
      intercityRouteEndpointsMatch(item, request) && routeMatchesRequestSchedule(item, request),
    );
    if (!route) throw new BadRequestException('Нет подходящего маршрута со свободными местами');
    await tx.$executeRaw`SELECT id FROM "DriverIntercityRoute" WHERE id=${route.id} FOR UPDATE`;
    const freshRoute = await tx.driverIntercityRoute.findUnique({where:{id:route.id}});
    if (!freshRoute || !freshRoute.isActive || !routeMatchesRequestSchedule(freshRoute,request) || freshRoute.seatsAvailable < seatsToReserve) {
      throw new BadRequestException("Недостаточно свободных мест на этом маршруте");
    }
    const nextSeats = freshRoute.seatsAvailable - seatsToReserve;
    await tx.driverIntercityRoute.update({
      where: { id: route.id },
      data: {
        seatsAvailable: nextSeats,
        isActive: nextSeats > 0,
      },
    });
    await tx.intercityRequest.update({where:{id:request.id},data:{reservedRouteId:route.id,reservedSeats:seatsToReserve}});
  }

  private async getIntercityAcceptedRequestFee(
    request: Record<string, any>,
    db: Pick<PrismaService, 'appSettings'> = this.prisma,
  ) {
    if (await russiaCommissionPromotionActive(db, request.currency)) return 0;
    const rub = request['currency'] === 'RUB';
    const seats = Math.max(1, Math.trunc(Number(request.seats) || 1));
    const distanceKm = this.haversineKm(
      this.coerceNullableNumber(request["fromLat"]),
      this.coerceNullableNumber(request["fromLng"]),
      this.coerceNullableNumber(request["toLat"]),
      this.coerceNullableNumber(request["toLng"]),
    );

    const bandSetting = await db.appSettings.findUnique({
      where: { key: rub ? "intercityCommissionByDistanceKmRub" : "intercityCommissionByDistanceKm" },
    });
    if (bandSetting?.value) {
      try {
        const bands = JSON.parse(bandSetting.value);
        if (Array.isArray(bands)) {
          for (const raw of bands) {
            const band = raw as Record<string, unknown>;
            const fromKm = Number(band.fromKm ?? band.from ?? 0);
            const toRaw = band.toKm ?? band.to;
            const toKm =
              toRaw == null || toRaw === "" ? null : Number(toRaw);
            const fee = Number(band.fee ?? band.amount ?? 0);
            if (
              Number.isFinite(fromKm) &&
              (toKm == null || Number.isFinite(toKm)) &&
              Number.isFinite(fee) &&
              fee >= 0 &&
              distanceKm >= fromKm &&
              (toKm == null || distanceKm < toKm)
            ) {
              return fee * seats;
            }
          }
        }
      } catch {
        // Fallback to legacy fixed fee below.
      }
    }

    const setting = await db.appSettings.findUnique({
      where: { key: rub ? "intercityAcceptedRequestFeeRub" : "intercityAcceptedRequestFee" },
    });
    const parsed = Number.parseFloat(setting?.value || (rub ? "0" : "500"));
    if (!Number.isFinite(parsed) || parsed < 0) return 0;
    return parsed * seats;
  }

  private async chargeDriverForAcceptedIntercityRequest(
    tx: any,
    request: Record<string, any>,
    driverUserId: string,
  ) {
    const requestType = this.normalizeRequestType(
      request["requestType"]?.toString(),
    );
    if (requestType !== "INTERCITY") {
      return;
    }
    const fee = await this.getIntercityAcceptedRequestFee(request, tx);
    if (fee <= 0) return;

    const requestId = (request["id"] ?? "").toString();
    if (!requestId) return;

    const txAny = tx as any;
    const wallet = await tx.wallet.findUnique({
      where: { userId: driverUserId },
      select: { id: true, money: true, moneyRub: true },
    });
    if (!wallet || wallet[moneyField(request["currency"])] < fee) {
      throw new BadRequestException(
        "У выбранного водителя недостаточно средств на балансе для принятия межгородской заявки.",
      );
    }

    await tx.wallet.update({ where: { id: wallet.id }, data: { [moneyField(request["currency"])]: { increment: 0 } } });
    const existing = await txAny.walletTransaction?.findFirst({
      where: {
        walletId: wallet.id,
        type: "DEBIT_INTERCITY_ACCEPTED_REQUEST",
        intercityRequestId: requestId,
      },
    });
    if (existing) {
      return;
    }

    const charged = await tx.wallet.updateMany({
      where: { id: wallet.id, [moneyField(request["currency"])]: { gte: fee } },
      data: { [moneyField(request["currency"])]: { decrement: fee } },
    });
    if (charged.count !== 1) throw new BadRequestException("У выбранного водителя недостаточно средств на балансе для принятия межгородской заявки.");
    await consumeLockedBonus(tx, wallet.id, request["currency"], fee);
    await txAny.walletTransaction
      .create({
        data: {
          walletId: wallet.id,
          type: "DEBIT_INTERCITY_ACCEPTED_REQUEST",
          direction: "DEBIT",
          balanceSource: "MONEY",
          amount: fee,
          currency: request["currency"] ?? "KZT",
          actorUserId: driverUserId,
          intercityRequestId: requestId,
          note: `Списание за принятую межгородскую заявку (${requestId})`,
          idempotencyKey: `intercity-accept:${requestId}:driver:${driverUserId}`,
        },
      })
      .catch(async (error: unknown) => {
        const duplicate = (
          error instanceof Error ? error.message : String(error)
        )
          .toLowerCase()
          .includes("idempotencykey");
        if (duplicate) {
          return null;
        }
        throw error;
      });
  }

  private async chargePassengerBonusForAcceptedOffer(
    tx: any,
    passengerId: string,
    request: Record<string, any>,
    offerPrice: number,
  ) {
    const method = request.paymentMethod;
    if (!['BONUSES', 'CASH_BONUS'].includes(method)) return 0;
    if (!Number.isFinite(offerPrice) || offerPrice <= 0) throw new BadRequestException('Некорректная цена поездки');
    const currency = request.currency ?? 'KZT';
    const { wallet, available } = await lockPassengerBonusWallet(tx, passengerId, currency);
    const idempotencyKey = `intercity-bonus:${request.id}:passenger:${passengerId}`;
    const existing = await tx.walletTransaction.findFirst({ where: { idempotencyKey } });
    if (existing) return existing.amount;
    const amount = bonusPart(method, offerPrice, available);
    if (amount <= 0 || !wallet) return 0;
    await tx.wallet.update({
      where: { id: wallet.id }, data: { [bonusField(currency)]: { decrement: amount } },
    });
    await tx.walletTransaction.create({ data: {
      walletId: wallet.id, type: 'INTERCITY_OFFER_BONUS_USED', direction: 'DEBIT',
      balanceSource: 'BONUS', currency, amount, actorUserId: passengerId,
      intercityRequestId: request.id, idempotencyKey,
    } });
    return amount;
  }

  private async refundPassengerBonusForCancelledRequest(
    tx: any,
    passengerId: string,
    requestId: string,
  ) {
    const txAny = tx as any;
    const wallet = await tx.wallet.findUnique({
      where: { userId: passengerId },
      select: { id: true },
    });
    if (!wallet) return;

    await tx.wallet.update({ where: { id: wallet.id }, data: { ['bonusRub']: { increment: 0 } } });
    const debit = await txAny.walletTransaction?.findFirst({
      where: {
        walletId: wallet.id,
        type: "INTERCITY_OFFER_BONUS_USED",
        intercityRequestId: requestId,
      },
      orderBy: { createdAt: "desc" },
    });
    if (!debit) return;

    const existingRefund = await txAny.walletTransaction?.findFirst({
      where: {
        walletId: wallet.id,
        type: "INTERCITY_OFFER_BONUS_REFUND",
        intercityRequestId: requestId,
      },
    });
    if (existingRefund) return;

    const amount = Number(debit.amount);
    if (!Number.isFinite(amount) || amount <= 0) return;

    await tx.wallet.update({
      where: { id: wallet.id },
      data: { [bonusField(debit.currency)]: { increment: amount } },
    });
    await txAny.walletTransaction
      .create({
        data: {
          walletId: wallet.id,
          type: "INTERCITY_OFFER_BONUS_REFUND",
          direction: "CREDIT",
          balanceSource: "BONUS",
          currency: debit.currency ?? "KZT",
          amount,
          actorUserId: passengerId,
          intercityRequestId: requestId,
          note: `Возврат бонусов при отмене заявки (${requestId})`,
          idempotencyKey: `intercity-bonus-refund:${requestId}:passenger:${passengerId}`,
        },
      })
      .catch(async (error: unknown) => {
        const duplicate = (
          error instanceof Error ? error.message : String(error)
        )
          .toLowerCase()
          .includes("idempotencykey");
        if (duplicate) return null;
        throw error;
      });
  }

  private async enrichOffers(offers: Array<Record<string, any>>, requestType: string) {
    const driverIds = Array.from(
      new Set(
        offers
          .map((offer) => offer["driverId"]?.toString().trim() ?? "")
          .filter((driverId) => driverId.length > 0),
      ),
    );

    if (driverIds.length === 0) {
      return offers;
    }

    const drivers = await this.prisma.user.findMany({
      where: {
        id: { in: driverIds },
      },
      select: {
        id: true,
        name: true,
        phone: true,
        driverProfile: {
          select: {
            id: true,
            carModel: true,
            carNumber: true,
            rating: {
              select: {
                ratingAvg: true,
                ratingCount: true,
              },
            },
          },
        },
      },
    });

    const driversById = new Map(drivers.map((driver) => [driver.id, driver]));

    return offers.map((offer) => {
      const driver = driversById.get(offer.driverId);
      if (!driver) return { ...offer, driver: null };
      const { phone, ...driverDetails } = driver;
      return {
        ...offer,
        ...(requestType === 'INTERCITY' && offer.status !== 'ACCEPTED' ? { comment: null } : {}),
        driver: requestType !== 'INTERCITY' && offer.status === 'ACCEPTED'
          ? { ...driverDetails, phone }
          : driverDetails,
      };
    });
  }
}
