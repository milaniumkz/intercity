const assert = require('node:assert/strict');
const { test } = require('node:test');
const { AdminController } = require('../dist/src/admin/admin.controller');
const { whatsappPhoto } = require('../dist/src/attention/whatsapp.photos');

test('WhatsApp photos stay private, use the linked chat and support uploads', async t => {
    const originalFetch = global.fetch;
    const originalKey = process.env.WHATSAPP_CHANNEL_KEY;
    process.env.WHATSAPP_CHANNEL_KEY = 'isolated-photo-key';
    t.after(() => {
        global.fetch = originalFetch;
        if (originalKey === undefined) delete process.env.WHATSAPP_CHANNEL_KEY;
        else process.env.WHATSAPP_CHANNEL_KEY = originalKey;
    });
    const jpeg = Buffer.from([255, 216, 255, 224, 0, 16]);
    const chat = '12345@lid';
    const messageId = 'false_12345@lid_ABC';
    let originChat = chat, path = '/api/files/false_12345@lid_ABC.jpg';
    let outbound, downloadCount = 0;
    global.fetch = async (url, options) => {
        const target = new URL(url);
        assert.equal(target.origin, 'http://whatsapp:3000');
        assert.equal(options.headers['X-Api-Key'], 'isolated-photo-key');
        if (target.pathname === '/api/sendImage') {
            outbound = JSON.parse(options.body);
            return Response.json({ id: 'sent', ack: 1 });
        }
        if (target.pathname.startsWith('/api/files/')) {
            downloadCount++;
            assert.equal(options.redirect, 'error');
            assert.equal(target.search, '');
            return new Response(jpeg);
        }
        assert.equal(target.pathname, '/api/default/chats/12345%40lid/messages/false_12345%40lid_ABC');
        assert.equal(target.search, '?downloadMedia=true');
        return Response.json({ id: messageId, fromMe: false, from: originChat,
            hasMedia: true, _data: { type: 'image' }, media: {
                url: 'http://untrusted.invalid' + path + '?x-api-key=ignore',
                mimetype: 'image/jpeg',
            } });
    };
    const image = await whatsappPhoto(chat, messageId);
    assert.deepEqual(image.bytes, jpeg);
    originChat = '67890@lid';
    await assert.rejects(whatsappPhoto(chat, messageId), { status: 404 });
    originChat = chat;
    path = '/api/files/unsafe%2Fpath.jpg';
    await assert.rejects(whatsappPhoto(chat, messageId), { status: 404 });
    assert.equal(downloadCount, 1);

    const admin = new AdminController({ adminHasPermission: async () => true });
    const req = { user: { role: 'ADMIN', sub: 'admin' } };
    await assert.rejects(admin.sendWhatsappPhoto({ user: { role: 'PASSENGER' } }, chat, { buffer: jpeg }), { status: 403 });
    await assert.rejects(admin.sendWhatsappPhoto(req, chat, { buffer: Buffer.from('<svg/>') }), { status: 400 });
    assert.deepEqual(await admin.sendWhatsappPhoto(req, chat, { buffer: jpeg }, 'Подпись'), { accepted: true });
    assert.deepEqual(outbound, { session: 'default', chatId: chat,
        file: { mimetype: 'image/jpeg', filename: 'photo.jpg', data: jpeg.toString('base64') }, caption: 'Подпись' });
});
