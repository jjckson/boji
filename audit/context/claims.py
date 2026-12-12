"""Publish recoverable statement-level decisions using the exact frozen inputs."""
import csv
import hashlib
import json
import re
from collections import Counter, defaultdict
from pathlib import Path
import sys

from inventory import atoms, classify

baseline=Path(sys.argv[1])
semantic=Path(sys.argv[2])
here=Path(__file__).resolve().parent
root=here.parents[1]
output=root/'validation/context-audit'
fields=['path','firstLine','lastLine','fromChar','toChar','spanSHA256_16','class','role','owner_or_candidate']
rows=list(csv.DictReader((here/'statements.tsv').open(),delimiter='\t'))
documents={row['path']:row for row in json.loads((here/'inventory.json').read_text())}
new='docs/handoffs/CODEX_AGENT_INBOX_REDESIGN.md'
latest=(root/new).read_bytes()
supplement=[]
for first,last,left,right,kind,section,text in atoms(latest.decode().splitlines()):
    category,role=classify(new,first,section,kind,text)
    if kind=='example':category,role='M','planned'
    if first in range(174,186): category,role='M','planned'
    supplement.append(dict(zip(fields,[new,first,last,left,right,hashlib.sha256(text.encode()).hexdigest()[:16],category,role,'ios/Boji/AgentHub.swift;ios/BojiUITests/BojiUITests.swift'])))
labels={i:v for line in semantic.read_text().splitlines() for i,v in json.loads(line) if v}
documents[new]={'path':new,'bytes':len(latest),'sha256':hashlib.sha256(latest).hexdigest(),'audience':'冻结后新增的进行中任务书','assessment':'并发新增，未参试；保留进行中的产品取舍及待实现验收。'}
headings=[]
for path in documents:
    lines=((baseline/path).read_text() if path!=new else latest.decode()).splitlines()
    fence=None
    for i,line in enumerate(lines,1):
        marker=re.match(r'^\s*(`{3,}|~{3,})',line)
        if marker:
            if fence is None:fence=marker[1]
            elif marker[1].startswith(fence):fence=None
            continue
        if fence or not re.match(r'^#{1,6}\s+',line):continue
        if re.search('必须|不覆盖|不要|不重复|只允许|不能|禁止|保留.*字段',line):
            cat,role='M','heading-constraint'
        elif re.search('职责|审美|原则|红线|方向|定位|优先级|决定|待定|禁止开工',line):
            cat,role='J','heading-decision'
        else:cat,role='H','section-label'
        headings.append(dict(zip(fields,[path,i,i,0,len(line),hashlib.sha256(line.encode()).hexdigest()[:16],cat,role,''])))
checks={
 'backend-tasks/CONTRACTS.md':[
  (7,55,'共用的已知输入和完整期望值：tests/analytics.test.ts + scripts/validate-plan-logic.swift；跨时区平局另见 tests/analytics-offsets.test.ts。'),
  (57,62,'账号隔离与配对往返：tests/invite.test.ts。'),
  (63,68,'按 ID 的重排、删除及无 ID 数组：scripts/validate-plan-logic.swift。'),
  (69,76,'范围、可选值、额外键、读写及旧数据：tests/nutrition-targets.test.ts。'),
  (77,83,'旧库、数据范围、UUID 去重与导出：tests/body-records.test.ts。')],
 'docs/skills/boji/SKILL.md':[
  (16,26,'分页与用户修改筛选：tests/agent-feed.test.ts。模型是否主动翻页另由实验事件检查。'),
  (28,35,'两组实际容量、目标、跳过与未记录用力程度：tests/agent-feed.test.ts；固定复盘答复另由 audit/context/check_review.py 探测。'),
  (38,43,'任务完成、版本证据、重试与暂停拒写：tests/ecosystem.test.ts；外部用户意图须在交互时判断。'),
  (48,50,'共享单位的发现与结构验证：tests/training.test.ts。')]}
counts=Counter()
per_file=defaultdict(Counter)
with (output/'逐项审计.tsv').open('w') as f:
    w=csv.writer(f,delimiter='\t',lineterminator='\n')
    w.writerow(['原文件','起始行','终止行','原文片段','最终分类','处置','代码或候选位置','初筛','本地模型复核','该段相关且已运行的代表检查'])
    for i,r in enumerate(rows+supplement+headings):
        path=r['path']; first=int(r['firstLine']); last=int(r['lastLine'])
        lines=((baseline/path).read_text() if path!=new else latest.decode()).splitlines()
        text=lines[first-1][int(r['fromChar']):int(r['toChar'])] if first==last else '\n'.join(lines[first-1:last])
        assert hashlib.sha256(text.encode()).hexdigest().startswith(r['spanSHA256_16'])
        role=r['role']; initial=r['class']; cat=initial.replace('—','H')
        if i in labels and role in {'editorial-review','implementation-or-type','judgment'}:
            cat=labels[i]
        if path=='backend-tasks/CONTRACTS.md' and 9<=first<=83 and role!='section-label':cat='M'
        if path==new and role=='implementation-or-type':cat='M'
        if text.strip(' |*-。.：（）()') in ('通过','待定','阶段','低','中','高','说明','项目','结果','命令','用例','状态','—','执行记录'):cat='H'
        # Column headings name dimensions, even when the word is also an engineering term.
        if first < len(lines) and lines[first-1].strip().startswith('|') and re.fullmatch(r'[\s|:\-]+',lines[first]):
            cat='H'
        reviewed={
          ('TASK_PLAN.md',64):'M', ('VALIDATION.md',431):'M', ('VALIDATION.md',793):'M',
          ('docs/handoffs/BACKEND_TASK_WORKOUT_TIME.md',23):'M',
          ('docs/handoffs/WATCH_TASK.md',124):'J',
        }
        if (path,first) in reviewed and re.search(r'必须|不得|需先',text):cat=reviewed[(path,first)]
        if first==last and text.strip(' |*') in ('权限文件','当前限制','使用场景','执行顺序为：','使用规则','使用方式','订阅校验'):
            cat='H'
        if path=='docs/skills/boji/SKILL.md' and role!='section-label':
            if first in (2,):cat='H'
            elif first in (17,18,19,20,24,25,26,30,31,38,39,41,42,50):cat='M'
            elif first in (33,40,46):cat='J'
            elif first in (13,34) and '看不到' in text:cat='D'
            if '力竭指数' in text and first==32:cat='M'
        assessment=documents[path]['assessment']
        if role in {'backlog','planned'} or path==new:decision='待实施／产品决策；'+assessment
        elif cat=='H':decision='原始观察、示例标题或历史依据；'+assessment
        elif cat=='D':decision='删去指令副本或作为人类查阅资料；'+assessment
        elif cat=='M':decision='检查或验收候选；'+assessment
        else:decision='人工取舍／受众判断；'+assessment
        if path=='backend-tasks/CONTRACTS.md' and 63<=first<69:r['owner_or_candidate']='ios/Boji/FieldPreservation.swift;scripts/validate-plan-logic.swift'
        counts[cat]+=1
        per_file[path][cat]+=1
        w.writerow([path,first,last,text,cat,decision,r['owner_or_candidate'],initial,labels.get(i,''),next((e for lo,hi,e in checks.get(path,[]) if lo<=first<=hi and role!='section-label'),'')])
observed={r['path']:r for r in json.loads((here/'results.json').read_text())['files']}
for path,doc in documents.items():
    target=root/path
    doc['currentBytes']=target.stat().st_size if target.is_file() else 0
    doc['finalUnitsIncludingHeadings']=per_file[path]
    if path in observed:
        doc['availableRuns']=observed[path]['availableRuns']
        doc['openedRuns']=observed[path]['openedRuns']
        doc['originalDisposition']='移除，可从快照恢复' if not target.exists() else '构建生成的公开入口' if path.endswith('SKILL.md') else '人类查阅'
(here/'inventory.json').write_text(json.dumps([doc for path,doc in documents.items() if path!=new],ensure_ascii=False,indent=2)+'\n')
sup=documents[new]|{'units':len(supplement),'includedInExperiment':False}
(here/'post-freeze.json').write_text(json.dumps(sup,ensure_ascii=False,indent=2)+'\n')
(output/'claim-counts.json').write_text(json.dumps({'baselineUnits':len(rows),'supplementUnits':len(supplement),'headings':len(headings),'semanticLabels':len(labels),'final':counts},ensure_ascii=False,indent=2)+'\n')
