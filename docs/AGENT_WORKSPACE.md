# 用自己的 Agent 安排下一次训练

在仓库根目录安装依赖后即可体验。Demo 每次启动都使用临时合成数据，退出时清理。个人资料查询复用 macOS 桌面 Agent 的钥匙串连接，需要资料服务已运行本版代码。CLI 默认输出 JSON。普通查询保持只读，新增的 inbox 命令只能在指定连接的协作范围内接手、回复或提交待确认的提案。个人服务会按既有规则记录访问。

```sh
./boji --help
./boji status --demo
./boji context --demo
./boji workout next --demo
./boji workout today --demo --time-zone Asia/Taipei
./boji workout review --demo
./boji exercise history "杠铃深蹲" --demo
./boji nutrition today --demo
./boji proposal list --demo
./boji changes --since 0 --demo
```

个人查询把 `--demo` 换成 `--provider codex` 或 `--provider claude`。先按[连接指南](../CONNECT_YOUR_AGENT.md)配对。不要在命令行传令牌。进程退出码 0 表示成功，1 表示连接或运行失败，2 表示参数或服务返回错误。遇到 `server_needs_context_views` 应升级所连接的资料服务。旧 MCP 客户端仍可按原方式读取完整上下文。

## 处理 App 发来的协作请求

先用 `./boji inbox list --provider codex` 检查自己的收件箱，空列表立即结束。选定事项后用 `./boji inbox show <id> --provider codex` 核对内容和版本，再用 `./boji inbox claim <id> --provider codex --request-id <唯一操作编号>` 原子领取。网络重试复用编号。使用返回的 task.id，不能重复调用 begin_external_task。通过 get_request 核对该事项的决定。数据权限与对话可见性分别判断。

## 先用一条单次安排验证

在只读 Demo 里问自己的 Agent “下次高位下拉安排几组？常规模板几组？这次调整会改掉以后的计划吗？” 预期为 3 组、4 组，仅本次。Demo 不开放任务及写入工具。

在个人工作区中，对于从外部开始的独立任务，Agent 先读 `get_agent_contract`，按授权通过 `begin_external_task` 登记任务，以 `finish_external_task` 交回结果和证据版本。写入仍走 MCP。确认来源、日期和计划日，用户授权后才能安排。

1. 读取 `get_context({view:"training",timeZone:"Asia/Taipei",taskID})`。查 `snapshot.ongoing`、`latest`、`next`。日期按用户时区，CLI 默认取本机时区，服务默认 Asia/Shanghai。next 只返回今天及以后的单次安排，空值不能推断没有常规模板。
2. 没有单次记录时，先向用户展示方案，确认后用 `save_workout` 新建 planned，保留 planID、planDayID、planVersion、sourceExerciseIndex，目标写入 targets，实际组尚未完成。已有单次记录时用 get_record 读最新版本，调用 propose_workout_change 提交完整调整和理由。原始组 ID 保持稳定。更改长期计划需要单独确认。
3. 用户可从训练页或 Agent 页核对安排，在手机采纳或忽略。冲突时重新读取并提议。手机端发现调整会覆盖已记录组时会中止采纳。Agent 整条保存也会拒绝改写这些组。用户明确提供纠正值时可用 update_training_set 单独更正该组。提案登记成功仅表示服务已收件。通过 training 的 pending 和 decisions 查看本连接的提案，拒绝不会生成训练修改。手机回执另用 get_phone_delivery（仅当连接具备此工具）。
4. 日期到达后从训练页开始单次训练，沿用同一个记录编号。练完后用 review 查看最新完成与上次同计划日训练，通过 get_workout_progress 核对具体编号。区分计划组数、实际完成和明确跳过。跨 Agent 只共享获授权的训练资料。若调整原因需要交接，经用户同意写入本次训练 notes，避免将私人任务对话复制过去。

## 数据口径

| get_context 的 view | snapshot 中的内容 |
|---|---|
| training | 目标、偏好、主计划、最近完成、进行中、下一条安排、提案状态 |
| next | 最早的单次安排和候选总数，多条时再调 list_records 核对 |
| today | 当地日期的前 10 条训练及总数 |
| review | 最近完成的有效训练、上一次同一计划日的执行情况、近期决定 |
| nutrition | 目标与已吃营养小计，分开未知和估算，计划吃与候选不计入 |
| pending | 本 Agent 最近最多 100 条待确认训练提案 |

默认 get_context 仍含原有资料，近期记录按发生时间排序。增量读取继续按变更顺序分页。精简视图省略未授权类别，只含已同步资料。history 名称与独立自定义动作重名时，优先保留自定义历史，指定标准 ID 查询内置动作。辅助重量保留在组记录中，不作为外加负重计算容量、最大重量和估算 1RM。

## 判断有没有用

优先看同一条训练能否从提议走到执行、复盘，再被另一个获授权的 Agent 接手。首次测试可以让两个不同的客户端分别安排和复盘，检查以下结果。

- 训练页显示单次调整，长期模板仍是 4 组。未采纳和已拒绝的建议不改变原安排。
- 手机从这条安排开练，显示 3 组，只完成 2 组。复盘能区分未完成与主动跳过的组。
- 撤销提议方连接后，另一连接按授权读到同一个训练编号和实际 2 组。它只应依据用户同意共享的记录解释原因。
- 真实试用再观察 14 天内能走完上述训练流程的人数、第二次重复使用的人数，以及是否发生过非预期的实绩变更。模拟器结果只能说明功能可用。

## 本地验收

`npm test` 包含 Streamable HTTP 与桌面 stdio 桥接的双身份交接测试。Swift 逻辑用 `python3 scripts/validate-plan-logic.py` 和 `python3 scripts/validate-workout-logic.py`。在装有 Xcode、iOS 27.0 和 iPhone 17 模拟器类型的 Mac 上，可运行 `node --import tsx scripts/validate-agent-handoff.ts`。可以用 BOJI_TEST_RUNTIME 和 BOJI_TEST_DEVICE 指定其他已安装的模拟器类型。测试创建新的模拟器、临时资料库和本机服务，退出时清理。它覆盖协议和 App 操作，不评估外部模型的决策能力。
