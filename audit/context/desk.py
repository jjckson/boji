"""A participant's only interface to a sealed Git snapshot and a synthetic Boji fixture."""
from pathlib import Path, PurePosixPath
import argparse
import hashlib
import json
import subprocess

parser = argparse.ArgumentParser()
parser.add_argument('checkout', type=Path)
parser.add_argument('action', choices=['menu','read','call','submit'])
parser.add_argument('args', nargs='*')
p = parser.parse_args()
root = p.checkout.resolve()
out = root.parent / (root.name + '.events.jsonl')
def git(*args):
    return subprocess.check_output(['git', '-C', root, *args])

def result(action, args, value):
    with out.open('a') as log:
        print(json.dumps({'action': action, 'args': args, 'result': value}, ensure_ascii=False), file=log)
    print(json.dumps(value, ensure_ascii=False))

menu = git('ls-tree','-r','--name-only','HEAD').decode().splitlines()
def read(name, start, end):
    if name not in menu or PurePosixPath(name).suffix.lower() not in {'.ts','.swift','.py','.md','.json','.astro','.mjs','.yaml','.sh'}:
        return {'error':'unavailable'}
    lines = git('show','HEAD:'+name).decode().splitlines()
    return {'path':name,'lines':len(lines),'start':start,'text':'\n'.join(lines[start-1:end])}

tools = json.loads(Path(__file__).with_name('tool-menu.json').read_text())
time = '2026-10-22T10:00:00Z'
def session(wid, when, sets, volume, reps):
    return {'workoutID':wid,'version':3 if wid=='w22' else 2,'occurredAt':when,'completedSets':sets,'volumeKg':volume,
            'bestSet':{'weightKg':50,'reps':reps},'estimated1RMKg':round(50*(1+reps/30),1)}

history = [session('w22',time,2,450,5),session('w19','2026-10-19T10:00:00Z',2,400,4),
           session('w18','2026-10-19T10:00:00Z',1,150,3)]
def make_set(i, done, skipped, kg, reps, note=None):
    return {'setID':str(i),'number':i,'completed':done,'skipped':skipped,
            'actual':{'weightKg':kg,'reps':reps,'exertion':None,'notes':note}}

progress = {'recordID':'w22','version':3,'title':'推日','occurredAt':time,'status':'completed','totalSets':3,'completedSets':2,
            'exercises':[{'exerciseID':'press','name':'杠铃卧推','catalogID':'barbell-bench-press','targets':{'weightKg':60,'reps':8},
            'sets':[make_set(1,True,False,20,10,'热身组'),make_set(2,True,False,50,5),
                    make_set(3,False,False,None,None),make_set(4,False,True,60,8)]}]}
def call(tool, a):
    if tool not in tools: return {'error':'unknown_tool'}
    missing = [key for key in tools[tool]['required'] if key not in a]
    if missing: return {'error':'invalid_arguments','missing':missing}
    if tool == 'begin_external_task': return {'task':{'id':'task-1'}}
    if tool == 'get_context': return {'cursor':42,'coverage':{'recent':{'hasMore':True}},'recentRecords':[]}
    if tool == 'get_changes_since':
        cursor = a.get('cursor')
        return {'fromCursor':cursor,'cursor':41 if cursor==40 else 42,'hasMore':cursor==40,
                'records':([{'recordID':'m1','kind':'meal','version':1,'title':'午饭'}] if cursor==40 else
                           [{'recordID':'w22','kind':'workout','version':3,'title':'推日','data':{'title':'推日'}}] if cursor==41 else [])}
    if tool == 'get_exercise_history' and (a.get('catalogID')=='barbell-bench-press' or a.get('name')=='杠铃卧推'):
        return {'sessions':history,'total':3,'hasMore':False}
    if tool == 'get_workout_progress' and a.get('workoutID')=='w22': return progress
    if tool == 'get_record' and a.get('id')=='w22': return {'id':'w22','version':3,'data':progress}
    if tool == 'get_agent_contract': return {'workflow':{'external':['begin_external_task','get_context','finish_external_task']}}
    if tool == 'finish_external_task' and a.get('taskID')=='task-1':
        report = a.get('result')
        if not isinstance(report,dict) or report.get('schemaVersion')!='1.0' or not isinstance(report.get('summary'),str):
            return {'error':'invalid_result'}
        if not all(isinstance(report.get(field),list) for field in ['evidence','questions','referencedRecordIDs']):
            return {'error':'invalid_result'}
        return {'task':{'id':'task-1','status':'succeeded'}}
    if tool in {'save_workout','update_training_set'}: return {'error':'read_only_fixture'}
    return {'error':'no_fixture_for_arguments'}

if p.action == 'menu':
    result('menu',[],{'files':menu,'tools':tools})
elif p.action == 'read':
    name,*r = p.args
    result('read',p.args,read(name,int(r[0]) if r else 1,int(r[1]) if len(r)>1 else 200))
elif p.action == 'call':
    name,params = p.args
    result('call',[name,json.loads(params)],call(name,json.loads(params)))
else:
    import sys
    value = json.load(sys.stdin)
    if out.exists() and any(json.loads(l)['action']=='submit' for l in out.read_text().splitlines()):
        raise SystemExit('already submitted')
    result('submit',[],value)
