# 自动接手验证接口

2026-12-19 上线到波吉资料服务。正式域名下路径加 /phone 前缀。仅允许已登录的 owner，拒绝 Agent 和 Worker。旧版「发送测试通知」行为不变。

## 发起验证

POST /v1/collaboration/checks 。两种请求选一种，同一操作重试使用相同 requestID 和相同内容。

已有绑定时，传入协作接收者和已绑定的通知编号。

```json
{"requestID":"unique-attempt-id","actorID":"recipient-id","hookID":"bound-hook-id"}
```

新建 Grok Bot 绑定时，使用 Grok 例行任务面板中的地址和授权标头。下面只展示格式。

```json
{"requestID":"unique-attempt-id","actorID":"recipient-id","grok":{"url":"https://api2.cursor.sh/example","authorization":"Authorization: Bearer EXAMPLE_ONLY"}}
```

- 仅支持本次验证过的 Grok Bot 主机。可粘贴完整 Authorization 标头、Bearer 值或裸密钥。用安全输入框，不在邀请、日志或分析事件中记录任何凭据。
- 先向用户说明会新增持久协作通知、产生一条可见的验证事项，并可能消耗外部 Agent 额度。新绑定复用波吉现有 Webhook 存储。验证未通过时，绑定仍存在，需要显式解绑或删除后再修改。不要在失败后自动新增第二个推送。
- 已有绑定、存在待领取事项或重复地址时拒绝快捷新建。暂停、权限不符也不能验证。同一接收者 30 秒内或已有验证排队、处理中时禁止重复发起。有效期 3 分钟。
- 成功返回 id、actorID、hookID、createdAt、expiresAt。此时仅表示已发起。重试原请求会返回原编号，继续查状态。

## 读取结果

GET /v1/collaboration/checks/{id} 。返回上述字段以及 state、verified、sentAt、claimedAt、finishedAt。sentAt 指开始推送时间。仅在 verified 为 true 且当前 actorID 和 hookID 均与目标相符时，展示本次通过时间。历史通过不能保证将来仍然在线。

| state | 含义 |
|---|---|
| queued / dispatched | 排队中或已尝试推送，仍未收到领取 |
| claimed | 指定接收者已领取 |
| verified | 同一连接、同一轮任务、有效期内交回匹配的随机回执 |
| mismatch / superseded | 回执不符或原始验证轮次已改变 |
| binding_changed / paused | 核对授权、通知绑定和协作状态 |
| cancelled / expired / failed | 本次结束，可按原因重试 |

## 接收端

例行任务订阅 boji.request.queued。事件给出 requestID、revision、deliveryID 和 sentAt。仅使用绑定的 MCP 连接。claim_request 的 id 使用事件 requestID，expectedRevision 使用 revision，幂等 requestID 使用 deliveryID。get_request 的 id 也使用事件 requestID。task.id 只用于工具所需的 taskID。

遇到自动接手验证，跳过训练数据读取。调用 finish_external_task，使用新的幂等编号。result.schemaVersion 为 1.0 字符串，summary 严格等于 PONG、一个空格、推送中的原始 deliveryID。questions、referencedRecordIDs、evidence 均为空数组。仅在聊天里回复没有效果。普通事项继续使用既有流程。

验证与常规协作走同一路径，只有验证事项使用随机 deliveryID。对照测试见 [agent-check.test.ts](../tests/agent-check.test.ts)。
