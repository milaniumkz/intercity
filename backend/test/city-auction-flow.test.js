const {test}=require('node:test');const assert=require('node:assert/strict');const {PrismaClient}=require('@prisma/client');
const {OrdersService}=require('../dist/src/orders/orders.service');const {AutoDispatchService}=require('../dist/src/orders/auto-dispatch.service');const {DriverService}=require('../dist/src/driver/driver.service');
const {IntercityService}=require('../dist/src/intercity/intercity.service');
const database=process.env.DISPATCH_TEST_DATABASE_URL;
test('city auction broadcasts, delayed acceptance and missed auctions stay available',{skip:!database},async()=>{
 const url=new URL(database);assert.equal(url.hostname,'127.0.0.1');assert.equal(url.pathname,'/dispatch_test');
 const p=new PrismaClient({datasources:{db:{url:database}}});const key='auction-'+Date.now();const pushes=[];const realtime={publish:()=>{}};const push={sendToUser:async id=>{pushes.push(id);return true},sendOrderStatusToPassenger:async()=>true};let city,passenger,queuedPassenger;const drivers=[];const oldSecret=process.env.JWT_SECRET;process.env.JWT_SECRET='isolated-trip-share-test-secret';
 try{
  city=await p.city.create({data:{name:key,countryCode:'KZ',lat:49.95,lng:82.6}});
  passenger=await p.user.create({data:{phone:key+'-p',password:'test-only',name:'Passenger',refCode:key+'-p',refLink:'test-only'}});
  for(let i=0;i<4;i++){
   const user=await p.user.create({data:{phone:key+'-'+i,password:'test-only',role:'DRIVER',name:'Driver',refCode:key+'-'+i,refLink:'test-only',wallet:{create:{money:10000}}}});
   drivers.push(await p.driverProfile.create({data:{userId:user.id,status:'APPROVED',acceptCityAuction:true,acceptIntercity:false,online:{create:{isOnline:true,cityId:city.id,lastLat:49.95,lastLng:82.6,lastLocationAt:new Date()}},serviceStats:{create:{activityScore:82}}}}));
  }
  const dispatch=new AutoDispatchService(p,realtime,push);const geo={reverseGeocode:async()=>({cityId:city.id,currency:'KZT'}),getRoute:async()=>({distance:2.1,duration:4})};const service=new OrdersService(p,geo,dispatch,realtime,push,{state:async()=>null});const driverApi=new DriverService(p,{},realtime,push,dispatch);
  const create=()=>service.createOrder(passenger.id,{fromLat:49.95,fromLng:82.6,toLat:49.96,toLng:82.61,fromAddress:'A',toAddress:'B',mode:'CITY',requestType:'CITY_AUCTION',desiredPrice:700,vehicleClass:'ECONOMY',paymentMethod:'KASPI_TRANSFER'});
  const score=async d=>(await p.driverServiceStats.findUnique({where:{driverId:d.id}})).activityScore;
  await p.driverServiceStats.update({where:{driverId:drivers[2].id},data:{
   activityScore:0,activityBlockedUntil:new Date(Date.now()+3600000),
  }});
  const order=await create();assert.equal(order.price,700);assert.equal(order.vehicleClass,null);assert.equal(order.distanceKm,2.1);assert.equal(pushes.length,4);
  for (const driver of drivers) {
   const preview=(await driverApi.getNearbyOrders(driver.userId)).find(item=>item.id===order.id);
   assert.ok(preview);
   assert.equal(preview.passenger.phone,undefined);
  }
  const offer=await service.createOrderOffer(order.id,drivers[0].userId,{price:700});assert.ok(offer.expiresAt-new Date()>55000 && offer.expiresAt-new Date()<=60000);assert.equal((await p.order.findUnique({where:{id:order.id}})).driverId,null);
  const passengerPreview=await service.getOrder(order.id,{userId:passenger.id});
  assert.equal(passengerPreview.offers[0].driver.user.phone,undefined);
  const driverPreview=await service.getOrder(order.id,{userId:drivers[0].userId});
  assert.equal(driverPreview.passenger.phone,undefined);
  await assert.rejects(service.sendOrderChatMessage(order.id,{userId:drivers[0].userId},'Рано'),/Нет доступа/);
  const another=await p.order.create({data:{passengerId:passenger.id,cityId:city.id,mode:'CITY',requestType:'CITY_AUCTION',fromLat:49.95,fromLng:82.6,toLat:49.96,toLng:82.61,fromAddress:'Other A',toAddress:'Other B',price:750,priceSource:'DRIVER_OFFER',status:'SEARCHING_DRIVER',paymentMethod:'CASH'}});
  const intercity=new IntercityService(p,geo);
  await p.driverProfile.update({where:{id:drivers[0].id},data:{acceptDelivery:true}});
  const market=await p.intercityRequest.create({data:{
   passengerId:passenger.id,requestType:'DELIVERY_CITY',fromCity:city.name,toCity:city.name,
   date:new Date(Date.now()+86400000),price:900,paymentMethod:'CASH',status:'OPEN',
  }});
  await assert.rejects(intercity.createOffer(drivers[0].userId,market.id,{price:900}),/предыдущее предложение/);
  assert.equal((await service.createOrderOffer(order.id,drivers[0].userId,{price:700})).id,offer.id);
  assert.ok((await driverApi.getNearbyOrders(drivers[0].userId,true)).some(item=>item.id===another.id));
  assert.deepEqual(await driverApi.getNearbyOrders(drivers[0].userId),[]);
  await service.rejectOrderOffer(offer.id,passenger.id);
  assert.ok((await driverApi.getNearbyOrders(drivers[0].userId,true)).some(item=>item.id===another.id));
  const pendingRace=await Promise.allSettled([
   service.createOrderOffer(another.id,drivers[0].userId,{price:750}),
   intercity.createOffer(drivers[0].userId,market.id,{price:900}),
  ]);
  assert.equal(pendingRace.filter(r=>r.status==='fulfilled').length,1);
  assert.match(pendingRace.find(r=>r.status==='rejected').reason.message,/предыдущее предложение/);
  if(pendingRace[0].status==='fulfilled'){
   await assert.rejects(service.acceptOrderOffer(pendingRace[0].value.id,passenger.id,999),/Цена предложения изменилась/);
   await service.withdrawOrderOffer(pendingRace[0].value.id,drivers[0].userId);
   await p.orderOffer.delete({where:{id:pendingRace[0].value.id}});
  } else {
   await assert.rejects(intercity.acceptOffer(passenger.id,pendingRace[1].value.id,999),/Цена предложения изменилась/);
   await intercity.withdrawOffer(drivers[0].userId,pendingRace[1].value.id);
  }
  await p.intercityOffer.deleteMany({where:{requestId:market.id}});
  await p.intercityRequest.delete({where:{id:market.id}});
  const farData={passengerId:passenger.id,mode:'CITY',requestType:'CITY_AUCTION',fromLng:82.6,toLat:49.96,toLng:82.61,fromAddress:'Far pickup',toAddress:'Other B',price:750,priceSource:'DRIVER_OFFER',status:'SEARCHING_DRIVER',paymentMethod:'CASH'};
  const inRange=await p.order.create({data:{...farData,fromLat:50.35}});
  const outOfRange=await p.order.create({data:{...farData,fromLat:50.45}});
  const radiusFeed=await driverApi.getNearbyOrders(drivers[0].userId,true);
  assert.ok(radiusFeed.some(item=>item.id===inRange.id && item.distanceKm>40));
  assert.ok(!radiusFeed.some(item=>item.id===outOfRange.id));
  await assert.rejects(service.createOrderOffer(outOfRange.id,drivers[0].userId,{price:750}),/недоступен/);
  const inRangeOffer=await service.createOrderOffer(inRange.id,drivers[0].userId,{price:750});
  await service.rejectOrderOffer(inRangeOffer.id,passenger.id);
  await p.orderOffer.delete({where:{id:inRangeOffer.id}});
  await p.order.deleteMany({where:{id:{in:[another.id,inRange.id,outOfRange.id]}}});
  assert.equal(await score(drivers[0]),82);await assert.rejects(service.acceptOrderOffer(offer.id,passenger.id));
  const rejectedView=await service.getOrder(order.id,{userId:drivers[0].userId,role:'PASSENGER'});assert.equal(rejectedView.offers.find(item=>item.id===offer.id).status,'REJECTED');await assert.rejects(service.getOrder(order.id,{userId:'unrelated-user',role:'PASSENGER'}));
  const expired=await service.createOrderOffer(order.id,drivers[1].userId,{price:800});await p.orderOffer.update({where:{id:expired.id},data:{expiresAt:new Date(Date.now()-16000)}});await assert.rejects(service.acceptOrderOffer(expired.id,passenger.id));
  assert.equal((await driverApi.rejectOrder(drivers[2].userId,order.id)).dismissedInvitation,true);assert.equal(await score(drivers[2]),0);
  await p.orderAuctionInvitation.updateMany({where:{orderId:order.id,driverId:drivers[3].id},data:{expiresAt:new Date(Date.now()-1000)}});await dispatch.processQueue();assert.equal((await p.orderOffer.findUnique({where:{id:expired.id}})).status,'EXPIRED');assert.equal(await score(drivers[1]),82);assert.equal(await score(drivers[3]),82);
  assert.equal((await p.driverOnline.findUniqueOrThrow({where:{driverId:drivers[3].id}})).isOnline,true);
  assert.ok((await driverApi.getNearbyOrders(drivers[3].userId,true)).some(item=>item.id===order.id));
  assert.ok(!(await driverApi.getNearbyOrders(drivers[2].userId)).some(item=>item.id===order.id));
  assert.ok((await driverApi.getNearbyOrders(drivers[2].userId,true)).some(item=>item.id===order.id));
  const reopened=await service.createOrderOffer(order.id,drivers[2].userId,{price:825});
  await service.rejectOrderOffer(reopened.id,passenger.id);
  const fromBoard=await service.createOrderOffer(order.id,drivers[3].userId,{price:850});
  assert.equal(fromBoard.price,850);
  await service.rejectOrderOffer(fromBoard.id,passenger.id);
  await p.orderOffer.updateMany({where:{orderId:order.id},data:{status:'REJECTED'}});
  const beforeRound=pushes.length;await dispatch.assignCityOrder(order.id);assert.equal(pushes.length,beforeRound);
  await p.orderAuctionInvitation.updateMany({where:{orderId:order.id},data:{createdAt:new Date(Date.now()-120000)}});
  await p.orderOffer.updateMany({where:{orderId:order.id},data:{updatedAt:new Date(Date.now()-61000)}});
  await dispatch.assignCityOrder(order.id);assert.equal(pushes.length,beforeRound+4);
  assert.equal(await p.orderAuctionInvitation.count({where:{orderId:order.id,status:'PENDING'}}),4);
  assert.equal(await score(drivers[0]),82);assert.equal(await score(drivers[1]),82);
  const newPrice=await service.increaseAuctionPrice(order.id,passenger.id);assert.equal(newPrice.price,800);
  assert.equal(pushes.length,beforeRound+8);assert.equal(await score(drivers[0]),82);
  await assert.rejects(service.increaseAuctionPrice(order.id,drivers[0].userId));
  await p.order.update({where:{id:order.id},data:{status:'CANCELLED'}});await p.driverOnline.updateMany({where:{driverId:{in:drivers.map(d=>d.id)}},data:{isOnline:true,lastLocationAt:new Date()}});
  const second=await create();const a=await service.createOrderOffer(second.id,drivers[0].userId,{price:700});const b=await service.createOrderOffer(second.id,drivers[1].userId,{price:900});await p.orderOffer.update({where:{id:a.id},data:{expiresAt:new Date(Date.now()+1200)}});
  let lockReady;const locked=new Promise(resolve=>{lockReady=resolve});
  const hold=p.$transaction(async tx=>{await tx.$executeRaw`SELECT pg_advisory_xact_lock(741302091)`;lockReady();await new Promise(resolve=>setTimeout(resolve,1350));});
  await locked;
  const accepted=service.acceptOrderOffer(a.id,passenger.id);
  await hold;
  assert.equal((await accepted).selectedOfferId,a.id);
  await assert.rejects(service.acceptOrderOffer(b.id,passenger.id));
  const trip=await p.order.findUnique({where:{id:second.id}});assert.equal(trip.status,'DRIVER_EN_ROUTE');assert.ok([700,900].includes(trip.price));assert.equal(await p.orderAuctionInvitation.count({where:{orderId:second.id,status:'PENDING'}}),0);await assert.rejects(service.rejectOrderOffer(trip.selectedOfferId,passenger.id));assert.equal(await score({id:trip.driverId}),82);
  await p.order.update({where:{id:trip.id},data:{status:'IN_PROGRESS'}});
  await assert.rejects(service.cancelOrder(trip.id,passenger.id));
  await assert.rejects(service.updateOrderStatus(trip.id,'CANCELLED',{userId:passenger.id,role:'ADMIN'}));
  const share=await service.createTripShare(trip.id,passenger.id);assert.ok(share.url.includes('/#/trip/'));
  const view=await service.getSharedTrip(share.token);assert.equal(view.status,'IN_PROGRESS');assert.equal(view.passengerId,undefined);assert.equal(view.driver.user,undefined);
  await assert.rejects(service.createTripShare(trip.id,'unrelated-user'));
  await assert.rejects(service.getSharedTrip(share.token+'tampered'));
  const winner=drivers.find(driver=>driver.id===trip.driverId);
  const charged=await p.walletTransaction.findFirst({where:{orderId:trip.id,type:'ORDER_COMMISSION_DEBIT'}});
  assert.equal(charged.amount,70);
  queuedPassenger=await p.user.create({data:{phone:key+'-q',password:'test-only',name:'Queued Passenger',refCode:key+'-q',refLink:'test-only'}});
  await p.driverOnline.update({where:{driverId:winner.id},data:{lastLat:49.9595,lastLng:82.61,lastLocationAt:new Date()}});
  const makeNext=()=>service.createOrder(queuedPassenger.id,{fromLat:49.9601,fromLng:82.61,toLat:49.98,toLng:82.62,fromAddress:'Next pickup',toAddress:'Next destination',mode:'CITY',requestType:'CITY_AUCTION',desiredPrice:700,paymentMethod:'CASH'});
  const queued=await makeNext();
  assert.ok((await driverApi.getNearbyOrders(winner.userId)).some(item=>item.id===queued.id && item.isNextCityOffer));
  await driverApi.rejectOrder(winner.userId,queued.id);
  assert.ok(!(await driverApi.getNearbyOrders(winner.userId)).some(item=>item.id===queued.id));
  assert.ok((await driverApi.getNearbyOrders(winner.userId,true)).some(item=>item.id===queued.id));
  await p.driverOnline.update({where:{driverId:winner.id},data:{lastLat:49.94}});
  assert.ok(!(await driverApi.getNearbyOrders(winner.userId,true)).some(item=>item.id===queued.id));
  await p.driverOnline.update({where:{driverId:winner.id},data:{lastLat:49.9595}});
  const queuedOffer=await service.createOrderOffer(queued.id,winner.userId,{price:700});
  assert.equal((await service.acceptOrderOffer(queuedOffer.id,queuedPassenger.id)).status,'DRIVER_QUEUED');
  await service.sendOrderChatMessage(queued.id,{userId:queuedPassenger.id},'Жду у подъезда');
  assert.equal((await service.getOrderChat(queued.id,{userId:winner.userId}))[0].text,'Жду у подъезда');
  await service.cancelOrder(queued.id,queuedPassenger.id);
  assert.equal((await p.wallet.findUnique({where:{userId:winner.userId}})).money,9860);
  const successor=await makeNext();
  const successorOffer=await service.createOrderOffer(successor.id,winner.userId,{price:700});
  assert.equal((await service.acceptOrderOffer(successorOffer.id,queuedPassenger.id)).status,'DRIVER_QUEUED');
  assert.equal((await driverApi.getActiveOrder(winner.userId)).id,trip.id);
  await service.updateOrderStatus(trip.id,'COMPLETED',{userId:winner.userId,role:'DRIVER'});
  assert.equal((await driverApi.getActiveOrder(winner.userId)).id,successor.id);
  assert.equal((await p.wallet.findUnique({where:{userId:winner.userId}})).money,9790);

  assert.equal((await service.getSharedTrip(share.token)).driver.online,null);
 }finally{
  if(oldSecret===undefined)delete process.env.JWT_SECRET;else process.env.JWT_SECRET=oldSecret;
  if(passenger){const ids=(await p.order.findMany({where:{passengerId:{in:[passenger.id,...(queuedPassenger?[queuedPassenger.id]:[])]}},select:{id:true}})).map(x=>x.id);await p.orderChatMessage.deleteMany({where:{orderId:{in:ids}}});await p.walletTransaction.deleteMany({where:{orderId:{in:ids}}});await p.rideEvent.deleteMany({where:{orderId:{in:ids}}});await p.orderOffer.deleteMany({where:{orderId:{in:ids}}});await p.order.deleteMany({where:{id:{in:ids}}});}
  await p.driverActivityEvent.deleteMany({where:{driverId:{in:drivers.map(d=>d.id)}}});for(const d of drivers){await p.driverOnline.deleteMany({where:{driverId:d.id}});await p.driverServiceStats.deleteMany({where:{driverId:d.id}});await p.driverProfile.delete({where:{id:d.id}});await p.wallet.deleteMany({where:{userId:d.userId}});await p.user.delete({where:{id:d.userId}});}if(queuedPassenger)await p.user.delete({where:{id:queuedPassenger.id}});if(passenger)await p.user.delete({where:{id:passenger.id}});if(city)await p.city.delete({where:{id:city.id}});await p.$disconnect();
 }
});
