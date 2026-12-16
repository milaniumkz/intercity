const { test } = require('node:test');
const assert = require('node:assert/strict');
const { AppRuntimeController } = require('../dist/src/app-runtime.controller');
const { parseAppUiSettings, requireAppBookingEnabled } = require('../dist/src/common/app-ui-settings');
const {
    configureDriverActivity, driverPerformance,
} = require('../dist/src/common/driver-performance');

test('the runtime endpoint serves validated navigation, actions and map settings', async () => {
    const runtime = new AppRuntimeController({
        appSettings: { findMany: async () => [
            { key: 'appUi', value: '{"city":"Такси","publishRoute":"Новый маршрут","addressMapZoom":14.5}' },
            { key: 'secret', value: 'private' },
        ] },
    });
    const settings = await runtime.getRuntimeSettings();
    assert.deepEqual(settings.appUi, {
        city: 'Такси', publishRoute: 'Новый маршрут', addressMapZoom: 14.5,
    });
    assert.equal(settings.secret, undefined);
    assert.throws(() => parseAppUiSettings('{"addressMapZoom":30}'));
    assert.throws(() => parseAppUiSettings('{"city":"  "}'));
    assert.throws(() => parseAppUiSettings('{"__proto__":"forbidden"}'));
    const paused = '{"cityDeliveryEnabled":false,"intercityBookingEnabled":true}';
    assert.throws(() => requireAppBookingEnabled(paused, 'DELIVERY_CITY'), /временно недоступно/);
    assert.doesNotThrow(() => requireAppBookingEnabled(paused, 'INTERCITY'));
    assert.doesNotThrow(() => requireAppBookingEnabled(paused, 'CARGO'));
});

test('pausing driver activity ignores previous blocks and preserves rating and priority', (t) => {
    t.after(() => configureDriverActivity());
    const driver = {
        serviceStats: { activityScore: 0, activityBlockedUntil: new Date(Date.now() + 60000) },
        rating: { ratingAvg: 4.95, ratingCount: 10 },
    };
    configureDriverActivity('false');
    const paused = driverPerformance(driver);
    assert.equal(paused.activity.enabled, false);
    assert.equal(paused.activity.blocked, false);
    assert.equal(paused.rating.average, 4.95);
    assert.equal(paused.priority.total, 10);
    configureDriverActivity('true');
    assert.equal(driverPerformance(driver).activity.blocked, true);
});
