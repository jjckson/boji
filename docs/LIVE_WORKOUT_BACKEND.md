# 练中调整与自动复盘接口

本地实现，2026-12-16。iOS 右滑引用组后，发送未改写的「只剩 20 分钟」快捷问题时会向支持该能力的服务提交 timeBudget。自动复盘设置仍需通过接口配置。需要同时更新资料服务和执行端。用户确认后才修改训练。本次未开通平台模型、外部云端触发器或付费服务。

## 手机发起限时训练

GET /v1/collaboration/capabilities 返回 liveWorkout 为 true 时支持以下能力。手机使用 owner 身份，先同步训练。可选 POST /v1/collaboration/preview 只计算候选，不产生协作任务，不调用模型。下面的时间应替换为点击时刻加可用分钟数，重试时保留原截止时间。

```json
{
  "workoutID":"w","baseVersion":1,
  "timeBudget":{
    "leaveAt":"2026-12-16T18:20:00+08:00",
    "setSeconds":90,"restSeconds":180,"switchSeconds":240,
    "priorityExerciseIDs":["lat","row"]
  }
}
```

正式发给选定的 Agent 时沿用 POST /v1/collaboration/requests。把上面同一份 timeBudget 放进 context，训练版本使用 recordVersion。仅适用于进行中的训练。建议用户明确选择调整或只读建议。截止时间同时限制领取、提交与采纳。服务端不从自由文字猜测离场时间。

```json
{
  "requestID":"req-1","assignedActorID":"agent-1","mode":"proposal",
  "source":"workout_editor","prompt":"只剩 20 分钟，优先下拉和划船。",
  "context":{"workoutID":"w","recordVersion":1,"exerciseID":"lat","setID":"s2",
    "timeZone":"Asia/Taipei","timeBudget":{"leaveAt":"2026-12-16T18:20:00+08:00",
      "setSeconds":90,"restSeconds":180,"switchSeconds":240,"priorityExerciseIDs":["lat","row"]}}
}
```

- 默认每组 60 秒、组间 120 秒、换器械 120 秒，均为估算。动作内用休息时长，动作间用换器械和休息的较大值，最后一组后不加休息。可用 restUntil 指定当前休息结束时刻。计时目标优先，缺少时长的有氧或计时动作记入 unknownExerciseIDs，保留时不宣称能按时完成。
- priority 先尽量保留优先动作，balanced 轮流分配，候选相同时去重。都不重新排序。优先级是偏好，不能保证所有优先动作均可保留。手填组必须保留。无候选时比较 estimateSeconds 与 availableSeconds，区分原计划可完成、时长未知或没有可行方案。不要将空列表当成已调整。
- 限时提案仅能移除未填写组。示例在下拉剩 2 组、划船和弯举各剩 3 组的情况下，优先方案保留下拉 2 组和划船 2 组，估算 960 秒。这个结果依赖上例估算参数。
- 采纳沿用 POST /v1/workout-proposals/{id}/resolve。发送最新 expectedVersion、decision、requestID。version_conflict 先刷新，budget_exceeded 需重新评估剩余时间，失效的提案不可继续套用。不要代填 skipped，不要绕过采纳直接保存。
- 本次估时运行在资料服务。尚未接入手机离线计算、个人历史耗时学习或真机提醒。

## Agent 领取和精简交回

通过 get_agent_contract 的 workflow.liveWorkout 检查支持情况。外部 Agent 领取后，用 get_context 的 view=live 和 taskID 获取 snapshot。仅限当前接收者和当前任务。只读连接走原有文字答复。需要更多历史和讨论时按授权用 get_request、get_record 等补读。

```sh
./boji inbox claim REQUEST_ID --provider codex
./boji inbox brief REQUEST_ID --provider codex
./boji inbox respond REQUEST_ID --provider codex --stdin < response.json
```

其中 REQUEST_ID 是协作事项编号，下面 requestID 是本次操作的独立重试编号。网络重试沿用完全相同的请求体。更改内容需新编号。动作之间可重用组编号，必须同时指定动作和组。

```json
{
  "taskID":"task-1","requestID":"operation-1","workoutID":"w","baseVersion":1,
  "summary":"今天优先完成下拉和划船，减少换器械时间。",
  "adjustment":{"action":"trim","omit":[{"exerciseID":"row","setIDs":["s2"]},{"exerciseID":"curl","setIDs":["s0","s1","s2"]}]}
}
```

普通非限时事项也支持 weight（exerciseID、weightKg）和 swap（exerciseID、catalogID）。仅对未填写部分生效。新器械不沿用旧重量。swap 使用动作库同类替代候选。

MCP 调用 propose_workout_change 时，把 adjustment 放在 data 中，同层加 request（协作事项编号）与 finish。外部 Agent 用 finish=true 原子提交提案与任务结果，成功后不要再调用 finish_external_task。Worker 用 finish=false，原有执行端负责交回。精简回执的 proposal.data 为 null，完整差异由手机或 get_request 在待确认状态读取。旧版完整提案接口保持原有交回方式。

## 自动复盘

GET /v1/collaboration/review-policy 仅 owner 可查看，初始 revision 为 0，policy 为 null。PUT 同一路径，expectedRevision 取最新 revision。关闭时传 policy 为 null。更改或关闭设置取消原接收者未完成的自动复盘。撤销连接后清除对应设置。已有 followup Webhook 与此设置互斥。

```json
{"expectedRevision":0,"policy":{"assignedActorID":"agent-1","mode":"advice","timeZone":"Asia/Taipei"}}
```

- advice 只给建议。proposal 可为下次训练提交单次草案，仍需手机确认。
- 仅处理启用后由手机保存、近 48 小时内完成且至少一组有效实绩的训练。同一训练最多自动派发一次。暂停时不派发，未开启时不追溯历史。复盘创建失败不会阻止保存，lastError 提供最近一次失败信息。
- Mac 按练中事项优先领取，不中断正在执行的任务。外部连接仍需可用的接手机制。排队不等于已回复。

## 验证

运行 npm run build、npm test。单独验证使用 node --import tsx --test tests/live-workout.test.ts。测试使用临时合成数据和真实服务代码，Agent 决策及手机交互由脚本代替。
