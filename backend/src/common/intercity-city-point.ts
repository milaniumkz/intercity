import { cityCatalog } from '../geo/combined-city-catalog';
import { distanceMeters } from './trip-verification';

// A city centre is an approximate pickup, never a verified street address.
export function intercityCityPoint(label?: string | null) {
    const parts = (label || '').split(',').map(value => value.trim().toLocaleLowerCase('ru-RU'));
    const country = parts.some(value => /^(россия|russia|ru)$/.test(value)) ? 'RU' :
        parts.some(value => /^(казахстан|kazakhstan|kz)$/.test(value)) ? 'KZ' : null;
    const candidates = cityCatalog.filter(city => (!country || city.countryCode === country) &&
        [city.name, ...city.aliases].some(name => name.toLocaleLowerCase('ru-RU') === parts[0]));
    const canonical = candidates.filter(city => city.name.toLocaleLowerCase('ru-RU') === parts[0]);
    const matches = (canonical.length ? canonical : candidates).sort((a, b) => (b.population || 0) - (a.population || 0));
    const points = [...new Map(matches.map(city => [`${city.countryCode}:${city.lat}:${city.lng}`, city])).values()];
    return points.length && points.every(city => city.countryCode === points[0].countryCode &&
        distanceMeters(points[0], city) <= 10000) ? { lat: points[0].lat, lng: points[0].lng } : null;
}
