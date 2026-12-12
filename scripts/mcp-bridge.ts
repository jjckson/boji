import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StreamableHTTPClientTransport } from '@modelcontextprotocol/sdk/client/streamableHttp.js';
import { Server } from '@modelcontextprotocol/sdk/server/index.js';
import { StdioServerTransport } from '@modelcontextprotocol/sdk/server/stdio.js';
import { CallToolRequestSchema, ListToolsRequestSchema } from '@modelcontextprotocol/sdk/types.js';
import { readCredential } from '../worker/credentials.js';

const credentials=readCredential(process.env.BOJI_CREDENTIAL_SERVICE??'com.boji.desktop',process.env.BOJI_DESKTOP_CONFIG);
const client=new Client({name:'boji-desktop-bridge',version:'0.1.0'});
await client.connect(new StreamableHTTPClientTransport(new URL(credentials.baseURL+'/mcp'),{requestInit:{headers:{Authorization:'Bearer '+credentials.token}}}));
const server=new Server({name:'boji',version:'0.1.0'},{capabilities:{tools:{}},instructions:client.getInstructions()});
server.setRequestHandler(ListToolsRequestSchema,()=>client.listTools());
server.setRequestHandler(CallToolRequestSchema,request=>client.callTool(request.params));
await server.connect(new StdioServerTransport());
let closing=false;
async function close(){if(closing)return;closing=true;await server.close();await client.close();process.exit(0);}
process.stdin.on('end',()=>void close());
for(const signal of ['SIGINT','SIGTERM'] as const)process.on(signal,()=>void close());
