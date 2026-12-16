import { normalizeKzStreet } from './kz-address-index';

const streetMarker = /(?:^|\s)(?:улица|ул\.?|проспект|просп\.|переулок|пер\.?)(?![\p{L}])\s*/iu;
const localityMarker = /^(?:пос[её]лок|пгт|село|город|аул|деревня|п\.|с\.|г\.|д\.)\s*/iu;
const houseSuffix = /(?:^|\s)(?:дом\s+|д\.\s*)?(\d+[\p{L}]?(?:[/-]\d+[\p{L}]?)?)$/iu;
const houseKey = (value: string) => value.normalize('NFKC').toLowerCase().replaceAll('a', 'а').replace(/\s+/g, '');

export function requestedStreet(query: string) {
    const parts = query.split(',').map(part => part.trim()).filter(Boolean);
    const markedIndex = parts.findIndex(part => streetMarker.test(part));
    const standaloneHouse = /^(?:дом\s+|д\.\s*)?\d+[\p{L}]?(?:[/-]\d+[\p{L}]?)?$/iu;
    const lastIndex = parts.length - 1;
    const streetIndex = markedIndex >= 0 ? markedIndex
        : lastIndex > 0 && standaloneHouse.test(parts[lastIndex]) ? lastIndex - 1 : lastIndex;
    const housePart = parts[streetIndex + 1] ?? '';
    const separateHouse = standaloneHouse.test(housePart);
    const address = [parts[streetIndex], separateHouse ? housePart : ''].filter(Boolean).join(' ');
    const suffix = address.match(houseSuffix);
    const street = normalizeKzStreet(address
        .slice(0, suffix?.index ?? address.length)
        .replace(streetMarker, '')
        .replace(/\s+дом$/iu, ''));
    // A bare settlement/landmark search keeps the usual fuzzy lookup.
    if (street.length < 3 || (markedIndex < 0 &&
        !/^[\p{L}]+(?:ая|яя|ская|ский|ная|ный|ной|овое)$/iu.test(street))) {
        return null;
    }
    const localityParts = [
        ...parts.slice(0, Math.max(0, streetIndex)),
        ...parts.slice(streetIndex + (separateHouse ? 2 : 1)),
    ];
    const locality = localityParts.find(part => localityMarker.test(part))?.replace(localityMarker, '').trim()
        ?? (localityParts.length === 1 && !/(?:область|район|край|россия|казахстан)/iu.test(localityParts[0])
            ? localityParts[0] : undefined);
    const region = localityParts.find(part => /(?:\s|^)(?:область|обл\.?|край)$/iu.test(part))
        ?.replace(/обл\.?$/iu, 'область');
    return { street, house: houseKey(suffix?.[1] ?? ''), locality, region };
}

export function matchesRequestedStreet(
    requested: ReturnType<typeof requestedStreet>,
    address: { displayName?: string; road?: string | null; houseNumber?: string | null },
) {
    if (!requested) return true;
    const [displayStreet, displayHouse] = (address.displayName ?? '').split(',').map(part => part.trim());
    const combined = displayHouse && /^\d+[\p{L}]?(?:[/-]\d+[\p{L}]?)?$/iu.test(displayHouse)
        ? displayStreet + ' ' + displayHouse : displayStreet;
    const displayed = address.road && address.houseNumber ? null : requestedStreet(combined);
    const road = address.road ? normalizeKzStreet(address.road) : displayed?.street;
    const house = address.houseNumber ? houseKey(address.houseNumber) : displayed?.house;
    return road === requested.street && (!requested.house || house === requested.house);
}
