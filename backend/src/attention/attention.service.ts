import { createHash } from 'crypto';
import {scanWhatsappInbox,whatsappInboxCategory} from './whatsapp.inbox';
import {monitorWhatsapp} from './whatsapp.channel';
import {issueExplanation} from '../technical/issue-explanation';
import {Injectable,OnApplicationBootstrap,OnModuleDestroy,BadRequestException,ForbiddenException} from '@nestjs/common';
import {PrismaService} from '../prisma.service';
import {IdentityPushService} from '../identity/identity-push.service';
import {promises as fs} from 'fs';import {join} from 'path';import * as webpush from 'web-push';
import {PushService} from '../notifications/push.service';
import {safeMessage} from '../technical/technical-utils';
import {recordDates,recordPage} from '../admin/customer-records';
const attentionPermissions = ['identity.review','drivers.view','finance.view','support.view','settings.manage','system.view','orders.view'];
@Injectable()
export class AttentionService implements OnApplicationBootstrap,OnModuleDestroy {
 private timer:any;private running=false;private pending:any;
 private whatsappTimer?: ReturnType<typeof setInterval>;
 private whatsappChecking = false;
 private whatsappState: string | undefined;
 constructor(private readonly db:PrismaService,private readonly push:IdentityPushService,private readonly nativePush:PushService){}
 onApplicationBootstrap(){
  if(process.env.NODE_ENV==='test')return;
  this.timer=setInterval(()=>void this.scan().catch(()=>{}),10000);
  this.timer.unref();
  this.whatsappTimer=setInterval(()=>void this.checkWhatsapp(),30000);
  this.whatsappTimer.unref();
  void this.checkWhatsapp();
  this.schedule();
 }
 private async checkWhatsapp(){
  if(this.whatsappChecking)return;
  this.whatsappChecking=true;
  try{this.whatsappState=await monitorWhatsapp(this.db);}
  catch{this.whatsappState=undefined;}
  finally{this.whatsappChecking=false;}
 }
 onModuleDestroy(){clearInterval(this.timer);clearInterval(this.whatsappTimer);clearTimeout(this.pending);}
 schedule(){if(this.pending||process.env.NODE_ENV==='test')return;this.pending=setTimeout(()=>{this.pending=null;void this.scan().catch(()=>{});},250);this.pending.unref();}
 async allowed(userId:string,permission:string){const u=await this.db.user.findUnique({where:{id:userId},select:{role:true,blockedAt:true}});if(u?.role!=='ADMIN'||u.blockedAt)return false;if(!await this.db.adminRole.count())return true;return !!await this.db.adminUserRole.findFirst({where:{userId,role:{OR:[{code:'SUPER_ADMIN'},{permissions:{some:{permission:{key:permission}}}}]}}});}
 async scan(){if(this.running)return;this.running=true;try{
  const specs:any[]=[
   ['topup-completed',await this.db.topupRequest.findMany({where:{status:'APPROVED',updatedAt:{gte:new Date(Date.now()-86400000)}},take:500,select:{id:true}}),'Баланс пополнен','Платёж подтверждён, пополнение отражено в финансовой истории.','finance.view','/finance-audit','data/TopupRequest'],
   ['driver',await this.db.driverProfile.findMany({where:{status:'PENDING',passportUrl:{not:null},driverLicenseUrl:{not:null},techPassportFrontUrl:{not:null}},take:500,select:{id:true,userId:true,passportUrl:true,driverLicenseUrl:true,techPassportFrontUrl:true}}),'Документы водителя на проверке','Водитель загрузил документы. Проверьте анкету и документы.','drivers.view','/drivers','users'],
   ['topup',await this.db.topupRequest.findMany({where:{status:'PENDING',OR:[{provider:null},{provider:{notIn:['ONLINE','KASSA24','KASSA24_DEMO']}}]},take:500,select:{id:true}}),'Пополнение ожидает проверки','Поступила заявка на пополнение, требующая действий администратора.','finance.view','/topups','data/TopupRequest'],
   ['payout',await this.db.payoutRequest.findMany({where:{status:'PENDING',kaspiPhone:null},take:500,select:{id:true}}),'Выплата ожидает проверки','Поступила заявка на вывод средств.','finance.view','/payouts','data/PayoutRequest'],
   ['kaspi-payout',await this.db.payoutRequest.findMany({where:{status:'PENDING',kaspiPhone:{not:null}},take:500,select:{id:true}}),'Вывод через Kaspi','Поступила заявка на ручной перевод.','finance.view','/kaspi-payouts','data/PayoutRequest'],
   ['trip-review',await this.db.tripVerification.findMany({where:{status:'REVIEW'},take:500,select:{id:true}}),'Поездка требует проверки','Автоматическая проверка обнаружила отклонения. Требуется решение администратора.','orders.view','/trip-reviews','data/TripVerification'],
   ['complaint',await this.db.complaint.findMany({where:{status:'NEW'},take:500,select:{id:true}}),'Новое обращение','Поступила жалоба или обращение пользователя.','support.view','/attention?category=complaint','data/Complaint'],
   ['technical',await this.db.techIssue.findMany({where:{status:{notIn:['RESOLVED','NOT_CONFIRMED']}},take:500,select:{id:true,title:true,severity:true,lastAt:true}}),'Техническая проблема','Зафиксирована проблема, требующая проверки.','system.view','/attention?category=technical','issues']
  ];
  for(const [category,rows,title,body,permission,adminRoute,technical]of specs){const active:string[]=[];for(const row of rows){const eventKey=category+':'+row.id+(category==='technical'?':'+row.lastAt.toISOString().slice(0,13):category==='driver'?':'+createHash('sha256').update(JSON.stringify([row.passportUrl,row.driverLicenseUrl,row.techPassportFrontUrl])).digest('hex').slice(0,24):'');active.push(eventKey);
   const route = category==='driver'?'/person/'+row.userId:adminRoute;
   const technicalRoute = category==='driver'?'users/'+row.userId:category==='technical'?'issues/'+row.id:technical.startsWith('data/')?technical+'?record='+row.id:(category==='identity-failed'?'identity?status=FAILURES':'identity?status=REVIEW');
   await this.db.adminAttention.upsert({where:{eventKey},create:{eventKey,category,severity:row.severity||(category==='topup-completed'?'INFO':'WARNING'),title:row.title||title,body,permission,adminRoute:route,technicalRoute,sourceId:row.id},update:{adminRoute:route,technicalRoute,...(category==='driver'?{resolvedAt:null}:{})}});}if(rows.length<500)await this.db.adminAttention.updateMany({where:{category,resolvedAt:null,eventKey:{notIn:active}},data:{resolvedAt:new Date()}});}
  if (this.whatsappState === 'WORKING') await scanWhatsappInbox(this.db).catch(() => {});
  await this.deliver();
 }finally{this.running=false;}}
 async nativeSubscription(audience: 'ADMIN' | 'TECHNICAL', actorId: string, input: any) {
  const token = input?.token;
  if (typeof token !== 'string' || !/^[A-Za-z0-9_:-]{40,2048}$/.test(token)) {
   throw new BadRequestException('Некорректный токен уведомлений');
  }
  if (input.enabled === false) {
   await this.db.panelNativePush.deleteMany({where:{token,audience,actorId}});
  } else {
   await this.db.panelNativePush.upsert({
    where:{token}, create:{token,audience,actorId}, update:{audience,actorId},
   });
   this.schedule();
  }
  return {success:true};
 }
 async deliver(){
  const admins=await this.db.adminWebPushSubscription.findMany({where:{user:{role:'ADMIN',blockedAt:null}}}),tech=await this.db.techPush.findMany({where:{}});let keys:any=process.env.TECH_VAPID_PUBLIC_KEY&&process.env.TECH_VAPID_PRIVATE_KEY?{publicKey:process.env.TECH_VAPID_PUBLIC_KEY,privateKey:process.env.TECH_VAPID_PRIVATE_KEY}:null;try{if(!keys)keys=JSON.parse(await fs.readFile(join(process.env.TECH_STORAGE_DIR||join(process.cwd(),'technical-data'),'vapid.json'),'utf8'));}catch{}
  const native = await this.db.panelNativePush.findMany();
  const devices = [
   ...admins.map(device => ({id:device.id,actorId:device.userId,audience:'ADMIN',subscription:device.subscription,token:null})),
   ...tech.map(device => ({id:device.id,actorId:device.accountId,audience:'TECHNICAL',subscription:device.subscription,token:null})),
   ...native.map(device => ({id:device.id,actorId:device.actorId,audience:device.audience,subscription:null,token:device.token})),
  ];
  for (const device of devices) {
   const audience = device.audience;
   const actorId=device.actorId;
   if(audience==='TECHNICAL'){const account=await this.db.techAccount.findUnique({where:{id:actorId},select:{disabled:true,permissions:true}});if(!account||account.disabled||!account.permissions.includes('events'))continue;}
   const delivery={audience,deviceId:device.id};
   const permitted = audience === 'ADMIN'
    ? (await Promise.all(attentionPermissions.map(async key => await this.allowed(actorId,key) ? key : null))).filter((key): key is string => key !== null)
    : null;
   const alerts=await this.db.adminAttention.findMany({where:{resolvedAt:null,...(permitted ? {permission:{in:permitted}} : {category:{not:whatsappInboxCategory}}),AND:[{receipts:{none:{audience,actorId,acknowledgedAt:{not:null}}}},{OR:[{receipts:{none:delivery}},{receipts:{some:{...delivery,pushAt:null,attempts:{lt:12},nextAttemptAt:{lte:new Date()}}}}]}]},orderBy:{createdAt:'asc'},take:100});
   for(const alert of alerts){
   const receipt=await this.db.adminAttentionReceipt.upsert({where:{alertId_audience_deviceId:{alertId:alert.id,audience,deviceId:device.id}},create:{alertId:alert.id,audience,actorId,deviceId:device.id},update:{}});if(receipt.pushAt||receipt.acknowledgedAt||receipt.nextAttemptAt>new Date()||receipt.attempts>=12)continue;
   // Claim before network I/O; another process must not send the same event concurrently.
   const claimed=await this.db.adminAttentionReceipt.updateMany({where:{id:receipt.id,pushAt:null,nextAttemptAt:{lte:new Date()}},data:{nextAttemptAt:new Date(Date.now()+60000),attempts:{increment:1}}});if(!claimed.count)continue;
   try{const payload={title:alert.title,body:alert.body,url:audience==='ADMIN'?'/#'+alert.adminRoute:'/api/technical/panel/#'+alert.technicalRoute,tag:'attention-'+alert.id};if(device.token){
     const route = audience === 'ADMIN' ? (alert.category === whatsappInboxCategory ? '/whatsapp-dialogs' : alert.adminRoute) : '/' + alert.technicalRoute;
     const delivered = await this.nativePush.sendToToken(device.token,{
      title:payload.title,body:payload.body,data:{route,type:'panel_attention',eventId:alert.id},
     });
     if (!delivered) throw Error('Firebase не принял уведомление');
    }else if(audience==='ADMIN')await this.push.sendAttention(device.subscription,payload);else{if(!keys)throw Error('Ключи технических push ещё не готовы');await webpush.sendNotification(device.subscription as any,JSON.stringify(payload),{vapidDetails:{subject:'https://api.intercity.89-207-255-27.sslip.io',...keys},TTL:3600,urgency:'high',timeout:10000});}await this.db.adminAttentionReceipt.update({where:{id:receipt.id},data:{pushAt:new Date(),lastError:null}});if(audience==='TECHNICAL'&&alert.category==='technical')await this.db.techNotification.updateMany({where:{accountId:actorId,issueId:alert.sourceId,pushAt:null},data:{pushAt:new Date()}});}catch(e:any){if([404,410].includes(e.statusCode)){if(audience==='ADMIN')await this.db.adminWebPushSubscription.deleteMany({where:{id:device.id}});else await this.db.techPush.deleteMany({where:{id:device.id}});}await this.db.adminAttentionReceipt.update({where:{id:receipt.id},data:{lastError:'Push не доставлен. Код сервиса: '+(e.statusCode||'нет ответа'),nextAttemptAt:new Date(Date.now()+Math.min(3600000,30000*2**Math.min(receipt.attempts,7)))}});}
  }}
 }
 async list(audience:string,actorId:string,q:any){const page=recordPage(q),where:any={};const dates=recordDates(q);if(dates)where.createdAt=dates;if(q.category)where.category=String(q.category);if(audience!=='ADMIN')where.NOT={category:whatsappInboxCategory};if(q.severity)where.severity=String(q.severity);if(q.state!=='ALL')where.resolvedAt=q.state==='DONE'?{not:null}:null;if(q.unread==='true')where.receipts={none:{audience,actorId,acknowledgedAt:{not:null}}};if(audience==='ADMIN'){const allowed=[];for(const key of attentionPermissions)if(await this.allowed(actorId,key))allowed.push(key);where.permission={in:allowed};}
 const [items,total]=await Promise.all([this.db.adminAttention.findMany({where,...page,orderBy:{createdAt:'desc'},include:{receipts:{where:{audience,actorId},select:{acknowledgedAt:true,pushAt:true,lastError:true}}}}),this.db.adminAttention.count({where})]);return{items:items.map(({receipts,...r})=>({...r,sourceId:r.category===whatsappInboxCategory?null:r.sourceId,read:receipts.some(d=>d.acknowledgedAt),pushAccepted:receipts.some(d=>d.pushAt),pushError:receipts.find(d=>d.lastError)?.lastError||null})),total,...page};}
 async details(actorId:string,id:string){const row=await this.db.adminAttention.findUnique({where:{id}});if(!row||!await this.allowed(actorId,row.permission))throw new ForbiddenException('Нет доступа к уведомлению');let description=row.body,userId=null;
  if(row.category==='technical'){const issue=await this.db.techIssue.findUnique({where:{id:row.sourceId}});if(issue){const events=await this.db.techEvent.findMany({where:{issueId:issue.id},orderBy:{at:'desc'},take:10});const why=issueExplanation(issue,events);description=why.action+'. '+why.whatHappened+' '+why.confirmedCause;}}
  if(row.category==='complaint'){const source=await this.db.complaint.findUnique({where:{id:row.sourceId},select:{text:true,userId:true}});if(source){description=source.text;userId=source.userId;try{const parsed=JSON.parse(description);description=parsed.reason||parsed.text||description;}catch{}}}
  return{title:row.title,description,userId,technicalUrl:'https://api.intercity.89-207-255-27.sslip.io/api/technical/panel/#'+row.technicalRoute};
 }
 async acknowledge(audience:string,actorId:string,id:string){const row=await this.db.adminAttention.findUnique({where:{id}});if(!row||(audience!=='ADMIN'&&row.category===whatsappInboxCategory)||audience==='ADMIN'&&!await this.allowed(actorId,row.permission))throw new ForbiddenException('Нет доступа к уведомлению');return this.db.adminAttentionReceipt.upsert({where:{alertId_audience_deviceId:{alertId:id,audience,deviceId:'read:'+actorId}},create:{alertId:id,audience,actorId,deviceId:'read:'+actorId,acknowledgedAt:new Date()},update:{acknowledgedAt:new Date()}});}
}
