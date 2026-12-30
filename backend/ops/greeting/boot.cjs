// Dedicated entrypoint in the already deployed image. Read only one role's private mount.
const fs=require('node:fs');
const [mode]=process.argv.slice(2);
if(!['report','activate','worker'].includes(mode)||process.argv.length!==3)throw Error('Invalid mode');
const dir='/run/ny/';
const config=JSON.parse(fs.readFileSync(dir+'policy.json','utf8'));
if(config.mode!==mode) throw Error('Invalid policy');
const db=new URL(config.db);
const user={report:'ny2027_inspect',activate:'ny2027_issue',worker:'ny2027_worker'}[mode];
if(db.username!==user || db.protocol!=='postgresql:')throw Error('Invalid role');
process.env.DATABASE_URL=config.db;
process.env.NY2027_ENABLED=mode==='report'?'0':'1';
for(const k of ['NY_RELEASE','NY_ACTOR_ID','NY_RUN_ID','NY_REPO_ID','NY_REVISION'])if(config[k])process.env[k]=config[k];
if(mode==='worker'){
    process.env.GOOGLE_APPLICATION_CREDENTIALS=dir+'provider.json';
    const creds=JSON.parse(fs.readFileSync(dir+'provider.json','utf8'));
    if(creds.project_id!=='inter-city-pkzpps'||!creds.private_key||!creds.client_email)throw Error('Provider not ready');
}
const entry='/app/dist/src/admin/greeting-'+mode+'.cli.js';
process.argv=[process.execPath,entry];
require('node:module').runMain(entry);
