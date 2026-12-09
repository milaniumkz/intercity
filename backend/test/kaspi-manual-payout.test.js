const { test } = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const { PrismaClient } = require('@prisma/client');
const { WalletService } = require('../dist/src/wallet/wallet.service');
const { AdminService } = require('../dist/src/admin/admin.service');
const { CardPaymentsService } = require('../dist/src/payments/card-payments.service');

const database = process.env.DISPATCH_TEST_DATABASE_URL;

test('manual Kaspi holds funds, keeps 100 ₸, and settles exactly once', { skip: !database }, async () => {
    const url = new URL(database);
    assert.equal(url.hostname, '127.0.0.1');
    assert.equal(url.pathname, '/dispatch_test');
    const db = new PrismaClient({ datasources: { db: { url: database } } });
    const rollback = new Error('rollback Kaspi payouts');
    const sent = [];
    try {
        await assert.rejects(db.$transaction(async tx => {
            const nested = new Proxy(tx, {
                get: (target, key) => key === '$transaction' ? fn => fn(nested) : target[key],
            });
            for (const [key, value] of Object.entries({
                onlineCardPaymentsEnabled: 'false',
                legacyPayoutEnabled: 'false',
                manualKaspiPayoutEnabled: 'true',
                minPayoutAmount: '1000',
                referralMinPayoutKzt: '5000',
            })) {
                await tx.appSettings.upsert({ where: { key }, create: { key, value }, update: { value } });
            }
            const createUser = role => tx.user.create({
                data: {
                    name: 'Kaspi Test Recipient', phone: 'fixture:' + randomUUID(),
                    password: 'fixture', refCode: randomUUID(), refLink: '', role,
                    wallet: { create: { money: 5100, referralMoney: 5100, bonus: 15000 } },
                },
                include: { wallet: true },
            });
            const driver = await createUser('DRIVER');
            await tx.driverProfile.create({ data: { userId: driver.id, status: 'ACTIVE' } });
            const passenger = await createUser('PASSENGER');
            const admin = await createUser('ADMIN');
            const wallet = new WalletService(nested, { async collectDebt() {} });
            const cards = new CardPaymentsService(nested, {}, {});
            const backoffice = new AdminService(nested, { publish() {} }, {}, {
                async sendToUser(userId, notice) { sent.push({ userId, notice }); },
            });
            const request = {
                amount: 5000, currency: 'KZT', kaspiPhone: '8 (700) 123-45-67',
                recipientName: '  Иванов   Иван Иванович ',
            };

            await assert.rejects(wallet.createTopupRequest(driver.id, { amount: 5000 }), /Онлайн-оплата/);
            assert.equal((await cards.listCards(passenger.id)).onlineCardPaymentsEnabled, false);
            await assert.rejects(cards.cardForOrder(passenger.id, 'RUB'), /Онлайн-оплата/);
            await assert.rejects(wallet.createPayoutRequest(driver.id, { amount: 5000, cardNumber: '4000000000000002' }), /Вывод на карту/);
            await assert.rejects(wallet.createPayoutRequest(driver.id, { ...request, amount: 5000.01 }), /минимум 100/);
            const driverWhere = { id: driver.id };
            await tx.user.update({ where: driverWhere, data: { name: 'Иванов Иван' } });
            await assert.rejects(wallet.createPayoutRequest(driver.id, request), /полное ФИО/);
            await tx.user.update({ where: driverWhere, data: { name: driver.name } });

            const pending = await wallet.createPayoutRequest(driver.id, request);
            assert.equal(pending.provider, 'KASPI_MANUAL');
            assert.equal(pending.status, 'PENDING');
            assert(!('kaspiPhone' in pending));
            assert.equal((await wallet.getWallet(driver.id)).money, 100);
            await assert.rejects(wallet.createPayoutRequest(driver.id, request), /Недостаточно/);
            const list = await backoffice.getPayouts(true);
            const row = list.find(item => item.id === pending.id);
            assert.equal(row.kaspiPhone, '+77001234567');
            assert.equal(row.recipientName, driver.name);
            assert.equal(row.wallet.money, 100);
            assert.equal(row.wallet.user.role, 'DRIVER');
            assert(!(await backoffice.getPayouts()).some(item => item.id === pending.id));

            await backoffice.rejectPayout(pending.id, admin.id);
            await assert.rejects(backoffice.rejectPayout(pending.id, admin.id), /already|обработана/);
            assert.equal((await wallet.getWallet(driver.id)).money, 5100);
            assert.equal((await tx.payoutRequest.findUnique({ where: { id: pending.id } })).adminId, admin.id);
            assert.equal(sent[0].notice.data.status, 'REJECTED');

            const paid = await wallet.createPayoutRequest(driver.id, request);
            await backoffice.approvePayout(paid.id, admin.id);
            await assert.rejects(backoffice.rejectPayout(paid.id, admin.id), /already|обработана/);
            await assert.rejects(backoffice.approvePayout(paid.id, admin.id), /already|обработана/);
            assert.equal((await wallet.getWallet(driver.id)).money, 100);
            assert.equal(sent[1].userId, driver.id);
            assert.equal(sent[1].notice.data.status, 'APPROVED');
            assert.match(sent[1].notice.title, /выполнен/);
            const ledger = await tx.walletTransaction.findMany({ where: { payoutRequestId: paid.id } });
            assert.deepEqual(ledger.map(item => [item.direction, item.amount]), [['DEBIT', 5000]]);

            const referral = await wallet.createPayoutRequest(passenger.id, { ...request, source: 'REFERRAL' });
            assert.equal((await wallet.getWallet(passenger.id)).money, 5100);
            assert.equal(Number((await wallet.getWallet(passenger.id)).referralMoney), 100);
            await backoffice.rejectPayout(referral.id, admin.id);
            assert.equal(Number((await wallet.getWallet(passenger.id)).referralMoney), 5100);

            await tx.appSettings.create({ data: { key: 'referralPayoutOnly', value: 'true' } });
            await assert.rejects(wallet.createPayoutRequest(passenger.id, request), /только для реферального дохода/);
            await tx.wallet.update({ where: { id: driver.wallet.id }, data: { money: 5200, lockedBonus: 100 } });
            await assert.rejects(wallet.createPayoutRequest(driver.id, { ...request, amount: 5100 }), /минимум 100/);
            const fromDriverBalance = await wallet.createPayoutRequest(driver.id, {
                amount: request.amount, kaspiPhone: request.kaspiPhone, source: 'MONEY',
            });
            const heldWallet = await wallet.getWallet(driver.id);
            assert.equal(heldWallet.money, 200);
            assert.equal(heldWallet.withdrawable, 100);
            await backoffice.rejectPayout(fromDriverBalance.id, admin.id);
            assert.equal((await wallet.getWallet(driver.id)).money, 5200);
            await backoffice.setSetting('manualKaspiPayoutEnabled', 'false');
            await assert.rejects(wallet.createPayoutRequest(passenger.id, { ...request, source: 'REFERRAL' }), /временно недоступен/);
            assert.equal((await wallet.getWallet(passenger.id)).paymentModes.manualKaspiPayoutEnabled, false);
            throw rollback;
        }, { timeout: 30000 }), error => error === rollback);
    } finally {
        await db.$disconnect();
    }
});
