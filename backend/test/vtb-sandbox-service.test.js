const test=require('node:test'),assert=require('node:assert/strict'),{randomUUID}=require('node:crypto');
const {PrismaClient}=require('@prisma/client');
const {VtbSandboxService}=require('../dist/src/wallet/vtb-sandbox.service');
const database=process.env.VTB_SANDBOX_TEST_DATABASE_URL;
test('VTB sandbox: Russian RUB only, ownership, concurrent requests, forged callbacks and exactly-once wallet credit',{skip:!database},async()=>{
 const url=new URL(database);assert.ok(['localhost','127.0.0.1'].includes(url.hostname));assert.equal(url.pathname,'/vtb_sandbox_test');
 const p=new PrismaClient({datasources:{db:{url:database}}}),key=randomUUID(),cities=[],users=[],oldEnabled=process.env.VTB_SANDBOX_ENABLED,oldCredits=process.env.VTB_SANDBOX_WALLET_CREDITS_ENABLED,oldLive=process.env.VTB_PRODUCTION_ENABLED;
 delete process.env.VTB_PRODUCTION_ENABLED;
 process.env.VTB_SANDBOX_ENABLED='true';process.env.VTB_SANDBOX_WALLET_CREDITS_ENABLED='true';
 try {
  for(const countryCode of ['RU','KZ'])cities.push(await p.city.create({data:{name:'VTB sandbox '+countryCode+' '+key,countryCode,lat:56.8,lng:60.6}}));
  for(let i=0;i<2;i++)users.push(await p.user.create({data:{phone:'vtb-fixture:'+i+key,name:'VTB fixture',password:'not-a-real-password',refCode:randomUUID(),refLink:'test',role:'DRIVER',cityId:cities[i].id,wallet:{create:{money:111,moneyRub:222,bonus:333,bonusRub:444}}},include:{wallet:true}}));
  const service=new VtbSandboxService(p);let registrations=0,bankState={},lastOrder;
  service.gateway={configured:true,register:async input=>{registrations++;lastOrder=input.orderNumber;return{orderId:randomUUID(),paymentUrl:'https://vtbkz.rbsuat.com/payment/merchants/temp/payment_ru.html'}},status:async()=>bankState,statusByOrderNumber:async()=>bankState};
  assert.equal((await service.instructions(users[0].id)).available,true);
  assert.equal((await service.instructions(users[1].id)).eligible,false);
  await assert.rejects(service.create(users[1].id,{amount:100,currency:'RUB'}),/российского/);
  await assert.rejects(service.create(users[0].id,{amount:100,currency:'KZT'}),/рубл/);
  await assert.rejects(service.create(users[0].id,{amount:1.001,currency:'RUB'}),/сумма/);
  const input={amount:100,currency:'RUB',requestKey:'same-request'};
  const created=await Promise.all(Array.from({length:20},()=>service.create(users[0].id,input)));
  assert.equal(new Set(created.map(x=>x.id)).size,1);assert.equal(registrations,1);
  assert.equal(created[0].bankAmount,700);assert.equal(created[0].conversionRate,7);assert.equal(created[0].bankCurrency,'KZT');
  const id=created[0].id,payment=await p.vtbSandboxPayment.findUnique({where:{id}});
  await assert.rejects(service.create(users[0].id,{...input,amount:101}),/ту же сумму/);
  await assert.rejects(service.check(users[1].id,id),/не найден/);
  const valid={errorCode:0,orderNumber:lastOrder,amount:70000,currency:'398',orderStatus:0,actionCode:0};
  bankState=valid;
  assert.equal((await service.callback({mdOrder:payment.bankOrderId,orderNumber:id,status:1,operation:'deposited'})).status,'PENDING');
  bankState={...valid,orderStatus:1};
  assert.equal((await service.check(users[0].id,id)).status,'PENDING');
  for(const patch of [{amount:69999},{currency:'643'},{orderNumber:'wrong'}]){
   bankState={...valid,orderStatus:2,...patch};
   assert.equal((await service.check(users[0].id,id)).status,'UNVERIFIED');
  }
  bankState={...valid,orderStatus:2};
  assert.equal((await service.check(users[0].id,id)).status,'SUCCEEDED');
  const repeats=await Promise.all(Array.from({length:20},()=>service.callback({mdOrder:payment.bankOrderId,orderNumber:id,status:1})));
  assert.ok(repeats.every(r=>r.status==='SUCCEEDED'&&r.creditsWallet===true&&!!r.creditedAt));
  const wallet=await p.wallet.findUnique({where:{id:users[0].wallet.id}});
  for(const field of ['money','bonus','bonusRub'])assert.equal(wallet[field],users[0].wallet[field]);
  assert.equal(wallet.moneyRub,users[0].wallet.moneyRub+100);
  assert.equal(await p.topupRequest.count({where:{walletId:wallet.id}}),1);
  assert.equal(await p.walletTransaction.count({where:{walletId:wallet.id}}),1);
  await p.user.update({where:{id:users[0].id},data:{role:'PASSENGER'}});
  await assert.rejects(service.create(users[0].id,{amount:100,currency:'RUB',requestKey:'passenger-topup'}),/водителю/);
  const trip=await service.create(users[0].id,{amount:100,currency:'RUB',purpose:'TRIP_TEST',requestKey:'trip-test'});
  assert.equal(trip.purpose,'TRIP_TEST');assert.equal(trip.creditsWallet,false);
  bankState={...valid,orderNumber:trip.id,orderStatus:2};
  assert.equal((await service.check(users[0].id,trip.id)).status,'SUCCEEDED');
  assert.ok((await service.returnTarget(trip.id)).includes('#/order?'));
  assert.equal((await service.instructions(users[0].id)).latestPayment.id,id);
  assert.equal(await p.order.count({where:{passengerId:users[0].id}}),0);
  const afterTrip=await p.wallet.findUnique({where:{id:users[0].wallet.id}});
  for(const field of ['money','moneyRub','bonus','bonusRub'])assert.equal(afterTrip[field],wallet[field]);
  assert.equal(await p.walletTransaction.count({where:{walletId:afterTrip.id}}),1);
  await p.user.update({where:{id:users[0].id},data:{role:'DRIVER'}});
  service.gateway.register=async()=>{throw Error('fixture-secret-must-not-leak')};
  const uncertain=await service.create(users[0].id,{...input,requestKey:'network-timeout'});
  assert.equal(uncertain.status,'UNKNOWN');assert.ok(!JSON.stringify(uncertain).includes('fixture-secret'));
  assert.equal(uncertain.creditsWallet,true);assert.equal(uncertain.creditedAt,null);
  process.env.VTB_SANDBOX_ENABLED='false';
  await assert.rejects(service.create(users[0].id,{...input,requestKey:'disabled'}),/ещё не настроена/);
  process.env.VTB_PRODUCTION_ENABLED='true';
  let liveRegistrations=0;
  service.productionGateway={
   configured:true,
   register:async()=>{liveRegistrations++;return {orderId:randomUUID(),paymentUrl:'https://payment.vtb.kz/payment/checkout'};},
   status:async()=>liveState,
  };
  await assert.rejects(service.create(users[0].id,{...input,requestKey:'old-app'}),/обновите приложение/);
  await assert.rejects(service.create(users[0].id,{...input,requestKey:'live-demo',paymentMode:'LIVE',purpose:'TRIP_TEST'}),/обновите приложение/);
  const legacy=await service.create(users[0].id,{...input,paymentMode:'LIVE'});
  assert.equal(legacy.paymentMode,'TEST');
  assert.equal(liveRegistrations,0);
  const live=await service.create(users[0].id,{...input,requestKey:'live-top-up',paymentMode:'LIVE'});
  assert.equal(live.paymentMode,'LIVE');
  assert.equal(liveRegistrations,1);
  const liveState={...valid,orderNumber:live.id,orderStatus:2};
  await service.check(users[0].id,live.id);
  await service.check(users[0].id,live.id);
  assert.equal((await p.wallet.findUnique({where:{id:wallet.id}})).moneyRub,wallet.moneyRub+100);
  assert.equal((await p.topupRequest.findUnique({where:{id:live.id}})).provider,'VTB_PRODUCTION');
 } finally {
  if(oldLive===undefined)delete process.env.VTB_PRODUCTION_ENABLED;else process.env.VTB_PRODUCTION_ENABLED=oldLive;
  if(oldEnabled===undefined)delete process.env.VTB_SANDBOX_ENABLED;else process.env.VTB_SANDBOX_ENABLED=oldEnabled;
  if(oldCredits===undefined)delete process.env.VTB_SANDBOX_WALLET_CREDITS_ENABLED;else process.env.VTB_SANDBOX_WALLET_CREDITS_ENABLED=oldCredits;
  for(const u of users){await p.walletTransaction.deleteMany({where:{walletId:u.wallet.id}});await p.topupRequest.deleteMany({where:{walletId:u.wallet.id}});await p.wallet.deleteMany({where:{userId:u.id}});await p.user.delete({where:{id:u.id}})}
  for(const c of cities)await p.city.delete({where:{id:c.id}});
  await p.$disconnect();
 }
});
