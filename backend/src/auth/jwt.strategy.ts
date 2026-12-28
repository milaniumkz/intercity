import { Injectable, UnauthorizedException } from '@nestjs/common';
import { PassportStrategy } from '@nestjs/passport';
import { ExtractJwt, Strategy } from 'passport-jwt';
import { ConfigService } from '@nestjs/config';
import { AuthService } from './auth.service';

@Injectable()
export class JwtStrategy extends PassportStrategy(Strategy) {
    constructor(
        private configService: ConfigService,
        private authService: AuthService,
    ) {
        const secret = configService.get<string>('JWT_SECRET') || process.env.JWT_SECRET;
        if (!secret) {
            throw new Error('JWT_SECRET is required');
        }
        super({
            jwtFromRequest: ExtractJwt.fromExtractors([
                ExtractJwt.fromAuthHeaderAsBearerToken(),
                (request) => request?.query?.access_token || request?.query?.token || null,
            ]),
            ignoreExpiration: false,
            secretOrKey: secret,
        });
    }

    async validate(payload: any) {
        // A refresh credential is never an access JWT (even if a
        // misconfigured installation happens to use the same signing key).
        if (payload.type === 'refresh') throw new UnauthorizedException();
        const user = await this.authService.validateUser(payload.sub);
        if (!user || (payload.ver ?? 0) !== user.authVersion) {
            throw new UnauthorizedException();
        }
        // Legacy access tokens without sid continue their existing short
        // lifetime; new ones are invalidated immediately by device logout.
        if (payload.sid !== undefined && !await this.authService.isSessionActive(user.id, payload.sid)) {
            throw new UnauthorizedException();
        }
        if (user.mustChangePassword && user.temporaryPasswordExpiresAt && user.temporaryPasswordExpiresAt <= new Date()) {
            throw new UnauthorizedException('Срок временного пароля истёк');
        }
        return {...payload, role:user.role, mustChangePassword:user.mustChangePassword,identityRequired:user.identityRequired,driverDocumentsRequired:user.driverDocumentsRequired};
    }
}
