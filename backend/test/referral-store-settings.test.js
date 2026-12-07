const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const {PrismaClient} = require('@prisma/client');
const {AppRuntimeController} = require('../dist/src/app-runtime.controller');

test('runtime settings do not enable direct Play installs before compatible release', async () => {
 const controller = new AppRuntimeController({appSettings:{findMany:async()=>[
  {key:'appStoreUrl',value:'https://apps.apple.com/app/id6754872589'},
  {key:'iosDistributionMode',value:'appstore'},
 ]}});
 const settings = await controller.getRuntimeSettings();
 assert.equal(settings.androidInstallReferrerEnabled,false);
 assert.equal(settings.iosDeferredReferralEnabled,false);
 assert.equal(settings.appStoreUrl,'https://apps.apple.com/app/id6754872589');
 assert.equal(settings.iosDistributionMode,'appstore');
});

test('store migration updates published iOS distribution, is repeatable and preserves customized URLs', {skip:!process.env.TARIFF_TEST_DATABASE_URL}, async()=>{
 const url = new URL(process.env.TARIFF_TEST_DATABASE_URL);
 assert.equal(url.hostname,'127.0.0.1');assert.match(url.pathname,/^\/(ui_review_|dispatch_test)/);
 const p=new PrismaClient({datasources:{db:{url:url.toString()}}});
 const sql=fs.readFileSync(__dirname+'/../prisma/migrations/20261207090000_referral_stores/migration.sql','utf8').replace(/^--.*$/gm,'').split(';').map(s=>s.trim()).filter(Boolean);
 const rollback=Error('rollback store fixtures');
 try {await assert.rejects(p.$transaction(async tx=>{
  const before=await tx.user.count();
  for(const [key,value] of [['appStoreUrl',''],['iosDistributionMode','web']])await tx.appSettings.upsert({where:{key},create:{key,value},update:{value}});
  for(let i=0;i<2;i++)for(const statement of sql)await tx.$executeRawUnsafe(statement);
  assert.equal((await tx.appSettings.findUnique({where:{key:'appStoreUrl'}})).value,'https://apps.apple.com/app/id6754872589');
  assert.equal((await tx.appSettings.findUnique({where:{key:'iosDistributionMode'}})).value,'appstore');
  assert.equal((await tx.appSettings.findUnique({where:{key:'androidInstallReferrerEnabled'}})).value,'false');
  await tx.appSettings.update({where:{key:'appStoreUrl'},data:{value:'https://apps.apple.com/kz/app/id6754872589'}});
  for(const statement of sql)await tx.$executeRawUnsafe(statement);
  assert.equal((await tx.appSettings.findUnique({where:{key:'appStoreUrl'}})).value,'https://apps.apple.com/kz/app/id6754872589');
  assert.equal(await tx.user.count(),before);
  throw rollback;
 },{isolationLevel:'RepeatableRead'}),e=>e===rollback)}finally{await p.$disconnect()}
});
