const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { PrismaClient } = require('@prisma/client');
const { campaignTargeting, countCampaignRecipients, userCities } = require('../dist/src/admin/campaign-audience');

const database = process.env.DISPATCH_TEST_DATABASE_URL;
test('campaign filters combine locations, dispatchable drivers and both order stores', { skip: !database }, async t => {
    const url = new URL(database);
    assert.equal(url.hostname, '127.0.0.1');
    assert.equal(url.pathname, '/dispatch_test');
    const db = new PrismaClient({ datasources: { db: { url: database } } });
    const prefix = randomUUID();
    const cities = [], users = [], drivers = [], requests = [], cityOrders = [];
    t.after(async () => {
        await db.order.deleteMany({ where: { id: { in: cityOrders } } });
        await db.intercityRequest.deleteMany({ where: { id: { in: requests } } });
        await db.driverOnline.deleteMany({ where: { driverId: { in: drivers } } });
        await db.driverProfile.deleteMany({ where: { id: { in: drivers } } });
        await db.user.deleteMany({ where: { id: { in: users } } });
        await db.city.deleteMany({ where: { id: { in: cities } } });
        await db.$disconnect();
    });
    const makeCity = async (name, region) => {
        const city = await db.city.create({ data: { name, region, lat: 51, lng: 77 } });
        cities.push(city.id);
        return city.id;
    };
    const region = prefix + ' Павлодарская область';
    const city = await makeCity('Павлодар ' + prefix, region);
    const nearby = await makeCity('Аксу ' + prefix, region);
    const empty = await makeCity('Нет пользователей ' + prefix, region);
    const makeUser = async (cityId, token, role = 'PASSENGER') => {
        const user = await db.user.create({ data: {
            cityId, role, pushToken: token, name: 'Fixture', phone: randomUUID(), refCode: randomUUID(),
            refLink: '', password: 'fixture',
        } });
        users.push(user.id);
        return user.id;
    };
    const makeDriver = async (cityId, online, age) => {
        const userId = await makeUser(cityId, randomUUID(), 'DRIVER');
        const driver = await db.driverProfile.create({ data: { userId, status: 'ACTIVE' } });
        drivers.push(driver.id);
        await db.driverOnline.create({ data: {
            driverId: driver.id, isOnline: online, lastLocationAt: new Date(Date.now() - age),
            updatedAt: new Date(Date.now() - age),
        } });
    };
    await makeDriver(city, true, 0);
    await makeDriver(city, false, 0);
    await makeDriver(nearby, true, 600000);
    const recent = await makeUser(nearby, 'campaign-test-token');
    await makeUser(city, 'campaign-test-token');
    await makeUser(city, null);
    const recentCity = await makeUser(city, null);
    await makeUser(city, 'admin-token', 'ADMIN');
    const order = await db.intercityRequest.create({ data: {
        passengerId: recent, fromCity: 'Аксу', toCity: 'Павлодар', date: new Date(), price: 1000,
    } });
    requests.push(order.id);
    const cityOrder = await db.order.create({ data: {
        passengerId: recentCity, fromAddress: 'A', toAddress: 'B',
        fromLat: 51, fromLng: 77, toLat: 52, toLng: 78,
    } });
    cityOrders.push(cityOrder.id);


    const geography = { cityIds: [city], regionKeys: ['KZ|' + region] };
    const count = filters => countCampaignRecipients(db, campaignTargeting({ ...geography, ...filters }));
    assert.deepEqual(await count({ audience: 'DRIVER', driverStatus: 'ONLINE' }), { users: 1, devices: 1 });
    assert.deepEqual(await count({ audience: 'DRIVER', driverStatus: 'OFFLINE' }), { users: 2, devices: 2 });
    assert.deepEqual(await count({ audience: 'PASSENGER' }), { users: 4, devices: 1 });
    assert.deepEqual(await count({ audience: 'PASSENGER', orderActivity: 'INACTIVE', days: 30 }), { users: 2, devices: 1 });
    assert.deepEqual(await count({ audience: 'PASSENGER', orderActivity: 'RECENT', days: 30 }), { users: 2, devices: 1 });
    assert.deepEqual(await count({ audience: 'ALL' }), { users: 7, devices: 4 });
    assert.equal((await userCities(db)).some(row => row.id === empty), false);
    assert.throws(() => campaignTargeting({ audience: 'PASSENGER', driverStatus: 'ONLINE' }), { status: 400 });
});
