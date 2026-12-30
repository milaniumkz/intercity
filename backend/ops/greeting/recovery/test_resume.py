import unittest,tempfile,json,os,copy
from pathlib import Path
from unittest.mock import patch
import resume as r
class Resume(unittest.TestCase):
    def setUp(self):
        self.old=dict(boot='old',id='a'*64,image='sha256:test')
        self.state=dict(Id=self.old['id'],Name='/'+r.NAME,Image=self.old['image'],
            State=dict(Status='exited'),Config=dict(Labels={'intercity.greeting':r.SHA}),
            HostConfig=dict(RestartPolicy=dict(Name='on-failure',MaximumRetryCount=4)))
        self.events=[]
    def go(self,boot='new',times=None,permission=None):
        clock=iter(times or [r.END-100]*2)
        grant=iter(permission or [True,True])
        def start(i):
            self.events.append(i)
            self.state['State']['Status']='running'
        return r.resume(self.old,boot,lambda:self.state,lambda:next(grant),
                        lambda:self.events.append('restore'),start,lambda:next(clock))
    def test_start_existing_once(self):
        self.assertTrue(self.go())
        self.assertFalse(self.go())
        self.assertEqual(self.events,['restore',self.old['id']])
    def test_same_boot(self):
        self.assertFalse(self.go(boot='old'))
        self.assertFalse(self.events)
    def test_wrong_identity(self):
        for key in ['Id','Name','Image']:
            with patch.dict(self.state,{key:'other'}): self.assertFalse(self.go())
        self.state['Config']['Labels']['intercity.greeting']='other'
        self.assertFalse(self.go())
        self.assertFalse(self.events)
    def test_active_or_restarting(self):
        for status in ['running','restarting','paused','dead','created']:
            self.state['State']['Status']=status
            self.assertFalse(self.go())
        self.assertFalse(self.events)
    def test_expiry_and_revocation(self):
        self.assertFalse(self.go(times=[r.END]))
        self.assertFalse(self.go(permission=[False]))
        self.assertFalse(self.go(times=[r.END-1,r.END]))
        self.assertFalse(self.go(permission=[True,False]))
        self.assertEqual(self.events,['restore','restore'])
    def test_only_worker_report_restored_no_overwrite(self):
        with tempfile.TemporaryDirectory() as d,patch.object(r,'RAM',Path(d)/'ram'),patch.dict(os.environ,CREDENTIALS_DIRECTORY=d):
            src=Path(d)
            for mode in ['worker','report']:
                (src/mode).write_text(json.dumps(dict(mode=mode,NY_RUN_ID=r.RUN,NY_RELEASE=r.SHA)))
            with self.assertRaises(FileNotFoundError): r.restore()
            self.assertFalse(r.RAM.exists())
            (src/'provider').write_text('synthetic')
            r.restore()
            self.assertEqual({p.name for p in (r.RAM/'live').iterdir()},{'report','worker'})
            with self.assertRaises(FileExistsError): r.restore()
