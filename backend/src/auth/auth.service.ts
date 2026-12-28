import { isValidNewPassword, PASSWORD_LENGTH_MESSAGE } from './password-policy';
import { DRIVER_FIO_REQUIRED, normalizeDriverFio } from '../common/driver-fio';
import {sendRecoveryCode} from '../attention/whatsapp.channel';
import {randomInt, createHmac, timingSafeEqual} from 'crypto';
import { createHash, randomBytes } from 'crypto';
import { browserProvider, recoveryProviderAvailability, verifiedSubject } from './recovery-provider';
import { lockProviderIdentity, queueUnlinkedProviderRevocation, sealProviderToken } from './recovery-token';
import {
    BadRequestException,
    ConflictException,
    ForbiddenException,
    Injectable,
    NotFoundException,
    ServiceUnavailableException,
    UnauthorizedException,
} from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { ConfigService } from '@nestjs/config';
import * as bcrypt from 'bcrypt';
import { PrismaService } from '../prisma.service';
import { RegisterDto, LoginDto, ResetPasswordDto } from './dto/auth.dto';
import { GeoService } from '../geo/geo.service';
import { v4 as uuidv4 } from 'uuid';
import { Prisma, RefreshToken } from '@prisma/client';

type SessionAccount = { id: string; phone: string; role: string; authVersion: number };
// Passenger/driver sessions have no time-based logout. The database records
// remain revocable; access JWTs stay short-lived. Admins retain their policy.
function refreshSessionExpiry(role: string) {
    return role === 'ADMIN'
        ? new Date(Date.now() + 90 * 86_400_000)
        : new Date('9999-12-31T00:00:00.000Z');
}
function retryHash(retryId?: string) {
    return retryId && /^[0-9a-f]{64}$/.test(retryId)
        ? createHash('sha256').update(retryId).digest('hex') : null;
}

const REFRESH_RETRY_GRACE_MS = 30_000;

@Injectable()
export class AuthService {
    constructor(
        private prisma: PrismaService,
        private jwtService: JwtService,
        private geoService: GeoService,
        private configService: ConfigService,
    ) { }

    async referralValidity(raw:string) {
        const code=this.normalizeReferralCode(raw);
        if(!code||code.length>64)return {valid:false};
        const user=await this.prisma.user.findUnique({where:{refCode:code},select:{phone:true}});
        return {valid:!!user&&!user.phone.startsWith('erased:')};
    }
    async register(dto: RegisterDto) {
        if (!isValidNewPassword(dto.password)) throw new BadRequestException(PASSWORD_LENGTH_MESSAGE);
        const driverFio = dto.driverRegistration ? normalizeDriverFio(dto.name) : null;
        if (dto.driverRegistration && !driverFio) throw new BadRequestException(DRIVER_FIO_REQUIRED);
        const existingUser = await this.prisma.user.findUnique({
            where: { phone: dto.phone },
        });

        if (existingUser) {
            if (driverFio && existingUser.role === 'PASSENGER' &&
                !existingUser.blockedAt && !existingUser.mustChangePassword &&
                await bcrypt.compare(dto.password, existingUser.password)) {
                const resumed = await this.prisma.user.updateMany({
                    where: {
                        id: existingUser.id, role: 'PASSENGER', driverProfile: null,
                        blockedAt: null, mustChangePassword: false, password: existingUser.password,
                    },
                    data: { name: driverFio },
                });
                if (resumed.count === 1) return this.login({ phone: dto.phone, password: dto.password });
            }
            throw new ConflictException('Phone already registered');
        }

        const hashedPassword = await bcrypt.hash(dto.password, 10);
        const publicId = await this.generateUniquePublicId();
        const refCode = await this.generateUniqueRefCode();
        const refLink = this.buildReferralLink(refCode);
        const normalizedReferralCode = this.normalizeReferralCode(dto.referralCode);

        let cityId = null;
        let referredBy: string | null = null;

        if (dto.lat !== undefined && dto.lng !== undefined) {
            const reverse = await this.geoService.reverseGeocode(dto.lat, dto.lng);
            cityId = reverse.cityId;
        }

        // Handle referral
        if (normalizedReferralCode) {
            const referrer = await this.prisma.user.findUnique({
                where: { refCode: normalizedReferralCode },
            });
            // A stale invitation must never block a new account. Preserve the
            // attribution only while its owner still exists.
            if (referrer && !referrer.phone.startsWith('erased:')) {
                referredBy = referrer.refCode;
            }
        }

        const user = await this.prisma.$transaction(async tx => {
            const created = await tx.user.create({
                data: {
                    phone: dto.phone,
                    publicId,
                    password: hashedPassword,
                    name: driverFio ?? dto.name,
                    refCode,
                    refLink,
                    referredBy,
                    cityId,
                    role: 'PASSENGER',
                },
            });

            // Create wallet
            await tx.wallet.create({
                data: {
                    userId: created.id,
                },
            });

            return created;
        });

        const tokens = await this.generateTokens(user.id, user.phone, user.role);

        return {
            user: {
                id: user.id,
                publicId: user.publicId,
                phone: user.phone,
                name: user.name,
                role: user.role,
                mustChangePassword: user.mustChangePassword,
                identityRequired: false,
                refCode: user.refCode,
                refLink: this.buildReferralLink(user.refCode),
            },
            ...tokens,
        };
    }

    async login(dto: LoginDto, adminPanel = false) {
        const user = adminPanel
            ? await this.prisma.user.findFirst({
                where: {
                    role: 'ADMIN',
                    OR: [{ adminLoginPhone: dto.phone }, { phone: dto.phone, adminLoginPhone: null }],
                },
            })
            : await this.prisma.user.findUnique({ where: { phone: dto.phone } });

        if (!user) {
            throw new UnauthorizedException('Invalid credentials');
        }

        if (user.blockedAt || user.phone.startsWith('erased:')) throw new UnauthorizedException('Account unavailable');

        if (user.mustChangePassword && user.temporaryPasswordExpiresAt && user.temporaryPasswordExpiresAt <= new Date()) {
            throw new UnauthorizedException('Срок временного пароля истёк');
        }
        const isPasswordValid = await bcrypt.compare(dto.password, user.password);
        if (!isPasswordValid) {
            throw new UnauthorizedException('Invalid credentials');
        }

        const tokens = await this.generateTokens(user.id, user.phone, user.role);

        return {
            user: {
                id: user.id,
                publicId: user.publicId,
                phone: adminPanel ? user.adminLoginPhone ?? user.phone : user.phone,
                name: user.name,
                role: user.role,
                mustChangePassword: user.mustChangePassword,
                identityRequired: false,
                refCode: user.refCode,
            },
            ...tokens,
        };
    }

    async refreshToken(refreshToken: string, retryId?: string) {
        let payload: any;
        try {
            payload = this.jwtService.verify(refreshToken, {
                secret: this.getRequiredSecret('JWT_REFRESH_SECRET'),
                // Expiration is checked with persisted session state below.
                // A legacy credential can only recover a committed rotation
                // after expiry with its original secret retry proof.
                ignoreExpiration: true,
            });
        } catch {
            throw new UnauthorizedException('Invalid refresh token');
        }
        if (payload.type !== 'refresh' || typeof payload.sub !== 'string') {
            throw new UnauthorizedException('Invalid refresh token');
        }
        const requestHash = retryHash(retryId);
        try {
            return await this.prisma.$transaction(async tx => {
                // Serialize rotation and logout of this account. An ambiguous
                // response must never leave two live successors or resurrect
                // the device after logout/password change.
                await tx.$executeRaw`SELECT id FROM "User" WHERE id=${payload.sub} FOR UPDATE`;
                const now = new Date();
                const record = await tx.refreshToken.findUnique({ where: { token: refreshToken } });
                if (!record || record.userId !== payload.sub || record.expiresAt <= now) {
                    throw new UnauthorizedException('Invalid refresh token');
                }
                const user = await tx.user.findUnique({ where: { id: payload.sub } });
                if (!user || user.blockedAt || user.phone.startsWith('erased:') ||
                    (payload.ver ?? 0) !== user.authVersion) {
                    throw new UnauthorizedException('Invalid refresh token');
                }
                if (user.role === 'ADMIN' && typeof payload.exp !== 'number') {
                    throw new UnauthorizedException('Invalid refresh token');
                }
                const jwtExpired = typeof payload.exp === 'number' && payload.exp * 1000 <= now.getTime();
                if (jwtExpired && (user.role === 'ADMIN' || !record.rotatedAt || !record.retryHash || record.retryHash !== requestHash)) {
                    throw new UnauthorizedException('Invalid refresh token');
                }
                if (record.rotatedAt) return this.reuseRotatedSession(tx, record, user, requestHash);

                const replacementId = uuidv4();
                const sessionId = record.sessionId || record.id;
                const claimed = await tx.refreshToken.updateMany({
                    where: { id: record.id, userId: user.id, rotatedAt: null, expiresAt: { gt: now } },
                    data: { rotatedAt: now, replacementId, sessionId,
                        retryHash: user.role === 'ADMIN' ? null : requestHash,
                        ...(user.role !== 'ADMIN' && requestHash ? { expiresAt: refreshSessionExpiry(user.role) } : {}) },
                });
                if (claimed.count !== 1) {
                    const winner = await tx.refreshToken.findUnique({ where: { id: record.id } });
                    if (!winner) throw new UnauthorizedException('Invalid refresh token');
                    return this.reuseRotatedSession(tx, winner, user, requestHash);
                }

                const tokens = this.sessionTokens(user, sessionId);
                await tx.refreshToken.create({ data: {
                    id: replacementId, userId: user.id, token: tokens.refreshToken, sessionId,
                    expiresAt: refreshSessionExpiry(user.role),
                } });
                // Preserve one predecessor for a committed-but-lost response.
                // Retain only short grace ancestors and remove older links as
                // soon as the client proves it already owns the successor.
                const cutoff = new Date(now.getTime() - REFRESH_RETRY_GRACE_MS);
                await tx.refreshToken.deleteMany({ where: { userId: user.id, OR: [
                    { expiresAt: { lte: now } },
                    { sessionId, id: { not: record.id }, rotatedAt: { lt: cutoff } },
                    { retryHash: null, rotatedAt: { lt: cutoff } },
                ] } });
                return tokens;
            }, { timeout: 15_000 });
        } catch (error) {
            if (error instanceof UnauthorizedException) throw error;
            throw new ServiceUnavailableException('Не удалось обновить сессию. Повторите запрос.');
        }
    }

    private async reuseRotatedSession(tx: Prisma.TransactionClient, record: RefreshToken, user: SessionAccount, requestHash: string | null) {
        let current: RefreshToken | null = record;
        for (let depth = 0; depth < 8; depth++) {
            const now = Date.now();
            if (!current || current.userId !== user.id || current.expiresAt.getTime() <= now) {
                throw new UnauthorizedException('Invalid refresh token');
            }
            if (!current.rotatedAt) {
                const sessionId = current.sessionId || record.sessionId || current.id;
                if (!current.sessionId) await tx.refreshToken.update({
                    where: { id: current.id }, data: { sessionId },
                });
                return this.sessionTokens(user, sessionId, current.token);
            }
            if (!current.replacementId) throw new UnauthorizedException('Invalid refresh token');
            // For current clients the independently generated, durably stored
            // request nonce is necessary to replay this particular rotation.
            // It cannot recover a chain after its successor has rotated.
            if (depth === 0 && current.retryHash) {
                if (requestHash !== current.retryHash) throw new UnauthorizedException('Invalid refresh token');
                const next = await tx.refreshToken.findUnique({ where: { id: current.replacementId } });
                if (!next || next.userId !== user.id || next.rotatedAt || next.expiresAt.getTime() <= now) {
                    throw new UnauthorizedException('Invalid refresh token');
                }
                return this.sessionTokens(user, next.sessionId || record.sessionId || next.id, next.token);
            }
            // Compatibility with older clients; never extend their replay window.
            if (now - current.rotatedAt.getTime() > REFRESH_RETRY_GRACE_MS || (depth > 0 && current.retryHash)) {
                throw new UnauthorizedException('Invalid refresh token');
            }
            current = await tx.refreshToken.findUnique({ where: { id: current.replacementId } });
        }
        throw new UnauthorizedException('Invalid refresh token');
    }

    async logout(refreshToken: string, retryId?: string) {
        let payload: any;
        try {
            // Revocation can be requested even if the credential just expired.
            // Expired credentials can never create/refresh a session.
            payload = this.jwtService.verify(refreshToken, {
                secret: this.getRequiredSecret('JWT_REFRESH_SECRET'), ignoreExpiration: true,
            });
        } catch { return { success: true }; }
        if (payload.type !== 'refresh' || typeof payload.sub !== 'string') return { success: true };
        await this.prisma.$transaction(async tx => {
            await tx.$executeRaw`SELECT id FROM "User" WHERE id=${payload.sub} FOR UPDATE`;
            const record = await tx.refreshToken.findUnique({ where: { token: refreshToken } });
            if (!record || record.userId !== payload.sub) return;
            if (record.retryHash && retryHash(retryId) !== record.retryHash) return;
            if (record.sessionId) {
                await tx.refreshToken.deleteMany({ where: { userId: record.userId, sessionId: record.sessionId } });
            } else {
                await tx.refreshToken.deleteMany({ where: { id: record.id, userId: record.userId } });
            }
        });
        return { success: true };
    }

    async isSessionActive(userId: string, sessionId: string) {
        if (typeof sessionId !== 'string' || sessionId.length > 64) return false;
        return !!await this.prisma.refreshToken.findFirst({
            where: { userId, sessionId, rotatedAt: null, expiresAt: { gt: new Date() } },
            select: { id: true },
        });
    }

    async requestWhatsappCode(input: string, expectedChat?: string) {
        if (typeof input !== 'string' || !/^\+?7\d{10}$/.test(input)) {
            throw new BadRequestException('Введите номер полностью');
        }
        const digits = input.replace(/^\+/, '');
        const nonce = randomBytes(32).toString('hex');
        const code = randomInt(100000, 1000000).toString();
        const digest = createHmac('sha256', this.getRequiredSecret('JWT_SECRET')).update(nonce + code).digest('hex');
        const challenge = await this.prisma.$transaction(async tx => {
            const user = await tx.user.findFirst({
                where: { phone: { in: [digits, '+' + digits] }, blockedAt: null, role: { not: 'ADMIN' } },
                select: { id: true, authVersion: true },
            });
            if (!user) {
                if (expectedChat) throw new BadRequestException('Для этого номера нет доступной учётной записи InterCity');
                return null;
            }
            await tx.$executeRaw`SELECT id FROM "User" WHERE id=${user.id} FOR UPDATE`;
            if (await tx.recoveryIdentity.count({ where: { userId: user.id } })) {
                if (expectedChat) throw new ConflictException('Для этого аккаунта нужно восстановление через привязанный способ входа');
                return null;
            }

            const now = Date.now();
            if (!expectedChat) {
                const existing = await tx.whatsappCode.findFirst({
                    where: { userId: user.id, authVersion: user.authVersion, initiatedByAdmin: true,
                        used: false, expiresAt: { gt: new Date(now) }, attempts: { lt: 5 } },
                    orderBy: { createdAt: 'desc' },
                    select: { id: true },
                });
                if (existing) return existing.id;
            }
            const recent = await tx.whatsappCode.count({
                where: { userId: user.id, createdAt: { gt: new Date(now - 3600000) } },
            });
            if (recent >= 5 || await tx.whatsappCode.count({
                where: { userId: user.id, createdAt: { gt: new Date(now - 60000) } },
            })) {
                if (expectedChat) throw new ConflictException('Код запрашивали недавно. Соблюдайте паузу в минуту и лимит в пять кодов за час.');
                return null;
            }
            await tx.whatsappCode.updateMany({ where: { userId: user.id, used: false }, data: { used: true } });
            await tx.whatsappCode.create({
                data: { id: nonce, userId: user.id, digest, authVersion: user.authVersion,
                    expiresAt: new Date(now + 300000), initiatedByAdmin: Boolean(expectedChat) },
            });
            return nonce;
        });
        if (challenge === nonce) {
            try {
                await sendRecoveryCode(this.prisma, digits, code, nonce, false, expectedChat);
            } catch (error) {
                await this.prisma.whatsappCode.update({ where: { id: nonce }, data: { used: true } });
                throw error;
            }
        }
        return { challenge: challenge ?? nonce };
    }

    async verifyWhatsappCode(id:string,code:string) {
        if(typeof id!=='string'||!/^[a-f0-9]{64}$/.test(id)||typeof code!=='string'||!/^\d{6}$/.test(code))throw new BadRequestException('Проверьте код');
        const grant=await this.prisma.$transaction(async tx=>{
            await tx.$executeRaw`SELECT id FROM "WhatsappCode" WHERE id=${id} FOR UPDATE`;
            const row=await tx.whatsappCode.findUnique({where:{id}});
            if(!row||row.used||row.attempts>=5||row.expiresAt<=new Date())return null;
            const digest=createHmac('sha256',this.getRequiredSecret('JWT_SECRET')).update(id+code).digest();
            if(!timingSafeEqual(digest,Buffer.from(row.digest,'hex'))){
                await tx.whatsappCode.update({where:{id},data:{attempts:{increment:1}}});
                return null;
            }
            if(await tx.recoveryIdentity.count({where:{userId:row.userId}}))return null;
            await tx.whatsappCode.update({where:{id},data:{used:true}});
            const token=randomBytes(32).toString('hex');
            await tx.recoveryProof.create({data:{id:createHash('sha256').update(token).digest('hex'),userId:row.userId,authVersion:row.authVersion,provider:'WHATSAPP',purpose:'PASSWORD',expiresAt:new Date(Date.now()+300000)}});
            return token;
        });
        if(!grant)throw new UnauthorizedException('Код неверен или истёк');
        return {grant};
    }

    async requestRecoveryHelp(input: string) {
        if (typeof input !== 'string' || !/^\+?7\d{10}$/.test(input)) {
            throw new BadRequestException('Введите номер телефона полностью');
        }
        const digits = input.replace(/^\+/, '');
        const accepted = { message: 'Если аккаунт найден, обращение передано администратору.' };
        await this.prisma.$transaction(async tx => {
            const user = await tx.user.findFirst({
                where: { phone: { in: [digits, '+' + digits] }, blockedAt: null, role: { not: 'ADMIN' } },
                select: { id: true },
            });
            if (!user) return;
            await tx.$executeRaw`SELECT id FROM "User" WHERE id = ${user.id} FOR UPDATE`;
            const type = 'ACCOUNT_RECOVERY';
            const recent = await tx.complaint.findFirst({
                where: { userId: user.id, type, OR: [{status: 'NEW'}, {createdAt: {gte: new Date(Date.now() - 86400000)}}] },
                select: { id: true },
            });
            if (!recent) await tx.complaint.create({data: {
                userId: user.id, type, text: 'Запрошено восстановление доступа. Проверьте владельца перед выдачей временного пароля.',
            }});
        });
        return accepted;
    }

    async recoveryLinks(userId: string) {
        const rows = await this.prisma.recoveryIdentity.findMany({where:{userId},select:{provider:true}});
        return { providers: rows.map(row => row.provider), available: recoveryProviderAvailability() };
    }

    async startProvider(provider: string, userId?: string) {
        const config = browserProvider(provider);
        const ticket = randomBytes(32).toString('hex');
        const verifier = randomBytes(32).toString('base64url');
        const nonce = randomBytes(32).toString('hex');
        const user = userId ? await this.prisma.user.findUniqueOrThrow({where:{id:userId}}) : null;
        const expiresAt=new Date(Date.now()+300000);
        await this.prisma.recoveryProof.create({data:{id:nonce,provider,userId,verifier,ticketHash:createHash('sha256').update(ticket).digest('hex'),purpose:userId?'LINK':'RECOVER',authVersion:user?.authVersion,expiresAt}});
        const url = new URL(config.authorize);
        url.search = new URLSearchParams({client_id:config.client,redirect_uri:config.redirect,response_type:'code',state:nonce,nonce,
            ...(provider==='GOOGLE'?{scope:'openid',code_challenge_method:'S256',code_challenge:createHash('sha256').update(verifier).digest('base64url')}:{response_mode:'query'})}).toString();
        return {nonce,ticket,url:url.toString(),expiresAt:expiresAt.toISOString()};
    }

    async providerCallback(state:string,code?:string,error?:string) {
        if(typeof state!=='string'||!/^[a-f0-9]{64}$/.test(state)||(!error && (typeof code!=='string'||!code||code.length>8192))) throw new BadRequestException('Некорректное подтверждение');
        const proof = await this.prisma.recoveryProof.findUnique({where:{id:state}});
        if(!proof||proof.expiresAt<=new Date()||!['LINK','RECOVER'].includes(proof.purpose)) throw new BadRequestException('Начните вход заново');
        if(proof.verifiedSubject) return {status:'verified'};
        if(proof.status==='CANCELLED') return {status:'cancelled'};
        if(proof.status==='FAILED') return {status:'failed'};
        if(proof.status==='PROCESSING') return {status:'pending'};
        if(error) {
            const status=error==='access_denied'?'CANCELLED':'FAILED';
            await this.prisma.recoveryProof.updateMany({where:{id:state,status:'PENDING'},data:{status,verifier:null}});
            return {status:status==='CANCELLED'?'cancelled':'failed'};
        }
        const claim=await this.prisma.recoveryProof.updateMany({where:{id:state,status:'PENDING',verifier:proof.verifier},data:{status:'PROCESSING',verifier:null}});
        if(!claim.count)return {status:'pending'};
        let encrypted:string|undefined;
        let subject:string|undefined;
        let failure='CONFIGURATION';
        try {
            const config=browserProvider(proof.provider);
            failure='EXCHANGE_NETWORK';
            const response=await fetch(config.exchange,{method:'POST',signal:AbortSignal.timeout(8000),body:new URLSearchParams({
                code,client_id:config.client,client_secret:config.secret,redirect_uri:config.redirect,grant_type:'authorization_code',
                ...(proof.provider==='GOOGLE'?{code_verifier:proof.verifier}:{})})});
            failure='EXCHANGE_HTTP_'+response.status;
            if(!response.ok) throw new Error('Provider exchange rejected');
            const data=await response.json();
            failure='TOKEN_VALIDATION';
            subject=await verifiedSubject(proof.provider,data.id_token,state);
            if(proof.provider==='APPLE' && typeof data.refresh_token==='string' && data.refresh_token.length<=16000) encrypted=sealProviderToken(data.refresh_token,config.client);
            failure='PERSISTENCE';
            const saved=await this.prisma.recoveryProof.updateMany({where:{id:state,status:'PROCESSING',expiresAt:{gt:new Date()}},data:{status:'VERIFIED',verifiedSubject:subject,providerTokenCiphertext:encrypted}});
            if(!saved.count) { await queueUnlinkedProviderRevocation(this.prisma,proof.provider,subject,encrypted); return {status:'failed'}; }
            return {status:'verified'};
        } catch {
            console.warn('RecoveryProviderFailure', JSON.stringify({provider:proof.provider,stage:failure}));
            await queueUnlinkedProviderRevocation(this.prisma,proof.provider,subject,encrypted);
            await this.prisma.recoveryProof.updateMany({where:{id:state,status:'PROCESSING'},data:{status:'FAILED'}});
            return {status:'failed'};
        }
    }

    private providerGrant(nonce:string,ticketHash:string,userId:string,version:number) {
        return createHmac('sha256',this.getRequiredSecret('JWT_SECRET')).update(`intercity-recovery-grant-v1:${nonce}:${ticketHash}:${userId}:${version}`).digest('hex');
    }

    private async providerOwners(db: Pick<Prisma.TransactionClient, 'recoveryIdentity' | 'user'>, provider: string, subject: string, phone?: string) {
        if (provider === 'APPLE' && phone) {
            const digits = phone.replace(/^\+/, '');
            const user = await db.user.findFirst({
                where: { phone: { in: [digits, '+' + digits] } }, select: { id: true },
            });
            return user ? db.recoveryIdentity.findMany({ where: { provider, subject, userId: user.id }, take: 2 }) : [];
        }
        return db.recoveryIdentity.findMany({ where: { provider, subject }, take: 2 });
    }

    async finishProvider(provider: string, nonce: string, ticket: string, userId?: string, phone?: string) {
        if (typeof nonce !== 'string' || !/^[a-f0-9]{64}$/.test(nonce)) throw new BadRequestException('Некорректный запрос');
        if(typeof ticket!=='string'||!/^[a-f0-9]{64}$/.test(ticket)) throw new BadRequestException('Начните вход заново');
        const preview=await this.prisma.recoveryProof.findUnique({where:{id:nonce}});
        if (phone !== undefined && (typeof phone !== 'string' || !/^\+?7\d{10}$/.test(phone))) {
            throw new BadRequestException('Введите номер телефона аккаунта InterCity');
        }
        const owners = !userId && preview?.verifiedSubject
            ? await this.providerOwners(this.prisma, provider, preview.verifiedSubject, phone) : [];
        const lockUserId = userId || (owners.length === 1 ? owners[0].userId : undefined);
        return this.prisma.$transaction(async tx => {
            if(lockUserId)await tx.$executeRaw`SELECT id FROM "User" WHERE id=${lockUserId} FOR UPDATE`;
            await tx.$executeRaw`SELECT id FROM "RecoveryProof" WHERE id=${nonce} FOR UPDATE`;
            const proof = await tx.recoveryProof.findUnique({where:{id:nonce}});
            if (!proof || proof.expiresAt<=new Date() || proof.ticketHash!==createHash('sha256').update(ticket).digest('hex') || proof.provider!==provider || proof.userId!==(userId||null)) throw new BadRequestException('Начните вход заново');
            if(proof.status==='CANCELLED') throw new BadRequestException('Подтверждение отменено. Начните вход заново');
            if(proof.status==='FAILED') throw new BadRequestException('Провайдер не подтвердил вход. Попробуйте ещё раз');
            if(!proof.verifiedSubject) return {pending:true};
            const subject=proof.verifiedSubject;
            await lockProviderIdentity(tx, provider, subject);
            if (proof.purpose !== (userId?'LINK':'RECOVER') || proof.userId !== (userId || null) || proof.provider !== provider)
                throw new BadRequestException('Начните подтверждение заново');
            if (userId) {
                const user = await tx.user.findUniqueOrThrow({where:{id:userId}});
                if (user.blockedAt) throw new UnauthorizedException('Повторите вход в InterCity');
                if (user.authVersion !== proof.authVersion) throw new BadRequestException('Начните подтверждение заново');
                if(proof.status==='COMPLETED') {
                    const link=await tx.recoveryIdentity.findUnique({where:{provider_subject_userId:{provider,subject,userId}}});
                    if(link?.userId===userId)return {linked:true};
                    throw new BadRequestException('Начните подтверждение заново');
                }
                const attached=provider === 'GOOGLE' ? await tx.recoveryIdentity.findFirst({where:{provider,subject}}) : null;
                if(attached && attached.userId!==userId) {
                    const owner=await tx.user.findUnique({where:{id:attached.userId}});
                    if(owner && !owner.phone.startsWith('erased:'))throw new ConflictException('Этот аккаунт уже привязан к другому пользователю');
                    await tx.recoveryIdentity.delete({where:{userId_provider:{userId:attached.userId,provider}}});
                }
                const existing=await tx.recoveryIdentity.findUnique({where:{userId_provider:{userId,provider}}});
                if(existing && existing.subject!==subject)throw new ConflictException('Сначала отключите текущий аккаунт этого сервиса');
                await tx.recoveryIdentity.upsert({where:{userId_provider:{userId,provider}},create:{userId,provider,subject,providerTokenCiphertext:proof.providerTokenCiphertext},update:{providerTokenCiphertext:proof.providerTokenCiphertext??undefined}});
                await tx.recoveryProof.update({where:{id:nonce},data:{status:'COMPLETED',providerTokenCiphertext:null}});
                return { linked:true };
            }
            const verifiedOwners = await this.providerOwners(tx, provider, subject, phone);
            if (verifiedOwners.length > 1) throw new BadRequestException('Для этого Apple ID укажите номер аккаунта InterCity. Обновите приложение, если номер нельзя выбрать.');
            const identity = verifiedOwners[0];
            const user = identity && await tx.user.findUnique({where:{id:identity.userId}});
            if (!user || user.blockedAt || user.role === 'ADMIN' || user.phone.startsWith('erased:')) throw new UnauthorizedException('Этот способ восстановления недоступен');
            if(!lockUserId)return {pending:true};
            if(user.id!==lockUserId)throw new BadRequestException('Начните подтверждение заново');
            if(proof.status==='COMPLETED') {
                if(proof.resultUserId!==user.id||proof.resultAuthVersion!==user.authVersion)throw new BadRequestException('Начните подтверждение заново');
                const grant=this.providerGrant(nonce,proof.ticketHash,user.id,user.authVersion);
                const stored=await tx.recoveryProof.findUnique({where:{id:createHash('sha256').update(grant).digest('hex')}});
                if(stored?.purpose!=='PASSWORD'||stored.expiresAt<=new Date())throw new BadRequestException('Начните подтверждение заново');
                return {grant};
            }
            if(proof.providerTokenCiphertext) await tx.recoveryIdentity.update({where:{userId_provider:{userId:user.id,provider}},data:{providerTokenCiphertext:proof.providerTokenCiphertext}});
            const grant = this.providerGrant(nonce,proof.ticketHash,user.id,user.authVersion);
            await tx.recoveryProof.create({data:{id:createHash('sha256').update(grant).digest('hex'),provider,purpose:'PASSWORD',userId:user.id,authVersion:user.authVersion,expiresAt:new Date(Date.now()+300000)}});
            await tx.recoveryProof.update({where:{id:nonce},data:{status:'COMPLETED',providerTokenCiphertext:null,resultUserId:user.id,resultAuthVersion:user.authVersion}});
            return { grant };
        });
    }

    async unlinkProvider(userId:string,provider:string,password:string) {
        if(!['APPLE','GOOGLE'].includes(provider))throw new BadRequestException('Выберите Google или Apple');
        return this.prisma.$transaction(async tx=>{
            await tx.$executeRaw`SELECT id FROM "User" WHERE id=${userId} FOR UPDATE`;
            const user=await tx.user.findUniqueOrThrow({where:{id:userId}});
            if(typeof password!=='string'||!password||Buffer.byteLength(password)>72||!await bcrypt.compare(password,user.password))throw new BadRequestException('Неверный текущий пароль');
            const link=await tx.recoveryIdentity.findUnique({where:{userId_provider:{userId,provider}}});
            if (link) {
                await lockProviderIdentity(tx, provider, link.subject);
                await tx.recoveryIdentity.delete({where:{userId_provider:{userId,provider}}});
                await queueUnlinkedProviderRevocation(tx, provider, link.subject, link.providerTokenCiphertext);
            }
            return {unlinked:true};
        });
    }

    async completeRecovery(grant: string, password: string) {
        if (typeof grant!=='string' || !/^[0-9a-f]{64}$/.test(grant))
            throw new BadRequestException('Проверьте ссылку восстановления');
        if (!isValidNewPassword(password)) throw new BadRequestException(PASSWORD_LENGTH_MESSAGE);
        const id=createHash('sha256').update(grant).digest('hex');
        const preview=await this.prisma.recoveryProof.findUnique({where:{id}});
        if(!preview?.userId)throw new UnauthorizedException('Начните восстановление заново');
        return this.prisma.$transaction(async tx=>{
            await tx.$executeRaw`SELECT id FROM "User" WHERE id=${preview.userId} FOR UPDATE`;
            const proof=await tx.recoveryProof.findUnique({where:{id}});
            if (!proof?.userId || proof.authVersion===null || proof.purpose!=='PASSWORD' || !(await tx.recoveryProof.deleteMany({where:{id,expiresAt:{gt:new Date()}}})).count)
                throw new UnauthorizedException('Начните восстановление заново');
            const passwordHash=await bcrypt.hash(password,12);
            const change=await tx.user.updateMany({where:{id:proof.userId,authVersion:proof.authVersion,blockedAt:null,role:{not:'ADMIN'},NOT:{phone:{startsWith:'erased:'}}},data:{password:passwordHash,authVersion:{increment:1},mustChangePassword:false}});
            if (!change.count) throw new UnauthorizedException('Начните восстановление заново');
            const user=await tx.user.findUniqueOrThrow({where:{id:proof.userId}});
            await tx.refreshToken.deleteMany({where:{userId:user.id}});
            const sessionId=uuidv4();
            const tokens=this.sessionTokens(user,sessionId);
            await tx.refreshToken.create({data:{userId:user.id,token:tokens.refreshToken,sessionId,expiresAt:refreshSessionExpiry(user.role)}});
            return {...tokens,user:{id:user.id,phone:user.phone,role:user.role}};
        });
    }

    async resetPassword(dto: ResetPasswordDto) {
        throw new ForbiddenException('Восстановите пароль через WhatsApp, Google или Apple');
    }

    async changePassword(userId: string, current: string, next: string) {
        if (!isValidNewPassword(next)) throw new BadRequestException(PASSWORD_LENGTH_MESSAGE);
        const user = await this.prisma.user.findUnique({where:{id:userId}});
        if (!user || !await bcrypt.compare(current, user.password)) throw new UnauthorizedException('Неверный текущий пароль');
        if (next === current) throw new ForbiddenException('Новый пароль должен отличаться');
        await this.prisma.$transaction([
            this.prisma.user.update({where:{id:userId},data:{password:await bcrypt.hash(next,12),mustChangePassword:false,temporaryPasswordExpiresAt:null,authVersion:{increment:1}}}),
            this.prisma.refreshToken.deleteMany({where:{userId}}),
        ]);
        return this.generateTokens(user.id,user.phone,user.role);
    }

    async validateUser(userId: string) {
        const user = await this.prisma.user.findUnique({
            where: { id: userId },
            include: { wallet: true, city: true, driverProfile: true },
        });
        if (!user || user.blockedAt || user.phone.startsWith('erased:')) return null;
        const { password, ...safeUser } = user;
        return { ...safeUser, driverDocumentsRequired: false, identityRequired: false, refLink: this.buildReferralLink(user.refCode) };
    }

    async getReferralSummary(userId: string) {
        const user = await this.prisma.user.findUnique({ where: { id: userId }, select: { refCode: true } });
        if (!user) throw new UnauthorizedException('User not found');
        const invitedCount = await this.prisma.user.count({ where: { referredBy: user.refCode } });
        const amounts = await this.prisma.walletTransaction.groupBy({
            by: ['currency'], where: { wallet: { userId }, type: { in: ['REFERRAL_ORDER_BONUS','REFERRAL_INCOME'] }, direction: 'CREDIT' },
            _sum: { amount: true },
        });
        return { refCode: user.refCode, refLink: this.buildReferralLink(user.refCode), invitedCount,
            earned: { KZT: amounts.find(x => x.currency === 'KZT')?._sum.amount ?? 0,
                      RUB: amounts.find(x => x.currency === 'RUB')?._sum.amount ?? 0 } };
    }

    async savePushToken(userId: string, token: string, platform?: string) {
        await this.prisma.user.update({
            where: { id: userId },
            data: {
                pushToken: token,
                pushPlatform: platform || null,
                pushTokenUpdatedAt: new Date(),
            },
        });
        return { ok: true };
    }

    async updateCurrentUserCity(userId: string, cityId?: string | null) {
        const normalizedCityId = cityId?.trim() || null;
        if (normalizedCityId) {
            const city = await this.prisma.city.findFirst({
                where: { id: normalizedCityId, isActive: true },
                select: { id: true },
            });
            if (!city) {
                throw new NotFoundException('City not found');
            }
        }

        await this.prisma.user.update({
            where: { id: userId },
            data: { cityId: normalizedCityId },
        });

        return this.validateUser(userId);
    }

    private sessionTokens(account: SessionAccount, sessionId: string, existingRefreshToken?: string) {
        const accessToken = this.jwtService.sign(
            { sub: account.id, phone: account.phone, role: account.role, ver: account.authVersion, sid: sessionId },
            { secret: this.getRequiredSecret('JWT_SECRET'), expiresIn: '1d' }
        );
        const refreshToken = existingRefreshToken ?? this.jwtService.sign(
            { sub: account.id, type: 'refresh', jti: uuidv4(), ver: account.authVersion },
            { secret: this.getRequiredSecret('JWT_REFRESH_SECRET'), ...(account.role === 'ADMIN' ? { expiresIn: '90d' } : {}) }
        );
        return { accessToken, refreshToken };
    }

    private async generateTokens(userId: string, phone: string, role: string) {
        const account = await this.prisma.user.findUnique({ where: { id: userId }, select: { authVersion: true } });
        if (!account) throw new UnauthorizedException('Invalid account');
        const sessionId = uuidv4();
        const tokens = this.sessionTokens({ id: userId, phone, role, authVersion: account.authVersion }, sessionId);
        await this.prisma.$transaction([
            this.prisma.refreshToken.deleteMany({ where: { userId, expiresAt: { lte: new Date() } } }),
            this.prisma.refreshToken.create({ data: {
                userId, token: tokens.refreshToken, sessionId,
                expiresAt: refreshSessionExpiry(role),
            } }),
        ]);
        return tokens;
    }

    private getRequiredSecret(key: 'JWT_SECRET' | 'JWT_REFRESH_SECRET'): string {
        const value = this.configService.get<string>(key) || process.env[key];
        if (!value) {
            throw new UnauthorizedException(`${key} is not configured`);
        }
        return value;
    }

    private generateRefCode(): string {
        const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
        let code = '';
        for (let i = 0; i < 6; i++) {
            code += chars.charAt(Math.floor(Math.random() * chars.length));
        }
        return code;
    }

    private async generateUniqueRefCode(): Promise<string> {
        for (let attempt = 0; attempt < 8; attempt++) {
            const code = this.generateRefCode();
            const existing = await this.prisma.user.findUnique({
                where: { refCode: code },
                select: { id: true },
            });
            if (!existing) return code;
        }
        return uuidv4().replace(/-/g, '').slice(0, 8).toUpperCase();
    }

    private generatePublicId(): string {
        return String(10000000 + Math.floor(Math.random() * 90000000));
    }

    private async generateUniquePublicId(): Promise<string> {
        for (let attempt = 0; attempt < 12; attempt++) {
            const publicId = this.generatePublicId();
            const existing = await this.prisma.user.findUnique({
                where: { publicId },
                select: { id: true },
            });
            if (!existing) return publicId;
        }
        return `${Date.now()}${Math.floor(Math.random() * 1000)}`;
    }

    private normalizeReferralCode(raw?: string | null): string | null {
        const value = (raw || '').trim();
        if (!value) return null;
        const queryRef = value.match(/[?&](?:ref|referral|referralCode)=([A-Za-z0-9]+)/i)?.[1];
        const pathRef = value.match(/\/ref\/([A-Za-z0-9]+)/i)?.[1];
        const normalized = (queryRef || pathRef || value).replace(/[^A-Za-z0-9]/g, '').toUpperCase();
        return normalized.length > 0 ? normalized : null;
    }

    private buildReferralLink(refCode: string): string {
        let baseUrl = (
            this.configService.get<string>('PUBLIC_WEB_URL') ||
            process.env.PUBLIC_WEB_URL ||
            'https://intercity.89-207-255-27.sslip.io'
        ).replace(/\/+$/, '');
        if (baseUrl === 'https://inter-city-pkzpps.web.app') baseUrl = 'https://intercity.89-207-255-27.sslip.io';
        return `${baseUrl}/ref/${refCode}`;
    }
}
