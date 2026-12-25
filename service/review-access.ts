import {createHash,timingSafeEqual} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {resolve} from 'node:path';
import type {DatabaseSync} from 'node:sqlite';
import type {FastifyInstance} from 'fastify';

const email='apple-review@getboji.com';
const route='/v1/accounts/review-access';
const origin='https://getboji.com';
const page=`<!doctype html><html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Boji · App Review</title>
<style>body{font:17px/1.55 system-ui;max-width:32rem;margin:8vh auto;padding:1.5rem;color:#21231f;background:#faf9f4}input,button{font:inherit;padding:.7rem;margin:.6rem 0;border:1px solid;border-radius:8px;max-width:95%}button{background:#ceff65;color:inherit}output{display:block;font-weight:600}strong{font-size:2rem;letter-spacing:.15em}</style>
<main><b>BOJI / APP REVIEW</b><h1>Get your sign-in code</h1>
<p>In Boji, request a code for <b>${email}</b> first. Then enter the review password from App Store Connect below. This password only works here.</p>
<form><label>Review password<br><input type="password" required autocomplete="off" maxlength="80"></label><br><button>Show code</button></form>
<output aria-live="polite"></output><p>Return to Boji and enter the six digits. Use only fictional data in this shared demo account.</p></main>
<script>
const form=document.querySelector('form'),out=document.querySelector('output');
let timer;
function clearCode(){clearTimeout(timer);out.textContent='';form.reset()}
window.addEventListener('pagehide',clearCode);
form.onsubmit=async e=>{
 e.preventDefault();const password=form.querySelector('input').value;clearCode();
 try{
 const res=await fetch(location.pathname,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({password}),credentials:'omit',redirect:'error'});
 if(!res.ok){out.textContent=res.status===429?'Try again in one minute.':'Check the review password or contact support.';return}
 const {code,remaining}=await res.json();
 if(!code){out.textContent='No active code. Request a new code in Boji first.';return}
 const el=document.createElement('strong');el.textContent=code;out.replaceChildren(el);
 timer=setTimeout(clearCode,Math.min(remaining,60000));
 }catch{out.textContent='Connection failed. Try again.'}
}
</script></html>`;

const scriptHash=createHash('sha256').update(page.split('<script>')[1].split('</script>')[0]).digest('base64');

// Only the unbound phone login may publish a code. Verification is still performed
// exclusively by EmailIdentity. There is no reusable code or session creation here.
export function reviewAccess(db:DatabaseSync,root:string,now=Date.now){
 const file=resolve(root,'review-access.json');
 function config(){
  try{
   const c=JSON.parse(readFileSync(file,'utf8'));
   if(typeof c.digest==='string'&&/^[a-f0-9]{64}$/.test(c.digest)&&(c.until===null||(Number.isSafeInteger(c.until)&&c.until>now()))&&
      typeof c.accountID==='string'&&db.prepare('SELECT 1 FROM accounts WHERE id=? AND email=? AND deleted_at IS NULL').get(c.accountID,email))return c;
  }catch{}
  return null;
 }
 if(!config())return;
 let active:{id:string;code:string;digest:string;expires:number}|undefined;
 let timeout:NodeJS.Timeout|undefined;
 const limits=new Map<string,number>();
 let minute=-1;
 return {
  route,origin,
  publish(to:string,id:string,code:string,expires:number){
   if(to!==email)return;
   const c=config();if(!c)return;
   active={id,code,digest:c.digest,expires};
   clearTimeout(timeout);
   timeout=setTimeout(()=>{active=undefined},Math.max(0,expires-now())).unref();
  },
  register(app:FastifyInstance){
   app.addHook('onClose',async()=>{clearTimeout(timeout);active=undefined});
   app.get(route,async(_req,reply)=>{
    if(!config())return reply.code(404).send();
    return reply.header('X-Robots-Tag','noindex, nofollow').header('Referrer-Policy','no-referrer')
     .header('Content-Security-Policy',"default-src 'none'; script-src 'sha256-"+scriptHash+"'; style-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'; form-action 'none'; base-uri 'none'")
     .type('text/html; charset=utf-8').send(page);
   });
   app.post(route,{bodyLimit:512},async(req,reply)=>{
    if(req.headers.origin!==origin||req.url!==route)return reply.code(403).send();
    const slot=Math.floor(now()/60000);
    if(slot!==minute){limits.clear();minute=slot}
    const count=limits.get(req.ip)??0;
    if(count>=10||limits.size>=1000)return reply.code(429).send();
    limits.set(req.ip,count+1);
    const c=config(),password=(req.body as {password?:unknown})?.password;
    if(!c||typeof password!=='string'||!timingSafeEqual(createHash('sha256').update(password).digest(),Buffer.from(c.digest,'hex')))
     return reply.code(401).send();
    const a=active;
    if(!a||a.digest!==c.digest||a.expires<=now()||!db.prepare("SELECT 1 FROM email_challenges WHERE id=? AND email=? AND binding='' AND ready=1 AND attempts<5 AND expires>?").get(a.id,email,now()))
     return {code:null};
    return {code:a.code,remaining:a.expires-now()};
   });
  }
 };
}
