const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { PrismaClient } = require('@prisma/client');
const { DriverService } = require('../dist/src/driver/driver.service');
const { IntercityService } = require('../dist/src/intercity/intercity.service');
const { IntercityOriginDispatchService } = require('../dist/src/intercity/intercity-origin-dispatch.service');

const database = process.env.DISPATCH_TEST_DATABASE_URL;

test('unanswered intercity request reaches its origin after five hours and can be booked', { skip: !database }, async () => {
    const url = new URL(database);
    assert.equal(url.hostname, '127.0.0.1');
    assert.equal(url.pathname, '/dispatch_test');
    const prisma = new PrismaClient({ datasources: { db: { url: database } } });
    const pushes = [];
    const userIds = [];
    const requestIds = [];
    const realtime = { publish() {} };
    const push = {
        async sendToUser(userId, payload) { pushes.push({ userId, payload }); return true; },
        async sendIntercityStatusToPassenger() { return true; },
    };
    const worker = new IntercityOriginDispatchService(prisma, push, realtime);
    const otherWorker = new IntercityOriginDispatchService(prisma, push, realtime);
    const driverApi = new DriverService(prisma, { departureCurrency: async () => 'KZT' });
    const intercity = new IntercityService(prisma, {}, undefined, realtime, push);
    const origin = 'Белоусовка ' + randomUUID();
    const destination = 'Аягоз';
    const date = new Date(Date.now() + 172_800_000);
    date.setUTCHours(10, 0, 0, 0);
    const point = { fromLat: 50.13, fromLng: 82.53 };
    async function createUser(driver) {
        const id = randomUUID();
        const user = await prisma.user.create({
            data: {
                phone: 'qa-expansion:' + id, refCode: id, refLink: '', name: 'Fixture', password: 'test',
                role: driver ? 'DRIVER' : 'PASSENGER', pushToken: 'fixture-token',
                wallet: { create: { money: 10_000 } },
                ...(driver ? { driverProfile: { create: { status: 'ACTIVE', acceptIntercity: true } } } : {}),
            },
            include: { driverProfile: true },
        });
        userIds.push(user.id);
        return user;
    }
    async function createRequest(passengerId, extra = {}) {
        const row = await prisma.intercityRequest.create({ data: {
            passengerId, fromCity: origin, toCity: destination, ...point,
            toLat: 47.96, toLng: 80.43, date, price: 7_000, seats: 1, ...extra,
        } });
        requestIds.push(row.id);
        return row;
    }

    try {
        const passenger = await createUser(false);
        const planned = await createUser(true);
        const nearby = await createUser(true);
        const far = await createUser(true);
        const stale = await createUser(true);
        const returning = await createUser(true);
        const route = await prisma.driverIntercityRoute.create({ data: {
            driverId: planned.driverProfile.id, fromCity: origin, toCity: 'Усть-Каменогорск',
            ...point, departureAt: date, seatsTotal: 3, seatsAvailable: 3,
        } });
        for (const [user, lat, age] of [[nearby, 50.57, 0], [far, 50.59, 0], [stale, 50.132, 20]]) {
            await prisma.driverOnline.create({ data: {
                driverId: user.driverProfile.id, isOnline: true,
                lastLat: lat, lastLng: 82.53, lastLocationAt: new Date(Date.now() - age * 60_000),
            } });
        }

        const old = new Date(Date.now() - 5 * 3_600_000 - 1_000);
        const candidate = await createRequest(passenger.id, { createdAt: old });
        const recent = await createRequest(passenger.id, { toCity: 'Риддер', toLat: 50.35, toLng: 83.51 });
        await prisma.driverIntercityRoute.create({ data: {
            driverId: returning.driverProfile.id, fromCity: origin, toCity: recent.toCity,
            ...point, toLat: recent.toLat, toLng: recent.toLng, departureAt: date,
            seatsTotal: 2, seatsAvailable: 2,
        } });
        const answered = await createRequest(passenger.id, { createdAt: old });
        await prisma.intercityOffer.create({ data: {
            requestId: answered.id, driverId: far.id, price: 7_000, seats: 1, status: 'EXPIRED',
        } });
        await createRequest(passenger.id, { createdAt: old, date: new Date(Date.now() - 1_000) });
        assert.deepEqual(await driverApi.getMatchingIntercityRequests(planned.id), []);
        await assert.rejects(intercity.createOffer(planned.id, candidate.id, { price: 7_000, seats: 1 }), /подходящего маршрута/);

        await Promise.all([worker.tick(), otherWorker.tick()]);
        await worker.tick();
        const alerts = pushes.filter(row => requestIds.includes(row.payload.data.orderId));
        assert.equal(alerts.length, 5);
        assert.deepEqual(new Set(alerts.filter(row => row.payload.data.orderId === candidate.id)
            .map(row => row.userId)), new Set([planned.id, nearby.id, returning.id]));
        assert.deepEqual(new Set(alerts.filter(row => row.payload.data.orderId === recent.id)
            .map(row => row.userId)), new Set([nearby.id, returning.id]));
        assert.ok(alerts.every(row => row.payload.data.type === 'intercity_invitation'));
        for (const user of [planned, nearby]) {
            const rows = await driverApi.getMatchingIntercityRequests(user.id);
            assert.ok(rows.some(row => row.id === candidate.id && row.invited));
            if (user.id === planned.id) assert.deepEqual(rows.map(row => row.id), [candidate.id]);
        }
        assert.deepEqual(await driverApi.getMatchingIntercityRequests(far.id), []);
        assert.deepEqual(await driverApi.getMatchingIntercityRequests(stale.id), []);
        await assert.rejects(intercity.createOffer(far.id, candidate.id, { price: 7_000, seats: 1 }), /подходящего маршрута/);

        await intercity.declineInvitation(nearby.id, candidate.id);
        assert.equal((await driverApi.getMatchingIntercityRequests(nearby.id)).find(row => row.id === candidate.id).invited, false);
        const proposedDeparture = new Date(candidate.date.getTime() + 60_000);
        const nearbyOffer = await intercity.createOffer(nearby.id, candidate.id, {
            price: 7_200, seats: 1, departureAt: proposedDeparture.toISOString(),
        });
        const [nearbyRoute] = await driverApi.getIntercityRoutes(nearby.id);
        assert.equal(nearbyRoute.toCity, destination);
        assert.deepEqual(nearbyRoute.departureAt, proposedDeparture);
        await intercity.withdrawOffer(nearby.id, nearbyOffer.id);
        const offer = await intercity.createOffer(planned.id, candidate.id, { price: 7_500, seats: 1 });
        const published = await prisma.driverIntercityRoute.findFirstOrThrow({
            where: { driverId: planned.driverProfile.id, fromCity: origin, toCity: destination },
        });
        assert.equal(published.fromLat, candidate.fromLat);
        assert.equal(published.toLng, candidate.toLng);
        assert.deepEqual(published.departureAt, candidate.date);
        assert.equal(published.seatsAvailable, 1);
        assert.ok((await driverApi.getIntercityRoutes(planned.id)).some(row => row.id === published.id));
        const repeated = await intercity.createOffer(planned.id, candidate.id, { price: 7_500, seats: 1 });
        assert.equal(repeated.id, offer.id);
        assert.equal(await prisma.driverIntercityRoute.count({ where: { driverId: planned.driverProfile.id } }), 2);
        await intercity.acceptOffer(passenger.id, offer.id);
        const booked = await prisma.intercityRequest.findUniqueOrThrow({ where: { id: candidate.id } });
        assert.equal(booked.selectedDriverId, planned.id);
        assert.equal(booked.reservedRouteId, published.id);
        assert.equal((await prisma.driverIntercityRoute.findUniqueOrThrow({ where: { id: published.id } })).seatsAvailable, 0);
        assert.equal((await prisma.driverIntercityRoute.findUniqueOrThrow({ where: { id: route.id } })).seatsAvailable, 3);
        assert.ok((await prisma.wallet.findUniqueOrThrow({ where: { userId: planned.id } })).money < 10_000);
    } finally {
        try {
            const wallets = await prisma.wallet.findMany({ where: { userId: { in: userIds } }, select: { id: true } });
            await prisma.intercityOffer.deleteMany({ where: { requestId: { in: requestIds } } });
            await prisma.intercityRequest.deleteMany({ where: { id: { in: requestIds } } });
            await prisma.driverOnline.deleteMany({ where: { driver: { userId: { in: userIds } } } });
            await prisma.driverProfile.deleteMany({ where: { userId: { in: userIds } } });
            await prisma.walletTransaction.deleteMany({ where: { walletId: { in: wallets.map(wallet => wallet.id) } } });
            await prisma.wallet.deleteMany({ where: { userId: { in: userIds } } });
            await prisma.user.deleteMany({ where: { id: { in: userIds } } });
        } finally {
            await prisma.$disconnect();
        }
    }
});
