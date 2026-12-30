import { Injectable, ConflictException, ForbiddenException, OnApplicationBootstrap, OnModuleDestroy } from '@nestjs/common';
import { createHash } from 'node:crypto';
import { Prisma, GreetingWindow } from '@prisma/client';
import { PrismaService } from '../prisma.service';
import { AdminService } from './admin.service';
import { NotificationDispatchService } from './notification-dispatch.service';
import { campaignRecipients,campaignTargeting } from './campaign-audience';
import { windows,deadline,midnight,messages } from './greeting-plan';

const digest=(value:string)=>createHash('sha256').update(value).digest('hex');
type Person={id:string,role:string,driver:boolean,device:string|null,countryCode:string|null,name:string|null,lat:number,lng:number};
type Scope=Pick<GreetingWindow,'purpose'|'due'>;
function selected(p:Person,w:Scope) {
    return ['KZ','RU'].includes(p.countryCode) && (w.purpose==='pre'||midnight(p)===+w.due);
}
function counts(users:Person[]) {
    const drivers=users.filter(p=>p.driver||p.role==='DRIVER').length;
    const tokens=users.map(p=>p.device).filter(Boolean);
    return {users:users.length,drivers,passengers:users.length-drivers,
        overlap:users.filter(p=>p.role==='PASSENGER'&&p.driver).length,
        devices:new Set(tokens).size,shared:tokens.length-new Set(tokens).size,
        missing:users.length-tokens.length};
}
const historyFilter={OR:messages.flatMap(([title,body])=>[{title},{body}])};
@Injectable()
export class GreetingService implements OnApplicationBootstrap,OnModuleDestroy {
    private timer?:ReturnType<typeof setInterval>;
    private busy=false;
    constructor(private db:PrismaService,private admin:AdminService,private dispatch:NotificationDispatchService){}
    onApplicationBootstrap(){
        if(process.env.NY2027_ENABLED!=='1'||process.env.NODE_ENV==='test') return;
        const run=()=>void this.tick().catch(()=>console.error('NY2027 worker failed'));
        this.timer=setInterval(run,2000);
        this.timer.unref();
        run();
    }
    onModuleDestroy(){clearInterval(this.timer);}
    private async clock(tx:Prisma.TransactionClient=this.db){
        const [row]=await tx.$queryRaw<{now:Date}[]>`SELECT clock_timestamp() AS now`;
        return row.now;
    }
    private async permitted(actor:string,manage:boolean){
        if(!actor) return false;
        const user=await this.db.user.findFirst({where:{id:actor,role:'ADMIN',blockedAt:null,NOT:{phone:{startsWith:'erased:'}}},select:{id:true}});
        return !!user && await this.admin.adminHasPermission(actor,'notifications.view',true)
            && (!manage||await this.admin.adminHasPermission(actor,'notifications.manage',true));
    }
    private async people(tx:Prisma.TransactionClient,userId?:string){
        const from=campaignRecipients(campaignTargeting({audience:'ALL'}));
        return tx.$queryRaw<Person[]>(Prisma.sql`
            SELECT u.id,u.role::text,driver.id IS NOT NULL AS driver,
              NULLIF(BTRIM(u."pushToken"),'') AS device,c."countryCode",c.name,c.lat,c.lng
            ${from} AND u.role IN ('PASSENGER','DRIVER')
            ${userId?Prisma.sql`AND u.id=${userId}`:Prisma.empty}
            ORDER BY u.id`);
    }
    private async snapshot(tx:Prisma.TransactionClient){
        const now=await this.clock(tx);
        const people=await this.people(tx);
        const existing=await tx.notificationCampaign.findMany({where:historyFilter,
            select:{id:true,sentAt:true,createdAt:true,audience:true,greeting:{select:{slot:true}},dispatchJobs:{select:{status:true,successCount:true,failCount:true}}},orderBy:{id:'asc'}});
        const slots=windows(now).map(w=>({...w,...counts(people.filter(p=>selected(p,w)))}));
        const unknown=people.filter(p=>!p.countryCode||(['RU','KZ'].includes(p.countryCode)&&midnight(p)===null));
        const revision=digest(JSON.stringify([messages,people,existing,slots.map(s=>s.slot)]));
        return {now,revision,existing,slots,unknown:counts(unknown),
            countries:['KZ','RU'].map(cc=>({cc,...counts(people.filter(p=>p.countryCode===cc))}))};
    }
    async report(actor:string){
        if(!await this.permitted(actor,false))throw new ForbiddenException();
        return this.db.$transaction(async tx=>{
            await tx.$executeRaw`SET TRANSACTION READ ONLY`;
            const snapshot=await this.snapshot(tx);
            const rows=await tx.greetingWindow.findMany({orderBy:{due:'asc'}});
            const people=rows.length?await this.people(tx):[];
            const saved=rows.map(w=>({...w,currentAudience:counts(people.filter(p=>selected(p,w))),
                status:w.closedAt?'CLOSED':+snapshot.now<+w.due?'PLANNED':+snapshot.now<deadline(w)?'OPEN':'EXPIRED',
                expiresAt:new Date(deadline(w))}));
            const totals=await tx.greetingAttempt.groupBy({by:['slot','state'],_count:true});
            const observed=await tx.adminAuditLog.findMany({where:{action:'notification.greeting.open',targetId:{in:rows.map(x=>x.campaignId)}},
                select:{targetId:true,createdAt:true,details:true}});
            return {...snapshot,observed,slots:saved.length?[]:snapshot.slots,saved,totals};
        },{isolationLevel:'RepeatableRead'});
    }
    async activate(actor:string,revision:string){
        if(process.env.NY2027_ENABLED!=='1'||!await this.permitted(actor,true)) throw new ForbiddenException();
        return this.db.$transaction(async tx=>{
            await tx.$executeRaw`LOCK TABLE "NotificationCampaign" IN SHARE ROW EXCLUSIVE MODE`;
            const snapshot=await this.snapshot(tx);
            if(!snapshot.slots.length||snapshot.existing.length||snapshot.revision!==revision||await tx.greetingWindow.count())
                throw new ConflictException('Обновите предпросмотр и проверьте историю');
            const ids:string[]=[];
            for(const {slot,purpose,localDate,due} of snapshot.slots){
                const [title,body]=messages[purpose==='pre'?0:1];
                const campaign=await tx.notificationCampaign.create({data:{
                    title,body,audience:'ALL',createdById:actor,// Never let a legacy dispatcher interpret a managed window as unfiltered ALL.
                    targeting:{managedSlot:slot,countries:['RU','KZ'],cityIds:['ny2027-no-legacy-dispatch']},
                    greeting:{create:{slot,purpose,localDate,due}}
                }});
                ids.push(campaign.id);
            }
            await tx.adminAuditLog.create({data:{adminId:actor,action:'notification.greeting.activate',details:{revision,ids}}});
            return ids;
        });
    }
    private async live(w:GreetingWindow){
        const now=await this.clock();
        return +now>=+w.due&&+now<deadline(w);
    }
    private async attempt(w:GreetingWindow,p:Person,actor:string){
        if(!p.device||!await this.live(w)) return;
        const {slot,purpose,localDate}=w;
        const deviceHash=digest(p.device);
        const key={purpose,localDate,userId:p.id};
        const inserted=await this.db.greetingAttempt.createMany({data:[{...key,slot,deviceHash}],skipDuplicates:true});
        if(!inserted.count)return;
        // A crash leaves UNKNOWN. Never retry a claim, even after a change of city or token.
        const allowed=async()=>{
            const [fresh]=await this.people(this.db,p.id);
            if(!fresh||!selected(fresh,w)||fresh.device!==p.device||!await this.permitted(actor,true)) return false;
            const [owners]=await this.db.$queryRaw<{n:number}[]>`SELECT count(*)::int n FROM "User" WHERE BTRIM("pushToken")=${p.device}`;
            return owners.n===1 && await this.live(w);
        };
        const [title,body]=messages[purpose==='pre'?0:1];
        const state=await this.dispatch.sendGreetingOnce(p.device,title,body,allowed).catch(()=>'UNKNOWN');
        await this.db.greetingAttempt.update({where:{purpose_localDate_userId:key},data:{state,finishedAt:await this.clock()}});
    }
    async tick(){
        if(this.busy||process.env.NY2027_ENABLED!=='1')return;
        this.busy=true;
        try{
            const now=await this.clock();
            const due=await this.db.greetingWindow.findMany({where:{due:{lte:now},closedAt:null},include:{campaign:true}});
            for(const w of due){
                if(+now>=deadline(w)){
                    // Wait for the last in-flight HTTP timeout before publishing final campaign totals.
                    if(+now<deadline(w)+15000)continue;
                    const accepted=await this.db.greetingAttempt.findFirst({where:{slot:w.slot,state:'ACCEPTED'},orderBy:{finishedAt:'asc'}});
                    const other=await this.db.greetingAttempt.count({where:{slot:w.slot,state:{not:'ACCEPTED'}}});
                    await this.db.greetingWindow.update({where:{slot:w.slot},data:{closedAt:now,campaign:{update:{
                        isSent:!!accepted&&!other,sentAt:accepted?.finishedAt??null
                    }}}});
                    continue;
                }
                const actor=w.campaign.createdById;
                const [title,body]=messages[w.purpose==='pre'?0:1];
                if(w.campaign.title!==title||w.campaign.body!==body||w.campaign.sentAt||
                    !await this.permitted(actor,true))continue;
                const people=(await this.people(this.db)).filter(p=>selected(p,w));
                // Save the first observed cohort without exposing identifiers in the audit.
                await this.db.$transaction(async tx=>{
                    await tx.$executeRaw`SELECT slot FROM "GreetingWindow" WHERE slot=${w.slot} FOR UPDATE`;
                    const audit={action:'notification.greeting.open',targetId:w.campaignId};
                    if(!await tx.adminAuditLog.findFirst({where:audit,select:{id:true}}))
                        await tx.adminAuditLog.create({data:{...audit,adminId:actor,details:{slot:w.slot,...counts(people)}}});
                });
                for(let i=0;i<people.length;i+=8){
                    if(!await this.live(w))break;
                    await Promise.all(people.slice(i,i+8).map(p=>this.attempt(w,p,actor)));
                }
            }
        }finally{this.busy=false;}
    }
}
