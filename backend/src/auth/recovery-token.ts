import { createCipheriv, createDecipheriv, createHash, randomBytes } from 'crypto';
import { ServiceUnavailableException } from '@nestjs/common';

function encryptionKey() {
    const key = process.env.RECOVERY_TOKEN_ENCRYPTION_KEY || process.env.JWT_SECRET || '';
    if (key.length < 32) throw new ServiceUnavailableException('Защита привязанных аккаунтов пока не настроена');
    return createHash('sha256').update('intercity-provider-token-v1\0' + key).digest();
}

export function sealProviderToken(token: string, clientId: string) {
    const iv = randomBytes(12);
    const cipher = createCipheriv('aes-256-gcm', encryptionKey(), iv);
    cipher.setAAD(Buffer.from('intercity:APPLE:recovery:v1'));
    const data = Buffer.concat([cipher.update(JSON.stringify({token, clientId})), cipher.final()]);
    return ['v1', iv.toString('base64url'), cipher.getAuthTag().toString('base64url'), data.toString('base64url')].join('.');
}

export function openProviderToken(sealed: string): {token: string; clientId: string} {
    const [version, iv, tag, data, extra] = sealed.split('.');
    if (version !== 'v1' || !iv || !tag || !data || extra) throw new Error('Invalid provider token envelope');
    const decipher = createDecipheriv('aes-256-gcm', encryptionKey(), Buffer.from(iv, 'base64url'));
    decipher.setAAD(Buffer.from('intercity:APPLE:recovery:v1'));
    decipher.setAuthTag(Buffer.from(tag, 'base64url'));
    const value = JSON.parse(Buffer.concat([decipher.update(Buffer.from(data, 'base64url')), decipher.final()]).toString());
    if (typeof value.token !== 'string' || !value.token || typeof value.clientId !== 'string' || !value.clientId) throw new Error('Invalid provider token');
    return value;
}

export async function queueProviderRevocation(tx: any, provider: string, tokenCiphertext?: string | null) {
    if (provider !== 'APPLE' || !tokenCiphertext) return;
    const id = createHash('sha256').update(provider + ':' + tokenCiphertext).digest('hex');
    await tx.recoveryRevocation.upsert({where: {id}, create: {id, provider, tokenCiphertext}, update: {}});
}

export async function lockProviderIdentity(tx: any, provider: string, subject: string) {
    await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtextextended(${provider + ':' + subject}, 0))`;
}

export async function queueUnlinkedProviderRevocation(tx: any, provider: string, subject?: string | null, token?: string | null) {
    if (provider !== 'APPLE' || !subject || !token) return;
    if (!await tx.recoveryIdentity.findFirst({where:{provider,subject},select:{userId:true}})) {
        await queueProviderRevocation(tx, provider, token);
    }
}
