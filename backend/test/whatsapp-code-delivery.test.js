const assert = require('node:assert/strict');
const { test } = require('node:test');
const { ConfigService } = require('@nestjs/config');
const { AuthService } = require('../dist/src/auth/auth.service');
const { sendRecoveryCode } = require('../dist/src/attention/whatsapp.channel');

test('test and recovery codes use the WhatsApp recipient ID, including LID contacts', async t => {
    const originalKey = process.env.WHATSAPP_CHANNEL_KEY;
    const originalFetch = global.fetch;
    process.env.WHATSAPP_CHANNEL_KEY = 'isolated-whatsapp-key';
    t.after(() => {
        if (originalKey === undefined) delete process.env.WHATSAPP_CHANNEL_KEY;
        else process.env.WHATSAPP_CHANNEL_KEY = originalKey;
        global.fetch = originalFetch;
    });

    const phone = '77000000000';
    const chatId = '123456789@lid';
    const messages = [];
    const alerts = [];
    let registered = true;
    let phoneAddress = false;
    let lidLookupCount = 0;
    let sendStatus = 200;
    global.fetch = async (url, request) => {
        if (url.includes('/check-exists?')) {
            assert.equal(new URL(url).searchParams.get('phone'), phone);
            return Response.json({ numberExists: registered, chatId: registered ? (phoneAddress ? phone + '@c.us' : chatId) : null });
        }
        if (new URL(url).pathname === '/api/default/lids/pn/' + phone) {
            lidLookupCount++;
            return Response.json({ lid: chatId, pn: phone + '@c.us' });
        }
        assert.equal(new URL(url).pathname, '/api/sendText');
        const message = JSON.parse(request.body);
        assert.equal(message.chatId, chatId);
        assert.equal(message.session, 'default');
        messages.push(message.text);
        return Response.json(sendStatus === 200 ? { id: 'sent', ack: 1 } : {}, { status: sendStatus });
    };

    let challenge;
    const db = {
        adminAttention: { upsert: async alert => alerts.push(alert.create) },
        $executeRaw: async () => {},
        $transaction: async callback => callback(db),
        user: { findFirst: async () => ({ id: 'user', authVersion: 1 }) },
        recoveryIdentity: { count: async () => 0 },
        whatsappCode: {
            count: async () => 0,
            create: async ({ data }) => { challenge = { ...data, used: false, attempts: 0 }; },
            findFirst: async () => challenge?.initiatedByAdmin && !challenge.used ? challenge : null,
            findUnique: async () => challenge,
            updateMany: async () => {},
            update: async ({ data }) => Object.assign(challenge, data),
        },
        recoveryProof: { create: async ({ data }) => assert.equal(data.userId, 'user') },
    };

    await sendRecoveryCode(db, phone, '123456', 'test-attempt', true);
    assert.match(messages[0], /^Тестовый код InterCity: 123456\./);
    assert.equal(lidLookupCount, 0);

    phoneAddress = true;
    const auth = new AuthService(db, {}, {}, new ConfigService({ JWT_SECRET: 'isolated-whatsapp-secret' }), {});
    const started = await auth.requestWhatsappCode('+' + phone);
    const code = messages[1].match(/^Код восстановления InterCity: (\d{6})\./)[1];
    assert.equal(lidLookupCount, 1);
    assert.equal(started.challenge, challenge.id);
    assert.match((await auth.verifyWhatsappCode(started.challenge, code)).grant, /^[a-f0-9]{64}$/);
    await assert.rejects(auth.verifyWhatsappCode(started.challenge, code), { status: 401 });

    registered = false;
    await assert.rejects(sendRecoveryCode(db, phone, '123456', 'unregistered', true), { status: 400 });
    assert.equal(messages.length, 2);
    assert.equal(alerts.length, 0);

    registered = true;
    sendStatus = 500;
    await assert.rejects(auth.requestWhatsappCode('+' + phone), { status: 503 });
    assert.equal(challenge.used, true);
    assert.equal(alerts[0].category, 'whatsapp-send');
    assert.doesNotMatch(JSON.stringify(alerts), new RegExp(phone));

    sendStatus = 200;
    const beforeAssistedSend = messages.length;
    const issued = await auth.requestWhatsappCode(phone, chatId);
    const reopened = await auth.requestWhatsappCode('+' + phone);
    assert.equal(reopened.challenge, issued.challenge);
    assert.equal(messages.length, beforeAssistedSend + 1);
    const assistedCode = messages.at(-1).match(/^Код восстановления InterCity: (\d{6})\./)[1];
    assert.match((await auth.verifyWhatsappCode(reopened.challenge, assistedCode)).grant, /^[a-f0-9]{64}$/);
    await assert.rejects(auth.requestWhatsappCode(phone, '99999@lid'), { status: 400 });
    assert.equal(messages.length, beforeAssistedSend + 1);
});

test('retries failed sessions after cooldown and leaves pairing and intentional logout alone', async t => {
    const originalKey = process.env.WHATSAPP_CHANNEL_KEY;
    const originalFetch = global.fetch;
    process.env.WHATSAPP_CHANNEL_KEY = 'isolated-whatsapp-key';
    t.after(() => {
        if (originalKey === undefined) delete process.env.WHATSAPP_CHANNEL_KEY;
        else process.env.WHATSAPP_CHANNEL_KEY = originalKey;
        global.fetch = originalFetch;
    });

    const { monitorWhatsapp } = require('../dist/src/attention/whatsapp.channel');
    const settings = new Map([['whatsapp.channel.state', 'WORKING']]);
    const alerts = [];
    let state = 'STARTING';
    let restarts = 0;
    let browserHealthy = true;
    global.fetch = async (url, request) => {
        if (request.method === 'POST') {
            assert.match(url, /\/api\/sessions\/default\/restart$/);
            restarts++;
            return Response.json({});
        }
        if (url.includes('/chats/overview')) {
            return Response.json(browserHealthy ? [] : {}, { status: browserHealthy ? 200 : 503 });
        }
        return Response.json([{ name: 'default', status: state }]);
    };
    const db = {
        $transaction: callback => callback(db),
        $executeRaw: async () => {},
        appSettings: {
            findUnique: async ({ where }) => settings.has(where.key) ? { value: settings.get(where.key) } : null,
            upsert: async ({ create }) => settings.set(create.key, create.value),
        },
        adminAttention: {
            updateMany: async () => {},
            create: async ({ data }) => alerts.push(data),
        },
    };

    await monitorWhatsapp(db);
    assert.equal(restarts, 0);
    state = 'FAILED';
    await monitorWhatsapp(db);
    assert.equal(restarts, 1);
    await monitorWhatsapp(db);
    assert.equal(restarts, 1);
    settings.set('whatsapp.channel.restart-at', String(Date.now() - 6 * 60 * 1000));
    await monitorWhatsapp(db);
    assert.equal(restarts, 2);

    state = 'SCAN_QR_CODE';
    await monitorWhatsapp(db);
    assert.equal(alerts.at(-1).title, 'WhatsApp требует подключения');
    state = 'FAILED';
    await monitorWhatsapp(db);
    assert.equal(restarts, 2);

    state = 'WORKING';
    await monitorWhatsapp(db);
    state = 'STOPPED';
    await monitorWhatsapp(db);
    settings.delete('whatsapp.channel.restart-at');
    state = 'FAILED';
    await monitorWhatsapp(db);
    assert.equal(restarts, 2);
    settings.set('whatsapp.channel.restart-at', String(Date.now()));

    state = 'WORKING';
    await monitorWhatsapp(db);
    state = 'FAILED';
    await monitorWhatsapp(db);
    assert.equal(restarts, 2);

    state = 'WORKING';
    browserHealthy = false;
    settings.set('whatsapp.channel.restart-at', String(Date.now() - 6 * 60 * 1000));
    await monitorWhatsapp(db);
    assert.equal(restarts, 2);
    settings.set('whatsapp.channel.stalled-since', String(Date.now() - 91000));
    assert.equal(await monitorWhatsapp(db), 'DEGRADED');
    assert.equal(restarts, 3);
    await monitorWhatsapp(db);
    assert.equal(restarts, 3);
    browserHealthy = true;
    assert.equal(await monitorWhatsapp(db), 'WORKING');
    assert.equal(settings.get('whatsapp.channel.stalled-since'), '0');
});

test('admin WhatsApp dialogs report that pairing is required without calling chat overview', async t => {
    const { AdminController } = require('../dist/src/admin/admin.controller');
    const previousFetch = global.fetch;
    const previousKey = process.env.WHATSAPP_CHANNEL_KEY;
    process.env.WHATSAPP_CHANNEL_KEY = 'isolated-fixture';
    const requests = [];
    global.fetch = async url => {
        requests.push(url);
        return Response.json([{ name: 'default', status: 'SCAN_QR_CODE' }]);
    };
    t.after(() => {
        global.fetch = previousFetch;
        if (previousKey === undefined) delete process.env.WHATSAPP_CHANNEL_KEY;
        else process.env.WHATSAPP_CHANNEL_KEY = previousKey;
    });
    const controller = new AdminController({ adminHasPermission: async () => true });
    await assert.rejects(
        controller.whatsappDialogs({ user: { sub: 'admin', role: 'ADMIN' } }),
        { status: 409 },
    );
    assert.deepEqual(requests, ['http://whatsapp:3000/api/sessions?all=true']);
});

test('the minute heartbeat checks actual presence and skips unpaired sessions', async t => {
    const { heartbeatWhatsapp, whatsappHeartbeatKey } = require('../dist/src/attention/whatsapp.channel');
    const previousFetch = global.fetch;
    const previousKey = process.env.WHATSAPP_CHANNEL_KEY;
    process.env.WHATSAPP_CHANNEL_KEY = 'isolated-heartbeat';
    t.after(() => {
        global.fetch = previousFetch;
        if (previousKey === undefined) delete process.env.WHATSAPP_CHANNEL_KEY;
        else process.env.WHATSAPP_CHANNEL_KEY = previousKey;
    });
    const settings = new Map(), presence = [];
    const db = {
        $transaction: callback => callback(db),
        $executeRaw: async () => {},
        appSettings: {
            findUnique: async ({ where }) => settings.has(where.key) ? { value: settings.get(where.key) } : null,
            upsert: async ({ create }) => settings.set(create.key, create.value),
        },
    };
    let state = 'SCAN_QR_CODE', failPresence = false;
    global.fetch = async (url, request) => {
        if (url.endsWith('/presence')) {
            presence.push(JSON.parse(request.body).presence);
            return new Response(null, { status: failPresence ? 503 : 204 });
        }
        if (url.endsWith('/api/version')) return Response.json({ version: '2026.11.1' });
        return Response.json([{ name: 'default', status: state }]);
    };
    await heartbeatWhatsapp(db, 1000000);
    assert.deepEqual(presence, []);
    state = 'WORKING';
    await heartbeatWhatsapp(db, 1000000);
    await heartbeatWhatsapp(db, 1030000);
    assert.deepEqual(presence, ['online', 'offline']);
    const good = JSON.parse(settings.get(whatsappHeartbeatKey));
    assert.equal(good.version, '2026.11.1');
    assert.equal(good.success, true);
    failPresence = true;
    await heartbeatWhatsapp(db, 1060000);
    const failed = JSON.parse(settings.get(whatsappHeartbeatKey));
    assert.equal(failed.success, false);
    assert.equal(failed.confirmedAt, good.confirmedAt);
});
