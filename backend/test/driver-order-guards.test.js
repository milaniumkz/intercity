const test = require('node:test');
const assert = require('node:assert/strict');
const { requireNoOtherDriverOffer } = require('../dist/src/common/pending-driver-offer');
const { IntercityService } = require('../dist/src/intercity/intercity.service');
const { DriverService } = require('../dist/src/driver/driver.service');

// In-memory Prisma doubles expose only reads. An unexpected debit, write,
// dispatch or notification fails the test; never connect to a database.
for (const scenario of ['city', 'market', 'none']) {
  test('pending offer guard: ' + scenario, async () => {
    const reads = [];
    const tx = {
      orderOffer: { findFirst: async query => {
        reads.push(query);
        return scenario === 'city' ? { id: 'old' } : null;
      } },
      intercityOffer: { findFirst: async query => {
        reads.push(query);
        return scenario === 'market' ? { id: 'old' } : null;
      } },
    };
    const run = requireNoOtherDriverOffer(
      tx, { id: 'profile', userId: 'driver' }, 'new-request');
    if (scenario === 'none') await run;
    else await assert.rejects(run, error => error.getStatus() === 400 &&
      error.message === 'Дождитесь ответа на предыдущее предложение или отзовите его');
    assert.equal(reads.length, 2);
    assert.equal(reads[0].where.driverId, 'profile');
    assert.equal(reads[1].where.driverId, 'driver');
    assert.equal(reads[1].where.requestId.not, 'new-request');
  });
}

for (const [currency, money, moneyRub, shouldReject] of [
  ['KZT', 499, 10000, true],
  ['KZT', 500, 0, false],
  ['RUB', 10000, 499, true],
  ['RUB', 0, 500, false],
]) {
  test('intercity balance guard: ' + currency + ' ' + (shouldReject ? 'rejected' : 'allowed'),
    async () => {
      const prisma = {
        appSettings: { findUnique: async ({ where }) =>
          ['intercityAcceptedRequestFee', 'intercityAcceptedRequestFeeRub'].includes(where.key)
            ? { value: '500' } : null },
        wallet: { findUnique: async () => ({ money, moneyRub }) },
      };
      const service = new IntercityService(prisma);
      const run = service.ensureDriverCanHandleRequest('test-driver', {
        requestType: 'INTERCITY', currency, seats: 1,
      });
      if (shouldReject) await assert.rejects(run, error => error.getStatus() === 400 &&
        error.message === 'Недостаточно средств на балансе для отклика на межгород. Пополните кошелёк.');
      else await run;
    });
}

test('nearby order access rejects offline driver before dispatch or writes', async () => {
  const driver = new DriverService({
    driverProfile: { findUnique: async () => ({ online: { isOnline: false } }) },
  });
  await assert.rejects(driver.getNearbyOrders('test-driver'),
    error => error.getStatus() === 400 && error.message === 'Driver is not online');
});
