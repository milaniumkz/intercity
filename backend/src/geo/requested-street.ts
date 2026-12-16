import { normalizeKzStreet } from './kz-address-index';

const streetMarker = /(?:^|\s)(?:улица|ул\.?|проспект|просп\.|переулок|пер\.?)\s*/iu;
const localityMarker = /^(?:пос[её]лок|пгт|село|город|аул|деревня|п\.|с\.|г\.|д\.)\s*/iu;
const houseSuffix = /(?:^|\s)(?:дом\s+|д\.\s*)?(\d+[\p{L}]?(?:[/-]\d+[\p{L}]?)?)$/iu;
const houseKey = (value: string) => value.normalize('NFKC').toLowerCase().replaceAll('a', 'а').replace(/\s+/g, '');

export function requestedStreet(query: string) {
    const parts = query.split(',').map(part => part.trim()).filter(Boolean);
    const markedIndex = parts.findIndex(part => streetMarker.test(part));
    const address = markedIndex >= 0 ? parts.slice(markedIndex).join(' ') : parts.at(-1) ?? '';
    const suffix = address.match(houseSuffix);
    const street = normalizeKzStreet(address
        .slice(0, suffix?.index ?? address.length)
        .replace(streetMarker, '')
        .replace(/\s+дом$/iu, ''));
    // A bare settlement/landmark search keeps the usual fuzzy lookup.
    if (street.length < 3 || (markedIndex < 0 && (parts.length !== 1 ||
        !/^[\p{L}]+(?:ая|яя|ская|ский|ная|ный|ной|овое)$/iu.test(street)))) {
        return null;
    }
    const locality = parts.slice(0, markedIndex < 0 ? 0 : markedIndex)
        .find(part => localityMarker.test(part))?.replace(localityMarker, '').trim();
    return { street, house: houseKey(suffix?.[1] ?? ''), locality };
}

export function matchesRequestedStreet(
    requested: ReturnType<typeof requestedStreet>,
    address: { road?: string | null; houseNumber?: string | null },
) {
    if (!requested) return true;
    if (!address.road || normalizeKzStreet(address.road) !== requested.street) return false;
    return !requested.house || houseKey(address.houseNumber ?? '') === requested.house;
}
