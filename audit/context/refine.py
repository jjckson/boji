"""Second semantic pass over ambiguous claim spans with a local classifier; save both labels."""
import csv
import json
import os
from pathlib import Path
import re
import sys
os.environ.update(HF_HUB_OFFLINE='1',TRANSFORMERS_OFFLINE='1',HF_HUB_DISABLE_TELEMETRY='1')
import mlx.core as mx
from mlx_lm import load,generate

folder,baseline,output=map(Path,sys.argv[1:])
here=Path(__file__).resolve().parent
rows=list(csv.DictReader((here/'statements.tsv').open(),delimiter='\t'))
model,tok=load(str(folder.resolve()),tokenizer_config={'trust_remote_code':False})
prefix='Classify each numbered Chinese statement in context. D = describes current implementation, code, type or API; M = a rule a program/test/compiler can enforce, including a currently unimplemented feature; J = irreducible design, user consent, product or operator judgment; H = historical observation/test result, table label, metadata or citation with no instruction. Read the meaning. Output just one letter per item in order separated by spaces.'
def annotate(batch):
    prompt=prefix+'\n'+'\n'.join(f'{i+1}. {text[:600]}' for i,(_,text) in enumerate(batch))
    tokens=tok.apply_chat_template([{'role':'user','content':prompt}],tokenize=True,add_generation_prompt=True)
    answer=generate(model,tok,prompt=tokens,max_tokens=100,verbose=False)
    labels=re.findall(r'(?<![A-Za-z])[DMJH](?![A-Za-z])',answer)
    if len(labels)==len(batch):return [(n,l) for (n,_),l in zip(batch,labels)]
    if len(batch)>1:
        half=len(batch)//2
        return annotate(batch[:half])+annotate(batch[half:])
    return [(batch[0][0],None)]

with output.open('x') as log:
    for path in dict.fromkeys(r['path'] for r in rows):
        lines=(baseline/path).read_text().splitlines()
        batch=[]
        for n,r in enumerate(rows):
            if r['path']!=path or r['role'] in {'historical-evidence','research-evidence','example','planned','backlog'}:continue
            i=int(r['firstLine'])-1
            if r['firstLine']!=r['lastLine']:continue
            claim=lines[i][int(r['fromChar']):int(r['toChar'])]
            if len(claim.strip(' |.。；:：-*'))<6:continue
            # Give fragments the surrounding line when it changes their meaning.
            ctx=lines[i][:270] if len(claim)<28 else ''
            batch.append((n,path+' '+claim+(' [上下文 '+ctx+']' if ctx else '')))
            if len(batch)==22:
                print(json.dumps(annotate(batch)),file=log,flush=True);batch=[]
        if batch:print(json.dumps(annotate(batch)),file=log,flush=True)
        print(path,flush=True)
