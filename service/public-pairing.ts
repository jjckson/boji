import type {PairingAccount} from './agent-access.js';
export const escapeHTML=(value:string)=>value.replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]!));
export const pairingCSS=`
:root{color-scheme:light;--paper:#f3f1eb;--ink:#121412;--card:#faf9f5;--line:#dcd8cd;--muted:#5b5f58;--signal:#d2f53c;--warn:#c84b31}*{box-sizing:border-box}body{margin:0;background:var(--paper);color:var(--ink);font:16px/1.65 -apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif;-webkit-font-smoothing:antialiased}header,main,footer{width:min(100% - 40px,520px);margin:auto}header{display:flex;justify-content:space-between;align-items:center;padding:24px 0;border-bottom:1px solid var(--line)}.brand{font-size:21px;font-weight:800;display:flex;align-items:center;gap:10px}.mark{display:grid;place-items:center;width:36px;height:36px;border-radius:11px;color:var(--paper);background:var(--ink)}.eyebrow,header small{font:600 11px/1.6 -apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif;letter-spacing:1.8px;color:var(--muted)}main{padding:28px 0 36px}h1{font-size:clamp(30px,6.5vw,42px);line-height:1.18;letter-spacing:-1.4px;margin:10px 0 14px}.lead{color:var(--muted);margin:0 0 22px}.lead strong{color:var(--ink)}.progress{display:grid;grid-template-columns:repeat(3,1fr);gap:8px;margin:0 0 22px;padding:0;list-style:none}.progress li{background:var(--card);border:1px solid var(--line);border-radius:14px;padding:10px 12px;font-size:12px;color:var(--muted);display:flex;flex-direction:column;gap:3px}.progress li b{font-size:11px;letter-spacing:.6px;color:var(--muted)}.progress li.done{border-color:var(--line);color:var(--ink)}.progress li.done b{color:var(--muted)}.progress li.active{background:var(--ink);border-color:var(--ink);color:var(--paper)}.progress li.active b{color:var(--signal)}.account-card{background:var(--ink);color:var(--paper);border-radius:24px;padding:26px 20px;display:flex;align-items:center;flex-direction:column;text-align:center;gap:8px;transition:transform .25s ease,background .25s ease}.account-card>span:first-of-type{font-size:12px;color:#c3c7bc}.account-card strong{font-size:22px}.account-card p{margin:0 0 12px;color:var(--signal);font-size:15px;max-width:100%}.account-avatar{width:68px;height:68px;border-radius:50%;object-fit:cover;background:var(--signal);color:var(--ink);display:grid;place-items:center;font-size:30px;font-weight:700;margin-bottom:6px}.waiting{display:inline-flex;align-items:center;gap:8px;border:1px solid #464b3e;border-radius:999px;padding:6px 14px;font-size:13px}.pulse-dot{width:8px;height:8px;border-radius:50%;background:var(--signal);animation:bojiPulse 1.5s ease-in-out infinite}.waiting.is-done{background:var(--signal);color:var(--ink);border-color:var(--signal);font-weight:700}.waiting.is-done .pulse-dot{background:var(--ink);animation:none}.waiting.is-denied{border-color:var(--warn);color:#f5b7aa}.waiting.is-denied .pulse-dot{background:var(--warn);animation:none}@keyframes bojiPulse{0%,100%{opacity:1;transform:scale(1)}50%{opacity:.4;transform:scale(.82)}}.steps{list-style:none;counter-reset:step;padding:0;margin:20px 0}.steps li{counter-increment:step;display:flex;align-items:center;gap:12px;margin:10px 0;font-size:14px}.steps li:before{content:counter(step);display:grid;place-items:center;flex:none;width:26px;height:26px;border:1px solid var(--line);border-radius:50%;font:600 12px -apple-system,BlinkMacSystemFont,sans-serif;background:var(--card)}.permission{background:var(--card);border:1px solid var(--line);border-radius:18px;padding:16px 18px}.permission b{font-size:15px}.permission p{font-size:13px;color:var(--muted);margin:6px 0 0}.return{font-size:12px;color:var(--muted);overflow-wrap:anywhere;text-align:center;margin:20px 0 12px}button{font-size:15px;font-weight:600;font-family:inherit;width:100%;min-height:48px;border:1px solid var(--ink);border-radius:14px;background:transparent;color:var(--ink);cursor:pointer;transition:opacity .15s}button:hover{opacity:.82}button[value=allow]{background:var(--signal);margin:12px 0}button:focus-visible,input:focus-visible{outline:3px solid var(--ink);outline-offset:4px}input:not([type=hidden]){width:100%;font:inherit;background:var(--card);border:1px solid var(--line);border-radius:12px;padding:12px;margin-top:10px}footer{padding:0 0 28px;text-align:center;color:var(--muted);font-size:11px}p,strong{overflow-wrap:anywhere}@media(max-width:440px){.progress{grid-template-columns:1fr}.progress li{flex-direction:row;align-items:center;gap:8px}}@media(max-width:380px){header small{letter-spacing:0}}@media(prefers-reduced-motion:reduce){.pulse-dot{animation:none}}
`;

export const pairingJS=`
(function(){
  var main=document.querySelector('main[data-status-url]');
  if(!main)return;
  var statusUrl=main.getAttribute('data-status-url');
  var statusEl=document.querySelector('[data-pair-status]');
  var textEl=document.querySelector('[data-pair-text]');
  var step2=document.querySelector('[data-step="2"]');
  var step3=document.querySelector('[data-step="3"]');
  var timer=null,stopped=false,failures=0;
  function setStatus(kind,label){
    if(statusEl){
      statusEl.classList.remove('is-done','is-denied');
      if(kind==='done')statusEl.classList.add('is-done');
      if(kind==='denied')statusEl.classList.add('is-denied');
    }
    if(textEl)textEl.textContent=label;
  }
  function schedule(ms){if(!stopped)timer=setTimeout(poll,ms);}
  function poll(){
    if(stopped)return;
    fetch(statusUrl,{credentials:'same-origin',headers:{accept:'application/json'},cache:'no-store'})
      .then(function(r){
        if(r.status===400||r.status===404||r.status===410)return {status:'expired'};
        if(!r.ok)throw new Error('http');
        return r.json();
      })
      .then(function(data){
        failures=0;
        if(data&&data.status==='approved'&&data.redirect){
          stopped=true;
          if(step2){step2.classList.remove('active');step2.classList.add('done');}
          if(step3){step3.classList.add('active');}
          setStatus('done','已确认连接，正在返回你的 Agent…');
          setTimeout(function(){window.location.replace(data.redirect);},450);
          return;
        }
        if(data&&data.status==='denied'&&data.redirect){
          stopped=true;
          setStatus('denied','已取消本次连接，正在返回…');
          setTimeout(function(){window.location.replace(data.redirect);},450);
          return;
        }
        if(data&&data.status==='expired'){
          stopped=true;
          setStatus('denied','这次配对已过期，请回到波吉 App 重新生成邀请');
          return;
        }
        schedule(1500);
      })
      .catch(function(){
        failures=Math.min(failures+1,5);
        setStatus('pending','网络波动，正在重新连接…');
        schedule(1500+failures*1000);
      });
  }
  document.addEventListener('visibilitychange',function(){
    if(!document.hidden&&!stopped){if(timer)clearTimeout(timer);poll();}
  });
  schedule(1200);
})();
`;

export function pairingPage(prefix:string,title:string,body:string,refresh?:string,statusUrl?:string){
 const noscript=refresh?'<noscript><meta http-equiv="refresh" content="3;url='+escapeHTML(refresh)+'"></noscript>':'';
 const script=statusUrl?'<script src="'+escapeHTML(prefix)+'/pairing.js" defer></script>':'';
 const attrs=statusUrl?' data-status-url="'+escapeHTML(statusUrl)+'"':'';
 return '<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'+noscript+'<title>'+escapeHTML(title)+' · 波吉</title><link rel="stylesheet" href="'+escapeHTML(prefix)+'/pairing.css">'+script+'</head><body><header><div class="brand"><span class="mark" aria-hidden="true">波</span>波吉</div><small>PERSONAL AGENT</small></header><main'+attrs+'>'+body+'</main><footer>你的资料，由你决定 · 无需配对码，账户确认即连接</footer></body></html>';
}

export function pairingAccountCard(account?:PairingAccount|null){
 const avatar=account?.avatar&&/^data:image\/jpeg;base64,[A-Za-z0-9+/]+=*$/.test(account.avatar)&&account.avatar.length<=100000?account.avatar:null;
 const name=account?.displayName||'我的波吉账户';
 return `<section class="account-card" aria-label="待连接的波吉账户">${avatar?`<img class="account-avatar" src="${escapeHTML(avatar)}" alt="账户头像">`:`<div class="account-avatar" aria-hidden="true">${escapeHTML(Array.from(name)[0]!)}</div>`}<span>将连接的波吉账户</span><strong>${escapeHTML(name)}</strong><p>${escapeHTML(account?.email||'请在波吉 App 中确认账户')}</p><span class="waiting" role="status" data-pair-status><span class="pulse-dot" aria-hidden="true"></span><span data-pair-text>等待你在波吉 App 中确认</span></span></section>`;
}
