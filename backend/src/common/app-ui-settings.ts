import { BadRequestException } from '@nestjs/common';

export const APP_UI_KEY = 'appUi';
export const appBookingKeys = {
    CITY: 'cityBookingEnabled',
    INTERCITY: 'intercityBookingEnabled',
    DELIVERY_CITY: 'cityDeliveryEnabled',
    DELIVERY_INTERCITY: 'intercityDeliveryEnabled',
    DELIVERY_RF: 'intercityDeliveryEnabled',
    CARGO: 'cargoBookingEnabled',
    DRIVER_ROUTE: 'driverRoutePublishingEnabled',
} as const;
type BookingMode = keyof typeof appBookingKeys;
const bookingKeys = new Set<string>(Object.values(appBookingKeys));

const textLimits: Record<string, number> = {
    city: 24, intercity: 24, delivery: 24, profile: 24,
    deliveryCity: 24, deliveryIntercity: 24, passengerDeliveryIntercity: 24, cargo: 24,
    cityOrder: 48, publishRequest: 48, publishDelivery: 48, createOrder: 48,
    publishRoute: 48, myRoutes: 48, goOnline: 48, online: 48,
};

export function parseAppUiSettings(raw: string) {
    let data: unknown;
    try {
        data = JSON.parse(raw);
    } catch {
        throw new BadRequestException('Некорректный формат настроек приложения');
    }
    if (!data || typeof data !== 'object' || Array.isArray(data)) {
        throw new BadRequestException('Настройки приложения должны быть объектом');
    }
    const result: Record<string, string | number | boolean> = {};
    for (const [key, value] of Object.entries(data)) {
        if (key === 'addressMapZoom') {
            if (typeof value !== 'number' || !Number.isFinite(value) || value < 12 || value > 17) {
                throw new BadRequestException('Масштаб карты должен быть от 12 до 17');
            }
            result[key] = value;
        } else if (bookingKeys.has(key) && typeof value === 'boolean') {
            result[key] = value;
        } else if (Object.prototype.hasOwnProperty.call(textLimits, key) && typeof value === 'string' &&
            value.trim().length > 0 && value.trim().length <= textLimits[key] && !/[\r\n]/.test(value)) {
            result[key] = value.trim();
        } else {
            throw new BadRequestException(`Проверьте настройку «${key}»`);
        }
    }
    return result;
}

export function readAppUiSettings(raw?: string) {
    try {
        return raw ? parseAppUiSettings(raw) : {};
    } catch {
        return {};
    }
}

export function requireAppBookingEnabled(raw: string | undefined, mode: string) {
    const key = appBookingKeys[mode as BookingMode];
    if (key && readAppUiSettings(raw)[key] === false) {
        throw new BadRequestException(mode === 'DRIVER_ROUTE'
            ? 'Публикация маршрутов временно недоступна'
            : 'Создание новых заказов в этом режиме временно недоступно');
    }
}
