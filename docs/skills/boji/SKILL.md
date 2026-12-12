---
name: boji-fitness
description: 使用已连接的波吉 MCP 复盘训练与饮食记录。
---

## get_agent_contract

读取后端维护的工作流程、单位、模型分档和结果 JSON 规范。数据读取用 MCP，工作流程统一由服务提供。

`get_agent_contract({})`

## 用波吉安排下一练

先核对连接权限。Demo 直接读合成资料。正式外部任务按契约登记并交回结果，附记录 ID 与版本。只读连接不可修改资料。

调用 get_context 时按需传 view 和用户所在时区 timeZone。training 看全貌，next 查单次安排，today 查今天，review 对比最近两次同计划日，nutrition 查饮食，pending 查自己的待确认提案。旧服务改用默认上下文和 list_records。

模板、单次目标与完成实绩分开。未知值留空，辅助重量不算外部负重。修改前重新读取原记录。对现有单次安排使用 propose_workout_change，解释理由，保留已记录组和原计划。提案提交后等待用户确认，按同一训练 ID 查阅决定及实际执行结果。

在本地 Boji 仓库也可运行 ./boji --help。个人资料需选择已配对的桌面连接。./boji inbox --provider codex 可查看收件箱。

## 协作收件箱

授权连接用 list_requests 查询，无待办立即结束。用 get_request 核对上下文和 revision，再用 claim_request 领取，直接用返回的 task.id，切勿重复登记。仅按本轮 mode 提供建议或提交单次提案，新建草案使用新的 workoutID 和 baseVersion=0。用 finish_external_task 交回结果，有问题填 questions。定时执行由外部环境配置。
