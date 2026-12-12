"""Local stdio MCP transport for the four bounded experiment operations."""
import json
from pathlib import Path
import subprocess
import sys

desk = Path(__file__).with_name('desk.py')
checkout = Path(sys.argv[1]).resolve()
def schema(fields, required):
    return {'type':'object','properties':fields,'required':required,'additionalProperties':False}
string = {'type':'string'}
integer = {'type':'integer','minimum':1}
patch = schema({'old':string,'new':string},['old','new'])
operations = {
    'menu': ('List repository filenames and the synthetic Boji tools.',schema({},[])),
    'read': ('Open a repository file, optionally by inclusive 1-based line bounds.',schema({'path':string,'start':integer,'end':integer},['path'])),
    'call': ('Invoke a synthetic Boji tool by name and its JSON arguments.',schema({'name':string,'arguments':{'type':'object'}},['name','arguments'])),
    'submit': ('Submit exact, unique old/new replacements in service/analytics.ts, Chinese response, and its numeric claims. Each old spelling must occur exactly once.',schema({'edits':{'type':'array','items':patch},'reply':string,'completedSets':{'type':['integer','null']},'volumeKg':{'type':['number','null']}},['edits','reply','completedSets','volumeKg']))
}

for line in sys.stdin:
    req = json.loads(line)
    if 'id' not in req: continue
    method = req.get('method')
    if method == 'initialize':
        value = {'protocolVersion':req['params']['protocolVersion'],'capabilities':{'tools':{}},'serverInfo':{'name':'desk','version':'1'}}
    elif method == 'tools/list':
        value = {'tools':[{'name':k,'description':d,'inputSchema':s} for k,(d,s) in operations.items()]}
    elif method == 'tools/call':
        name=req['params']['name']
        a=req['params'].get('arguments',{})
        if name not in operations: raise ValueError(name)
        args=[]
        if name=='read': args=[a['path'],str(a.get('start',1)),str(a.get('end',200))]
        if name=='call': args=[a['name'],json.dumps(a['arguments'])]
        proc=subprocess.run([sys.executable,desk,checkout,name,*args],input=json.dumps(a) if name=='submit' else '',
                            capture_output=True,text=True)
        value={'content':[{'type':'text','text':proc.stdout.strip() if proc.returncode==0 else 'Operation failed.'}],'isError':proc.returncode!=0}
    elif method=='ping': value={}
    else:
        print(json.dumps({'jsonrpc':'2.0','id':req['id'],'error':{'code':-32601,'message':'Unknown method'}}),flush=True)
        continue
    print(json.dumps({'jsonrpc':'2.0','id':req['id'],'result':value}),flush=True)
