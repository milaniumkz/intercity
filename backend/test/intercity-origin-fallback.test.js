const {test}=require('node:test');const assert=require('node:assert/strict');
const {intercityCityPoint}=require('../dist/src/common/intercity-city-point');
const {matchesIntercityOrigin}=require('../dist/src/common/intercity-origin-expansion');
const {IntercityService}=require('../dist/src/intercity/intercity.service');
test('city-only Novosibirsk pickup resolves locally, unknown and ambiguous cities do not',()=>{
 const p=intercityCityPoint('Новосибирск, Россия');assert(p&&p.lat>54&&p.lat<56&&p.lng>82&&p.lng<84);assert.equal(intercityCityPoint('несуществующий город'),null);assert.equal(intercityCityPoint(''),null);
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
