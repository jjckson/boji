# 连接我的电脑

本版在托管服务上运行。手机和电脑各自通过 HTTPS 连接波吉，Mac 无需监听入站端口。手机不需要加入家庭网络。能否通过国内蜂窝网络稳定访问波吉，以及电脑能否使用对应模型服务，须分别验证。

## 手机与 Mac

1. 用 macOS 14 以上的 Mac，安装 Node.js 24.15 以上及所需平台的 CLI，先在终端登录。项目安装依赖后运行 `pnpm computer:install`。此版本是本地开发构建，未做分发公证。
2. 从「应用程序」或菜单栏打开波吉助手，在手机 Personal Agent 右上角点扫一扫，扫描二维码。核对两端六位号码，保留想使用的 Agent，点确认连接。每个平台使用独立凭据。手机等到电脑上报心跳后显示已连接。
3. 追加平台时，在同一台已配对 Mac 上准备好对应 CLI，打开手机 Personal Agent → 管理。点电脑名称下的 Logo，再点「确认连接」。可以一次多选。新增平台在确认前收不到训练问题。电脑必须在线，且至少有一个有效的原连接。换电脑或所有授权均已撤销时重新扫码。
4. 训练中右滑动作卡，选择接手平台后提问。仅当前训练可用，采纳仍需本人操作。请让电脑保持登录、联网、唤醒。
5. 关闭窗口不影响接手。安装脚本把应用装在用户的 ~/Applications，写入用户的 LaunchAgents/com.boji.computer.login.plist，在登录 macOS 时以后台方式打开。手动退出会停止接手。运行 `pnpm computer:disable-login` 取消登录自启。重新配对前可从菜单栏移除本机连接，另在手机上撤销旧连接。

## Mac 执行端

- 先安装命令行工具并完成平台登录。仅有桌面应用可能无法接手。可以在本机用 `BOJI_<平台大写 ID>_PATH` 指定可执行文件的绝对路径，Antigravity 使用 `BOJI_AGY_PATH`。
- `pnpm computer doctor` 只检查本地启动条件。部分平台可在未登录时创建空会话，检测通过不能保证登录、额度、网络和模型输出。首次发送前先核对平台和本机默认模型。
- 原生适配有 Codex、Antigravity 和 Claude Code。Pi 使用 RPC。Claude Code Router 需额外设置本机的 `BOJI_CCR_CLAUDE_PROFILE`，明确使用哪个配置。
- ACP 适配包括 Cursor、GitHub Copilot、OpenCode、Kimi、Qwen Code、DeepSeek Harness、Gemini CLI、Grok Build、Amp 和 Factory Droid。可执行文件和参数见 [computer-acp.ts](../worker/computer-acp.ts)。Grokbot 仍使用独立的授权通道。不可按 Cursor 同名推断旧账号身份。
- 发现阶段会尝试建立空会话。处理训练问题时不向 ACP 提供文件、终端或 MCP 服务，拒绝权限请求，收到工具调用通知即停止。各 CLI 可能有自己的工具、插件或模型设置，使用前需核对，协议限制不能保证操作系统级隔离。
- `pnpm computer pair` 检测可执行文件，显示一张二维码和核对码。手机授权后，在 macOS 钥匙串 com.boji.computer.v1 存储新连接，并在当前进程开始接手。已有配置时拒绝覆盖。需重新打开时用 `pnpm computer run`。单独使用命令行不安装登录项，退出进程、合盖休眠或断网都会影响接手。
- 开发环境显式设置 BOJI_SERVICE_URL 指向已部署本次接口的服务。默认 https://getboji.com/phone，仅本机回环允许 HTTP。自动化测试可设 BOJI_COMPUTER_CONFIG 指向独立文件，独占创建、权限 0600。不得将凭据文件加入版本库。
- 旧的 install:mac 仍用于原有流程，和本入口分开。使用正式域名前需确认对应后端已发布。

## 扫码契约

所有路径相对手机已登录的 API 基址。不要使用二维码中的地址切换服务，禁止记录配对响应正文。

| 路径 | 调用者 | 请求与结果 |
| --- | --- | --- |
| POST /v1/computers/start | Mac | name、providers（见 [平台列表](../service/computer-contract.ts)），返回 code、deviceKey、check、expiresAt、url |
| GET /v1/computers/offers | 手机 owner | 触发本账号在线 Mac 检查，返回待选平台、电脑名和编号 |
| POST /v1/computers/offer | 已配对 Mac | 仅提交 providers，服务从原凭据确定账号与名称，产生短期授权会话 |
| POST /v1/computers/preview | 手机 owner | 只传 code，返回设备名、核对码、可选平台、scope 和失效时间 |
| POST /v1/computers/approve | 手机 owner | 本人确认后传 code、check、providers 子集及 scope 为 live_workout_only |
| POST /v1/computers/status | 授权手机 | 只传 code，返回已兑换的平台、心跳及登录就绪状态，不含凭据 |
| POST /v1/computers/poll | Mac | 原 code 与 deviceKey，初次每两秒、追加每四秒查询。pending 或 paired，后者返回各自独立的 devices |

二维码格式为 `boji://computer?code=<43位base64url>`，仅包含公开编号。核对两端显示的六位数字，无需输入。二维码五分钟失效，待授权会话只存于单个服务进程。重启会使待确认的二维码失效，已配对的电脑可再次发起追加。多实例上线前需共享会话与发现状态，或保证同一账号的手机和电脑访问同一进程。完成配对的设备凭据持久保存在账号库，支持原设备同一会话重试，不能跨账号抢占已批准会话。

## 请求与回传

- 手机沿用 /v1/collaboration/capabilities，按 computerProvider 展示设备下的 Agent。取其 id 作为 assignedActorID。向 /v1/collaboration/requests 发送当前训练 ID、版本、问题与 mode。advice 仅建议或追问，proposal 可提交待确认提案。建议始终附 sentAt 和明确的 timeBudget.leaveAt。
- 电脑使用自己的 bearer，调用 /v1/computers/ 下的 heartbeat、claim、lease、finish、fail，通过 GET updates 收取 SSE 提醒，断开时轮询。提醒不含训练内容。普通 worker、MCP、全库读取与用户采纳接口不接受这类凭据。调用 /v1/clients/:id/revoke 可单独撤销对应平台。
- 电脑端向选定 CLI 的标准输入传送当前训练精简快照、问题和同接收者当前轮的有限讨论。模型不接收波吉令牌。CLI 可能把数据传给对应模型提供商，运行需用户本人有权使用该服务。独立进程和工具限制不等同于完全隔离的操作系统环境。
- Codex 固定请求 Luna。Antigravity 使用本机默认模型，通过 [官方 stream-json 接口](https://antigravity.google/docs/cli/headless/) 收发。模型只给文字、追问、选择限时删组候选或指定余组目标重量。服务器依据最新进度重新校验，用户批准后才保存。自由输入只有在提案模式、未提供显式预算、开头明确写出「只剩 N 分钟」等受支持句式时才补全预算。客户端仍需正确选择 mode。
- 设备心跳约 10 秒，30 秒无心跳视为离线。任务每 5 秒续租，租约 45 秒，单次执行限时 120 秒，练中请求最长保留 20 分钟。异常不自动换平台。网络重试复用交回编号。写入训练成功后，仍需对应设备版本的保存回执才算手机已落盘。

## 验证

`node --import tsx --test --test-concurrency=1 tests/computers.test.ts tests/computer-adapters.test.ts` 覆盖模拟手机授权、免扫码追加、平台协议、账号隔离、撤权、限时训练、断线重试与提案确认。使用真实本机 HTTP 与 SSE、独立模拟 CLI 进程。另需真机验证扫码、钥匙串、跨网、各模型的真实输出、合盖恢复及版本回执。
