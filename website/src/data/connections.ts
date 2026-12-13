import { repo } from '../lib/i18n';
export const demoMcpUrl = 'https://getboji.com/demo/mcp';
export const docker = 'git clone ' + repo + '.git\ncd boji\ndocker compose up -d';
export const mac = 'pnpm install --frozen-lockfile\npnpm build\npnpm install:mac --service-only';
export const pair = 'pnpm pair:qr http://your-mac.local:8787';
export const cliDemo =
  './boji workout next --demo\n./boji exercise history "杠铃深蹲" --demo\n./boji inbox list --provider codex';
export const desktop = (provider: string) =>
  'pnpm install:desktop --provider=' +
  provider +
  ' --scope=user\npnpm connection:check --provider=' +
  provider;
export const demoMcpBridge = JSON.stringify(
  {
    mcpServers: {
      'boji-demo': {
        command: 'npx',
        args: ['-y', 'mcp-remote', demoMcpUrl],
      },
    },
  },
  null,
  2,
);

export const demoPromptEn = `Help me try Boji — an open-source, local-first iPhone fitness workspace built for Personal Agents.
First connect to the public read-only Boji Demo MCP server (no auth required):
${demoMcpUrl}

Once connected, act as my personal strength coach and do 3 things:
1. Read my last 4 weeks of training context & history — review my squat and bench progression, fatigue notes, and mid-workout swaps;
2. Audit my weekly training volume by muscle group and PRs, highlighting plateaus or recovery gaps;
3. Check my body weight trend and recent meals (keeping nutrition-label actuals strictly separate from agent estimates), then suggest tomorrow's session & macro adjustments.`;

export const demoPromptZh = `请帮我体验 Boji（波吉）——一款开源、本地优先的 iPhone 健身记录与 Personal Agent 协作系统。
请先连接 Boji 公开只读试玩 MCP（无需登录认证）：
${demoMcpUrl}

连接后，请你像我的专属力量训练教练一样，帮我完成这 3 件事：
1. 读取我最近 4 周的训练上下文与历史记录，复盘深蹲和卧推的进步曲线、疲劳备注和练中换器械情况；
2. 按肌群审计我的周训练容量与 PR 进度，指出哪些肌群恢复充分、哪些需要护肩或减载；
3. 结合我近期的体重趋势与饮食记录（严格区分营养标签实测与估算来源），给我一份明天的单次训练与饮食微调建议。`;
export const remoteBridge = JSON.stringify(
  {
    mcpServers: {
      boji: {
        command: 'npx',
        args: ['-y', 'mcp-remote', 'https://getboji.com/boji/i/<invite>/mcp'],
      },
    },
  },
  null,
  2,
);
export const webhook = JSON.stringify(
  { event: 'boji.records.updated', fromCursor: 412, cursor: 418 },
  null,
  2,
);
