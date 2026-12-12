export interface BrandLogo {
  id: string;
  name: string;
  src: string;
  tag: [string, string];
  darkBg?: boolean;
}

export const agentBrands: BrandLogo[] = [
  { id: 'claude', name: 'Claude', src: '/assets/brands/claude.png', tag: ['OAuth MCP', 'OAuth 远程'] },
  { id: 'chatgpt', name: 'ChatGPT', src: '/assets/brands/chatgpt.png', tag: ['OAuth MCP', 'OAuth 远程'], darkBg: true },
  { id: 'codex', name: 'Codex', src: '/assets/brands/codex.png', tag: ['Desktop / CLI', '桌面与 CLI'], darkBg: true },
  { id: 'cursor', name: 'Cursor', src: '/assets/brands/cursor.png', tag: ['IDE Bridge', 'IDE 桥接'], darkBg: true },
  { id: 'antigravity', name: 'Antigravity', src: '/assets/brands/antigravity.png', tag: ['IDE Bridge', 'IDE 桥接'] },
  { id: 'gemini', name: 'Gemini', src: '/assets/brands/gemini.png', tag: ['MCP Client', 'MCP 接入'] },
  { id: 'deepseek', name: 'DeepSeek', src: '/assets/brands/deepseek.png', tag: ['Scoped Link', '受限链接'] },
];
