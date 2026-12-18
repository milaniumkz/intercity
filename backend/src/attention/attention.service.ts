import { createHash, randomUUID } from 'crypto';
import { Prisma } from '@prisma/client';
import {scanWhatsappInbox,whatsappInboxCategory} from './whatsapp.inbox';
import {heartbeatWhatsapp,monitorWhatsapp} from './whatsapp.channel';
import {humanAction} from '../technical/activity-feed';
import {explainFailure,issueExplanation} from '../technical/issue-explanation';
import {Injectable,OnApplicationBootstrap,OnModuleDestroy,BadRequestException,ConflictException,ForbiddenException} from '@nestjs/common';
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
 private whatsappHeartbeatTimer?: ReturnType<typeof setInterval>;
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
  const heartbeat = () => void heartbeatWhatsapp(this.db).catch(() => {});
  this.whatsappHeartbeatTimer = setInterval(heartbeat, 60000);
  this.whatsappHeartbeatTimer.unref();
  heartbeat();
  this.schedule();
 }
 private async checkWhatsapp(){
  if(this.whatsappChecking)return;
  this.whatsappChecking=true;
  try{this.whatsappState=await monitorWhatsapp(this.db);}
  catch{this.whatsappState=undefined;}
  finally{this.whatsappChecking=false;}
 }
 onModuleDestroy(){clearInterval(this.timer);clearInterval(this.whatsappTimer);clearInterval(this.whatsappHeartbeatTimer);clearTimeout(this.pending);}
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
   ['complaint',await this.db.complaint.findMany({where:{status:{in:['NEW','IN_REVIEW']}},take:500,select:{id:true}}),'Новое обращение','Поступила жалоба или обращение пользователя.','support.view','/attention?category=complaint','data/Complaint'],
   ['technical',await this.db.techIssue.findMany({where:{status:{notIn:['RESOLVED','NOT_CONFIRMED']}},take:500,select:{id:true,title:true,severity:true,lastAt:true}}),'Техническая проблема','Зафиксирована проблема, требующая проверки.','system.view','/attention?category=technical','issues']
  ];
  for (const [category, rows, title, body, permission, adminRoute, technical] of specs) {
   const entries = rows.map((row: any) => {
    const revision = category === 'technical' ? ':' + row.lastAt.toISOString().slice(0, 13) :
     category === 'driver' ? ':' + createHash('sha256').update(JSON.stringify(
      [row.passportUrl, row.driverLicenseUrl, row.techPassportFrontUrl])).digest('hex').slice(0, 24) : '';
    return { row, eventKey: category + ':' + row.id + revision };
   });
   const active = entries.map((entry: { eventKey: string }) => entry.eventKey);
   const existing = category === 'technical' && active.length ? await this.db.adminAttention.findMany({
    where: { eventKey: { in: active } }, select: { eventKey: true, id: true },
   }) : [];
   const byKey = new Map(existing.map(alert => [alert.eventKey, alert.id]));
   for (const { row, eventKey } of entries) {
    const storedId = byKey.get(eventKey);
    const id = category === 'technical' ? (storedId ?? randomUUID()) : undefined;
    const route = category === 'driver' ? '/person/' + row.userId :
     id ? '/attention?category=technical&alert=' + id : adminRoute;
    const technicalRoute = category === 'driver' ? 'users/' + row.userId :
     category === 'technical' ? 'issues/' + row.id : technical.startsWith('data/') ? technical + '?record=' + row.id :
      category === 'identity-failed' ? 'identity?status=FAILURES' : 'identity?status=REVIEW';
    await this.db.adminAttention.upsert({
     where: { eventKey },
     create: { id, eventKey, category, severity: row.severity || (category === 'topup-completed' ? 'INFO' : 'WARNING'),
      title: row.title || title, body, permission, adminRoute: route, technicalRoute, sourceId: row.id },
     update: {
      ...(category === 'technical' && !storedId ? {} : { adminRoute: route }),
      technicalRoute,
      ...(['driver', 'technical', 'complaint'].includes(category) ? { resolvedAt: null } : {}),
     },
    });
   }
   if (rows.length < 500) {
    await this.db.adminAttention.updateMany({
     where: { category, resolvedAt: null, eventKey: { notIn: active } }, data: { resolvedAt: new Date() },
    });
   }
  }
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
 async details(actorId: string, id: string) {
  const row = await this.db.adminAttention.findUnique({ where: { id } });
  if (!row || !await this.allowed(actorId, row.permission)) throw new ForbiddenException('Нет доступа к уведомлению');
  const canSeePeople = await this.allowed(actorId, 'users.view');
  let description = row.body;
  let userId: string | null = null;
  let technical = null;
  let handling = null;
  let summary = null;
  let relatedRoute = row.adminRoute.split('?')[0] === '/attention' ? null : row.adminRoute;
  if (row.category === 'technical') {
   const issue = await this.db.techIssue.findUnique({ where: { id: row.sourceId } });
   if (issue) {
    const events = await this.db.techEvent.findMany({ where: { issueId: issue.id }, orderBy: [{ at: 'desc' }, { id: 'desc' }], take: 30 });
    const ids = [...new Set(events.flatMap(event => event.userId ? [event.userId] : []))];
    const users = canSeePeople && ids.length ? await this.db.user.findMany({
     where: { id: { in: ids }, NOT: { phone: { startsWith: 'erased:' } } }, select: { id: true, name: true, phone: true },
    }) : [];
    const byId = new Map(users.map(user => [user.id, user]));
    const why = issueExplanation(issue, events);
    description = why.whatHappened;
    technical = {
     status: issue.status, count: issue.count, firstAt: issue.firstAt, lastAt: issue.lastAt,
     cause: issue.confirmedCause, verification: issue.verification, fixedVersion: issue.fixedVersion,
     events: events.map(event => {
      const client = event.client as { platform?: string; version?: string } | null;
      // Display only the registered API route, never request parameters or query data.
      const endpoint = /^(GET|POST|PATCH|PUT|DELETE|HEAD|OPTIONS) [\w/:.-]{1,170}$/.test(event.action) ? event.action : null;
      const platform = ({ web: 'Веб-версия', android: 'Android', ios: 'iPhone / iPad' } as Record<string, string>)[String(client?.platform ?? '').toLowerCase()];
      return { id: event.id, at: event.at, action: humanAction(event.action), endpoint,
       status: event.status, description: explainFailure(event.message ? safeMessage(event.message) : null, event.status ?? undefined),
       platform: platform ?? 'Не определено', version: client?.version ? safeMessage(client.version) : null,
       user: event.userId ? byId.get(event.userId) ?? null : null,
       userState: !event.userId ? 'Пользователь не установлен' : !canSeePeople ? 'Данные доступны с правом просмотра пользователей' : 'Карточка пользователя недоступна',
      };
     }),
    };
    handling = { status: issue.status, lastAt: issue.lastAt, note: issue.verification,
     canManage: await this.allowed(actorId, 'system.manage') };
   } else {
    description = 'Связанная техническая запись отсутствует. Доступны сведения из уведомления.';
   }
  }
  if (row.category === 'complaint') {
   const source = await this.db.complaint.findUnique({ where: { id: row.sourceId }, select: { text: true, userId: true, status: true, type: true, updatedAt: true, resolutionNote: true } });
   if (source) {
    description = source.text;
    userId = source.userId;
    if (source.type === 'LOW_DRIVER_RATING') relatedRoute = '/rating-reviews';
    else handling = { status: source.status, lastAt: source.updatedAt, note: source.resolutionNote,
     canManage: await this.allowed(actorId, 'support.manage') };
    try {
     const parsed = JSON.parse(description);
     description = parsed.reason || parsed.text || description;
    } catch {}
   }
  }
  if (row.category === 'driver' && row.adminRoute.startsWith('/person/')) userId = row.adminRoute.split('/').pop() ?? null;
  const moneyFields = { amount: true, currency: true, status: true, createdAt: true,
   wallet: { select: { userId: true } } } as const;
  const payment = ['topup', 'topup-completed'].includes(row.category)
   ? await this.db.topupRequest.findUnique({ where: { id: row.sourceId }, select: moneyFields })
   : ['payout', 'kaspi-payout'].includes(row.category)
    ? await this.db.payoutRequest.findUnique({ where: { id: row.sourceId }, select: moneyFields }) : null;
  if (payment) {
   userId = payment.wallet.userId;
   const { amount, currency, status, createdAt } = payment;
   summary = { amount, currency, status, createdAt };
  }
  return { title: row.title, description, createdAt: row.createdAt, resolvedAt: row.resolvedAt,
   userId: canSeePeople ? userId : null, relatedRoute, technical, handling, summary };
 }

 async review(actorId: string, id: string, body: { status?: unknown; note?: unknown; lastAt?: unknown }) {
  const row = await this.db.adminAttention.findUnique({ where: { id } });
  const permission = row?.category === 'technical' ? 'system.manage' : row?.category === 'complaint' ? 'support.manage' : null;
  if (!row || !permission || !await this.allowed(actorId, row.permission) || !await this.allowed(actorId, permission)) {
   throw new ForbiddenException('Нет доступа к изменению проблемы');
  }
  const status = body?.status;
  if (status !== 'IN_REVIEW' && status !== 'RESOLVED') throw new BadRequestException('Выберите статус проблемы');
  const note = typeof body.note === 'string' ? body.note.trim() : '';
  if (note.length < 5 || note.length > 1000) throw new BadRequestException('Опишите результат или следующий шаг, от 5 до 1000 символов');
  const lastAt = new Date(typeof body.lastAt === 'string' ? body.lastAt : '');
  if (!Number.isFinite(lastAt.getTime())) throw new BadRequestException('Обновите карточку проблемы');
  const verification = safeMessage(note);
  return this.db.$transaction(async tx => {
   const technical = row.category === 'technical';
   const changed = technical
    ? await tx.techIssue.updateMany({ where: { id: row.sourceId, lastAt,
       status: { notIn: ['RESOLVED','NOT_CONFIRMED'] } }, data: { status, verification } })
    : await tx.complaint.updateMany({ where: { id: row.sourceId, updatedAt: lastAt,
       type: { not: 'LOW_DRIVER_RATING' }, status: { in: ['NEW','IN_REVIEW'] } },
       data: { status, resolutionNote: verification } });
   if (!changed.count) throw new ConflictException('Проблема изменилась. Откройте карточку снова и проверьте новые события.');
   await tx.adminAuditLog.create({ data: { adminId: actorId, action: 'attention.review',
    targetType: technical ? 'TechIssue' : 'Complaint', targetId: row.sourceId, details: { status, verification } } });
   if (status === 'RESOLVED') {
    await tx.adminAttention.updateMany({ where: { category: row.category, sourceId: row.sourceId, resolvedAt: null }, data: { resolvedAt: new Date() } });
   }
   return { status };
  });
 }
 async acknowledgeAll(actorId: string) {
  const permissions = (await Promise.all(attentionPermissions.map(async key =>
   await this.allowed(actorId, key) ? key : null))).filter((key): key is string => key !== null);
  if (!permissions.length) return { marked: 0 };
  const marked = await this.db.$executeRaw`
   INSERT INTO "AdminAttentionReceipt" ("id", "alertId", "audience", "actorId", "deviceId", "acknowledgedAt")
   SELECT gen_random_uuid()::text, alert.id, 'ADMIN', ${actorId}, ${'read:' + actorId}, CURRENT_TIMESTAMP
   FROM "AdminAttention" alert
   WHERE alert.permission IN (${Prisma.join(permissions)})
     AND NOT EXISTS (
      SELECT 1 FROM "AdminAttentionReceipt" receipt
      WHERE receipt."alertId" = alert.id AND receipt.audience = 'ADMIN'
        AND receipt."actorId" = ${actorId} AND receipt."acknowledgedAt" IS NOT NULL
     )
   ON CONFLICT ("alertId", "audience", "deviceId") DO NOTHING
  `;
  return { marked };
 }

 async acknowledge(audience:string,actorId:string,id:string){const row=await this.db.adminAttention.findUnique({where:{id}});if(!row||(audience!=='ADMIN'&&row.category===whatsappInboxCategory)||audience==='ADMIN'&&!await this.allowed(actorId,row.permission))throw new ForbiddenException('Нет доступа к уведомлению');return this.db.adminAttentionReceipt.upsert({where:{alertId_audience_deviceId:{alertId:id,audience,deviceId:'read:'+actorId}},create:{alertId:id,audience,actorId,deviceId:'read:'+actorId,acknowledgedAt:new Date()},update:{acknowledgedAt:new Date()}});}
}
