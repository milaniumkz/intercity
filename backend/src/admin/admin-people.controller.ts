import { userCities } from './campaign-audience';
import {financeDashboard,financeEntries} from './finance-dashboard';
import {AttentionService} from '../attention/attention.service';
import {IdentityPushService} from '../identity/identity-push.service';
import {Body,Controller,Get,Patch,Post,Param,Query,Request,UseGuards,ForbiddenException,BadRequestException,Header,NotFoundException} from '@nestjs/common';
import {JwtAuthGuard} from '../auth/jwt-auth.guard';
import {PrismaService} from '../prisma.service';
import {AdminService} from './admin.service';
import {OrdersService} from '../orders/orders.service';
import {IntercityService} from '../intercity/intercity.service';
import {customerSelect,listCustomers,customerOverview,customerTrips,customerTransactions,customerEdit,editDriverRecord} from './customer-records';
@Controller('admin') @UseGuards(JwtAuthGuard)
export class AdminPeopleController {
 constructor(private readonly db:PrismaService,private readonly admin:AdminService,private readonly intercity:IntercityService,private readonly orders:OrdersService,private readonly attention:AttentionService,private readonly push:IdentityPushService){}
 private async permit(req:any,key:string){if(!await this.admin.adminHasPermission(req.user.sub,key))throw new ForbiddenException('Нет доступа к этому разделу');}
 @Get('finance-dashboard') async finance(@Request()req,@Query()q:any){await this.permit(req,'finance.view');return financeDashboard(this.db,q);}
 @Get('finance-entries') async financeRows(@Request()req,@Query()q:any){await this.permit(req,'finance.view');return financeEntries(this.db,q);}
 @Get('attention') async attentionRows(@Request()req,@Query()q:any){if(!await this.db.user.count({where:{id:req.user.sub,role:'ADMIN',blockedAt:null}}))throw new ForbiddenException('Требуется доступ администратора');return this.attention.list('ADMIN',req.user.sub,q);}
 @Get('attention/:id/details') attentionDetails(@Request()req,@Param('id')id:string){return this.attention.details(req.user.sub,id);}
 @Post('attention/:id/review') reviewAttention(@Request()req,@Param('id')id:string,@Body()body:any){return this.attention.review(req.user.sub,id,body);}
 @Post('attention/read-all') async attentionReadAll(@Request() req) {
  if (!await this.db.user.count({ where: { id: req.user.sub, role: 'ADMIN', blockedAt: null } })) {
   throw new ForbiddenException('Требуется доступ администратора');
  }
  return this.attention.acknowledgeAll(req.user.sub);
 }
 @Post('attention/:id/read') async attentionRead(@Request()req,@Param('id')id:string){return this.attention.acknowledge('ADMIN',req.user.sub,id);}
 @Get('attention/push-key') async attentionKey(@Request()req){if(!await this.db.user.count({where:{id:req.user.sub,role:'ADMIN',blockedAt:null}}))throw new ForbiddenException('Требуется доступ администратора');return{publicKey:this.push.publicKey()};}
 @Post('attention/push-subscribe') async attentionSubscribe(@Request()req,@Body()body:any){await this.attentionKey(req);try{return await this.push.subscribe(req.user.sub,body);}catch{throw new BadRequestException('Не удалось подключить уведомления');}}
 @Post('attention/native-push') async nativePush(@Request() req, @Body() body: any) {
  await this.attentionKey(req);
  return this.attention.nativeSubscription('ADMIN', req.user.sub, body);
 }
 @Get('people-cities') async cities(@Request()req,@Query('search')search:string){await this.permit(req,'users.manage');return this.db.city.findMany({where:{isActive:true,name:{contains:String(search||'').slice(0,100),mode:'insensitive'}},take:30,select:{id:true,name:true,countryCode:true,region:true},orderBy:{name:'asc'}});}
 @Get('people') @Header('Cache-Control','no-store') async people(@Request()req,@Query()q:any){const drivers = q.kind === 'driver';
  await this.permit(req,drivers?'drivers.view':'users.view');
  const result = await listCustomers(this.db,q);
  if (!drivers) return result;
  const [manageDrivers, contactDrivers] = await Promise.all([
   this.admin.adminHasPermission(req.user.sub, 'drivers.manage'),
   this.admin.adminHasPermission(req.user.sub, 'settings.manage'),
  ]);
  return { ...result, permissions: { manageDrivers, contactDrivers } };}
 @Get('people/locations') async locations(@Request()req,@Query('kind') kind:string){
  await this.permit(req, kind==='driver'?'drivers.view':'users.view');
  return userCities(this.db);
 }
 @Get('people/:id') @Header('Cache-Control','no-store')
 async person(@Request() req, @Param('id') id: string) {
  await this.permit(req, 'users.view');
  const [finance, manageDrivers, contactDrivers] = await Promise.all([
   this.admin.adminHasPermission(req.user.sub, 'finance.view'),
   this.admin.adminHasPermission(req.user.sub, 'drivers.manage'),
   this.admin.adminHasPermission(req.user.sub, 'settings.manage'),
  ]);
  const overview = await customerOverview(this.db, id, finance);
  return { ...overview, permissions: { ...overview.permissions, manageDrivers, contactDrivers } };
 }
 @Get('people/:id/referrals') async referrals(@Request()req,@Param('id')id:string,@Query()q:any){await this.permit(req,'users.view');const u=await this.db.user.findUnique({where:{id},select:{refCode:true}});if(!u)throw new NotFoundException('Пользователь не найден');return listCustomers(this.db,{...q,invitedBy:u.refCode});}
 @Get('people/:id/trips') @Header('Cache-Control','no-store') async trips(@Request()req,@Param('id')id:string,@Query()q:any){await this.permit(req,'users.view');await this.permit(req,'orders.view');return customerTrips(this.db,{...q,userId:id});}
 @Get('people/:id/transactions') @Header('Cache-Control','no-store') async transactions(@Request()req,@Param('id')id:string,@Query()q:any){await this.permit(req,'finance.view');return customerTransactions(this.db,id,q);}
 @Get('trip-register') @Header('Cache-Control','no-store') async register(@Request()req,@Query()q:any){await this.permit(req,'orders.view');return customerTrips(this.db,q);}
 @Get('people/:id/documents') async documents(@Request()req,@Param('id')id:string){await this.permit(req,'drivers.view');return this.db.driverProfile.findUnique({where:{userId:id},select:{selfieUrl:true,passportUrl:true,driverLicenseUrl:true,techPassportFrontUrl:true,techPassportBackUrl:true}});}
 @Patch('people/:id/driver') async editDriver(@Request()req,@Param('id')id:string,@Body()body:any){await this.permit(req,'drivers.manage');return this.db.$transaction(async tx=>{const result=await editDriverRecord(tx,id,body);await tx.adminAuditLog.create({data:{adminId:req.user.sub,action:'driver.profile.update',targetType:'DriverProfile',targetId:result.profile.id,details:{reason:result.reason,fields:body.fields,carChanged:result.carChanged}}});return {profile:result.profile,carChanged:result.carChanged};});}
 @Patch('people/:id') async edit(@Request()req,@Param('id')id:string,@Body()body:any){
  await this.permit(req,'users.manage');const {data,reason}=customerEdit(body);
  try{return await this.db.$transaction(async tx=>{const before=await tx.user.findUnique({where:{id},select:{id:true,name:true,phone:true,cityId:true,blockedAt:true,role:true}});if(!before)throw new NotFoundException('Пользователь не найден');if(before.role==='ADMIN')throw new ForbiddenException('Учётные записи администраторов изменяются в разделе доступа');
   if(data.phone===before.phone)delete data.phone;
   if('blockedAt'in data&&!!data.blockedAt===!!before.blockedAt)delete data.blockedAt;
   if(!('phone'in data)&&!('blockedAt'in data))delete data.authVersion;
   if(data.cityId&&!await tx.city.findUnique({where:{id:data.cityId}}))throw new BadRequestException('Город не найден');
   const user=await tx.user.update({where:{id},data,select:customerSelect});if(data.authVersion)await tx.refreshToken.deleteMany({where:{userId:id}});
   await tx.adminAuditLog.create({data:{adminId:req.user.sub,action:'user.profile.update',targetType:'User',targetId:id,details:{reason,before,after:{name:user.name,phone:user.phone,cityId:user.cityId,blockedAt:user.blockedAt}}}});return {user};});}catch(e:any){if(e.code==='P2002')throw new BadRequestException('Этот телефон уже принадлежит другому аккаунту');throw e;}
 }
 @Post('trip-register/:source/:id/cancel') async cancel(@Request()req,@Param('source')source:string,@Param('id')id:string,@Body()body:any){
  await this.permit(req,'orders.manage');const reason=typeof body.reason==='string'?body.reason.trim():'';if(reason.length<5||reason.length>1000)throw new BadRequestException('Укажите причину отмены, от 5 до 1000 символов');
  let result:any;if(source==='ORDER'){const order=await this.db.order.findUnique({where:{id},select:{passengerId:true}});if(!order)throw new NotFoundException('Заказ не найден');result=await this.orders.cancelOrder(id,order.passengerId);}else if(source==='MARKET'){const order=await this.db.intercityRequest.findUnique({where:{id},select:{passengerId:true}});if(!order)throw new NotFoundException('Заказ не найден');result=await this.intercity.cancelRequest(order.passengerId,id);}else throw new BadRequestException('Неизвестный тип заказа');
  await this.admin.logAdminAction({at:new Date().toISOString(),adminId:req.user.sub,role:'ADMIN',action:'order.support.cancel',target:id,details:{source,reason},status:'SUCCESS'});return {success:true,status:result.status};
 }
}
