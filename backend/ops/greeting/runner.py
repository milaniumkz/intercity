"""Owner-only control channel. No assertion is placed on a command line or in a log."""
import os,json,sys,re,base64,hashlib,subprocess,urllib.request,urllib.parse,shlex,select
from pathlib import Path
class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self,*args): raise ValueError()
def require(value):
    if not value: raise ValueError()
def assertion(aud):
    u=os.environ['ACTIONS_ID_TOKEN_REQUEST_URL']
    url=urllib.parse.urlparse(u)
    require(url.scheme=='https' and url.hostname.endswith('.actions.githubusercontent.com'))
    request=urllib.request.Request(u+'&'+urllib.parse.urlencode({'audience':aud}),headers={'Authorization':'Bearer '+os.environ['ACTIONS_ID_TOKEN_REQUEST_TOKEN']})
    with urllib.request.build_opener(NoRedirect).open(request,timeout=8) as result:
        token=json.load(result)['value']
    require(re.fullmatch(r'[a-zA-Z0-9_.-]{100,16384}',token))
    return token
def run():
    e=os.environ
    sha=e['GITHUB_SHA']
    branch=e['GITHUB_REF_NAME'].removeprefix('ops/ny2027-')
    require(e['GITHUB_ACTOR_ID']==e['OWNER_ID'] and e['GITHUB_RUN_ATTEMPT']=='1' and re.fullmatch(r'(rehearse|stage|launch|report|stop)-[0-9]{2}',branch))
    archive=Path(e['RUNNER_TEMP'],'archive.tgz').read_bytes()
    digest=hashlib.sha256(archive).hexdigest()
    proof=assertion('intercity:ny2027:'+branch+':'+sha+':'+digest)
    envelope=json.dumps(dict(token=proof,owner=e['OWNER_ID'],run=e['GITHUB_RUN_ID'],sha=sha,branch=branch,artifact=digest))
    remote=Path('remote.sh').read_text().replace('VERIFY_CODE',base64.b64encode(Path('attest.cjs').read_bytes()).decode())
    args=['ssh','-T','-o','BatchMode=yes','-o','StrictHostKeyChecking=yes','-o','ConnectTimeout=15','-o','UserKnownHostsFile='+e['PIN_FILE'],'-o','GlobalKnownHostsFile=/dev/null','-o','LogLevel=ERROR','--',e['VPS_USER']+'@'+e['VPS_HOST'],'bash -c '+shlex.quote(remote)]
    p=subprocess.Popen(args,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL)
    p.stdin.write(envelope.encode()+b'\n')
    p.stdin.flush()
    if branch=='launch-01':
        require(select.select([p.stdout],[],[],50)[0])
        revision=p.stdout.readline().decode().strip()
        require(re.fullmatch(r'READY [0-9]{13}\.[0-9a-f]{64}',revision))
        scoped=assertion('intercity:ny2027:activate:625acf802f4ebb306807c38cbd8108a34da02bdd06ae26e8a33c8f590f2d05f6:'+revision.split()[1])
        p.stdin.write(scoped.encode()+b'\n')
    if branch.startswith('rehearse-'):p.stdin.write(archive)
    p.stdin.close()
    out=p.stdout.read()
    sys.stdout.buffer.write(out)
    require(p.wait()==0)
try:run()
except Exception:
    print('Operation failed or uncertain. Read audit before any further action. Step '+str(sys.exc_info()[2].tb_next.tb_lineno if sys.exc_info()[2].tb_next else 0),file=sys.stderr)
    sys.exit(1)
