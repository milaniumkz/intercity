const assert = require('node:assert/strict');
const { test } = require('node:test');
const { scanWhatsappInbox } = require('../dist/src/attention/whatsapp.inbox');

test('inbox alerts cover new incoming direct messages, survive failure and deduplicate overlap', async () => {
    const saved = new Map();
    const calls = [];
    let cursor;
    const db = {
        appSettings: {
            findUnique: async () => cursor ? { value: cursor } : null,
            upsert: async ({ create }) => { cursor ??= create.value; },
            updateMany: async ({ where, data }) => {
                assert.equal(where.value, cursor);
                cursor = data.value;
            },
        },
        adminAttention: {
            createMany: async ({ data, skipDuplicates }) => {
                assert.equal(skipDuplicates, true);
                for (const item of data) if (!saved.has(item.eventKey)) saved.set(item.eventKey, item);
            },
        },
    };
    let fail = false;
    const direct = '123456789@lid';
    const request = async path => {
        calls.push(path);
        if (path.includes('overview')) return [
            { id: direct, lastMessage: { timestamp: 1007, fromMe: true } },
            { id: '123@g.us', lastMessage: { timestamp: 1006 } },
            { id: '123456789@c.us', lastMessage: { timestamp: 999 } },
        ];
        assert.ok(path.includes(encodeURIComponent(direct)));
        if (fail) throw Error('history unavailable');
        return [
            { id: 'old', fromMe: false, timestamp: 1000 },
            { id: 'new', fromMe: false, timestamp: 1004, body: 'private' },
            { id: 'later', fromMe: false, timestamp: 1006 },
            { id: 'out', fromMe: true, timestamp: 1007 },
        ];
    };
    await scanWhatsappInbox(db, request, 1000000);
    assert.equal(calls.length, 0);
    fail = true;
    await assert.rejects(scanWhatsappInbox(db, request, 1010000));
    assert.equal(JSON.parse(cursor).through, 1000);
    fail = false;
    await scanWhatsappInbox(db, request, 1015000);
    await scanWhatsappInbox(db, request, 1020000);
    assert.equal(saved.size, 2);
    for (const item of saved.values()) {
        assert.equal(item.sourceId, direct);
        assert.equal(item.permission, 'settings.manage');
        assert.equal(item.adminRoute, '/whatsapp-dialogs?alert=' + item.id);
        assert.ok(!JSON.stringify(item).includes('private'));
    }
});
