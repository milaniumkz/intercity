import { PrismaService } from '../prisma.service';
import { GreetingService } from './greeting.service';

// Never emit operator results into public Actions output.
async function main(){
    if(process.argv.length!==2||process.env.GITHUB_ACTIONS||process.stdout.isTTY)throw Error();
    const db=new PrismaService();
    try{
        const report=await new GreetingService(db,null,null).operatorReport();
        process.stdout.write(JSON.stringify(report)+'\n');
    }finally{await db.$disconnect();}
}
if(require.main===module)main().catch(()=>{process.stderr.write('Read-only report denied or unavailable.\n');process.exitCode=1;});
