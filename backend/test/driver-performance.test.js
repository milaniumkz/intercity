const {test}=require('node:test');const assert=require('node:assert/strict');
const {driverPriority,driverPerformance}=require('../dist/src/common/driver-performance');
const now=new Date('2026-10-09T12:00:00Z');
test('priority breakdown equals the actual dispatch bonus and expiry removes only the expired bonus',()=>{
 const d={priorityFlags:{hasCheckers:true,hasBranding:true},rating:{ratingAvg:4.95,ratingCount:10},serviceStats:{serviceStartAt:new Date('2026-10-06T11:00:00Z')},fuelBonus:{bonusActiveUntil:new Date('2026-10-09T12:01:00Z')}};
 assert.equal(driverPriority(d,now).total,27);
 d.rating.ratingAvg=4.9;d.fuelBonus.bonusActiveUntil=now;
 assert.equal(driverPriority(d,now).total,15);
 assert.equal(driverPriority({serviceStats:{serviceStartAt:new Date('2026-10-10')}},now).total,0);
});
test('activity distinguishes healthy, warning, low and blocked and reflects expiry recovery',(t)=>{
 const previous=process.env.DRIVER_ACTIVITY_ENABLED;process.env.DRIVER_ACTIVITY_ENABLED='true';
 t.after(()=>{if(previous===undefined)delete process.env.DRIVER_ACTIVITY_ENABLED;else process.env.DRIVER_ACTIVITY_ENABLED=previous;});
 for(const [score,level]of [[100,'green'],[70,'green'],[69,'yellow'],[30,'yellow'],[29,'red'],[1,'red'],[0,'blocked']])assert.equal(driverPerformance({serviceStats:{activityScore:score}},now).activity.level,level);
 const d={serviceStats:{activityScore:0,activityBlockedUntil:new Date('2026-10-09T12:01:00Z')}};
 assert.equal(driverPerformance(d,now).activity.blocked,true);
 d.serviceStats.activityBlockedUntil=now;
 const a=driverPerformance(d,now).activity;assert.equal(a.score,30);assert.equal(a.level,'yellow');assert.equal(a.blocked,false);
 assert.equal(d.serviceStats.activityScore,0);
});

test('the dashboard priority equals the score used to dispatch a real driver',async()=>{
 const {AutoDispatchService}=require('../dist/src/orders/auto-dispatch.service');
 const driver={priorityFlags:{hasCheckers:true,hasBranding:true},rating:{ratingAvg:4.95,ratingCount:10},serviceStats:{activityScore:100,serviceStartAt:new Date(Date.now()-3*86400000-60000)},fuelBonus:{bonusActiveUntil:new Date(Date.now()+60000)}};
 const service=new AutoDispatchService({}, {}, {});
 const score=await service.computeScore({driverId:'test',distanceFromPassenger:0,driver},0,0);
 assert.equal(score.priorityScore,driverPerformance(driver).priority.total);
});

test('own profile exposes performance alongside the existing completed-trip counters',async()=>{
 const {DriverService}=require('../dist/src/driver/driver.service');
 const profile={id:'driver',rating:{ratingAvg:4.8,ratingCount:12},priorityFlags:{hasCheckers:true},serviceStats:{activityScore:97}};
 const prisma={appSettings:{findMany:async()=>[]},driverProfile:{findUnique:async()=>profile},order:{count:async()=>3,findFirst:async()=>null},intercityRequest:{count:async()=>1},intercityOffer:{findFirst:async({where})=>{assert.equal(where.driverId,'user');assert.deepEqual(where.request,{status:'OPEN'});return {id:'market-offer',requestId:'market-request'};}}};
 const result=await new DriverService(prisma,{}, {}, {}, {}).getMyProfile('user');
 assert.deepEqual(result.pendingMarketOffer,{id:'market-offer',requestId:'market-request'});
 assert.equal(result.performance.activity.enabled,false);assert.equal(result.performance.activity.score,100);assert.equal(result.performance.rating.average,4.8);
 assert.equal(result.performance.priority.total,5);assert.equal(result.todayCompletedOrders,4);assert.equal(result.completedTrips,4);
});

test('unrated drivers have no confirmed rating score or high-rating priority bonus', async()=>{
 const {AutoDispatchService}=require('../dist/src/orders/auto-dispatch.service');
 const service=new AutoDispatchService({}, {}, {});
 const base={priorityFlags:{hasCheckers:true},serviceStats:{activityScore:100}};
 const unrated={...base,rating:{ratingAvg:5,ratingCount:0}};
 const rated={...base,rating:{ratingAvg:4.95,ratingCount:10}};
 assert.equal(driverPriority(unrated).total,5);
 assert.equal(driverPerformance(unrated).rating.average,null);
 const low=await service.computeScore({driverId:'unrated',distanceFromPassenger:1,driver:unrated},0,0);
 const high=await service.computeScore({driverId:'rated',distanceFromPassenger:1,driver:rated},0,0);
 assert.equal(low.ratingScore,0);
 assert.equal(high.ratingScore,24.75);
 assert.ok(high.totalScore>low.totalScore);
 assert.equal(high.activityScore,0);
 assert.equal(high.priorityScore,15);
});

 test('dispatch sorts priority first, then activity and confirmed rating before distance',()=>{
 const {compareDriverScores}=require('../dist/src/orders/auto-dispatch.service');
 const scores=[{driverId:'low-rating',priorityScore:0,activityScore:41,ratingScore:15,distanceScore:50},
 {driverId:'best',priorityScore:28,activityScore:44,ratingScore:25,distanceScore:0},
 {driverId:'middle',priorityScore:10,activityScore:41,ratingScore:25,distanceScore:50}];
 assert.deepEqual(scores.sort(compareDriverScores).map(s=>s.driverId),['best','middle','low-rating']);
 assert.ok(compareDriverScores({driverId:'a',priorityScore:0,activityScore:44,ratingScore:15,distanceScore:0},{driverId:'b',priorityScore:0,activityScore:41,ratingScore:25,distanceScore:50})<0);
 });
 test('service priority is monthly, including month-end anniversaries',()=>{
 const d={serviceStats:{serviceStartAt:new Date('2026-01-31T12:00:00Z')}};
 for(const [at,expected]of [['2026-02-28T11:59:59Z',0],['2026-02-28T12:00:00Z',2],['2026-03-30T12:00:00Z',2],['2026-03-31T12:00:00Z',4]]) assert.equal(driverPriority(d,new Date(at)).total,expected);
 });
