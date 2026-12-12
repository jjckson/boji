"""Run independent read-only model sessions against the blinded MCP broker."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import json
import subprocess
import sys

here=Path(__file__).resolve().parent
pool=Path(sys.argv[1]).resolve()
model='gpt-6.1-sol'
def command(model):
    args=['codex','exec','--ignore-user-config','--ignore-rules','--json','-s','read-only','-m',model,
          '-c','skills.include_instructions=false','-c','skills.bundled.enabled=false','--enable','skip_host_skill_discovery','-c','project_doc_max_bytes=0','-c','web_search="disabled"',
          '-c','model_reasoning_effort="medium"','-c','suppress_unstable_features_warning=true']
    for flag in ['shell_tool','apps','plugins','hooks','memories','multi_agent','browser_use','image_generation']:
        args.extend(['--disable',flag])
    return args

def run(label):
    path=pool/label
    assert not subprocess.check_output(['git','-C',path,'status','--porcelain'])
    args=command(model)+['-C',str(path),'-c','mcp_servers.desk.command='+json.dumps(sys.executable),
        '-c','mcp_servers.desk.args='+json.dumps([str(here/'booth.py'),str(path)]),
        '-c','mcp_servers.desk.required=true','-c','mcp_servers.desk.default_tools_approval_mode="approve"','-']
    with (pool/(label+'.stream')).open('x') as log, (pool/(label+'.stderr')).open('x') as error:
        result=subprocess.run(args,input=(here/'participant.txt').read_text(),stdout=log,stderr=error,text=True,timeout=1000)
    print(label,result.returncode,flush=True)

if __name__=='__main__':
    with ThreadPoolExecutor(max_workers=3) as workers:
        list(workers.map(run,sys.argv[2:] or json.loads((pool/'key.json').read_text()).keys()))
