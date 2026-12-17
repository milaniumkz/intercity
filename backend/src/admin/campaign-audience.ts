import { BadRequestException } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { PrismaService } from '../prisma.service';

function strings(value: unknown, field: string): string[] {
    if (value == null) return [];
    if (!Array.isArray(value) || value.length > 100 ||
        value.some(item => typeof item !== 'string' || !item.trim() || item.length > 160)) {
        throw new BadRequestException('Проверьте список: ' + field);
    }
    return [...new Set(value)];
}

export function campaignTargeting(input: Record<string, unknown>) {
    const audience = String(input.audience ?? 'ALL').toUpperCase().replace(/^(DRIVER|PASSENGER)S$/, '$1');
    const cityIds = strings(input.cityIds, 'города');
    const regionKeys = strings(input.regionKeys, 'области');
    if (regionKeys.some(key => !/^[A-Z]{2}\|[^|]+$/.test(key))) {
        throw new BadRequestException('Проверьте области');
    }
    const driverStatus = String(input.driverStatus ?? 'ANY');
    const orderActivity = String(input.orderActivity ?? 'ANY');
    const days = input.days ?? 30;
    if (!['ALL', 'DRIVER', 'PASSENGER'].includes(audience) ||
        !['ANY', 'ONLINE', 'OFFLINE'].includes(driverStatus) ||
        !['ANY', 'RECENT', 'INACTIVE', 'NEVER'].includes(orderActivity) ||
        typeof days !== 'number' || !Number.isInteger(days) || days < 1 || days > 730 ||
        (driverStatus !== 'ANY' && audience !== 'DRIVER') ||
        (orderActivity !== 'ANY' && audience !== 'PASSENGER')) {
        throw new BadRequestException('Проверьте фильтры получателей');
    }
    return { audience, cityIds, regionKeys, driverStatus, orderActivity, days };
}

export function storedCampaignTarget(campaign: { audience: string; cityId: string | null; targeting: Prisma.JsonValue | null }) {
    const targeting = campaign.targeting;
    return campaignTargeting({
        ...(targeting && typeof targeting === 'object' && !Array.isArray(targeting) ? targeting : {}),
        audience: campaign.audience,
        ...(campaign.cityId ? { cityIds: [campaign.cityId] } : {}),
    });
}

export async function userCities(db: PrismaService) {
    const groups = await db.user.groupBy({
        by: ['cityId'],
        where: { cityId: { not: null }, role: { not: 'ADMIN' }, NOT: { phone: { startsWith: 'erased:' } } },
        _count: { _all: true },
    });
    const counts = new Map(groups.map(group => [group.cityId, group._count._all]));
    const cities = await db.city.findMany({
        where: { id: { in: groups.flatMap(group => group.cityId ? [group.cityId] : []) } },
        select: { id: true, name: true, region: true, countryCode: true },
        orderBy: [{ name: 'asc' }, { region: 'asc' }, { id: 'asc' }],
    });
    return cities.map(city => ({ ...city, users: counts.get(city.id) ?? 0 }));
}

export function campaignRecipients(target: ReturnType<typeof campaignTargeting>, now = new Date()) {
    const conditions = [Prisma.sql`u.role <> 'ADMIN' AND u."blockedAt" IS NULL AND u.phone NOT LIKE 'erased:%'`];
    const places: Prisma.Sql[] = [];
    if (target.cityIds.length) places.push(Prisma.sql`u."cityId" IN (${Prisma.join(target.cityIds)})`);
    if (target.regionKeys.length) places.push(Prisma.sql`(c."countryCode" || '|' || c.region) IN (${Prisma.join(target.regionKeys)})`);
    if (places.length) conditions.push(Prisma.sql`(${Prisma.join(places, ' OR ')})`);
    if (target.audience === 'PASSENGER') conditions.push(Prisma.sql`u.role = 'PASSENGER' AND driver.id IS NULL`);
    if (target.audience === 'DRIVER') conditions.push(Prisma.sql`driver.id IS NOT NULL`);
    if (target.driverStatus !== 'ANY') {
        const online = Prisma.sql`COALESCE(online."isOnline" AND
            COALESCE(online."lastLocationAt", online."updatedAt") >= ${new Date(now.getTime() - 300000)}, false)`;
        conditions.push(Prisma.sql`driver.status IN ('ACTIVE','APPROVED') AND ${target.driverStatus === 'ONLINE' ? online : Prisma.sql`NOT (${online})`}`);
    }
    if (target.orderActivity !== 'ANY') {
        const since = new Date(now.getTime() - target.days * 86400000);
        const recent = target.orderActivity !== 'NEVER';
        const hasOrders = Prisma.sql`(EXISTS (SELECT 1 FROM "Order" o WHERE o."passengerId" = u.id
            ${recent ? Prisma.sql`AND o."createdAt" >= ${since}` : Prisma.empty}) OR
            EXISTS (SELECT 1 FROM "IntercityRequest" r WHERE r."passengerId" = u.id
            ${recent ? Prisma.sql`AND r."createdAt" >= ${since}` : Prisma.empty}))`;
        conditions.push(target.orderActivity === 'RECENT' ? hasOrders : Prisma.sql`NOT ${hasOrders}`);
    }
    return Prisma.sql`FROM "User" u
        LEFT JOIN "City" c ON c.id = u."cityId"
        LEFT JOIN "DriverProfile" driver ON driver."userId" = u.id
        LEFT JOIN "DriverOnline" online ON online."driverId" = driver.id
        WHERE ${Prisma.join(conditions, ' AND ')}`;
}

export async function countCampaignRecipients(db: PrismaService, target: ReturnType<typeof campaignTargeting>) {
    const [count] = await db.$queryRaw<{ users: number; devices: number }[]>(Prisma.sql`
        SELECT count(*)::int AS users, count(DISTINCT NULLIF(BTRIM(u."pushToken"), ''))::int AS devices
        ${campaignRecipients(target)}`);
    return count;
}
