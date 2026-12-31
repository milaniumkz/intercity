const { test } = require('node:test');
const assert = require('node:assert/strict');
const { requireNoActivePassengerOrder } = require('../dist/src/common/active-passenger-order');

for (const type of ['CITY', 'INTERCITY']) {
    test(`rejects new orders while a ${type} order is active`, async () => {
        let locked = false;
        const tx = {
            $queryRaw: async (_sql, userId) => { assert.equal(userId, 'account'); locked = true; return [{ id: userId }]; },
            order: { findFirst: async ({ where }) => { assert.ok(locked); assert.equal(where.passengerId, 'account'); assert.deepEqual(where.status.notIn, ['COMPLETED', 'CANCELLED']); return type === 'CITY' ? { id: 'existing' } : null; } },
            intercityRequest: { findFirst: async ({ where }) => { assert.ok(locked); assert.deepEqual(where.status.notIn, ['COMPLETED', 'CANCELLED']); return { id: 'existing' }; } },
        };
        await assert.rejects(requireNoActivePassengerOrder(tx, 'account'), e => {
            assert.equal(e.getStatus(), 409);
            assert.equal(e.getResponse().activeOrderId, 'existing');
            assert.equal(e.getResponse().activeOrderType, type);
            return true;
        });
    });
}

test('allows creation when both order tables have no active order', async () => {
    await requireNoActivePassengerOrder({
        $queryRaw: async () => [{ id: 'account' }],
        order: { findFirst: async () => null },
        intercityRequest: { findFirst: async () => null },
    }, 'account');
});

const { OrdersService } = require('../dist/src/orders/orders.service');
for (const kind of ['CITY','INTERCITY','NONE']) {
 test(`active order lookup returns ${kind} for the authenticated passenger`,async()=>{
  const makeFinder=(type)=>async({where,select})=>{
   assert.equal(where.passengerId,'account');assert.deepEqual(where.status.notIn,['COMPLETED','CANCELLED']);
   assert.deepEqual(select,type==='CITY'?{id:true,status:true}:{id:true,status:true,requestType:true,date:true});
   return kind===type?{id:'existing',status:type==='CITY'?'SEARCHING_DRIVER':'OPEN'}:null;
  };
  const service=new OrdersService({order:{findFirst:makeFinder('CITY')},intercityRequest:{findFirst:makeFinder('INTERCITY')}},null,null,null,null);
  const result=await service.getActivePassengerOrder('account');
  if(kind==='NONE')assert.equal(result,null);else {assert.equal(result.type,kind);assert.equal(result.id,'existing');}
 });
}

test('intercity tab restores an open ride even when another mode is active', async () => {
    const service = new OrdersService({
        order: { findFirst: async () => assert.fail('Intercity should not query city orders') },
        intercityRequest: { findFirst: async ({ where }) => {
            assert.equal(where.passengerId, 'account');
            assert.equal(where.requestType, 'INTERCITY');
            assert.deepEqual(where.status.notIn, ['COMPLETED', 'CANCELLED']);
            return where.NOT ? null : { id: 'planned', status: 'OPEN', requestType: 'INTERCITY' };
        } },
    }, null, null, null, null);
    assert.deepEqual(await service.getActivePassengerOrder('account', 'INTERCITY'), {
        id: 'planned', status: 'OPEN', requestType: 'INTERCITY', type: 'INTERCITY',
    });
});

test('active-order recovery does not return another passenger’s intercity request', async () => {
    const records = [{ id: 'same-stale-id', passengerId: 'other-account', status: 'OPEN' }];
    const service = new OrdersService({
        order: { findFirst: async ({ where }) => {
            assert.equal(where.passengerId, 'signed-in-account');
            return null;
        } },
        intercityRequest: { findFirst: async ({ where }) => {
            assert.equal(where.passengerId, 'signed-in-account');
            return records.find(row => row.passengerId === where.passengerId) ?? null;
        } },
    }, null, null, null, null);
    assert.equal(await service.getActivePassengerOrder('signed-in-account'), null);
});
