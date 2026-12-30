import { ForbiddenException } from '@nestjs/common';
import { createHash, createPublicKey } from 'node:crypto';
import { JwtService } from '@nestjs/jwt';
import { messages } from './greeting-plan';

const issuer='https://token.actions.githubusercontent.com';
const repo='milaniumkz/intercity';
const ref='refs/heads/ops/ny2027-launch-01';
const env='production';
const hash=(value:string)=>createHash('sha256').update(value).digest('hex');
export const greetingScope=hash(JSON.stringify(['ny2027/v1',messages,['RU','KZ'],['DRIVER','PASSENGER'],
    'valid-city-only','2026-12-30 immediate','2026-12-31T10:00Z','2027-01-01T00:00 local']));
export const endOfSchedule=Date.parse('2026-12-31T22:01:00Z');
function requireClaim(value:unknown):asserts value {
    if(!value) throw new ForbiddenException('Invalid greeting authorization');
}
export function policy(){
    // Provisioned out of band in the restricted service, never from the request.
    const {NY_REPO_ID:repository_id,NY_ACTOR_ID:actor_id,NY_RUN_ID:run_id,NY_RELEASE:sha,NY_REVISION:revision}=process.env;
    requireClaim([repository_id,actor_id,run_id].every(v=>v&&/^[1-9]\d{0,19}$/.test(v)));
    requireClaim(/^[0-9a-f]{40}$/.test(sha||'')&&/^\d{13}\.[0-9a-f]{64}$/.test(revision||''));
    return {repository_id,actor_id,run_id,sha,revision};
}

export async function verifyActivation(token:string,now:Date){
    const p=policy();
    requireClaim(typeof token==='string'&&token.length<16384&&+now>=Date.parse('2026-12-29T19:00Z')&&+now<endOfSchedule);
    const audience='intercity:ny2027:activate:'+greetingScope+':'+p.revision;
    const jwt=new JwtService();
    const header=jwt.decode(token,{complete:true})?.header;
    requireClaim(header?.alg==='RS256'&&typeof header.kid==='string'&&!header.jku&&!header.jwk&&!header.x5u);
    const response=await fetch(issuer+'/.well-known/jwks',{redirect:'error',signal:AbortSignal.timeout(4000)});
    requireClaim(response.ok);
    const keys=(await response.json() as any).keys.filter(k=>k.kid===header.kid&&k.kty==='RSA'&&k.use==='sig'&&(!k.alg||k.alg==='RS256'));
    requireClaim(keys.length===1);
    const key=createPublicKey({key:keys[0],format:'jwk'});
    const seconds=Math.floor(+now/1000);
    const c=jwt.verify(token,{publicKey:key.export({type:'spki',format:'pem'}),algorithms:['RS256'],
        issuer,audience,clockTimestamp:seconds,maxAge:90});
    const expected={aud:audience,sub:'repo:milaniumkz@'+p.actor_id+'/intercity@'+p.repository_id+':environment:'+env,environment:env,repository_owner_id:p.actor_id,
        repository:repo,repository_id:p.repository_id,actor_id:p.actor_id,run_id:p.run_id,
        run_attempt:'1',sha:p.sha,workflow_sha:p.sha,ref,event_name:'push',
        workflow_ref:repo+'/.github/workflows/ny2027-operation.yml@'+ref};
    requireClaim(Object.entries(expected).every(([k,v])=>c[k]===v));
    requireClaim(typeof c.jti==='string'&&c.jti.length>=16&&c.jti.length<=200&&
        Number.isSafeInteger(c.iat)&&Number.isSafeInteger(c.exp)&&c.iat<=seconds&&c.exp>seconds&&c.exp-c.iat<=600);
    return {runId:p.run_id,actorId:p.actor_id,release:p.sha,nonceHash:hash(c.jti),revision:p.revision,
        scope:greetingScope,expiresAt:new Date(endOfSchedule),useBefore:Math.min(c.exp,c.iat+90)*1000};
}
