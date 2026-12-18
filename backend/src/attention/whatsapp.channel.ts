import { BadRequestException, ConflictException, Logger, ServiceUnavailableException } from '@nestjs/common';
import { randomUUID } from 'crypto';
import { PrismaService } from '../prisma.service';

const host = 'http://whatsapp:3000';
const logger = new Logger('WhatsAppChannel');
export async function channelRequest(path: string, body?: object, timeoutMs = 8000) {
    const key = process.env.WHATSAPP_CHANNEL_KEY;
    if (!key) throw new ServiceUnavailableException('Канал WhatsApp ещё не настроен');
    const endpoint = path.split('?')[0];
    const safeOperation = endpoint === '/api/default/chats/overview' ? 'chat overview' : 'channel operation';
    try {
        const response = await fetch(host + path, {
            method: body ? 'POST' : 'GET',
            headers: {'X-Api-Key':key,'Content-Type':'application/json','Accept':'application/json'},
            body: body ? JSON.stringify(body) : undefined,
            signal: AbortSignal.timeout(timeoutMs),
        });
        if (!response.ok) {
            if (endpoint === '/api/contacts/check-exists' || endpoint === '/api/sendText' ||
                endpoint === '/api/default/chats/overview') {
                logger.warn(`WhatsApp ${endpoint} returned HTTP ${response.status}`);
            }
            throw new ServiceUnavailableException('Канал WhatsApp временно недоступен');
        }
        const content = await response.text();
        return content.trim() ? JSON.parse(content) : null;
    } catch (error) {
        if (error instanceof ServiceUnavailableException) throw error;
        const timeout = error instanceof Error && error.name === 'TimeoutError';
        logger.warn(`WhatsApp ${safeOperation} failed: ${timeout ? 'timeout' : 'transport or response'}`);
        throw new ServiceUnavailableException(timeout
            ? 'WhatsApp не ответил вовремя. Повторите запрос немного позже.'
            : 'Не удалось связаться с WhatsApp. Повторите запрос немного позже.');
    }
}

export async function channelState() {
    const sessions = await channelRequest('/api/sessions?all=true');
    if (!Array.isArray(sessions)) throw new ServiceUnavailableException('Не удалось проверить канал');
    return sessions.find(s => s.name === 'default')?.status || 'STOPPED';
}

export async function requireWorkingWhatsapp() {
    const state = await channelState();
    if (state === 'WORKING') return;
    if (state === 'STARTING') {
        throw new ConflictException('WhatsApp восстанавливает соединение. Повторите через несколько секунд.');
    }
    if (state === 'FAILED') {
        throw new ConflictException('Соединение WhatsApp потеряно. Откройте «Канал WhatsApp» и нажмите «Восстановить соединение».');
    }
    if (state === 'SCAN_QR_CODE' || state === 'STOPPED') {
        throw new ConflictException('WhatsApp требует подключения. Откройте «Канал WhatsApp».');
    }
    throw new ServiceUnavailableException('Не удалось подтвердить состояние канала WhatsApp. Попробуйте немного позже.');
}

async function whatsappBrowserResponds() {
    try {
        const chats = await channelRequest('/api/default/chats/overview?limit=1', undefined, 8000);
        return Array.isArray(chats);
    } catch {
        return false;
    }
}

export const whatsappHeartbeatKey = 'whatsapp.channel.heartbeat';
const heartbeatAttemptKey = 'whatsapp.channel.heartbeat-attempt';

export async function heartbeatWhatsapp(db: PrismaService, now = Date.now()) {
    if (!process.env.WHATSAPP_CHANNEL_KEY || await channelState().catch(() => null) !== 'WORKING') return;

    const claimed = await db.$transaction(async tx => {
        await tx.$executeRaw`SELECT pg_advisory_xact_lock(17031688)`;
        const last = await tx.appSettings.findUnique({ where: { key: heartbeatAttemptKey } });
        if (last && now - Number(last.value) < 55000) return false;
        const value = String(now);
        await tx.appSettings.upsert({ where: { key: heartbeatAttemptKey },
            create: { key: heartbeatAttemptKey, value }, update: { value } });
        return true;
    });
    if (!claimed) return;

    const previous = await db.appSettings.findUnique({ where: { key: whatsappHeartbeatKey } });
    let confirmedAt: string | null = null;
    let version: string | null = null;
    try {
        const previousStatus = JSON.parse(previous?.value ?? '{}');
        confirmedAt = previousStatus.confirmedAt ?? null;
        version = previousStatus.version ?? null;
    } catch { /* Readable status is restored on the next check. */ }
    let success = false;
    try {
        await channelRequest('/api/default/presence', { presence: 'online' }, 6000);
        // Brief presence avoids keeping the paired phone permanently marked as active.
        await channelRequest('/api/default/presence', { presence: 'offline' }, 6000);
        confirmedAt = new Date().toISOString();
        success = true;
        const info = await channelRequest('/api/version', undefined, 4000).catch(() => null);
        if (typeof info?.version === 'string' && /^\d+(?:\.\d+){1,3}$/.test(info.version)) {
            version = info.version;
        }
    } catch {
        logger.warn('WhatsApp presence heartbeat did not complete');
    }
    const value = JSON.stringify({ checkedAt: new Date(now).toISOString(), confirmedAt, success, version });
    await db.appSettings.upsert({ where: { key: whatsappHeartbeatKey },
        create: { key: whatsappHeartbeatKey, value }, update: { value } });
}

export async function monitorWhatsapp(db: PrismaService) {
    if (!process.env.WHATSAPP_CHANNEL_KEY) return;
    const reportedState = await channelState().catch(() => 'UNREACHABLE');
    const stalled = reportedState === 'WORKING' && !await whatsappBrowserResponds();
    const { restart, state } = await db.$transaction(async tx => {
        await tx.$executeRaw`SELECT pg_advisory_xact_lock(17031687)`;
        const now = Date.now();
        const stallKey = 'whatsapp.channel.stalled-since';
        const stall = await tx.appSettings.findUnique({ where: { key: stallKey } });
        const since = Number(stall?.value) || 0;
        if ((stalled && !since) || (!stalled && since)) {
            const value = stalled ? String(now) : '0';
            await tx.appSettings.upsert({ where: { key: stallKey }, create: { key: stallKey, value }, update: { value } });
        }
        const state = stalled && since > 0 && now - since >= 90000 ? 'DEGRADED' : reportedState;
        const previous = await tx.appSettings.findUnique({where:{key:'whatsapp.channel.state'}});
        const wasOnline = previous?.value === 'WORKING';
        const recoveryKey = 'whatsapp.channel.recovery-armed';
        const marker = await tx.appSettings.findUnique({ where: { key: recoveryKey } });
        const restartKey = 'whatsapp.channel.restart-at';
        const needsRestart = state === 'FAILED' || state === 'DEGRADED';
        const lastRestart = needsRestart
            ? await tx.appSettings.findUnique({ where: { key: restartKey } })
            : null;
        const wasPaired = marker ? marker.value === 'true' : wasOnline || !!lastRestart;
        let armed = wasPaired;
        let restartFailedSession = false;
        if (state === 'WORKING' && !stalled) armed = true;
        if (state === 'STOPPED' || state === 'SCAN_QR_CODE') armed = false;
        if (needsRestart && armed) {
            if (now - (Number(lastRestart?.value) || 0) >= 5 * 60 * 1000) {
                const value = String(now);
                await tx.appSettings.upsert({where:{key:restartKey},create:{key:restartKey,value},update:{value}});
                restartFailedSession = true;
            }
        }
        if (!marker || String(armed) !== marker.value) {
            const value = String(armed);
            await tx.appSettings.upsert({
                where: { key: recoveryKey },
                create: { key: recoveryKey, value },
                update: { value },
            });
        }
        if (state === 'WORKING' && !stalled) {
            await tx.adminAttention.updateMany({where:{category:'whatsapp-channel',resolvedAt:null},data:{resolvedAt:new Date()}});
        } else if ((wasOnline && state !== 'WORKING') || (state === 'SCAN_QR_CODE' && previous?.value !== state) ||
            (state === 'FAILED' && previous?.value === 'UNREACHABLE')) {
            const needsQr = state === 'SCAN_QR_CODE' || state === 'STOPPED';
            await tx.adminAttention.create({data:{eventKey:'whatsapp:'+randomUUID(),category:'whatsapp-channel',severity:'WARNING',
                title:needsQr?'WhatsApp требует подключения':'Канал WhatsApp недоступен',
                body:needsQr?'Откройте канал в админке и проверьте, нужен ли новый QR-код.':'Проверьте состояние серверного канала.',
                permission:'settings.manage',adminRoute:'/whatsapp',technicalRoute:'attention?category=whatsapp-channel',sourceId:'default'}});
        }
        if (previous?.value !== state) await tx.appSettings.upsert({where:{key:'whatsapp.channel.state'},create:{key:'whatsapp.channel.state',value:state},update:{value:state}});
        return { restart: restartFailedSession, state };
    });
    if (restart) {
        try {
            const current = await channelState();
            if (current === 'FAILED' || (state === 'DEGRADED' && current === 'WORKING' && !await whatsappBrowserResponds())) {
                await channelRequest('/api/sessions/default/restart', {}, 25000);
            }
        } catch {
            logger.warn('Could not restart the failed WhatsApp session');
        }
    }
    return state;
}

export async function sendRecoveryCode(db: PrismaService, digits: string, code: string, attemptId: string, test = false, expectedChat?: string) {
    let stage = 'contact';
    try {
        const recipient = await channelRequest('/api/contacts/check-exists?session=default&phone=' + encodeURIComponent(digits));
        if (test && recipient?.numberExists === false) {
            throw new BadRequestException('Этот номер не зарегистрирован в WhatsApp. Введите номер телефона с WhatsApp.');
        }
        if (recipient?.numberExists !== true || typeof recipient.chatId !== 'string' ||
            !/^\d+@(c\.us|lid|s\.whatsapp\.net)$/.test(recipient.chatId)) {
            throw new ServiceUnavailableException('WhatsApp не подтвердил адрес получателя');
        }

        let chatId = recipient.chatId;
        if (!chatId.endsWith('@lid')) {
            // WEBJS can return a phone-based address from check-exists even
            // when sending requires the recipient's WhatsApp LID.
            const number = chatId.split('@')[0];
            const mapping = await channelRequest('/api/default/lids/pn/' + number, undefined, 4000)
                .catch(() => null);
            if (typeof mapping?.lid === 'string' && /^\d+@lid$/.test(mapping.lid)) {
                chatId = mapping.lid;
            }
        }

        if (expectedChat) {
            const matches = expectedChat.endsWith('@lid')
                ? chatId === expectedChat
                : expectedChat === digits + '@c.us' &&
                    (chatId.endsWith('@lid') || chatId.split('@')[0] === digits);
            if (!matches) throw new BadRequestException('WhatsApp не подтвердил, что номер аккаунта принадлежит этому диалогу');
        }
        stage = 'send';
        const result = await channelRequest('/api/sendText', {
            session: 'default',
            chatId,
            text: (test ? 'Тестовый код InterCity: ' : 'Код восстановления InterCity: ') +
                code + '. Никому его не сообщайте.',
        }, 15000);
        if (!result?.id || result.ack === -1) {
            throw new ServiceUnavailableException('WhatsApp не подтвердил отправку');
        }
    } catch (error) {
        if (error instanceof BadRequestException) throw error;
        logger.warn(`WhatsApp code delivery failed at ${stage} (${error instanceof Error ? error.name : 'unknown'})`);
        await db.adminAttention.upsert({where:{eventKey:'whatsapp-send:'+attemptId},update:{},create:{
            eventKey:'whatsapp-send:'+attemptId,category:'whatsapp-send',severity:'WARNING',sourceId:attemptId,
            title:'Не отправлен код восстановления',body:'WhatsApp не подтвердил отправку кода. Проверьте канал в админке.',
            permission:'settings.manage',adminRoute:'/whatsapp',technicalRoute:'attention?category=whatsapp-send'}});
        throw new ServiceUnavailableException(test
            ? (stage === 'contact' ? 'WhatsApp не подтвердил номер получателя. Проверьте номер и состояние канала.' : 'WhatsApp не подтвердил отправку тестового кода. Повторите через 30 секунд.')
            : 'Не удалось отправить код в WhatsApp. Попробуйте позже или обратитесь к администратору');
    }
}
