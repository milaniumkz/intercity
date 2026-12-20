import { RealtimeModule } from '../realtime/realtime.module';
import { Module } from '@nestjs/common';
import { GeoModule } from '../geo/geo.module';
import { IntercityService } from './intercity.service';
import { IntercityController } from './intercity.controller';
import { IntercityOriginDispatchService } from './intercity-origin-dispatch.service';

@Module({
    imports: [GeoModule, RealtimeModule],
    controllers: [IntercityController],
    providers: [IntercityService, IntercityOriginDispatchService],
    exports: [IntercityService],
})
export class IntercityModule { }
