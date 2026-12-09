const {test,after}=require('node:test');
const assert=require('node:assert/strict');
const {generateKeyPairSync,sign,verify,createHash,randomUUID}=require('node:crypto');
const bcrypt=require('bcrypt');
const {PrismaClient}=require('@prisma/client');
const {JwtService}=require('@nestjs/jwt');
const {ConfigService}=require('@nestjs/config');
const {AuthService}=require('../dist/src/auth/auth.service');
const {AccountDeletionService}=require('../dist/src/auth/account-deletion.service');
const {RecoveryRevocationService}=require('../dist/src/auth/recovery-revocation.service');
const {appleClientSecret,browserProvider,recoveryProviderAvailability,verifiedSubject}=require('../dist/src/auth/recovery-provider');
const {sealProviderToken,openProviderToken}=require('../dist/src/auth/recovery-token');
const {recoveryCallbackPage}=require('../dist/src/auth/recovery-callback-page');
const keys=['GOOGLE_RECOVERY_CLIENT_IDS','GOOGLE_RECOVERY_CLIENT_SECRET','APPLE_RECOVERY_CLIENT_IDS','APPLE_RECOVERY_CLIENT_SECRET','APPLE_RECOVERY_KEY_ID','APPLE_RECOVERY_TEAM_ID','APPLE_RECOVERY_PRIVATE_KEY_BASE64','RECOVERY_OAUTH_CALLBACK','GOOGLE_RECOVERY_OAUTH_CALLBACK','APPLE_RECOVERY_OAUTH_CALLBACK','RECOVERY_TOKEN_ENCRYPTION_KEY','JWT_SECRET'];
const original=Object.fromEntries(keys.map(k=>[k,process.env[k]])),originalFetch=global.fetch;
const ec=generateKeyPairSync('ec',{namedCurve:'prime256v1'}),rsa=generateKeyPairSync('rsa',{modulusLength:2048});
const jwtSecret='isolated-recovery-access-secret-not-production';
function configure(){
 for(const k of keys)delete process.env[k];
 Object.assign(process.env,{GOOGLE_RECOVERY_CLIENT_IDS:'google-test-client',GOOGLE_RECOVERY_CLIENT_SECRET:'isolated-google-secret',APPLE_RECOVERY_CLIENT_IDS:'com.example.intercity.recovery',APPLE_RECOVERY_KEY_ID:'KEY1234567',APPLE_RECOVERY_TEAM_ID:'TEAM123456',APPLE_RECOVERY_PRIVATE_KEY_BASE64:Buffer.from(ec.privateKey.export({type:'pkcs8',format:'pem'})).toString('base64'),RECOVERY_OAUTH_CALLBACK:'https://inter-city-pkzpps.web.app/recovery/callback',RECOVERY_TOKEN_ENCRYPTION_KEY:'isolated-provider-token-encryption-key',JWT_SECRET:jwtSecret});
}
after(()=>{global.fetch=originalFetch;for(const k of keys){if(original[k]===undefined)delete process.env[k];else process.env[k]=original[k];}});
function token(provider,nonce,changes={},kid='qa-recovery-key'){
 const header=Buffer.from(JSON.stringify({alg:'RS256',kid})).toString('base64url');
 const body=Buffer.from(JSON.stringify({iss:provider==='APPLE'?'https://appleid.apple.com':'https://accounts.google.com',aud:provider==='APPLE'?'com.example.intercity.recovery':'google-test-client',sub:'isolated-subject',nonce,iat:Math.floor(Date.now()/1000),exp:Math.floor(Date.now()/1000)+300,...changes})).toString('base64url');
 const value=header+'.'+body;return value+'.'+sign('RSA-SHA256',Buffer.from(value),rsa.privateKey).toString('base64url');
}
function mockProvider(provider,nonce,onExchange=()=>{}){
 global.fetch=async(url,options)=>{
  if(String(url).endsWith('/token')){onExchange(options);return{ok:true,json:async()=>({id_token:token(provider,nonce),...(provider==='APPLE'?{refresh_token:'isolated-apple-refresh-token'}:{})})};}
  return {ok:true,json:async()=>({keys:[{...rsa.publicKey.export({format:'jwk'}),kid:'qa-recovery-key'}]})};
 };
}
test('Apple client secrets rotate automatically and provider tokens are authenticated encryption',()=>{
 configure();const value=appleClientSecret('com.example.intercity.recovery'),parts=value.split('.');
 const payload=JSON.parse(Buffer.from(parts[1],'base64url'));assert.equal(payload.iss,'TEAM123456');assert.equal(payload.sub,'com.example.intercity.recovery');assert(payload.exp-payload.iat<=86400);
 assert(verify('sha256',Buffer.from(parts[0]+'.'+parts[1]),{key:ec.publicKey,dsaEncoding:'ieee-p1363'},Buffer.from(parts[2],'base64url')));
 const sealed=sealProviderToken('private-refresh-fixture','com.example.intercity.recovery');assert(!sealed.includes('private-refresh-fixture'));
 assert.deepEqual(openProviderToken(sealed),{token:'private-refresh-fixture',clientId:'com.example.intercity.recovery'});
 const tampered=sealed.split('.');tampered[2]=Buffer.alloc(16).toString('base64url');assert.throws(()=>openProviderToken(tampered.join('.')));
 assert.equal(recoveryProviderAvailability().APPLE,true);
 delete process.env.APPLE_RECOVERY_PRIVATE_KEY_BASE64;delete process.env.APPLE_RECOVERY_CLIENT_SECRET;
 assert.equal(recoveryProviderAvailability().APPLE,false);
});
test('signed identity proof checks issuer, audience, nonce, expiry, algorithm and key rollover',async()=>{
 configure();mockProvider('GOOGLE','unused');
 for(const change of [{iss:'https://evil.test'},{aud:'another-app'},{nonce:'different'},{exp:1},{iat:1}])await assert.rejects(verifiedSubject('GOOGLE',token('GOOGLE','nonce',change),'nonce'));
 const current=token('GOOGLE','nonce');assert.equal(await verifiedSubject('GOOGLE',current,'nonce'),'isolated-subject');
 const unsigned=Buffer.from(JSON.stringify({alg:'none',kid:'qa-recovery-key'})).toString('base64url')+'.'+current.split('.')[1]+'.';await assert.rejects(verifiedSubject('GOOGLE',unsigned,'nonce'));
 await assert.rejects(verifiedSubject('GOOGLE',current.slice(0,-4)+'AAAA','nonce'));
 let loads=0;global.fetch=async()=>({ok:true,json:async()=>{loads++;return{keys:[{...rsa.publicKey.export({format:'jwk'}),kid:'rotated-recovery-key'}]}}});
 assert.equal(await verifiedSubject('GOOGLE',token('GOOGLE','nonce',{},'rotated-recovery-key'),'nonce'),'isolated-subject');assert(loads>=1);
 const start=browserProvider('GOOGLE');assert.equal(start.redirect,'https://inter-city-pkzpps.web.app/recovery/callback');
});
test('callback page carries no OAuth secrets and provides native app return',()=>{
 const page=recoveryCallbackPage('verified');assert.match(page.html,/com\.milanium\.intercity\.recovery:\/\/complete/);assert.match(page.csp,/frame-ancestors 'none'/);assert(!page.html.includes('access_token'));assert(!page.html.includes('id_token'));
});

const database=process.env.RECOVERY_TEST_DATABASE_URL;
test('provider linking, cancellation, password recovery, unlink and account deletion against isolated PostgreSQL',{skip:!database},async t=>{
 const url=new URL(database);assert.equal(url.hostname,'127.0.0.1');assert.match(url.pathname,/^\/(ui_review_|dispatch_test)/);
 configure();const p=new PrismaClient({datasources:{db:{url:database}}});
 const jwt=new JwtService(),config=new ConfigService({JWT_SECRET:jwtSecret,JWT_REFRESH_SECRET:'isolated-recovery-refresh-secret-not-production'});
 const auth=new AuthService(p,jwt,{},config,{needsVerification:async()=>false});
 const user=await p.user.create({data:{phone:'qa-recovery:'+randomUUID(),name:'Isolated recovery fixture',password:await bcrypt.hash('OriginalFixturePass22!',4),refCode:randomUUID(),refLink:''}});
 const users=[user.id],queueIds=[];
 try {
  await t.test('Google link uses PKCE, the authenticated account and a one-time client ticket',async()=>{
   const start=await auth.startProvider('GOOGLE',user.id);const request=new URL(start.url);assert.equal(request.searchParams.get('scope'),'openid');assert.equal(request.searchParams.get('code_challenge_method'),'S256');
   let exchanges=0;mockProvider('GOOGLE',start.nonce,options=>{exchanges++;assert.equal(createHash('sha256').update(options.body.get('code_verifier')).digest('base64url'),request.searchParams.get('code_challenge'));});
   const callbacks=await Promise.all([auth.providerCallback(start.nonce,'code-fixture'),auth.providerCallback(start.nonce,'code-fixture')]);assert(callbacks.some(r=>r.status==='verified'));assert.deepEqual(await auth.providerCallback(start.nonce,'code-fixture'),{status:'verified'});assert.equal(exchanges,1);
   await assert.rejects(auth.finishProvider('GOOGLE',start.nonce,'a'.repeat(64),user.id));
   assert.deepEqual(await auth.finishProvider('GOOGLE',start.nonce,start.ticket,user.id),{linked:true});
   assert.deepEqual(await auth.finishProvider('GOOGLE',start.nonce,start.ticket,user.id),{linked:true});
   assert.equal(await p.recoveryIdentity.count({where:{userId:user.id,provider:'GOOGLE'}}),1);
  });
  await t.test('provider cancellation finishes immediately without linking another account',async()=>{
   const start=await auth.startProvider('GOOGLE',user.id);assert.deepEqual(await auth.providerCallback(start.nonce,undefined,'access_denied'),{status:'cancelled'});
   await assert.rejects(auth.finishProvider('GOOGLE',start.nonce,start.ticket,user.id),e=>e.getStatus()===400&&e.message.includes('отменено'));
  });
  await t.test('recovery grant changes only the linked account and revokes previous sessions',async()=>{
   const old=await auth.login({phone:user.phone,password:'OriginalFixturePass22!'});
   const start=await auth.startProvider('GOOGLE');mockProvider('GOOGLE',start.nonce);await auth.providerCallback(start.nonce,'recovery-code');
   const both=await Promise.all([auth.finishProvider('GOOGLE',start.nonce,start.ticket),auth.finishProvider('GOOGLE',start.nonce,start.ticket)]);assert.deepEqual(both[0],both[1]);const result=both[0];assert.match(result.grant,/^[a-f0-9]{64}$/);
   assert.deepEqual(await auth.finishProvider('GOOGLE',start.nonce,start.ticket),result);
   await assert.rejects(auth.completeRecovery(result.grant,'New!2'),/не менее 6 символов/);
   const completed=await auth.completeRecovery(result.grant,'New!22');assert.equal(completed.user.id,user.id);assert.equal(jwt.verify(completed.accessToken,{secret:jwtSecret}).ver,1);
   await assert.rejects(auth.completeRecovery(result.grant,'New!22'));
   await assert.rejects(auth.refreshToken(old.refreshToken));
   await assert.rejects(auth.login({phone:user.phone,password:'OriginalFixturePass22!'}));
   assert.equal((await auth.login({phone:user.phone,password:'New!22'})).user.id,user.id);
  });
  await t.test('a valid provider cannot be attached to a different active InterCity account',async()=>{
   const other=await p.user.create({data:{phone:'qa-recovery:'+randomUUID(),name:'Other fixture',password:await bcrypt.hash('OtherFixturePass22!',4),refCode:randomUUID(),refLink:''}});users.push(other.id);
   const start=await auth.startProvider('GOOGLE',other.id);mockProvider('GOOGLE',start.nonce);await auth.providerCallback(start.nonce,'other-code');
   await assert.rejects(auth.finishProvider('GOOGLE',start.nonce,start.ticket,other.id),e=>e.getStatus()===409);
   assert.equal((await p.recoveryIdentity.findFirst({where:{provider:'GOOGLE',subject:'isolated-subject'}})).userId,user.id);
  });
  await t.test('Apple link stores an encrypted token and unlink retries provider revocation',async()=>{
   const start=await auth.startProvider('APPLE',user.id);assert.equal(new URL(start.url).searchParams.has('scope'),false);mockProvider('APPLE',start.nonce);await auth.providerCallback(start.nonce,'apple-code');await auth.finishProvider('APPLE',start.nonce,start.ticket,user.id);
   const link=await p.recoveryIdentity.findUnique({where:{userId_provider:{userId:user.id,provider:'APPLE'}}});assert(link.providerTokenCiphertext);assert(!link.providerTokenCiphertext.includes('isolated-apple-refresh-token'));
   await assert.rejects(auth.unlinkProvider(user.id,'APPLE','wrong'));assert(await p.recoveryIdentity.findUnique({where:{userId_provider:{userId:user.id,provider:'APPLE'}}}));
   await auth.unlinkProvider(user.id,'APPLE','New!22');assert.equal(await p.recoveryIdentity.count({where:{userId:user.id,provider:'APPLE'}}),0);
   const job=await p.recoveryRevocation.findFirst({where:{tokenCiphertext:link.providerTokenCiphertext}});assert(job);queueIds.push(job.id);
   global.fetch=async()=>({ok:false});const worker=new RecoveryRevocationService(p);await worker.process();assert(await p.recoveryRevocation.findUnique({where:{id:job.id}}));
   await p.recoveryRevocation.update({where:{id:job.id},data:{nextAttemptAt:new Date(0)}});
   let calls=0;global.fetch=async(url,options)=>{assert.equal(url,'https://appleid.apple.com/auth/revoke');assert.equal(options.body.get('token'),'isolated-apple-refresh-token');calls++;return{ok:true}};
   await worker.process();assert.equal(calls,1);assert.equal(await p.recoveryRevocation.findUnique({where:{id:job.id}}),null);
  });
  await t.test('Apple ID links separately and password recovery requires the chosen phone', async () => {
   const other=await p.user.create({data:{phone:'+77009990001',name:'Other Apple fixture',password:await bcrypt.hash('Other!22',4),refCode:randomUUID(),refLink:''}});
   users.push(other.id);
   for(const account of [user, other]) {
    const link=await auth.startProvider('APPLE',account.id);mockProvider('APPLE',link.nonce);
    await auth.providerCallback(link.nonce,'apple-code');
    assert.deepEqual(await auth.finishProvider('APPLE',link.nonce,link.ticket,account.id),{linked:true});
    assert.deepEqual(await auth.finishProvider('APPLE',link.nonce,link.ticket,account.id),{linked:true});
   }
   const start=await auth.startProvider('APPLE');mockProvider('APPLE',start.nonce);
   await auth.providerCallback(start.nonce,'apple-recovery');
   await assert.rejects(auth.finishProvider('APPLE',start.nonce,start.ticket),/укажите номер/);
   await assert.rejects(auth.finishProvider('APPLE',start.nonce,start.ticket,undefined,'+77009990002'),/недоступен/);
   const {grant}=await auth.finishProvider('APPLE',start.nonce,start.ticket,undefined,'77009990001');
   const changed=await auth.completeRecovery(grant,'Other!24');
   assert.equal(changed.user.id,other.id);
   assert.equal((await auth.login({phone:user.phone,password:'New!22'})).user.id,user.id);
   const link=await p.recoveryIdentity.findUnique({where:{userId_provider:{userId:other.id,provider:'APPLE'}}});
   await auth.unlinkProvider(other.id,'APPLE','Other!24');
   assert.equal(await p.recoveryRevocation.count({where:{tokenCiphertext:link.providerTokenCiphertext}}),0);
   assert.equal(await p.recoveryIdentity.count({where:{userId:user.id,provider:'APPLE'}}),1);
  });
  await t.test('account deletion removes recovery identities, pending proofs and queues Apple revocation',async()=>{
   const start=await auth.startProvider('APPLE',user.id);mockProvider('APPLE',start.nonce);await auth.providerCallback(start.nonce,'apple-delete-code');await auth.finishProvider('APPLE',start.nonce,start.ticket,user.id);
   const linked=await p.recoveryIdentity.findUnique({where:{userId_provider:{userId:user.id,provider:'APPLE'}}});
   const deletion=new AccountDeletionService(p);deletion.cleanupFiles=async()=>{};await deletion.deleteOwnAccount(user.id,'New!22');
   assert.equal(await p.user.findUnique({where:{id:user.id}}),null);assert.equal(await p.recoveryIdentity.count({where:{userId:user.id}}),0);assert.equal(await p.recoveryProof.count({where:{userId:user.id}}),0);
   const job=await p.recoveryRevocation.findFirst({where:{tokenCiphertext:linked.providerTokenCiphertext}});assert(job);queueIds.push(job.id);
  });
 } finally {
  await p.recoveryRevocation.deleteMany({where:{id:{in:queueIds}}});await p.recoveryIdentity.deleteMany({where:{userId:{in:users}}});await p.recoveryProof.deleteMany({where:{userId:{in:users}}});await p.refreshToken.deleteMany({where:{userId:{in:users}}});await p.accountDeletionFileJob.deleteMany({where:{directory:{in:users}}});await p.user.deleteMany({where:{id:{in:users}}});await p.$disconnect();
 }
});
