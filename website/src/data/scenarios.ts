export const scenarios = [
  {
    name: ['Deload plan', '减载计划'],
    agent: 'Claude',
    trace: ['begin_external_task', 'save_workout'],
    args: ['taskID · deload', 'expectedVersion: 14'],
  },
  {
    name: ['Conflict guard', '冲突保护'],
    agent: 'Claude',
    trace: ['save_workout', 'get_record'],
    args: ['expectedVersion: 14', 'currentVersion: 15'],
  },
  {
    name: ['Webhook sync', '增量同步'],
    agent: 'Grok Bot / OpenClaw',
    trace: ['boji.records.updated', 'get_changes_since'],
    args: ['fromCursor: 412', 'cursor: 412'],
  },
];
