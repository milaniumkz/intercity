const {test}=require('node:test'),assert=require('node:assert/strict');
const {russiaCommissionPromotionAt,RUSSIA_COMMISSION_PROMOTION_KEY}=require('../dist/src/common/russia-commission-promotion');
const {debitOrderCommission}=require('../dist/src/common/order-commission');
const {IntercityService}=require('../dist/src/intercity/intercity.service');
const {DriverService}=require('../dist/src/driver/driver.service');
const {OrdersService}=require('../dist/src/orders/orders.service');
const {AutoDispatchService}=require('../dist/src/orders/auto-dispatch.service');
const raw=JSON.stringify({startsAt:'2026-12-27T08:00:00Z',endsAt:'2026-12-31T19:00:00Z'});
test('promotion expires precisely after 31 December in Almaty and only applies to departure RUB',()=>{
 for(const at of ['2026-12-27T08:00:00Z','2026-12-31T18:59:59.999Z'])assert(russiaCommissionPromotionAt(raw,'RUB',new Date(at)));
 for(const at of ['2026-12-27T07:59:59Z','2026-12-31T19:00:00Z','2027-01-01T00:00:00Z'])assert(!russiaCommissionPromotionAt(raw,'RUB',new Date(at)));
 assert(!russiaCommissionPromotionAt(raw,'KZT',new Date('2026-12-30')));assert(!russiaCommissionPromotionAt('{','RUB'));assert(!russiaCommissionPromotionAt(null,'RUB'));
});
function database(){const promotion=JSON.stringify({startsAt:new Date(Date.now()-60000).toISOString(),endsAt:new Date(Date.now()+60000).toISOString()});const settings={[RUSSIA_COMMISSION_PROMOTION_KEY]:promotion,intercityAcceptedRequestFeeRub:'89.93',intercityAcceptedRequestFee:'500',orderCommissionPercent:'10'};return{settings,appSettings:{findUnique:async({where})=>settings[where.key]===undefined?null:{value:settings[where.key]},findMany:async()=>Object.entries(settings).map(([key,value])=>({key,value}))}}}
test('intercity fees waive Russia and Russia to Kazakhstan but retain KZT and restore RUB after expiry',async()=>{
 const db=database(),s=new IntercityService(db,{});
 for(const toCity of ['Омск','Алматы'])assert.equal(await s.getIntercityAcceptedRequestFee({currency:'RUB',fromCity:'Новосибирск',toCity,seats:1}),0);
 assert.equal(await s.getIntercityAcceptedRequestFee({currency:'KZT',fromCity:'Алматы',toCity:'Новосибирск',seats:1}),500);
 db.settings[RUSSIA_COMMISSION_PROMOTION_KEY]=JSON.stringify({startsAt:'2020-01-01',endsAt:'2020-01-02'});
 assert.equal(await s.getIntercityAcceptedRequestFee({currency:'RUB',seats:1}),89.93);
});
test('city commission is zero with an empty wallet, stores zero and never creates a debit',async()=>{
 const db=database();let writes=0;db.wallet={updateMany:async()=>({count:1}),findUnique:async()=>{throw Error('wallet funds should not be required')}};db.walletTransaction={findFirst:async()=>null,create:async()=>{throw Error('unexpected debit')}};db.order={update:async({data})=>{assert.equal(data.commissionAmount,0);writes++}};
 const order={id:'city',currency:'RUB',commissionAmount:300,price:3000};await debitOrderCommission(db,order,'driver',true);assert.equal(writes,1);assert.equal(order.commissionAmount,0);
 db.walletTransaction.findFirst=async()=>({id:'previous-charge'});await debitOrderCommission(db,{...order,commissionAmount:300},'driver',false);assert.equal(writes,1);
});
test('delivery accepted during promotion keeps zero after expiry; earlier accepted delivery retains its fee',async()=>{
 const db=database(),s=new IntercityService(db,{});db.settings[RUSSIA_COMMISSION_PROMOTION_KEY]=raw;db.walletTransaction={findFirst:async()=>null};
 assert.equal(await s.completionCommission(db,{id:'delivery',currency:'RUB',requestType:'DELIVERY_INTERCITY',price:1000,acceptedAt:new Date('2026-12-30')},'driver'),0);
 assert.equal(await s.completionCommission(db,{id:'delivery',currency:'RUB',requestType:'DELIVERY_CITY',price:1000,acceptedAt:new Date('2026-12-26')},'driver'),100);
 assert.equal(await s.completionCommission(db,{id:'accepted-free',currency:'RUB',requestType:'INTERCITY'},'driver'),0);
});
test('Russian city online and dispatch minimums are waived, Kazakhstan minimum remains',async()=>{
 const db=database();const driver=new DriverService(db,{}),orders=new OrdersService(db,{}, {},{},{}),dispatch=new AutoDispatchService(db,{},{});
 assert.equal(await driver.getDriverMinOnlineBalance('RUB'),0);assert.equal(await orders.getDriverMinOnlineBalance('RUB'),0);assert.equal((await dispatch.getSettings()).driverMinOnlineBalanceRub,0);
 assert.equal(await driver.getDriverMinOnlineBalance('KZT'),100);
});
test('open city order displays zero without persisting a discount beyond the promotion',async()=>{
 const db=database();const stored={id:'city',passengerId:'owner',driverId:null,status:'CREATED',currency:'RUB',commissionAmount:300,offers:[],passenger:{id:'owner'}};db.order={findUnique:async()=>({...stored})};const service=new OrdersService(db,{}, {},{});
 assert.equal((await service.getOrder('city',{userId:'owner'})).commissionAmount,0);assert.equal(stored.commissionAmount,300);
 db.settings[RUSSIA_COMMISSION_PROMOTION_KEY]=JSON.stringify({startsAt:'2020-01-01',endsAt:'2020-01-02'});
 assert.equal((await service.getOrder('city',{userId:'owner'})).commissionAmount,300);
});
