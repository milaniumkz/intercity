import { paymentModes, requireOnlineCards } from '../common/payment-modes';
import { normalizeDriverFio } from '../common/driver-fio';
import { driverTaxIntegrationPaused } from '../tax/driver-tax-mode';
import { lockedBonusField, withdrawableMoney } from '../common/currency';
import { walletCurrency, moneyField, bonusField } from '../common/currency';
import {
    Injectable,
    NotFoundException,
    BadRequestException,
    ServiceUnavailableException,
} from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { TopupRequestDto, PayoutRequestDto } from './dto/wallet.dto';
import { TaxService } from '../tax/tax.service';
import { lockIncomeAccounting } from '../tax/tax-ledger';
import { isIndividual } from '../tax/tax-profile-policy';
import { confirmedPayment, Kassa24Gateway } from '../payments/kassa24-gateway';

@Injectable()
export class WalletService {
    private readonly kassa24BaseUrl =
        process.env.KASSA24_API_URL ||
        'https://ecommerce.pult24.kz';
    private readonly kassa24Login =
        process.env.KASSA24_LOGIN ||
        process.env.KASSA24_MERCHANT_ID ||
        '';
    private readonly kassa24Password = process.env.KASSA24_PASSWORD || '';
    private readonly kassa24Demo =
        (process.env.KASSA24_DEMO || 'false').toLowerCase() === 'true';
    private payoutSourceColumnSupported: boolean | null = null;
    private readonly gateway = new Kassa24Gateway({ baseUrl: this.kassa24BaseUrl, login: this.kassa24Login, password: this.kassa24Password, demo: this.kassa24Demo });

    constructor(private prisma: PrismaService, private taxService: TaxService) { }

    async getWallet(userId: string, selectedCurrency?: string) {
        const currency = walletCurrency(selectedCurrency);
        const wallet = await this.prisma.wallet.findUnique({
            where: { userId },
            select: {
                id: true,
                user: { select: { city: { select: { countryCode: true } } } },
                userId: true,
                money: true,
                bonus: true,
                moneyRub: true,
                lockedBonus: true,
                lockedBonusRub: true,
                bonusRub: true,
                referralMoney: true,
                createdAt: true,
                updatedAt: true,
            },
        });

        if (!wallet) {
            throw new NotFoundException('Кошелёк не найден');
        }

        const [topups, payouts, transactions, modes] = await Promise.all([
            this.prisma.topupRequest.findMany({
                where: { walletId: wallet.id, currency },
                orderBy: { createdAt: 'desc' },
                take: 10,
            }),
            this.prisma.payoutRequest.findMany({
                where: { walletId: wallet.id, currency },
                orderBy: { createdAt: 'desc' },
                take: 10,
                select: {
                    id: true,
                    walletId: true,
                    amount: true,
                    currency: true,
                    status: true,
                    adminId: true,
                    createdAt: true,
                    updatedAt: true,
                },
            }),
            this.prisma.walletTransaction.findMany({ where: { walletId: wallet.id, currency }, orderBy: { createdAt: 'desc' }, take: 30 }),
            paymentModes(this.prisma),
        ]);

        return {
            paymentModes: modes,
            countryCode: wallet.user?.city?.countryCode?.toUpperCase() || 'KZ',
            withdrawable: withdrawableMoney(wallet, currency),
            transactions: transactions.map(row => row.type === 'TOPUP_KASPI' ? {...row, note: 'Пополнение через Kaspi'} : row),
            ...wallet,
            lockedBonus: wallet[lockedBonusField(currency)],
            currency,
            balances: { KZT: { money: wallet.money, bonus: wallet.bonus }, RUB: { money: wallet.moneyRub, bonus: wallet.bonusRub } },
            money: wallet[moneyField(currency)],
            bonus: wallet[bonusField(currency)],
            topups,
            payouts,
        };
    }

    async createTopupRequest(userId: string, dto: TopupRequestDto, userRole?: string) {
        const currency = walletCurrency(dto.currency);
        await requireOnlineCards(this.prisma);
        const driverProfile = await this.prisma.driverProfile.findUnique({
            where: { userId },
            select: { id: true },
        });

        if ((userRole ?? '').toUpperCase() === 'PASSENGER' && !driverProfile) {
            throw new BadRequestException('Пассажирам доступен только бонусный баланс. Пополнение счёта недоступно.');
        }

        const wallet = await this.prisma.wallet.findUnique({
            where: { userId },
            include: { user: true },
        });

        if (!wallet) {
            throw new NotFoundException('Кошелёк не найден');
        }

        if (!Number.isFinite(dto.amount) || dto.amount <= 0 || dto.amount > 10000000 || Math.abs(dto.amount * 100 - Math.round(dto.amount * 100)) > 0.00001) {
            throw new BadRequestException('Введите сумму от 0,01 до 10 000 000, не больше двух знаков после запятой');
        }

        let localTopup = await this.prisma.topupRequest.create({
            data: {
                walletId: wallet.id,
                amount: dto.amount,
                currency,
                status: 'PENDING',
                provider: currency === 'RUB' ? 'MANUAL' : 'ONLINE',
            },
        });

        if (currency === 'RUB') return { ...localTopup, paymentUrl: null, provider: 'MANUAL', message: 'Заявка на пополнение рублёвого кошелька создана. Администратор обработает её вручную.' };

        const allowDemo = await this.demoTopupCreditsAllowed();
        const requestedDemo = this.kassa24Demo || allowDemo;
        if ((this.kassa24Demo && !allowDemo) || !this.kassa24Login || !this.kassa24Password) {
            localTopup = await this.prisma.topupRequest.update({where:{id:localTopup.id},data:{provider:'MANUAL'}});
            return {...localTopup,paymentUrl:null,provider:'MANUAL',message:'Онлайн-пополнение пока недоступно. Заявка создана для ручной обработки. Деньги на баланс ещё не зачислены.'};
        }

        let paymentUrl: string | null = null;
        let externalOrderId: string | null = null;
        let provider = 'ONLINE';
        let message = 'Заявка на пополнение создана';
        try {
            const data: any = await this.topupGateway(requestedDemo).create({
                amount: Math.round(dto.amount * 100), orderId: localTopup.id,
                externalId: localTopup.id, description: `Пополнение InterCity ${localTopup.id}`,
                userId, phone: this.normalizePhone(wallet.user?.phone || ''), email: '',
                callbackUrl: this.backendCallbackUrl('/wallet/topup/callback'),
                backUrl: `${(process.env.PUBLIC_WEB_URL || process.env.FRONTEND_URL || 'https://intercity.89-207-255-27.sslip.io').replace(/\/+$/, '')}/#/driver/wallet`,
            });
            if (data?.requestRejected || data?.notFound) {
                throw new ServiceUnavailableException({
                    statusCode: 503,
                    code: 'KASSA24_UNAVAILABLE',
                    message: 'Kassa24 временно не принимает онлайн-оплату. Пополнение не выполнено, баланс не изменён. Попробуйте позже.',
                    topupRequestId: localTopup.id,
                });
            }
            paymentUrl = data?.url || data?.payment_url || data?.paymentUrl || data?.link || null;
            externalOrderId = (
                data?.id ||
                data?.paymentId ||
                data?.order_id ||
                data?.orderId ||
                data?.invoice_id ||
                data?.invoiceId ||
                localTopup.id
            )?.toString?.() ?? null;
            if (!paymentUrl) {
                throw new Error(
                    this.normalizeOnlinePaymentError(
                        'Ссылка на онлайн-оплату не была возвращена',
                        'payment',
                    ),
                );
            }
            const paymentAddress = new URL(paymentUrl);
            if (paymentAddress.protocol !== 'https:') throw new Error('Ссылка оплаты должна использовать HTTPS');
            const createdState = await this.gateway.status(localTopup.id);
            if ((data?.demo === true || createdState?.demo === true) && !allowDemo) throw new Error('Платёжный сервис вернул тестовую оплату. Реальное онлайн-пополнение пока недоступно.');
            if (!confirmedPayment(createdState, localTopup.id, dto.amount, this.kassa24Login, requestedDemo)) throw new Error('Не удалось подтвердить параметры онлайн-оплаты');
            provider = requestedDemo ? 'KASSA24_DEMO' : 'KASSA24';
            if (externalOrderId) {
                localTopup = await this.prisma.topupRequest.update({
                    where: { id: localTopup.id },
                    data: {
                        provider,
                        externalOrderId,
                    },
                });
            }
            message = requestedDemo ? 'Создана тестовая оплата. С карты деньги не списываются.' : 'Ссылка на онлайн-пополнение создана';
        } catch (e: any) {
            provider = 'MANUAL';
            paymentUrl = null;
            localTopup = await this.prisma.topupRequest.update({
                where: { id: localTopup.id },
                data: { provider: 'MANUAL' },
            });
            if (e instanceof ServiceUnavailableException) throw e;
            const onlineError = this.normalizeOnlinePaymentError(
                e?.message || 'Не удалось создать ссылку на онлайн-оплату',
                'payment',
            );
            message = `Пополнение не выполнено. ${onlineError} Баланс не изменён. Попробуйте позже или обратитесь в поддержку, если деньги уже списались.`;
        }

        return {
            ...localTopup,
            paymentUrl,
            orderId: externalOrderId,
            provider,
            message,
        };
    }

    private async demoTopupCreditsAllowed() {
        return (await this.prisma.appSettings.findUnique({where:{key:'allowDemoTopupCredits'}}))?.value === 'true';
    }

    private topupGateway(demo: boolean) {
        return demo === this.kassa24Demo ? this.gateway : new Kassa24Gateway({baseUrl:this.kassa24BaseUrl,login:this.kassa24Login,password:this.kassa24Password,demo});
    }

    async checkTopupPayment(userId: string, id: string) {
        const topup = await this.prisma.topupRequest.findFirst({where:{id,wallet:{userId}}});
        if (!topup) throw new NotFoundException('Заявка на пополнение не найдена');
        const allowDemo = await this.demoTopupCreditsAllowed();
        let paymentMode: 'TEST' | undefined = topup.provider === 'KASSA24_DEMO' ? 'TEST' : undefined;
        if (topup.status === 'PENDING' && topup.currency === 'KZT' && ['KASSA24','KASSA24_DEMO','ONLINE'].includes(topup.provider ?? '')) {
            const result = await this.handleTopupPaymentCallback({topupRequestId:topup.id});
            if ('reason' in result && result.reason === 'test_payment') paymentMode = 'TEST';
        }
        const current = await this.prisma.topupRequest.findUniqueOrThrow({where:{id:topup.id}});
        if (current.provider === 'KASSA24_DEMO') paymentMode = 'TEST';
        return {id:current.id,amount:current.amount,currency:current.currency,status:current.status,provider:current.provider,paymentMode,demoCreditsEnabled:allowDemo};
    }

    async handleTopupPaymentCallback(body: Record<string, any>) {
        const externalOrderId = this.extractExternalOrderId(body);
        const localTopupId = this.extractLocalTopupId(body);
        if (!externalOrderId && !localTopupId) {
            throw new BadRequestException('Не передан идентификатор платежа');
        }
        const topup = await this.prisma.topupRequest.findFirst({
            where: {
                OR: [
                    ...(externalOrderId ? [{ externalOrderId }] : []),
                    ...(externalOrderId ? [{ id: externalOrderId }] : []),
                    ...(localTopupId ? [{ id: localTopupId }] : []),
                ],
            },
            include: { wallet: true },
        });
        if (!topup) {
            throw new NotFoundException('Заявка на пополнение не найдена');
        }
        if (topup.currency !== 'KZT' || ['MANUAL','KASPI'].includes(topup.provider ?? '')) return { success: true, ignored: true, reason: 'manual_payment' };
        if (topup.status !== 'PENDING') {
            return { success: true, alreadyProcessed: true, topupId: topup.id };
        }
        // Callback fields are untrusted. Only an authenticated bank lookup of
        // our order, merchant and amount may create withdrawable wallet money.
        const payment = await this.gateway.status(topup.id);
        const demo = payment?.demo === true;
        const allowDemo = await this.demoTopupCreditsAllowed();
        if ((demo && !allowDemo) || (this.kassa24Demo && !demo) || (topup.provider === 'KASSA24_DEMO' && !demo)) return {success:true,ignored:true,reason:'test_payment'};
        if (!confirmedPayment(payment, topup.id, topup.amount, this.kassa24Login, demo) || Number(payment.status) !== 1) {
            return { success: true, ignored: true, reason: 'payment_not_confirmed' };
        }

        await this.prisma.$transaction(async (tx) => {
            const current = await tx.topupRequest.findUnique({ where: { id: topup.id } });
            if (!current || current.status !== 'PENDING') return;
            const claimed = await tx.topupRequest.updateMany({
                where: { id: topup.id, status: 'PENDING' },
                data: {
                    status: 'APPROVED',
                    provider: demo ? 'KASSA24_DEMO' : topup.provider ?? 'KASSA24',
                    externalOrderId: topup.externalOrderId,
                },
            });
            if (claimed.count !== 1) return;
            await tx.wallet.update({
                where: { id: topup.walletId },
                data: { [moneyField(topup.currency)]: { increment: topup.amount } },
            });
            await (tx as any).walletTransaction.create({
                data: {
                    walletId: topup.walletId,
                    type: demo ? 'TOPUP_DEMO_CREDIT' : 'TOPUP_PAID_ONLINE',
                    direction: 'CREDIT',
                    balanceSource: 'MONEY',
                    amount: topup.amount,
                    currency: topup.currency,
                    topupRequestId: topup.id,
                    idempotencyKey: `topup:${topup.id}:paid`,
                    note: demo ? 'Тестовое пополнение: подтверждено платёжным сервисом, без списания с карты' : 'Online topup paid',
                },
            });
        });

        return { success: true, topupId: topup.id };
    }

    async createPayoutRequest(userId: string, dto: PayoutRequestDto, userRole?: string) {
        const currency = walletCurrency(dto.currency);
        const referral = dto.source === 'REFERRAL';
        const manual = dto.kaspiPhone !== undefined || dto.recipientName !== undefined;
        const modes = await paymentModes(this.prisma);
        const driver = manual && !referral
            ? await this.prisma.user.findFirst({
                where: { id: userId, role: 'DRIVER', blockedAt: null, driverProfile: { isNot: null } },
                select: { name: true },
            })
            : null;
        if (!referral && modes.referralPayoutOnly && !driver) {
            throw new BadRequestException('Вывод доступен только для реферального дохода');
        }
        let recipient: { kaspiPhone: string; recipientName: string } | undefined;
        if (manual) {
            if (!modes.manualKaspiPayoutEnabled || currency !== 'KZT') throw new BadRequestException('Ручной вывод через Kaspi временно недоступен');
            const digits = (dto.kaspiPhone || '').replace(/[+()\s-]/g, '');
            const kaspiPhone = digits.length === 10 ? '7' + digits : digits.replace(/^8(?=\d{10}$)/, '7');
            if (!/^7\d{10}$/.test(kaspiPhone)) throw new BadRequestException('Укажите номер телефона, привязанный к Kaspi');
            const recipientName = normalizeDriverFio(driver ? driver.name : dto.recipientName);
            if (!recipientName) {
                throw new BadRequestException(driver
                    ? 'В профиле водителя должно быть полное ФИО. Обратитесь в поддержку, чтобы обновить профиль.'
                    : 'Укажите фамилию, имя и отчество получателя Kaspi');
            }
            recipient = { kaspiPhone: '+' + kaspiPhone, recipientName };
        } else if (!modes.legacyPayoutEnabled) {
            throw new BadRequestException('Вывод на карту временно отключён. Выберите вывод через Kaspi.');
        } else if (!dto.cardNumber || dto.cardNumber.trim().length < 12) {
            throw new BadRequestException('Введите корректный номер карты для вывода');
        }
        if (referral && currency !== 'KZT') throw new BadRequestException('Денежный вывод рефералов доступен только в тенге');
        if (!Number.isFinite(dto.amount) || dto.amount <= 0 || Math.abs(dto.amount * 100 - Math.round(dto.amount * 100)) > 0.00001) {
            throw new BadRequestException('Введите сумму больше нуля, не больше двух знаков после запятой');
        }
        if (currency === 'KZT' && !referral) await this.taxService?.collectDebt(userId);
        const wallet = await this.prisma.wallet.findUnique({
            where: { userId },
        });

        if (!wallet) {
            throw new NotFoundException('Кошелёк не найден');
        }

        // Check minimum payout amount
        const settings = await this.prisma.appSettings.findMany();
        const minPayout = parseFloat(settings.find(s => s.key === (referral ? 'referralMinPayoutKzt' : currency === 'RUB' ? 'minPayoutAmountRub' : 'minPayoutAmount'))?.value || (referral ? '5000' : '1000'));

        if (dto.amount < minPayout) {
            throw new BadRequestException(`Минимальная сумма вывода — ${minPayout}`);
        }

        if ((referral ? Number(wallet.referralMoney) : withdrawableMoney(wallet, currency)) < dto.amount) {
            throw new BadRequestException('Недостаточно средств для вывода. Бонусы не выводятся.');
        }

        const payoutSource = referral ? 'REFERRAL' as const : 'MONEY' as const;
        let localPayout: { id: string; walletId: string; amount: number; status: string };
        try {
            localPayout = await this.prisma.$transaction(async (tx) => {
                if (referral) {
                    await lockIncomeAccounting(tx);
                    await tx.$executeRaw`SELECT id FROM "User" WHERE id = ${userId} FOR UPDATE`;
                    const driver = await tx.driverProfile.findUnique({ where: { userId }, select: { id: true } });
                    if (driver && !await driverTaxIntegrationPaused(tx)) {
                        const tax = await tx.taxProfile.findUnique({ where: { userId } });
                        if (!isIndividual(tax) && (tax?.countryCode !== 'KZ' || tax.status !== 'VERIFIED')) throw new BadRequestException('Налоговый статус требует проверки');
                    }
                }
                const field = referral ? 'referralMoney' : moneyField(currency);
                await tx.$executeRaw`SELECT id FROM "Wallet" WHERE id = ${wallet.id} FOR UPDATE`;
                const current = await tx.wallet.findUnique({ where: { id: wallet.id } });
                if (!current || (referral ? Number(current.referralMoney) : withdrawableMoney(current, currency)) < dto.amount) throw new BadRequestException('Бонусы не выводятся. Недостаточно собственных средств.');
                if (recipient) {
                    const available = referral ? Number(current.referralMoney) : withdrawableMoney(current, currency);
                    if (Math.round(available * 100) - Math.round(dto.amount * 100) < 10000) {
                        throw new BadRequestException('После вывода на балансе должно остаться минимум 100 ₸');
                    }
                }
                const debit = await tx.wallet.updateMany({
                    where: { userId, [field]: { gte: dto.amount } },
                    data: { [field]: { decrement: dto.amount } },
                });
                if (debit.count !== 1) throw new BadRequestException('Недостаточно средств');
                const payout = await this.createPayoutRequestCompat(tx, {
                    walletId: wallet.id,
                    amount: dto.amount,
                    source: payoutSource,
                    currency,
                    recipient,
                });
                if (recipient) {
                    await tx.walletTransaction.create({ data: {
                        walletId: wallet.id, type: 'PAYOUT_REQUEST_CREATED', direction: 'DEBIT',
                        balanceSource: payoutSource, currency, amount: dto.amount, payoutRequestId: payout.id,
                        actorUserId: userId, note: 'Средства зарезервированы для вывода через Kaspi',
                    } });
                }
                return payout;
            });
        } catch (error) {
            if (this.isPayoutStorageUnavailableError(error)) {
                throw new ServiceUnavailableException(
                    'Модуль вывода временно недоступен, пока не применены миграции базы данных',
                );
            }
            throw error;
        }

        if (recipient) return {
            id: localPayout.id, amount: localPayout.amount, status: localPayout.status,
            currency, source: payoutSource, provider: 'KASPI_MANUAL',
            message: 'Заявка принята. Ручные выплаты через Kaspi обрабатываются с 09:00 до 22:00 по времени Астаны.',
        };

        await this.recordWalletTransactionSafe({
            walletId: wallet.id,
            type: 'PAYOUT_REQUEST_CREATED',
            direction: 'DEBIT',
            balanceSource: payoutSource,
            currency,
            amount: dto.amount,
            payoutRequestId: localPayout.id,
            actorUserId: userId,
            note: 'Создана заявка пользователя на вывод',
        });

        if (currency === 'RUB') return { ...localPayout, currency, provider: 'MANUAL', source: payoutSource, withdrawId: null, message: 'Заявка на вывод рублей создана. Администратор обработает её вручную.' };
        try {
            const response = await fetch(this.kassa24Endpoint('withdraw'), {
                method: 'POST',
                headers: this.kassa24Headers(),
                body: JSON.stringify({
                    amount: Math.round(dto.amount * 100),
                    externalId: localPayout.id,
                    merchantId: this.kassa24Login,
                    userId,
                    cardNumber: dto.cardNumber!.replace(/\s+/g, ''),
                    callbackUrl: this.backendCallbackUrl('/wallet/payout/callback'),
                    demo: this.kassa24Demo,
                }),
            });
            const data: any = await response.json().catch(() => ({}));
            if (!response.ok) {
                return {
                    ...localPayout,
                    provider: 'MANUAL',
                    source: payoutSource,
                    currency,
                    withdrawId: null,
                    message: 'Заявка на вывод создана. Онлайн-сервис временно недоступен, администратор обработает её вручную.',
                };
            }
            return {
                ...localPayout,
                provider: 'ONLINE',
                source: payoutSource,
                    currency,
                withdrawId:
                    data?.id ||
                    data?.withdraw_id ||
                    data?.withdrawId ||
                    data?.payoutId ||
                    localPayout.id,
                message: data?.message || 'Заявка на вывод создана',
            };
        } catch (e: any) {
            if (e instanceof BadRequestException) throw e;
            return {
                ...localPayout,
                provider: 'MANUAL',
                source: payoutSource,
                    currency,
                withdrawId: null,
                message: 'Заявка на вывод создана. Онлайн-сервис временно недоступен, администратор обработает её вручную.',
            };
        }
    }

    async addBonus(userId: string, amount: number) {
        const wallet = await this.prisma.wallet.findUnique({
            where: { userId },
        });

        if (!wallet) {
            throw new NotFoundException('Кошелёк не найден');
        }

        return this.prisma.wallet.update({
            where: { userId },
            data: { bonus: wallet.bonus + amount },
        });
    }

    async addMoney(userId: string, amount: number) {
        const wallet = await this.prisma.wallet.findUnique({
            where: { userId },
        });

        if (!wallet) {
            throw new NotFoundException('Кошелёк не найден');
        }

        return this.prisma.wallet.update({
            where: { userId },
            data: { money: wallet.money + amount },
        });
    }

    async deductMoney(userId: string, amount: number) {
        const wallet = await this.prisma.wallet.findUnique({
            where: { userId },
        });

        if (!wallet) {
            throw new NotFoundException('Кошелёк не найден');
        }

        if (wallet.money < amount) {
            throw new BadRequestException('Недостаточно средств');
        }

        return this.prisma.wallet.update({
            where: { userId },
            data: { money: wallet.money - amount },
        });
    }

    async transferBonusByPhone(senderUserId: string, recipientPhoneRaw: string, amount: number, selectedCurrency?: string) {
        const currency = walletCurrency(selectedCurrency);
        const phone = this.normalizePhone(recipientPhoneRaw);
        if (!phone) {
            throw new BadRequestException('Введите корректный номер получателя');
        }
        if (!Number.isFinite(amount) || amount <= 0) {
            throw new BadRequestException('Введите сумму больше нуля');
        }

        const sender = await this.prisma.user.findUnique({
            where: { id: senderUserId },
            include: { wallet: true },
        });
        if (!sender || !sender.wallet) {
            throw new NotFoundException('Кошелёк не найден');
        }

        const recipient = await this.prisma.user.findUnique({
            where: { phone },
            include: { wallet: true },
        });
        if (!recipient || !recipient.wallet) {
            throw new NotFoundException('Пользователь с таким номером не найден');
        }
        if (recipient.id === senderUserId) {
            throw new BadRequestException('Нельзя переводить бонусы себе');
        }
        if (sender.wallet[bonusField(currency)] < amount) {
            throw new BadRequestException('Недостаточно бонусов');
        }

        await this.prisma.$transaction(async (tx) => {
            const senderWallet = await tx.wallet.findUnique({ where: { userId: senderUserId } });
            const recipientWallet = await tx.wallet.findUnique({ where: { userId: recipient.id } });
            if (!senderWallet || !recipientWallet) {
                throw new NotFoundException('Кошелёк не найден');
            }
            if (senderWallet[bonusField(currency)] < amount) {
                throw new BadRequestException('Недостаточно бонусов');
            }
            const debit = await tx.wallet.updateMany({
                where: { userId: senderUserId, [bonusField(currency)]: { gte: amount } },
                data: { [bonusField(currency)]: { decrement: amount } },
            });
            if (debit.count !== 1) throw new BadRequestException('Недостаточно бонусов');
            await tx.wallet.update({
                where: { userId: recipient.id },
                data: { [bonusField(currency)]: { increment: amount } },
            });
            const txAny = tx as any;
            await txAny.walletTransaction.create({
                data: {
                    walletId: senderWallet.id,
                    type: 'BONUS_TRANSFER_OUT',
                    direction: 'DEBIT',
                    balanceSource: 'BONUS',
                    currency,
                    amount,
                    actorUserId: senderUserId,
                    note: `Transfer to ${recipient.phone}`,
                },
            }).catch(() => null);
            await txAny.walletTransaction.create({
                data: {
                    walletId: recipientWallet.id,
                    type: 'BONUS_TRANSFER_IN',
                    direction: 'CREDIT',
                    balanceSource: 'BONUS',
                    currency,
                    amount,
                    actorUserId: senderUserId,
                    note: `Transfer from ${sender.phone}`,
                },
            }).catch(() => null);
        });

        return {
            success: true,
            currency,
            amount,
            recipientPhone: recipient.phone,
            message: 'Перевод бонусов выполнен',
        };
    }

    async previewBonusRecipient(senderUserId: string, recipientPhoneRaw: string) {
        const phone = this.normalizePhone(recipientPhoneRaw);
        if (!phone) {
            return { found: false };
        }

        const recipient = await this.prisma.user.findUnique({
            where: { phone },
            select: {
                id: true,
                name: true,
                phone: true,
                wallet: { select: { id: true } },
            },
        });
        if (!recipient || !recipient.wallet) {
            return { found: false };
        }
        if (recipient.id === senderUserId) {
            return { found: false, isSelf: true };
        }

        return {
            found: true,
            name: recipient.name,
            phone: recipient.phone,
        };
    }

    private normalizePhone(raw: string): string {
        const digits = (raw || '').replace(/[^0-9+]/g, '');
        if (digits.startsWith('+7') && digits.length == 12) return digits;
        if (digits.startsWith('7') && digits.length == 11) return `+${digits}`;
        if (digits.startsWith('8') && digits.length == 11) return `+7${digits.substring(1)}`;
        return '';
    }

    private normalizeOnlinePaymentError(
        rawMessage: string,
        action: 'payment' | 'withdraw',
    ): string {
        const message = (rawMessage || '').trim();
        const lower = message.toLowerCase();
        const actionLabel =
            action === 'payment'
                ? 'онлайн-платёж'
                : 'онлайн-вывод';

        if (!message) {
            return `${actionLabel[0].toUpperCase()}${actionLabel.slice(1)} временно недоступен. Попробуйте позже.`;
        }

        if (
            lower.includes('merchant was blocked') ||
            lower.includes('merchant blocked') ||
            lower.includes('your merchant was blocked') ||
            lower.includes('contact with manager')
        ) {
            return 'Онлайн-пополнение временно недоступно: платёжный аккаунт заблокирован у провайдера. Нужно обратиться к менеджеру платёжного сервиса.';
        }

        if (
            lower === 'server error' ||
            lower.includes('failed to fetch') ||
            lower.includes('fetch failed') ||
            lower.includes('socket hang up') ||
            lower.includes('unexpected token') ||
            lower.includes('html')
        ) {
            return `${actionLabel[0].toUpperCase()}${actionLabel.slice(1)} временно недоступен. Попробуйте позже.`;
        }

        if (lower.includes('ссылка на онлайн-оплату не была возвращена')) {
            return 'Не удалось создать ссылку на онлайн-оплату. Попробуйте позже.';
        }

        return message;
    }

    private kassa24Headers(): Record<string, string> {
        if (!this.kassa24Login || !this.kassa24Password) {
            throw new ServiceUnavailableException(
                'Онлайн-пополнение временно недоступно: не настроены реквизиты Kassa24.',
            );
        }
        return {
            'Content-Type': 'application/json',
            Authorization: `Basic ${Buffer.from(`${this.kassa24Login}:${this.kassa24Password}`).toString('base64')}`,
        };
    }

    private kassa24Endpoint(path: string) {
        const base = this.kassa24BaseUrl.replace(/\/+$/, '');
        const suffix = path.replace(/^\/+/, '');
        const url = new URL(`${base}/${suffix}`);
        if (url.protocol !== 'https:') throw new ServiceUnavailableException('Платёжный шлюз должен использовать HTTPS');
        return url.toString();
    }

    private backendCallbackUrl(path: string) {
        const base = (
            process.env.BACKEND_PUBLIC_URL ||
            process.env.PUBLIC_API_URL ||
            'https://intercity-backend-176647550231.us-central1.run.app/api'
        ).replace(/\/+$/, '');
        return `${base}/${path.replace(/^\/+/, '')}`;
    }

    private extractExternalOrderId(body: Record<string, any>): string | null {
        const metadata = this.extractMetadata(body);
        const value =
            body.order_id ??
            body.orderId ??
            body.invoice_id ??
            body.invoiceId ??
            body.payment_id ??
            body.paymentId ??
            body.id ??
            metadata.order_id ??
            metadata.orderId ??
            metadata.invoice_id ??
            metadata.invoiceId ??
            metadata.payment_id ??
            metadata.paymentId;
        const text = value?.toString?.().trim();
        return text || null;
    }

    private extractLocalTopupId(body: Record<string, any>): string | null {
        const metadata = this.extractMetadata(body);
        const value =
            body.topupRequestId ??
            body.topup_request_id ??
            body.localTopupId ??
            body.local_topup_id ??
            body.reference ??
            body.reference_id ??
            metadata.topupRequestId ??
            metadata.topup_request_id ??
            metadata.localTopupId ??
            metadata.local_topup_id ??
            metadata.reference ??
            metadata.reference_id;
        const text = value?.toString?.().trim();
        return text || null;
    }

    private extractMetadata(body: Record<string, any>): Record<string, any> {
        const metadata = body.metadata;
        if (metadata && typeof metadata === 'object' && !Array.isArray(metadata)) {
            return metadata as Record<string, any>;
        }
        if (typeof metadata === 'string') {
            try {
                const parsed = JSON.parse(metadata);
                if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
                    return parsed as Record<string, any>;
                }
            } catch {
                return {};
            }
        }
        return {};
    }

    private isPaymentPaid(body: Record<string, any>): boolean {
        const status = (
            body.status ??
            body.payment_status ??
            body.paymentStatus ??
            body.state ??
            body.result
        )?.toString?.().trim().toUpperCase();
        if (!status) {
            return body.paid === true || body.success === true;
        }
        return [
            'PAID',
            'SUCCESS',
            'SUCCESSFUL',
            'APPROVED',
            'COMPLETED',
            'CONFIRMED',
            'PAYED',
            '1',
        ].includes(status);
    }

    private async recordWalletTransactionSafe(input: {
        walletId: string;
        type: string;
        direction: 'DEBIT' | 'CREDIT';
        balanceSource: 'MONEY' | 'BONUS' | 'REFERRAL';
        currency?: string;
        amount: number;
        note?: string;
        actorUserId?: string;
        orderId?: string;
        topupRequestId?: string;
        payoutRequestId?: string;
    }) {
        try {
            await (this.prisma as any).walletTransaction.create({
                data: {
                    walletId: input.walletId,
                    type: input.type,
                    direction: input.direction,
                    balanceSource: input.balanceSource,
                    currency: input.currency ?? 'KZT',
                    amount: input.amount,
                    note: input.note ?? null,
                    actorUserId: input.actorUserId ?? null,
                    orderId: input.orderId ?? null,
                    topupRequestId: input.topupRequestId ?? null,
                    payoutRequestId: input.payoutRequestId ?? null,
                },
            });
        } catch (_) {
            // Keep wallet operations functional if migration not yet applied.
        }
    }

    private async createPayoutRequestCompat(db: { payoutRequest: any }, input: {
        walletId: string;
        amount: number;
        source: 'MONEY' | 'BONUS' | 'REFERRAL';
        currency: string;
        recipient?: { kaspiPhone: string; recipientName: string };
    }) {
        if (input.recipient) return db.payoutRequest.create({ data: { walletId: input.walletId, amount: input.amount, source: input.source, currency: input.currency, ...input.recipient } });
        const includeSource = await this.supportsPayoutSourceColumn();
        if (!includeSource && input.source === 'REFERRAL') throw new ServiceUnavailableException('Для вывода рефералов необходима миграция базы');
        return await db.payoutRequest.create({
            data: includeSource
                ? {
                    walletId: input.walletId,
                    currency: input.currency,
                    amount: input.amount,
                    status: 'PENDING',
                    source: input.source,
                }
                : {
                    walletId: input.walletId,
                    currency: input.currency,
                    amount: input.amount,
                    status: 'PENDING',
                },
        });
    }

    private async supportsPayoutSourceColumn(): Promise<boolean> {
        if (this.payoutSourceColumnSupported != null) {
            return this.payoutSourceColumnSupported;
        }

        try {
            await this.prisma.payoutRequest.findFirst({
                select: { source: true },
            });
            this.payoutSourceColumnSupported = true;
        } catch (error) {
            if (!this.isMissingPayoutSourceColumnError(error)) {
                throw error;
            }
            this.payoutSourceColumnSupported = false;
        }

        return this.payoutSourceColumnSupported;
    }

    private isMissingPayoutSourceColumnError(error: unknown): boolean {
        const message =
            error instanceof Error ? error.message : String(error ?? '');
        const lower = message.toLowerCase();
        return lower.includes('does not exist') && (
            lower.includes('payoutrequest.source') ||
            lower.includes('column `source`') ||
            lower.includes("column 'source'") ||
            lower.includes(' column source')
        );
    }

    private isPayoutStorageUnavailableError(error: unknown): boolean {
        const message =
            error instanceof Error ? error.message : String(error ?? '');
        if (this.isMissingPayoutSourceColumnError(error)) {
            return true;
        }

        return message.includes('PayoutRequest') && (
            message.includes('does not exist') ||
            message.includes('Unknown argument') ||
            message.includes('Unknown field')
        );
    }
}
