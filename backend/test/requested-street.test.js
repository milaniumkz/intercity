const test = require('node:test');
const assert = require('node:assert/strict');
const { GeoService } = require('../dist/src/geo/geo.service');
const { matchesRequestedStreet, requestedStreet } = require('../dist/src/geo/requested-street');

test('explicit addresses match the specified street and house across common input formats', () => {
    for (const query of [
        'Учебная 42',
        'Учебная, 42',
        'Область, п.Тестовый, ул. Учебная 42',
        'ул. Учебная, дом 42, Тестовый',
    ]) {
        const requested = requestedStreet(query);
        assert.equal(requested.street, 'учебная');
        assert.equal(requested.house, '42');
        assert.equal(matchesRequestedStreet(requested, { road: 'улица Учебная', houseNumber: '42' }), true);
        assert.equal(matchesRequestedStreet(requested, { road: 'Западная улица', houseNumber: '42' }), false);
        assert.equal(matchesRequestedStreet(requested, { road: 'Учебная', houseNumber: '42а' }), false);
        assert.equal(matchesRequestedStreet(requested, { road: 'Учебная' }), false);
    }
    assert.equal(requestedStreet('п. Тестовый'), null);
});

test('search ignores an unrelated result from the index and keeps the explicitly named settlement', async () => {
    const city = {id:'fixture', name:'Тестовый', aliases:[], region:'Казахстан', countryCode:'KZ', lat:43.33, lng:76.85};
    const wrongStreet = {displayName:'Западная, 42, Тестовый', road:'Западная', houseNumber:'42', lat:43.33, lng:76.85};
    const wrongCity = {...wrongStreet, displayName:'Учебная, 42, Соседний', road:'Учебная'};
    const exact = {...wrongStreet, displayName:'Учебная, 42, посёлок Тестовый', road:'Учебная'};
    const otherCity = {...city, id:'other-fixture', region:'Другая область', lat:45};
    city.region = 'Тестовая область';
    const geo = new GeoService({city: {findMany:async () => [otherCity, city]}}, {get: () => undefined}, {
        search: async () => [wrongStreet, wrongCity],
    });
    geo.fetchSearchResults = async (query, _country, context) => {
        assert.equal(context.id, city.id);
        assert.equal(query.includes('Тестовый'), true);
        return [];
    };
    geo.fetchPhotonSearchResults = async () => [wrongStreet, wrongCity, exact];
    const result = await geo.searchLocations('Тестовая область, П. Тестовый, ул. Учебная 42', undefined, undefined, 'another-selected-city');
    assert.deepEqual(result.map(item => item.displayName), [exact.displayName]);
    geo.fetchPhotonSearchResults = async () => [wrongStreet, wrongCity];
    assert.deepEqual(await geo.searchLocations('Тестовая обл., п.Тестовый, ул. Учебная, 42'), []);
});
