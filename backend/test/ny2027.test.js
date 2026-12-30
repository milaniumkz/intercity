const {test}=require('node:test');
const assert=require('node:assert/strict');
const {randomUUID}=require('node:crypto');
const {PrismaClient}=require('@prisma/client');
const {NestFactory}=require('@nestjs/core');
const {Module}=require('@nestjs/common');
const {ConfigService}=require('@nestjs/config');
const {JwtStrategy}=require('../dist/src/auth/jwt.strategy');
const {AuthService}=require('../dist/src/auth/auth.service');
const {AccountDeletionService}=require('../dist/src/auth/account-deletion.service');
const {TaxService}=require('../dist/src/tax/tax.service');
const {PrismaService}=require('../dist/src/prisma.service');
const {AdminController}=require('../dist/src/admin/admin.controller');
const {AdminService}=require('../dist/src/admin/admin.service');
const {GreetingService}=require('../dist/src/admin/greeting.service');
const {NotificationDispatchService}=require('../dist/src/admin/notification-dispatch.service');
const {PushService}=require('../dist/src/notifications/push.service');
const {messages,windows,midnight,deadline}=require('../dist/src/admin/greeting-plan');
const url=new URL(process.env.DATABASE_URL);
assert.equal(url.hostname,'127.0.0.1');
assert.equal(url.pathname,'/ny2027_test');
process.env.NODE_ENV='test';
process.env.NY2027_ENABLED='1';

test('IANA midnight and no invented zone',()=>{
    const city={countryCode:'RU',name:'Самара',lat:53.19,lng:50.1};
    assert.equal(midnight(city,'bad'), Date.UTC(2026,11,31,20));
    assert.equal(midnight(city,'Europe/Moscow'),Date.UTC(2026,11,31,21));
    assert.equal(midnight({...city,lat:5}),null);
    assert.equal(midnight(null),null);
    assert.equal(windows(new Date('2027-01-01T00:00Z')).length,0);
    assert.equal(windows(new Date('2026-12-31T10:01Z')).length,11);
});
test('HTTP admin -> PostgreSQL -> two workers -> mocked FCM',async t=>{
    const db=new PrismaClient();
    t.after(()=>db.$disconnect());
    assert.equal(await db.user.count(),0,'Use a fresh, isolated test database');
    const addCity=(countryCode,name,lat,lng)=>db.city.create({data:{countryCode,name,lat,lng}});
    const k=await addCity('KZ','Астана',51.17,71.45);
    const n=await addCity('RU','Новосибирск',55.03,82.92);
    const s=await addCity('RU','Самара',53.19,50.10);
    const add=(id,role,city,pushToken,other={})=>db.user.create({data:{id,name:id,phone:id,refCode:id,refLink:id,password:'fixture',role,cityId:city?.id,pushToken,...other}});
    await add('admin','ADMIN',k,'admin');
    await add('denied','ADMIN',k,'denied');
    await db.adminRole.create({data:{name:'fixture',code:'SUPER_ADMIN',users:{create:{userId:'admin'}}}});
    await add('both','PASSENGER',n,'one',{driverProfile:{create:{}}});
    await add('driver','DRIVER',k,'stale');
    await add('pass','PASSENGER',k,'timeout');
    await add('third','PASSENGER',s,'new');
    await add('blank','PASSENGER',s,null);
    await add('missing','PASSENGER',null,'missing');
    await add('blocked','DRIVER',k,'blocked',{blockedAt:new Date()});
    await add('erased:1','DRIVER',k,'erased');
    await add('shared1','PASSENGER',k,' dup ');
    await add('shared2','DRIVER',s,'dup');
    const push=new PushService(db);
    const dispatch=new NotificationDispatchService(db,{},push);
    const admin=new AdminService(db,{publish(){}},dispatch);
    let now=new Date('2026-12-30T12:43Z');
    function worker(){
        const g=new GreetingService(db,admin,dispatch);
        g.clock=async()=>now;
        return g;
    }
    const g=worker();
    const secret=randomUUID();
    const cfg=new ConfigService({JWT_SECRET:secret});
    class Fixture{}
    Module({imports:[require('@nestjs/throttler').ThrottlerModule.forRoot([{ttl:60000,limit:100}])],controllers:[AdminController],providers:[JwtStrategy,...[
        [ConfigService,cfg],[AdminService,admin],[GreetingService,g],[TaxService,{}],
        [AccountDeletionService,{}],[PrismaService,db],[AuthService,{validateUser:id=>db.user.findUnique({where:{id}})}]
    ].map(([provide,useValue])=>({provide,useValue}))]})(Fixture);
    const app=await NestFactory.create(Fixture,{logger:false,abortOnError:false});
    t.after(()=>app.close());
    await app.listen(0,'127.0.0.1');
    const base=(await app.getUrl())+'/admin/notifications/ny2027/';
    const original=global.fetch;
    const sent=[];
    t.after(()=>{global.fetch=original});
    global.fetch=async(url,options)=>{
        assert.match(url,/^https:\/\/fcm\.googleapis\.com\//);
        const msg=JSON.parse(options.body).message;
        sent.push(msg);
        if(msg.token==='timeout')throw Error('ambiguous');
        if(msg.token==='stale')return new Response(JSON.stringify({error:{details:[{'@type':'type.googleapis.com/google.firebase.fcm.v1.FcmError',errorCode:'UNREGISTERED'}]}}),{status:404});
        return Response.json({name:'projects/fixture/messages/fixture-id'});
    };
    process.env.FIREBASE_SERVICE_ACCOUNT_JSON=JSON.stringify({project_id:'fixture',client_email:'fixture',private_key:'fixture'});
    push.accessToken={value:'fixture',expires:Infinity};
    const api=(id,revision)=>original(base+(revision?'activate':'report'),{method:revision?'POST':'GET',
        headers:{'Content-Type':'application/json',...(id?{Authorization:'Bearer '+require('jsonwebtoken').sign({sub:id},secret)}:{})},
        body:revision?JSON.stringify({revision}):undefined});
    assert.equal((await api(null)).status,401);
    assert.equal((await api('denied','invalid')).status,403);
    const report=async()=>{const res=await api('admin');assert.equal(res.status,200);return res.json()};
    const first=await report();
    const historical=await db.notificationCampaign.create({data:{title:messages[0][0],body:messages[0][1],audience:'DRIVER',sentAt:now}});
    const conflict=await report();
    assert.equal(conflict.existing.length,1);
    assert.equal((await api('admin',conflict.revision)).status,409);
    await db.notificationCampaign.delete({where:{id:historical.id}});
    assert.equal(first.unknown.users,1);
    assert.equal(first.slots[0].overlap,1);
    assert.equal(first.slots[0].shared,1);
    assert.equal(first.slots[0].users,7);
    assert.equal(first.slots[0].devices,5);
    assert.equal(sent.length,0);
    assert.equal((await api('admin','stale')).status,409);
    now=new Date(+now+60000);
    assert.equal((await api('admin',first.revision)).status,409);
    assert.equal(await db.notificationCampaign.count(),0);
    now=new Date(+now-60000);
    const concurrent=await Promise.all([api('admin',first.revision),api('admin',first.revision)]);
    assert.deepEqual(concurrent.map(x=>x.status).sort(),[201,409]);
    const saved=(await report()).saved;
    assert.equal(saved.length,13);
    assert.equal(await db.adminAuditLog.count(),1);
    assert.equal((await api('admin',first.revision)).status,409);
    assert.equal((await report()).saved[0].campaignId,saved[0].campaignId);
    await assert.rejects(dispatch.enqueue(saved[0].campaignId),/графику/);
    await assert.rejects(admin.createNotificationCampaign({title:messages[0][0],body:messages[0][1]}));
    await Promise.all([g.tick(),worker().tick()]);
    await worker().tick();
    assert.deepEqual(sent.map(x=>x.token).sort(),['new','one','stale','timeout']);
    assert.ok(sent.every(x=>x.android.ttl==='0s'&&x.notification.title===messages[0][0]&&x.notification.body===messages[0][1]));
    const after=await report();
    assert.equal(after.observed.length,1);
    assert.equal(after.observed[0].details.users,7);
    const totals=after.totals;
    assert.deepEqual(Object.fromEntries(totals.map(r=>[r.state,r._count])),{ACCEPTED:2,REJECTED:1,UNKNOWN:1,SKIPPED:1});
    now=new Date('2026-12-31T09:59:59.999Z');
    await worker().tick();
    assert.equal(sent.length,4);
    now=new Date('2026-12-31T10:00:00Z');
    await Promise.all([worker().tick(),worker().tick()]);
    await worker().tick();
    assert.deepEqual(sent.slice(4).map(m=>m.token).sort(),['new','one','timeout']);
    for(const id of ['both','third','pass']){
        const receipts=await db.greetingAttempt.findMany({where:{purpose:'pre',userId:id},orderBy:{localDate:'asc'}});
        assert.deepEqual(receipts.map(r=>r.localDate),['2026-12-30','2026-12-31']);
    }
    now=new Date('2026-12-31T10:01Z');
    const moscow=await addCity('RU','Москва',55.75,37.61);
    await add('late','PASSENGER',moscow,'missed');
    await worker().tick();
    assert.equal(sent.length,7);
    assert.equal(await db.greetingAttempt.count({where:{userId:'late'}}),0);
    const beforeMidnight=sent.length;
    // A crashed worker committed a reservation, but no provider response.
    now=new Date('2026-12-31T17:00Z');
    await add('crash','PASSENGER',n,'interrupted');
    const slot=saved.find(w=>Date.parse(w.due)===+now).slot;
    await db.greetingAttempt.create({data:{slot,userId:'crash',purpose:'ny',localDate:'2027-01-01',
        deviceHash:require('node:crypto').createHash('sha256').update('interrupted').digest('hex')}});
    await Promise.all([worker().tick(),worker().tick()]);
    assert.equal(sent.length,beforeMidnight+1);
    assert.equal(sent[beforeMidnight].notification.body,messages[1][1]);
    await db.user.update({where:{id:'both'},data:{cityId:k.id,pushToken:'changed'}});
    await db.user.update({where:{id:'pass'},data:{blockedAt:now}});
    await db.user.update({where:{id:'blank'},data:{cityId:k.id,pushToken:'added'}});
    now=new Date('2026-12-31T19:00Z');
    await worker().tick();
    assert.equal(sent.length,beforeMidnight+2);
    assert.equal(sent[beforeMidnight+1].token,'added');
    now=new Date('2026-12-31T20:00Z');
    await db.user.update({where:{id:'admin'},data:{blockedAt:now}});
    await worker().tick();
    assert.equal(sent.length,beforeMidnight+2);
    await db.user.update({where:{id:'admin'},data:{blockedAt:null}});
    await worker().tick();
    assert.equal(sent.length,beforeMidnight+3);
    assert.equal(sent[beforeMidnight+2].token,'new');
    now=new Date('2026-12-31T21:01:00Z');
    await worker().tick();
    assert.equal(await db.greetingAttempt.count({where:{userId:'late'}}),0);
    assert.ok(sent.every(m=>m.android.ttl==='0s'&&m.apns.headers['apns-expiration']==='0'&&m.webpush.headers.TTL==='0'));
    now=new Date('2027-01-01T00:00Z');
    await worker().tick();
    assert.equal(await db.greetingWindow.count({where:{closedAt:null}}),0);
    assert.equal(sent.length,beforeMidnight+3);
});

test('Astana date limits, 11 UTC instants, no catch-up after the end of each slot',()=>{
    const approved=new Date('2026-12-30T18:59:57.500Z');
    const [immediate,daily,...local]=windows(approved);
    assert.equal(+immediate.due,+approved);
    assert.equal(deadline(immediate),Date.parse('2026-12-30T19:00Z'));
    assert.equal(windows(new Date('2026-12-30T19:00Z'))[0].slot,'pre-31');
    assert.equal(daily.due.toISOString(),'2026-12-31T10:00:00.000Z');
    assert.equal(deadline(daily),Date.parse('2026-12-31T10:01Z'));
    assert.deepEqual(local.map(w=>+w.due),Array.from({length:11},(_,i)=>Date.UTC(2026,11,31,12+i)));
    for(const w of [daily,...local]){
        assert.equal(deadline(w)-w.due,60000);
        assert.ok(!windows(new Date(deadline(w))).some(s=>s.slot===w.slot));
    }
    for(const [name,lat,lng,hour] of [['Калининград',54.71,20.51,22],['Москва',55.75,37.61,21],
        ['Самара',53.20,50.15,20],['Новосибирск',55.03,82.92,17],['Анадырь',64.75,177.48,12]])
        assert.equal(midnight({name,lat,lng,countryCode:'RU'}),Date.UTC(2026,11,31,hour));
    assert.equal(midnight({countryCode:'KZ',name:'Павлодар',lat:52.28,lng:76.97}),Date.UTC(2026,11,31,19));
});

test('FCM v1 payloads expire immediately, no provider retry or implicit delivery',async t=>{
    const original=global.fetch,old=process.env.FIREBASE_SERVICE_ACCOUNT_JSON;
    t.after(()=>{global.fetch=original;if(old)process.env.FIREBASE_SERVICE_ACCOUNT_JSON=old;else delete process.env.FIREBASE_SERVICE_ACCOUNT_JSON});
    process.env.FIREBASE_SERVICE_ACCOUNT_JSON=JSON.stringify({project_id:'fixture',client_email:'fixture',private_key:'dummy'});
    const push=new PushService({});
    push.accessToken={value:'fixture',expires:Infinity};
    const requests=[];
    let result;
    global.fetch=async(url,o)=>{
        requests.push({message:JSON.parse(o.body).message,redirect:o.redirect,signal:o.signal});
        return result();
    };
    const submit=(ms,msg=messages[1])=>push.sendCampaignOnce('fixture',...msg,async()=>ms);
    for(const ms of [0,-1,NaN])assert.equal(await submit(ms),'SKIPPED');
    assert.equal(requests.length,0);
    result=()=>Response.json({name:'projects/fixture/messages/abc'});
    for(const message of messages)assert.equal(await submit(5000,message),'ACCEPTED');
    result=()=>Response.json({});
    assert.equal(await submit(5000),'UNKNOWN');
    result=()=>Response.json({error:{}},{status:400});
    assert.equal(await submit(5000),'REJECTED');
    result=()=>Response.json({error:{}},{status:503});
    assert.equal(await submit(5000),'UNKNOWN');
    result=()=>new Promise((_,reject)=>{
        const timer=setTimeout(()=>reject(Error('test deadline')),1000);
        requests.at(-1).signal.addEventListener('abort',()=>{clearTimeout(timer);reject(Error('timeout'))},{once:true});
    });
    assert.equal(await submit(15),'UNKNOWN');
    assert.equal(requests.at(-1).signal.aborted,true);
    assert.equal(requests.length,6);
    for(const {message,redirect} of requests){
        assert.equal(message.android.ttl,'0s');
        assert.equal(message.webpush.headers.TTL,'0');
        assert.equal(message.apns.headers['apns-expiration'],'0');
        assert.equal(redirect,'error');
    }
    result=()=>Response.json({});
    assert.equal(await push.sendToToken('fixture',{title:'fixture',body:'fixture',data:{type:'campaign'}}),true);
    const other=requests.at(-1).message;
    assert.equal(other.android.ttl,'3600s');
    assert.equal(other.webpush.headers.TTL,'3600');
    assert.equal(other.apns.headers,undefined);
});
