const {test}=require('node:test');const assert=require('node:assert/strict');
const {intercityCityPoint}=require('../dist/src/common/intercity-city-point');
const {matchesIntercityOrigin}=require('../dist/src/common/intercity-origin-expansion');
const {IntercityService}=require('../dist/src/intercity/intercity.service');
test('city-only Novosibirsk pickup resolves locally, unknown and ambiguous cities do not',()=>{
 const p=intercityCityPoint('Новосибирск, Россия');assert(p&&p.lat>54&&p.lat<56&&p.lng>82&&p.lng<84);assert.equal(intercityCityPoint('несуществующий город'),null);assert.equal(intercityCityPoint(''),null);
 assert(intercityCityPoint('Алматы').lat>43 && intercityCityPoint('Алматы').lat<44);
 assert.equal(intercityCityPoint('Ивановка'),null);
});
test('missing coordinates and stale GPS use the selected city but fresh GPS keeps the radius',()=>{
 const now=new Date();const request={fromCity:'Новосибирск, Россия',toCity:'Усть-Каменогорск',fromLat:55.03,fromLng:82.92};
 const stale={lastLat:54.96,lastLng:82.83,lastLocationAt:new Date(now-16*60000)};
 assert.equal(matchesIntercityOrigin(request,[],stale,now,'Новосибирск'),true);
 assert.equal(matchesIntercityOrigin(request,[],stale,now,'Омск'),false);
 assert.equal(matchesIntercityOrigin(request,[],{...stale,lastLat:60,lastLocationAt:now},now,'Новосибирск'),false);
 assert.equal(matchesIntercityOrigin({...request,fromLat:null,fromLng:null},[],{...stale,lastLocationAt:now},now,'Новосибирск'),true);
});
test('unknown city with missing coordinates is rejected before a request can be stored',async()=>{
 const p={appSettings:{findUnique:async()=>null}};
 const service=new IntercityService(p,{}, {},{},{});
 await assert.rejects(service.createRequest('fixture',{requestType:'INTERCITY',fromCity:'несуществующий город',toCity:'Омск',date:new Date(Date.now()+86400000),price:1000}),/Выберите город отправления/);
});
const database=process.env.DISPATCH_TEST_DATABASE_URL;
test('driver feed returns all three same-city requests with stale GPS and no active routes',{skip:!database},async()=>{
 const {PrismaClient}=require('@prisma/client');const {randomUUID}=require('node:crypto');const {DriverService}=require('../dist/src/driver/driver.service');
 const url=new URL(database);assert.equal(url.hostname,'127.0.0.1');assert.equal(url.pathname,'/dispatch_test');const p=new PrismaClient({datasources:{db:{url:database}}});const rollback=Error('rollback fixture');
 try{await assert.rejects(p.$transaction(async tx=>{
 const db=new Proxy(tx,{get:(target,key)=>key==='$transaction'?fn=>fn(db):target[key]});
 const city=await tx.city.create({data:{name:'QA Новосибирск '+randomUUID(),lat:55.03,lng:82.92}});
 const user=async role=>{const id=randomUUID();return tx.user.create({data:{phone:'qa:'+id,name:'Fixture',password:'fixture',refCode:id,refLink:'',cityId:city.id,role}})};
 const driver=await user('DRIVER'),passenger=await user('PASSENGER');const profile=await tx.driverProfile.create({data:{userId:driver.id,status:'ACTIVE',acceptIntercity:true}});
 await tx.driverOnline.create({data:{driverId:profile.id,cityId:city.id,isOnline:false,lastLat:54.96,lastLng:82.83,lastLocationAt:new Date(Date.now()-20*60000)}});
 const requests=[];for(const price of [4000,6100,30000])requests.push(await tx.intercityRequest.create({data:{passengerId:passenger.id,fromCity:city.name+', Россия',toCity:'Усть-Каменогорск',fromLat:price===30000?null:55.03,fromLng:price===30000?null:82.92,date:new Date(Date.now()+86400000),price,status:'OPEN',requestType:'INTERCITY'}}));
 const service=new DriverService(db,{});let feed=await service.getMatchingIntercityRequests(driver.id);assert(requests.every(r=>feed.some(x=>x.id===r.id)));
 await tx.driverOnline.update({where:{driverId:profile.id},data:{lastLat:60,lastLng:90,lastLocationAt:new Date()}});
 feed=await service.getMatchingIntercityRequests(driver.id);assert(!feed.some(r=>r.id===requests[0].id));assert(feed.some(r=>r.id===requests[2].id));
 throw rollback;
 },{timeout:30000}),e=>e===rollback);}finally{await p.$disconnect()}
});
