import { BadRequestException, ServiceUnavailableException, UnauthorizedException } from '@nestjs/common';
import { createPrivateKey, createPublicKey, sign, verify } from 'crypto';

const providers = {
    GOOGLE: { url: 'https://www.googleapis.com/oauth2/v3/certs', issuers: ['accounts.google.com', 'https://accounts.google.com'], audience: 'GOOGLE_RECOVERY_CLIENT_IDS' },
    APPLE: { url: 'https://appleid.apple.com/auth/keys', issuers: ['https://appleid.apple.com'], audience: 'APPLE_RECOVERY_CLIENT_IDS' },
};
const cache = new Map<string, { until: number; keys: any[] }>();

export function providerConfig(provider: string) {
    if (provider !== 'GOOGLE' && provider !== 'APPLE') throw new BadRequestException('Выберите Google или Apple');
    const config = providers[provider];
    const audiences = (process.env[config.audience] || '').split(',').map(value => value.trim()).filter(Boolean);
    if (!audiences.length) throw new ServiceUnavailableException('Вход через выбранный сервис пока не настроен');
    return { ...config, audiences };
}

export async function verifiedSubject(provider: string, token: string, nonce: string) {
    const config = providerConfig(provider);
    const invalid = () => new UnauthorizedException('Не удалось подтвердить аккаунт. Начните ещё раз');
    if (typeof token !== 'string' || token.length > 16000) throw invalid();
    const parts = token.split('.');
    if (parts.length !== 3) throw invalid();
    let header, claims;
    try {
        header = JSON.parse(Buffer.from(parts[0], 'base64url').toString());
        claims = JSON.parse(Buffer.from(parts[1], 'base64url').toString());
    } catch { throw invalid(); }
    if (header?.alg !== 'RS256' || typeof header.kid !== 'string') throw invalid();
    const refreshKeys = async () => {
        const result = await fetch(config.url, { signal: AbortSignal.timeout(5000) });
        if (!result.ok) throw new ServiceUnavailableException('Сервис входа временно недоступен');
        const data = await result.json();
        if (!Array.isArray(data.keys)) throw invalid();
        const entry = { until: Date.now() + 300000, keys: data.keys };
        cache.set(provider, entry);
        return entry;
    };
    let entry = cache.get(provider);
    if (!entry || entry.until < Date.now()) entry = await refreshKeys();
    let key = entry.keys.find(k => k.kid === header.kid && k.kty === 'RSA');
    if (!key) { entry = await refreshKeys(); key = entry.keys.find(k => k.kid === header.kid && k.kty === 'RSA'); }
    if (!key || !verify('RSA-SHA256', Buffer.from(parts[0]+'.'+parts[1]), createPublicKey({key,format:'jwk'}), Buffer.from(parts[2],'base64url'))) throw invalid();
    const now = Date.now() / 1000;
    if (!config.issuers.includes(claims?.iss) || !config.audiences.includes(claims.aud) ||
        !Number.isFinite(claims.exp) || claims.exp <= now || !Number.isFinite(claims.iat) ||
        claims.iat > now + 60 || claims.iat < now - 600 || claims.nonce !== nonce ||
        typeof claims.sub !== 'string' || !claims.sub || claims.sub.length > 255) throw invalid();
    return claims.sub as string;
}

export function appleClientSecret(client: string) {
    const encoded = process.env.APPLE_RECOVERY_PRIVATE_KEY_BASE64;
    if (encoded) {
        const kid = process.env.APPLE_RECOVERY_KEY_ID;
        const team = process.env.APPLE_RECOVERY_TEAM_ID;
        if (!/^[A-Z0-9]{10}$/.test(kid || '') || !/^[A-Z0-9]{10}$/.test(team || '')) throw new ServiceUnavailableException('Подпись Apple пока не настроена');
        try {
            const key = createPrivateKey(Buffer.from(encoded, 'base64'));
            if (key.asymmetricKeyType !== 'ec' || key.asymmetricKeyDetails?.namedCurve !== 'prime256v1') throw new Error('Invalid key');
            const now = Math.floor(Date.now() / 1000);
            const header = Buffer.from(JSON.stringify({alg:'ES256',kid})).toString('base64url');
            const payload = Buffer.from(JSON.stringify({iss:team,iat:now,exp:now+86400,aud:'https://appleid.apple.com',sub:client})).toString('base64url');
            const data = header + '.' + payload;
            return data + '.' + sign('sha256', Buffer.from(data), {key,dsaEncoding:'ieee-p1363'}).toString('base64url');
        } catch { throw new ServiceUnavailableException('Подпись Apple временно недоступна'); }
    }
    const legacy = process.env.APPLE_RECOVERY_CLIENT_SECRET;
    try {
        const claims = JSON.parse(Buffer.from(legacy.split('.')[1], 'base64url').toString());
        if (!Number.isFinite(claims.exp) || claims.exp <= Date.now()/1000 + 60 || claims.sub !== client || claims.aud !== 'https://appleid.apple.com') throw new Error('Expired secret');
        return legacy;
    } catch { throw new ServiceUnavailableException('Подпись Apple пока не настроена или устарела'); }
}

export function recoveryProviderAvailability() {
    const result = {GOOGLE:false,APPLE:false};
    for (const provider of ['GOOGLE','APPLE']) {
        try { browserProvider(provider); result[provider] = true; } catch { /* Public readiness exposes no credentials. */ }
    }
    return result;
}

export function browserProvider(provider:string) {
    const config=providerConfig(provider);
    const client=config.audiences[0];
    const apple=provider==='APPLE';
    const redirect=process.env[(apple?'APPLE':'GOOGLE')+'_RECOVERY_OAUTH_CALLBACK'] || process.env.RECOVERY_OAUTH_CALLBACK;
    const secret=apple?appleClientSecret(client):process.env.GOOGLE_RECOVERY_CLIENT_SECRET;
    try { const url=new URL(redirect); if(url.protocol!=='https:'||url.hash||url.username||url.password||!secret)throw new Error('Invalid callback'); }
    catch { throw new ServiceUnavailableException('Подключение провайдера пока не настроено'); }
    if (apple && (process.env.RECOVERY_TOKEN_ENCRYPTION_KEY || process.env.JWT_SECRET || '').length < 32) throw new ServiceUnavailableException('Защита привязанных аккаунтов пока не настроена');
    return {client,redirect,secret,authorize:apple?'https://appleid.apple.com/auth/authorize':'https://accounts.google.com/o/oauth2/v2/auth',exchange:apple?'https://appleid.apple.com/auth/token':'https://oauth2.googleapis.com/token'};
}
