const {test,after}=require('node:test');
const assert=require('node:assert/strict');
const {randomUUID}=require('node:crypto');
const {PrismaClient}=require('@prisma/client');
const {IntercityService}=require('../dist/src/intercity/intercity.service');
const {IntercityController}=require('../dist/src/intercity/intercity.controller');
const url=process.env.INTERCITY_STATUS_TEST_DATABASE_URL;
if (!url) {
 test('InterCity replay integration requires the dedicated isolated DB',{skip:true},()=>{});
} else {
const parsed=new URL(url);
assert.equal(parsed.hostname,'127.0.0.1');
assert.equal(parsed.pathname,'/dispatch_test_trip_replay');
const p=new PrismaClient({datasources:{db:{url}}});
const candidate=true;
after(()=>p.$disconnect());
async function fixture(status='ACCEPTED',method='CASH'){
 const key=randomUUID();
 const passenger=await p.user.create({data:{phone:'qa-pass-'+key,password:'fixture',name:'QA',refCode:'qa-pass-'+key,refLink:'fixture'}});
 const driver=await p.user.create({data:{phone:'qa-driver-'+key,password:'fixture',name:'QA',refCode:'qa-driver-'+key,refLink:'fixture',role:'DRIVER'}});
 const trip=await p.intercityRequest.create({data:{passengerId:passenger.id,selectedDriverId:driver.id,requestType:'INTERCITY',fromCity:'Fixture A',toCity:'Fixture B',price:1000,date:new Date(Date.now()+3600000),status,paymentMethod:method}});
 const pushes=[];
 let cardCalls=0;
 const card={state:async()=>null,schedule:async()=>{cardCalls++},settleInTransaction:async()=>{cardCalls++}};
 const ctrl=(db=p)=>new IntercityController(new IntercityService(db,{},card,{}, {sendIntercityStatusToPassenger:async(id,target)=>{pushes.push({id,target});return true}}));
 return {pax:passenger.id,drv:driver.id,id:trip.id,pushes,cardCalls:()=>cardCalls,ctrl,
   update:(target,actor=driver.id,db=p)=>ctrl(db).updateDriverRequestStatus({user:{sub:actor}},trip.id,{status:target}),
   refresh:()=>ctrl().getRequest({user:{sub:passenger.id}},trip.id),
   dbstate:()=>p.intercityRequest.findUniqueOrThrow({where:{id:trip.id}})};
}
const statusError=(http,re)=>e=>e?.getStatus?.()===http&&re.test(e.message);
test('lost committed response: actual controller first transition, replay, readback and only one notification',async()=>{
 const f=await fixture();await f.update('DRIVER_EN_ROUTE'); // intentionally discard first response
 assert.equal((await f.refresh()).status,'DRIVER_EN_ROUTE');
 if(candidate)assert.equal((await f.update('DRIVER_EN_ROUTE')).status,'DRIVER_EN_ROUTE');
 else await assert.rejects(f.update('DRIVER_EN_ROUTE'),statusError(400,/Invalid intercity request status transition/));
 assert.equal((await f.dbstate()).status,'DRIVER_EN_ROUTE');
 assert.deepEqual(f.pushes,[{id:f.id,target:'DRIVER_EN_ROUTE'}]);assert.equal(f.cardCalls(),0);
});
test('wrong actor and illegal transition remain rejected; no push or write',async()=>{
 const f=await fixture();
 await assert.rejects(f.update('DRIVER_EN_ROUTE',f.pax),statusError(404,/Request not found/));
 await assert.rejects(f.update('COMPLETED'),statusError(400,/Invalid intercity request status transition/));
 await assert.rejects(f.update('NOT_A_STATE'),statusError(400,/Invalid intercity request status/));
 assert.equal((await f.dbstate()).status,'ACCEPTED');assert.equal(f.pushes.length,0);
});
test('terminal result is actual terminal state, never requested nonterminal',async()=>{
 const f=await fixture('CANCELLED');
 assert.equal((await f.update('DRIVER_EN_ROUTE')).status,'CANCELLED');
 assert.equal((await f.refresh()).status,'CANCELLED');assert.equal(f.pushes.length,0);
});
test('two simultaneous same-target updates both read initial state, exactly one committed transition/push',async()=>{
 const f=await fixture();let hits=0,release;
 const barrier=new Promise(r=>{release=r});
 const delegate=p.intercityRequest;
 const proxy=new Proxy(p,{get(t,k){if(k==='intercityRequest')return new Proxy(delegate,{get(d,m){if(m==='findUnique')return async args=>{const r=await d.findUnique(args); if(args.where.id===f.id&&++hits<=2){if(hits===2)release();await barrier}return r};return typeof d[m]==='function'?d[m].bind(d):d[m]}});return typeof t[k]==='function'?t[k].bind(t):t[k]}});
 const res=await Promise.allSettled([f.update('DRIVER_EN_ROUTE',f.drv,proxy),f.update('DRIVER_EN_ROUTE',f.drv,proxy)]);
 assert.equal(hits,2);
 const ok=res.filter(x=>x.status==='fulfilled'); const bad=res.filter(x=>x.status==='rejected');
 assert.equal(ok.length,candidate?2:1);assert.ok(ok.every(x=>x.value.status==='DRIVER_EN_ROUTE'));
 if(!candidate)assert.ok(statusError(400,/Request status changed/)(bad[0].reason));
 assert.equal((await f.dbstate()).status,'DRIVER_EN_ROUTE');
 assert.deepEqual(f.pushes,[{id:f.id,target:'DRIVER_EN_ROUTE'}]);
});
test('passenger already active guard rejects a different valid transition',async()=>{
 const f=await fixture('DRIVER_ASSIGNED');
 await p.intercityRequest.create({data:{passengerId:f.pax,selectedDriverId:f.drv,requestType:'INTERCITY',fromCity:'Fixture C',toCity:'Fixture D',price:1200,date:new Date(),status:'IN_PROGRESS'}});
 await assert.rejects(f.update('DRIVER_EN_ROUTE'),statusError(400,/У пассажира уже есть текущая поездка/));
 assert.equal((await f.dbstate()).status,'DRIVER_ASSIGNED');assert.equal(f.pushes.length,0);
});
test('completed bonus-funded trip replay counts exactly one real synthetic ledger credit',async()=>{
 const f=await fixture('IN_PROGRESS','BONUSES');
 const wallet=await p.wallet.create({data:{userId:f.pax}});
 await p.walletTransaction.create({data:{walletId:wallet.id,type:'INTERCITY_OFFER_BONUS_USED',direction:'DEBIT',balanceSource:'BONUS',amount:1000,currency:'KZT',intercityRequestId:f.id,idempotencyKey:'fixture-debit-'+f.id}});
 const a=await f.update('COMPLETED');const b=await f.update('COMPLETED');
 assert.equal(a.status,'COMPLETED');assert.equal(b.status,'COMPLETED');
 const effects=await p.walletTransaction.findMany({where:{intercityRequestId:f.id,type:'RIDE_BONUS_PAYMENT_CREDIT'}});
 assert.equal(effects.length,1);assert.equal(effects[0].amount,1000);
 const driverWallet=await p.wallet.findUnique({where:{userId:f.drv}});assert.equal(driverWallet.money,1000);
});

test('incident route guards: insufficient balance rejects repeated offer and acceptance without debit, offer or status change; sufficient synthetic balance allows normal offer',async()=>{
 const f=await fixture('OPEN');const before=await f.dbstate();
 // Pinned server's fallback KZT entry fee is 500 per seat. Explicit isolated config avoids relying on unstated defaults.
 await p.appSettings.upsert({where:{key:'intercityAcceptedRequestFee'},create:{key:'intercityAcceptedRequestFee',value:'500'},update:{value:'500'}});
 const wallet=await p.wallet.create({data:{userId:f.drv,money:499}});
 const profile=await p.driverProfile.create({data:{userId:f.drv,status:'ACTIVE',acceptIntercity:true}});
 await p.driverIntercityRoute.create({data:{driverId:profile.id,fromCity:before.fromCity,toCity:before.toCity,departureAt:before.date,seatsTotal:4,seatsAvailable:4}});
 await p.intercityRequest.update({where:{id:f.id},data:{selectedDriverId:null,originExpandedAt:new Date(),departureOffsetMinutes:300}});
 const req={user:{sub:f.drv}};const c=f.ctrl();
 for(let i=0;i<3;i++)await assert.rejects(c.createOffer(req,f.id,{price:1100,seats:1}),statusError(400,/Недостаточно средств на балансе для отклика/));
 await assert.rejects(c.acceptPassengerPrice(req,f.id),statusError(400,/Недостаточно средств на балансе для отклика/));
 assert.equal((await f.dbstate()).status,'OPEN');
 assert.equal(await p.intercityOffer.count({where:{requestId:f.id}}),0);
 assert.equal((await p.wallet.findUnique({where:{id:wallet.id}})).money,499);
 assert.equal(await p.walletTransaction.count({where:{walletId:wallet.id}}),0);
 // 500 here is a synthetic fixture setting, not real tariff/driver balance.
 await p.wallet.update({where:{id:wallet.id},data:{money:500}});
 const offer=await c.createOffer(req,f.id,{price:1100,seats:1});
 assert.equal(offer.status,'PENDING');assert.equal(await p.intercityOffer.count({where:{requestId:f.id}}),1);
 assert.equal((await p.wallet.findUnique({where:{id:wallet.id}})).money,500);
 assert.equal(await p.walletTransaction.count({where:{walletId:wallet.id}}),0);
});

test('competing different valid targets cannot both commit; loser remains a conflict, never false success',async()=>{
 const f=await fixture();let hits=0,release;
 const barrier=new Promise(r=>{release=r});const delegate=p.intercityRequest;
 const proxy=new Proxy(p,{get(t,k){if(k==='intercityRequest')return new Proxy(delegate,{get(d,m){if(m==='findUnique')return async args=>{const r=await d.findUnique(args);if(args.where.id===f.id&&++hits<=2){if(hits===2)release();await barrier}return r};return typeof d[m]==='function'?d[m].bind(d):d[m]}});return typeof t[k]==='function'?t[k].bind(t):t[k]}});
 const res=await Promise.allSettled([f.update('DRIVER_EN_ROUTE',f.drv,proxy),f.update('DRIVER_ARRIVED',f.drv,proxy)]);
 assert.equal(hits,2);const ok=res.filter(x=>x.status==='fulfilled'),bad=res.filter(x=>x.status==='rejected');
 assert.equal(ok.length,1);assert.equal(bad.length,1);assert.ok(statusError(400,/Request status changed/)(bad[0].reason));
 assert.equal((await f.dbstate()).status,ok[0].value.status);
 assert.deepEqual(f.pushes,[{id:f.id,target:ok[0].value.status}]);
});

test('ownership change between read and CAS cannot write the reassigned trip or send a push',async()=>{
 const f=await fixture();let once=false;const delegate=p.intercityRequest;
 const proxy=new Proxy(p,{get(t,k){if(k==='intercityRequest')return new Proxy(delegate,{get(d,m){if(m==='findUnique')return async args=>{const old=await d.findUnique(args);if(args.where.id===f.id&&!once){once=true;await p.intercityRequest.update({where:{id:f.id},data:{selectedDriverId:f.pax}});}return old};return typeof d[m]==='function'?d[m].bind(d):d[m]}});return typeof t[k]==='function'?t[k].bind(t):t[k]}});
 await assert.rejects(f.update('DRIVER_EN_ROUTE',f.drv,proxy),statusError(400,/Request status changed/));
 const row=await f.dbstate();assert.equal(row.selectedDriverId,f.pax);assert.equal(row.status,'ACCEPTED');assert.equal(f.pushes.length,0);
});
test('completion with changed ownership does not settle or create ledger credit',async()=>{
 const f=await fixture('IN_PROGRESS','BONUSES');let once=false;const delegate=p.intercityRequest;
 const proxy=new Proxy(p,{get(t,k){if(k==='intercityRequest')return new Proxy(delegate,{get(d,m){if(m==='findUnique')return async args=>{const old=await d.findUnique(args);if(args.where.id===f.id&&!once){once=true;await p.intercityRequest.update({where:{id:f.id},data:{selectedDriverId:f.pax}});}return old};return typeof d[m]==='function'?d[m].bind(d):d[m]}});return typeof t[k]==='function'?t[k].bind(t):t[k]}});
 await assert.rejects(f.update('COMPLETED',f.drv,proxy),statusError(404,/Request not found/));
 const row=await f.dbstate();assert.equal(row.selectedDriverId,f.pax);assert.equal(row.status,'IN_PROGRESS');
 assert.equal(f.cardCalls(),0);assert.equal(await p.walletTransaction.count({where:{intercityRequestId:f.id}}),0);
});
}
