# 协作回复标记

手机以 owner 身份调用 `GET /v1/collaboration/requests` 和 `GET /v1/collaboration/requests/{id}` 时，列表中的每条摘要和详情顶层均支持以下可选字段。新建和更新事项返回的 owner 摘要也使用相同格式。

| 字段 | 含义 |
| --- | --- |
| `workoutID` | 字符串，取自请求的 `context.workoutID`。未指定则省略，不从关联记录数组、标题或拟创建的下次训练推断。 |
| `latestAgentMessageID` | 数字，对应该事项最近一条有正文的 Agent 或执行端答复的 `messages[].id`。尚无答复则省略。 |

- 仅计入 `completed`、`needs_input` 和 `awaiting_approval` 消息。追问本身有内容就计入。忽略空白、系统兜底「本轮已结束」、进度、领取、失败和用户操作。
- owner 能查看该事项历次转交的记录，转交本身不改变回复标记。新接收者的权限仍限当前转交范围。Agent 和 worker 不增加上述顶层字段，原来获准查看的详情上下文仍然保留。无需变更 MCP 工具、Prompt 或数据库结构。
- 增量同步继续用 `cursor`，分页继续用 `nextBefore`。同一回复可能多次更新事项游标。建议按工作区与事项 ID 保存已读的消息 ID，用当前状态判断是否待处理，按事项去重。打开提案不代表用户已经作出决定。
- 标记不提供采纳授权。确认前刷新提案和训练版本。进度变化可触发重算或重新排队，训练结束后练中调整会过期。过期、拒绝、批准、撤销均保留原消息 ID。存在后续改动时撤销会被拒绝。
- 服务端当前逐组数据没有表示「已开始但尚未录入」的独立字段。手机在确认与撤销前还需核对本地进行中的组和未同步修改。跨设备无法单凭此标记识别未上传的操作。

定向回归命令为 `node --import tsx --test tests/collaboration-replies.test.ts`。

## 实时通知与接手耗时

协作通知独立调度，普通训练推送保留原有静默期。发送中到达的新事项在当轮结束后重新检查。失败重试按事项版本和尝试次数记录到期时间，新事项不会提前触发旧事项的失败重试。

外部自动化收到 `boji.request.queued` 后应先调用 `claim_request`。将通知的 `requestID` 映射到 `id`，`revision` 映射到 `expectedRevision`，`deliveryID` 映射到 `requestID`。领取失败不得开始推理。重复投递复用同一幂等键，也要按返回的 task.id 在执行端去重。领取成功后读取 `request.mode` 和 `request.question`，需要历史时再调 `get_request`。回写沿用同一 task.id。事件中的固定说明不携带问题和训练数据。外部平台是否执行这一流程需要独立核验。

所有者可在协作详情中按 revision 对照 dispatch 和 runs。dispatch 每次尝试提供 queued、sent、responded、httpStatus、firstRead。firstRead 表示授权连接在等待期间第一次调用详情或领取，不包括列收件箱。HTTP 返回时间与领取时间没有固定先后顺序。无响应时 httpStatus 为空。runs 的 claimed、finished 是服务端观察到的接手和结束时间。消息显示名、声明的提供商和 HTTP 2xx 都不能证明运行的底层模型。历史请求没有补录发送时间。
