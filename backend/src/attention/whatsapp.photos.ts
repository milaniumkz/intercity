import { BadRequestException, NotFoundException, ServiceUnavailableException } from '@nestjs/common';
import { channelRequest } from './whatsapp.channel';

export const whatsappUploadLimit = 5 * 1024 * 1024;
const downloadLimit = 12 * 1024 * 1024;

export function photoFormat(bytes: Buffer) {
    if (bytes.length >= 3 && bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255)
        return { mimetype: 'image/jpeg', filename: 'photo.jpg' };
    if (bytes.length >= 8 && bytes.subarray(0, 8).equals(Buffer.from([137,80,78,71,13,10,26,10])))
        return { mimetype: 'image/png', filename: 'photo.png' };
    if (bytes.length >= 12 && bytes.toString('ascii', 0, 4) === 'RIFF' && bytes.toString('ascii', 8, 12) === 'WEBP')
        return { mimetype: 'image/webp', filename: 'photo.webp' };
    return null;
}

export function isWhatsappPhoto(message: any) {
    return message?.hasMedia !== false && (message?.type === 'image' || message?._data?.type === 'image' ||
        /^image\/(jpeg|png|webp)$/i.test(message?.media?.mimetype ?? message?._data?.mimetype ?? ''));
}

export async function whatsappPhoto(chat: string, messageId: string) {
    if (!/^[^/\\\s?#]{1,250}$/.test(messageId)) throw new BadRequestException('Некорректное сообщение');
    const message = await channelRequest('/api/default/chats/' + encodeURIComponent(chat) + '/messages/' +
        encodeURIComponent(messageId) + '?downloadMedia=true', undefined, 15000);
    if (message?.id !== messageId || (message.fromMe ? message.to : message.from) !== chat ||
        !isWhatsappPhoto(message) || typeof message.media?.url !== 'string') {
        throw new NotFoundException('Фото недоступно в этом диалоге');
    }
    // Use only the file name from WAHA. Never follow the host, redirects or URL query.
    let name: string;
    try {
        const url = new URL(message.media.url, 'http://whatsapp:3000');
        if (!url.pathname.startsWith('/api/files/')) throw new Error();
        name = decodeURIComponent(url.pathname.slice('/api/files/'.length));
        if (!/^[A-Za-z0-9_@.-]{1,255}$/.test(name) || name === '.' || name === '..') throw new Error();
    } catch {
        throw new NotFoundException('Фото недоступно');
    }
    try {
        const key = process.env.WHATSAPP_CHANNEL_KEY;
        if (!key) throw new Error();
        const response = await fetch('http://whatsapp:3000/api/files/' + encodeURIComponent(name), {
            headers: { 'X-Api-Key': key }, redirect: 'error', signal: AbortSignal.timeout(15000),
        });
        if (!response.ok || !response.body || Number(response.headers.get('content-length')) > downloadLimit) {
            await response.body?.cancel();
            throw new Error();
        }
        const reader = response.body.getReader();
        const chunks: Uint8Array[] = [];
        let size = 0;
        while (true) {
            const { done, value } = await reader.read();
            if (done) break;
            size += value.length;
            if (size > downloadLimit) {
                await reader.cancel();
                throw new Error();
            }
            chunks.push(value);
        }
        const bytes = Buffer.concat(chunks, size);
        const format = photoFormat(bytes);
        if (!format) throw new Error();
        return { bytes, format };
    } catch {
        throw new ServiceUnavailableException('Не удалось загрузить фото из WhatsApp');
    }
}
