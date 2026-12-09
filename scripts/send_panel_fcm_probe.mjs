import { createSign } from 'node:crypto';
import { readFile } from 'node:fs/promises';

const [fixture, appId, title, route] = process.argv.slice(2);
const configuration = JSON.parse(process.env.FIREBASE_SERVICE_ACCOUNT_JSON || '{}');
const observed = JSON.parse(await readFile(fixture, 'utf8'));
if (observed.appId !== appId || !observed.token) {
    throw new Error('Emulator token belongs to a different Firebase application');
}
if (configuration.project_id !== 'inter-city-pkzpps') {
    throw new Error('Unexpected Firebase project for the probe');
}
const now = Math.floor(Date.now() / 1000);
const encode = (data) => Buffer.from(JSON.stringify(data)).toString('base64url');
const jwt = encode({ alg: 'RS256', typ: 'JWT' }) + '.' + encode({
    iss: configuration.client_email,
    scope: 'https://www.googleapis.com/auth/firebase.messaging',
    aud: 'https://oauth2.googleapis.com/token',
    iat: now,
    exp: now + 300,
});
const signature = createSign('RSA-SHA256').update(jwt).sign(configuration.private_key, 'base64url');
const auth = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    body: new URLSearchParams({
        grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
        assertion: jwt + '.' + signature,
    }),
    signal: AbortSignal.timeout(15000),
});
if (!auth.ok) throw new Error('Firebase OAuth failed: ' + auth.status);
const { access_token } = await auth.json();
const result = await fetch('https://fcm.googleapis.com/v1/projects/inter-city-pkzpps/messages:send', {
    method: 'POST',
    headers: { Authorization: 'Bearer ' + access_token, 'Content-Type': 'application/json' },
    body: JSON.stringify({
        message: {
            token: observed.token,
            data: { route, type: 'panel_fcm_probe' },
            notification: { title, body: 'InterCity Android emulator' },
            android: { priority: 'high', ttl: '90s' },
        },
    }),
    signal: AbortSignal.timeout(15000),
});
if (!result.ok) {
    const body = await result.json().catch(() => null);
    throw new Error('Firebase rejected emulator test delivery: ' + result.status + ' ' + (body?.error?.status ?? ''));
}
console.log('FCM accepted the test message for ' + appId);
