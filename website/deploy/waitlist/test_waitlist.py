import json
import sqlite3
import tempfile
import threading
import unittest
from datetime import timedelta
from http.client import HTTPConnection
from http.server import HTTPServer
from pathlib import Path
import server as app

SAMPLE = dict(email='Example+100@example.com',lang='en',source='x',asset='product15',region='US',interest='codex')
VISIT = dict(event='visit',source='x',asset='product15',agent='',issue='')


class Waitlist(unittest.TestCase):
    def setUp(self):
        root=tempfile.TemporaryDirectory()
        self.addCleanup(root.cleanup)
        prior=app.DB
        self.addCleanup(setattr,app,'DB',prior)
        app.DB=Path(root.name)/'test.db'
        app.setup()

    def test_connection_closes_on_both_paths(self):
        with app.connect() as db:
            db.execute("INSERT INTO signups(email,lang) VALUES ('ok@example.org','en')")
        with self.assertRaises(sqlite3.ProgrammingError):
            db.execute('SELECT 1')
        with self.assertRaises(RuntimeError):
            with app.connect() as db:
                db.execute("DELETE FROM signups")
                raise RuntimeError('rollback')
        with self.assertRaises(sqlite3.ProgrammingError):
            db.execute('SELECT 1')
        self.assertEqual(app.records({})['total'],1)

    def test_existing_first_signup_survives(self):
        app.DB.unlink()
        with app.connect() as db:
            db.execute("CREATE TABLE signups(email TEXT PRIMARY KEY NOT NULL,lang TEXT NOT NULL,created TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP)")
            db.execute("INSERT INTO signups VALUES ('earlier@example.com','zh','2026-12-01 17:00:00')")
        app.setup()
        app.setup()
        app.register({**SAMPLE,'email':'Earlier@example.com'})
        row=app.records({})['rows'][0]
        self.assertEqual((row['lang'],row['source'],row['region'],row['joined']),('zh','','','2026-12-02 01:00:00'))
        self.assertEqual(app.overview(0)['totals']['registered'],1)

    def test_dedupe_does_not_replace_attribution(self):
        app.register(SAMPLE)
        app.register({**SAMPLE,'source':'jike','asset':'brand','lang':'zh','email':' example+100@EXAMPLE.COM '})
        row=app.records({'search':'EXAMPLE+100'})['rows'][0]
        self.assertEqual((row['source'],row['lang'],row['asset']),('x','en','product15'))
        self.assertEqual(app.records({'source':'x'})['total'],1)
        self.assertEqual(app.records({'interest':'grok'})['total'],0)
        self.assertEqual(app.records({'search':'%'})['total'],0)
        self.assertEqual(app.records({'search':"' OR 1=1 --"})['total'],0)
        self.assertEqual(app.records({'stage':'pending'})['total'],1)

    def test_social_channel_and_creative_labels(self):
        sources = 'x reddit github producthunt hackernews youtube tiktok instagram xiaohongshu jike v2ex bilibili douyin zhihu wechat discord'.split()
        assets = 'profile readme guide invite firstset firstplan walkthrough gallery permissions review diff qa oss paid_pain paid_product screenshots'.split()
        for source, asset in zip(sources, assets):
            app.record({**VISIT, 'source':source, 'asset':asset})
            app.register({**SAMPLE,'source':source,'asset':asset,'email':source+'@example.com'})
            result = app.records({'source':source})
            self.assertEqual(result['total'],1)
            self.assertEqual(result['rows'][0]['asset'],asset)
        self.assertEqual(app.overview(0)['totals']['registered'],len(sources))
        with app.connect() as db:
            self.assertEqual({tuple(r) for r in db.execute("SELECT source,asset FROM counts WHERE event='visit'")},set(zip(sources,assets)))

    def test_invalid_and_private_inputs(self):
        for key,val in [('email','url'),('email','a..b@ex.org'),('email','\n<script>@test.com'),('email',None),
                        ('company','bot'),('lang','fr'),('source','a@example.org'),('interest','my agent'),
                        ('asset','https://example.org/private'),('region',{'x':1})]:
            with self.assertRaises(app.Invalid):app.register({**SAMPLE,key:val})
        for extra in [dict(email='a@b.net'),dict(event='replied'),dict(agent='grok'),dict(issue='login'),
                      dict(source='random'),dict(asset='random'),dict(event='feedback',agent='chatgpt')]:
            with self.assertRaises(app.Invalid):app.record({**VISIT,**extra})
        self.assertFalse(app.overview(0)['activity'])

    def test_counters_dates_and_milestones_are_independent(self):
        app.register(SAMPLE)
        app.record(VISIT);app.record(VISIT)
        app.record({**VISIT,'event':'feedback','agent':'grok','issue':'ok'})
        app.record({**VISIT,'event':'check','agent':'codex'})
        self.assertEqual(app.overview(1)['totals']['active'],0)
        self.assertEqual(sum(a['n'] for a in app.overview(1)['activity']),4)
        user=app.records({})['rows'][0]
        update={'email':user['email'],'revision':0,'steps':['invited','trained','replied']}
        self.assertTrue(app.update_progress(update))
        self.assertFalse(app.update_progress(update))
        self.assertEqual(app.overview(1)['totals']['active'],1)
        self.assertEqual(app.overview(1)['cohorts'][0]['trained'],1)
        self.assertEqual(app.records({'stage':'pending'})['total'],0)
        self.assertEqual(app.records({'stage':'active'})['total'],1)
        self.assertEqual(app.records({'stage':'installed'})['total'],0)
        self.assertTrue(app.update_progress({**update,'revision':1,'steps':['trained']}))
        self.assertEqual(app.overview(0)['totals']['active'],0)
        self.assertEqual(app.records({'stage':'pending'})['total'],1)
        with app.connect() as db:
            db.execute("UPDATE counts SET day=? WHERE event='visit'",((app.today()-timedelta(days=7)).isoformat(),))
            db.execute("UPDATE signups SET created=datetime('now','-7 days')")
        self.assertEqual(sum(a['n'] for a in app.overview(7)['activity']),2)
        self.assertFalse(app.overview(7)['cohorts'])
        self.assertEqual(sum(a['n'] for a in app.overview(30)['activity']),4)
        self.assertEqual(app.overview(30)['cohorts'][0]['n'],1)
        with app.connect() as db:
            db.execute("DELETE FROM signups")
            self.assertEqual(db.execute("SELECT count(*) FROM milestones").fetchone()[0],0)

    def test_export_and_search(self):
        for i in range(52):app.register({**SAMPLE,'email':f'+qa{i}@example.com'})
        self.assertEqual(app.records({'page':3})['pages'],3)
        self.assertEqual(len(app.records({'page':3})['rows']),2)
        exported=app.csv_data({'search':'+qa21'})
        self.assertIn("'"+'+qa21@example.com',exported)
        self.assertNotIn('+qa22@example.com',exported)
        self.assertEqual(len(app.csv_data({}).splitlines()),53)

    def test_admin_auth_and_origin(self):
        web=HTTPServer(('127.0.0.1',0),app.Handler)
        th=threading.Thread(target=web.serve_forever,daemon=True)
        th.start()
        self.addCleanup(web.server_close);self.addCleanup(th.join);self.addCleanup(web.shutdown)
        def send(url,body=None,extra=None):
            conn=HTTPConnection('127.0.0.1',web.server_port,timeout=3)
            headers={'Origin':app.ORIGIN,'Content-Type':'application/json',**(extra or {})}
            conn.request('GET' if body is None else 'POST',url,None if body is None else json.dumps(body),headers)
            r=conn.getresponse()
            data=r.read()
            self.assertEqual(r.getheader('Cache-Control'),'private, no-store')
            conn.close()
            return r.status,data
        user={'X-Waitlist-User':'boji'}
        admin={**user,'X-Boji-Admin':'1'}
        self.assertEqual(send('/list')[0],403)
        self.assertEqual(send('/list',None,user)[0],200)
        self.assertEqual(send('/list',dict(action='export'),user)[0],403)
        self.assertEqual(send('/list',dict(action='export'),{**admin,'Origin':'https://other.example'})[0],403)
        self.assertEqual(send('/add',{**SAMPLE,'action':'records'})[1],b'{"ok": true}')
        self.assertEqual(send('/add',SAMPLE),send('/add',SAMPLE))
        self.assertEqual(send('/event',VISIT,{'Sec-GPC':'1'})[0],200)
        self.assertFalse(app.overview(0)['activity'])
        self.assertEqual(send('/event',VISIT)[0],200)
        self.assertEqual(send('/event',dict(action='export'))[0],400)
        self.assertEqual(send('/list',dict(action='records'),admin)[0],200)
        self.assertNotIn(b'@',send('/list',dict(action='overview'),admin)[1])
        self.assertEqual(send('/add',{}, {'Content-Type':'text/plain'})[0],415)
        self.assertEqual(send('/add',dict(email='x'*2300))[0],400)
        self.assertEqual(send('/list',dict(action='overview',days=2),admin)[0],400)


if __name__=='__main__':
    unittest.main()
