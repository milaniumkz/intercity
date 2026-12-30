"""Offline candidate only. No credential provisioning or activation interface."""
from pathlib import Path
import fcntl, json, os, subprocess, time, tempfile
SHA='2708424b5588d723ee6cb033061a2c303369e5c7'
BASE='50e4728150e4dc9460913f56da4936dab184f5e8'
RUN='52761262634'
NAME='intercity-ny2027-worker'
END=1798754460
ROOT=Path('/opt/intercity/ny2027')/SHA
RAM=Path('/run/intercity-ny2027-'+SHA)
def call(*args,stdin=None):
    return subprocess.run(args,input=stdin,text=True,stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,timeout=10,check=True).stdout.strip()
def eligible(old,boot,now,state):
    return (old['boot']!=boot and 1798638000<=now<END
        and state['Id']==old['id'] and state['Name']=='/'+NAME
        and state['Image']==old['image'] and state['State']['Status']=='exited'
        and state['Config']['Labels']['intercity.greeting']==SHA
        and state['HostConfig']['RestartPolicy']==dict(Name='on-failure',MaximumRetryCount=4))
def active():
    return call('docker','exec','-i','intercity-postgres','sh','-c',
        'exec psql -XqAt -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"',
        stdin=f"""BEGIN READ ONLY;
        SELECT count(*)=1 FROM "GreetingAuthorization"
        WHERE "runId"='{RUN}' AND "release"='{SHA}' AND "revokedAt" IS NULL
        AND "expiresAt"=to_timestamp({END}) AND clock_timestamp()<"expiresAt"
        AND abs(extract(epoch from clock_timestamp())-{int(time.time())})<5
        AND (SELECT count(*) FROM "GreetingWindow" WHERE "authorizationId"='{RUN}')=13;
        ROLLBACK;""")=='t'
def resume(old,boot,inspect,permit,restore,start,clock):
    def ready():
        return eligible(old,boot,clock(),inspect()) and permit()
    if not ready(): return False
    restore()
    if not ready(): return False
    start(old['id'])
    return True
def restore():
    src=Path(os.environ['CREDENTIALS_DIRECTORY'])
    with tempfile.TemporaryDirectory(dir=RAM.parent) as tmp:
        work=Path(tmp)/'live'
        for mode in ('worker','report'):
            folder=work/mode
            folder.mkdir(parents=True,mode=0o700)
            data=(src/mode).read_bytes()
            cfg=json.loads(data)
            if cfg['mode']!=mode: raise ValueError()
            if mode=='worker' and (cfg['NY_RELEASE']!=SHA or cfg['NY_RUN_ID']!=RUN): raise ValueError()
            (folder/'policy.json').write_bytes(data)
        (work/'worker/provider.json').write_bytes((src/'provider').read_bytes())
        RAM.mkdir(mode=0o700)
        work.rename(RAM/'live')
def main():
    os.umask(0o077)
    old=json.loads(Path('/etc/ny2027-resume/manifest.json').read_text())
    boot=Path('/proc/sys/kernel/random/boot_id').read_text().strip()
    if boot==old['boot'] or time.time()>=END: return
    os.chdir(ROOT)
    with open('lock','r') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        if RAM.exists() or call('stat','-f','-c','%T','/run')!='tmpfs': return
        call('sha256sum','--quiet','-c','checksums')
        def inspect():
            if call('docker','ps','-aq','--no-trunc','--filter','label=intercity.greeting')!=old['id']: raise ValueError()
            if call('docker','exec','intercity-backend','printenv','RELEASE_SHA')!=BASE: raise ValueError()
            return json.loads(call('docker','inspect',NAME))[0]
        for _ in range(45):
            if time.time()>=END: return
            if call('timedatectl','show','-p','NTPSynchronized','--value')=='yes':
                try:
                    if active(): break
                except subprocess.CalledProcessError: pass
            time.sleep(3)
        else: return
        resume(old,boot,inspect,active,restore,lambda ident:call('docker','start',ident),time.time)
if __name__=='__main__': main()
