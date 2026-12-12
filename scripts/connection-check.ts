import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';
import { resolve } from 'node:path';
import { runtimeRoot } from '../service/paths.js';
import { readCredential } from '../worker/credentials.js';

const provider = process.argv.find(arg => arg.startsWith('--provider='))?.split('=')[1] ?? 'codex';
if (!['codex', 'claude'].includes(provider)) throw new Error('使用 --provider=codex 或 --provider=claude。');
const service = 'com.boji.desktop.' + provider;
const client = new Client({name: 'boji-connection-check', version: '1.0'});
let token = '';
try {
  const credential = readCredential(service); token = credential.token;
  const response = await fetch(credential.baseURL + '/v1/status', {headers: {Authorization: 'Bearer ' + token}, signal: AbortSignal.timeout(5000)});
  if (!response.ok) throw new Error('资料服务身份验证失败：HTTP ' + response.status);
  const status = await response.json() as any;
  await client.connect(new StdioClientTransport({command: process.execPath, args: [resolve(runtimeRoot, 'application/dist/scripts/mcp-bridge.js')], env: {...process.env, BOJI_CREDENTIAL_SERVICE: service}, stderr: 'pipe'}));
  const {tools} = await client.listTools();
  const result = await client.callTool({name: 'get_context', arguments: {recentLimit: 0}});
  if (result.isError) throw new Error('MCP 无法读取上下文。');
  console.log(JSON.stringify({baseURL: credential.baseURL, authenticated: true, mcpInitialized: true, toolCount: tools.length, backendCursor: (result.structuredContent as any)?.cursor, workerOnline: status.workerOnline, phoneOutboxChecked: false, note: '此检查确认后台与 MCP；仍须在手机确认没有待同步修改，并在目标聊天实际调用工具。'}, null, 2));
} catch (error) {
  const message = String(error); console.error(token ? message.replaceAll(token, '[凭据已隐藏]') : message);
  console.error('请先启动资料服务，再运行 pnpm install:desktop --provider=' + provider + ' --scope=user。'); process.exitCode = 1;
} finally {await client.close();}
