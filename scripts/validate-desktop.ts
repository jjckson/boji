import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';
import { resolve } from 'node:path';
import { writeFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import { runtimeRoot } from '../service/paths.js';
const client=new Client({name:'boji-connection-validation',version:'0.1.0'});
try{
  await client.connect(new StdioClientTransport({command:process.execPath,args:[resolve(runtimeRoot,'application/dist/scripts/mcp-bridge.js')],stderr:'pipe'}));
  const {tools}=await client.listTools();
  for(const name of ['get_context','save_meal','begin_external_task','finish_external_task','list_records','read_conversation'])assert.ok(tools.some(tool=>tool.name===name),name);
  assert.match(client.getInstructions()??'',/finish_external_task/,'桥接必须转发任务结果回写规则。');
  const result=await client.callTool({name:'get_context',arguments:{}});
  assert.notEqual(result.isError,true);
  assert.ok((result.structuredContent as any)?.coverage,'上下文必须声明资料覆盖范围。');
  writeFileSync(resolve('validation/desktop-receipt.json'),JSON.stringify({verifiedAt:new Date().toISOString(),keychainCredential:true,stdioToHTTP:true,contextRead:true,workflowInstructions:true,contextCoverage:true,toolCount:tools.length},null,2));
  console.log('桌面 MCP 连接、钥匙串凭据和实际资料读取已通过。');
}finally{await client.close();}
