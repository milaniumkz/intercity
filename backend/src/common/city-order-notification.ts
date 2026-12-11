import { distanceMeters } from './trip-verification';

export const CITY_NOTIFICATION_RADIUS_KM = 1;

type CityOrder = {
    id: string;
    mode: string;
    status: string;
    toLat: number;
    toLng: number;
};

export function cityOfferDistanceKm(
    driver: { lastLat: number | null; lastLng: number | null; lastLocationAt: Date | null },
    order: { fromLat: number; fromLng: number },
    activeOrder: CityOrder | null,
    minLocationTime: Date,
): number | null {
    if (driver.lastLat == null || driver.lastLng == null ||
        !driver.lastLocationAt || driver.lastLocationAt < minLocationTime) return null;
    const driverPoint = { lat: driver.lastLat, lng: driver.lastLng };
    let center = driverPoint;
    if (activeOrder) {
        if (activeOrder.mode !== 'CITY' || activeOrder.status !== 'IN_PROGRESS') return null;
        center = { lat: activeOrder.toLat, lng: activeOrder.toLng };
        if (distanceMeters(driverPoint, center) > CITY_NOTIFICATION_RADIUS_KM * 1000) return null;
    }
    return distanceMeters(center, { lat: order.fromLat, lng: order.fromLng }) / 1000;
}
