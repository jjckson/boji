# 把波吉接入自己的 Agent

手机与 Agent 必须访问**同一份资料服务**。手机先把记录同步到服务，Agent 再通过 MCP 读取；仅在手机看到“已配对”，不代表记录已经上传，也不代表当前聊天已经装好了波吉工具。

## 是否必须租服务器

不必。资料服务是必需的，但可以运行在你自己的 Mac 上。

| 使用方式 | 资料服务在哪里 | 需要什么 | 当前限制 |
| --- | --- | --- | --- |
| iPhone + 同一网络里的 Mac Codex / Claude | 自己的 Mac | Mac 开机联网、手机允许本地网络、桌面 MCP 配置 | Mac 休眠、断网时无法同步；手机修改保留本地 |
| 远程 Agent 访问 Mac 上的资料 | Mac + 公网 HTTPS MCP 网关 | 域名、有效证书、OAuth 和可靠隧道 | Mac 仍需在线；现有公网网关只开放 MCP/OAuth，不提供手机同步 API |
| 手机离开家也能同步，Agent 随时读取 | 常驻的 HTTPS 资料服务器 | 部署完整资料服务、私有存储、备份、身份验证及经过验收的迁移 | 属于后续部署选择；本次没有把真实资料迁到云端 |

当前代码是一个个人工作区。不要把多个陌生用户配到同一个后台；目前没有完成面向公众的账号隔离、注册和托管服务。让其他人试用时，应分别部署各自的私人资料服务。

## 面向普通用户发布时的接入目标

推荐流程是：安装正式 App → 登录自己的账户 → 在自己的 Agent 添加统一 HTTPS MCP 地址 → OAuth 授权自己的工作区 → 完成一条测试笔记的双向同步。此时运营方需要维护常驻服务器、每个用户的数据隔离、备份和授权撤销。

这部分多人托管和正式分发尚未完成；已有 OAuth 网关仍是个人工作区入口。下面是现在实际可执行的私人 Mac 接入流程。

## 新用户：先在自己的 Mac 接通

下面命令在自己克隆的波吉项目目录执行。需要 Xcode、Node.js 24.15+、pnpm。iOS App 目前需要开发签名安装；还没有完成 App Store / TestFlight 新用户分发。

```sh
pnpm install --frozen-lockfile
pnpm build
pnpm test
pnpm install:mac --service-only
```

这会安装资料服务，登录 Mac 后自动启动。`--service-only` 不要求安装或登录 Codex；适用于用户已经有自己的 Agent 的情况。若要使用 App 发起的后台 Codex 任务，可改用 `pnpm install:mac` 并登录自己的 Codex。外部 Agent 直接使用 MCP 时不必再让 worker 重复执行任务。

1. 用 Xcode 打开 `ios/Boji.xcodeproj`，选择自己的签名团队和 iPhone，安装波吉。请使用自己的签名；仓库中已有的团队不是公共分发凭据。
2. 在 Mac 运行 `scutil --get LocalHostName`。本地 Debug 服务地址是 `http://输出的主机名.local:8787`；不能在手机填 `localhost`，那会指向手机自己。正式在线服务使用 HTTPS。
3. 运行 `pnpm pair owner`，在手机“我的 → 设置与同步 → 资料同步”填写地址和一次性配对码。配对码十分钟有效、只用一次，不要分享长期令牌。
4. 手机允许本地网络访问，等待显示“已同步到资料服务”。若还有“修改尚未同步”，先解决连接或冲突，再让 Agent 读取。

新版也可运行 `pnpm pair:qr https://你的资料服务域名`，或在本地 Debug 使用 `pnpm pair:qr http://你的Mac名称.local:8787`。在手机资料同步设置选择扫码，核对域名、服务名称和到期时间后确认。手机必须能访问这个资料服务；二维码不会让只开放 MCP 的公网网关自动支持手机同步。手动配对入口保留，同一新版手机在邀请到期前可重试丢失的配对响应。

已有资料的手机不能直接切换到空后台。先备份并核对迁移，保留待同步队列；不要通过卸载 App 清理错误或绕过切换保护。

## 连接自己的 Codex 或 Claude

### 本机 Codex

```sh
pnpm install:desktop --provider=codex --scope=user
pnpm connection:check --provider=codex
```

配置保存到用户的 Codex 配置，凭据保存在 Mac 钥匙串。`connection:check` 会实际连接 MCP 并读取后台上下文，只输出连接状态，不打印令牌。它不能替代手机待同步队列检查，也不能证明一个尚未刷新的旧聊天已经加载工具。

在 Codex 的 MCP 设置刷新连接；如果当前聊天没有出现波吉工具，关闭并重新打开该聊天，或新开聊天。配置后的实际使用以目标聊天能成功调用 `boji.get_context` 为准。

### 本机 Claude Code

先安装并登录自己的 Claude Code，再运行：

```sh
pnpm install:desktop --provider=claude --scope=user
pnpm connection:check --provider=claude
```

脚本使用 Claude Code 的 MCP 配置接口。Claude Desktop 使用不同的配置文件；安装脚本会生成 `connectors/claude-desktop.json` 作为合并参考，不能据此声称 Desktop 已自动连接。合并时保留其他 MCP 配置，并重启或刷新对应客户端。

### 其他支持远程 MCP 的 Agent

最简单的方式是在 App「Agent › 邀请 Agent」生成一个一次性邀请地址。支持远程 OAuth MCP 的云端 Agent（如 ChatGPT、Claude 网页版）可直接添加完整 `/boji/i/…/mcp` 地址；原生 HTTP MCP 缺少 OAuth 弹窗的本地 IDE/CLI Agent（如 Cursor、Antigravity、Claude Desktop 等）可用 `npx -y mcp-remote <完整邀请 URL>` 自动拉起浏览器授权。无需输入配对码，授权页会直接显示你的波吉账户，手机同时弹出确认，核对账户与权限后点「确认连接」即可。邀请只能用一次。只支持不登录地址的 Agent（比如 Grok Bot）用「生成链接」，首次使用时手机同样会弹出确认。两种都可以选只读和开放哪些资料，也都能随时撤销。前提是资料服务有公网 HTTPS 入口（托管服务的 Agent 网关，或 Mac 上运行 `pnpm install:public`）。

远程客户端需要能访问的 HTTPS MCP 地址和匹配的授权方式。现有本地 `/mcp` 使用 Bearer 凭据；现有公网网关提供 OAuth。配对后的授权范围由手机确认；当前可用工具和参数可通过 MCP 的 `tools/list` 查询。不要把本机 `127.0.0.1` 地址交给云端 Agent，也不要把手机配对码当成永久 MCP 令牌。

公网部署方式见 `DEPLOYMENT.md`。其中的历史域名属于原部署，不能当作新用户共享入口；要先验证自己的 HTTPS、OAuth 和后台连接。新用户不应被要求把资料配进别人的单用户数据库。

## 先体验一次训练调整

只读 Demo 中可以问“下次高位下拉安排几组，常规模板几组？”本地也可运行 `./boji workout next --demo`。个人工作区按[训练交接指南](docs/AGENT_WORKSPACE.md)验证单次提案、手机采纳、实际训练与下一次读取。连接或写回异常时，再用下面的独立笔记排查。

## 用测试笔记排查同步

在手机“我的 → 记录 → 笔记 → 写笔记”新建：

- 标题：`我的双向同步测试`
- 正文：`这条内容由手机写入。`

保存，确认“设置 → 资料同步”显示同步完成。然后在**已经接入波吉 MCP 的聊天**发送：

> 请用波吉 MCP 查找标题为“我的双向同步测试”的笔记，读出正文和记录版本。然后只把这条测试笔记的正文改为“Agent 已读到手机记录，并完成回写。”，保留其他字段，把结果交回波吉。不要修改我的训练或饮食。

正确的 Agent 流程是：`begin_external_task` 登记请求 → `get_context` / `list_records` / `get_record` 读取最新版本 → `save_page` 带 `expectedVersion` 和新的 `requestID` 保存 → `finish_external_task` 交回结果。目标是笔记时不需要修改任何训练组。

如需确认修改已在手机落盘，让 Agent 再调用 `get_phone_delivery`，提供测试笔记的 recordID 和刚保存的 version；指定设备时还提供 deviceID。`serverSaved` 仅证明后台已提交，只有对应设备的 `phone_saved` 才证明 App 上报该版本保存成功。没有回执、设备列表为空或 `unsupported` 时，应报告尚未确认；回执也不等于用户已阅读。

保持 App 在前台，退出笔记编辑页再重新打开。应看到 Agent 新正文；此步骤不点“立即同步”，用来体验后台通知触发刷新。编辑页不会静默覆盖正在输入的草稿。最后可在笔记的“记录选项”中归档测试笔记。

再体验真实训练读取：

> 请用波吉 MCP 读取最近一次训练的实际完成进度，逐组列出动作、重量、次数和力竭指数，注明记录版本与读取时间。未知值写“未填写”，不能把计划目标当成实际完成。

修改后能在手机与 Agent 两端读到同一条记录、同一版本，才算接通。截图、本地数据库查询或只返回“配对成功”都不能替代这一步。

## 状态应该怎么理解

| 手机提示 | 含义 |
| --- | --- |
| 资料服务已配对 | 本机保存了访问凭据，当前连接仍可能中断 |
| 已配对 · 尚未完成首次同步 | 这次启动尚无完整同步成功确认 |
| 已保存本机 · N 条修改尚未同步 | 修改安全保存在手机，Agent 还不能依赖这些修改 |
| 已同步到资料服务 | 本次同步已确认完成，当前没有待上传操作或冲突 |
| 连接中断 · 本地记录可用 | 连接失败，仍可继续在手机记录 |
| 修改需要合并 | 两端同时修改，需要先选择保留或合并的版本 |
| 本机已保存 · 回执待重试 | 资料已在手机保存，回执发送失败；重启后也可继续补传 |
| 本机保存回执已送达资料服务 | 本机已应用版本的回执已交回，不代表所有在线冲突版本都已应用 |
| 服务器暂不支持手机保存回执 | 保留原同步能力，无法通过旧服务确认这项回执 |

当前自动同步在 App 前台运行。锁屏或被系统挂起时不保证即时上传，回到前台后会继续；不要把“后台服务在运行”与“iOS App 能永久后台运行”混为一谈。

## 开发者重复验收

仅在专用测试模拟器运行故障场景：

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
BOJI_PLAN_SIMULATOR_ID=专用模拟器UDID pnpm validate:sync-ui
```

已完成配对且有私人备份的真机可运行：

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
BOJI_PHYSICAL_DEVICE_ID=自己的设备UDID pnpm validate:sync-ui --physical
```

真机验收创建独立测试笔记，由桌面 MCP 读出手机正文并回写，再验证无需手动同步即可收到；结束后归档测试笔记。不会改写真实训练或饮食。测试辅助端口只在验收期间运行，需随机验证令牌；结束后关闭。若免费开发签名的应用数量限制阻止安装测试运行器，使用上方手机与 Agent 的现场流程验收，并把自动运行器受阻与现场通过分别记录。

Codex 的传输方式、用户/项目配置与认证能力已按 [OpenAI Docs](https://developers.openai.com/codex/mcp) 核对；是否已在当前聊天生效仍以实际工具调用为准。
