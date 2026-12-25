# 训练中的 Agent 回复

## 接入

波吉账号的所有者向 `POST /v1/agent/reply-invites` 发送 `{"provider":"grok"}` 或 `{"provider":"dot"}`。正式 App API 基址为 `https://getboji.com/phone`。返回的 `url` 为 `https://getboji.com/boji/i/…/mcp`。邀请 30 分钟内有效，授权成功后只能使用该资源对应的 OAuth 凭据。连接有效期 90 天，可撤销。

仅授权连接不会唤醒模型。使用以下方式之一配置接手。

- Grok Bot 建立单独的 Webhook 例行任务。所有者用 `POST /v1/agent/webhooks` 注册地址、密钥及 `kinds: ["collaboration"]`，再用 `POST /v1/collaboration/delivery` 绑定对应的 `actorID` 和 `hookID`。不要把密钥写到聊天里。
- ChatGPT Dot 连接后发现工具和事件。请用户指定在波吉收到训练求助时如何处理，由 Dot 订阅 `boji.request.queued`。服务验证签名回调地址的 challenge，并按有效期标记接收者。过期、退订后不保证继续通知。插件可见、OAuth 通过和事件订阅有效是三项独立检查。

## 回复与采纳

1. App 以所有者身份提交 `POST /v1/collaboration/requests`，指定接收者、问题和本次训练。需要提案时设置 `mode: "proposal"`。
2. 通知带有请求编号和轮次，训练内容仅在授权连接领取时返回。接收者调用 `boji_pickup`，可传入 `requestID` 和 `revision`。收到 `empty`、`stale` 或非运行状态时停止。重复领取运行中的请求复用任务。
3. 用领取结果里的 `taskID`、`baseVersion` 和中文 `summary` 调用 `boji_reply`。按需传入 `adjustment` 或 `question`。版本冲突时重新领取并核对已完成组。纯建议不能附带动作修改。
4. App 收到 `awaiting_approval` 后由用户核对，调用 `POST /v1/workout-proposals/:id/resolve`。收到对应记录版本的 `/v1/sync/receipts` 才能确认客户端保存。

回复专用连接只提供两个工具，不具备代用户采纳的权限。Grok 的独立聊天卡片授权使用不同权限和入口。旧的通用连接不会自动获得订阅，也不会自动变成回复专用连接。

## 排查顺序

比较请求的创建时间、`collaboration_dispatch` 的投递和返回时间、`collaboration_runs` 的领取和完成时间、提案的决定时间、`phone_receipts` 的版本与时间。HTTP 成功只能证明对方接收到了通知。App 何时出现提案须在客户端另外计时。
