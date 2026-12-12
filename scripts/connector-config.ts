export function codexConnection(node:string,entry:string,service:string) {
  return '[mcp_servers.boji]\ncommand = '+JSON.stringify(node)+'\nargs = ['+JSON.stringify(entry)+']\nstartup_timeout_sec = 30\ntool_timeout_sec = 45\n[mcp_servers.boji.env]\nBOJI_CREDENTIAL_SERVICE = '+JSON.stringify(service)+'\n';
}
export function mergeCodexConnection(current:string,connection:string) {
  let inBoji=false;const kept:string[]=[];
  for(const line of current.split('\n')){
    if(/^\s*\[/.test(line))inBoji=/^\s*\[mcp_servers\.boji(?:\.[^\]]+)?\]\s*(?:#.*)?$/.test(line);
    if(!inBoji)kept.push(line);
  }
  return kept.join('\n').trimEnd()+'\n\n'+connection;
}
export function claudeConnection(node:string,entry:string,service:string) {
  return {type:'stdio',command:node,args:[entry],env:{BOJI_CREDENTIAL_SERVICE:service}};
}
export function mergeClaudeConnection(current:unknown,connection:unknown):Record<string,any> {
  if(!current||typeof current!=='object'||Array.isArray(current))throw new Error('Claude 配置必须是 JSON 对象。');
  const value=current as Record<string,any>;
  if(value.mcpServers!==undefined&&(!value.mcpServers||typeof value.mcpServers!=='object'||Array.isArray(value.mcpServers)))throw new Error('Claude mcpServers 配置无效。');
  return {...value,mcpServers:{...value.mcpServers,boji:connection}};
}
