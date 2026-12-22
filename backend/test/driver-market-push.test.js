const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { PrismaClient } = require('@prisma/client');
const { notifyCityOrderDrivers } = require('../dist/src/common/driver-market-push');
const { notifyDeliveryDrivers } = require('../dist/src/common/delivery-notification');

const database = process.env.DISPATCH_TEST_DATABASE_URL;

test('city and delivery push targeting respects mode, city and dispatch deduplication without requiring online or a wallet',
    { skip: !database }, async () => {
        const url = new URL(database);
        assert.equal(url.hostname, '127.0.0.1');
        assert.equal(url.pathname, '/dispatch_test');
        const prisma = new PrismaClient({ datasources: { db: { url: database } } });
        const rollback = new Error('roll back market push fixtures');
        try {
            await assert.rejects(prisma.$transaction(async tx => {
                const city = await tx.city.create({ data: { name: 'Павлодар ' + randomUUID(), lat: 52.3, lng: 76.9 } });
                const other = await tx.city.create({ data: { name: 'Семей ' + randomUUID(), lat: 50.4, lng: 80.2 } });
                async function driver(cityId, overrides = {}) {
                    const key = randomUUID();
                    return tx.user.create({ data: {
                        phone: 'market-push:' + key, name: 'QA', refCode: key, refLink: '', password: 'fixture',
                        role: 'DRIVER', pushToken: key, cityId, driverProfile: { create: {
                            status: 'APPROVED', acceptCityAuction: false, acceptCargo: false,
                            acceptDelivery: false, ...overrides,
                        } },
                    }, include: { driverProfile: true } });
                }
                const offline = await driver(city.id, { acceptCityAuction: true });
                await driver(city.id, { acceptCityAuction: true, acceptCargo: true, acceptDelivery: true, orderDiscoveryPush: false });
                const invited = await driver(city.id, { acceptCityAuction: true });
                const moved = await driver(city.id, { acceptCityAuction: true });
                await tx.driverOnline.create({ data: { driverId: moved.driverProfile.id, cityId: other.id, isOnline: false } });
                const cargo = await driver(city.id, { acceptCargo: true });
                const delivery = await driver(city.id, { acceptDelivery: true });
                await driver(city.id, { acceptCityAuction: true, status: 'PENDING' });
                await driver(other.id, { acceptCityAuction: true, acceptCargo: true, acceptDelivery: true });
                const passenger = await driver(city.id, { acceptCityAuction: true, acceptCargo: true, acceptDelivery: true });
                const data = {
                    passengerId: passenger.id, cityId: city.id, fromAddress: 'Подача', toAddress: 'Назначение',
                    fromLat: 52.3, fromLng: 76.9, toLat: 52.31, toLng: 76.93, status: 'SEARCHING_DRIVER',
                    requestType: 'CITY_AUCTION', priceSource: 'DRIVER_OFFER', price: 900,
                };
                const cityOrder = await tx.order.create({ data });
                await tx.orderAuctionInvitation.create({ data: {
                    orderId: cityOrder.id, driverId: invited.driverProfile.id, status: 'PENDING',
                    expiresAt: new Date(Date.now() + 60_000),
                } });
                const cargoOrder = await tx.order.create({ data: { ...data, mode: 'CARGO', requestType: 'CARGO' } });
                const delivered = [];
                const push = { async sendToUser(id, message) { delivered.push({ id, ...message }); return true; } };
                await notifyCityOrderDrivers(tx, push, cityOrder);
                await notifyCityOrderDrivers(tx, push, cargoOrder);
                await notifyDeliveryDrivers(tx, push, {
                    id: randomUUID(), passengerId: passenger.id, requestType: 'DELIVERY_CITY',
                    fromCity: city.name, toCity: city.name, fromLat: city.lat, fromLng: city.lng,
                    price: 1500, currency: 'KZT', noBargain: false,
                });
                assert.deepEqual(delivered.map(item => item.id), [offline.id, cargo.id, delivery.id]);
                assert.equal(delivered[0].data.orderId, cityOrder.id);
                assert.equal(delivered[0].data.type, 'market_order_available');
                assert.ok((await tx.order.findUniqueOrThrow({ where: { id: cityOrder.id } })).marketPushSentAt);
                assert.match(delivered[0].body, /Подача → Назначение.*900.*предложите/u);
                throw rollback;
            }, { timeout: 30_000 }), error => error === rollback);
        } finally {
            await prisma.$disconnect();
        }
    });
