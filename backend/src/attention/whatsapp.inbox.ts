import { createHash, randomUUID } from 'crypto';
import { PrismaService } from '../prisma.service';
import { channelRequest } from './whatsapp.channel';

export const whatsappInboxCategory = 'whatsapp-message';
export const isDirectWhatsappChat = (id: unknown): id is string =>
    typeof id === 'string' && /^\d{5,20}@(c\.us|lid)$/.test(id);
const cursorKey = 'whatsapp.inbox.cursor';

export async function scanWhatsappInbox(db: PrismaService, request = channelRequest, now = Date.now()) {
    // Keep a small overlap for messages that WAHA indexes a few seconds late.
    const through = Math.floor(now / 1000);
    const stored = await db.appSettings.findUnique({ where: { key: cursorKey } });
    if (!stored) {
        const baseline = through + 1;
        const value = JSON.stringify({ baseline, through });
        await db.appSettings.upsert({ where: { key: cursorKey }, create: { key: cursorKey, value }, update: {} });
        return;
    }

    const previous = JSON.parse(stored.value);
    if (through <= previous.through) return;
    const since = Math.max(previous.baseline, previous.through - 15);
    const overview = await request('/api/default/chats/overview?limit=100');
    if (!Array.isArray(overview)) throw new Error('WhatsApp chat overview is unavailable');
    const chats = overview.filter(chat => isDirectWhatsappChat(chat?.id) &&
        typeof chat.lastMessage?.timestamp === 'number' && chat.lastMessage.timestamp >= since);
    // Query only recently active chats. The latest item may be our own reply.
    for (let offset = 0; offset < chats.length; offset += 5) {
        await Promise.all(chats.slice(offset, offset + 5).map(async ({ id: chatId }) => {
            const messages = await request('/api/default/chats/' + encodeURIComponent(chatId) +
                '/messages?limit=50&downloadMedia=false');
            if (!Array.isArray(messages)) throw new Error('WhatsApp chat history is unavailable');
            const alerts = messages.filter(message => message?.fromMe === false &&
                typeof message.timestamp === 'number' && message.timestamp >= since &&
                typeof message.id === 'string' && message.id.length > 0).map(message => {
                const id = randomUUID();
                const key = createHash('sha256').update(JSON.stringify([chatId, message.id])).digest('hex');
                return {
                    id, eventKey: whatsappInboxCategory + ':' + key, category: whatsappInboxCategory,
                    severity: 'INFO', title: 'Новое сообщение WhatsApp',
                    body: 'Откройте диалог, чтобы ответить.', permission: 'settings.manage',
                    adminRoute: '/whatsapp-dialogs?alert=' + id, technicalRoute: 'attention', sourceId: chatId,
                };
            });
            if (alerts.length) await db.adminAttention.createMany({ data: alerts, skipDuplicates: true });
        }));
    }
    await db.appSettings.updateMany({
        where: { key: cursorKey, value: stored.value },
        data: { value: JSON.stringify({ baseline: previous.baseline, through }) },
    });
}
