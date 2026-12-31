CREATE TABLE public."TechEvent" (at timestamp, action text, stage text,status int,message text,"objectId" text,"userId" text);
CREATE TABLE public."TechReport" (at timestamp,kind text,status text,version text);
INSERT INTO "TechReport" VALUES ('2026-12-30 14:00','DEPLOYMENT','SUCCESS','9cefc0882c0c43f40638e6d3be204fe906e3abb6'),('2026-12-30 16:25','DEPLOYMENT','SUCCESS','unknown-fixture-secret');
INSERT INTO "TechEvent" VALUES
 ('2026-12-30 15:25','POST /api/intercity/requests/:id/status','FINISH',200,null,'synthetic-id','synthetic-actor'),
 ('2026-12-30 15:26','POST /api/intercity/requests/:id/status','ABORTED',200,null,'synthetic-id','synthetic-actor'),
 ('2026-12-30 15:27','POST /api/intercity/requests/:id/status','FINISH',400,'Invalid intercity request status transition','synthetic-id','synthetic-actor'),
 ('2026-12-30 15:28','POST /api/intercity/requests/:id/status','FINISH',200,null,'synthetic-id','synthetic-actor'),
 ('2026-12-30 15:34','POST /api/intercity/requests/:id/status','FINISH',400,'Invalid intercity request status transition','synthetic-id','other-actor'),
 ('2026-12-30 16:15','POST /api/intercity/requests','FINISH',400,'From and to locations are required',null,'synthetic-actor'),
 ('2026-12-30 16:45','POST /api/orders','FINISH',400,'fixture-secret-unknown',null,'synthetic-actor'),
 ('2026-12-30 16:46','POST /api/unknown/fixture-secret','FINISH',400,'fixture-secret',null,'synthetic-actor'),
 ('2026-12-30 14:59','POST /api/orders','FINISH',400,'fixture-secret',null,null),
 ('2026-12-30 17:00','POST /api/orders','FINISH',400,'fixture-secret',null,null);
ALTER TABLE public."TechEvent" ADD COLUMN "actorId" text;

CREATE TABLE public."Order" (id text PRIMARY KEY);
CREATE TABLE public."IntercityRequest" (id text PRIMARY KEY);
