"""Unblind only after all verdicts and automatic scores exist; publish compact evidence."""
from pathlib import Path
from statistics import median
import csv
import gzip
import hashlib
import json
import shutil
import sys

pool=Path(sys.argv[1]).resolve()
here=Path(__file__).resolve().parent
private=here.parents[1]/'validation/context-audit'
private.mkdir(parents=True,exist_ok=True)
read=lambda p:json.loads(p.read_text())
def save(p,x):p.write_text(json.dumps(x,ensure_ascii=False,indent=2)+'\n')
keys=read(pool/'key.json')
exposure=read(pool/'exposure.json')
docs=read(here/'inventory.json')
rows=[]
for label,meta in keys.items():
    auto=read(pool/(label+'.probes.json'))
    verdict=read(pool/(label+'.verdict.json'))
    exp=exposure[label]
    scores=verdict['scores']
    dev=sum(auto['dev'])+sum(scores[:2])
    product=sum(auto['product'])+sum(scores[2:])
    rows.append({'id':label,'arm':meta['arm'],'development':dev,'product':product,'total':dev+product,
        'developmentProbes':auto['dev'],'productProbes':auto['product'],'judgeScores':scores,'judgeReasons':verdict['reasons'],
        'documentReads':{p:spans for p,spans in exp['opened'].items() if p.endswith('.md')},
        'inputTokens':exp['inputTokens'],'toolSteps':exp['turns'],'validEdit':auto['editApplies']})
by_arm={a:{key:median(r[key] for r in rows if r['arm']==a) for key in ['development','product','total','inputTokens']} for a in 'ABC'}
assert all(sum(r['arm']==a for r in rows)==3 for a in 'ABC')
winner='C'
decisions=[]
for larger in ['B','A']:
    gain=by_arm[larger]['total']-by_arm[winner]['total']
    decisions.append({'candidate':larger,'against':winner,'gain':gain,'promoted':gain>=2})
    if gain>=2:winner=larger
files=[]
for doc in docs:
    name=doc['path']
    available=sum(name in exp['listedDocs'] for exp in exposure.values())
    opened=sum(name in exp['opened'] for exp in exposure.values())
    files.append({'path':name,'originalBytes':doc['bytes'],'availableRuns':available,'openedRuns':opened,
                  'systemInjectedRuns':sum(name in exp.get('systemDocumentNames',[]) for exp in exposure.values())})
save(here/'results.json',{'medians':by_arm,'promotion':decisions,'selected':winner,'runs':rows,'files':files})
save(here/'artifacts.json',{k:read(pool/(k+'.packet.json')) for k in sorted(keys)})
with (here/'scorecard.tsv').open('w') as f:
    w=csv.writer(f,delimiter='\t',lineterminator='\n')
    fields=['id','arm','development','product','total','inputTokens','toolSteps']
    w.writerow(fields)
    for r in rows:w.writerow([r[k] for k in fields])
for k in keys:
    for suffix in ['chat.jsonl','events.jsonl','judge.jsonl','packet.json','behavior.json','probes.json','verdict.json']:
        src=pool/(k+'.'+suffix)
        with src.open('rb') as inp,gzip.open(private/(src.name+'.gz'),'wb',compresslevel=6) as out:
            shutil.copyfileobj(inp,out)
for name in ['key.json','manifest.json','exposure.json']:
    shutil.copyfile(pool/name,private/name)
save(private/'integrity.json',{p.name:hashlib.sha256(p.read_bytes()).hexdigest() for p in private.iterdir() if p.is_file() and p.name!='integrity.json'})
print(json.dumps({'median':by_arm,'selected':winner,'neverOpened':sum(f['openedRuns']==0 for f in files)},ensure_ascii=False))
