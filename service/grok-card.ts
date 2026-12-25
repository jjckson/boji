// A static resource shared by all users. Only the sandboxed host provides the
// private per-render ticket, never interpolate a workout or secret into HTML.
export const grokCard=String.raw`<!doctype html><html lang="zh-CN">
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<style>
*{box-sizing:border-box}body{margin:0;background:#f8f7f0;color:#181915;font:15px/1.5 -apple-system,system-ui,sans-serif;padding:18px}
b{background:#d4f54b;border-radius:7px;padding:4px 9px;font-size:12px;line-height:24px}
h2{margin:13px 0 3px;font-size:23px;line-height:1.3;letter-spacing:-.6px}
p{margin:3px 0;color:#5d6056;font-size:13px;overflow-wrap:anywhere}
ul{padding:10px 0 0;border-top:1px solid #deded5;margin:14px 0}
li{list-style:none;display:flex;gap:8px;justify-content:space-between;padding:5px 0}
span{overflow-wrap:anywhere}strong{flex-shrink:0;text-align:right;max-width:56%}
footer{margin-top:17px;display:grid;grid-template-columns:1fr 1.7fr;gap:9px}
button{border:0;min-height:48px;background:#eae9df;border-radius:15px;color:#181915;font:620 15px system-ui}
#accept{color:white;background:#181915}button:disabled{opacity:.55}[hidden]{display:none!important}
</style>
<b>波吉 · 本次调整</b><h2 id="heading">读取提案…</h2>
<p id="subtitle"></p><ul id="changes" hidden></ul>
<p role="status" id="status"></p><footer hidden><button id="reject">不采纳</button><button id="accept">采纳本次调整</button></footer>
<script>
const el=id=>document.getElementById(id), actions=document.querySelector('footer')
let ticket,proposal,until,busy=false,serial=1,expired
const pending=new Map()
function send(method,params,id){parent.postMessage({jsonrpc:'2.0',method,params,...(id?{id}:{})},'*')}
function resize(){send('ui/notifications/size-changed',{height:document.body.offsetHeight})}
function callTool(name,args){
 if(window.openai?.callTool)return window.openai.callTool(name,args)
 return new Promise((resolve,reject)=>{
  const id=++serial
  pending.set(id,resolve);send('tools/call',{name,arguments:args},id)
  setTimeout(()=>{if(pending.delete(id))reject(Error())},12000)
 })
}
function closeCard(text){ticket=null;actions.hidden=true;el('status').textContent=text;resize()}
function ready(meta){
 if(proposal||!meta?.proof||!meta?.card?.proposalID)return
 proposal=meta.card;ticket=meta.proof;until=meta.expires
 const {title,completed,before,after,rows}=proposal
 el('heading').textContent=before===after?'调整接下来的训练':'剩余 '+before+' 组 → '+after+' 组'
 el('subtitle').textContent=title+' · 已完成 '+completed+' 组保持不变'
 const changes=el('changes')
 for(const row of rows){
  const li=document.createElement('li'),name=document.createElement('span'),value=document.createElement('strong')
  name.textContent=row.name
  value.textContent=row.newKg!=null?(row.oldKg==null?'原目标':row.oldKg+' kg')+' → '+row.newKg+' kg':
   row.added?'新增 '+row.to+' 组':row.to===row.from?row.to+' 组不变':row.from+' 组 → '+(row.to?row.to+' 组':'本次省略')
  li.append(name,value);changes.append(li)
 }
 changes.hidden=false
 if(Date.now()>=until)return closeCard('卡片已过期，请让 Grok 重新展示提案。')
 actions.hidden=false;resize()
 expired=setTimeout(()=>closeCard('卡片已过期，请让 Grok 重新展示提案。'),until-Date.now())
}
async function check(){
 for(let i=0;i<4;i++){
  await new Promise(r=>setTimeout(r,[1000,2000,4000,6000][i]))
  try{
   const response=await callTool('boji_card_receipt',{proposalID:proposal.proposalID})
   const v=response?.structuredContent??response
   if(v?.state==='accepted'&&v.delivery==='phone_saved')return closeCard('已同步到授权设备。')
   if(v?.delivery==='phone_saved_newer_version')return closeCard('授权设备已保存更新的训练版本。')
   if(v?.delivery==='unsupported')break
  }catch{break}
 }
 closeCard('波吉已保存，暂未收到授权设备回执。')
}
async function click(e){
 if(!e.isTrusted||busy||!ticket)return
 if(Date.now()>=until)return closeCard('卡片已过期，请重新展示。')
 busy=true;clearTimeout(expired)
 const args={proposalID:proposal.proposalID,decision:e.currentTarget.id,proof:ticket}
 closeCard('正在确认…')
 try{
  const res=await callTool('boji_decide',args)
  const v=res?.structuredContent??res
  if(v?.state==='accepted'){el('heading').textContent='已采纳';closeCard('波吉已保存，正在确认设备同步…');return check()}
  if(v?.state==='rejected'){el('heading').textContent='未采纳';return closeCard('保持原训练安排。')}
  closeCard('提案失效或训练已更新，请查看当前进度。')
 }catch{closeCard('暂未确认结果，请让 Grok 查询提案状态。')}
}
el('accept').onclick=el('reject').onclick=click
window.addEventListener('message',e=>{
 if(e.source!==parent||e.data?.jsonrpc!=='2.0')return
 const m=e.data
 if(m.id===1&&m.result){send('ui/notifications/initialized',{});resize()}
 if(m.method==='ui/notifications/tool-result')ready(m.params?._meta)
 if(pending.has(m.id)){pending.get(m.id)(m.result);pending.delete(m.id)}
})
send('ui/initialize',{appInfo:{name:'Boji',version:'1.0.0'},appCapabilities:{},protocolVersion:'2026-01-26'},1)
ready(window.openai?.toolResponseMetadata)
window.addEventListener('openai:set_globals',e=>ready(e.detail?.globals?.toolResponseMetadata))
setTimeout(()=>{if(!proposal){el('heading').textContent='没有可确认的提案';closeCard('请让 Grok 重新展示。')}},10000)
</script></html>`;
