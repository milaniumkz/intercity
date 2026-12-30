import { createHash, createSign } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { Injectable, Logger } from '@nestjs/common';
import { PrismaService } from '../prisma.service';

export type CampaignResult = "ACCEPTED" | "REJECTED" | "UNKNOWN" | "SKIPPED";
type PushPayload = {
    title: string;
    body: string;
    data?: Record<string, string | number | boolean | null | undefined>;
};

// Repeated delivery of the same event replaces the existing web notification quietly.
export function webNotificationTag(payload: PushPayload): string | undefined {
    const entity = payload.data?.orderId || payload.data?.requestId || payload.data?.messageId;
    if (!entity) return undefined;
    if (payload.data?.type === 'driver_offer') return `driver-offer-${entity}`;
    return 'intercity-' + createHash('sha256').update(JSON.stringify([
        payload.data?.type, entity, payload.data?.status, payload.data?.messageId,
        payload.title, payload.body,
    ])).digest('hex').slice(0, 24);
}

@Injectable()
export class PushService {
    private readonly logger = new Logger(PushService.name);
    private readonly invalidTokens = new Set<string>();
    private accessToken: { value: string; expires: number } | null = null;
    constructor(private readonly prisma: PrismaService) { }

    async sendToUser(userId: string | null | undefined, payload: PushPayload): Promise<boolean> {
        if (!userId) return false;
        const user = await this.prisma.user.findUnique({
            where: { id: userId },
            select: { pushToken: true },
        });
        const token = (user?.pushToken ?? '').trim();
        if (!token) return false;
        return this.sendToToken(token, payload);
    }

    async sendOrderStatusToPassenger(orderId: string, status: string): Promise<boolean> {
        const order = await this.prisma.order.findUnique({
            where: { id: orderId },
            include: {
                passenger: { select: { id: true } },
                driver: {
                    include: {
                        user: { select: { name: true, phone: true } },
                    },
                },
            },
        });
        if (!order) return false;
        const message = this.orderStatusMessage(status, order.driver?.user?.name);
        if (!message) return false;
        return this.sendToUser(order.passengerId, {
            title: message.title,
            body: message.body,
            data: {
                type: 'order_status',
                orderId,
                status: status.toUpperCase(),
                route: `/order/searching/${orderId}`,
            },
        });
    }

    async sendIntercityStatusToPassenger(requestId: string, status: string): Promise<boolean> {
        const request = await this.prisma.intercityRequest.findUnique({where:{id:requestId}});
        if (!request) return false;
        const message = request.requestType === 'INTERCITY' && status === 'DRIVER_ASSIGNED' ? {title:'Заказ подтверждён',body:'Ваше место забронировано. Водитель собирает пассажиров; о выезде к вам сообщим отдельно.'} : status === 'DRIVER_EN_ROUTE' ? {title:'Водитель выехал к вам',body:'Водитель направляется к вашей точке подачи.'} : this.orderStatusMessage(status);
        if (!message) return false;
        return this.sendToUser(request.passengerId, {...message, data:{type:'order_status',orderId:requestId,status:status.toUpperCase(),isIntercity:true,route:`/intercity/request/${requestId}`}});
    }

    private orderStatusMessage(status: string, driverName?: string | null): { title: string; body: string } | null {
        const name = (driverName ?? '').trim() || 'Водитель';
        switch (status.toUpperCase()) {
            case 'DRIVER_QUEUED':
                return { title: 'Водитель принял заказ', body: 'Водитель завершает текущую поездку и затем выедет к вам.' };
            case 'DRIVER_ASSIGNED':
            case 'DRIVER_EN_ROUTE':
                return {
                    title: 'Водитель назначен',
                    body: `${name} принял заказ и едет к вам.`,
                };
            case 'DRIVER_ARRIVED':
                return {
                    title: 'Водитель прибыл',
                    body: `${name} уже на месте подачи.`,
                };
            case 'IN_PROGRESS':
                return {
                    title: 'Поездка началась',
                    body: 'Хорошей поездки. Статус заказа обновлён.',
                };
            case 'COMPLETED':
                return {
                    title: 'Поездка завершена',
                    body: 'Спасибо за поездку. Оцените водителя.',
                };
            case 'CANCELLED':
                return {
                    title: 'Заказ отменён',
                    body: 'Заказ был отменён.',
                };
            default:
                return null;
        }
    }

    async sendToToken(token: string, payload: PushPayload): Promise<boolean> {
        return (await this.transmit(token,payload)) === 'ACCEPTED';
    }

    async sendCampaignOnce(token:string, title:string, body:string, remainingMs:()=>Promise<number>) {
        return this.transmit(token, {title,body,data:{type:'campaign'}}, remainingMs);
    }

    private async transmit(token:string, payload:PushPayload, remainingMs?:()=>Promise<number>): Promise<CampaignResult> {
        if (this.invalidTokens.has(token)) return 'REJECTED';
        try {
            const inline = process.env.FIREBASE_SERVICE_ACCOUNT_JSON;
            const path = process.env.GOOGLE_APPLICATION_CREDENTIALS;
            if (!inline && !path) {
                this.logger.warn('Push unavailable: Firebase service account is not configured');
                return 'SKIPPED';
            }
            const credentials = JSON.parse(inline || readFileSync(path!, 'utf8'));
            if (!credentials.project_id || !credentials.client_email || !credentials.private_key) {
                throw new Error('Invalid Firebase service account configuration');
            }
            if (!this.accessToken || this.accessToken.expires <= Date.now()) {
                const now = Math.floor(Date.now() / 1000);
                const encode = (value: unknown) => Buffer.from(JSON.stringify(value)).toString('base64url');
                const unsigned = `${encode({ alg: 'RS256', typ: 'JWT' })}.${encode({
                    iss: credentials.client_email,
                    scope: 'https://www.googleapis.com/auth/firebase.messaging',
                    aud: 'https://oauth2.googleapis.com/token', iat: now, exp: now + 3600,
                })}`;
                const signature = createSign('RSA-SHA256').update(unsigned).sign(credentials.private_key, 'base64url');
                const auth = await fetch('https://oauth2.googleapis.com/token', {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
                    body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion: `${unsigned}.${signature}` }),
                    signal: AbortSignal.timeout(10000),
                });
                if (!auth.ok) throw new Error(`Firebase authorization HTTP ${auth.status}`);
                const result = await auth.json() as { access_token: string; expires_in: number };
                if (!result.access_token) throw new Error('Firebase authorization returned no token');
                this.accessToken = { value: result.access_token, expires: Date.now() + (result.expires_in - 60) * 1000 };
            }
            const offer = payload.data?.type === 'driver_offer';
            const tripStatus = ['order_status', 'passenger_leaving'].includes(String(payload.data?.type ?? ''));
            const sound = offer ? 'intercity_order' : tripStatus ? 'intercity_status' : 'default';
            const channelId = offer ? 'intercity_driver_offers_v2'
                : tripStatus ? 'intercity_trip_status_v1' : 'intercity_default_channel';
            const expiresAt = Date.parse(String(payload.data?.expiresAt ?? ''));
            const ttl = offer && Number.isFinite(expiresAt)
                ? Math.max(0, Math.min(120, Math.floor((expiresAt - Date.now()) / 1000)))
                : offer ? 30 : 3600;
            if (offer && ttl === 0) return 'SKIPPED';
            // Zero TTL means no offline storage. An HTTP timeout after dispatch is still UNKNOWN.
            const timeout=remainingMs?Math.min(10000,await remainingMs()):10000;
            if(!Number.isSafeInteger(timeout)||timeout<=0)return 'SKIPPED';
            const response = await fetch(`https://fcm.googleapis.com/v1/projects/${encodeURIComponent(credentials.project_id)}/messages:send`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${this.accessToken.value}` },
                body: JSON.stringify({ message: {
                    token,
                    notification: { title: payload.title, body: payload.body },
                    data: this.stringifyData(payload.data ?? {}),
                    android: { priority: 'high', ttl: remainingMs ? '0s' : `${ttl}s`, notification: { channel_id: channelId, sound } },
                    apns: { ...(remainingMs ? {headers:{'apns-expiration':'0'}} : {}), payload: { aps: { sound: sound === 'default' ? sound : sound + '.wav', ...(offer ? { 'interruption-level': 'time-sensitive' } : {}) } } },
                    webpush: { headers: { Urgency: 'high', TTL: remainingMs ? '0' : String(ttl) }, notification: { tag: webNotificationTag(payload), renotify: false, requireInteraction: offer } },
                } }),
                signal: AbortSignal.timeout(timeout),
                ...(remainingMs ? {redirect:'error' as const} : {}),
            });
            if (remainingMs && response.ok) {
                // A valid provider acknowledgement is evidence of acceptance only.
                const {name}=await response.json() as {name?:string};
                const prefix='projects/'+credentials.project_id+'/messages/';
                return typeof name==='string'&&name.startsWith(prefix)&&/^[^/\s]+$/.test(name.slice(prefix.length))
                    ? 'ACCEPTED':'UNKNOWN';
            }
            if (!response.ok) {
                if (response.status === 401) this.accessToken = null;
                let code = 'UNKNOWN';
                try {
                    const error = (await response.json() as any)?.error;
                    const detail = error?.details?.find((d: any) => d['@type'] === 'type.googleapis.com/google.firebase.fcm.v1.FcmError');
                    const candidate = detail?.errorCode;
                    if (typeof candidate === 'string' && /^[A-Z_]{1,60}$/.test(candidate)) code = candidate;
                } catch (_) { /* A provider may return a non-JSON error. */ }
                if (code === 'UNREGISTERED' || code === 'SENDER_ID_MISMATCH') {
                    if (this.invalidTokens.size >= 2000) this.invalidTokens.clear();
                    this.invalidTokens.add(token);
                    if (remainingMs) return 'REJECTED';
                    const cleared = await this.prisma.user.updateMany({where: {pushToken: token}, data: {pushToken: null}});
                    this.logger.warn(`Invalid Firebase token removed from ${cleared.count} account(s): ${code}`);
                }
                this.logger.warn(`Firebase push failed: HTTP ${response.status} (${code})`);
            }
            return response.ok ? 'ACCEPTED' : response.status >= 500 || response.status === 408 ? 'UNKNOWN' : 'REJECTED';
        } catch (_) {
            this.logger.warn('Firebase push failed: check service account and network configuration');
            return 'UNKNOWN';
        }
    }

    private stringifyData(data: Record<string, string | number | boolean | null | undefined>) {
        return Object.fromEntries(
            Object.entries(data)
                .filter(([, value]) => value !== null && value !== undefined)
                .map(([key, value]) => [key, String(value)]),
        );
    }
}
