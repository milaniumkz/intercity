import type { Prisma } from '@prisma/client';
import { distanceMeters } from './trip-verification';

const zhetekshiNames = [
    'Жетекши',
    'Жетекші',
    'Житекше',
    'Жетекші ауылдық әкімдігі',
];

function cityName(value: unknown) {
    return String(value ?? '').split(',')[0].trim().replace(/\s+/g, ' ').toLocaleLowerCase('ru-RU');
}

const zhetekshiKeys = new Set(zhetekshiNames.map(cityName));

export function intercityRouteCityKey(value: unknown) {
    const name = cityName(value);
    return zhetekshiKeys.has(name) ? cityName(zhetekshiNames[0]) : name;
}

export function intercityRouteCityFilters(value: string): Prisma.StringFilter[] {
    const name = cityName(value);
    const names = zhetekshiKeys.has(name) ? zhetekshiNames : [name];
    return names.flatMap(variant => [
        { equals: variant, mode: 'insensitive' },
        { startsWith: variant + ',', mode: 'insensitive' },
    ]);
}

type Endpoint = 'from' | 'to';
type Route = {
    fromCity: string;
    toCity: string;
    fromLat?: number | null;
    fromLng?: number | null;
    toLat?: number | null;
    toLng?: number | null;
};

const nearbyEndpointKm = 10;
const namedCityEndpointKm = 40;

function endpointPoint(route: Route, side: Endpoint) {
    const lat = route[`${side}Lat`];
    const lng = route[`${side}Lng`];
    return typeof lat === 'number' && typeof lng === 'number' &&
        Number.isFinite(lat) && Number.isFinite(lng) ? { lat, lng } : null;
}

export function intercityRouteEndpointsMatch(route: Route, request: Route) {
    return (['from', 'to'] as const).every(side => {
        const sameName = intercityRouteCityKey(route[`${side}City`]) === intercityRouteCityKey(request[`${side}City`]);
        const routePoint = endpointPoint(route, side);
        const requestPoint = endpointPoint(request, side);
        if (!routePoint || !requestPoint) return sameName;
        const limit = sameName ? namedCityEndpointKm : nearbyEndpointKm;
        return distanceMeters(routePoint, requestPoint) <= limit * 1000;
    });
}

export function intercityRouteEndpointFilters(route: Route, side: Endpoint) {
    const cityField = `${side}City` as const;
    const names = intercityRouteCityFilters(route[cityField]).map(city => ({ [cityField]: city }));
    const point = endpointPoint(route, side);
    if (!point) return names;

    // This rectangle selects candidates. A distance check excludes the corners.
    const latitudeRange = nearbyEndpointKm / 110;
    const longitudeRange = latitudeRange / Math.max(0.001, Math.cos(point.lat * Math.PI / 180));
    return [...names, {
        [`${side}Lat`]: { gte: point.lat - latitudeRange, lte: point.lat + latitudeRange },
        [`${side}Lng`]: { gte: point.lng - longitudeRange, lte: point.lng + longitudeRange },
    }];
}
