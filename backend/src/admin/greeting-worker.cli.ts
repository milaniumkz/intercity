import { PrismaService } from '../prisma.service';
import { PushService } from '../notifications/push.service';
import { GreetingService } from './greeting.service';
import { NotificationDispatchService } from './notification-dispatch.service';
import { policy,endOfSchedule } from './greeting-operator';
import { setTimeout as sleep } from 'node:timers/promises';

// Dedicated process. Neither Nest bootstrap nor the generic retry queue is started.
async function main(){
    if(process.argv.length!==2||process.env.NY2027_ENABLED!=='1')throw Error();
    const expected=policy();
    const db=new PrismaService();
    const dispatch=new NotificationDispatchService(db,null,new PushService(db));
    const service=new GreetingService(db,null,dispatch);
    let stop=false;
    const halt=()=>{stop=true;process.env.NY2027_ENABLED='0';};
    process.once('SIGTERM',halt);
    process.once('SIGINT',halt);
    try{
        while(!stop){
            const [row]=await db.$queryRaw<{now:Date}[]>`SELECT clock_timestamp() AS now`;
            if(+row.now>endOfSchedule+60000)break;
            const grant=await db.greetingAuthorization.findUnique({where:{runId:expected.run_id}});
            if(grant?.revokedAt)break;
            if(grant)await service.tick();
            await sleep(1000);
        }
    }finally{await db.$disconnect();}
}
if(require.main===module)main().catch(()=>{process.stderr.write('Greeting worker stopped. Inspect authorization and receipts.\n');process.exitCode=1;});
