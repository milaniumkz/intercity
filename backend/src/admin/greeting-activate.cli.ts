import { PrismaService } from '../prisma.service';
import { GreetingService } from './greeting.service';

// Stdin only, deployed behind a fixed-command broker. No actor or message arguments.
async function main(){
    if(process.argv.length!==2||process.stdin.isTTY)throw Error();
    let assertion='';
    for await (const chunk of process.stdin){
        assertion+=chunk;
        if(assertion.length>16384)throw Error();
    }
    const db=new PrismaService();
    try{
        const ids=await new GreetingService(db,null,null).activateOperator(assertion.trim());
        process.stdout.write(JSON.stringify({created:ids.length})+'\n');
    }finally{await db.$disconnect();}
}
if(require.main===module)main().catch(()=>{process.stderr.write('Activation refused or uncertain. Check audit before any further action.\n');process.exitCode=1;});
