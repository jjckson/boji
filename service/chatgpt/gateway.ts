import express, {type Request, type Response} from 'express';
import {createHash,randomBytes} from 'node:crypto';
import {resolve} from 'node:path';
import {z} from 'zod';
import {authorizationHandler} from '@modelcontextprotocol/sdk/server/auth/handlers/authorize.js';
import {tokenHandler} from '@modelcontextprotocol/sdk/server/auth/handlers/token.js';
import {clientRegistrationHandler} from '@modelcontextprotocol/sdk/server/auth/handlers/register.js';
import {revocationHandler} from '@modelcontextprotocol/sdk/server/auth/handlers/revoke.js';
import {InvalidClientMetadataError, InvalidRequestError, InvalidTargetError} from '@modelcontextprotocol/sdk/server/auth/errors.js';
import {StreamableHTTPServerTransport} from '@modelcontextprotocol/sdk/server/streamableHttp.js';
import {type AccountHub} from '../hub.js';
import {EmailIdentity,type EmailSender,type HumanChallenge} from '../email-identity.js';
import {PublicAuth} from '../public-auth.js';
import type {Actor} from '../schema.js';
import {trainingPlugin} from './tools.js';
import {checkReviewer,reviewStore,type Reviewer} from './review.js';

const opaque=()=>randomBytes(32).toString('base64url');
const sha=(s:string)=>createHash('sha256').update(s).digest('hex');
const lifetime=10*60000;
const cookie=(req:Request,name:string)=>(req.headers.cookie??'').split(';').map(x=>x.trim()).find(x=>x.startsWith(name+'='))?.slice(name.length+1);
const validKey=z.string().regex(/^[\w-]{43}$/);
const loginInput=z.discriminatedUnion('action',[
  z.object({action:z.literal('send'),email:z.string().trim().toLowerCase().email().max(254),
    challengeID:validKey.or(z.string().regex(/^[\w-]{32}$/)),nonce:z.coerce.number().int().min(0).max(10000000),signature:z.string().max(128)}),
  z.object({action:z.literal('verify'),code:z.string().regex(/^\d{6}$/)}),
  z.object({action:z.literal('review'),login:z.string().max(64),password:z.string().max(128)}),
  z.object({action:z.literal('confirm')}),z.object({action:z.literal('cancel')}),
  z.object({action:z.literal('switch')}),z.object({action:z.literal('reviewLogin')})
]);
export type Screen={page:'email'|'code'|'review'|'consent'|'expired',transaction:string,account?:string,
  challenge?:HumanChallenge,reviewEnabled:boolean,error?:boolean,language:'en'|'zh',prefix:string};
export type Views={render:(screen:Screen)=>string,style:string,script:string,assets:Record<string,Buffer>};
type Settings={hub:AccountHub,issuer:string,root:string,sender?:EmailSender,review?:Reviewer,redirects:string[],views:Views};
type Flow={account?:string,challengeID?:string,expires:number,nonce:string,language:Screen['language']};

// Only the plugin's own OAuth database, redirect list and four-tool server are exposed here.
// No general Boji API bearer token is stored in a grant or returned to the caller.
export function pluginGateway({hub,issuer,root,sender,review,redirects,views}:Settings){
  const url=new URL(issuer),prefix=url.pathname,resource=issuer+'/mcp';
  if(!redirects.length||redirects.some(v=>!/^https:\/\/chatgpt\.com\/(connector_platform_oauth_redirect|connector\/oauth\/[a-zA-Z0-9_-]+)$/.test(v)))
    throw new Error('Configure the exact callback from the OpenAI portal.');
  const auth=new PublicAuth(resolve(root,'oauth.sqlite'),issuer,resource);
  const sandbox=review?reviewStore(resolve(root,'synthetic')):undefined;
  const identity=new EmailIdentity(auth.db,root,sender);
  const app=express();
  const reviewKey='sandbox:'+review?.login;
  function accountStore(id:string){
    if(review&&sandbox&&id===reviewKey)return sandbox;
    if(!/^a[0-9a-f]{31}$/.test(id))throw new Error('Invalid account');
    return hub.tenant(id).store;
  }
  function session(reference:string){
    const [id,client]=reference.split('/');
    const store=accountStore(id);
    const grant=store.listAgentLinks().find(x=>x.id===client&&x.approved&&!x.expired);
    if(!grant||grant.kinds?.length!==1||grant.kinds[0]!=='workout')throw new Error('Disconnected');
    const actor:Actor={id:client,name:'ChatGPT · Boji',role:'agent',kinds:['workout'],via:'invite',...(grant.access==='read'?{access:'read'}:{})};
    return {store,actor};
  }
  auth.credentialActive=async ref=>{try{session(ref);return true;}catch{return false;}};
  // Disconnecting in ChatGPT should also end this grant's remembered browser session.
  const revoke=auth.revokeToken.bind(auth);
  auth.revokeToken=async(client,request)=>{
    const tokenHash=sha(request.token);
    const token=auth.get<{clientID:string;grantID:string}>('refresh',tokenHash)
      ??auth.get<{clientID:string;grantID:string}>('access',tokenHash);
    const grant=token?.clientID===client.client_id?auth.get<{upstreamToken:string}>('grant',token.grantID):undefined;
    await revoke(client,request);
    if(grant){
      const [account,id]=grant.upstreamToken.split('/');
      try{accountStore(account).revokeAgentLink(id);}catch{/* already removed or account deleted */}
    }
  };
  const register=auth.clientsStore.registerClient;
  auth.clientsStore.registerClient=async client=>{
    if(!client.redirect_uris.every(uri=>redirects.includes(uri)))throw new InvalidClientMetadataError('Redirect URI not allowed');
    return register(client);
  };
  const secure=url.protocol==='https:';
  const consentPath=prefix+'/consent';
  const cookieOptions={path:consentPath,httpOnly:true,secure,sameSite:'lax' as const};
  const binding=(id:string)=>'boji_plugin_'+id;
  function display(res:Response,id:string,flow:Flow,page:Screen['page'],error=false){
    const email=flow.account&&flow.account!==reviewKey?hub.account(flow.account)?.email:null;
    const account=flow.account===reviewKey?'Boji Demo':email?email[0]+'•••'+email.slice(email.lastIndexOf('@')):undefined;
    const challenge=page==='email'?identity.issueHumanChallenge(res.req.ip??'unknown'):undefined;
    res.type('html').send(views.render({transaction:id,page,account,challenge,reviewEnabled:!!review,language:flow.language,prefix,error}));
  }
  auth.authorize=async(client,params,res)=>{
    if(params.resource?.href!==resource)throw new InvalidTargetError('Use the registered Boji resource.');
    if(!redirects.includes(params.redirectUri)||!client.redirect_uris.includes(params.redirectUri)||!params.state||
      !/^[\w-]{43}$/.test(params.codeChallenge))throw new InvalidRequestError('Invalid OAuth parameters');
    auth.checkScopes(params.scopes);
    const id=opaque(),nonce=opaque(),expires=Date.now()+lifetime;
    const flow:Flow={expires,nonce:sha(nonce),language:res.req.acceptsLanguages('en','zh')==='zh'?'zh':'en'};
    const remembered=cookie(res.req,'boji_plugin_session');
    if(remembered){
      const ref=auth.get<string>('session',sha(remembered));
      if(ref)try{session(ref);flow.account=ref.split('/')[0];}catch{/* require verification again */}
    }
    auth.clean();
    auth.put('pending',id,{clientID:client.client_id,params:{...params,resource:undefined},nonceHash:flow.nonce,resource},expires);
    auth.put('flow',id,flow,expires);
    res.cookie(binding(id),nonce,{...cookieOptions,maxAge:lifetime});
    display(res,id,flow,flow.account?'consent':'email');
  };
  app.disable('x-powered-by');app.set('trust proxy','loopback');
  app.use((req,res,next)=>{
    res.set({'Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'strict-origin',
      'Content-Security-Policy':"default-src 'none'; img-src 'self'; script-src 'self'; style-src 'self'; form-action 'self' https://chatgpt.com; frame-ancestors 'none'; base-uri 'none'"});
    if(req.get('host')!==url.host){res.sendStatus(421);return;}
    next();
  });
  const buckets=new Map<string,{at:number,n:number}>();
  app.use((req,res,next)=>{
    const key=req.ip??'unknown',t=Date.now();
    if(!buckets.has(key)&&buckets.size>=4096){res.sendStatus(429);return;}
    const old=buckets.get(key),window=old&&t-old.at<60000?old:{at:t,n:0};
    buckets.set(key,window);
    if(++window.n>180){res.sendStatus(429);return;}
    next();
  });
  const sweep=()=>{
    const now=Date.now();
    for(const [k,v]of buckets)if(now-v.at>=60000)buckets.delete(k);
    auth.clean();
    auth.db.prepare('DELETE FROM email_challenges WHERE expires<=?').run(now);
    auth.db.prepare('DELETE FROM human_challenges WHERE expires<=?').run(now);
    auth.db.prepare('DELETE FROM email_limits WHERE at<=?').run(now-3600000);
  };
  sweep();
  const cleanup=setInterval(sweep,60000);
  cleanup.unref();
  const metadata='/.well-known/oauth-protected-resource'+prefix+'/mcp';
  app.get(metadata,(_,res)=>res.set('Access-Control-Allow-Origin','*').json({resource,authorization_servers:[issuer],scopes_supported:['boji']}));
  app.get('/.well-known/oauth-authorization-server'+prefix,(_,res)=>res.set('Access-Control-Allow-Origin','*').json({
    issuer,authorization_response_iss_parameter_supported:true,authorization_endpoint:issuer+'/authorize',token_endpoint:issuer+'/token',registration_endpoint:issuer+'/register',revocation_endpoint:issuer+'/revoke',
    scopes_supported:['boji'],grant_types_supported:['authorization_code','refresh_token'],response_types_supported:['code'],
    code_challenge_methods_supported:['S256'],token_endpoint_auth_methods_supported:['none','client_secret_post']
  }));
  app.get(prefix+'/styles.css',(_,res)=>res.type('text/css').send(views.style));
  app.get(prefix+'/form.js',(_,res)=>res.type('application/javascript').send(views.script));
  for(const [name,data] of Object.entries(views.assets))app.get(prefix+'/assets/'+name,(_,res)=>res.type(name.endsWith('.png')?'image/png':'image/jpeg').send(data));
  app.use(prefix+'/register',clientRegistrationHandler({clientsStore:auth.clientsStore}));
  // Include the issuer on errors produced by the SDK as well as consent redirects.
  app.use([prefix+'/authorize',consentPath],(_req,res,next)=>{
    const location=res.location.bind(res);
    res.location=(target:string)=>{
      const u=new URL(target);
      if(!redirects.includes(u.origin+u.pathname))throw new Error('Unregistered callback');
      u.searchParams.set('iss',issuer);
      return location(u.href);
    };
    next();
  });
  app.use(prefix+'/authorize',authorizationHandler({provider:auth}));
  app.use(prefix+'/token',tokenHandler({provider:auth}));
  app.use(prefix+'/revoke',revocationHandler({provider:auth}));
  app.post(consentPath,express.urlencoded({extended:false,limit:'6kb'}),async(req,res)=>{
    const id=validKey.safeParse(req.body?.transaction).data;
    const nonce=id&&cookie(req,binding(id));
    const flow=id&&auth.get<Flow>('flow',id);
    if(!id||!flow||!nonce||sha(nonce)!==flow.nonce||req.get('origin')!==url.origin){
      res.status(400).type('html').send(views.render({page:'expired',transaction:'',language:'en',prefix,reviewEnabled:false}));return;
    }
    const input=loginInput.safeParse(req.body).data;
    if(!input){res.sendStatus(400);return;}
    const save=()=>auth.put('flow',id,flow,flow.expires);
    if(input.action==='cancel'){
      const redirect=auth.consent(id,nonce,'',false);
      auth.remove('flow',id);res.clearCookie(binding(id),cookieOptions);res.redirect(303,redirect);return;
    }
    if(input.action==='switch'){
      const remembered=cookie(req,'boji_plugin_session');
      if(remembered)auth.remove('session',sha(remembered));
      res.clearCookie('boji_plugin_session',cookieOptions);
      delete flow.account;delete flow.challengeID;save();display(res,id,flow,'email');return;
    }
    if(input.action==='confirm'&&flow.account){
      const store=accountStore(flow.account);
      const agent=store.createClient('ChatGPT · Boji','agent',{via:'invite',kinds:['workout'],approval:'approved',
        expiresAt:new Date(Date.now()+30*86400000).toISOString()});
      // Discard the agent's private token immediately. Only a non-secret local lookup reference is retained.
      const ref=flow.account+'/'+agent.id;
      try{
        const code=auth.issueConnectionCode({id:agent.id,token:ref,role:'agent'},10000);
        const redirect=new URL(auth.consent(id,nonce,code.code,true));
        auth.remove('flow',id);res.clearCookie(binding(id),cookieOptions);
        if(flow.account!==reviewKey){
          const key=opaque(),ms=15*60000;
          auth.put('session',sha(key),ref,Date.now()+ms);
          res.cookie('boji_plugin_session',key,{...cookieOptions,maxAge:ms});
        }
        store.notify('clients');
        res.redirect(303,redirect.href);
      }catch{store.revokeAgentLink(agent.id);res.sendStatus(400);}
      return;
    }
    if(flow.account){res.sendStatus(400);return;}
    if(input.action==='reviewLogin'&&review){display(res,id,flow,'review');return;}
    if(input.action==='review'&&review){
      if(!checkReviewer(review,input.login,input.password)){display(res,id,flow,'review',true);return;}
      flow.account=reviewKey;delete flow.challengeID;save();display(res,id,flow,'consent');return;
    }
    if(input.action==='send'){
      const {email,challengeID,nonce:proof,signature}=input;
      try{
        const result=await identity.start(email,req.ip??'unknown','plugin:'+id,{challengeID,nonce:proof,signature});
        const current=auth.get<Flow>('flow',id);
        if(!current||current.account){res.sendStatus(409);return;}
        current.challengeID=result.challengeID;auth.put('flow',id,current,current.expires);display(res,id,current,'code');
      }catch{display(res,id,flow,'email',true);}
      return;
    }
    if(input.action==='verify'&&flow.challengeID){
      let email:string;
      try{email=identity.verify(flow.challengeID,input.code,'plugin:'+id);}
      catch{display(res,id,flow,'code',true);return;}
      const a=hub.db.prepare('SELECT id FROM accounts WHERE email=? AND deleted_at IS NULL').get(email);
      if(!a){delete flow.challengeID;save();display(res,id,flow,'email',true);return;}
      flow.account=String(a.id);delete flow.challengeID;save();display(res,id,flow,'consent');return;
    }
    res.sendStatus(400);
  });
  app.post(prefix+'/mcp',express.json({limit:'64kb'}),async(req,res)=>{
    let ref:string;
    try{
      const token=req.get('authorization')?.match(/^Bearer ([\w-]+)$/i)?.[1];
      const identity=await auth.verifyAccessToken(token??'');
      if(identity.resource?.href!==resource)throw new Error();
      ref=String(identity.extra?.upstreamToken);
    }catch{
      res.set('WWW-Authenticate','Bearer resource_metadata="'+url.origin+metadata+'", scope="boji"').status(401).json({error:'invalid_token'});return;
    }
    if(Array.isArray(req.body)){res.sendStatus(400);return;}
    const server=trainingPlugin(()=>{hub.consumeRequest(ref.split('/')[0]);return session(ref);});
    const transport=new StreamableHTTPServerTransport({sessionIdGenerator:undefined,enableJsonResponse:true});
    await server.connect(transport);
    try{await transport.handleRequest(req,res,req.body);}finally{await server.close();}
  });
  app.all(prefix+'/mcp',(_,res)=>res.set('Allow','POST').sendStatus(405));
  const error:express.ErrorRequestHandler=(_e,_q,res,_next)=>{if(!res.headersSent)res.sendStatus(400);};
  app.use(error);
  return {app,close:()=>{clearInterval(cleanup);sandbox?.close();auth.close();}};
}
