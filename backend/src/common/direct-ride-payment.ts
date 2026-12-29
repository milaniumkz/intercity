import { BadRequestException } from '@nestjs/common';

const transferBanks = {
    KASPI_TRANSFER: { bank: 'Kaspi', phoneField: 'kaspiPhone', currency: 'KZT' },
    HALYK_TRANSFER: { bank: 'Halyk', phoneField: 'halykPhone', currency: 'KZT' },
    TBANK_TRANSFER: { bank: 'Т-Банк', phoneField: 'tbankPhone', currency: 'RUB' },
    SBER_TRANSFER: { bank: 'Сбер', phoneField: 'sberPhone', currency: 'RUB' },
    VTB_TRANSFER: { bank: 'ВТБ', phoneField: 'vtbPhone', currency: 'RUB' },
} as const;

type DirectMethod = keyof typeof transferBanks;
export const directPaymentMethods = Object.keys(transferBanks) as DirectMethod[];
export const directPaymentSelect = {
    kaspiPhone: true, halykPhone: true, kaspiPayUrl: true,
    tbankPhone: true, sberPhone: true, vtbPhone: true,
} as const;
type Details = Partial<Record<keyof typeof directPaymentSelect, string | null>>;

function transferBank(method: string) {
    return Object.prototype.hasOwnProperty.call(transferBanks, method)
        ? transferBanks[method as DirectMethod] : undefined;
}

export function requireDirectPaymentCurrency(method: string, currency: string) {
    const bank = transferBank(method);
    if (bank && bank.currency !== currency) {
        const currencyName = bank.currency === 'RUB' ? 'рублях' : 'тенге';
        throw new BadRequestException('Перевод через ' + bank.bank + ' доступен для заказов в ' + currencyName);
    }
}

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
    const bank = transferBank(method);
    if (!bank) return null;
    return {
        bank: bank.bank,
        phone: details?.[bank.phoneField] ?? null,
        url: method === 'KASPI_TRANSFER' ? details?.kaspiPayUrl ?? null : null,
    };
}
