const { test } = require('node:test');
const assert = require('node:assert/strict');
const { AttentionService } = require('../dist/src/attention/attention.service');

test('technical attention explains an attempted login and only exposes known users with permission', async () => {
    const at = new Date('2026-12-17T09:00:00Z');
    const row = { title: 'Отказ доступа или входа', body: 'Ошибка', category: 'technical',
        sourceId: 'issue', permission: 'system.view', adminRoute: '/attention?category=technical' };
    let people = true, manage = true, changed = true;
    const writes = [];
    const db = {
        adminAttention: {
            findUnique: async () => row,
            updateMany: async arg => writes.push(arg),
        },
        techIssue: {
            findUnique: async () => ({ id: 'issue', status: 'NEW', count: 2, firstAt: at, lastAt: at }),
            updateMany: async arg => { writes.push(arg); return { count: changed ? 1 : 0 }; },
        },
        techEvent: { findMany: async () => [
            { id: 'a', at, stage: 'FINISH', status: 401, action: 'POST /api/auth/login', message: 'Invalid credentials',
                client: { platform: 'android', version: '2.0' }, userId: 'known' },
            { id: 'b', at, stage: 'FINISH', status: 403, action: 'POST /api/auth/login?token=private', userId: null },
        ] },
        user: { findMany: async () => [{ id: 'known', name: 'Тестовый пользователь', phone: '+70000000000' }] },
        adminAuditLog: { create: async arg => writes.push(arg) },
        $transaction: fn => fn(db),
    };
    const service = new AttentionService(db, {}, {});
    service.allowed = async (_, key) => key === 'system.view' || (key === 'users.view' && people) || (key === 'system.manage' && manage);
    const details = await service.details('admin', 'alert');
    assert.equal(details.relatedRoute, null);
    assert.equal(details.technical.events[0].action, 'Вход в аккаунт');
    assert.equal(details.technical.events[0].at, at);
    assert.equal(details.technical.events[0].user.name, 'Тестовый пользователь');
    assert.equal(details.technical.events[1].endpoint, null);
    assert.equal(details.technical.events[1].user, null);
    people = false;
    assert.equal((await service.details('admin', 'alert')).technical.events[0].user, null);

    const review = { status: 'RESOLVED', note: 'Проверили восстановление доступа', lastAt: at.toISOString() };
    manage = false;
    await assert.rejects(service.review('admin', 'alert', review), { status: 403 });
    manage = true;
    assert.deepEqual(await service.review('admin', 'alert', review), { status: 'RESOLVED' });
    assert.equal(writes[1].data.targetType, 'TechIssue');
    assert.equal(writes[2].where.category, 'technical');
    changed = false;
    await assert.rejects(service.review('admin', 'alert', review), { status: 409 });
});
