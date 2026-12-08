import { BadRequestException } from '@nestjs/common';

export const directPaymentMethods = ['KASPI_TRANSFER', 'HALYK_TRANSFER'] as const;
export const directPaymentSelect = { kaspiPhone: true, halykPhone: true, kaspiPayUrl: true } as const;
type Details = { kaspiPhone?: string | null; halykPhone?: string | null; kaspiPayUrl?: string | null };

export function transferPhone(value?: string) {
    const input = value?.trim();
    if (!input) return null;
    const digits = input.replace(/[+()\s-]/g, '');
    const normalized = digits.length === 10 ? '7' + digits : digits.replace(/^8(?=\d{10}$)/, '7');
    if (!/^7\d{10}$/.test(normalized)) throw new BadRequestException('Введите номер телефона в формате +7 XXX XXX XX XX');
    return '+' + normalized;
}

export function kaspiPayLink(value?: string) {
    if (!value?.trim()) return null;
    try {
        const url = new URL(value.trim());
        if (url.protocol === 'https:' && !url.username && !url.password && !url.port &&
            ['pay.kaspi.kz', 'kaspi.kz'].includes(url.hostname) && /^\/pay\/[A-Za-z0-9_-]+\/?$/.test(url.pathname)) {
            return url.href;
        }
    } catch (_) {}
    throw new BadRequestException('Введите ссылку оплаты Kaspi Pay вида https://pay.kaspi.kz/pay/…');
}

export function directPaymentFor(method: string, details?: Details | null) {
    if (method === 'KASPI_TRANSFER') return { bank: 'Kaspi', phone: details?.kaspiPhone ?? null, url: details?.kaspiPayUrl ?? null };
    if (method === 'HALYK_TRANSFER') return { bank: 'Halyk', phone: details?.halykPhone ?? null, url: null };
    return null;
}

export function directPaymentDriverFilter(method: string) {
    if (method === 'KASPI_TRANSFER') return { paymentDetails: { is: {
        OR: [{ kaspiPhone: { not: null } }, { kaspiPayUrl: { not: null } }],
    } } };
    if (method === 'HALYK_TRANSFER') return { paymentDetails: { is: { halykPhone: { not: null } } } };
    return {};
}

export function requireDriverDirectPayment(method: string, details?: Details | null) {
    const payment = directPaymentFor(method, details);
    if (payment && !payment.phone && !payment.url) throw new BadRequestException(`В профиле водителя нет реквизитов ${payment.bank}`);
}

export function unavailableDirectPaymentMethods(details?: Details | null) {
    return directPaymentMethods.filter(method => {
        const payment = directPaymentFor(method, details);
        return !payment?.phone && !payment?.url;
    });
}
