import {AccountDeletionModule} from './account-deletion.module';
import { IdentityModule } from '../identity/identity.module';
import { Module } from '@nestjs/common';
import { JwtModule } from '@nestjs/jwt';
import { PassportModule } from '@nestjs/passport';
import { ConfigModule, ConfigService } from '@nestjs/config';
import { AuthService } from './auth.service';
import { AuthController } from './auth.controller';
import { MeController } from './me.controller';
import { JwtStrategy } from './jwt.strategy';
import { UsersModule } from '../users/users.module';
import { GeoModule } from '../geo/geo.module';

@Module({
    imports: [
        IdentityModule,
        AccountDeletionModule,
        PassportModule.register({ defaultStrategy: 'jwt' }),
        JwtModule.registerAsync({
            imports: [ConfigModule],
            inject: [ConfigService],
            useFactory: (config: ConfigService) => ({
                secret: config.get('JWT_SECRET'),
                // Each token explicitly selects its own lifetime in AuthService.
            }),
        }),
        UsersModule,
        GeoModule,
    ],
    controllers: [AuthController, MeController],
    providers: [AuthService, JwtStrategy],
    exports: [AuthService],
})
export class AuthModule { }
