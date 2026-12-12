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
