import {verifyActivation,policy,greetingScope,endOfSchedule} from './greeting-operator';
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
    return ['KZ','RU'].includes(p.countryCode) && midnight(p)!=null && (w.purpose==='pre'||midnight(p)===+w.due);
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
    private async snapshot(tx:Prisma.TransactionClient,previewAt?:number){
        const now=await this.clock(tx);
        const people=await this.people(tx);
        const existing=await tx.notificationCampaign.findMany({where:historyFilter,
            select:{id:true,sentAt:true,createdAt:true,audience:true,greeting:{select:{slot:true}},dispatchJobs:{select:{status:true,successCount:true,failCount:true}}},orderBy:{id:'asc'}});
        // A delayed activation must never move the approved immediate slot forward.
        const anchor=previewAt??+now;
        const slots=windows(now).map(w=>({...w,due:w.slot==='pre-30'?new Date(anchor):w.due,
            ...counts(people.filter(p=>selected(p,w)))}));
        const unknown=people.filter(p=>!p.countryCode||(['RU','KZ'].includes(p.countryCode)&&midnight(p)===null));
        const revision=anchor+'.'+digest(JSON.stringify([anchor,messages,people,existing,slots.map(s=>[s.slot,s.due])]));
        return {now,revision,existing,slots,unknown:counts(unknown),
            countries:['KZ','RU'].map(cc=>({cc,...counts(people.filter(p=>p.countryCode===cc))}))};
    }
    async report(actor:string){
        if(!await this.permitted(actor,false))throw new ForbiddenException();
        return this.readReport(false);
    }
    // Local reporting process, authenticated by its own read-only PostgreSQL login.
    async operatorReport(){
        if(this.admin||this.dispatch)throw new ForbiddenException();
        return this.readReport(true);
    }
    private async readReport(operator:boolean){
        return this.db.$transaction(async tx=>{
            await tx.$executeRaw`SET TRANSACTION READ ONLY`;
            if(operator){
                const [row]=await tx.$queryRaw<{ok:boolean}[]>`SELECT
                    current_user='ny2027_inspect' AND session_user=current_user
                    AND NOT rolsuper AND NOT rolcreaterole AND NOT rolcreatedb
                    AND current_setting('transaction_read_only')='on' AS ok
                    FROM pg_roles WHERE rolname=current_user`;
                if(!row?.ok)throw new ForbiddenException();
            }
            const snapshot=await this.snapshot(tx);
            const rows=await tx.greetingWindow.findMany({orderBy:{due:'asc'}});
            const people=rows.length?await this.people(tx):[];
            const saved=rows.map(w=>({...w,currentAudience:counts(people.filter(p=>selected(p,w))),
                status:w.closedAt?'CLOSED':+snapshot.now<+w.due?'PLANNED':+snapshot.now<deadline(w)?'OPEN':'EXPIRED',
                expiresAt:new Date(deadline(w))}));
            const totals=await tx.greetingAttempt.groupBy({by:['slot','state'],_count:true});
            const observed=operator?[]:await tx.adminAuditLog.findMany({where:{action:'notification.greeting.open',targetId:{in:rows.map(x=>x.campaignId)}},
                select:{targetId:true,createdAt:true,details:true}});
            const operatorAudit=await tx.greetingOperatorLog.findMany({select:{action:true,target:true,details:true,createdAt:true}});
            return {...snapshot,observed,operatorAudit,slots:saved.length?[]:snapshot.slots,saved,totals};
        },{isolationLevel:'RepeatableRead'});
    }
    async activate(actor:string,revision:string){
        if(process.env.NY2027_ENABLED!=='1'||!await this.permitted(actor,true)) throw new ForbiddenException();
        return this.schedule(actor,revision);
    }
    // CLI only. No HTTP route accepts an operator assertion.
    async activateOperator(token:string) {
        if(process.env.NY2027_ENABLED!=='1') throw new ForbiddenException();
        const verified=await verifyActivation(token,await this.clock());
        return this.schedule(null,verified.revision,verified);
    }
    private async schedule(actor:string,revision:string,verified?:Awaited<ReturnType<typeof verifyActivation>>){
        return this.db.$transaction(async tx=>{
            await tx.$executeRaw`SELECT pg_advisory_xact_lock(20270101,20261230)`;
            if(typeof revision!=='string'||!/^\d{13}\.[0-9a-f]{64}$/.test(revision))throw new ConflictException();
            const anchor=Number(revision.split('.')[0]);
            const snapshot=await this.snapshot(tx,anchor);
            if(anchor>+snapshot.now||snapshot.slots.some(w=>+snapshot.now>=deadline(w))||!snapshot.slots.length||snapshot.existing.length||snapshot.revision!==revision||await tx.greetingWindow.count())
                throw new ConflictException('Обновите предпросмотр и проверьте историю');
            if(verified){
                const {useBefore,...grant}=verified;
                if(+snapshot.now>=useBefore||+snapshot.now>=endOfSchedule)throw new ForbiddenException();
                await tx.greetingAuthorization.create({data:grant});
            }else if(!actor)throw new ForbiddenException();
            const ids:string[]=[];
            for(const {slot,purpose,localDate,due} of snapshot.slots){
                const [title,body]=messages[purpose==='pre'?0:1];
                const campaign=await tx.notificationCampaign.create({data:{
                    title,body,audience:'ALL',createdById:actor,// Never let a legacy dispatcher interpret a managed window as unfiltered ALL.
                    targeting:{managedSlot:slot,countries:['RU','KZ'],cityIds:['ny2027-no-legacy-dispatch']},
                    greeting:{create:{slot,purpose,localDate,due,authorizationId:verified?.runId}}
                }});
                ids.push(campaign.id);
            }
            const committedAt=+(await this.clock(tx));
            if(snapshot.slots.some(w=>committedAt>=deadline(w)))throw new ConflictException('Окно отправки закрыто');
            if(verified){
                if(committedAt>=verified.useBefore)throw new ForbiddenException();
                await tx.greetingOperatorLog.create({data:{runId:verified.runId,action:'activate',target:greetingScope,details:{revision,ids}}});
            }else await tx.adminAuditLog.create({data:{adminId:actor,action:'notification.greeting.activate',details:{revision,ids}}});
            return ids;
        });
    }
    private async authorized(w:GreetingWindow,actor:string){
        if(!w.authorizationId)return !!this.admin && this.permitted(actor,true);
        if(actor!==null||process.env.NY2027_ENABLED!=='1')return false;
        const grant=await this.db.greetingAuthorization.findUnique({where:{runId:w.authorizationId}});
        if(!grant||grant.revokedAt||grant.scope!==greetingScope||+grant.expiresAt!==endOfSchedule)return false;
        const p=policy();
        if(p.run_id!==grant.runId||p.sha!==grant.release||p.actor_id!==grant.actorId||p.revision!==grant.revision)return false;
        const now=await this.clock();
        const plan=windows(w.slot==='pre-30'?w.due:new Date('2026-12-30T12:00Z'));
        return +now<endOfSchedule && plan.some(x=>x.slot===w.slot&&x.purpose===w.purpose&&x.localDate===w.localDate&&+x.due===+w.due);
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
            if(!fresh||!selected(fresh,w)||fresh.device!==p.device||!await this.authorized(w,actor)) return 0;
            const [owners]=await this.db.$queryRaw<{n:number}[]>`SELECT count(*)::int n FROM "User" WHERE BTRIM("pushToken")=${p.device}`;
            if(owners.n!==1)return 0;
            // Bound the request by DB time, conservatively subtracting the clock round trip.
            const started=performance.now();
            const now=+(await this.clock());
            if(now<+w.due||process.env.NY2027_ENABLED!=='1')return 0;
            return Math.max(0,Math.floor(deadline(w)-now-(performance.now()-started)));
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
                if(!this.admin&&(!w.authorizationId||w.authorizationId!==policy().run_id))continue;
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
                    !await this.authorized(w,actor))continue;
                const people=(await this.people(this.db)).filter(p=>selected(p,w));
                // Save the first observed cohort without exposing identifiers in the audit.
                await this.db.$transaction(async tx=>{
                    await tx.$executeRaw`SELECT slot FROM "GreetingWindow" WHERE slot=${w.slot} FOR UPDATE`;
                    const audit={action:'notification.greeting.open',targetId:w.campaignId};
                    if(w.authorizationId){
                        await tx.greetingOperatorLog.createMany({data:[{runId:w.authorizationId,action:'open',target:w.campaignId,details:{slot:w.slot,...counts(people)}}],skipDuplicates:true});
                    }else if(!await tx.adminAuditLog.findFirst({where:audit,select:{id:true}}))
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
