# 波吉 × Personal Agent 调研与发散（2026-10-27，10-28 修订）

目的：回答两个问题。一，现在的 personal agent（Grok Bot、Meta Muse、OpenAI dots、Claude Duet，以及承载它们的 ChatGPT、Claude、Grok 等平台）有没有现成的接入方案，波吉该怎么接。二，波吉的 Agent 栏在「把健身 context 完整、方便地交给 agent」这个核心目标上还能怎么做。

10-28 修订：初版把 dot 误认成已关闭的 New Computer Dot，实际指 OpenAI 2026-09-29 发布的 dots；也没有把 Grok Bot、Muse、dots、Duet 当作同一个新品类来分析。第 2 节已重写，并新增第 3 节「心率走 Apple 健康」。

本文只是调研与方向，不是已验收的事实；外部产品信息多来自 2026 年 9–10 月的二手报道，官方页面能抓到的已单独标注，抓不到的（OpenAI 帮助中心返回 403）标为「未核实」。

---

## 1. 波吉现在的 agent 面（仓库事实）

| 层 | 现状 | 备注 |
| --- | --- | --- |
| 协议 | 远程 MCP（`@modelcontextprotocol/sdk` 1.32.1，Streamable HTTP，`sessionIdGenerator: undefined` 即已无状态、JSON 响应） | 只注册 tools；没有 resources、prompts、MCP Apps UI |
| 工具 | 约 25 个：`get_context`、`get_workout_progress`、训练分析三件套、替换动作、`save_*`、`list_changes`、`get_phone_delivery`、外部任务登记三件套等 | 工具带 `outputSchema` + `structuredContent`，错误统一 `isError` |
| 授权 | 公网网关 OAuth 2.1 + PKCE + 动态客户端注册（DCR）；一次性连接码换独立 Agent 身份；托管模式每账号一个 SQLite，App 内生成连接码 | `AGENT_PROTOCOL.md` 明说「不宣称支持 CIMD」 |
| 治理 | 任务登记、`expectedVersion` + `requestID`、`evidence` 引用版本、按任务整批撤销、全局暂停写入、手机保存回执 | 权限只有「全开 / 全停」两档，没有按 agent 或按资料类型的范围 |
| iOS Agent 栏 | 已接入列表（lastSeenAt）、「在我的 Agent 里问」（5 条模板：复制到剪贴板 + 打开 `chatgpt.com/?q=` 或 `claude.ai/new?q=`）、写入开关、按任务分组的动态与撤销、边界说明、接入指南 | 模板文案写死在 `AgentAsk.swift`；预填链接自己注释了「不是官方参数，可能不生效」 |
| 其他通道 | HealthKit 写入已完成训练（带 `BojiCompletedSets`、`BojiTotalVolumeKg` 元数据）；Apple Watch 心率只在 App 内显示，明确「不提供给 Agent」（`TRAINING_EXPERIENCE.md` 130 行） | |

一句话：**波吉的后端已经是 2026 年 personal agent 生态里最标准的接入形态（远程 MCP + OAuth）**，比 Hevy / Strong / WHOOP / Oura 这些原生健身 App 走得更前（它们至今没有官方 MCP，只有第三方聚合器 athletedata、VitalTrends 在做）。短板在「最后一公里」：手机上怎么把 agent 接上、怎么把一次提问连同 context 一起送过去、agent 的提议怎么以一个按钮回到手机。

---

## 2. 你说的 personal agent 是什么

2026 年 8–10 月出现的新品类：**常驻云端、有自己的电脑和长期记忆、会按计划或事件自己开工的个人 agent**。和 ChatGPT、Claude 聊天的区别在于，它不是你问一句才答一句，而是一直在，定时或被触发后去做事，需要你时再回来找你。

| | Grok Bot（xAI） | Muse（Meta） | dots（OpenAI） | Claude Duet（Anthropic） |
| --- | --- | --- | --- | --- |
| 发布 | 2026-08-11 beta | 2026-09-08 | 2026-09-29 DevDay | 2026-10-21 研究预览 |
| 运行环境 | 账号级云电脑：浏览器、文件系统 `/workspace`、终端；同账号多个 Bot 共享 | 每用户独立 Secure VM + 浏览器 | 独立云电脑 + 虚拟浏览器（GPT-6 Astra） | 云端 VM + 浏览器（Opus 5.5） |
| 记忆 | 每个 Bot 独立记忆，名字、时区等少量事实共享，文件共享 | 跨对话记忆，可查看、编辑、要求忘记 | 官方未公开细节 | 继承 Claude 账号的记忆 |
| 主动性 | routines：定时，或由 Slack、邮件、GitHub、**webhook** 触发 | 后台长任务 | 后台追目标 | 每日简报，之后每几小时检查一次，需要时找你 |
| 接第三方数据 | Connect apps 目录；**Bot 可按 URL 添加目录外的 MCP server**（官方文档）；skill 由对话或演示生成 | 官方目录（需审核）；用户可让 Muse 建 **Custom Connector**（公开 API + 凭据，Meta 不审核） | 走 ChatGPT plugins（4,000+）；自定义 MCP 是否进 dot 官方未写明，第三方称 Settings › Plugins 里已装的 dot 都能用 | **继承 Claude 账号已有的连接器和 skills** |
| Apple 健康 | 无 | 有官方连接器，读哪些指标未公开 | 经 ChatGPT Health（iOS） | 经 Claude iOS 健康集成（beta） |
| 门槛 | X Premium 及以上、SuperGrok 或 Cursor 付费档 | 免费档 + $20 / $100；美国、加拿大 | ChatGPT Pro / Business Premium；Pro 不含欧盟、英国、瑞士 | 美区 Pro / Max 候补名单 |

### 对波吉意味着什么

**接入协议不用变。** 远程 MCP 仍然是主路：Grok Bot 可以直接按 URL 加波吉；Duet 自动继承 Claude 里加好的波吉连接器；dots 大概率继承 ChatGPT plugin。唯一例外是 Muse，个人只能走 Custom Connector（给它波吉的 REST 地址和一个只读 API key），正式进目录要等托管多用户和公司主体就绪。

**真正新的是「常驻」。** 它们会自己定时来读，所以波吉要提供的不只是「被问时的 context」：

1. **变化推送**：训练结束、记录体重时，波吉向用户登记的 webhook 发一条「有新训练 {recordID, version}」。Grok Bot 的 routine 原生支持 webhook 触发（`Authorization: Bearer <key>`），收到就开始复盘。其他家没有 webhook 入口时，退回定时轮询。
2. **增量读取**：「自上次读取后变了什么」。服务端已有 `cursor` 和 `list_changes`，包装成 `get_changes_since(cursor)`，常驻 agent 每次只读增量，不必每次拉完整 `get_context`。
3. **一份波吉 skill**：教 agent「每次练完怎么复盘、单位是什么、哪些不能写」。Grok Bot 的 skill 是对话生成的文字说明，Duet 继承 Claude skills，都可以从同一份 SKILL.md 来。
4. **长期记忆的分工**：这些 agent 会把「用户深蹲 PR 是多少」记进自己的记忆，时间久了会和波吉的真实记录不一致。skill 里要写明：数字以波吉为准，记忆只存偏好和结论。

**地区是硬限制。** 四家几乎都是美区优先，Apple 健康集成也都是美区。用户不在美国时，要先实测能不能开通。

## 2b. 承载这些 agent 的平台（连接器层）

| 平台 | 自定义远程 MCP | 手机上能否添加 | 备注 |
| --- | --- | --- | --- |
| **Claude** | free / Pro / Max / Team / Enterprise 都可加，free 限 1 个（官方帮助页） | 手机添加为 beta，官方建议在 web 或 Desktop 添加 | OAuth 可用 Claude 公开身份、自动注册或自带 client；Duet 继承 |
| **ChatGPT** | 开发者模式；官方帮助页写的是 Business / Enterprise / Edu，消费者档说法矛盾，**未核实** | 至少一家集成文档说必须在 web 完成；手机 App 内 `?q=` 不填充 | Apps SDK 已并入 Plugins；dots 走这里 |
| **Grok** | grok.com/connectors 支持（付费档）；API 文档只写 bearer，未提 OAuth | 未知 | Grok Bot 另有按 URL 加 MCP 的能力 |
| **Gemini** | Connected Apps › Add a custom app 填 URL；美区 18+ 个人账号 | web 添加，手机可用 | 有报道只在 Spark 任务里可用 |
| **Poke / OpenClaw** | 支持 | — | Poke 是 iMessage 里的 agent；OpenClaw 自托管，可直连本机 `/mcp` |
| **Apple** | App Intents 是唯一入口 | — | iOS 27 第三方聊天机器人扩展 Siri 仅为报道 |

### 共识与分歧

- **远程 MCP 已经是事实标准**。ChatGPT、Claude、Grok、Gemini、Poke、OpenClaw 都能接；Muse 个人用户只能走 Custom Connector。不需要为每家写 SDK。
- **没有一家能在手机上完成「添加连接器」**。都是 web / 桌面添加，手机复用。波吉 App 里的接入流程应该承认这一点：手机只负责生成码和展示状态，把「去电脑上贴 URL」做成一步可转交的动作。
- **预填链接不可靠**。ChatGPT 手机 App 内 `?q=` 不填充是开发者论坛确认的；`claude.ai/new?q=` 只有第三方工具提到，无官方文档。现在的 `AgentAsk.swift` 是「复制 + 打开」，方向对，但文案应把「粘贴」当主路径而不是兜底。
- **Agent Skills（SKILL.md）已是跨工具开放标准**（agentskills.io，2025-12 发布，30–40 个工具采用，含 Codex、Gemini CLI、OpenClaw）。`AGENT_PROTOCOL.md` 说「静态 Skill 不能替代实时接口」是对的，但 skill 和 MCP 是互补的：skill 写「怎么用波吉的工具、单位、写入规矩」，MCP 给实时数据。现在这段规矩藏在 `instructions` 和 `get_agent_contract` 里，只有已连上的 agent 才看得到。
- **MCP 规范 2026-07-28 变化大**（官方博客抓到）：取消 initialize 握手与 session id（波吉已无状态，影响小）；MRTR 取代服务端发起的 elicitation / sampling / roots；**DCR 弃用、改 CIMD**（波吉网关现在只做 DCR，这条会在一年内成为兼容问题）；HTTP+SSE 弃用；`tools/list` 带 `ttlMs` 缓存；Tasks 和 MCP Apps 成为正式扩展。需要核对 SDK 1.32 是否已含 2026-07-28，大概率要升 2.x。

---

## 3. 心率走 Apple 健康

**可以，而且已经大半做好了。** 手表端 `HKLiveWorkoutBuilder` 采集的心率样本会自动存进 Apple 健康。ChatGPT（Health）、Claude（iOS 健康集成）、Muse（Apple Health 连接器）都能读 Apple 健康，所以「这次训练平均心率、最高心率、静息心率、HRV、睡眠」这一层，波吉不用做任何事。

但只靠 Apple 健康有四个缺口：

1. **Apple 健康不知道动作和组。** 它只看到「一次传统力量训练 + 一条心率曲线」，agent 说不出「深蹲第 3 组心率到了 165，组间 90 秒只恢复到 130」。
2. **Grok Bot 读不到 Apple 健康。** 它没有健康连接器。
3. **常驻 agent 后台能否读到未证实。** ChatGPT 和 Claude 的健康数据都是 iOS App 在手机上授权读取的；dots、Duet 在云端凌晨跑 routine 时能不能拿到，官方都没说。另外都限美区。
4. **两条写入路径的元数据不一致。** 手机路径写入健康时带 `BojiTitle`、`BojiCompletedSets`、`BojiTotalVolumeKg`；手表接管的训练只带品牌名和记录编号（`ios/BojiWatch/WatchWorkoutManager.swift` 111 行）。

### 建议：两条路一起走

| 层 | 走哪里 | 要做什么 |
| --- | --- | --- |
| 原始心率曲线 | 只走 Apple 健康 | 不变，不进资料服务 |
| 对齐信息 | 波吉 MCP | `get_workout_progress` 输出每组的 `firstCompletedAt`。这个字段服务端已经存了，但 MCP 现在没返回。有了它，能读 Apple 健康的 agent 可以自己把心率对到组上 |
| 每组心率摘要（可选） | 波吉 MCP | 手机从 HealthKit 算出每组峰值心率、组间恢复，作为训练的可选字段同步。这样 Grok Bot 这类读不到 Apple 健康的也能拿到。需要改 strict 的 `workoutSchema`，与 `WATCH_TASK.md` 当时「心率不进资料服务」的约定相反，需要你决定 |
| 健康元数据 | Apple 健康 | 手表路径补齐与手机路径相同的元数据；可再加每组一个 `HKWorkoutEvent` 分段，但各家是否读分段未知，优先级低 |

---

## 4. 结论：现成方案有没有

**有，而且波吉已经做了正确的那一半。** 远程 MCP + OAuth 网关就是各家 personal agent 的「现成接入方案」，波吉不用再做别的协议。真正缺的是三件产品层面的事：

1. **没有连接器的 agent 怎么办**（Muse、消息类 agent、朋友随手用的任意聊天）：需要一个不依赖 MCP 的「通用 context 包」。
2. **有连接器但在手机上接不上**：需要把接入流程设计成「手机发起、电脑完成、手机确认」。
3. **接上以后 context 够不够、回得来不来**：需要 resources / prompts、MCP Apps 确认卡、更细的权限。

---

## 5. 发散：Agent 栏还能怎么做

核心定位不变：Agent 栏不是聊天，是「健身 context 的打包与交付台」。按 context 的流向分五段。

### A. 让 context 更完整（给什么）

**A1. 通用 context 包（Context Pack）** — 优先级最高，覆盖所有 agent。
一键生成一份结构化、带版本号的快照：目标与偏好、当前计划与今天的训练日、最近 N 次训练的逐组实际值、30 天体重、营养目标、个人纪录与估算 1RM、未完成的草稿数（提示「手机上还有 3 条没同步」）。三种出口：复制为 Markdown、系统分享面板（发给 Poke / WhatsApp 里的 Muse / 任何聊天）、MCP resource。每条记录带 `recordID@version`，agent 引用时能对上 `evidence`。这是对 Muse、Dot 类封闭 agent 唯一可行的路，也是 MCP 断线时的兜底。服务端已有 `taskContext()` 和导出接口，主要是加一个渲染层和手机入口。

**A2. 把模板和数据做成 MCP Resources / Prompts**
现在 5 条提问模板只存在于 `AgentAsk.swift`。注册成服务端 `prompts`（`review_week`、`plan_next_workout`、`review_workout(workoutID)`、`estimate_meals_today`）和 `resources`（`boji://profile`、`boji://plan/active`、`boji://workout/{id}`、`boji://context/today`），Claude / ChatGPT 的「+」菜单会直接列出来，用户不必再复制文字；App 里的「问」列表也改成从服务端拉，改模板不用发版。一份来源，三处使用（App、host 菜单、skill 文档）。

**A3. 现场 context（正在练的时候）**
`get_context` 给的是「历史」；健身房里 agent 最需要的是「此刻」：正在进行的训练、下一组是什么、上一组实际值与力竭指数、休息计时还剩几秒、当前器械、Watch 心率。加一个 `get_live_session` 或 resource `boji://session/current`。心率的走法见第 3 节。

**A4. 主观 context**
agent 给建议最缺的是「今天状态怎么样」：睡眠（HealthKit 可读）、酸痛部位、压力、时间预算（「今天只有 40 分钟」）。在 Agent 栏加一个 10 秒的「今天状态」快速记录（语音转文字或三个滑杆），进 `profile.todayNotes` 或独立 `checkin` 记录，`get_context` 自动带上。

**A5. Apple Health 作为第二通道**
ChatGPT、Claude、Muse 都已经读 Apple Health（见第 3 节）。波吉写入的训练元数据可以更丰富（动作列表、总组数、主要肌群写进 `HKMetadata`），这样即使用户没接 MCP，ChatGPT Health 里也能看到波吉的训练轮廓。反过来，把睡眠 / HRV / 步数读进 `get_context`（用户在设置里开关）。

### B. 让 agent 更容易接上（怎么接）

**B1. 按 agent 的接入卡片**
现在是一份通用说明。改成 ChatGPT / Claude / Grok / Gemini / OpenClaw 各一张卡：这家需要什么（URL、OAuth 还是 bearer、哪个档位）、在哪里贴、一条可以 AirDrop / 邮件给自己的「接入指令」（含 MCP 地址和十分钟连接码，不含长期令牌）。卡片按 `clients.lastSeenAt` 自动变成「已接入 · 2 分钟前使用」。

**B2. 「试一次」的真实校验**
接入卡上的按钮让服务端等待该 Agent 身份两分钟内的第一次 `get_context`，收到后手机显示「Claude 已读到你的资料（版本 N）」。现在用户只能靠「去聊天里问一句」自己判断，`CONNECT_YOUR_AGENT.md` 为此写了很长的解释。

**B3. 把「在电脑上完成」做成一步**
手机生成连接码后，提供「用 Handoff / 二维码在 Mac 上打开接入页」：Mac 浏览器打开一个本机或托管的页面，直接给出可复制的 URL 和各家 connectors 页面的深链接（`grok.com/connectors`、Claude 的 Customize › Connectors 等）。

### C. 让提问更顺（怎么问）

**C1. 诚实的预填**
主按钮改为「复制并打开」，文案明确「打开后粘贴」；ChatGPT 手机 App 不支持 `?q=` 已是事实。可以试 `chatgpt://` / `claude://` scheme（**未核实**，需在 Info.plist 登记 `LSApplicationQueriesSchemes` 后实测）。装了 App 时直接唤起 App，没装再走网页。

**C2. 提问带「锚点」而不是带正文**
模板里只放 `recordID` 和日期（现在已经这样做），正文让 agent 自己用 MCP 读。好处是不受链接长度限制，且 agent 永远读到最新版本。缺点是没接 MCP 的 agent 读不到，所以和 A1 配套：「复制提问」和「复制提问 + context 包」两个选项。

**C3. 回看页的提问入口**
`TRAINING_EXPERIENCE.md` 约定训练与饮食页内不放 Agent 控件，这条应该保留。但「训练结束后的回看页」是训练流程之外的一页，放一个「问 Agent 这次练得怎么样」（带 `workoutID`）不违背约定，而且是最自然的时刻。这是需要你拍板的点。

### D. 让结果回得来（怎么回）

**D1. MCP Apps 确认卡**
现在模板里反复写「先发给我看，我确认后再保存」，靠聊天文字确认。MCP Apps（Claude web / desktop、ChatGPT 已支持；Grok 未见支持）允许 `save_workout` 这类工具返回一张波吉渲染的卡片：计划的动作、组数、目标，一个「保存到波吉」按钮，点了才真正写入。这是把治理从「事后撤销」提前到「事前确认」，并且不需要用户离开聊天。

**D2. 提议态记录（不依赖 MCP Apps 的版本）**
agent 可以写 `status=proposed` 的训练或计划，手机 Agent 栏出现「Claude 提议了一次训练：接受 / 拒绝 / 看看」，接受后变 `planned`。对 Grok 这种没有 MCP Apps 的 host 同样有效；撤销机制已经有，只是把「先写后撤」改成「先提后批」。

**D3. 回到手机的通知**
APNs 需要付费账号（ROADMAP 已列）。过渡方案：App 回前台时用本地通知提示「有 2 条 Agent 提议待处理」；训练中用 Live Activity 显示 agent 的逐组反馈（`setFeedback` 已经有结构）。

### E. 治理与信任（让人敢开）

**E1. 按连接的权限范围**
OAuth 同意页现在是「读取 + 修改 + 交回结果」一揽子。改成三档：只读 / 可写训练与饮食 / 可改长期计划，写进 Agent 身份的 scope，`save_page` 遇到计划类 page 时校验。Agent 栏的接入列表显示每个 agent 的范围并可降级。

**E2. 读取日志（可选）**
动态只记写入。对隐私敏感的用户，提供「Claude 今天读了你 12 条记录」的汇总（不逐条），让「它看到了什么」可见。

**E3. 用 MRTR 做危险操作确认**
升到 2026-07-28 后，`replace_workout_exercise`、归档、改长期计划可以返回 `input_required`，由 host 弹出「确认替换？」，比在 instructions 里写「用户明确选择后再调用」可靠。

### F. 没有 MCP 的 agent 的退路

**F1. 分享即交付**：A1 的 context 包走系统分享面板，Poke（iMessage）、Muse（WhatsApp 入口）、任何聊天都能收。
**F2. 短时只读页面**：Muse 和 Grok Bot 都会自己开浏览器。给它们一个十分钟有效、签名的只读 URL（渲染 context 包的网页），不需要任何连接器就能读；写入仍然只走 MCP。风险是链接外泄，所以必须短时、只读、可在 Agent 栏撤销。

---

## 6. 建议的顺序

| 级别 | 做什么 | 为什么先 |
| --- | --- | --- |
| P0 | A1 通用 context 包（Markdown + 分享面板）；A2 服务端 resources / prompts；C1 预填文案与 scheme 实测 | 覆盖所有 agent，成本低，服务端为主 |
| P0 | 升级 MCP SDK 到含 2026-07-28 的版本，网关加 CIMD（保留 DCR 过渡） | DCR 弃用是明确的时间炸弹；现有无状态传输已经对齐 |
| 已完成（10-28） | `get_workout_progress` 输出每组 `firstCompletedAt` | 让 Apple 健康心率能对到组上 |
| 已完成（10-28） | 常驻 agent 三件套：变化 webhook（App「有新记录时通知 Agent」）、`get_changes_since`、`docs/skills/boji/SKILL.md` | 对应 Grok Bot routine、Duet / dots 的定时检查；细节见 `AGENT_PROTOCOL.md` |
| 暂缓 | 手表路径补齐健康元数据、每组心率摘要 | 按用户决定先不做 Apple Watch 部分 |
| P1 | B1 按 agent 接入卡 + B2 真实校验；D2 提议态记录；E1 权限范围 | 解决「接不上」「不敢开」 |
| P1 | D1 MCP Apps 确认卡（先 Claude，再 ChatGPT） | 把确认流程从聊天文字变成按钮 |
| P2 | A3 现场 context、A4 主观 check-in、A5 HealthKit 读入；C3 回看页入口（需拍板） | 提升建议质量 |
| 待定 | Muse 目录提交、Grok 连接器市场提交 | 需要托管多用户、公司主体、隐私政策先就绪 |

需要你决定的两件事：
1. 回看页能否放「问 Agent」入口（C3）。
2. 每组心率摘要是否进同步资料（第 3 节）。原始心率是否给 agent 已确定：可以，走 Apple 健康。

---

## 7. 来源

波吉仓库：`AGENT_PROTOCOL.md`、`CONNECT_YOUR_AGENT.md`、`ROADMAP.md`、`TASK_PLAN.md`、`TRAINING_EXPERIENCE.md`、`service/mcp.ts`、`service/agent-data.ts`、`service/public-gateway.ts`、`ios/Boji/AgentHub.swift`、`ios/Boji/AgentAsk.swift`。

官方页面（已抓取）：
- Anthropic 帮助中心「Use connectors」 https://support.claude.com/en/articles/11176164-use-connectors-to-extend-claude-s-capabilities
- MCP 2026-07-28 规范博客 https://blog.modelcontextprotocol.io/posts/2026-07-28/
- xAI Remote MCP Tools https://docs.x.ai/developers/tools/remote-mcp
- OpenAI Plugins 文档索引 https://developers.openai.com/apps-sdk
- Muse 开发者平台 https://platform.muse.ai/
- Google「Connect & manage custom apps for Gemini」 https://support.google.com/gemini/answer/17209137
- OpenAI「Launching Health in ChatGPT」 https://openai.com/index/health-in-chatgpt/

官方页面（10-28 补充）：
- Grok Bot 概览 https://docs.x.ai/grok-bot/overview
- Grok Bot 连接应用（按 URL 加 MCP） https://docs.x.ai/grok-bot/computer-and-apps
- Grok Bot skills 与 routines（webhook 触发） https://docs.x.ai/grok-bot/skills-routines-and-automations
- Meta「How Muse works with Connectors」 https://www.meta.com/help/artificial-intelligence/1687253048996149/
- OpenAI「Health in ChatGPT」 https://help.openai.com/en/articles/20001036-health-in-chatgpt
- Claude 宣布健康集成 https://x.com/claudeai/status/2013754136265621952
- Claude Duet 宣布 https://x.com/claudeai/status/2112984664256241837

二手报道（未逐条核实）：
- OpenAI dots https://techcrunch.com/2026/09/29/openai-launches-dots-its-bubbly-agentic-avatar/ ；https://venturebeat.com/technology/openai-launches-dots-always-on-ai-agent-coworkers-and-chatgpt-space-where-they-can-collaborate-with-human-teams
- dots 与 ChatGPT plugin 共用 https://ramadigital.id/en/blog/mcp-untuk-openai-dots ；https://www.marqeable.com/blog/connect-marqeable-mcp-to-openai-dots/
- Claude Duet https://techcrunch.com/2026/10/22/claude-duet-app-is-anthropics-bet-on-agents/
- 三家对比 https://www.betterclaw.io/blog/openai-dots-vs-meta-muse-vs-grok-bot ；https://www.taskade.com/blog/always-on-ai-agents
- Muse 工作方式 https://www.kdnuggets.com/meta-muse-explained-what-it-is-how-it-works-and-what-it-can-do ；https://appsformuse.com/connectors/apple-health
- Claude Apple 健康 https://www.macrumors.com/2026/01/22/claude-ai-adds-apple-health-connectivity/
- ChatGPT Health 数据类别 https://www.sonarhealth.co/blog/connect-apple-health-to-chatgpt/
- Meta Muse 发布 https://about.fb.com/news/2026/09/introducing-muse-personal-ai-agent/ ；https://techcrunch.com/2026/09/08/meta-debuts-its-muse-ai-agent-will-consumers-trust-it/
- Muse 连接器平台 https://stacktr.ee/blog/muse-connector-platform ；https://www.aiagentslibrary.com/blog/meta-muse-mcp/
- Grok 连接器 https://fast.io/resources/grok-connectors/ ；https://grok-bots.com/grok-bot-connectors
- Grok Bot https://composio.dev/content/guide-to-frok-bot ；https://keywordseverywhere.com/news/grok-updates/grok-bot/
- ChatGPT 开发者模式与 MCP https://hatchable.com/articles/how-to-add-an-mcp-server-to-chatgpt ；https://docs.customer.io/ai/mcp/chatgpt/ ；https://www.adspirer.com/blog/how-to-submit-chatgpt-app
- ChatGPT `?q=` 手机不生效 https://community.openai.com/t/support-custom-url-schemes-or-intent-handlers-to-trigger-specific-behaviors-in-the-chatgpt-mobile-app/1255168
- ChatGPT Health 美区全量 https://www.macrumors.com/2026/07/23/chatgpt-apple-health-integration/
- Claude 手机端连接器 https://dev.to/zhizhiarv/how-to-set-up-remote-mcp-on-claude-iosandroid-mobile-apps-3ce3
- Gemini 自定义 MCP https://www.usecarly.com/blog/gemini-mcp/
- MCP Apps https://workos.com/blog/2026-01-27-mcp-apps ；https://www.ayautomate.com/blog/mcp-apps
- Agent Skills 标准 https://www.noqta.tn/en/news/skill-md-open-standard-30-ai-coding-tools-adoption-2026 ；https://parallel.ai/articles/what-are-agent-skills
- OpenClaw https://www.mintmcp.com/blog/openclaw-works-architecture-skills-security ；https://github.com/VoltAgent/awesome-openclaw-skills
- Poke https://www.layer3labs.io/guides/poke-ai-explained ；https://theaiagentindex.com/agents/poke
- 健身类第三方 MCP https://github.com/athletedata-health/mcp ；https://vitaltrends.net/docs/mcp ；https://chatforest.com/guides/mcp-sports-fitness/
- Apple App Intents / iOS 27 扩展 https://developer.apple.com/videos/play/wwdc2026/240/ ；https://www.tomsguide.com/phones/iphones/beyond-chatgpt-ios-27-extensions-will-reportedly-allow-siri-to-use-google-gemini-and-claude
