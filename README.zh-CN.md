<div align="center">

# 波吉（Boji）

**波吉是你和 Personal Agent 共同使用的开放健身工作台。iPhone 本地优先记录，MCP 负责授权读写，CLI 支持查询资料和处理协作请求。**

[English](README.md) · [简体中文](README.zh-CN.md) · [官网](https://getboji.com/zh/) · [文档](https://getboji.com/zh/docs/) · [官方 Agent Skill](docs/skills/boji/SKILL.md)

[![License: Apache-2.0](https://img.shields.io/badge/License-Apache_2.0-121412.svg)](LICENSE)
[![MCP Remote + OAuth 2.1](https://img.shields.io/badge/MCP-OAuth_2.1_%2B_PKCE-D2F53C.svg?labelColor=121412)](CONNECT_YOUR_AGENT.md)
[![iOS 18+](https://img.shields.io/badge/iOS-18%2B_SwiftUI-5B5F58.svg)](#编译与配对-ios-app)
[![Node 24+](https://img.shields.io/badge/Node-24.15%2B_SQLite-5B5F58.svg)](#5-分钟快速自部署)

</div>

---

## 为什么做波吉？

你可以在训练中或 Personal Agent 页提出需求，选好接收者和关联记录后继续训练。Agent 在你选择的客户端或 Worker 里运行。波吉把需求、追问和提案放在同一个事项里，等你核对完整差异后再应用调整。

指定连接可以手动、按外部定时任务或在收到 Webhook 后检查[协作收件箱](docs/AGENT_WORKSPACE.md)。转交只分享你确认的摘要和获授权的资料引用。原始讨论留在原有的共享范围内。

1. **面向训练者（原生 iPhone + Apple Watch）**：即使不接任何 Agent，也是离线可用、健身房手感极佳的训练与饮食工作台——86 个内置离线矢量示范动作、可手转 0–10 力竭表盘、Apple 健康与灵动岛实时活动、零第三方统计追踪。
2. **面向 Personal Agent（受治理的开源 MCP 底座）**：基于本地优先 SQLite 与 OAuth 2.1 远程 MCP 网关，让**每一次 AI 写入都具备范围隔离、版本锁保护、完整变更审计与撤销前的版本检查**。

---

## 核心能力

### 原生 iPhone 健身与饮食工作台
- **贴合健身房真实节奏**：支持自由循环或固定星期训练计划、紧凑逐组记录、可手转 0–10 RPE 转速表、训练中按器械临时换动作（保留已完成组）、无操作自动收口。
- **86 个常见动作离线矢量示范**：标注主/辅肌群，支持拍摄器械铭牌匹配动作库。
- **严格的数据真实性（目标 ≠ 实际）**：计划目标独立保存在 `targets`，未完成组与跳过组绝不计入完成容量；饮食营养未知留空，明确区分来源（`user` / `label` / `agent_estimate`）。
- **深度融入 Apple 生态**：完成的训练写入 Apple「健身」、体重双向同步、锁屏与灵动岛实时活动、Apple Watch 心率镜像。
- **零数据锁定**：支持导入 Strong、Hevy 导出的 CSV（自动单位换算与去重），随时全量导出 JSON 或训练/饮食 CSV。

### 可治理的 Personal Agent 与 MCP 协议层
- **25+ 强类型 MCP 工具**（`service/mcp.ts`，带 Zod 校验、`outputSchema` 与 `structuredContent`）：涵盖 `get_context`、`get_workout_progress`、`get_training_volume`、`get_personal_records`、`get_exercise_history`、`get_exercise_alternatives`、`replace_workout_exercise`、`update_training_set`、`save_workout`、`save_meal`、`save_page`、`get_phone_delivery` 等。
- **手机端审批与最小权限**：每次 Agent 接入都需在手机确认，可细粒度限定「只读 / 读写」以及开放的数据范围（`workout` / `meal` / `body` / `page` / `profile`）。
- **杜绝静默覆盖**：所有外部写入强制走 `begin_external_task` + `expectedVersion` 乐观锁 + 幂等 `requestID`，与手机端并发修改时返回 `version_conflict`，绝不静默覆盖真实记录。
- **任务级审计与一键撤销**：在 App 的 Personal Agent 栏直接查看 Agent 的训练评价与资料更改差异，支持按任务整批撤销或全局暂停写入。
- **常驻 Agent 原生支持**：练完、吃完或记体重后触发 Webhook 通知，Agent 调用 `get_changes_since(cursor)` 拉取增量；随仓库提供标准 [`SKILL.md`](docs/skills/boji/SKILL.md)。

---

## 在本地试一下

安装依赖后运行 `./boji workout next --demo`，查看单次减载与常规模板的差异。用 `./boji exercise history "深蹲" --demo` 查动作历史。两条命令只使用合成资料。详见[CLI、MCP 精简视图和提案验收](docs/AGENT_WORKSPACE.md)。

## 5 分钟快速自部署

无需任何大模型 API Key，也不强制租用云服务器。

### 方式一：Docker Compose 启动资料与 MCP 服务

```sh
git clone https://github.com/jjckson/boji.git
cd boji
cp .env.example .env
docker compose up -d
```

服务默认监听 `http://127.0.0.1:8787`，SQLite 数据库与附件保存在 `./private-data`。

### 方式二：macOS 本机安装（随登录自动启动）

需要 **Node.js 24.15+**、**pnpm** 与 **Xcode**（iOS 最低版本 18）。

```sh
git clone https://github.com/jjckson/boji.git
cd boji
pnpm install --frozen-lockfile
pnpm build
pnpm test
pnpm install:mac --service-only
```

### 连接本机 Codex / Claude Code

```sh
# 本机 Codex（凭据保存在 macOS 钥匙串，配置文件不含明文令牌）
pnpm install:desktop --provider=codex --scope=user
pnpm connection:check --provider=codex

# 本机 Claude Code
pnpm install:desktop --provider=claude --scope=user
pnpm connection:check --provider=claude
```

### 编译与配对 iOS App

1. 用 Xcode 打开 `ios/Boji.xcodeproj`，选择你自己的开发签名团队与 iPhone，编译运行 `Boji`。
2. 生成一次性 10 分钟有效的配对二维码：
   ```sh
   pnpm pair:qr http://你的Mac主机名.local:8787
   # 或使用自建 HTTPS 域名：
   pnpm pair:qr https://your-domain.example
   ```
3. 在手机 **波吉 → 设置与同步** 中扫码核对地址并确认即可。

远程云端 Agent（Claude Web/Desktop/Duet、ChatGPT / dots、Grok Bot）通过公网 HTTPS OAuth 2.1 网关接入的详细步骤见 [CONNECT_YOUR_AGENT.md](CONNECT_YOUR_AGENT.md) 与在线协议文档 [getboji.com/zh/docs/#protocol](https://getboji.com/zh/docs/#protocol)。

---

## 开源生态与共建方向

波吉致力于围绕开放协议与技能标准建设健康 × Agent 开源生态，欢迎四类贡献：

| 方向 | 你可以贡献什么 | 入口 |
| --- | --- | --- |
| **Agent Skills（零代码）** | 用标准 Markdown 编写训练与饮食方法论（力量举周期、增肌容量审计、减脂核查、伤病替代） | [`docs/skills/boji/SKILL.md`](docs/skills/boji/SKILL.md) |
| **多端客户端** | 基于同一套开放同步 API 与 MCP 协议开发 Android、Web 看板、Raycast 或 CLI 客户端 | [`service/mcp.ts`](service/mcp.ts) |
| **数据导入连接器** | 在现有 Strong / Hevy CSV 导入基础上扩展 Garmin、Strava、Whoop、Oura 等转换器 | [`service/import-export.ts`](service/import-export.ts) |
| **常驻自动化模板** | Grok Bot Routine、OpenClaw、n8n 或 Telegram/飞书练后自动复盘模板 | [`docs/AGENT_ECOSYSTEM_RESEARCH.md`](docs/AGENT_ECOSYSTEM_RESEARCH.md) |

---

## 开源与可持续模式

参照 Obsidian 模式：

- **开源自托管（永久免费）**：完整资料服务、MCP 服务端、OAuth 2.1 网关、Webhook、官方 `SKILL.md`、全量 JSON/CSV 导入导出及 iOS 源码，基于 Apache-2.0 协议开放。
- **Boji Cloud + App Store（规划中，按需可选）**：面向不想自己运维服务器的用户，提供 App Store 直接安装、每账号独立 SQLite 托管同步、稳定 HTTPS MCP 网关、APNs 推送与每日加密备份，并永远保留一键全量导出迁回自托管的自由。

详见产品路线图 [ROADMAP.md](ROADMAP.md)。

---

## 备份与恢复

```sh
pnpm backup
pnpm restore <备份目录> <新的空资料目录>
```

备份会自动生成 SQLite 一致性快照并校验附件哈希；恢复命令只接受新的空目录，绝不覆盖现有资料。

---

## 许可证与第三方素材署名

- **项目源码**：采用 [Apache License 2.0](LICENSE) 开源协议。
- **第三方动作图片素材**（不随源码转为 Apache-2.0，沿用各自原许可，详见 [NOTICE](NOTICE)）：
  - Exercise data by [RepDB (repdb.co)](https://repdb.co)。免费插画按 [`ios/Boji/ExerciseMedia/RepDB-LICENSE.txt`](ios/Boji/ExerciseMedia/RepDB-LICENSE.txt) 仅用于应用内展示（不得作为独立数据集再分发或用于生成式 AI 衍生训练）。
  - 器械划船与反向蝴蝶机姿势参考图来自 [Free Exercise DB](https://github.com/yuhonas/free-exercise-db)（公有领域 / Unlicense）。
  - 逐文件来源与 SHA-256 校验记录在 [`shared/exercise-media-sources.json`](shared/exercise-media-sources.json)。
