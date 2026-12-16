export const DRIVER_ACTIVITY_RULES = {
    initialScore: 100, rejectPenalty: 3, acceptReward: 3, blockHours: 12, restoredScore: 30,
    greenFrom: 70, yellowFrom: 30,
};

export const DRIVER_ACTIVITY_ENABLED_KEY = 'driverActivityEnabled';
let configuredActivity: boolean | undefined;

export function configureDriverActivity(value?: string) {
    configuredActivity = value == null ? undefined : value === 'true';
}

export function driverActivityEnabled() {
    return configuredActivity ?? process.env.DRIVER_ACTIVITY_ENABLED === 'true';
}

export function driverPriority(driver: any, now = new Date()) {
    const start = driver.serviceStats?.serviceStartAt ? new Date(driver.serviceStats.serviceStartAt).getTime() : NaN;
    const startDate = new Date(start);
    let months = Number.isFinite(start) ? Math.max(0,
        (now.getUTCFullYear() - startDate.getUTCFullYear()) * 12 + now.getUTCMonth() - startDate.getUTCMonth()) : 0;
    if (months > 0) {
        const anniversary = new Date(start);
        anniversary.setUTCDate(1);
        anniversary.setUTCMonth(startDate.getUTCMonth() + months);
        const lastDay = new Date(Date.UTC(anniversary.getUTCFullYear(), anniversary.getUTCMonth() + 1, 0)).getUTCDate();
        anniversary.setUTCDate(Math.min(startDate.getUTCDate(), lastDay));
        if (anniversary > now) months--;
    }
    const items = [
        { key: 'checkers', label: 'Шашка', points: driver.priorityFlags?.hasCheckers ? 5 : 0,
            rule: 'Подтверждённая шашка на автомобиле: +5 баллов.' },
        { key: 'branding', label: 'Обклейка', points: driver.priorityFlags?.hasBranding ? 10 : 0,
            rule: 'Подтверждённая фирменная обклейка: +10 баллов.' },
        { key: 'rating', label: 'Рейтинг выше 4,9', points: driver.rating?.ratingCount > 0 && driver.rating?.ratingAvg > 4.9 ? 10 : 0,
            rule: 'При наличии оценок рейтинг строго выше 4,9: +10 баллов. При снижении до 4,9 или ниже этот бонус перестаёт действовать.' },
        { key: 'service', label: 'Стаж в сервисе', points: months * 2,
            rule: 'Каждый полный месяц с даты подключения: +2 балла. Дата подключения устанавливается при одобрении профиля.' },
        { key: 'fuel', label: 'Партнёрская заправка',
            points: driver.fuelBonus?.bonusActiveUntil && new Date(driver.fuelBonus.bonusActiveUntil) > now ? 2 : 0,
            rule: 'Подтверждённая партнёрская заправка: +2 балла на 24 часа. Баллы не накапливаются.' },
    ];
    return { total: items.reduce((sum, item) => sum + item.points, 0), items };
}

export function driverPerformance(driver: any, now = new Date()) {
    const enabled = driverActivityEnabled();
    const stats = enabled ? driver.serviceStats : null;
    let score = stats?.activityScore ?? DRIVER_ACTIVITY_RULES.initialScore;
    let blockedUntil = stats?.activityBlockedUntil ? new Date(stats.activityBlockedUntil) : null;
    if (score <= 0 && blockedUntil && blockedUntil <= now) {
        score = DRIVER_ACTIVITY_RULES.restoredScore;
        blockedUntil = null;
    }
    const blocked = score <= 0 || Boolean(blockedUntil && blockedUntil > now);
    const level = blocked ? 'blocked' : score >= DRIVER_ACTIVITY_RULES.greenFrom ? 'green' :
        score >= DRIVER_ACTIVITY_RULES.yellowFrom ? 'yellow' : 'red';
    return {
        activity: { enabled, score, blocked, blockedUntil, level, rules: DRIVER_ACTIVITY_RULES },
        rating: { average: driver.rating?.ratingCount > 0 ? driver.rating.ratingAvg : null, count: driver.rating?.ratingCount ?? 0 },
        priority: driverPriority(driver, now),
    };
}
