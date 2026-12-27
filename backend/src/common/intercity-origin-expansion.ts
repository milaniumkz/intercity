import type { DriverIntercityRoute, DriverOnline, IntercityRequest } from '@prisma/client';
import { routeRequestTimeRange } from './driver-route-schedule';
import { intercityEndpointBounds, intercityRouteEndpointMatches, intercityRouteCityKey } from './intercity-route-city';
import { distanceMeters } from './trip-verification';

export const intercityExpansionDelayMs = 5 * 60 * 60 * 1000;
const intercityOriginRadiusKm = 50;
export const intercityPositionMaxAgeMs = 15 * 60 * 1000;

type OriginRoute = Pick<DriverIntercityRoute,
    'fromCity' | 'toCity' | 'fromLat' | 'fromLng' | 'departureAt' | 'departureOffsetMinutes'>;
type DriverPosition = Pick<DriverOnline, 'lastLat' | 'lastLng' | 'lastLocationAt'>;
type RequestOrigin = Pick<IntercityRequest, 'fromCity' | 'toCity' | 'fromLat' | 'fromLng'>;

export function recentIntercityPosition(position: DriverPosition | null, now: Date) {
    if (position?.lastLat == null || position.lastLng == null || !position.lastLocationAt ||
        position.lastLocationAt.getTime() < now.getTime() - intercityPositionMaxAgeMs) return null;
    return { fromCity: '', toCity: '', fromLat: position.lastLat, fromLng: position.lastLng };
}

export function intercityOriginPositionBounds(origin: RequestOrigin) {
    return intercityEndpointBounds(origin, 'from', intercityOriginRadiusKm);
}

export function matchesIntercityOrigin(
    request: RequestOrigin,
    routes: OriginRoute[],
    position: DriverPosition | null,
    now: Date,
    homeCity?: string | null,
) {
    const point = recentIntercityPosition(position, now);
    if ((!point || request.fromLat == null || request.fromLng == null) && homeCity &&
        intercityRouteCityKey(homeCity) === intercityRouteCityKey(request.fromCity)) return true;
    if (point && request.fromLat != null && request.fromLng != null &&
        distanceMeters({ lat: point.fromLat, lng: point.fromLng }, { lat: request.fromLat, lng: request.fromLng }) <= intercityOriginRadiusKm * 1000) {
        return true;
    }
    return routes.some(route => routeRequestTimeRange(route, now) &&
        intercityRouteEndpointMatches(route, request, 'from'));
}
