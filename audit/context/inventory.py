"""Index original statement spans against a frozen complete checkout. Never read ignored user data."""
import csv
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

sha=lambda b:hashlib.sha256(b).hexdigest()
# Section owners are navigation aids. A path alone is never evidence that a test covers a whole statement.
owners={
'AGENT_PROTOCOL.md':'service/mcp.ts;service/agent-data.ts;tests/agent.test.ts',
'CONNECT_YOUR_AGENT.md':'service/public-gateway.ts;tests/agent-links.test.ts;scripts/connection-check.ts',
'DEPLOYMENT.md':'scripts/deploy-public-server.ts;scripts/backup.ts;scripts/restore.ts',
'README.md':'package.json;service/paths.ts;tests/workspace.test.ts',
'ROADMAP.md':'',
'TASK_PLAN.md':'',
'TESTFLIGHT.md':'scripts/archive-ios.sh',
'TRAINING_EXPERIENCE.md':'ios/Boji/WorkoutEditor.swift;ios/BojiUITests/BojiUITests.swift',
'VALIDATION.md':'',
'backend-tasks/B-1-test-isolation.md':'tests/public.test.ts;tests/mcp-client.ts',
'backend-tasks/B-2-nutrition-targets.md':'service/schema.ts;tests/nutrition-targets.test.ts',
'backend-tasks/B-3-contract-doc.md':'website/src/data/mcp-contract.json;tests/website.test.ts',
'backend-tasks/B-4-analytics.md':'service/analytics.ts;tests/analytics.test.ts;shared/fixtures/analytics-cases.json',
'backend-tasks/B-5-invite-accounts.md':'service/hub.ts;tests/invite.test.ts',
'backend-tasks/B-6-body-records.md':'service/schema.ts;tests/body-records.test.ts',
'backend-tasks/B-7-quotas.md':'service/hub.ts;tests/quotas.test.ts',
'backend-tasks/B-8-deploy-backup.md':'','backend-tasks/B-9-push.md':'','backend-tasks/B-10-subscriptions.md':'',
'backend-tasks/CONTRACTS.md':'scripts/generate-analytics-fixture.py;tests/analytics.test.ts;scripts/validate-plan-logic.swift',
'backend-tasks/README.md':'package.json;service/store.ts',
'backend-tasks/STATUS.md':'',
'docs/AGENT_ECOSYSTEM_RESEARCH.md':'',
'docs/handoffs/BACKEND_TASK_AGENT.md':'service/app.ts;tests/agent.test.ts',
'docs/handoffs/BACKEND_TASK_WORKOUT_TIME.md':'service/schema.ts;tests/workspace.test.ts;tests/agent.test.ts',
'docs/handoffs/CODEX_CALENDAR_RPE_MOTION.md':'scripts/validate-plan-logic.swift;ios/BojiUITests/BojiUITests.swift',
'docs/handoffs/CODEX_REVIEW_REPORT_BRIEFING.md':'scripts/validate-plan-logic.swift;ios/Boji/TrainingReportView.swift',
'docs/handoffs/CODEX_TASK.md':'ios/Boji/Components.swift;ios/BojiUITests/BojiUITests.swift',
'docs/handoffs/CODEX_TRAINING_POLISH.md':'scripts/validate-plan-logic.swift;scripts/validate-workout-logic.swift',
'docs/handoffs/CODEX_WEBSITE_REDESIGN.md':'tests/website.test.ts;website/package.json;scripts/validate-website-ui.ts',
'docs/handoffs/CONNECTION_IMPLEMENTATION_REPORT.md':'tests/connection.test.ts;scripts/validate-sync-ui.ts',
'docs/handoffs/WATCH_TASK.md':'scripts/validate-watch-logic.swift;ios/Boji/HealthKitBridge.swift',
'docs/skills/boji/SKILL.md':'service/mcp.ts;service/agent-data.ts;tests/agent-feed.test.ts',
'website/README.md':'website/package.json;website/scripts/sync-assets.mjs;tests/website.test.ts'}

def atoms(lines):
    headings=[]
    block=None
    for i,line in enumerate(lines,1):
        if block:
            if line.lstrip().startswith(block[1]):
                yield block[0],i,0,len(line),'example',' / '.join(x[1] for x in headings),'\n'.join(lines[block[0]-1:i])
                block=None
            continue
        if m:=re.match(r'^\s*(`{3,}|~{3,})',line):
            block=(i,m[1]);continue
        if m:=re.match(r'^(#{1,6})\s+(.+)',line):
            depth=len(m[1])
            headings=[h for h in headings if h[0]<depth]+[(depth,m[2])];continue
        if not line.strip() or re.fullmatch(r'[\s|:_*-]+',line):continue
        # Split table cells and Chinese clause endings outside inline code; preserve exact offsets.
        parts=re.finditer(r'`[^`]*`|[^。！？；|`]+|[。！？；|]|`',line)
        start=0
        for part in parts:
            if part[0] not in {'。','！','？','；','|'}:continue
            end=part.end()
            if line[start:end].strip(' |\t。！？；'):yield i,i,start,end,'prose',' / '.join(x[1] for x in headings),line[start:end]
            start=end
        if line[start:].strip(' |\t'):yield i,i,start,len(line),'prose',' / '.join(x[1] for x in headings),line[start:]
    if block:
        yield block[0],len(lines),0,len(lines[-1]),'example',' / '.join(x[1] for x in headings),'\n'.join(lines[block[0]-1:])

def classify(p,line,section,kind,t):
    ctx=section.split(' / ',1)[-1]
    if p in {'backend-tasks/B-8-deploy-backup.md','backend-tasks/B-9-push.md','backend-tasks/B-10-subscriptions.md','backend-tasks/B-3-contract-doc.md'} or (p=='ROADMAP.md' and line>=23):
        return ('M','planned') if re.search(r'脚本|测试|验证|校验|环境变量|返回|JSON|POST|schema|备份|配额',t) else ('J','backlog')
    if p=='VALIDATION.md' or re.search(r'执行记录|自动验收结果|最终实际执行结果|继续执行记录',ctx):
        if re.search(r'尚未|未完成|待.*验证|待.*确认|未经|仍需|真机需',t):return 'J','field-acceptance'
        return '—','historical-evidence'
    if p=='DEPLOYMENT.md' or p=='TESTFLIGHT.md' or p=='CONNECT_YOUR_AGENT.md':
        if kind=='example':return 'M','operator-command'
        if re.search(r'已验证|已发布|已安装|本次|核对结果|回执|上线时间',t):return '—','historical-evidence'
        if re.search(r'待|验收|授权|确认|发布|真机|租|账号|不要',t):return 'J','operator-decision'
    if p=='docs/AGENT_ECOSYSTEM_RESEARCH.md':
        return ('J','proposal') if re.search(r'建议|可以|需要|优先|设想|方案|结论|发散|判断',ctx+t) else ('—','research-evidence')
    if re.search(r'等用户|暂缓|先不要|确认开工|不同意|不要部署|不提交|工作边界|先读|协作规则|待定|用户确认|问题与决定|前端占用',ctx+t):return 'J','scope-or-consent'
    if re.search(r'未验证|未验收|尚未|真机.*(确认|验证|验收)|权限弹窗|体感|实扫|用户决定',t):return 'J','field-acceptance'
    if re.search(r'验收|通过标准|完成标准|测试|自动化验证',ctx) or re.search(r'测试应|断言|逐字段|拒绝|幂等|不能出现|不得.*(泄露|覆盖)|必须.*(返回|包含|通过)|期望|回归',t):
        return 'M','checkable'
    if kind=='example':return 'D','example'
    if re.search(r'视觉|气质|温润|安静|自然|亲和|像|审美|不要猜|编造|应询问|适合|必要时|偏好|建议|避免|目的|定位|目标用户|方向',t):
        return 'J','judgment'
    if re.search(r'禁止|只允许|必须|要保证|不得|不应|只在|不要|不超过|校验|限制|保留|兼容|筛选|排序|范围|权限',t):
        return 'M','checkable'
    if p in {'TASK_PLAN.md','ROADMAP.md','backend-tasks/STATUS.md'}:return 'J','planning-record'
    if p=='docs/skills/boji/SKILL.md' and line in (33,34,46):return 'J','judgment'
    if re.search(r'[a-z][A-Z]|[A-Za-z]+_[A-Za-z]+|`[^\s]+`|\.swift|\.ts|接口|字段|工具|默认|保存|显示|返回|目录|入口|使用|位于',t):
        return 'D','implementation-or-type'
    # A human-only observation or unanchored sentence must not be advertised as a proven mechanism.
    return 'J','editorial-review'

def inventory(root,out):
    files=subprocess.check_output(['git','-C',root,'ls-tree','-r','--name-only','HEAD']).decode().splitlines()
    docs=[p for p in files if p.lower().endswith(('.md','.mdc','.markdown'))]
    assert set(owners)==set(docs)
    for paths in owners.values():
        assert all(p in files for p in paths.split(';') if p),paths
    source=lambda p: subprocess.check_output(['git','-C',root,'show','HEAD:'+p])
    rows=[]
    inventory=[]
    for p in docs:
        blob=source(p)
        data=blob.decode().splitlines()
        counts={}
        for start,end,c1,c2,kind,section,s in atoms(data):
            cat,role=classify(p,start,section,kind,s)
            counts[cat]=counts.get(cat,0)+1
            loc=owners[p]
            if p=='backend-tasks/CONTRACTS.md':
                if start>=77:loc=owners['backend-tasks/B-6-body-records.md']
                elif start>=69:loc=owners['backend-tasks/B-2-nutrition-targets.md']
                elif start>=63:loc='ios/Boji/FieldPreservation.swift;scripts/validate-sync-ui.ts'
                elif start>=57:loc=owners['backend-tasks/B-5-invite-accounts.md']
            rows.append([p,start,end,c1,c2,sha(s.encode())[:16],cat,role,loc])
        inventory.append(dict(path=p,bytes=len(blob),sha256=sha(blob),units=counts))
    with (out/'statements.tsv').open('w') as f:
        w=csv.writer(f,delimiter='\t',lineterminator='\n')
        w.writerow(['path','firstLine','lastLine','fromChar','toChar','spanSHA256_16','class','role','owner_or_candidate']);w.writerows(rows)
    (out/'inventory.json').write_text(json.dumps(inventory,ensure_ascii=False,indent=2)+'\n')
    print(len(docs),'documents;',sum(d['bytes'] for d in inventory),'bytes;',len(rows),'units')

if __name__=='__main__':
    inventory(Path(sys.argv[1]).resolve(),Path(__file__).resolve().parent)
