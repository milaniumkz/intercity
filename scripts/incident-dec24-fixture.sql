CREATE TABLE public."TechEvent" (at timestamp, action text, stage text,status int,message text,"objectId" text,"userId" text);
CREATE TABLE public."TechReport" (at timestamp,kind text,status text,version text);
INSERT INTO "TechReport" VALUES ('2026-12-26 15:00','DEPLOYMENT','SUCCESS','9cefc0882c0c43f40638e6d3be204fe906e3abb6'),('2026-12-27 20:25','DEPLOYMENT','SUCCESS','unknown-fixture-secret');
INSERT INTO "TechEvent" VALUES
 ('2026-12-27 08:01','POST /api/intercity/requests/:id/status','FINISH',200,null,'synthetic-id','synthetic-actor'),
 ('2026-12-27 08:02','POST /api/intercity/requests/:id/status','ABORTED',200,null,'synthetic-id','synthetic-actor'),
 ('2026-12-27 08:03','POST /api/intercity/requests/:id/status','FINISH',400,'Invalid intercity request status transition','synthetic-id','synthetic-actor'),
 ('2026-12-27 08:04','POST /api/intercity/requests/:id/status','FINISH',200,null,'synthetic-id','synthetic-actor'),
 ('2026-12-27 08:10','POST /api/intercity/requests/:id/status','FINISH',400,'Invalid intercity request status transition','synthetic-id','other-actor'),
 ('2026-12-27 20:15','POST /api/intercity/requests','FINISH',400,'From and to locations are required',null,'synthetic-actor'),
 ('2026-12-28 01:15','POST /api/orders','FINISH',400,'fixture-secret-unknown',null,'synthetic-actor'),
 ('2026-12-28 01:16','POST /api/unknown/fixture-secret','FINISH',400,'fixture-secret',null,'synthetic-actor'),
 ('2026-12-27 11:10','POST /api/orders','FINISH',400,'fixture-secret',null,null),
 ('2026-12-28 02:00','POST /api/orders','FINISH',400,'fixture-secret',null,null);
