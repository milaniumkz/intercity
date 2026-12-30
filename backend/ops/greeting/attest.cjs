// Executed in the original server image on the pinned SSH connection.
const {createPublicKey}=require('crypto');
const jwt=require('jsonwebtoken');
async function verify(){
 const {token,owner,run,sha,branch,artifact}=JSON.parse(require('fs').readFileSync(0,'utf8'));
 const issuer='https://token.actions.githubusercontent.com';
 const audience='intercity:ny2027:'+branch+':'+sha+':'+artifact;
 const header=jwt.decode(token,{complete:true}).header;
 if(header.alg!=='RS256'||header.jku||header.jwk||header.x5u)throw Error();
 const r=await fetch(issuer+'/.well-known/jwks',{redirect:'error',signal:AbortSignal.timeout(8000)});
 if(!r.ok)throw Error();
 const keys=(await r.json()).keys.filter(k=>k.kid===header.kid&&k.kty==='RSA'&&k.use==='sig'&&(!k.alg||k.alg==='RS256'));
 if(keys.length!==1)throw Error();
 const c=jwt.verify(token,createPublicKey({key:keys[0],format:'jwk'}),{issuer,audience,algorithms:['RS256'],maxAge:90});
 const repo='milaniumkz/intercity',ref='refs/heads/ops/ny2027-'+branch;
 const required={repository:repo,repository_id:'1405844620',actor_id:owner,repository_owner_id:owner,
   event_name:'push',environment:'production',run_id:run,run_attempt:'1',sha,workflow_sha:sha,ref,
   sub:'repo:milaniumkz@'+owner+'/intercity@1405844620:environment:production',
   workflow_ref:repo+'/.github/workflows/ny2027-operation.yml@'+ref};
 if(Object.entries(required).some(([k,v])=>c[k]!==v)||!c.jti||!Number.isSafeInteger(c.exp)||!Number.isSafeInteger(c.iat)||c.exp-c.iat>600||c.iat>Date.now()/1000)throw Error();
 if(process.env.RELEASE_SHA!=='50e4728150e4dc9460913f56da4936dab184f5e8')throw Error();
 process.stdout.write([branch,sha,owner,run,artifact].join(' '));
}
verify().catch(()=>{process.exitCode=1});
