import { PASSENGER_MIN_PRICE_KZT_KEY, passengerMinPriceKzt } from './common/passenger-min-price';
import { Controller, Get, NotFoundException, OnModuleDestroy, OnModuleInit, Param, Req, Res } from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import type { Request, Response } from 'express';
import { referralInstallPage } from './referral-install';
import { PrismaService } from './prisma.service';
import { APP_UI_KEY, readAppUiSettings } from './common/app-ui-settings';
import { configureDriverActivity, DRIVER_ACTIVITY_ENABLED_KEY, driverActivityEnabled } from './common/driver-performance';

@ApiTags('app')
@Controller('app')
export class AppRuntimeController implements OnModuleInit, OnModuleDestroy {
    private activityRefresh?: ReturnType<typeof setInterval>;

    constructor(private prisma: PrismaService) { }

    async onModuleInit() {
        await this.refreshDriverActivity();
        this.activityRefresh = setInterval(() => void this.refreshDriverActivity(), 10_000);
        this.activityRefresh.unref();
    }

    onModuleDestroy() {
        clearInterval(this.activityRefresh);
    }

    private async refreshDriverActivity() {
        try {
            const setting = await this.prisma.appSettings.findUnique({ where: { key: DRIVER_ACTIVITY_ENABLED_KEY } });
            configureDriverActivity(setting?.value);
        } catch {
            // Keep the last confirmed setting during a temporary database outage.
        }
    }

    private storeUrl(value: string | undefined, host: string) {
        try { const url = new URL(value); return url.protocol === 'https:' && url.hostname === host ? url.toString() : null; }
        catch { return null; }
    }

    private testFlightUrl(value?: string) {
        const url = this.storeUrl(value, 'testflight.apple.com');
        return url && /^\/join\/[A-Za-z0-9]+\/?$/.test(new URL(url).pathname) ? url : null;
    }

    @Get('referral-install/:code')
    async referralInstall(@Param('code') raw: string, @Req() req: Request, @Res() res: Response) {
        if (!/^[A-Za-z0-9]{1,64}$/.test(raw)) throw new NotFoundException('Приглашение не найдено');
        const code = raw.toUpperCase();
        const settings = await this.getRuntimeSettings();
        const play = settings.googlePlayUrl && settings.androidInstallReferrerEnabled
            ? new URL(settings.googlePlayUrl) : null;
        play?.searchParams.set('referrer', new URLSearchParams({ ref: code }).toString());
        res.set('Cache-Control', 'no-store');
        if (play && /Android/i.test(req.get('user-agent') ?? '')) {
            return res.redirect(302, play.toString());
        }
        const iosUrl = settings.iosDeferredReferralEnabled && settings.iosDistributionMode === 'appstore'
            ? settings.appStoreUrl : null;
        return res.type('html').send(referralInstallPage(code, play?.toString() ?? null, iosUrl));
    }

    @Get('runtime-settings')
    @ApiOperation({ summary: 'Get public runtime settings for mobile apps' })
    async getRuntimeSettings() {
        const keys = [APP_UI_KEY, PASSENGER_MIN_PRICE_KZT_KEY, 'passengerMapHomeEnabled', 'appStoreUrl', 'googlePlayUrl', 'testFlightUrl', 'iosDistributionMode', 'driverTaxIntegrationPaused', 'androidInstallReferrerEnabled', 'iosDeferredReferralEnabled'];
        const settings = await this.prisma.appSettings.findMany({
            where: { key: { in: keys } },
        });
        const byKey = new Map(settings.map((item) => [item.key, item.value]));
        return {
            appUi: readAppUiSettings(byKey.get(APP_UI_KEY)),
            driverActivityEnabled: driverActivityEnabled(),
            passengerMinPriceKzt: passengerMinPriceKzt(byKey.get(PASSENGER_MIN_PRICE_KZT_KEY)),
            androidInstallReferrerEnabled: byKey.get('androidInstallReferrerEnabled') === 'true',
            iosDeferredReferralEnabled: byKey.get('iosDeferredReferralEnabled') === 'true',
            driverTaxIntegrationPaused: byKey.get('driverTaxIntegrationPaused') === 'true',
            iosDistributionMode: ['web','testflight','appstore'].includes(byKey.get('iosDistributionMode')) ? byKey.get('iosDistributionMode') : 'web',
            appStoreUrl: this.storeUrl(byKey.get('appStoreUrl'), 'apps.apple.com'),
            testFlightUrl: this.testFlightUrl(byKey.get('testFlightUrl')),
            googlePlayUrl: this.storeUrl(byKey.get('googlePlayUrl'), 'play.google.com'),
            passengerMapHomeEnabled: (byKey.get('passengerMapHomeEnabled') ?? 'true').toLowerCase() !== 'false',
        };
    }
}
