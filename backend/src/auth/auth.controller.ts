import { PASSWORD_MIN_LENGTH } from './password-policy';
import { AccountDeletionService } from './account-deletion.service';
import { IsString, MinLength, MaxLength } from 'class-validator';
class ChangePasswordDto { @IsString() @MinLength(1) @MaxLength(72) currentPassword: string; @IsString() @MinLength(PASSWORD_MIN_LENGTH) @MaxLength(72) newPassword: string; }
class DeleteOwnAccountDto { @IsString() @MinLength(1) password: string; }
import { Controller, Query, Post, Body, Get, UseGuards, Request, Patch, Res, Header } from '@nestjs/common';
import { recoveryProviderAvailability } from './recovery-provider';
import { recoveryCallbackPage } from './recovery-callback-page';
import { ApiTags, ApiOperation, ApiBearerAuth } from '@nestjs/swagger';
import { AuthService } from './auth.service';
import { RegisterDto, LoginDto, RefreshTokenDto, ResetPasswordDto, SavePushTokenDto, UpdateMyCityDto } from './dto/auth.dto';
import { JwtAuthGuard } from './jwt-auth.guard';

@ApiTags('auth')
@Controller('auth')
export class AuthController {
    constructor(private authService: AuthService, private accountDeletion: AccountDeletionService) { }

    @Post('register')
    @ApiOperation({ summary: 'Register new user' })
    async register(@Body() dto: RegisterDto) {
        return this.authService.register(dto);
    }

    @Post('login')
    @ApiOperation({ summary: 'Login user' })
    async login(@Body() dto: LoginDto, @Request() req) {
        const result = await this.authService.login(dto);
        req.techUserId=result.user.id;
        return result;
    }

    @Post('admin/login')
    async adminLogin(@Body() dto: LoginDto, @Request() req) {
        const result = await this.authService.login(dto, true);
        req.techUserId = result.user.id;
        return result;
    }

    @Post('refresh')
    @ApiOperation({ summary: 'Refresh access token' })
    async refresh(@Body() dto: RefreshTokenDto) {
        return this.authService.refreshToken(dto.refreshToken, dto.retryToken);
    }

    @Post('logout')
    @ApiOperation({ summary: 'Revoke this device session' })
    async logout(@Body() dto: RefreshTokenDto) {
        return this.authService.logout(dto.refreshToken, dto.retryToken);
    }

    @UseGuards(JwtAuthGuard)
    @Get('recovery/links')
    listRecoveryLinks(@Request() req) { return this.authService.recoveryLinks(req.user.sub); }

    @Post('recovery/whatsapp/start')
    whatsappCode(@Body('phone') phone:string) {return this.authService.requestWhatsappCode(phone);}

    @Post('recovery/whatsapp/verify')
    whatsappVerify(@Body() b:any) {return this.authService.verifyWhatsappCode(b.challenge,b.code);}

    @Post('recovery/admin-request')
    requestRecoveryHelp(@Body('phone') phone: string) {
        return this.authService.requestRecoveryHelp(phone);
    }

    @Get('recovery/providers')
    providers() { return {available: recoveryProviderAvailability()}; }

    private async callbackPage(state:string,code:string,error:string,res:any) {
        const outcome=await this.authService.providerCallback(state,code,error);
        const page=recoveryCallbackPage(outcome.status);
        res.setHeader('Content-Type','text/html; charset=utf-8');
        res.setHeader('Cache-Control','no-store');
        res.setHeader('Referrer-Policy','no-referrer');
        res.setHeader('Content-Security-Policy',page.csp);
        return page.html;
    }

    @Get('recovery/callback')
    googleCallback(@Query('state') state:string,@Query('code') code:string,@Query('error') error:string,@Res({passthrough:true}) res:any) {return this.callbackPage(state,code,error,res);}
    @Post('recovery/callback')
    appleCallback(@Body('state') state:string,@Body('code') code:string,@Body('error') error:string,@Res({passthrough:true}) res:any) {return this.callbackPage(state,code,error,res);}

    @Post('recovery/browser/complete')
    @Header('Cache-Control','no-store')
    browserComplete(@Body() b:any) { return this.authService.providerCallback(b.state,b.code,b.error); }

    @Post('recovery/provider/start')
    startRecovery(@Body('provider') provider:string) { return this.authService.startProvider(provider); }

    @Post('recovery/provider/verify')
    verifyRecovery(@Body() b:any) { return this.authService.finishProvider(b.provider,b.nonce,b.ticket,undefined,b.phone); }

    @UseGuards(JwtAuthGuard)
    @Post('recovery/link/start')
    startLink(@Request() req,@Body('provider') provider:string) { return this.authService.startProvider(provider,req.user.sub); }

    @UseGuards(JwtAuthGuard)
    @Post('recovery/link/verify')
    verifyLink(@Request() req,@Body() b:any) { return this.authService.finishProvider(b.provider,b.nonce,b.ticket,req.user.sub); }

    @UseGuards(JwtAuthGuard)
    @Post('recovery/link/unlink')
    unlink(@Request() req,@Body() b:any) {return this.authService.unlinkProvider(req.user.sub,b.provider,b.password);}

    @Post('recovery/password')
    completeRecovery(@Body() b:any) { return this.authService.completeRecovery(b.grant,b.password); }

    @Post('reset-password')
    @ApiOperation({ summary: 'Reset password by phone' })
    async resetPassword(@Body() dto: ResetPasswordDto) {
        return this.authService.resetPassword(dto);
    }

    @Post('change-password')
    @UseGuards(JwtAuthGuard)
    changePassword(@Request() req, @Body() dto: ChangePasswordDto) { return this.authService.changePassword(req.user.sub,dto.currentPassword,dto.newPassword); }

    @Post('delete-account')
    @UseGuards(JwtAuthGuard)
    @ApiBearerAuth()
    async deleteAccount(@Request() req, @Body() dto: DeleteOwnAccountDto) {
        return this.accountDeletion.deleteOwnAccount(req.user.sub, dto.password);
    }

    @Get('me')
    @UseGuards(JwtAuthGuard)
    @ApiBearerAuth()
    @ApiOperation({ summary: 'Get current user' })
    async me(@Request() req) {
        return this.authService.validateUser(req.user.sub);
    }

    @Get('referral-validity')
    async referralValidity(@Query('code') code:string){return this.authService.referralValidity(String(code||''));}

    @Get('referral')
    @UseGuards(JwtAuthGuard)
    @ApiBearerAuth()
    async referral(@Request() req) { return this.authService.getReferralSummary(req.user.sub); }

    @Post('push-token')
    @UseGuards(JwtAuthGuard)
    @ApiBearerAuth()
    @ApiOperation({ summary: 'Save/update user push token' })
    async savePushToken(@Request() req, @Body() dto: SavePushTokenDto) {
        return this.authService.savePushToken(req.user.sub, dto.token, dto.platform);
    }

    @Patch('me/city')
    @UseGuards(JwtAuthGuard)
    @ApiBearerAuth()
    @ApiOperation({ summary: 'Update current user city' })
    async updateMyCity(@Request() req, @Body() dto: UpdateMyCityDto) {
        return this.authService.updateCurrentUserCity(req.user.sub, dto.cityId);
    }
}
