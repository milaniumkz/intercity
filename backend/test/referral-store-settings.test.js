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

test('referral install preserves the code in Play and offers a clipboard handoff on iPhone', async () => {
    const settings = {
        googlePlayUrl: 'https://play.google.com/store/apps/details?id=com.milanium.intercity',
        androidInstallReferrerEnabled: true,
        iosDeferredReferralEnabled: true,
        iosDistributionMode: 'appstore',
        appStoreUrl: 'https://apps.apple.com/app/id6754872589',
    };
    const controller = new AppRuntimeController({});
    controller.getRuntimeSettings = async () => settings;
    const response = () => ({
        set(key, value) { this[key] = value; return this; },
        type(value) { this.contentType = value; return this; },
        send(body) { this.body = body; return this; },
        redirect(status, url) { this.url = url; this.status = status; return this; },
    });
    const android = await controller.referralInstall('invite42', { get: () => 'Android WhatsApp' }, response());
    assert.equal(android.status, 302);
    assert.equal(android['Cache-Control'], 'no-store');
    assert.equal(new URL(android.url).host, 'play.google.com');
    assert.equal(new URL(android.url).searchParams.get('referrer'), 'ref=INVITE42');
    const iphone = await controller.referralInstall('invite42', { get: () => 'iPhone WhatsApp' }, response());
    assert.equal(iphone.contentType, 'html');
    assert.match(iphone.body, /INVITE42/);
    assert.match(iphone.body, /navigator\.clipboard\.writeText/);
    assert.match(iphone.body, /https:\/\/apps\.apple\.com\/app\/id6754872589/);
    assert.match(iphone.body, /href="\/#\/register\/passenger\?ref=INVITE42&amp;download=1"/);
    assert.match(iphone.body, /href="\/#\/register\/driver\?ref=INVITE42&amp;download=1"/);
    await assert.rejects(controller.referralInstall('<script>', { get() {} }, response()), /Приглашение/);
});


test('canonical referral link preserves signup for both roles when direct installs are disabled', async () => {
    const controller = new AppRuntimeController({ appSettings: { findMany: async () => [
        { key: 'appStoreUrl', value: 'https://apps.apple.com/app/id6754872589' },
        { key: 'iosDistributionMode', value: 'appstore' },
        { key: 'googlePlayUrl', value: 'https://play.google.com/store/apps/details?id=com.milanium.intercity' },
    ] } });
    for (const device of ['Android WhatsApp', 'iPhone Safari', 'Desktop Chrome']) {
        const response = {
            set(key, value) { this[key] = value; return this; },
            type(value) { this.contentType = value; return this; },
            send(body) { this.body = body; return this; },
            redirect() { assert.fail('No direct store redirect before install settings are enabled'); },
        };
        await controller.referralInstall('friend12', { get: () => device }, response);
        assert.equal(response.contentType, 'html');
        assert.equal(response['Cache-Control'], 'no-store');
        assert.doesNotMatch(response.body, /play\.google\.com|apps\.apple\.com/);
        for (const role of ['passenger', 'driver']) {
            const href = response.body.match(new RegExp('href="(/#/register/' + role + '[^"]+)"'))?.[1];
            assert.ok(href, device + ' should offer a web registration link for ' + role);
            const target = new URL(href.replaceAll('&amp;', '&'), 'https://intercity.example/ref/friend12');
            assert.equal(target.origin, 'https://intercity.example');
            const route = new URL(target.hash.slice(1), target.origin);
            assert.equal(route.pathname, '/register/' + role);
            assert.equal(route.searchParams.get('ref'), 'FRIEND12');
            assert.equal(route.searchParams.get('download'), '1');
        }
    }
});
