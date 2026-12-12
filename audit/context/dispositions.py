from pathlib import Path
import json
here=Path('audit/context')
rows=json.loads((here/'inventory.json').read_text())
human={
 'README.md':'用户首页、运行方式、授权素材署名。保留人类导航，移除失效交接导航和旧命令。',
 'CONNECT_YOUR_AGENT.md':'给使用者的配对、连接和故障核对步骤；修复移除的协议链接。',
 'DEPLOYMENT.md':'有日期的运维切换、备份与恢复资料。保留历史事实和操作员入口。',
 'TESTFLIGHT.md':'发布责任人、签名、商店账户与真机验收；外部决定不能由单元测试代替。',
 'ROADMAP.md':'未交付的产品优先级、收费决策和 Apple 开发者资格依赖。',
 'VALIDATION.md':'历史设备、版本与验证边界；不作为当前 CI 结果或开发指令。',
 'docs/AGENT_ECOSYSTEM_RESEARCH.md':'带来源的产品研究和未决建议，保留给产品决策者。',
 'website/README.md':'独立站本地运行与维护说明。站点合约由构建和测试执行。'}
owners={
 'AGENT_PROTOCOL.md':'MCP tools/list、get_agent_contract、结果 schema 与外部任务集成测试。',
 'TRAINING_EXPERIENCE.md':'Swift 生产逻辑、训练/计划/手表检查、真机验收记录。',
 'TASK_PLAN.md':'保留在产品路线图的未完成事项和历史任务快照。',
 'backend-tasks/README.md':'移除固定人员分工、过时 pnpm 版本和必读清单；CI 实际运行构建与测试。',
 'backend-tasks/STATUS.md':'冻结的任务状态可在原快照复核；存续事项归入产品待办。',
 'backend-tasks/CONTRACTS.md':'跨端共享 fixture、按 ID 保留未知字段和无 ID 数组的 Swift 回归、Zod schema 及账号测试。',
 'backend-tasks/B-1-test-isolation.md':'历史偶发断连的根因仍未知。保留为问题记录，CI 使用真实回环测试。',
 'backend-tasks/B-2-nutrition-targets.md':'service/schema.ts 与 tests/nutrition-targets.test.ts 已覆盖字段和旧数据。',
 'backend-tasks/B-3-contract-doc.md':'尚未批准的公开契约生成任务；已存在网站目录比对，剩余错误码等需求归入待办。',
 'backend-tasks/B-4-analytics.md':'训练分析实现、共享夹具、偏移时区与同时间平局的回归。',
 'backend-tasks/B-5-invite-accounts.md':'tests/invite.test.ts 覆盖临时账号、过期、重试和隔离。',
 'backend-tasks/B-6-body-records.md':'tests/body-records.test.ts 覆盖保存、去重、导出和旧库。',
 'backend-tasks/B-7-quotas.md':'tests/quotas.test.ts 覆盖多账号限额与配置。',
 'backend-tasks/B-8-deploy-backup.md':'尚待确认的托管备份、空目录恢复及演练验收；保留产品待办。',
 'backend-tasks/B-9-push.md':'受开发者账号约束的 APNs 计划；保留产品待办。',
 'backend-tasks/B-10-subscriptions.md':'受账号、价格和免费额度决定约束的 StoreKit 计划；保留产品待办。',
 'docs/skills/boji/SKILL.md':'官网公开下载接口还有消费者；区分手写工作流和产品发布合约。',
 'docs/handoffs/BACKEND_TASK_AGENT.md':'服务与 Agent 端到端测试；手机验收原件仍在历史快照。',
 'docs/handoffs/BACKEND_TASK_WORKOUT_TIME.md':'起止时间、旧记录和逐组数据已有接口与集成测试。',
 'docs/handoffs/CODEX_CALENDAR_RPE_MOTION.md':'日历、RPE 测试及人机手感验收档案。',
 'docs/handoffs/CODEX_REVIEW_REPORT_BRIEFING.md':'报告/回顾功能由 Swift 验证；审美和实机感受走独立验收。',
 'docs/handoffs/CODEX_TASK.md':'旧界面收尾交接；交付记录已有历史证据。',
 'docs/handoffs/CODEX_TRAINING_POLISH.md':'训练转换和休息命令由 Swift 合成数据库测试执行。',
 'docs/handoffs/CODEX_WEBSITE_REDESIGN.md':'官网构建、可访问性和工具目录检查。原件含未提交工作，已独立保存。',
 'docs/handoffs/CONNECTION_IMPLEMENTATION_REPORT.md':'配对重试与保存回执有现成测试；实机手动验收保留在原件。',
 'docs/handoffs/WATCH_TASK.md':'手表协议与节流检查、HealthKit 真机观察；原件可恢复。'}
for row in rows:
 n=row['path'];row['audience']='人类/历史' if n in human else '项目指令/规格或技能';row['assessment']=human.get(n) or owners[n]
(here/'inventory.json').write_text(json.dumps(rows,ensure_ascii=False,indent=2)+'\n')
