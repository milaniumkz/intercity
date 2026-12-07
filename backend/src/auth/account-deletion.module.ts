import {Module} from '@nestjs/common';
import {PrismaModule} from '../prisma.module';
import {AccountDeletionService} from './account-deletion.service';
import {RecoveryRevocationService} from './recovery-revocation.service';
@Module({imports:[PrismaModule],providers:[AccountDeletionService,RecoveryRevocationService],exports:[AccountDeletionService]})
export class AccountDeletionModule {}
