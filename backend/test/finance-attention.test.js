const {test}=require('node:test'),assert=require('node:assert/strict'),{randomUUID}=require('crypto'),{PrismaClient}=require('@prisma/client');
const {financeDashboard,financeEntries,transactionCategory}=require('../dist/src/admin/finance-dashboard');
const {AttentionService}=require('../dist/src/attention/attention.service');
const {AdminService}=require('../dist/src/admin/admin.service');
const {DriverService}=require('../dist/src/driver/driver.service');
const {issueExplanation}=require('../dist/src/technical/issue-explanation');
test('Russian issue explanation separates observed failure from unconfirmed cause',()=>{
 const d=issueExplanation({count:1},[{id:'e',stage:'FINISH',action:'POST /api/wallet/topup',status:500,message:'ECONNREFUSED 127.0.0.1'}]);assert.match(d.whatHappened,/соединиться/);assert.match(d.confirmedCause,/не подтверждена/);assert.equal(d.action,'Пополнение кошелька');assert(!JSON.stringify(d).includes('127.0.0.1'));
});
const database=process.env.DISPATCH_TEST_DATABASE_URL;
test('financial dashboard and attention queues use actual isolated PostgreSQL',{skip:!database},async t=>{
 const url=new URL(database);assert.equal(url.hostname,'127.0.0.1');assert.equal(url.pathname,'/dispatch_test');const p=new PrismaClient({datasources:{db:{url:database}}}),rollback=Error('rollback finance attention');
 try{await assert.rejects(p.$transaction(async tx=>{const db=new Proxy(tx,{get:(target,key)=>key==='$transaction'?fn=>fn(db):target[key]});const user=await tx.user.create({data:{name:'QA finance',phone:'qa:'+randomUUID(),password:'test',refCode:randomUUID(),refLink:'',wallet:{create:{}}},include:{wallet:true}}),at=new Date('2100-01-02T07:00:00Z');
 const rows=[['TOPUP_APPROVED','MONEY','CREDIT',1000,'KZT'],['TOPUP_DEMO_CREDIT','MONEY','CREDIT',500,'KZT'],['ORDER_COMMISSION_DEBIT','MONEY','DEBIT',100,'KZT'],['DEBIT_INTERCITY_COMPLETED_REQUEST','MONEY','DEBIT',50,'KZT'],['REFERRAL_ORDER_BONUS','BONUS','CREDIT',50,'KZT'],['TECHNICAL_BALANCE_ADJUSTMENT','MONEY','CREDIT',125.50,'KZT'],['TOPUP_PAID_ONLINE','MONEY','CREDIT',40,'RUB']];for(const [type,balanceSource,direction,amount,currency]of rows)await tx.walletTransaction.create({data:{walletId:user.wallet.id,type,balanceSource,direction,amount,currency,createdAt:at}});
 await tx.walletTransaction.create({data:{walletId:user.wallet.id,type:'TOPUP_APPROVED',balanceSource:'MONEY',direction:'CREDIT',amount:99999,currency:'KZT',createdAt:new Date('2100-01-02T19:00:00Z')}});
 const order=await tx.order.create({data:{passengerId:user.id,fromLat:43,fromLng:76,toLat:44,toLng:77,fromAddress:'Откуда',toAddress:'Куда',price:3000,status:'COMPLETED',createdAt:new Date('2100-01-01T07:00:00Z'),completedAt:at}});
 await t.test('period uses UTC+5 boundaries, separates real/demo/RUB and sums both commission types',async()=>{const report=await financeDashboard(db,{period:'custom',from:'2100-01-02',to:'2100-01-02'});assert.equal(report.range.from,'2100-01-01T19:00:00.000Z');const group=(category,currency='KZT')=>report.groups.find(g=>g.category===category&&g.currency===currency);assert.equal(group('TOPUP').amount,1000);assert.equal(group('DEMO_TOPUP').amount,500);assert.equal(group('COMMISSION').amount,150);assert.equal(group('TOPUP','RUB').amount,40);assert.equal(report.trips.find(r=>r.currency==='KZT').completed,1);assert.equal(report.trips.find(r=>r.currency==='KZT').created,0);assert.equal(report.trips.find(r=>r.currency==='KZT').turnover,3000);const details=await financeEntries(db,{...report.range,category:'COMMISSION',currency:'KZT'});assert.equal(details.total,2);assert.equal(details.items.reduce((s,r)=>s+r.amount,0),150);for(const entry of details.items)assert.equal(transactionCategory(entry.type,entry.balanceSource,entry.direction),'COMMISSION');});
 const topup=await tx.topupRequest.create({data:{walletId:user.wallet.id,amount:100,status:'PENDING'}}),online=await tx.topupRequest.create({data:{walletId:user.wallet.id,amount:100,status:'PENDING',provider:'ONLINE'}}),payout=await tx.payoutRequest.create({data:{walletId:user.wallet.id,amount:50,status:'PENDING'}});
 const check=await tx.biometricChallenge.create({data:{userId:user.id,authVersion:0,purpose:'RECOVERY',status:'REVIEW',actions:[],subjectHash:randomUUID(),ipHash:randomUUID(),secretHash:randomUUID(),consentVersion:'intercity-face-2026-11-v3',expiresAt:new Date(Date.now()+60000)}});
 const driver=await tx.driverProfile.create({data:{userId:user.id,status:'PENDING',passportUrl:'/passport',driverLicenseUrl:'/license',techPassportFrontUrl:'/vehicle'}});
 await t.test('manual document and finance reviews notify while retired video reviews do not',async()=>{
  const service=new AttentionService(db,{});
  service.deliver=async()=>{};
  await service.scan();
  await service.scan();
  const alerts=await tx.adminAttention.findMany({where:{sourceId:{in:[topup.id,online.id,payout.id,check.id,driver.id,order.id]}}});
  for (const sourceId of [topup.id,payout.id,driver.id]) assert.equal(alerts.filter(x=>x.sourceId===sourceId).length,1);
  assert(!alerts.some(x=>[order.id,online.id,check.id].includes(x.sourceId)));
  assert.equal(await service.allowed(user.id,'finance.view'),false);
  await tx.topupRequest.update({where:{id:topup.id},data:{status:'APPROVED'}});
  await service.scan();
  assert((await tx.adminAttention.findUnique({where:{eventKey:'topup:'+topup.id}})).resolvedAt);
 });
 await t.test('mark all reads available alerts across pages for one administrator', async () => {
  const service = new AttentionService(db, {});
  const actor = randomUUID();
  service.allowed = async (id, key) => id === actor && key === 'finance.view';
  const create = (permission, resolvedAt = null) => tx.adminAttention.create({ data: {
   eventKey: randomUUID(), category: 'test', severity: 'INFO', title: 'Test', body: 'Test',
   permission, adminRoute: '/', technicalRoute: '/', sourceId: randomUUID(), resolvedAt,
  } });
  const [open, closed, restricted] = await Promise.all([
   create('finance.view'), create('finance.view', new Date()), create('system.view'),
  ]);
  assert.ok((await service.acknowledgeAll(actor)).marked >= 2);
  const receipts = await tx.adminAttentionReceipt.findMany({
   where: { actorId: actor, alertId: { in: [open.id, closed.id, restricted.id] } },
  });
  assert.deepEqual(receipts.map(item => item.alertId).sort(), [open.id, closed.id].sort());
  assert.ok(receipts.every(item => item.acknowledgedAt && item.audience === 'ADMIN'));
  assert.equal((await tx.adminAttention.findUnique({ where: { id: open.id } })).resolvedAt, null);
  assert.deepEqual(await service.acknowledgeAll(actor), { marked: 0 });
 });
 await t.test('rejection keeps valid documents and resubmission generates a new alert',async()=>{
  const sent=[];
  const admin=new AdminService(db,{}, {}, {
   sendToUser:async (userId,push)=>{sent.push({userId,push});return true;},
  });
  const driverApi=new DriverService(db,{}, {}, {}, {}, {}, {
   saveFile:async ()=>({id:randomUUID().replaceAll('-',''),verdict:'PASS'}),
  });
  const attention=new AttentionService(db,{});
  attention.deliver=async()=>{};
  const reason='Нужна читаемая фотография удостоверения';
  const rejected=await admin.rejectDriver(driver.id,reason,['passport']);
  assert.equal(rejected.status,'REJECTED');
  assert.equal(rejected.passportUrl,null);
  assert.equal(rejected.driverLicenseUrl,'/license');
  assert.equal(rejected.pushAccepted,true);
  assert.equal(sent[0].userId,user.id);
  assert.equal(sent[0].push.body,reason);
  assert.equal(sent[0].push.data.route,'/driver/verification/docs');
  assert.equal((await admin.rejectDriver(driver.id,reason,['passport'])).status,'REJECTED');
  assert.equal(sent.length,1);
  await assert.rejects(driverApi.completeDocs(user.id,{}),/повторной проверки/);
  await attention.scan();
  await driverApi.uploadDoc(user.id,'passport',{buffer:Buffer.from('fixture')});
  assert.equal((await tx.driverProfile.findUniqueOrThrow({where:{id:driver.id}})).status,'REJECTED');
  const submitted=await driverApi.completeDocs(user.id,{});
  assert.equal(submitted.status,'PENDING');
  assert.equal(submitted.rejectionReason,null);
  await attention.scan();
  await attention.scan();
  const alerts=await tx.adminAttention.findMany({where:{category:'driver',sourceId:driver.id}});
  assert.equal(alerts.length,2);
  assert.equal(alerts.filter(alert=>alert.resolvedAt===null).length,1);
 });
 await t.test('push delivery retries on provider failure and never repeats an accepted event',async()=>{
  const alert=await tx.adminAttention.findUnique({where:{eventKey:'payout:'+payout.id}}),actor=randomUUID();let sends=0;
  const limited=new Proxy(db,{get:(target,key)=>key==='adminWebPushSubscription'?{findMany:async()=>[{id:'device-qa',userId:actor,subscription:{}}]}:key==='techPush'?{findMany:async()=>[]}:key==='adminAttention'?{findMany:args=>tx.adminAttention.findMany({...args,where:{...args.where,id:alert.id}})}:target[key]});
  const delivery=new AttentionService(limited,{sendAttention:async()=>{sends++;if(sends===1)throw{statusCode:503};}});delivery.allowed=async()=>true;
  await delivery.deliver();let receipt=await tx.adminAttentionReceipt.findFirst({where:{alertId:alert.id,deviceId:'device-qa'}});assert.equal(receipt.pushAt,null);assert.match(receipt.lastError,/503/);assert.equal(receipt.attempts,1);await delivery.deliver();assert.equal(sends,1);
  await tx.adminAttentionReceipt.update({where:{id:receipt.id},data:{nextAttemptAt:new Date(Date.now()-1000)}});await delivery.deliver();assert.equal(sends,2);receipt=await tx.adminAttentionReceipt.findUnique({where:{id:receipt.id}});assert(receipt.pushAt);await delivery.deliver();assert.equal(sends,2);
 });
 await t.test('native panel push uses role-bound subscriptions and the matching route',async()=>{
  const admin=await tx.user.create({data:{name:'QA admin',phone:'qa:'+randomUUID(),password:'test',refCode:randomUUID(),refLink:'',role:'ADMIN'}});
  const tech=await tx.techAccount.create({data:{login:'qa:'+randomUUID(),passwordHash:'test',permissions:['events']}});
  const alert=await tx.adminAttention.findFirst({where:{category:'driver',sourceId:driver.id,resolvedAt:null}});
  const sends=[];
  const limited=new Proxy(db,{get(target,key){
   if(key==='adminAttention')return{findMany:args=>tx.adminAttention.findMany({...args,where:{...args.where,id:alert.id}})};
   if(key==='adminWebPushSubscription'||key==='techPush')return{findMany:async()=>[]};
   return target[key];
  }});
  const service=new AttentionService(limited,{},{
   sendToToken:async(token,payload)=>{sends.push([token,payload.data.route]);return true;},
  });
  const adminToken='admin:'+randomUUID()+randomUUID();
  const techToken='tech:'+randomUUID()+randomUUID();
  const blockedToken='blocked:'+randomUUID()+randomUUID();
  await service.nativeSubscription('ADMIN',admin.id,{token:adminToken});
  await service.nativeSubscription('TECHNICAL',tech.id,{token:techToken});
  await service.nativeSubscription('ADMIN',user.id,{token:blockedToken});
  await service.nativeSubscription('ADMIN',user.id,{token:adminToken,enabled:false});
  await service.deliver();
  assert.deepEqual(sends.sort(),[
   [adminToken,'/person/'+user.id],[techToken,alert.technicalRoute.startsWith('/')?alert.technicalRoute:'/'+alert.technicalRoute],
  ].sort());
  await service.deliver();
  assert.equal(sends.length,2);
 });
 throw rollback;},{timeout:60000}),e=>e===rollback);}finally{await p.$disconnect();}
});
