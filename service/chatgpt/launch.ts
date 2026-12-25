import {readFileSync} from 'node:fs';
import {resolve} from 'node:path';
import type {AccountHub} from '../hub.js';
import type {EmailSender} from '../email-identity.js';
import {runtimeRoot} from '../paths.js';
import {escapeHTML} from '../public-pairing.js';
import {pluginGateway,type Screen,type Views} from './gateway.js';
import {loadReviewer} from './review.js';

export function loadViews(directory:string):Views{
  const read=(name:string)=>readFileSync(resolve(directory,name),'utf8');
  const templates=new Map<string,string>();
  for(const lang of ['en','zh'])for(const page of ['email','code','consent','review','expired']){
    const key=lang+'-'+page,html=read(key+'.html');
    if(!html.includes('{{transaction}}')&&page!=='expired')throw new Error('Missing transaction in '+key);
    templates.set(key,html);
  }
  return {
    assets:Object.fromEntries(['boji.png','chatgpt.png','handshake.jpg','invitation.jpg'].map(name=>[name,readFileSync(resolve(directory,'assets',name))])),
    script:read('form.js'),style:read('styles.css'),
    render(screen:Screen){
      const values:Record<string,string|number>={prefix:screen.prefix,transaction:screen.transaction,
        account:screen.account??'',error:screen.error?'yes':'no',review:screen.reviewEnabled?'yes':'no',...screen.challenge};
      return templates.get(screen.language+'-'+screen.page)!.replace(/{{(\w+)}}/g,(_,k:string)=>escapeHTML(String(values[k]??'')));
    }
  };
}

/** Explicit opt-in. Never redirects the invitation gateway or defaults to a demo tenant. */
export function startChatGPT(hub:AccountHub,sender?:EmailSender){
  const directory=process.env.BOJI_CHATGPT_VIEWS;
  if(!directory)return;
  if(!sender)throw new Error('Configure Boji email delivery before enabling the ChatGPT plugin.');
  const base=process.env.BOJI_PUBLIC_ISSUER;
  if(!base||!base.startsWith('https://'))throw new Error('Set the HTTPS issuer for the Boji gateway.');
  const port=Number(process.env.BOJI_CHATGPT_PORT??8791);
  if(!Number.isInteger(port)||port<1024||port>65535)throw new Error('Invalid Boji plugin port.');
  const reviewerPath=process.env.BOJI_CHATGPT_REVIEW_VERIFIER;
  const gateway=pluginGateway({hub,sender,root:resolve(runtimeRoot,'chatgpt-plugin'),issuer:base+'/chatgpt',
    review:reviewerPath?loadReviewer(reviewerPath):undefined,
    redirects:(process.env.BOJI_CHATGPT_CALLBACKS??'https://chatgpt.com/connector_platform_oauth_redirect').split(',').map(s=>s.trim()),
    views:loadViews(directory)});
  const server=gateway.app.listen(port,'127.0.0.1',()=>console.log('Boji ChatGPT plugin listening on loopback port '+port));
  return ()=>new Promise<void>(done=>server.close(()=>{gateway.close();done();}));
}
