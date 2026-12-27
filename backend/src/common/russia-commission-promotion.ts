export const RUSSIA_COMMISSION_PROMOTION_KEY = 'russiaZeroCommissionPromotionRub';

export function russiaCommissionPromotionAt(raw: string | null | undefined, currency: string, at = new Date()) {
    if (currency !== 'RUB' || !raw) return false;
    try {
        const value = JSON.parse(raw);
        const start = Date.parse(value.startsAt), end = Date.parse(value.endsAt);
        return Number.isFinite(start) && Number.isFinite(end) && start <= at.getTime() && at.getTime() < end;
    } catch { return false; }
}

// Currency is assigned by the departure country, including cross-border trips.
export async function russiaCommissionPromotionActive(db: any, currency: string, at = new Date()) {
    if (currency !== 'RUB') return false;
    const setting = await db.appSettings.findUnique({ where: { key: RUSSIA_COMMISSION_PROMOTION_KEY } });
    return russiaCommissionPromotionAt(setting?.value, currency, at);
}
