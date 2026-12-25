import { configureReviews,reviewPreference } from './review-policy.js';
import {agentProfileMap,agentProfile,updateAgentProfile} from './agent-profile.js';
import { agentSummary } from './agent-summary.js';
import Fastify, { type FastifyRequest } from 'fastify';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { z, ZodError } from 'zod';
import { handleMCP } from './mcp.js';
import { dataSchemas, idSchema, recordKindSchema, taskResultSchema, type Actor, type MutationContext } from './schema.js';
import { DomainError, Store } from './store.js';
import { catalogIDs } from './catalog.js';
import { inferIntent, modelTierSchema, taskIntentSchema } from './model-policy.js';
import { agentContract } from './agent-data.js';
import { invitationSchema, invitationURL, pairSchema, receiptBatchSchema, deliveryQuerySchema } from './connection-schema.js';
import { registerImportExport } from './import-export.js';
import { registerAgentChecks } from './agent-check.js';
import { AgentHooks, changesSince, type AgentHookOptions } from './agent-feed.js';
import type {PairingAccount} from './agent-access.js';
import {agentProfileInput} from './agent-profile.js';
import {DotEvents} from './dot-events.js';
import {replyProvider} from './reply-channel.js';
import {handleGrokMCP} from './grok-mcp.js';
import { accessLog, accessTotals, claimInvite, clientFingerprint, createInvite, decideApproval, inviteStatus, isGrokClient, kindsSchema, linkGate, listApprovals, listInvites, revokeInvite } from './agent-access.js';

const ID=z.object({id:idSchema});
/** Where Agent links point. publicBase is the public gateway root (the OAuth issuer, e.g. https://host/boji); null when none is set up. */
export interface AgentLinkOptions { publicBase:()=>string|null; tokenPrefix?:string }
const agentLinkSchema=z.object({name:z.string().trim().min(1).max(60),access:z.enum(['read','write']).default('write'),expiresInDays:z.union([z.literal(7),z.literal(30),z.literal(90),z.null()]).default(90),kinds:kindsSchema}).strict();
export const inviteClaimSchema=z.object({token:z.string().min(20).max(300),clientName:z.string().trim().min(1).max(100).default('外部 Agent'),origin:z.string().max(300).nullable().default(null)}).strict();
export const inviteStatusSchema=z.object({token:z.string().min(20).max(300),approvalID:idSchema}).strict();
export function createApp(store:Store,options:{pairingAccount?:()=>PairingAccount|null;hosted?:boolean;hooks?:AgentHookOptions|false;agentLinks?:AgentLinkOptions}={}) {
  const dotEvents=new DotEvents(store);
  const hooks=options.hooks===false?null:new AgentHooks(store,options.hooks).start();
  const app=Fastify({logger:false,bodyLimit:25*1024*1024,requestTimeout:30000});
  app.addContentTypeParser(['image/jpeg','image/png'],{parseAs:'buffer'},(_request,body,done)=>done(null,body));
  app.setErrorHandler((error,request,reply)=>{
    if(error instanceof DomainError) return reply.code(error.status).send({error:error.code,message:error.message,details:error.details});
    if(error instanceof ZodError) return reply.code(422).send({error:'validation',message:'资料格式不完整或数值无效。',details:error.issues});
    if((error as {statusCode?:number}).statusCode===413)return reply.code(413).send({error:'payload_too_large',message:'内容过大。'});
    const status=(error as {statusCode?:number}).statusCode;
    if(status&&status>=400&&status<500)return reply.code(status).send({error:'bad_request',message:'请求格式不正确。'});
    return reply.code(500).send({error:'internal',message:'服务暂时无法处理，请稍后重试。'});
  });
  app.addHook('onRequest',async(request,reply)=>{
    if(request.url.startsWith('/v1/pair')) reply.header('Cache-Control','no-store');
    if(request.headers.origin) return reply.code(403).send({error:'origin_not_allowed',message:'请通过已配对的 App 或 Agent 访问。'});
  });
  function actor(request:FastifyRequest,roles:Actor['role'][]=['owner','worker','agent']) {
    const header=request.headers.authorization;
    const identity=store.authenticate(header?.startsWith('Bearer ')?header.slice(7):undefined);
    if(!roles.includes(identity.role)) throw new DomainError(403,'forbidden','此连接不能执行这项操作。');
    // Link and invite identities carry approval and data-scope rules that only the MCP endpoint enforces.
    if(identity.via&&request.url.split('?')[0]!=='/mcp') throw new DomainError(403,'mcp_only','这个 Agent 连接只能通过 MCP 使用。');
    return identity;
  }
  function context(request:FastifyRequest):MutationContext {
    return {actor:actor(request),taskID:request.headers['x-boji-task-id'] as string|undefined,leaseToken:request.headers['x-boji-lease'] as string|undefined};
  }
  if(options.hosted)app.addHook('preHandler',async(request)=>{
    // MCP POSTs include reads and protocol negotiation; its mutating tools check separately.
    if(!['GET','HEAD','OPTIONS'].includes(request.method)&&request.url.split('?')[0]!=='/mcp') {
      actor(request);
      store.assertResourceQuota();
    }
  });
  const attempts=new Map<string,{count:number,at:number}>();
  // Credential liveness only; scoped Agents cannot use private data APIs.
  app.get('/v1/auth/check',async(request,reply)=>{
    reply.header('Cache-Control','no-store');
    const header=request.headers.authorization;
    const identity=store.authenticate(header?.startsWith('Bearer ')?header.slice(7):undefined);
    if(identity.role!=='agent')throw new DomainError(403,'forbidden','只接受 Agent 凭据。');
    return {active:true};
  });
  app.get('/health',async()=>({ok:true,service:'boji',version:'0.1.0'}));
  app.post('/v1/pair',async(request)=>{
    const key=request.ip,entry=attempts.get(key);
    if(entry && Date.now()-entry.at<60000 && entry.count>=30) throw new DomainError(429,'rate_limit','配对尝试过多，请稍后再试。');
    attempts.set(key,entry && Date.now()-entry.at<60000?{count:entry.count+1,at:entry.at}:{count:1,at:Date.now()});
    const {code,nonce,deviceKind}=pairSchema.parse(request.body);
    return store.pair(code,nonce,deviceKind);
  });
  app.post('/v1/pairing',async(request)=> {
    actor(request,['owner']);
    const {name,role}=z.object({name:z.string().min(1).max(100),role:z.enum(['owner','worker','agent'])}).parse(request.body);
    return store.createPairing(name,role);
  });
  app.post('/v1/pairing/invitation',async(request)=>{
    actor(request,['owner']);
    const {baseURL,serviceName}=invitationSchema.pick({baseURL:true,serviceName:true}).parse(request.body);
    const pairing=store.createPairing('我的 iPhone','owner');
    const invitation={version:1 as const,baseURL,serviceName,...pairing};
    return {invitation,url:invitationURL(invitation)};
  });
  app.post('/v1/devices/self',async(request)=>store.registerPhone(actor(request,['owner'])));
  app.post('/v1/sync/receipts',async(request)=>store.acknowledgePhone(receiptBatchSchema.parse(request.body).receipts,actor(request,['owner'])));
  app.get('/v1/sync/delivery',async(request)=>{
    actor(request,['owner','agent','worker']);
    const input=deliveryQuerySchema.extend({version:z.coerce.number().int().positive()}).parse(request.query);
    return store.phoneDelivery(input.recordID,input.version,input.deviceID);
  });
  app.get('/v1/clients',async(request)=>{actor(request,['owner']);return {clients:store.listClients()};});
  app.post('/v1/clients/:id/revoke',async(request)=>{const who=actor(request,['owner']);store.revokeClient(ID.parse(request.params).id,who);return {ok:true};});
  app.get('/v1/status',async(request)=>{actor(request);store.expireLeases();return store.status();});
  app.get('/v1/agent/contract',async(request)=>{actor(request);return agentContract;});
  app.put('/v1/settings',async(request)=>{
    actor(request,['owner']);const {agentPaused}=z.object({agentPaused:z.boolean()}).parse(request.body);
    store.setSetting('agentPaused',agentPaused?'true':'false');
    if(agentPaused) for(const task of store.listTasks().filter(task=>task.status==='running')) store.cancel(task.id);
    return store.status();
  });
  app.get('/v1/records',async(request)=>{
    actor(request);
    const query=z.object({kind:recordKindSchema.optional(),query:z.string().optional(),archived:z.enum(['true','false']).optional()}).parse(request.query);
    return {records:store.listRecords(query.kind,query.query,query.archived==='true')};
  });
  app.get('/v1/records/:id',async(request)=>{actor(request);return store.getRecord(ID.parse(request.params).id);});
  app.post('/v1/records',async(request)=>store.saveRecord(request.body as any,context(request)));
  app.post('/v1/records/:id/archive',async(request)=>{
    const {expectedVersion,requestID}=z.object({expectedVersion:z.number().int().min(1),requestID:idSchema}).parse(request.body);
    return store.archiveRecord(ID.parse(request.params).id,expectedVersion,requestID,context(request));
  });
  const collab=store.collaboration;
  const owner=(req:FastifyRequest)=>actor(req,['owner']);
  app.get('/v1/collaboration/capabilities',async req=>{
    owner(req);
    // Older clients treat any hook ID as ready for automatic pickup.
    const staged=new Set(store.db.prepare('SELECT hook_id FROM grok_pending_hooks').all().map(r=>r.hook_id));
    const recipients=collab.recipients().map(r=>staged.has(r.hookID)?{...r,hookID:null}:r);
    return {version:1,liveWorkout:true,paused:store.paused,recipients,
      hooks:hooks?.list().filter(h=>!staged.has(h.id)).map(({id,name})=>({id,name}))??[]};
  });
  app.get('/v1/collaboration/review-policy',async req=>{
    owner(req);
    return {...reviewPreference(store),lastError:JSON.parse(store.getSetting('lastReviewError')??'null')};
  });
  app.put('/v1/collaboration/review-policy',async req=>{owner(req);return configureReviews(store,req.body);});
  app.post('/v1/collaboration/preview',async req=>collab.preview(req.body,owner(req)));
  app.post('/v1/collaboration/delivery',async req=>{owner(req);return collab.bind(req.body);});
  app.get('/v1/collaboration/requests',async req=>{
    const {after,...query}=req.query as Record<string,string>;
    return collab.list(owner(req),{status:'all',...query},z.coerce.number().int().nonnegative().default(0).parse(after));
  });
  app.post('/v1/collaboration/requests',async req=>collab.create(req.body,owner(req)));
  app.get('/v1/collaboration/requests/:id',async req=>collab.detail(ID.parse(req.params).id,owner(req)));
  for(const op of ['messages','cancel','retry','transfer']){
    app.post('/v1/collaboration/requests/:id/'+op,async req=>collab.change(ID.parse(req.params).id,op,req.body,owner(req)));
  }
  app.get('/v1/workout-proposals',async(request)=>{
    const who=actor(request);
    const query=z.object({recordID:idSchema.optional(),status:z.enum(['pending','all']).default('pending')}).parse(request.query);
    return {proposals:store.listWorkoutProposals(who,{recordID:query.recordID,status:query.status})};
  });
  app.post('/v1/workout-proposals',async(request)=>{
    const body=z.object({recordID:idSchema,baseVersion:z.number().int().min(1),data:dataSchemas.workout,summary:z.string().trim().min(1).max(500),requestID:idSchema,taskID:idSchema.optional()}).strict().parse(request.body);
    const ctx=context(request);
    return {proposal:store.createWorkoutProposal(body,{...ctx,taskID:body.taskID??ctx.taskID})};
  });
  app.post('/v1/workout-proposals/:id/resolve',async(request)=>{
    const who=actor(request,['owner']);
    const body=z.object({decision:z.enum(['accept','reject']),expectedVersion:z.number().int().min(0).optional(),requestID:idSchema.optional(),mergedData:dataSchemas.workout.optional()}).strict().parse(request.body);
    return store.resolveWorkoutProposal(ID.parse(request.params).id,body,who);
  });
  app.get('/v1/sync',async(request)=>{
    actor(request);
    const {after}=z.object({after:z.coerce.number().int().min(0).default(0)}).parse(request.query);
    return store.sync(after);
  });
  app.get('/v1/updates',async(request,reply)=>{
    actor(request);
    reply.hijack();reply.raw.writeHead(200,{'Content-Type':'text/event-stream','Cache-Control':'no-cache','Connection':'keep-alive','X-Accel-Buffering':'no'});
    let closed=false;
    const send=()=>{
      if(closed)return;
      try {
        actor(request); // Revocation also applies to an already connected stream.
        const state=store.updateState();
        reply.raw.write('event: workspace\ndata: '+JSON.stringify(state)+'\n\n');
      }catch{reply.raw.end();}
    };
    const ping=setInterval(send,10000);
    const deadline=setTimeout(()=>reply.raw.end(),25000);
    const close=()=>{if(closed)return;closed=true;clearInterval(ping);clearTimeout(deadline);store.updates.off('update',send);};
    store.updates.on('update',send);reply.raw.on('close',close);send();
  });
  app.get('/v1/changes',async(request)=>{
    actor(request);const {taskID}=z.object({taskID:idSchema.optional()}).parse(request.query);return {changes:store.changes(taskID)};
  });
  app.get('/v1/agent/summary',async(request)=>{actor(request,['owner']);return agentSummary(store);});
  app.get('/v1/agent/activity',async(request)=>{
    actor(request,['owner']);
    const {before,limit}=z.object({before:z.coerce.number().int().positive().optional(),limit:z.coerce.number().int().min(1).max(100).default(30)}).parse(request.query);
    return store.agentActivity(before,limit);
  });
  // 常驻 agent：增量读取，以及有新记录时推送通知。
  app.get('/v1/changes/since',async(request)=>{
    actor(request);
    const query=z.object({cursor:z.coerce.number().int().min(0),kinds:z.string().optional(),userOnly:z.enum(['true','false']).optional(),limit:z.coerce.number().int().optional(),includeData:z.enum(['true','false']).optional()}).parse(request.query);
    return changesSince(store,{cursor:query.cursor,...(query.kinds?{kinds:query.kinds.split(',') as any}:{}),...(query.userOnly?{userOnly:query.userOnly==='true'}:{}),...(query.limit?{limit:query.limit}:{}),...(query.includeData?{includeData:query.includeData==='true'}:{})});
  });
  app.get('/v1/agent/followups',async(request)=>{actor(request,['owner']);return {questions:store.routineQuestions()};});
  app.post('/v1/agent/followups/:id/answer',async(request)=>{actor(request,['owner']);const {answer}=z.object({answer:z.string().trim().min(1).max(3000)}).parse(request.body);return store.answerRoutine(ID.parse(request.params).id,answer);});
  const requireHooks=()=>{if(!hooks)throw new DomainError(503,'webhooks_unavailable','这个资料服务没有开启推送。');return hooks;};
  app.get('/v1/agent/webhooks',async(request)=>{actor(request,['owner']);return {webhooks:requireHooks().list()};});
  app.post('/v1/agent/webhooks',async(request)=>{actor(request,['owner']);return {webhook:requireHooks().add(request.body)};});
  app.post('/v1/agent/webhooks/:id/followup',async(request)=>{actor(request,['owner']);const {enabled}=z.object({enabled:z.boolean()}).parse(request.body);return {webhook:requireHooks().setFollowup(ID.parse(request.params).id,enabled)};});
  app.delete('/v1/agent/webhooks/:id',async(request)=>{actor(request,['owner']);requireHooks().remove(ID.parse(request.params).id);return {ok:true};});
  app.post('/v1/agent/webhooks/:id/test',async(request)=>{actor(request,['owner']);return requireHooks().test(ID.parse(request.params).id);});
  // Agent 链接：一个带密钥的 MCP 地址，发给 personal agent 即可连接。密钥只在生成时返回一次。
  const linkBase=()=>{const base=options.agentLinks?.publicBase()?.replace(/\/$/,'');return base||null;};
  const requireBase=()=>{const base=linkBase();if(!base)throw new DomainError(503,'public_gateway_unavailable','这个资料服务还没有公网入口，Agent 链接暂时不能用。');return base;};
  app.get('/v1/agent/profiles/:id',async(request)=>{actor(request,['owner']);return agentProfile(store,ID.parse(request.params).id);});
  app.patch('/v1/agent/profiles/:id',async(request)=>{actor(request,['owner']);return updateAgentProfile(store,ID.parse(request.params).id,request.body);});
  app.get('/v1/agent/links',async(request)=>{
    actor(request,['owner']);const totals=accessTotals(store),profiles=agentProfileMap(store);
    return {available:!!linkBase(),links:store.listAgentLinks().map(link=>({...link,...profiles.get(link.id),calls7d:totals[link.id]??0})),invites:listInvites(store)};
  });
  app.post('/v1/agent/links',async(request)=>{
    actor(request,['owner']);
    const base=requireBase(),input=agentLinkSchema.parse(request.body??{});
    const {token,link}=store.createAgentLink(input.name,input.access,input.expiresInDays,input.kinds);
    return {link,url:base+'/c/'+(options.agentLinks?.tokenPrefix??'')+token+'/mcp'};
  });
  app.delete('/v1/agent/links/:id',async(request)=>{actor(request,['owner']);store.revokeAgentLink(ID.parse(request.params).id);return {ok:true};});
  app.get('/v1/agent/links/:id/access',async(request)=>{actor(request,['owner']);return accessLog(store,ID.parse(request.params).id);});
  // 邀请：一次性链接，Agent 走 OAuth 时要在手机上确认账户后批准。
  app.post('/v1/agent/reply-invites',async(request)=>{
    actor(request,['owner']);
    const base=requireBase(),{provider}=z.object({provider:z.enum(['dot','grok'])}).strict().parse(request.body);
    return store.transaction(()=>{
      const {token,invite}=createInvite(store,{name:provider==='dot'?'ChatGPT Dot':'Grok Bot',access:'write',kinds:['workout']});
      const expiresAt=new Date(Date.now()+30*60000).toISOString();
      store.db.prepare('UPDATE agent_invites SET expires_at=? WHERE id=?').run(expiresAt,invite.id);
      store.db.prepare('INSERT INTO reply_invites(invite_id,provider) VALUES(?,?)').run(invite.id,provider);
      return {invite:{...invite,expiresAt},url:base+'/i/'+(options.agentLinks?.tokenPrefix??'')+token+'/mcp'};
    });
  });
  app.post('/v1/agent/invites',async(request)=>{
    actor(request,['owner']);
    const base=requireBase(),{token,invite}=createInvite(store,request.body);
    return {invite,url:base+'/i/'+(options.agentLinks?.tokenPrefix??'')+token+'/mcp'};
  });
  app.delete('/v1/agent/invites/:id',async(request)=>{actor(request,['owner']);revokeInvite(store,ID.parse(request.params).id);return {ok:true};});
  app.get('/v1/agent/approvals',async(request)=>{actor(request,['owner']);return {approvals:listApprovals(store).map(a=>({...a,account:options.pairingAccount?.()??null}))};});
  app.post('/v1/agent/approvals/:id',async(request)=>{
    const who=actor(request,['owner']);
    const {decision,profile,confirmedCode}=z.object({decision:z.enum(['allow','deny']),profile:agentProfileInput.optional(),confirmedCode:z.string().regex(/^\d{2}$/).optional()}).strict().parse(request.body);
    return decideApproval(store,ID.parse(request.params).id,decision==='allow',profile,who,confirmedCode);
  });
  // Gateway-only: the invite token itself authenticates these two calls (hosted mode routes them in the hub).
  app.post('/v1/agent/invites/claim',async(request)=>{const input=inviteClaimSchema.parse(request.body);return {...claimInvite(store,input.token,input),account:options.pairingAccount?.()??null};});
  app.post('/v1/agent/invites/status',async(request)=>{const input=inviteStatusSchema.parse(request.body);return inviteStatus(store,input.token,input.approvalID);});
  app.post('/v1/changes/undo',async(request)=>{
    const who=actor(request,['owner']);
    const {changeIDs,requestID}=z.object({changeIDs:z.array(idSchema).min(1).max(200),requestID:idSchema}).parse(request.body);
    return store.undoChanges(changeIDs,requestID,who);
  });
  app.post('/v1/tasks/:id/undo',async(request)=>{
    const who=actor(request,['owner']),id=ID.parse(request.params).id;
    const {requestID}=z.object({requestID:idSchema}).parse(request.body);
    return store.undoTaskChanges(id,requestID,who);
  });
  app.put('/v1/attachments/:id',async(request)=>{
    actor(request,['owner']);
    const id=ID.parse(request.params).id,mime=request.headers['content-type']?.split(';')[0]??'';
    const bytes=request.body as Buffer;
    const valid=Buffer.isBuffer(bytes)&&bytes.length>0&&(
      mime==='image/jpeg'&&bytes.subarray(0,3).equals(Buffer.from([255,216,255])) ||
      mime==='image/png'&&bytes.subarray(0,8).equals(Buffer.from([137,80,78,71,13,10,26,10]))
    );
    if(!valid) throw new DomainError(422,'image_invalid','请上传有效的 JPEG 或 PNG 照片。');
    return store.addAttachment(id,mime,bytes);
  });
  app.get('/v1/attachments/:id',async(request,reply)=>{
    actor(request);const id=ID.parse(request.params).id,meta=store.getAttachment(id);
    return reply.header('Cache-Control','private, max-age=3600').type(meta.mime).send(readFileSync(resolve(store.root,'attachments',id)));
  });
  app.post('/v1/tasks',async(request)=>store.publicTask(store.createTask(request.body,actor(request,['owner']))));
  app.get('/v1/tasks',async(request)=>{const who=actor(request,['owner','agent']);return {tasks:store.listTasks(true).filter(t=>collab.taskVisible(t,who)).map(task=>store.publicTask(task))};});
  app.get('/v1/tasks/:id',async(request)=>{const who=actor(request,['owner','agent']);store.expireLeases();return store.publicTask(store.assertTaskAccess(ID.parse(request.params).id,who));});
  app.post('/v1/tasks/:id/messages',async(request)=>{
    const who=actor(request,['owner']),prior=store.getTask(ID.parse(request.params).id);
    if(['queued','running'].includes(prior.status)) throw new DomainError(409,'task_busy','请先等待当前回复完成，或停止后再追问。');
    const input=z.object({prompt:z.string().min(1).max(20000),requestID:idSchema,intent:taskIntentSchema.optional(),modelTier:modelTierSchema.optional()}).strict().parse(request.body);
    const inferred=inferIntent(input.prompt),intent=input.intent??(inferred==='routine'?prior.intent:inferred);
    return store.publicTask(store.createTask({...input,intent,modelTier:input.modelTier??(intent===prior.intent?prior.modelTier??undefined:undefined),contextIDs:prior.contextIDs,conversationID:prior.conversationID,timeZone:prior.timeZone,purpose:prior.purpose,attachmentIDs:prior.attachmentIDs,focus:intent==='routine'?prior.focus??undefined:undefined},who));
  });
  app.post('/v1/tasks/:id/cancel',async(request)=>{actor(request,['owner']);return store.publicTask(store.cancel(ID.parse(request.params).id));});
  app.get('/v1/tasks/:id/events',async(request,reply)=>{
    const viewer=actor(request,['owner','agent']);
    const id=ID.parse(request.params).id;store.assertTaskAccess(id,viewer);
    const query=z.object({after:z.coerce.number().int().min(0).default(0),stream:z.string().optional()}).parse(request.query);
    if(query.stream!=='true') return {events:store.events(id,query.after)};
    reply.hijack();reply.raw.writeHead(200,{'Content-Type':'text/event-stream','Cache-Control':'no-cache','Connection':'keep-alive','X-Accel-Buffering':'no'});
    let cursor=query.after,closed=false;
    const timer=setInterval(send,800);
    const timeout=setTimeout(()=>{closed=true;clearInterval(timer);reply.raw.end();},25000);
    reply.raw.on('close',()=>{closed=true;clearInterval(timer);clearTimeout(timeout);});
    function send(){
      if(closed)return;
      try {store.assertTaskAccess(id,actor(request,['owner','agent']));}catch{reply.raw.end();return;}
      for(const event of store.events(id,cursor)){cursor=event.sequence;reply.raw.write('id: '+cursor+'\ndata: '+JSON.stringify(event)+'\n\n');}
      reply.raw.write(': keep-alive\n\n');
    }
    send();
  });
  app.post('/v1/worker/heartbeat',async(request)=>{
    const who=actor(request,['worker']),body=z.object({authReady:z.boolean(),lastError:z.string().max(2000).nullable().optional()}).parse(request.body);
    return store.heartbeat(who,body.authReady,body.lastError??null);
  });
  app.post('/v1/worker/claim',async(request)=> {
    const who=actor(request,['worker']);store.heartbeat(who,true);return {task:store.claim(who)};
  });
  app.post('/v1/worker/tasks/:id/lease',async(request)=>{
    const who=actor(request,['worker']),{leaseToken}=z.object({leaseToken:idSchema}).parse(request.body);
    return store.keepLease(ID.parse(request.params).id,leaseToken,who);
  });
  app.post('/v1/worker/tasks/:id/events',async(request)=>{
    const who=actor(request,['worker']);
    const body=z.object({leaseToken:idSchema,type:z.enum(['thread','progress','message','tool','execution']),payload:z.unknown()}).parse(request.body);
    if(body.type==='execution') body.payload=z.object({durationMs:z.number().int().nonnegative(),inputTokens:z.number().int().nonnegative(),cachedInputTokens:z.number().int().nonnegative(),outputTokens:z.number().int().nonnegative(),toolCalls:z.number().int().nonnegative(),usageScope:z.enum(['turn','thread_total']).optional(),sdkInputTokens:z.number().int().nonnegative().optional(),sdkCachedInputTokens:z.number().int().nonnegative().optional(),sdkOutputTokens:z.number().int().nonnegative().optional()}).strict().parse(body.payload);
    return store.workerEvent(ID.parse(request.params).id,body.leaseToken,who,body.type,body.payload);
  });
  app.post('/v1/worker/tasks/:id/finish',async(request)=>{
    const who=actor(request,['worker']);
    const body=z.object({leaseToken:idSchema,status:z.enum(['succeeded','needs_input','failed']),result:z.string().nullable(),error:z.string().max(2000).nullable()}).parse(request.body);
    if(body.status!=='failed'){
      if(!body.result) throw new DomainError(422,'result_missing','任务尚未返回结果。');
      const parsed=taskResultSchema.parse(JSON.parse(body.result));
      const task=store.getTask(ID.parse(request.params).id);
      for(const evidence of parsed.evidence??[]) {
        if(store.getRecord(evidence.recordID).version<evidence.version) throw new DomainError(422,'invalid_evidence','返回结果引用了不存在的资料版本。');
      }
      if(task.focus) {
        const feedback=parsed.setFeedback,focus=task.focus;
        if(!feedback||feedback.workoutID!==focus.workoutID||feedback.exerciseID!==focus.exerciseID||feedback.setID!==focus.setID) throw new DomainError(422,'invalid_set_feedback','逐组反馈需要关联正确的训练、动作和组。');
        const record=store.getRecord(focus.workoutID);
        const actual=(record.data as any).exercises.find((exercise:any)=>exercise.id===focus.exerciseID)?.sets.find((set:any)=>set.id===focus.setID);
        if(feedback.recordVersion>record.version||(feedback.recordVersion===record.version&&feedback.completed!==actual?.completed)) throw new DomainError(422,'invalid_set_status','反馈中的完成状态与所读记录不一致。');
      }
      if(task.purpose==='identify_equipment' && (!parsed.equipmentRecognition || parsed.equipmentRecognition.matches.some(match=>!catalogIDs.has(match.catalogID)))) {
        throw new DomainError(422,'invalid_equipment_match','器械识别需要返回动作库中的有效候选。');
      }
      if((parsed.questions.length>0)!==(body.status==='needs_input')) throw new DomainError(422,'result_status','任务状态与追问不一致。');
    }
    return store.publicTask(store.finish(ID.parse(request.params).id,body.leaseToken,who,body.status,body.result,body.error));
  });
  registerImportExport(app,store,actor);
  registerAgentChecks(app,store,hooks,owner);
  app.post('/mcp',async(request,reply)=>{
    const value=context(request);
    const provider=replyProvider(store,value.actor),msg=request.body as {method?:string};
    if(provider==='dot'&&(msg?.method==='server/discover'||String(msg?.method).startsWith('events/')))
      return dotEvents.rpc(value.actor,msg);
    if(provider||isGrokClient(store,value.actor))return handleGrokMCP(store,value.actor,request,reply,provider);
    // The public gateway passes the caller's client product as x-boji-client; a link waits for approval on first use or a new source.
    const pending=linkGate(store,value.actor,clientFingerprint((request.headers['x-boji-client'] as string|undefined)??request.headers['user-agent']));
    if(pending)value.actor={...value.actor,pendingApproval:pending};
    return handleMCP(store,value,request,reply);
  });
  app.get('/mcp',async(_request,reply)=>reply.code(405).send({error:'method_not_allowed'}));
  app.delete('/mcp',async(_request,reply)=>reply.code(405).send({error:'method_not_allowed'}));
  app.addHook('onClose',async()=>{dotEvents.stop();hooks?.stop();store.close();});
  return app;
}
