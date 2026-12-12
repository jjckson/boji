# Boji Public Read-Only Demo MCP Sandbox

让任何开发者或健身用户在**不安装 iOS App、不配置服务器、不登录账号**的前提下，30 秒内用自己的 Claude / ChatGPT / Codex / Cursor / MCP Inspector 亲身体验波吉的远程 MCP 工具与结构化训练数据。

## 内置模拟数据（4 周真实感训练与饮食档案）

每次启动时自动在隔离临时目录生成一套完整合成数据（关闭即销毁，绝不触碰任何真实用户数据）：

- **4 周上下肢四分化计划**（14 次已完成训练 + 1 次明日待开始减载训练）：
  - **深蹲稳步进步至新 PR**：`95 kg → 100 kg → 102.5 kg → 105 kg × 5`（含逐组 `firstCompletedAt` 与 RPE）
  - **卧推疲劳平台与护肩线索**：`75 kg → 77.5 kg → 80 kg (RPE 9.5)` + 左肩发紧备注，适合让 Agent 给出真实可落地的替代与调整建议
  - **训练中换器械案例**：下肢 A 第 3 周腿举机排队 → 跳过剩余 2 组并替换为哈克深蹲，保留第 1 组实绩
  - **受治理 Agent 修改历史**：完整演示外部 Claude 任务将明日高位下拉从 `4×10` 调为 `3×10`（`v1 → v2`）并附证据链
- **28 天体重趋势**：10 条记录（`74.8 kg → 73.9 kg`，混合 `healthkit` 与 `user` 来源）
- **多状态饮食记录**：5 餐涵盖 `eaten` / `planned` / `candidate`，清晰展示 `label` / `user` / `agent_estimate` 来源标注与未知营养留空规范

## 安全与防滥用边界

- **严格零写入**：以只读身份挂载真实 `handleMCP`，**不注册任何写入或任务变更工具**（`save_*`、`archive_record`、`update_training_set`、`replace_workout_exercise`、`begin_external_task` 均不可见），所有访客请求对 SQLite 零落盘修改。
- **单 IP 频率限制**：默认每分钟 60 次（`BOJI_DEMO_RATE_LIMIT` 可调），超限返回 HTTP `429`。
- **体积极限与路由隔离**：单请求上限 `64 KB`，仅开放 `/mcp`、`/health`、`/`，不挂载任何 `/v1/*` 管理或配对路由；`/mcp` 返回 `X-Robots-Tag: noindex, nofollow`。

## 本地启动

```sh
pnpm server:demo
# 默认监听 http://127.0.0.1:8790/mcp
```

可选环境变量：
- `BOJI_DEMO_HOST`（默认 `127.0.0.1`）
- `BOJI_DEMO_PORT`（默认 `8790`）
- `BOJI_DEMO_PUBLIC_URL`（默认 `https://getboji.com/demo/mcp`）
- `BOJI_DEMO_RATE_LIMIT`（默认 `60`，单 IP 每分钟上限）

## 客户端 30 秒试玩示例

部署到 `https://getboji.com/demo/mcp`（参考 [nginx-demo-mcp.conf](../website/deploy/nginx-demo-mcp.conf)）后，用户可直接按以下方式接入：

- **Claude / ChatGPT 自定义远程 MCP**：直接填入 `https://getboji.com/demo/mcp`（无需认证 / None）
- **Codex / Claude Code**：添加 HTTP MCP 指向 `https://getboji.com/demo/mcp`
- **推荐试玩提问**：
  1. `Review my squat and bench progression over the last 4 weeks and flag any fatigue or plateaus.`
  2. `Audit my weekly training volume by muscle group and check what my agent changed for tomorrow.`
  3. `复盘我最近 4 周深蹲和卧推的进步与疲劳情况，并看看明天训练被 Agent 做了什么调整。`
