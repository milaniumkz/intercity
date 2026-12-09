import { DriverPaymentDetailsDto } from './dto/driver.dto';
import { ForbiddenException, NotFoundException, Res } from '@nestjs/common';
import { TechnicalService } from '../technical/technical.service';
import { Controller, Post, Get, Body, Param, Query, UseGuards, Request, UploadedFile, UseInterceptors } from '@nestjs/common';
import { FileInterceptor } from '@nestjs/platform-express';
import { ApiTags, ApiOperation, ApiBearerAuth } from '@nestjs/swagger';
import { DriverService } from './driver.service';
import { DriverEarningsService } from './driver-earnings.service';
import { JwtAuthGuard } from '../auth/jwt-auth.guard';
import {
    CreateDriverProfileDto,
    UpdateDriverServiceModesDto,
    UpdateLocationDto,
    SetOnlineDto,
    DriverDocsUploadUrlDto,
    CompleteDriverDocsDto,
    DriverIntercityRouteDto,
    PromoteDriverRouteDto,
} from './dto/driver.dto';

@ApiTags('driver')
@Controller('driver')
@UseGuards(JwtAuthGuard)
@ApiBearerAuth()
export class DriverController {
    constructor(private driverService: DriverService, private earningsService: DriverEarningsService, private technicalService: TechnicalService) { }

    @Get('earnings')
    @ApiOperation({ summary: 'My monthly trip earnings, actual commissions and social payments' })
    earnings(@Request() req, @Query('period') period?: string, @Query('currency') currency?: string) {
        return this.earningsService.summary(req.user.sub, period, currency);
    }

    @Post('profile')
    @ApiOperation({ summary: 'Create/update driver profile' })
    async createProfile(@Request() req, @Body() dto: CreateDriverProfileDto) {
        return this.driverService.createProfile(req.user.sub, dto);
    }

    @Post('profile/service-modes')
    @ApiOperation({ summary: 'Update accepted order types without changing driver verification' })
    updateServiceModes(@Request() req, @Body() dto: UpdateDriverServiceModesDto) {
        return this.driverService.updateServiceModes(req.user.sub, dto);
    }

    @Get('profile/payment-details')
    getPaymentDetails(@Request() req) {
        return this.driverService.getPaymentDetails(req.user.sub);
    }

    @Post('profile/payment-details')
    updatePaymentDetails(@Request() req, @Body() dto: DriverPaymentDetailsDto) {
        return this.driverService.updatePaymentDetails(req.user.sub, dto);
    }

    @Post('location')
    @ApiOperation({ summary: 'Update driver location' })
    async updateLocation(@Request() req, @Body() dto: UpdateLocationDto) {
        return this.driverService.updateLocation(req.user.sub, dto);
    }

    @Post('online')
    @ApiOperation({ summary: 'Set driver online status' })
    async setOnline(@Request() req, @Body() dto: SetOnlineDto) {
        return this.driverService.setOnline(req.user.sub, dto);
    }

    @Get('profile')
    @ApiOperation({ summary: 'Get my driver profile' })
    async getMyProfile(@Request() req) {
        const profile = await this.driverService.getMyProfile(req.user.sub);
        if (!profile) throw new NotFoundException('Анкета водителя ещё не создана');
        return profile;
    }

    @Get('runtime-settings')
    @ApiOperation({ summary: 'Get runtime settings for driver app' })
    async getRuntimeSettings(@Request() req) {
        await this.driverService.getMyProfile(req.user.sub);
        return this.driverService.getRuntimeSettings();
    }

    @Get('orders/active')
    async getActiveOrder(@Request() req) {
        return this.driverService.getActiveOrder(req.user.sub);
    }

    @Get('orders/nearby')
    @ApiOperation({ summary: 'Get nearby orders' })
    async getNearbyOrders(@Request() req) {
        return this.driverService.getNearbyOrders(req.user.sub);
    }

    @Get('orders/auction')
    @ApiOperation({ summary: 'List available city auctions for the online driver' })
    auctionOrders(@Request() req) {
        return this.driverService.getNearbyOrders(req.user.sub, true);
    }

    @Get('intercity/matching')
    @ApiOperation({ summary: 'Get open passenger requests matching registered driver routes' })
    async getMatchingIntercityRequests(@Request() req) {
        return this.driverService.getMatchingIntercityRequests(req.user.sub);
    }

    @Get('intercity/active')
    @ApiOperation({ summary: 'Get active intercity work for driver' })
    async getActiveIntercity(@Request() req) {
        return this.driverService.getActiveIntercity(req.user.sub);
    }

    @Get('intercity/routes')
    @ApiOperation({ summary: 'Get driver intercity route applications' })
    async getIntercityRoutes(@Request() req) {
        return this.driverService.getIntercityRoutes(req.user.sub);
    }

    @Post('intercity/routes')
    @ApiOperation({ summary: 'Apply for an intercity route' })
    async addIntercityRoute(@Request() req, @Body() dto: DriverIntercityRouteDto) {
        return this.driverService.addIntercityRoute(req.user.sub, dto);
    }

    @Post('intercity/routes/:id/promote')
    @ApiOperation({ summary: 'Purchase route priority for the configured duration' })
    async promoteIntercityRoute(@Request() req, @Param('id') id: string, @Body() dto: PromoteDriverRouteDto) {
        return this.driverService.promoteIntercityRoute(req.user.sub,id,dto);
    }

    @Post('intercity/routes/:id/delete')
    @ApiOperation({ summary: 'Disable driver intercity route application' })
    async deleteIntercityRoute(@Request() req, @Param('id') id: string) {
        return this.driverService.deleteIntercityRoute(req.user.sub, id);
    }

    @Post('orders/:id/accept')
    @ApiOperation({ summary: 'Accept order' })
    async acceptOrder(@Request() req, @Param('id') id: string) {
        return this.driverService.acceptOrder(req.user.sub, id);
    }

    @Post('orders/:id/reject')
    @ApiOperation({ summary: 'Reject order (with activity penalty)' })
    async rejectOrder(@Request() req, @Param('id') id: string) {
        return this.driverService.rejectOrder(req.user.sub, id);
    }

    @Post('docs/upload-url')
    @ApiOperation({ summary: 'Get document upload URL' })
    async getUploadUrl(@Request() req, @Body() body: DriverDocsUploadUrlDto) {
        return this.driverService.getUploadUrl(req.user.sub, body);
    }

    @Post('docs/upload')
    @UseInterceptors(FileInterceptor('file', {limits:{fileSize:10*1024*1024,files:1,fields:5}}))
    @ApiOperation({ summary: 'Upload driver document' })
    async uploadDoc(@Request() req, @Body() body: DriverDocsUploadUrlDto, @UploadedFile() file: any) {
        return this.driverService.uploadDoc(req.user.sub, body?.docType, file);
    }

    @Get('docs/files/:id')
    async document(@Request() req, @Param('id') id:string, @Res() res:any) {
        const file=await this.technicalService.prisma.techFile.findUnique({where:{id}});
        if (!file || file.verdict==='REJECT' || (file.userId!==req.user.sub && req.user.role!=='ADMIN')) throw new ForbiddenException('Нет доступа к документу');
        await this.technicalService.audit('app:'+req.user.sub,'file.original.view',id);
        const {row,buffer}=await this.technicalService.fileBytes(id);
        res.setHeader('Cache-Control','no-store');res.setHeader('Content-Type',row.mime);res.setHeader('X-Content-Type-Options','nosniff');res.send(buffer);
    }

    @Post('docs/complete')
    @ApiOperation({ summary: 'Complete document upload' })
    async completeDocs(@Request() req, @Body() body: CompleteDriverDocsDto) {
        return this.driverService.completeDocs(req.user.sub, body);
    }
}
