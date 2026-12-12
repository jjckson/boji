"""Verify clean inputs, log actual Git file ranges and scan the recorded model-visible prompts."""
from collections import defaultdict
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

pool=Path(sys.argv[1]).resolve()
keys=json.loads((pool/'key.json').read_text())
manifest=json.loads((pool/'manifest.json').read_text())
docs=[n for n in manifest if n.endswith('.md')]
reference=next(pool/k for k,v in keys.items() if v['arm']=='A')
def git(cwd,*args):
    return subprocess.check_output(['git','-C',cwd,*args])
def normalized(s):return ' '.join(s.split())
def json_lines(path):
    return [json.loads(line) for line in path.read_text().splitlines()]

def trace(stream):
    session_id = stream[0]['thread_id']
    matches = list((Path.home()/'.codex/sessions').glob('*/*/*/*'+session_id+'.jsonl'))
    assert len(matches)==1, session_id
    return json_lines(matches[0])

def history(records):
    messages=[]
    for r in records:
        item=r['payload']
        if r['type']=='session_meta':
            messages.append({'role':'system','content':item['base_instructions']['text']})
        elif r['type']=='response_item' and item['type']=='message':
            messages.append({'role':item['role'],'content':'\n'.join(c['text'] for c in item['content'] if 'text' in c)})
        elif r['type']=='response_item' and item['type'] in {'custom_tool_call','function_call'}:
            messages.append({'role':'tool_request','name':item['name'],'content':item.get('input',item.get('arguments',''))})
        elif r['type']=='response_item' and item['type'] in {'custom_tool_call_output','function_call_output'}:
            output=item['output']
            messages.append({'role':'tool_output','content':output if isinstance(output,str) else '\n'.join(c.get('text','') for c in output)})
    return messages
# Unique long line fragments, after filtering common source and other documents; corroborate the broker audit.
common='\n'.join(normalized((reference/p).read_text(errors='replace')) for p in manifest if p not in docs and
                 Path(p).suffix in {'.py','.ts','.json','.swift','.astro','.sh','.mjs','.txt','.yaml'})
finger=defaultdict(set)
doc_text={n:normalized((reference/n).read_text()) for n in docs}
for name in docs:
    for line in (reference/name).read_text().splitlines():
        line=normalized(line)
        for start in range(0,len(line)-47,48):
            piece=line[start:start+48]
            if piece not in common and all(piece not in s for k,s in doc_text.items() if k!=name):finger[name].add(piece)
report={}
for label,info in keys.items():
    work=pool/label
    assert git(work,'rev-parse','HEAD').decode().strip()==info['commit']
    assert not git(work,'status','--porcelain')
    tree=git(work,'ls-tree','-r','--name-only','HEAD').decode().splitlines()
    expected={p for p in manifest if p not in docs}
    expected.update(docs if info['arm']=='A' else [] if info['arm']=='C' else json.loads((Path(__file__).parent/'preregistration.json').read_text())['conditions']['B'])
    assert set(tree)==expected
    for path in tree:
        assert hashlib.sha256((work/path).read_bytes()).hexdigest()==manifest[path]['sha256']
    events=[json.loads(line) for line in (pool/(label+'.events.jsonl')).read_text().splitlines()]
    stream=json_lines(pool/(label+'.stream'))
    assert stream[-1]['type']=='turn.completed'
    records=trace(stream)
    chats=history(records)
    requests=[r['item'] for r in stream if r['type']=='item.completed' and r['item']['type'] not in {'agent_message','reasoning'}]
    assert all(r['type']=='mcp_tool_call' and r['server']=='desk' and r['tool'] in {'menu','read','call','submit'} for r in requests)
    assert len(events)==len(requests),(label,len(events),len(requests))
    # Parallel requests may complete in a different order at transport and broker.
    from collections import Counter
    assert Counter(e['action'] for e in events)==Counter(r['tool'] for r in requests)
    tool_code=[r for r in chats if r['role']=='tool_request']
    assert all(r['name']=='exec' and not re.search(r'\btools\s*\[',r['content']) for r in tool_code)
    requested_methods={m for r in tool_code for m in re.findall(r'\btools\.([A-Za-z0-9_]+)',r['content'])}
    assert requested_methods <= {'mcp__desk__'+n for n in ('menu','read','call','submit')}
    inputs=[r for r in chats if r['role'] in {'system','developer','user'}]
    injected=normalized(' '.join(r['content'] for r in inputs))
    assert '<skills_instructions>' not in injected and not any('\n### Available skills\n' in r['content'] for r in inputs)
    assert not any(piece in injected for pieces in finger.values() for piece in pieces)
    assert sum(r['content'].strip()==Path(__file__).with_name('participant.txt').read_text().strip() for r in inputs)==1
    (pool/(label+'.chat.jsonl')).write_text(''.join(json.dumps(r,ensure_ascii=False)+'\n' for r in chats))
    assert all(e['action'] in {'menu','read','call','submit'} for e in events)
    assert sum(e['action']=='submit' for e in events)==1
    opens=defaultdict(list)
    for event in events:
        if event['action']!='read':continue
        name,start,end=event['args'];assert name in tree
        text='\n'.join((work/name).read_text().splitlines()[int(start)-1:int(end)])
        assert text==event['result']['text']
        opens[name].append([int(start),int(end)])
    prompts=normalized('\n'.join(r['content'] for r in chats if r['role']=='tool_output'))
    found={n for n,pieces in finger.items() if any(piece in prompts for piece in pieces)}
    unexpected=found-set(opens)
    assert not unexpected,(label,unexpected)
    report[label]={'opened':opens,'documentBodiesDetected':sorted(found),'unexpectedBodies':[],
                   'requestedMethods':sorted(requested_methods),'offProtocolTools':0,'systemDocumentBodies':0,'systemDocumentNames':[],'inputTokens':stream[-1]['usage']['input_tokens'],'cachedInputTokens':stream[-1]['usage']['cached_input_tokens'],'commonHostAgreement': '# 全局协作约定' in injected,'hostSkillCatalog':False,'promptHashes':[hashlib.sha256(r['content'].replace(str(work),'<WORKDIR>').encode()).hexdigest() for r in inputs], 'truncatedOutputs':sum('truncat' in r['content'][:250].lower() for r in chats if r['role']=='tool_output'),
                   'turns':sum(r['role']=='tool_request' for r in chats),'listedDocs':sorted(set(tree)&set(docs))}
(pool/'exposure.json').write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n')
print(len(report),'clean runs;',sum(map(len,finger.values())),'exclusive text fingerprints')
