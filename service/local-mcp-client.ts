import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StreamableHTTPClientTransport } from '@modelcontextprotocol/sdk/client/streamableHttp.js';
import type { FastifyInstance } from 'fastify';

// Exercise real JSON-RPC/Streamable HTTP schemas without opening a TCP listener.
export async function connectMCP(app:FastifyInstance,headers:Record<string,string>,name='boji-test') {
  const client=new Client({name,version:'1.0'});
  await client.connect(new StreamableHTTPClientTransport(new URL('http://boji.test/mcp'),{
    requestInit:{headers},
    fetch:async(input,init)=>{
      const request=new Request(input,init),url=new URL(request.url);
      const body=['GET','HEAD'].includes(request.method)?undefined:await request.text();
      const response=await app.inject({method:request.method as 'GET'|'POST'|'DELETE'|'HEAD',url:url.pathname+url.search,headers:Object.fromEntries(request.headers),payload:body});
      const responseHeaders=new Headers();
      for(const [name,value]of Object.entries(response.headers))if(value!==undefined)responseHeaders.set(name,Array.isArray(value)?value.join(','):String(value));
      return new Response([204,304].includes(response.statusCode)?null:response.body,{status:response.statusCode,headers:responseHeaders});
    },
  }));
  return client;
}
