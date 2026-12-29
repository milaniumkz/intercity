const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { PrismaClient } = require('@prisma/client');
const { bonusPart, settleBonusRidePayment } = require('../dist/src/common/bonus-ride-payment');
const { transferPhone, kaspiPayLink, requireDirectPaymentCurrency } = require('../dist/src/common/direct-ride-payment');
const { driverDailyBonusProgress } = require('../dist/src/common/driver-daily-bonus');
const { DriverService } = require('../dist/src/driver/driver.service');
const { OrdersService } = require('../dist/src/orders/orders.service');

test('direct payments accept bank phone details and official Kaspi Pay links', () => {
    assert.equal(transferPhone('8 (701) 234-56-78'), '+77012345678');
    assert.equal(kaspiPayLink('https://pay.kaspi.kz/pay/shop-test'), 'https://pay.kaspi.kz/pay/shop-test');
    assert.throws(() => kaspiPayLink('https://pay.kaspi.kz.example.test/pay/shop-test'));
    assert.throws(() => kaspiPayLink('https://pay.kaspi.kz@evil.test/pay/shop-test'));
    assert.equal(bonusPart('CASH_BONUS', 5000, 1800), 1800);
    assert.equal(bonusPart('CASH_BONUS', 5000, 6000), 5000);
    assert.equal(bonusPart('CASH_BONUS', 5000, 0), 0);
    assert.throws(() => bonusPart('BONUSES', 5000, 1800), /Insufficient/);
});

test('bank transfers are validated against the currency of the order', () => {
    for (const method of ['TBANK_TRANSFER', 'SBER_TRANSFER', 'VTB_TRANSFER']) {
        assert.doesNotThrow(() => requireDirectPaymentCurrency(method, 'RUB'));
        assert.throws(() => requireDirectPaymentCurrency(method, 'KZT'), /рублях/);
    }
    for (const method of ['KASPI_TRANSFER', 'HALYK_TRANSFER']) {
        assert.doesNotThrow(() => requireDirectPaymentCurrency(method, 'KZT'));
        assert.throws(() => requireDirectPaymentCurrency(method, 'RUB'), /тенге/);
    }
});

const database = process.env.DISPATCH_TEST_DATABASE_URL;
test('only the assigned passenger sees bank details and split credit is not duplicated', { skip: !database }, async () => {
    const url = new URL(database);
    assert.equal(url.hostname, '127.0.0.1');
    assert.equal(url.pathname, '/dispatch_test');
    const db = new PrismaClient({ datasources: { db: { url: database } } });
    const rollback = new Error('rollback');
    try {
        await assert.rejects(db.$transaction(async tx => {
            const user = role => tx.user.create({ data: {
                name: 'Payment Test Person', phone: 'fixture:' + randomUUID(), password: 'fixture',
                role, refCode: randomUUID(), refLink: '', wallet: { create: { money: 200 } },
            }, include: { wallet: true } });
            const driver = await user('DRIVER');
            const passenger = await user('PASSENGER');
            const stranger = await user('PASSENGER');
            const profile = await tx.driverProfile.create({ data: { userId: driver.id, status: 'APPROVED' } });
            const drivers = new DriverService(tx);
            await drivers.updatePaymentDetails(driver.id, {
                kaspiPhone: '+77012345678', halykPhone: '+77023456789',
                kaspiPayUrl: 'https://pay.kaspi.kz/pay/shop-test',
            });
            await assert.rejects(drivers.updatePaymentDetails(stranger.id, { kaspiPhone: '+77012345678' }));
            const orders = new OrdersService(tx);
            const ride = await tx.order.create({ data: {
                passengerId: passenger.id, driverId: profile.id, status: 'DRIVER_ASSIGNED',
                fromLat: 1, fromLng: 1, toLat: 2, toLng: 2, fromAddress: 'A', toAddress: 'B',
                currency: 'KZT', price: 5000, paymentMethod: 'KASPI_TRANSFER',
            } });
            const asPassenger = await orders.getOrder(ride.id, { userId: passenger.id });
            assert.deepEqual(asPassenger.directPayment, {
                bank: 'Kaspi', phone: '+77012345678', url: 'https://pay.kaspi.kz/pay/shop-test',
            });
            assert.equal((await orders.getOrder(ride.id, { userId: driver.id })).directPayment, null);
            await assert.rejects(orders.getOrder(ride.id, { userId: stranger.id }));
            await tx.order.update({ where: { id: ride.id }, data: { paymentMethod: 'HALYK_TRANSFER' } });
            assert.deepEqual((await orders.getOrder(ride.id, { userId: passenger.id })).directPayment,
                { bank: 'Halyk', phone: '+77023456789', url: null });

            await drivers.updatePaymentDetails(driver.id, { tbankPhone: '+79123456789' });
            assert.equal((await drivers.getPaymentDetails(driver.id)).halykPhone, '+77023456789');
            await tx.order.update({ where: { id: ride.id }, data: { currency: 'RUB', paymentMethod: 'TBANK_TRANSFER' } });
            assert.deepEqual((await orders.getOrder(ride.id, { userId: passenger.id })).directPayment,
                { bank: 'Т-Банк', phone: '+79123456789', url: null });
            assert.equal((await orders.getOrder(ride.id, { userId: driver.id })).directPayment, null);

            await tx.walletTransaction.create({ data: {
                walletId: passenger.wallet.id, orderId: ride.id, currency: 'KZT', type: 'ORDER_BONUS_USED',
                direction: 'DEBIT', balanceSource: 'BONUS', amount: 1800,
            } });
            const split = { ...ride, paymentMethod: 'CASH_BONUS', bonusUsedAmount: 1800 };
            await settleBonusRidePayment(tx, 'CITY', split, driver.id, 5000);
            await settleBonusRidePayment(tx, 'CITY', split, driver.id, 5000);
            assert.equal((await tx.wallet.findUnique({ where: { userId: driver.id } })).money, 2000);

            await tx.appSettings.createMany({ data: [
                { key: 'driverDailyPromotionEnabled', value: 'false' },
                { key: 'driverDailyBonusKZT', value: '{"enabled":true,"targetOrders":2,"rewardAmount":1000}' },
            ] });
            const promotion = () => driverDailyBonusProgress(tx, profile.id, driver.id, 'KZT');
            assert.equal(await promotion(), null);
            await tx.appSettings.update({ where: { key: 'driverDailyPromotionEnabled' }, data: { value: 'true' } });
            assert.equal((await promotion()).rewardAmount, 1000);
            throw rollback;
        }, { timeout: 30000 }), error => error === rollback);
    } finally {
        await db.$disconnect();
    }
});
