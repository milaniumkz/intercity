import { Controller, Get, UseGuards } from '@nestjs/common';
import { JwtAuthGuard } from '../auth/jwt-auth.guard';

@Controller('auth/identity')
export class IdentityController {
  @Get('status')
  @UseGuards(JwtAuthGuard)
  status() {
    return { enabled: false, required: false, driverConsent: false };
  }
}
