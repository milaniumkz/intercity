const {test}=require('node:test');
const assert=require('node:assert/strict');
const {generateKeyPairSync,randomUUID}=require('node:crypto');
const {JwtService}=require('@nestjs/jwt');
const {PrismaClient}=require('@prisma/client');
const {GreetingService}=require('../dist/src/admin/greeting.service');
const {greetingScope,verifyActivation}=require('../dist/src/admin/greeting-operator');
const {messages}=require('../dist/src/admin/greeting-plan');
const {execFileSync}=require('node:child_process');
const {readFileSync}=require('node:fs');
const dbUrl=new URL(process.env.DATABASE_URL);
assert.equal(dbUrl.hostname,'127.0.0.1');
assert.equal(dbUrl.pathname,'/ny2027_operator');
function client(user){
    const local=new URL(dbUrl);
    local.username=user;
    return new PrismaClient({datasources:{db:{url:local.toString()}}});
}
test('isolated operator, no user session, single-use authorization and irreversible receipt retention',async t=>{
    const inspect=client('ny2027_inspect'),seed=client('postgres'),issue=client('ny_fixture'),worker=client('ny_worker');
    t.after(()=>Promise.all([seed,issue,worker,inspect].map(db=>db.$disconnect())));
    assert.equal(await seed.user.count(),0);
    const city=await seed.city.create({data:{name:'Самара',countryCode:'RU',lat:53.19,lng:50.13}});
    await seed.user.create({data:{name:'fixture',role:'PASSENGER',phone:'fixture',password:'fixture',refCode:'fixture',refLink:'fixture',cityId:city.id,pushToken:'synthetic'}});
    await assert.rejects(issue.user.findMany({select:{password:true}}),/denied/i);
    await assert.rejects(issue.$queryRaw`SELECT 1 FROM "Wallet" LIMIT 0`,/denied/i);
    await assert.rejects(worker.notificationCampaign.deleteMany({where:{id:'never'}}),/denied/i);
    await assert.rejects(worker.greetingAuthorization.updateMany({data:{revokedAt:new Date()}}),/denied/i);
    const {privateKey,publicKey}=generateKeyPairSync('rsa',{modulusLength:2048});
    const fetch=global.fetch;
    t.after(()=>{global.fetch=fetch;});
    global.fetch=async url=>{
        assert.equal(url,'https://token.actions.githubusercontent.com/.well-known/jwks');
        return Response.json({keys:[{...publicKey.export({format:'jwk'}),use:'sig',kid:'local'}]});
    };
    let now=new Date('2026-12-30T12:00Z');
    const sent=[];
    const service=new GreetingService(issue,null,null);
    const poll=new GreetingService(worker,null,{async sendGreetingOnce(device,title,body,allowed){
        if(!await allowed())return 'SKIPPED';
        sent.push([title,body]);return 'ACCEPTED';
    }});
    service.clock=poll.clock=async()=>now;
    const reader=new GreetingService(inspect,null,null);
    reader.clock=async()=>now;
    await assert.rejects(service.operatorReport());
    await assert.rejects(inspect.greetingAttempt.deleteMany({where:{id:'never'}}),/denied/i);
    const {revision}=await reader.operatorReport();
    const iat=+now/1000;
    const repo='milaniumkz/intercity',ref='refs/heads/ops/ny2027-launch-01';
    const sha='e'.repeat(40),environment='production';
    const claims={iss:'https://token.actions.githubusercontent.com',sub:'repo:milaniumkz@456/intercity@123:environment:'+environment,repository_owner_id:'456',
        aud:'intercity:ny2027:activate:'+greetingScope+':'+revision,
        iat,exp:iat+300,nbf:iat-10,jti:randomUUID(),repository:repo,repository_id:'123',
        actor_id:'456',run_id:'789',run_attempt:'1',workflow_ref:repo+'/.github/workflows/ny2027-operation.yml@'+ref,
        workflow_sha:sha,sha,ref,event_name:'push',environment};
    const sign=(fields={})=>new JwtService().sign({...claims,...fields},{algorithm:'RS256',privateKey,keyid:'local'});
    const proof=sign();
    Object.assign(process.env,{NY_RELEASE:sha,NY_REPO_ID:'123',NY_ACTOR_ID:'456',NY_RUN_ID:'789',NY_REVISION:revision});
    process.env.NY2027_ENABLED='0';
    await assert.rejects(service.activateOperator(proof));
    process.env.NY2027_ENABLED='1';
    for(const bad of [{aud:'admin'},{repository:'other'},{repository_id:'999'},{actor_id:'2'},{ref:'refs/heads/main'},
        {environment:'other'},{repository_owner_id:'789'},{run_id:'5'},{run_attempt:'2'},{workflow_ref:'other'},{workflow_sha:'f'.repeat(40)},
        {event_name:'pull_request'},{sha:'a'.repeat(40)},{iat:iat-91},{exp:iat-1},{iss:'other'},{jti:'short'}])
        await assert.rejects(service.activateOperator(sign(bad)));
    await assert.rejects(verifyActivation(proof.slice(0,-10)+'AAAAAAAAAA',now));
    assert.equal(await seed.greetingAuthorization.count(),0);
    assert.equal(await seed.notificationCampaign.count({where:{id:{not:'fixture'}}}),0);
    const delayed=new Date(+now+60000);
    service.clock=async()=>delayed;
    await assert.rejects(service.activateOperator(proof),/предпросмотр/);
    assert.equal(await seed.greetingAuthorization.count(),0);
    service.clock=async()=>now;
    const race=await Promise.allSettled([service.activateOperator(proof),service.activateOperator(proof)]);
    if(!race.some(v=>v.status==='fulfilled'))throw race[0].reason;
    assert.equal(race.filter(v=>v.status==='fulfilled').length,1);
    await assert.rejects(service.activateOperator(proof));
    assert.equal(await seed.adminAuditLog.count(),0);
    assert.equal(await seed.greetingAuthorization.count(),1);
    assert.equal(await seed.notificationCampaign.count({where:{createdById:null,id:{not:'fixture'}}}),13);
    await poll.tick();
    await poll.tick();
    assert.deepEqual(sent,[messages[0]]);
    assert.equal(await seed.greetingAttempt.count(),1);
    const rollback=()=>execFileSync('docker',['exec','-i',process.env.NY_TEST_CONTAINER,'psql','-Xq','-U','postgres','-d','ny2027_operator','-v','ON_ERROR_STOP=1','-v','approved_run=789'],{input:readFileSync('ops/greeting/revoke.sql')});
    rollback();rollback();
    assert.equal(await seed.greetingOperatorLog.count({where:{action:'revoke'}}),1);
    now=new Date('2026-12-31T10:00Z');
    await poll.tick();
    assert.deepEqual(sent,[messages[0]]);
    assert.equal(await seed.greetingAttempt.count(),1);
    assert.equal(await seed.greetingOperatorLog.count(),3);
    const final=await reader.operatorReport();
    assert.equal(final.operatorAudit.length,3);
    assert.equal(final.saved.length,13);
    assert.deepEqual(final.totals,[{slot:'pre-30',state:'ACCEPTED',_count:1}]);
    assert.ok(!JSON.stringify(final).includes('synthetic'));
});
