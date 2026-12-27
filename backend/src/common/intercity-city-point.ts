import { cityCatalog } from '../geo/combined-city-catalog';

// A city centre is an approximate pickup, never a verified street address.
export function intercityCityPoint(label?: string | null) {
    const parts = (label || '').split(',').map(value => value.trim().toLocaleLowerCase('ru-RU'));
    const country = parts.some(value => /^(россия|russia|ru)$/.test(value)) ? 'RU' :
        parts.some(value => /^(казахстан|kazakhstan|kz)$/.test(value)) ? 'KZ' : null;
    const matches = cityCatalog.filter(city => (!country || city.countryCode === country) &&
        [city.name, ...city.aliases].some(name => name.toLocaleLowerCase('ru-RU') === parts[0]));
    const points = [...new Map(matches.map(city => [`${city.countryCode}:${city.lat}:${city.lng}`, city])).values()];
    return points.length === 1 ? { lat: points[0].lat, lng: points[0].lng } : null;
}
