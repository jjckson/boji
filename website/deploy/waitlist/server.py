"""Boji waitlist and first-party aggregate reporting. Only exposed by routes.conf."""
from contextlib import closing, contextmanager
import csv
from datetime import datetime, timedelta, timezone
import io
import json
import os
from pathlib import Path
import re
import secrets
import socketserver
import sqlite3
from http.server import BaseHTTPRequestHandler

BASE = Path(__file__).resolve().parent
DB = Path(os.environ.get('STATE_DIRECTORY', '.')) / 'waitlist.sqlite3'
SOCKET = '/run/boji-waitlist/web.sock'
ORIGIN = 'https://getboji.com'
CFG = BASE / 'growth.json'
if not CFG.exists():
    CFG = BASE.parents[1] / 'src/data/growth.json'
CONFIG = json.loads(CFG.read_text())
TZ = timezone(timedelta(hours=8))
LABEL = r'[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?'
ADDRESS = re.compile(r"[a-z0-9!#$%&'*+/=?^_`{|}~.-]+@(?:" + LABEL + r"\.)+[a-z]{2,63}")
MILESTONES = {
    'invited':'已邀请', 'installed':'已安装', 'trained':'完成首练', 'invite_created':'生成连接邀请',
    'authorized':'授权成功', 'read':'读到训练', 'claimed':'领取请求', 'replied':'有效回复', 'applied':'采纳提案'
}
PAGE_SIZE = 25


class Invalid(ValueError):
    pass


def allowed(value, options, optional=False):
    if not isinstance(value, str) or (value not in options and not (optional and value == '')):
        raise Invalid()
    return value


def valid(email):
    local = email.partition('@')[0]
    return (len(email) <= 254 and len(local) <= 64 and '..' not in local
            and not local.startswith('.') and not local.endswith('.') and ADDRESS.fullmatch(email))


@contextmanager
def connect():
    # SQLite's transaction context commits or rolls back but does not close.
    with closing(sqlite3.connect(DB, timeout=3)) as db, db:
        db.execute('PRAGMA foreign_keys=ON')
        db.row_factory = sqlite3.Row
        yield db


def setup():
    with connect() as db:
        db.execute('BEGIN IMMEDIATE')
        db.execute("""CREATE TABLE IF NOT EXISTS signups(
          email TEXT PRIMARY KEY NOT NULL, lang TEXT NOT NULL,
          created TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP)""")
        db.execute('CREATE INDEX IF NOT EXISTS signup_time ON signups(created DESC)')
        existing = {r['name'] for r in db.execute('PRAGMA table_info(signups)')}
        for col in ('source','asset','interest','region'):
            if col not in existing:
                db.execute(f"ALTER TABLE signups ADD COLUMN {col} TEXT NOT NULL DEFAULT ''")
        if 'revision' not in existing:
            db.execute('ALTER TABLE signups ADD COLUMN revision INTEGER NOT NULL DEFAULT 0')
        # Distinct from anonymous web counters. Only an authenticated operator can record a milestone.
        db.execute("""CREATE TABLE IF NOT EXISTS milestones(
          email TEXT NOT NULL REFERENCES signups(email) ON DELETE CASCADE,
          step TEXT NOT NULL, marked TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
          PRIMARY KEY(email,step)) WITHOUT ROWID""")
        db.execute("""CREATE TABLE IF NOT EXISTS counts(
          day TEXT NOT NULL, source TEXT NOT NULL, asset TEXT NOT NULL,
          event TEXT NOT NULL, agent TEXT NOT NULL, issue TEXT NOT NULL, n INTEGER NOT NULL,
          PRIMARY KEY(day,source,asset,event,agent,issue)) WITHOUT ROWID""")


def register(payload):
    email = payload.get('email')
    if not isinstance(email,str) or not email.isascii() or payload.get('company'):
        raise Invalid()
    email = email.strip().lower()
    if not valid(email):
        raise Invalid()
    lang = allowed(payload.get('lang'),('zh','en'))
    source = allowed(payload.get('source',''),CONFIG['sources'],True)
    asset = allowed(payload.get('asset',''),CONFIG['assets'],True)
    if bool(source) != bool(asset):
        raise Invalid()
    interest = allowed(payload.get('interest',''),CONFIG['agents'],True)
    region = allowed(payload.get('region',''),CONFIG['regions'],True)
    with connect() as db:
        db.execute("""INSERT INTO signups(email,lang,source,asset,interest,region)
            VALUES(?,?,?,?,?,?) ON CONFLICT(email) DO NOTHING""",(email,lang,source,asset,interest,region))


def today():
    return datetime.now(TZ).date()


def record(payload):
    if set(payload) != {'source','asset','event','agent','issue'}:
        raise Invalid()
    source, asset, event, agent, issue = (
        allowed(payload[k],CONFIG[k+'s'],k in ('agent','issue'))
        for k in ('source','asset','event','agent','issue')
    )
    if bool(agent) != (event in ('choose','check','feedback','demo_link','demo_check')) or bool(issue) != (event=='feedback'):
        raise Invalid()
    with connect() as db:
        db.execute("""INSERT INTO counts VALUES (?,?,?,?,?,?,1)
            ON CONFLICT(day,source,asset,event,agent,issue) DO UPDATE SET n=n+1""",
            (today().isoformat(),source,asset,event,agent,issue))


def update_progress(payload):
    email,rev,steps = (payload.get(k) for k in ('email','revision','steps'))
    if not isinstance(email,str) or type(rev) is not int or not 0 <= rev < 2**53:
        raise Invalid()
    if not isinstance(steps,list) or len(steps)>len(MILESTONES):
        raise Invalid()
    new = {allowed(step,MILESTONES) for step in steps}
    with connect() as db:
        if db.execute('UPDATE signups SET revision=revision+1 WHERE email=? AND revision=?',(email,rev)).rowcount != 1:
            return False
        previous = {r[0] for r in db.execute('SELECT step FROM milestones WHERE email=?',(email,))}
        db.executemany('DELETE FROM milestones WHERE email=? AND step=?',[(email,k) for k in previous-new])
        db.executemany('INSERT INTO milestones(email,step) VALUES (?,?)',[(email,k) for k in new-previous])
    return True


def overview(days):
    if type(days) is not int or days not in (1,7,30,0):
        raise Invalid()
    end = today()
    start = (end-timedelta(days=days-1)).isoformat() if days else '0001-01-01'
    with connect() as db:
        db.execute('BEGIN')
        totals = dict(db.execute('SELECT step,count(*) FROM milestones GROUP BY step'))
        totals['registered'] = db.execute('SELECT count(*) FROM signups').fetchone()[0]
        totals['active'] = db.execute("""SELECT count(*) FROM (
          SELECT email FROM milestones WHERE step IN ('trained','replied')
          GROUP BY email HAVING count(*)=2)""").fetchone()[0]
        # Both sources use Asia/Taipei calendar days. No visitor, cookie or device table.
        activity = [dict(r) for r in db.execute("""SELECT day,source,asset,event,agent,issue,n
            FROM counts WHERE day>=? ORDER BY day""",(start,))]
        cohorts = [dict(r) for r in db.execute("""SELECT date(created,'+8 hours') day,source,asset,
          region,interest,lang,count(*) n,sum(EXISTS(SELECT 1 FROM milestones m
          WHERE m.email=s.email AND m.step='trained')) trained
          FROM signups s WHERE date(created,'+8 hours')>=?
          GROUP BY day,source,asset,region,interest,lang ORDER BY day""",(start,))]
    return dict(totals=totals,activity=activity,cohorts=cohorts,today=end.isoformat())


def records(payload, export=False):
    term = payload.get('search','')
    stage = allowed(payload.get('stage',''),[*MILESTONES,'pending','active'],True)
    interest = allowed(payload.get('interest',''),CONFIG['agents'],True)
    source = allowed(payload.get('source',''),CONFIG['sources'],True)
    page = payload.get('page',1)
    if not isinstance(term,str) or len(term)>254 or type(page) is not int or not 1<=page<10000000:
        raise Invalid()
    where = ['instr(s.email,?)>0']
    params = [term.strip().lower()]
    if stage=='pending':
        where.append("NOT EXISTS(SELECT 1 FROM milestones m WHERE m.email=s.email AND step='invited')")
    elif stage:
        for step in (('trained','replied') if stage=='active' else (stage,)):
            where.append('EXISTS(SELECT 1 FROM milestones m WHERE m.email=s.email AND step=?)')
            params.append(step)
    if interest:
        where.append('s.interest=?')
        params.append(interest)
    if source:
        where.append('s.source=?')
        params.append(source)
    criteria = ' FROM signups s WHERE '+' AND '.join(where)
    with connect() as db:
        db.execute('BEGIN')
        total = db.execute('SELECT count(*)'+criteria,params).fetchone()[0]
        pages = max(1,(total+PAGE_SIZE-1)//PAGE_SIZE)
        page = min(page,pages)
        sql = """SELECT email,datetime(created,'+8 hours') joined,lang,source,asset,interest,region,revision,
             (SELECT group_concat(step) FROM milestones m WHERE m.email=s.email) marks""" + criteria
        sql += ' ORDER BY created DESC,rowid DESC'
        if not export:
            sql += ' LIMIT ? OFFSET ?'
            params.extend([PAGE_SIZE,(page-1)*PAGE_SIZE])
        rows = [dict(r) for r in db.execute(sql,params)]
    for row in rows:
        row['steps'] = list(filter(None,(row.pop('marks') or '').split(',')))
    return dict(total=total,page=page,pages=pages,rows=rows)


def csv_data(payload):
    data = records(payload,True)
    stream = io.StringIO()
    writer = csv.writer(stream,quoting=csv.QUOTE_ALL)
    writer.writerow(['邮箱','预约时间 UTC+8','语言','渠道','素材','意向','地区',*MILESTONES.values()])
    for row in data['rows']:
        email = row['email']
        if email.startswith(('=','+','-','@')):
            email = "'"+email
        writer.writerow([email,row['joined'],row['lang'],CONFIG['sources'].get(row['source'],'未归因'),
            CONFIG['assets'].get(row['asset'],''),CONFIG['agents'].get(row['interest'],''),
            CONFIG['regions'].get(row['region'],['',''])[1],
            *['是' if k in row['steps'] else '' for k in MILESTONES]])
    return '\ufeff'+stream.getvalue()


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def respond(self,status,content='{}',mime='application/json',nonce=''):
        data = content.encode()
        self.send_response(status)
        self.send_header('Content-Type',mime+'; charset=utf-8')
        self.send_header('Content-Length',str(len(data)))
        self.send_header('Cache-Control','private, no-store')
        self.send_header('Referrer-Policy','no-referrer')
        self.send_header('X-Robots-Tag','noindex, nofollow')
        self.send_header('X-Content-Type-Options','nosniff')
        self.send_header('X-Frame-Options','DENY')
        policy = "default-src 'none'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"
        if nonce:
            policy += f"; style-src 'nonce-{nonce}'; script-src 'nonce-{nonce}'; connect-src 'self'; img-src 'self'"
        self.send_header('Content-Security-Policy',policy)
        if mime=='text/csv':
            self.send_header('Content-Disposition','attachment; filename="Boji-waitlist.csv"')
        self.end_headers()
        self.wfile.write(data)

    def is_admin(self):
        return self.path=='/list' and self.headers.get('X-Waitlist-User')=='boji'

    def do_POST(self):
        if self.headers.get('Origin') != ORIGIN or (self.path not in ('/event','/add') and not self.is_admin()):
            return self.respond(403)
        if self.headers.get_content_type() != 'application/json':
            return self.respond(415)
        try:
            size = int(self.headers.get('Content-Length','0'))
            if not 0 < size <= 2048:
                raise Invalid()
            body = json.loads(self.rfile.read(size).decode('utf-8'))
            if not isinstance(body,dict):
                raise Invalid()
            result = {'ok':True}
            if self.path=='/add':
                if self.headers.get('DNT')=='1' or self.headers.get('Sec-GPC')=='1':
                    body.pop('source',None)
                    body.pop('asset',None)
                register(body)
            elif self.path=='/event':
                if self.headers.get('DNT')!='1' and self.headers.get('Sec-GPC')!='1':
                    record(body)
            elif self.is_admin() and self.headers.get('X-Boji-Admin')=='1':
                action = body.get('action')
                if action=='overview':
                    result = overview(body.get('days',7))
                elif action=='records':
                    result = records(body)
                elif action=='export':
                    return self.respond(200,csv_data(body),'text/csv')
                elif action=='progress':
                    if not update_progress(body):
                        return self.respond(409)
                else:
                    raise Invalid()
            else:
                return self.respond(403)
        except (ValueError,RecursionError):
            return self.respond(400)
        except sqlite3.Error:
            return self.respond(503)
        self.respond(200,json.dumps(result))

    def do_GET(self):
        if not self.is_admin():
            return self.respond(403)
        nonce = secrets.token_urlsafe(24)
        page = (BASE/'dashboard.html').read_text()
        page = page.replace('NONCE_GOES_HERE',nonce).replace('CONFIG_GOES_HERE',json.dumps({**CONFIG,'steps':MILESTONES}))
        self.respond(200,page,'text/html',nonce)


if __name__ == '__main__':
    os.umask(0o077)
    setup()
    Path(SOCKET).unlink(missing_ok=True)
    with socketserver.UnixStreamServer(SOCKET,Handler) as server:
        os.chmod(SOCKET,0o660)
        server.serve_forever()
