import { enqueueReview } from './review-policy.js';
import { Collaboration } from './collaboration.js';
import { DatabaseSync } from 'node:sqlite';
import { isDeepStrictEqual } from 'node:util';
import { createHash, createHmac, randomBytes, randomUUID, timingSafeEqual } from 'node:crypto';
import { chmodSync, mkdirSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { dataSchemas, saveRecordSchema, taskInputSchema, type Actor, type MutationContext, type RecordKind, type SaveRecordInput, type Task, type WorkspaceRecord } from './schema.js';
import { routeTask } from './model-policy.js';
import { EventEmitter } from 'node:events';
import { beginExternalSchema, progressExternalSchema, finishExternalSchema } from './external-schema.js';

import { DomainError } from './domain-error.js';
export { DomainError };
type Workout = ReturnType<typeof dataSchemas.workout.parse>;
// Wholesale Agent saves must not erase local facts. Explicit corrections use update_training_set.
function preserveRecordedSets(original:Workout, next:Workout) {
  for (const ex of original.exercises) {
    const recorded=ex.sets.filter(s=>s.completed || s.skipped || s.firstCompletedAt || s.notes ||
      s.weightKg!=null || s.reps!=null || s.distanceKm!=null || s.durationSeconds!=null || s.exertion!=null);
    if (!recorded.length) continue;
    const target=next.exercises.find(item=>item.id===ex.id);
    const sets=new Map(target?.sets.map(s=>[s.id,s]));
    if (!target || target.catalogID!==ex.catalogID || target.name!==ex.name || target.kind!==ex.kind ||
        next.status==='planned' && original.status!=='planned' || recorded.some(s=>!isDeepStrictEqual(s,sets.get(s.id)))) {
      throw new DomainError(409,'recorded_set_conflict','整条保存会改动已记录组。重新读取训练，用户明确要求纠正时请使用 update_training_set。');
    }
  }
}
function checkPlannedProposal(workout:Workout) {
  if (workout.status !== 'planned') return;
  const sets = workout.exercises.flatMap(ex => ex.sets);
  if (!sets.some(s => !s.skipped)) {
    throw new DomainError(422, 'proposal_empty', '单次安排至少需要一组可执行训练。');
  }
  if (workout.startedAt || workout.endedAt || sets.some(s => s.completed || s.firstCompletedAt ||
      s.reps != null || s.weightKg != null || s.durationSeconds != null || s.distanceKm != null || s.exertion != null)) {
    throw new DomainError(422, 'proposal_actuals', '待开始的调整不可写入实际数据，请将目标写在 targets。');
  }
}
const hash = (value: string) => createHash('sha256').update(value).digest('hex');
const now = () => new Date().toISOString();
const json = (value: unknown) => JSON.stringify(value);

export interface ResourceLimits { records:number; attachmentBytes:number }
export interface WorkoutProposal {
  id: string; recordID: string; baseVersion: number; data: unknown; summary: string;
  actorID: string; actorName: string; taskID: string | null;
  status: 'pending' | 'accepted' | 'rejected' | 'superseded';
  createdAt: string; resolvedAt: string | null;
}

export class Store {
  readonly collaboration:Collaboration;
  readonly db: DatabaseSync;
  readonly updates=new EventEmitter();
  private updatePending=false;
  private transactionUpdates:string[]|null=null;
  readonly root: string;
  readonly leaseMilliseconds: number;
  readonly externalLeaseMilliseconds:number;
  readonly resourceLimits:ResourceLimits|undefined;
  private usageCache:{records:number;attachmentBytes:number;expires:number;dataVersion:number}|undefined;
  constructor(root: string, options: { leaseMilliseconds?: number; externalLeaseMilliseconds?:number; resourceLimits?:ResourceLimits } = {}) {
    this.root = resolve(root);
    this.leaseMilliseconds = options.leaseMilliseconds ?? 45000;
    this.externalLeaseMilliseconds=options.externalLeaseMilliseconds??600000;
    this.resourceLimits=options.resourceLimits;
    mkdirSync(this.root, { recursive: true, mode: 0o700 });
    mkdirSync(resolve(this.root, 'attachments'), { recursive: true, mode: 0o700 });
    this.db = new DatabaseSync(resolve(this.root, 'workspace.sqlite'), { timeout: 5000 });
    chmodSync(resolve(this.root, 'workspace.sqlite'), 0o600);
    this.db.exec([
      'PRAGMA journal_mode=WAL', 'PRAGMA foreign_keys=ON',
      'CREATE TABLE IF NOT EXISTS grok_grants (invite_id TEXT PRIMARY KEY, owner_id TEXT NOT NULL, client_id TEXT UNIQUE)',
      'CREATE TABLE IF NOT EXISTS records (id TEXT PRIMARY KEY,kind TEXT NOT NULL,data TEXT NOT NULL,version INTEGER NOT NULL,archived INTEGER NOT NULL DEFAULT 0,created_at TEXT NOT NULL,updated_at TEXT NOT NULL)',
      'CREATE TABLE IF NOT EXISTS changes (seq INTEGER PRIMARY KEY AUTOINCREMENT,id TEXT UNIQUE NOT NULL,record_id TEXT NOT NULL,before_json TEXT,after_json TEXT NOT NULL,actor_id TEXT NOT NULL,actor_name TEXT NOT NULL,actor_role TEXT NOT NULL,task_id TEXT,created_at TEXT NOT NULL,reason TEXT NOT NULL)',
      'CREATE TABLE IF NOT EXISTS agent_activity_hidden (change_id TEXT PRIMARY KEY)',
      'CREATE INDEX IF NOT EXISTS changes_record ON changes(record_id,seq)',
      'CREATE TABLE IF NOT EXISTS requests (id TEXT PRIMARY KEY,fingerprint TEXT NOT NULL,response TEXT NOT NULL)',
      'CREATE TABLE IF NOT EXISTS clients (id TEXT PRIMARY KEY,name TEXT NOT NULL,role TEXT NOT NULL,token_hash TEXT NOT NULL UNIQUE,revoked INTEGER NOT NULL DEFAULT 0,created_at TEXT NOT NULL,last_seen_at TEXT)',
      'CREATE TABLE IF NOT EXISTS pairing (code_hash TEXT PRIMARY KEY,name TEXT NOT NULL,role TEXT NOT NULL,expires INTEGER NOT NULL)',
      'CREATE TABLE IF NOT EXISTS pairing_redemptions (code_hash TEXT PRIMARY KEY,nonce_hash TEXT NOT NULL,client_id TEXT NOT NULL,expires INTEGER NOT NULL)',
      'CREATE TABLE IF NOT EXISTS phone_devices (client_id TEXT PRIMARY KEY REFERENCES clients(id),registered_at TEXT NOT NULL)',
      'CREATE TABLE IF NOT EXISTS phone_receipts (client_id TEXT NOT NULL REFERENCES phone_devices(client_id),record_id TEXT NOT NULL,version INTEGER NOT NULL,saved_at TEXT NOT NULL,PRIMARY KEY(client_id,record_id,version))',
      'CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY,value TEXT NOT NULL)',
      'CREATE TABLE IF NOT EXISTS attachments (id TEXT PRIMARY KEY,mime TEXT NOT NULL,sha256 TEXT NOT NULL,bytes INTEGER NOT NULL,created_at TEXT NOT NULL)',
      'CREATE TABLE IF NOT EXISTS tasks (id TEXT PRIMARY KEY,conversation_id TEXT NOT NULL,prompt TEXT NOT NULL,context_json TEXT NOT NULL,time_zone TEXT NOT NULL,status TEXT NOT NULL,created_at TEXT NOT NULL,updated_at TEXT NOT NULL,result TEXT,error TEXT,thread_id TEXT,worker_id TEXT,lease_token TEXT,lease_expires INTEGER)',
      'CREATE TABLE IF NOT EXISTS routine_followups (event_id TEXT PRIMARY KEY,hook_id TEXT NOT NULL,record_id TEXT NOT NULL,task_id TEXT UNIQUE,question TEXT,answer TEXT,answer_event TEXT UNIQUE,resumed INTEGER DEFAULT 0,delivered INTEGER DEFAULT 0,attempts INTEGER DEFAULT 0,second_run_id TEXT,UNIQUE(hook_id,record_id))',
      'CREATE INDEX IF NOT EXISTS tasks_conversation ON tasks(conversation_id,created_at)',
      'CREATE TABLE IF NOT EXISTS events (seq INTEGER PRIMARY KEY AUTOINCREMENT,task_id TEXT NOT NULL,type TEXT NOT NULL,payload TEXT NOT NULL,created_at TEXT NOT NULL)',
      'CREATE TABLE IF NOT EXISTS workers (id TEXT PRIMARY KEY,name TEXT NOT NULL,last_seen INTEGER NOT NULL,auth_ready INTEGER NOT NULL,last_error TEXT)',
      'CREATE TABLE IF NOT EXISTS computer_agents (client_id TEXT PRIMARY KEY REFERENCES clients(id),provider TEXT NOT NULL,credential_hash TEXT NOT NULL UNIQUE)',
      'CREATE TABLE IF NOT EXISTS workout_proposals (id TEXT PRIMARY KEY,record_id TEXT NOT NULL,base_version INTEGER NOT NULL,proposed_json TEXT NOT NULL,summary TEXT NOT NULL,actor_id TEXT NOT NULL,actor_name TEXT NOT NULL,task_id TEXT,status TEXT NOT NULL DEFAULT \'pending\',created_at TEXT NOT NULL,resolved_at TEXT)',
      'CREATE INDEX IF NOT EXISTS workout_proposals_record ON workout_proposals(record_id,status,created_at)',
    ].join(';') + ';');
    // Additive migration preserves existing records, tasks and paired devices.
    const taskColumns = this.db.prepare('PRAGMA table_info(tasks)').all() as {name:string}[];
    if (!taskColumns.some(column => column.name === 'purpose')) this.db.exec("ALTER TABLE tasks ADD COLUMN purpose TEXT NOT NULL DEFAULT 'general'");
    if (!taskColumns.some(column => column.name === 'attachments_json')) this.db.exec("ALTER TABLE tasks ADD COLUMN attachments_json TEXT NOT NULL DEFAULT '[]'");
    for (const [name, definition] of Object.entries({intent:"TEXT NOT NULL DEFAULT 'routine'",model_tier:'TEXT',model:'TEXT',reasoning_effort:'TEXT',focus_json:'TEXT',execution_json:'TEXT',origin:"TEXT NOT NULL DEFAULT 'app'",provider:'TEXT',external_session_id:'TEXT',external_actor_id:'TEXT',reported_model:'TEXT'})) {
      if (!taskColumns.some(column => column.name === name)) this.db.exec('ALTER TABLE tasks ADD COLUMN '+name+' '+definition);
    }
    const clientColumns=this.db.prepare('PRAGMA table_info(clients)').all() as {name:string}[];
    if (!clientColumns.some(column=>column.name==='created_at')) this.db.exec('ALTER TABLE clients ADD COLUMN created_at TEXT');
    if (!clientColumns.some(column=>column.name==='last_seen_at')) this.db.exec('ALTER TABLE clients ADD COLUMN last_seen_at TEXT');
    // Agent links: access 'read' hides every write; expires_at stops the credential; via marks how it was issued.
    // kinds: JSON array of record kinds the agent may see (null = all). approval/fingerprint gate Agent links on first use.
    for (const [name, definition] of Object.entries({access:"TEXT NOT NULL DEFAULT 'write'",expires_at:'TEXT',via:'TEXT',kinds:'TEXT',approval:'TEXT',fingerprint:'TEXT'})) {
      if (!clientColumns.some(column=>column.name===name)) this.db.exec('ALTER TABLE clients ADD COLUMN '+name+' '+definition);
    }
    this.db.prepare('UPDATE clients SET created_at=? WHERE created_at IS NULL').run(now());
    this.collaboration=new Collaboration(this);
    // This key survives restarts/backups. Only token hashes are stored in client and replay rows.
    this.db.prepare('INSERT OR IGNORE INTO settings(key,value) VALUES(?,?)').run('pairingRetryKey',randomBytes(32).toString('base64url'));
    if (!this.db.prepare('SELECT id FROM clients WHERE role=?').get('owner')) {
      const owner = this.createClient('个人资料管理', 'owner');
      writeFileSync(resolve(this.root, 'owner.secret.json'), json(owner), { mode: 0o600 });
    }
  }
  close() { this.updates.removeAllListeners(); this.db.close(); }
  notify(kind:string) {
    if(this.transactionUpdates){this.transactionUpdates.push(kind);return;}
    if(this.updatePending)return;
    this.updatePending=true;
    queueMicrotask(()=>{this.updatePending=false;this.updates.emit('update');});
  }
  transaction<T>(fn: () => T): T {
    if(this.transactionUpdates)return fn(); // Sub-operations share the outer transaction and notification queue.
    this.db.exec('BEGIN IMMEDIATE');
    this.transactionUpdates=[];
    try { const result = fn(); this.db.exec('COMMIT'); const changed=this.transactionUpdates.length>0;this.transactionUpdates=null;if(changed)this.notify('commit');return result; }
    catch (error) { this.db.exec('ROLLBACK');this.transactionUpdates=null;this.usageCache=undefined;throw error; }
  }
  resourceUsage() {
    // SQL aggregates avoid decoding records/images. Keep exact local deltas; other connections
    // invalidate the cache via data_version, with a 30 second fallback refresh.
    const dataVersion=(this.db.prepare('PRAGMA data_version').get() as {data_version:number}).data_version;
    if(!this.usageCache||this.usageCache.expires<=Date.now()||this.usageCache.dataVersion!==dataVersion) {
      const records=(this.db.prepare('SELECT COUNT(*) AS n FROM records').get() as {n:number}).n;
      const attachmentBytes=(this.db.prepare('SELECT COALESCE(SUM(bytes),0) AS n FROM attachments').get() as {n:number}).n;
      this.usageCache={records,attachmentBytes,expires:Date.now()+30000,dataVersion};
    }
    return {records:this.usageCache.records,attachmentBytes:this.usageCache.attachmentBytes};
  }
  assertResourceQuota(records=0,attachmentBytes=0) {
    if(!this.resourceLimits)return;
    const usage=this.resourceUsage(),limits=this.resourceLimits;
    if(usage.records+records>limits.records)throw new DomainError(409,'quota_records',`记录数量超出配额：当前 ${usage.records} 条，上限 ${limits.records} 条，本次新增 ${records} 条。`,{usage:usage.records,limit:limits.records,additional:records});
    if(usage.attachmentBytes+attachmentBytes>limits.attachmentBytes)throw new DomainError(413,'quota_storage',`附件容量超出配额：当前 ${usage.attachmentBytes} 字节，上限 ${limits.attachmentBytes} 字节，本次新增 ${attachmentBytes} 字节。`,{usage:usage.attachmentBytes,limit:limits.attachmentBytes,additional:attachmentBytes});
  }
  getSetting(key: string) {
    return (this.db.prepare('SELECT value FROM settings WHERE key=?').get(key) as any)?.value ?? null;
  }
  setSetting(key: string, value: string) {
    this.db.prepare('INSERT INTO settings(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value').run(key,value);
    if(key==='agentPaused'&&value==='true')this.collaboration.invalidate();
    this.notify('settings');
  }
  get paused() { return this.getSetting('agentPaused') === 'true'; }
  createClient(name: string, role: Actor['role'], options:{access?:'read'|'write';expiresAt?:string|null;via?:'link'|'invite';kinds?:RecordKind[]|null;approval?:'pending'|'approved'|null;fingerprint?:string|null}={}) {
    const id = randomUUID(), token = randomBytes(32).toString('base64url');
    this.db.prepare('INSERT INTO clients(id,name,role,token_hash,created_at,access,expires_at,via,kinds,approval,fingerprint) VALUES(?,?,?,?,?,?,?,?,?,?,?)')
      .run(id,name,role,hash(token),now(),options.access??'write',options.expiresAt??null,options.via??null,options.kinds?JSON.stringify(options.kinds):null,options.approval??null,options.fingerprint??null);
    return { id, name, role, token };
  }
  authenticate(token?: string): Actor {
    const timestamp=now();
    const row = token ? this.db.prepare('SELECT * FROM clients WHERE token_hash=? AND revoked=0 AND (expires_at IS NULL OR expires_at>?)').get(hash(token),timestamp) as any : null;
    if (!row) throw new DomainError(401,'unauthorized','请先配对设备。');
    const threshold=new Date(Date.now()-60000).toISOString();
    this.db.prepare('UPDATE clients SET last_seen_at=? WHERE id=? AND (last_seen_at IS NULL OR last_seen_at<?)').run(timestamp,row.id,threshold);
    return { id:row.id, name:row.name, role:row.role, ...(row.access==='read'?{access:'read' as const}:{}), ...(row.kinds?{kinds:JSON.parse(row.kinds) as RecordKind[]}:{}), ...(row.via?{via:row.via as 'link'|'invite'}:{}) };
  }
  /** Agent links put the credential into an MCP URL; the token is shown once and only its hash is kept. */
  createAgentLink(name: string, access: 'read'|'write', expiresInDays: number|null, kinds: RecordKind[]|null=null) {
    const live=(this.db.prepare("SELECT COUNT(*) AS n FROM clients WHERE via='link' AND revoked=0 AND (expires_at IS NULL OR expires_at>?)").get(now()) as any).n as number;
    if(live>=20) throw new DomainError(409,'too_many_links','最多保留 20 个 Agent 链接，请先撤销不用的链接。');
    const expiresAt=expiresInDays===null?null:new Date(Date.now()+expiresInDays*86400000).toISOString();
    // A link only works after the owner approves its first use in the App.
    const client=this.createClient(name,'agent',{access,expiresAt,via:'link',kinds,approval:'pending'});
    return {token:client.token,link:this.listAgentLinks().find(link=>link.id===client.id)!};
  }
  /** Agents connected through an App-issued link or invite (the other agent identities are listed by listClients). */
  listAgentLinks() {
    return (this.db.prepare("SELECT id,name,access,expires_at,created_at,last_seen_at,via,kinds,approval,EXISTS(SELECT 1 FROM grok_grants WHERE client_id=clients.id) AS grok FROM clients WHERE via IN ('link','invite') AND revoked=0 ORDER BY created_at DESC,id").all() as any[])
      .map(row=>({id:row.id as string,name:row.grok&&/^cursor$/i.test(row.name.trim())?'Grokbot':row.name as string,via:row.via as 'link'|'invite',access:(row.access==='read'?'read':'write') as 'read'|'write',kinds:(row.kinds?JSON.parse(row.kinds):null) as RecordKind[]|null,
        ...(row.grok?{provider:'grok' as const}:{}),approved:row.approval!=='pending',expiresAt:(row.expires_at??null) as string|null,expired:!!row.expires_at&&row.expires_at<=now(),createdAt:row.created_at as string,lastSeenAt:(row.last_seen_at??null) as string|null}));
  }
  revokeAgentLink(id: string) {
    if(!this.db.prepare("UPDATE clients SET revoked=1 WHERE id=? AND via IN ('link','invite') AND revoked=0").run(id).changes) throw new DomainError(404,'link_not_found','这个 Agent 连接不存在或已撤销。');
    this.collaboration.invalidate(id);
    this.notify('clients');
  }
  createPairing(name: string, role: Actor['role']) {
    const code = randomBytes(12).toString('base64url');
    const expires=Date.now()+600000;
    this.db.prepare('DELETE FROM pairing WHERE expires<=?').run(Date.now());
    this.db.prepare('DELETE FROM pairing_redemptions WHERE expires<=?').run(Date.now());
    this.db.prepare('INSERT INTO pairing(code_hash,name,role,expires) VALUES(?,?,?,?)').run(hash(code),name,role,expires);
    return { code, expiresAt: new Date(expires).toISOString() };
  }
  pair(code: string, nonce?:string, deviceKind?:'phone') {
    return this.transaction(() => {
      const codeHash=hash(code);
      const previous=this.db.prepare('SELECT * FROM pairing_redemptions WHERE code_hash=? AND expires>?').get(codeHash,Date.now()) as any;
      const tokenFor=(value:string)=>createHmac('sha256',this.getSetting('pairingRetryKey')).update(codeHash+':'+value).digest('base64url');
      if(previous) {
        if(!nonce||!timingSafeEqual(Buffer.from(previous.nonce_hash),Buffer.from(hash(nonce))))
          throw new DomainError(401,'pairing_expired','配对码已使用，请重新生成。');
        const token=tokenFor(nonce),client=this.db.prepare('SELECT * FROM clients WHERE id=? AND revoked=0 AND token_hash=?').get(previous.client_id,hash(token)) as any;
        if(!client) throw new DomainError(401,'pairing_expired','连接已撤销，请重新生成配对码。');
        if(deviceKind && client.role!=='owner') throw new DomainError(403,'phone_role','手机只能使用 owner 配对码。');
        return {id:client.id,name:client.name,role:client.role,token};
      }
      const row = this.db.prepare('SELECT * FROM pairing WHERE code_hash=? AND expires>?').get(codeHash,Date.now()) as any;
      if (!row) throw new DomainError(401,'pairing_expired','配对码无效或已过期，请在 Mac 上重新生成。');
      if(deviceKind && row.role!=='owner') throw new DomainError(403,'phone_role','手机只能使用 owner 配对码。');
      this.db.prepare('DELETE FROM pairing WHERE code_hash=?').run(codeHash);
      const client=this.createClient(row.name,row.role);
      if(nonce) {
        client.token=tokenFor(nonce);
        this.db.prepare('UPDATE clients SET token_hash=? WHERE id=?').run(hash(client.token),client.id);
        this.db.prepare('INSERT INTO pairing_redemptions VALUES(?,?,?,?)').run(codeHash,hash(nonce),client.id,row.expires);
      }
      if(deviceKind) this.registerPhone({id:client.id,name:client.name,role:client.role});
      return client;
    });
  }
  registerPhone(actor:Actor) {
    if(actor.role!=='owner') throw new DomainError(403,'phone_role','只有手机的 owner 连接能提交本机保存回执。');
    const result=this.db.prepare('INSERT OR IGNORE INTO phone_devices(client_id,registered_at) VALUES(?,?)').run(actor.id,now());
    return {deviceID:actor.id,newlyRegistered:Number(result.changes)>0,receiptProtocol:1};
  }
  acknowledgePhone(receipts:{recordID:string,version:number}[],actor:Actor) {
    if(actor.role!=='owner'||!this.db.prepare('SELECT 1 FROM phone_devices WHERE client_id=?').get(actor.id))
      throw new DomainError(403,'phone_required','请先登记当前手机连接。');
    return this.transaction(()=>{
      // Validate the entire batch before recording any receipt (including archived/older versions).
      for(const item of receipts) {
        const exists=this.db.prepare("SELECT 1 FROM changes WHERE record_id=? AND json_extract(after_json,'$.version')=?").get(item.recordID,item.version);
        if(!exists) throw new DomainError(422,'receipt_version','回执引用的服务端版本不存在。');
      }
      const savedAt=now();
      for(const item of receipts) this.db.prepare('INSERT OR IGNORE INTO phone_receipts VALUES(?,?,?,?)').run(actor.id,item.recordID,item.version,savedAt);
      return {accepted:receipts.length};
    });
  }
  phoneDelivery(recordID:string,version:number,deviceID?:string) {
    const record=this.getRecord(recordID);
    if(!this.db.prepare("SELECT 1 FROM changes WHERE record_id=? AND json_extract(after_json,'$.version')=?").get(recordID,version))
      throw new DomainError(422,'receipt_version','要查询的服务端版本不存在。');
    const rows=this.db.prepare("SELECT c.id,c.name,c.revoked,p.registered_at FROM clients c LEFT JOIN phone_devices p ON p.client_id=c.id WHERE c.role='owner' AND (? IS NULL OR c.id=?) AND (p.client_id IS NOT NULL OR ? IS NOT NULL) ORDER BY c.created_at,c.id").all(deviceID??null,deviceID??null,deviceID??null) as any[];
    if(deviceID&&!rows.length) throw new DomainError(404,'device_not_found','找不到此手机连接。');
    return {recordID,version,serverVersion:record.version,serverSaved:true,readAt:now(),devices:rows.map(row=>{
      const exact=this.db.prepare('SELECT saved_at FROM phone_receipts WHERE client_id=? AND record_id=? AND version=?').get(row.id,recordID,version) as any;
      const latest=this.db.prepare('SELECT version,saved_at FROM phone_receipts WHERE client_id=? AND record_id=? ORDER BY version DESC LIMIT 1').get(row.id,recordID) as any;
      return {deviceID:row.id,name:row.name,revoked:!!row.revoked,receiptSupported:!!row.registered_at,
        state:exact?'phone_saved':latest?.version>version?'phone_saved_newer_version':row.registered_at?'awaiting_receipt':'unsupported',
        savedAt:exact?.saved_at??null,latestSavedVersion:latest?.version??null};
    }),meaning:'手机保存回执由 App 在本机数据库保存成功后上报；不代表用户已查看，也不保证所有附件已下载。'};
  }
  listClients() { return this.db.prepare("SELECT c.id,CASE WHEN lower(trim(c.name))='cursor' AND EXISTS(SELECT 1 FROM grok_grants WHERE client_id=c.id) THEN 'Grokbot' ELSE c.name END name,c.role,c.revoked,c.created_at,c.last_seen_at,c.via,p.registered_at FROM clients c LEFT JOIN phone_devices p ON p.client_id=c.id").all().map((row:any)=>({id:row.id,name:row.name,role:row.role,revoked:!!row.revoked,createdAt:row.created_at,lastSeenAt:row.last_seen_at,via:row.via??null,deviceKind:row.registered_at?'phone':null,receiptSupported:!!row.registered_at})); }
  revokeClient(id: string, actor: Actor) {
    if (id === actor.id) throw new DomainError(409,'self_revoke','请用另一台已配对设备撤销此凭据。');
    this.db.prepare('UPDATE clients SET revoked=1 WHERE id=?').run(id);
    this.collaboration.invalidate(id);
  }
  private decodeRecord(row: any): WorkspaceRecord {
    return { id:row.id,kind:row.kind,data:JSON.parse(row.data),version:row.version,archived:!!row.archived,createdAt:row.created_at,updatedAt:row.updated_at };
  }
  getRecord(id: string) {
    const row = this.db.prepare('SELECT * FROM records WHERE id=?').get(id);
    if (!row) throw new DomainError(404,'record_not_found','这条资料不存在。');
    return this.decodeRecord(row);
  }
  listRecords(kind?: string, query?: string, includeArchived=false) {
    return this.db.prepare('SELECT * FROM records WHERE (? IS NULL OR kind=?) AND (?=1 OR archived=0) ORDER BY updated_at DESC,id DESC').all(kind??null,kind??null,includeArchived?1:0)
      .map(row=>this.decodeRecord(row))
      .filter(row=>!query || json(row.data).toLowerCase().includes(query.toLowerCase()));
  }
  idempotent<T>(requestID: string, payload: unknown, action:()=>T): T {
    const fingerprint = hash(json(payload));
    const previous = this.db.prepare('SELECT * FROM requests WHERE id=?').get(requestID) as any;
    if (previous) {
      if (previous.fingerprint !== fingerprint) throw new DomainError(409,'request_reused','请求编号已用于另一项操作。');
      return JSON.parse(previous.response);
    }
    const response = action();
    this.db.prepare('INSERT INTO requests(id,fingerprint,response) VALUES(?,?,?)').run(requestID,fingerprint,json(response));
    return response;
  }
  assertRecordAccess(id:string,actor:Actor) {
    const record=this.getRecord(id);
    if(actor.kinds&&!actor.kinds.includes(record.kind))throw new DomainError(404,'record_not_found','这条资料不存在。');
    return record;
  }
  assertTaskAccess(id:string,actor:Actor) {
    const task=this.getTask(id);
    if(!this.collaboration.taskVisible(task,actor))throw new DomainError(404,'task_not_found','任务不存在。');
    for(const recordID of actor.kinds?task.contextIDs:[])this.assertRecordAccess(recordID,actor);
    return task;
  }
  assertAttachmentAccess(id:string,actor:Actor) {
    if(actor.kinds&&!this.listRecords('meal').some(record=>actor.kinds!.includes(record.kind)&&((record.data as any).attachmentIDs??[]).includes(id))) {
      throw new DomainError(404,'attachment_not_found','照片不存在。');
    }
    return this.getAttachment(id);
  }
  assertMutation(context: MutationContext, proposal=false) {
    const r=this.collaboration.forTask(context.taskID);
    if(r){
      this.collaboration.assertActive(r,context.taskID!,context.actor);
      if(!proposal||r.mode!=='proposal')throw new DomainError(403,'collaboration_write_denied','协作中只能按用户授权提交待确认的训练提案。');
    }
    if (context.actor.role !== 'owner' && this.paused) throw new DomainError(423,'agent_paused','Agent 已暂停，资料仍可读取。');
    if (context.actor.access === 'read') throw new DomainError(403,'read_only_link','这个 Agent 链接只读，不能修改资料。可在波吉 App 里生成允许修改的链接。');
    if(context.actor.role==='agent') {
      if(!context.taskID)throw new DomainError(422,'external_task_required','先登记外部任务，并在写入时提供 taskID。');
      this.assertExternalTask(context.taskID,context.actor);
    }
    if (context.actor.role === 'worker') {
      const task = context.taskID ? this.db.prepare('SELECT * FROM tasks WHERE id=?').get(context.taskID) as any : null;
      if (!task || task.status !== 'running' || task.worker_id !== context.actor.id || task.lease_token !== context.leaseToken || task.lease_expires < Date.now()) {
        throw new DomainError(409,'lease_invalid','任务已停止或执行权已失效，不能继续修改资料。');
      }
      if (task.purpose === 'identify_equipment') throw new DomainError(403,'recognition_read_only','器械识别只返回动作候选，不修改训练记录。');
    }
  }
  saveRecord(input: SaveRecordInput, context: MutationContext) {
    input = saveRecordSchema.parse(input);
    const data = dataSchemas[input.kind].parse(input.data);
    return this.transaction(()=> {
      this.assertMutation(context);
      if(context.actor.kinds) {
        if(!context.actor.kinds.includes(input.kind))throw new DomainError(403,'kind_out_of_scope','这个连接没有开放这类资料。');
        if(this.db.prepare('SELECT id FROM records WHERE id=?').get(input.id))this.assertRecordAccess(input.id,context.actor);
        if(input.kind==='meal')for(const id of (data as any).attachmentIDs)this.assertAttachmentAccess(id,context.actor);
      }
      return this.idempotent(context.actor.id+':'+input.requestID,{...input,data,...(context.taskID?{taskID:context.taskID}:{})},()=> {
        const existing = this.db.prepare('SELECT * FROM records WHERE id=?').get(input.id);
        const before = existing ? this.decodeRecord(existing) : null;
        if ((before?.version??0) !== input.expectedVersion) throw new DomainError(409,'version_conflict','资料已在另一端更新，请先查看差异。',{ latest:before });
        if (before && before.kind !== input.kind) throw new DomainError(409,'kind_conflict','资料类型不能修改。');
        if (input.kind === 'body' && context.actor.role !== 'owner') {
          const measurement = dataSchemas.body.parse(data);
          if(measurement.source !== 'agent' || measurement.healthKitUUID !== undefined)
            throw new DomainError(422,'body_source','助手只能提交来源为 agent 的身体记录，不能填写 Apple 健康样本编号。');
        }
        if (before && input.kind === 'workout' && context.actor.role !== 'owner') {
          preserveRecordedSets(dataSchemas.workout.parse(before.data),data as Workout);
        }
        if (input.kind === 'profile' && input.id !== 'profile') throw new DomainError(422,'profile_id','个人目标资料使用固定编号 profile。');
        if (input.kind === 'meal') {
          for (const id of (data as any).attachmentIDs) if (!this.db.prepare('SELECT id FROM attachments WHERE id=?').get(id)) throw new DomainError(422,'attachment_missing','照片尚未上传，请完成上传后再同步。');
        }
        const after:WorkspaceRecord = { id:input.id,kind:input.kind,data,version:(before?.version??0)+1,archived:false,createdAt:before?.createdAt??now(),updatedAt:now() };
        this.writeRecord(after,before,context,'save');
        return after;
      });
    });
  }
  mutateWorkout(id:string,expectedVersion:number,requestID:string,operation:unknown,context:MutationContext,transform:(data:unknown)=>unknown) {
    return this.transaction(()=> {
      this.assertMutation(context);
      return this.idempotent(context.actor.id+':'+requestID,{operation,taskID:context.taskID??null},()=> {
        const before=this.assertRecordAccess(id,context.actor);
        if(before.kind!=='workout'||before.archived)throw new DomainError(422,'workout_required','请提供未归档的训练。');
        if(before.version!==expectedVersion)throw new DomainError(409,'version_conflict','训练已更新，请重新读取。',{latest:before});
        const data=dataSchemas.workout.parse(transform(before.data));
        const after={...before,data,version:before.version+1,updatedAt:now()};
        this.writeRecord(after,before,context,'save');return after;
      });
    });
  }
  private writeRecord(after:WorkspaceRecord,before:WorkspaceRecord|null,context:MutationContext,reason:string) {
    if(context.actor.kinds&&!context.actor.kinds.includes(after.kind))throw new DomainError(403,'kind_out_of_scope','这个 Agent 连接没有开放这类资料。');
    // The owner saves timer transitions. No approval, history replay or agent
    // mutation may interrupt a running set or resurrect an old timer.
    if(after.kind==='workout' && !(context.actor.role==='owner' && (reason==='save'||reason==='archive'))) {
      const running=(data:unknown)=>(data as Workout).exercises.some(ex=>ex.sets.some(s=>s.setStartedAt));
      if((before && running(before.data)) || running(after.data))
        throw new DomainError(409,'active_set','请先完成或停止当前组，再核对修改。');
    }
    this.assertResourceQuota(before?0:1);
    // Keep the invariant for saves, restores and undo, inside the write transaction.
    const healthKitUUID=(after.data as any).healthKitUUID;
    if(after.kind==='body'&&!after.archived&&healthKitUUID!==undefined) {
      const duplicate=this.db.prepare("SELECT id FROM records WHERE kind='body' AND archived=0 AND id<>? AND json_extract(data,'$.healthKitUUID')=? LIMIT 1").get(after.id,healthKitUUID) as {id:string}|undefined;
      if(duplicate)throw new DomainError(409,'body_duplicate','该健康样本已有未归档的体重记录。',{existingID:duplicate.id});
    }
    this.db.prepare('INSERT INTO records(id,kind,data,version,archived,created_at,updated_at) VALUES(?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET data=excluded.data,version=excluded.version,archived=excluded.archived,updated_at=excluded.updated_at')
      .run(after.id,after.kind,json(after.data),after.version,after.archived?1:0,after.createdAt,after.updatedAt);
    if(!before&&this.usageCache)this.usageCache.records++;
    this.db.prepare('INSERT INTO changes(id,record_id,before_json,after_json,actor_id,actor_name,actor_role,task_id,created_at,reason) VALUES(?,?,?,?,?,?,?,?,?,?)')
      .run(randomUUID(),after.id,before?json(before):null,json(after),context.actor.id,context.actor.name,context.actor.role,context.taskID??null,now(),reason);
    this.collaboration.recordChanged(after);
    if(context.actor.role==='owner'&&reason==='save')enqueueReview(this,before,after,context.actor);
    this.notify('records');
    if(context.taskID&&context.actor.role==='agent')this.db.prepare('UPDATE tasks SET lease_expires=? WHERE id=?').run(Date.now()+this.externalLeaseMilliseconds,context.taskID);
  }
  decodeProposal(row: any): WorkoutProposal {
    return {
      id: row.id, recordID: row.record_id, baseVersion: row.base_version, data: JSON.parse(row.proposed_json),
      summary: row.summary, actorID: row.actor_id, actorName: row.actor_name, taskID: row.task_id ?? null,
      status: row.status, createdAt: row.created_at, resolvedAt: row.resolved_at ?? null,
    };
  }
  createWorkoutProposal(input: { recordID: string; baseVersion: number; data: unknown; summary: string; requestID: string }, context: MutationContext): WorkoutProposal {
    const data = dataSchemas.workout.parse(input.data);
    const summary = String(input.summary ?? '').trim();
    if (!summary || summary.length > 500) throw new DomainError(422, 'invalid_proposal_summary', '请提供 1–500 字的修改摘要。');
    return this.transaction(() => {
      this.assertMutation(context,true);
      const r=this.collaboration.forTask(context.taskID);
      if(r){
        if(context.actor.kinds&&!context.actor.kinds.includes('workout'))throw new DomainError(403,'kind_out_of_scope','未授权训练。');
        // A draft can introduce a plan reference. For an assigned existing
        // workout, prepare() enforces unchanged plan ID, day and version.
        // Its source plan never has to be opened by a workout-only agent.
        if(input.baseVersion===0){
          if(data.planID)this.assertRecordAccess(data.planID,context.actor);
        }else this.assertRecordAccess(input.recordID,context.actor);
        return this.idempotent(context.actor.id+':proposal:'+input.requestID,{...input,taskID:context.taskID},()=>{
          const next=this.collaboration.prepare(context.taskID!,r,input.recordID,input.baseVersion,data);
          checkPlannedProposal(next.data);
          const stamp=now(),key=randomUUID();
          this.db.prepare("UPDATE workout_proposals SET status='superseded',resolved_at=? WHERE task_id=? AND status='pending'").run(stamp,context.taskID!);
          this.db.prepare("INSERT INTO workout_proposals(id,record_id,base_version,proposed_json,summary,actor_id,actor_name,task_id,status,created_at) VALUES(?,?,?,?,?,?,?,?,'pending',?)")
            .run(key,input.recordID,next.version,json(next.data),summary,context.actor.id,context.actor.name,context.taskID!,stamp);
          return this.decodeProposal(this.db.prepare('SELECT * FROM workout_proposals WHERE id=?').get(key));
        });
      }
      const record = this.assertRecordAccess(input.recordID, context.actor);
      if (record.kind !== 'workout' || record.archived) throw new DomainError(422, 'workout_required', '请提供未归档的训练记录。');
      return this.idempotent(context.actor.id + ':proposal:' + input.requestID, { recordID: input.recordID, baseVersion: input.baseVersion, data, summary, taskID: context.taskID ?? null }, () => {
        const timestamp = now();
        if (record.version !== input.baseVersion) throw new DomainError(409, 'version_conflict', '训练已更新，请重新读取。', { latest: record });
        const current = dataSchemas.workout.parse(record.data);
        if (current.status === 'completed' || current.endedAt || data.status !== current.status ||
            current.planID !== data.planID || current.planDayID !== data.planDayID || current.planVersion !== data.planVersion ||
            current.occurredAt !== data.occurredAt || current.startedAt !== data.startedAt || current.endedAt !== data.endedAt) {
          throw new DomainError(422, 'proposal_scope', '只能调整单次待开始或进行中的训练内容，不得改变归属、日期或训练阶段。');
        }
        checkPlannedProposal(data);
        // Supersede older unresolved proposals from the same actor on the same workout so the phone sees one clean latest proposal.
        this.db.prepare("UPDATE workout_proposals SET status='superseded',resolved_at=? WHERE record_id=? AND actor_id=? AND status='pending' AND NOT EXISTS (SELECT 1 FROM collaboration_runs x WHERE x.task_id=workout_proposals.task_id)")
          .run(timestamp, input.recordID, context.actor.id);
        const id = randomUUID();
        this.db.prepare('INSERT INTO workout_proposals(id,record_id,base_version,proposed_json,summary,actor_id,actor_name,task_id,status,created_at) VALUES(?,?,?,?,?,?,?,?,?,?)')
          .run(id, input.recordID, input.baseVersion, json(data), summary, context.actor.id, context.actor.name, context.taskID ?? null, 'pending', timestamp);
        if (context.taskID && context.actor.role === 'agent') {
          this.db.prepare('UPDATE tasks SET lease_expires=? WHERE id=?').run(Date.now() + this.externalLeaseMilliseconds, context.taskID);
        }
        this.notify('proposals');
        return this.decodeProposal(this.db.prepare('SELECT * FROM workout_proposals WHERE id=?').get(id));
      });
    });
  }
  listWorkoutProposals(actor: Actor, options: { recordID?: string; status?: 'pending' | 'all' } = {}): WorkoutProposal[] {
    if (actor.kinds && !actor.kinds.includes('workout')) return [];
    const status = options.status ?? 'pending';
    const author = actor.role === 'owner' ? null : actor.id;
    const rows = this.db.prepare(
      'SELECT * FROM workout_proposals WHERE NOT EXISTS (SELECT 1 FROM collaboration_runs x WHERE x.task_id=workout_proposals.task_id) AND (? IS NULL OR actor_id=?) AND (? IS NULL OR record_id=?) AND (?=\'all\' OR status=\'pending\') ORDER BY created_at DESC LIMIT 100'
    ).all(author, author, options.recordID ?? null, options.recordID ?? null, status) as any[];
    return rows.map(row => this.decodeProposal(row));
  }
  resolveWorkoutProposal(
    id: string,
    input: { decision: 'accept' | 'reject'; expectedVersion?: number; requestID?: string; mergedData?: unknown },
    actor: Actor,
  ): { proposal: WorkoutProposal; record: WorkspaceRecord | null } {
    if (actor.role !== 'owner') throw new DomainError(403, 'forbidden', '只有手机端用户可确认或拒绝 Agent 的训练修改提案。');
    return this.transaction(() => {
      const row = this.db.prepare('SELECT * FROM workout_proposals WHERE id=?').get(id) as any;
      if (!row) throw new DomainError(404, 'proposal_not_found', '修改提案不存在。');
      const existing = this.decodeProposal(row);
      const execute = () => {
        const timestamp = now();
        const r=this.collaboration.forTask(existing.taskID);
        if(r){
          if(existing.status!=='pending')throw new DomainError(409,'proposal_closed','提案已处理。');
          this.collaboration.decide(existing,input.decision);
          if(input.decision==='accept'){
            if(input.expectedVersion!==existing.baseVersion || input.mergedData!==undefined)
              throw new DomainError(409,'version_conflict','请刷新差异后重新确认。');
            if(existing.baseVersion===0){
              const data=dataSchemas.workout.parse(existing.data);
              this.collaboration.checkDraft(data,JSON.parse(r.context));
              if(this.db.prepare('SELECT 1 FROM records WHERE id=?').get(existing.recordID))throw new DomainError(409,'version_conflict','编号已使用。');
              this.assertResourceQuota(1);
              const record={id:existing.recordID,kind:'workout' as const,data,version:1,archived:false,createdAt:timestamp,updatedAt:timestamp};
              this.writeRecord(record,null,{actor,taskID:existing.taskID!},'proposal_accept');
              this.db.prepare("UPDATE workout_proposals SET status='accepted',resolved_at=? WHERE id=?").run(timestamp,id);
              return {proposal:this.decodeProposal(this.db.prepare('SELECT * FROM workout_proposals WHERE id=?').get(id)),record};
            }
          }
        }
        if (input.decision === 'reject') {
          if (existing.status === 'pending') {
            this.db.prepare("UPDATE workout_proposals SET status='rejected',resolved_at=? WHERE id=?").run(timestamp, id);
            this.notify('proposals');
          }
          const updated = this.decodeProposal(this.db.prepare('SELECT * FROM workout_proposals WHERE id=?').get(id));
          return { proposal: updated, record: null };
        }
        if (existing.status === 'rejected' || existing.status === 'superseded') {
          throw new DomainError(409, 'proposal_closed', '这条修改提案已失效或已拒绝。');
        }
        const beforeRow = this.db.prepare('SELECT * FROM records WHERE id=?').get(existing.recordID);
        if (!beforeRow) throw new DomainError(404, 'not_found', '训练记录不存在。');
        const before = this.decodeRecord(beforeRow);
        if (before.kind !== 'workout' || before.archived) throw new DomainError(422, 'workout_required', '训练记录已归档，无法应用修改。');
        if (existing.status === 'accepted') {
          return { proposal: existing, record: before };
        }
        if (before.version !== existing.baseVersion || before.version !== input.expectedVersion) {
          throw new DomainError(409, 'version_conflict', '资料已在另一端更新，请重新合并后再确认。', { latest: before });
        }
        const finalData = dataSchemas.workout.parse(input.mergedData !== undefined ? input.mergedData : existing.data);
        const original = dataSchemas.workout.parse(before.data);
        if (finalData.planID !== original.planID || finalData.planDayID !== original.planDayID ||
            finalData.planVersion !== original.planVersion || finalData.occurredAt !== original.occurredAt ||
            finalData.status !== original.status || finalData.startedAt !== original.startedAt || finalData.endedAt !== original.endedAt) {
          throw new DomainError(422, 'proposal_scope', '只允许修改本次安排。');
        }
        checkPlannedProposal(finalData);
        // When the owner accepts a different target mid-session, the last actual
        // weight must not silently override it. Leave recorded and manual sets alone.
        if (r && original.status === 'in_progress') {
          for (const exercise of finalData.exercises) {
            const previous = original.exercises.find(ex => ex.id === exercise.id);
            const weight = exercise.targets?.weightKg;
            if (!previous || weight == null || weight === previous.targets?.weightKg) continue;
            for (const set of exercise.sets) {
              if (set.completed || set.skipped || set.firstCompletedAt || set.notes || set.useTargetValues === false ||
                  set.weightKg != null || set.reps != null || set.durationSeconds != null ||
                  set.distanceKm != null || set.exertion != null) continue;
              set.useTargetValues = true;
            }
          }
        }
        // An owner can explicitly correct a misplaced set. IDs need only be unique within each exercise.
        const kept = new Map<string,number>();
        for (const ex of finalData.exercises) for (const s of ex.sets) {
          if (s.completed && !s.skipped) kept.set(s.id,(kept.get(s.id) ?? 0)+1);
        }
        for (const ex of original.exercises) for (const s of ex.sets) {
          if (!s.completed || s.skipped) continue;
          const remaining = kept.get(s.id);
          if (!remaining) throw new DomainError(409, 'proposal_recorded_set', '调整会移除已经完成的组，请先核对训练。');
          kept.set(s.id,remaining-1);
        }
        const after: WorkspaceRecord = { ...before, data: finalData, version: before.version + 1, updatedAt: timestamp };
        this.writeRecord(after, before, { actor, taskID: existing.taskID ?? undefined }, 'proposal_accept');
        this.db.prepare("UPDATE workout_proposals SET status='accepted',resolved_at=? WHERE id=?").run(timestamp, id);
        this.notify('proposals');
        const updated = this.decodeProposal(this.db.prepare('SELECT * FROM workout_proposals WHERE id=?').get(id));
        return { proposal: updated, record: after };
      };
      if (input.requestID) {
        return this.idempotent(actor.id + ':proposal_resolve:' + input.requestID, { id, decision: input.decision, expectedVersion: input.expectedVersion ?? null, mergedData: input.mergedData ?? null }, execute);
      }
      return execute();
    });
  }
  archiveRecord(id:string,expectedVersion:number,requestID:string,context:MutationContext) {
    return this.transaction(()=> {
      this.assertMutation(context);
      return this.idempotent(context.actor.id+':'+requestID,{id,expectedVersion,archive:true,...(context.taskID?{taskID:context.taskID}:{})},()=> {
        const before=this.assertRecordAccess(id,context.actor);
        if (before.version!==expectedVersion) throw new DomainError(409,'version_conflict','资料已有新版本。',{latest:before});
        const after={...before,archived:true,version:before.version+1,updatedAt:now()};
        if(before.kind==='workout' && context.actor.role==='owner'){
          after.data=structuredClone(before.data);
          for(const ex of (after.data as Workout).exercises)for(const set of ex.sets)delete set.setStartedAt;
        }
        this.writeRecord(after,before,context,'archive'); return after;
      });
    });
  }
  changes(taskID?:string) {
    return this.db.prepare('SELECT * FROM changes WHERE (? IS NULL OR task_id=?) ORDER BY seq DESC LIMIT 500').all(taskID??null,taskID??null).map((row:any)=>({
      id:row.id,sequence:row.seq,recordID:row.record_id,before:row.before_json?JSON.parse(row.before_json):null,after:JSON.parse(row.after_json),
      actorName:row.actor_name,actorRole:row.actor_role,taskID:row.task_id,createdAt:row.created_at,reason:row.reason,
    }));
  }
  undoChanges(changeIDs:string[],requestID:string,actor:Actor) {
    return this.transaction(()=> this.idempotent(actor.id+':'+requestID,{changeIDs,undo:true},()=>this.undoSelectedChanges(changeIDs,actor)));
  }
  private undoSelectedChanges(changeIDs:string[],actor:Actor) {
    const selected=changeIDs.map(id=>{
      const row=this.db.prepare('SELECT * FROM changes WHERE id=?').get(id) as any;
      if (!row) throw new DomainError(404,'change_not_found','修改记录不存在。');
      return row;
    }).sort((a,b)=>b.seq-a.seq);
    const results:WorkspaceRecord[]=[];
    for(const row of selected) {
      const current=this.getRecord(row.record_id), originalAfter=JSON.parse(row.after_json) as WorkspaceRecord;
      const previousUndo=results.find(record=>record.id===current.id);
      if (!previousUndo && current.version!==originalAfter.version) throw new DomainError(409,'undo_conflict','撤销目标之后还有新修改，请先检查差异。',{latest:current});
      if (previousUndo && (json(current.data)!==json(originalAfter.data)||current.archived!==originalAfter.archived)) throw new DomainError(409,'undo_conflict','所选修改之间还有其他变更。',{latest:current});
      const originalBefore=row.before_json?JSON.parse(row.before_json) as WorkspaceRecord:null;
      const after:WorkspaceRecord={...current,data:originalBefore?.data??current.data,archived:originalBefore?originalBefore.archived:true,version:current.version+1,updatedAt:now()};
      if(row.reason==='archive' && current.kind==='workout')after.data=current.data;
      this.writeRecord(after,current,{actor},'undo:'+row.id);
      if(row.task_id && row.reason==='proposal_accept')this.collaboration.undone(row.task_id);
      results.unshift(after);
    }
    return {records:results,undoneChangeIDs:selected.map(row=>row.id)};
  }
  taskUndoableChanges(taskID:string) {
    const rows=this.db.prepare("SELECT c.* FROM changes c WHERE c.task_id=? AND c.reason NOT LIKE 'undo:%' AND NOT EXISTS (SELECT 1 FROM changes undo WHERE undo.reason='undo:' || c.id) ORDER BY c.seq DESC").all(taskID) as any[];
    return rows.map(row=>row.id);
  }
  undoTaskChanges(taskID:string,requestID:string,actor:Actor) {
    return this.transaction(()=>this.idempotent(actor.id+':'+requestID,{taskID,undoTask:true},()=>{
      this.getTask(taskID);
      const changeIDs=this.taskUndoableChanges(taskID);
      if(!changeIDs.length) throw new DomainError(409,'nothing_to_undo','该任务没有可撤销的修改。');
      return this.undoSelectedChanges(changeIDs,actor);
    }));
  }
  agentActivity(before:number|undefined,limit:number) {
    const rows=this.db.prepare('SELECT * FROM changes WHERE actor_role<>? AND id NOT IN (SELECT change_id FROM agent_activity_hidden) AND (? IS NULL OR seq<?) ORDER BY seq DESC LIMIT ?').all('owner',before??null,before??null,limit+1) as any[];
    const page=rows.slice(0,limit),hasMore=rows.length>limit;
    const undone=new Set((this.db.prepare("SELECT substr(reason,6) AS id FROM changes WHERE reason LIKE 'undo:%'").all() as any[]).map(row=>row.id));
    const taskRows=new Map<string,any>();
    for(const row of page) if(row.task_id&&!taskRows.has(row.task_id)) taskRows.set(row.task_id,this.db.prepare('SELECT * FROM tasks WHERE id=?').get(row.task_id));
    const groups=new Map<string,any>();
    for(const row of page) {
      const key=row.task_id?'task:'+row.task_id:'change:'+row.id;
      let group=groups.get(key);
      if(!group) {
        const task=row.task_id?taskRows.get(row.task_id):null,result=task?.result?this.summary(task.result):null;
        group={id:key,taskID:row.task_id??null,actorID:row.actor_id,actorName:row.actor_name,actorRole:row.actor_role,provider:task?.provider??null,origin:task?.origin??null,status:task?.status??null,prompt:task?.prompt??null,summary:result,startedAt:row.created_at,finishedAt:row.created_at,changes:[],undoable:false};
        groups.set(key,group);
      }
      const after=JSON.parse(row.after_json) as WorkspaceRecord;
      const recordTitle=after.kind==='profile'?'目标与偏好':after.kind==='body'?'体重记录':typeof (after.data as any)?.title==='string'?(after.data as any).title:null;
      const change={id:row.id,sequence:row.seq,recordID:row.record_id,recordKind:after.kind,recordTitle,createdAt:row.created_at,reason:row.reason,undone:undone.has(row.id)};
      group.changes.push(change);group.undoable||=!change.undone;
      if(row.created_at<group.startedAt)group.startedAt=row.created_at;
      if(row.created_at>group.finishedAt)group.finishedAt=row.created_at;
    }
    return {groups:[...groups.values()],nextBefore:hasMore?page.at(-1)!.seq:null};
  }
  private summary(result:string) {
    try { const parsed=JSON.parse(result); return typeof parsed?.summary==='string'?parsed.summary.slice(0,300):result.slice(0,300); }
    catch { return result.slice(0,300); }
  }
  sync(after:number) {
    const rows=this.db.prepare('SELECT seq,after_json FROM changes WHERE seq>? ORDER BY seq LIMIT 300').all(after) as any[];
    const records=new Map<string,WorkspaceRecord>();
    for(const row of rows){ const record=JSON.parse(row.after_json); records.set(record.id,record); }
    return {cursor:rows.at(-1)?.seq??after,records:[...records.values()],hasMore:rows.length===300};
  }
  addAttachment(id:string,mime:string,bytes:Buffer) {
    const digest=createHash('sha256').update(bytes).digest('hex');
    const existing=this.db.prepare('SELECT * FROM attachments WHERE id=?').get(id) as any;
    if(existing && existing.sha256!==digest) throw new DomainError(409,'attachment_conflict','照片编号已用于另一张照片。');
    this.assertResourceQuota(0,existing?0:bytes.length);
    writeFileSync(resolve(this.root,'attachments',id),bytes,{mode:0o600});
    this.db.prepare('INSERT OR IGNORE INTO attachments(id,mime,sha256,bytes,created_at) VALUES(?,?,?,?,?)').run(id,mime,digest,bytes.length,now());
    if(!existing&&this.usageCache)this.usageCache.attachmentBytes+=bytes.length;
    return this.getAttachment(id);
  }
  getAttachment(id:string) {
    const row=this.db.prepare('SELECT * FROM attachments WHERE id=?').get(id) as any;
    if(!row) throw new DomainError(404,'attachment_not_found','照片不存在。');
    return {id:row.id,mime:row.mime,sha256:row.sha256,bytes:row.bytes,createdAt:row.created_at};
  }
  private decodeTask(row:any):Task {
    return {id:row.id,conversationID:row.conversation_id,prompt:row.prompt,contextIDs:JSON.parse(row.context_json),timeZone:row.time_zone,status:row.status,createdAt:row.created_at,updatedAt:row.updated_at,result:row.result,error:row.error,threadID:row.thread_id,workerID:row.worker_id,leaseToken:row.lease_token,purpose:row.purpose,attachmentIDs:JSON.parse(row.attachments_json),intent:row.intent,modelTier:row.model_tier,model:row.model,reasoningEffort:row.reasoning_effort,focus:row.focus_json?JSON.parse(row.focus_json):null,execution:row.execution_json?JSON.parse(row.execution_json):null,origin:row.origin,provider:row.provider,externalActorID:row.external_actor_id,externalSessionID:row.external_session_id,reportedModel:row.reported_model};
  }
  getTask(id:string) {
    const row=this.db.prepare('SELECT * FROM tasks WHERE id=?').get(id);
    if(!row) throw new DomainError(404,'task_not_found','任务不存在。');
    return this.decodeTask(row);
  }
  listTasks(legacyOnly=false) {
    this.expireLeases();
    const filter=legacyOnly?'WHERE NOT EXISTS (SELECT 1 FROM collaboration_runs x WHERE x.task_id=tasks.id)':'';
    return this.db.prepare(`SELECT * FROM tasks ${filter} ORDER BY created_at DESC LIMIT 100`).all().map(row=>this.decodeTask(row)); }
  taskRows(conversationID?:string) {return this.db.prepare('SELECT * FROM tasks WHERE (? IS NULL OR conversation_id=?) ORDER BY rowid DESC').all(conversationID??null,conversationID??null).map(row=>this.decodeTask(row));}
  publicTask(task:Task) {const {leaseToken,externalActorID,usageBaseline,...value}=task;return value;}
  assertExternalTask(id:string,actor:Actor,requireRunning=true) {
    const task=this.getTask(id);
    const assigned=this.collaboration.forTask(id);
    if(assigned && requireRunning)this.collaboration.assertActive(assigned,id,actor);
    if(task.origin!=='external'||task.externalActorID!==actor.id)throw new DomainError(403,'external_task_owner','只能报告或修改本连接登记的外部任务。');
    if(requireRunning&&task.status!=='running')throw new DomainError(409,'task_stopped','任务已完成或停止，不能继续修改。');
    const lease=this.db.prepare('SELECT lease_expires FROM tasks WHERE id=?').get(id) as any;
    if(requireRunning&&lease.lease_expires<Date.now())throw new DomainError(409,'external_task_expired','外部任务超过十分钟未更新，请重新登记任务。');
    if(requireRunning&&this.paused)throw new DomainError(423,'agent_paused','Agent 已暂停。');
    return task;
  }
  answerRoutine(taskID:string,answer:string) {
    return this.transaction(()=>{
      const row=this.db.prepare('SELECT * FROM routine_followups WHERE task_id=?').get(taskID);
      if(!row?.question)throw new DomainError(404,'question_missing','训练问题不存在。');
      if(row.answer===answer)return {ok:true};
      if(row.answer||this.getTask(taskID).status!=='needs_input')throw new DomainError(409,'question_closed','这个问题已处理。');
      this.db.prepare('UPDATE routine_followups SET answer=?,answer_event=? WHERE task_id=?').run(answer,randomUUID(),taskID);
      this.addEvent(taskID,'routine_answered',{});
      return {ok:true};
    });
  }
  routineQuestions() {
    return this.db.prepare(`SELECT f.task_id AS id,f.record_id AS workoutID,f.question,f.answer,
      json_extract(r.data,'$.title') AS workoutTitle,t.status,json_extract(t.result,'$.summary') AS summary
      FROM routine_followups f JOIN tasks t ON t.id=f.task_id JOIN records r ON r.id=f.record_id
      WHERE f.question IS NOT NULL ORDER BY (f.answer IS NULL) DESC,t.updated_at DESC LIMIT 100`).all();
  }
  beginExternal(raw:unknown,actor:Actor) {
    if(actor.role!=='agent')throw new DomainError(403,'external_agent_required','请使用单独配对的外部 Agent 身份。');
    const input=beginExternalSchema.parse(raw);
    const begin=()=>{
      if(this.paused)throw new DomainError(423,'agent_paused','Agent 已暂停。');
      const routine=input.routineEventID?this.db.prepare('SELECT * FROM routine_followups WHERE event_id=? OR answer_event=?').get(input.routineEventID,input.routineEventID):null;
      if(input.routineEventID&&!routine)throw new DomainError(404,'event_missing','跟进事件不存在。');
      if(routine){
        this.assertRecordAccess(String(routine.record_id),actor);
        input.contextIDs=[String(routine.record_id)];
        if(routine.task_id){
          const task=this.assertExternalTask(String(routine.task_id),actor,false);
          if(routine.answer_event===input.routineEventID&&!routine.resumed&&task.status==='needs_input'){
            this.db.prepare("UPDATE tasks SET status='running',lease_expires=?,updated_at=? WHERE id=?").run(Date.now()+this.externalLeaseMilliseconds,now(),task.id);
            this.db.prepare('UPDATE routine_followups SET resumed=1,second_run_id=? WHERE task_id=?').run(input.externalSessionID??null,task.id);
            this.addEvent(task.id,'status',{status:'running',phase:'answer'});
            return {...this.publicTask(this.getTask(task.id)),question:routine.question,answer:routine.answer};
          }
          return {...this.publicTask(task),alreadyHandled:true};
        }
      }
      for(const id of input.contextIDs)this.assertRecordAccess(id,actor);
      if(input.conversationID&&!this.db.prepare('SELECT id FROM tasks WHERE conversation_id=?').get(input.conversationID))throw new DomainError(404,'conversation_not_found','会话不存在。');
      if(input.conversationID&&this.taskRows(input.conversationID).some(t=>this.collaboration.forTask(t.id)))throw new DomainError(403,'private_request','请在协作事项中追问。');
      if(actor.kinds&&input.conversationID&&this.taskRows(input.conversationID).some(task=>task.origin!=='external'||task.externalActorID!==actor.id))throw new DomainError(404,'conversation_not_found','会话不存在。');
      const id=randomUUID(),conversationID=input.conversationID??randomUUID(),timestamp=now();
      this.db.prepare('INSERT INTO tasks(id,conversation_id,prompt,context_json,time_zone,status,created_at,updated_at,origin,provider,external_session_id,external_actor_id,reported_model,lease_expires) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)')
        .run(id,conversationID,input.prompt,json(input.contextIDs),input.timeZone,'running',timestamp,timestamp,'external',input.provider,input.externalSessionID??null,actor.id,input.reportedModel??null,Date.now()+this.externalLeaseMilliseconds);
      if(routine)this.db.prepare('UPDATE routine_followups SET task_id=? WHERE event_id=?').run(id,input.routineEventID!);
      this.addEvent(id,'status',{status:'running',origin:'external',provider:input.provider});
      return this.publicTask(this.getTask(id));
    };
    // Routine delivery replays must see current task state, not the cached first response.
    return this.transaction(()=>input.routineEventID?begin():this.idempotent(actor.id+':'+input.requestID,{operation:'begin_external',...input},begin));
  }
  progressExternal(raw:unknown,actor:Actor) {
    const input=progressExternalSchema.parse(raw);
    return this.transaction(()=>this.idempotent(actor.id+':'+input.requestID,{operation:'progress_external',...input},()=>{
      this.assertExternalTask(input.taskID,actor);
      this.db.prepare('UPDATE tasks SET updated_at=?,lease_expires=? WHERE id=?').run(now(),Date.now()+this.externalLeaseMilliseconds,input.taskID);
      this.addEvent(input.taskID,'progress',{message:input.summary});
      return this.publicTask(this.getTask(input.taskID));
    }));
  }
  finishExternal(raw:unknown,actor:Actor) {
    const input=finishExternalSchema.parse(raw);
    return this.transaction(()=>this.idempotent(actor.id+':'+input.requestID,{operation:'finish_external',...input},()=>{
      this.assertExternalTask(input.taskID,actor);
      let status=input.status??(input.result?.questions.length?'needs_input':'succeeded');
      if(status==='failed') {
        if(!input.error||input.result)throw new DomainError(422,'result_status','失败任务需要错误说明，不能同时报告成功结果。');
      }else {
        if(!input.result||input.error||(input.result.questions.length>0)!==(status==='needs_input'))throw new DomainError(422,'result_status','请提交完整结果；有待补充问题时使用 needs_input。');
        for(const id of input.result.referencedRecordIDs)this.assertRecordAccess(id,actor);
        for(const evidence of input.result.evidence)if(this.assertRecordAccess(evidence.recordID,actor).version<evidence.version)throw new DomainError(422,'invalid_evidence','引用了不存在的记录版本。');
      }
      if(status==='needs_input'&&input.result&&this.collaboration.isProposalConfirmation(input.taskID,input.result.questions)){
        status='succeeded';
        input.result={...input.result,questions:[]};
      }
      const routine=this.db.prepare('SELECT resumed FROM routine_followups WHERE task_id=?').get(input.taskID);
      if(routine&&status==='needs_input'){
        if(routine.resumed||input.result?.questions.length!==1||!input.result.questions[0].trim())throw new DomainError(422,'routine_question','首次跟进只提一个具体问题，收到回答后给出结论。');
        this.db.prepare('UPDATE routine_followups SET question=? WHERE task_id=?').run(input.result.questions[0],input.taskID);
      }
      this.db.prepare('UPDATE tasks SET status=?,result=?,error=?,updated_at=? WHERE id=?').run(status,input.result?json(input.result):null,input.error??null,now(),input.taskID);
      this.addEvent(input.taskID,'status',{status});
      return {task:this.publicTask(this.getTask(input.taskID)),changes:this.changes(input.taskID)};
    }));
  }
  createTask(raw:unknown,actor:Actor) {
    const input=taskInputSchema.parse(raw);
    return this.transaction(()=>this.idempotent(actor.id+':'+input.requestID,input,()=> {
      for(const id of input.contextIDs) this.getRecord(id);
      for(const id of input.attachmentIDs) this.getAttachment(id);
      if(input.purpose==='identify_equipment' && input.attachmentIDs.length===0) throw new DomainError(422,'photo_required','请先拍摄或选择器械照片。');
      if(input.focus) {
        const record=this.getRecord(input.focus.workoutID);
        const workout=dataSchemas.workout.parse(record.data);
        if(record.kind!=='workout'||record.archived||!workout.exercises.some(exercise=>exercise.id===input.focus!.exerciseID&&exercise.sets.some(set=>set.id===input.focus!.setID))) throw new DomainError(422,'set_not_found','这组训练已不存在，请重新选择。');
        if(input.purpose==='identify_equipment') throw new DomainError(422,'invalid_focus','器械识别不能关联逐组反馈。');
      }
      const id=randomUUID(), conversationID=input.conversationID??randomUUID(), timestamp=now();
      if(input.conversationID) {
        if(this.taskRows(input.conversationID).some(t=>this.collaboration.forTask(t.id)))throw new DomainError(403,'private_request','请在协作事项中追问。');
        const prior=this.db.prepare('SELECT id FROM tasks WHERE conversation_id=?').get(conversationID);
        if(!prior) throw new DomainError(404,'conversation_not_found','会话不存在。');
      }
      const route=routeTask(input);
      this.db.prepare('INSERT INTO tasks(id,conversation_id,prompt,context_json,time_zone,status,created_at,updated_at,purpose,attachments_json,intent,model_tier,model,reasoning_effort,focus_json) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)')
        .run(id,conversationID,input.prompt,json(input.contextIDs),input.timeZone,'queued',timestamp,timestamp,input.purpose,json(input.attachmentIDs),route.intent,route.modelTier,route.model,route.reasoningEffort,input.focus?json(input.focus):null);
      this.addEvent(id,'status',{status:'queued'}); return this.getTask(id);
    }));
  }
  addEvent(taskID:string,type:string,payload:unknown) {
    const result=this.db.prepare('INSERT INTO events(task_id,type,payload,created_at) VALUES(?,?,?,?)').run(taskID,type,json(payload),now());
    this.collaboration.taskEvent(taskID,type,payload);
    this.notify('tasks');
    return Number(result.lastInsertRowid);
  }
  events(taskID:string,after=0) {
    return this.db.prepare('SELECT * FROM events WHERE task_id=? AND seq>? ORDER BY seq LIMIT 300').all(taskID,after).map((row:any)=>({sequence:row.seq,taskID:row.task_id,type:row.type,payload:JSON.parse(row.payload),createdAt:row.created_at}));
  }
  conversationTurns(conversationID:string) {
    return this.db.prepare('SELECT * FROM tasks WHERE conversation_id=? ORDER BY created_at DESC,rowid DESC LIMIT 6').all(conversationID).map(row=>this.decodeTask(row));
  }
  get changeCursor() { return Number((this.db.prepare('SELECT COALESCE(MAX(seq),0) AS cursor FROM changes').get() as any).cursor); }
  get taskCursor() {return Number((this.db.prepare('SELECT COALESCE(MAX(seq),0) AS cursor FROM events').get() as any).cursor);}
  /** approvalsPending / proposalsPending let the App surface connection approvals and workout edit proposals immediately. */
  updateState() {
    let approvalsPending=0;
    let proposalsPending=0;
    try{approvalsPending=Number((this.db.prepare("SELECT COUNT(*) AS n FROM agent_approvals WHERE status='pending' AND expires_at>?").get(now()) as any).n);}catch{}
    try{proposalsPending=Number((this.db.prepare("SELECT COUNT(*) AS n FROM workout_proposals WHERE status='pending'").get() as any).n);}catch{}
    return {recordsCursor:this.changeCursor,tasksCursor:this.taskCursor,collaborationCursor:this.collaboration.cursor,agentPaused:this.paused,approvalsPending,proposalsPending};
  }
  heartbeat(actor:Actor,authReady:boolean,lastError:string|null=null) {
    this.db.prepare('INSERT INTO workers(id,name,last_seen,auth_ready,last_error) VALUES(?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name,last_seen=excluded.last_seen,auth_ready=excluded.auth_ready,last_error=excluded.last_error')
      .run(actor.id,actor.name,Date.now(),authReady?1:0,lastError);
    this.expireLeases();
    return this.status();
  }
  status() {
    const workers=this.db.prepare('SELECT w.* FROM workers w JOIN clients c ON c.id=w.id WHERE c.revoked=0 AND (c.expires_at IS NULL OR c.expires_at>?) ORDER BY last_seen DESC').all(now()) as any[];
    return {agentPaused:this.paused,workerOnline:workers.some(row=>Date.now()-row.last_seen<30000 && row.auth_ready),workers:workers.map(row=>({id:row.id,name:row.name,online:Date.now()-row.last_seen<30000,authReady:!!row.auth_ready,lastError:row.last_error,lastSeenAt:new Date(row.last_seen).toISOString()}))};
  }
  expireLeases() {
    const expired=this.db.prepare('SELECT id,origin FROM tasks WHERE status=? AND lease_expires<?').all('running',Date.now()) as any[];
    for(const row of expired) {
      const message=row.origin==='external'?'外部 Agent 十分钟未更新进度。已完成的修改已保留，请检查后重试。':'Mac 执行端失去连接。已完成的修改已保留，请检查后重试。';
      this.db.prepare('UPDATE tasks SET status=?,error=?,updated_at=?,lease_token=NULL WHERE id=?').run('interrupted',message,now(),row.id);
      this.addEvent(row.id,'status',{status:'interrupted'});
    }
  }
  claim(actor:Actor,computer?:import('./computer-contract.js').ComputerProvider) {
    this.collaboration.sweep();
    if(this.paused) return null;
    return this.transaction(()=> {
      if(this.db.prepare('SELECT id FROM tasks WHERE status=? AND origin=?').get('running','app')) return null;
      const assigned=this.collaboration.claimWorker(actor,computer);
      // Paired computers never fall through to the shared legacy queue.
      if(computer&&!assigned)return null;
      const row=(assigned?this.db.prepare('SELECT * FROM tasks WHERE id=?').get(assigned):
        this.db.prepare("SELECT * FROM tasks WHERE status='queued' AND origin='app' AND NOT EXISTS (SELECT 1 FROM collaboration_runs WHERE task_id=tasks.id) ORDER BY created_at,id LIMIT 1").get()) as any;
      if(!row) return null;
      if(!row.model) {
        const route=routeTask({prompt:row.prompt,purpose:row.purpose});
        this.db.prepare('UPDATE tasks SET intent=?,model_tier=?,model=?,reasoning_effort=? WHERE id=?').run(route.intent,route.modelTier,route.model,route.reasoningEffort,row.id);
        row.model=route.model;
      }
      const previous=this.db.prepare('SELECT thread_id,model,execution_json FROM tasks WHERE conversation_id=? AND thread_id IS NOT NULL AND id<>? ORDER BY created_at DESC,rowid DESC LIMIT 1').get(row.conversation_id,row.id) as any;
      this.db.prepare('UPDATE tasks SET status=?,worker_id=?,lease_token=?,lease_expires=?,thread_id=?,updated_at=? WHERE id=?')
        .run('running',actor.id,randomUUID(),Date.now()+this.leaseMilliseconds,previous?.model===row.model?previous?.thread_id??null:null,now(),row.id);
      this.addEvent(row.id,'status',{status:'running'});
      const task=this.getTask(row.id),metrics=previous?.model===row.model&&previous?.execution_json?JSON.parse(previous.execution_json):null;
      return {...task,collaborationMode:this.collaboration.forTask(task.id)?.mode,usageBaseline:metrics?{inputTokens:metrics.sdkInputTokens??metrics.inputTokens,cachedInputTokens:metrics.sdkCachedInputTokens??metrics.cachedInputTokens,outputTokens:metrics.sdkOutputTokens??metrics.outputTokens}:task.threadID?null:undefined};
    });
  }
  keepLease(id:string,token:string,actor:Actor) {
    const r=this.collaboration.forTask(id);if(r)this.collaboration.assertActive(r,id,actor);
    const task=this.getTask(id);
    const row=this.db.prepare('SELECT lease_expires FROM tasks WHERE id=?').get(id) as any;
    if(task.status!=='running'||task.workerID!==actor.id||task.leaseToken!==token||row.lease_expires<Date.now()||this.paused) throw new DomainError(409,'lease_invalid','任务已停止或执行权已失效。');
    this.db.prepare('UPDATE tasks SET lease_expires=? WHERE id=?').run(Date.now()+this.leaseMilliseconds,id);
    return {status:'running'};
  }
  workerEvent(id:string,token:string,actor:Actor,type:string,payload:any) {
    this.keepLease(id,token,actor);
    if(type==='thread' && typeof payload.threadID==='string') this.db.prepare('UPDATE tasks SET thread_id=? WHERE id=?').run(payload.threadID,id);
    if(type==='execution') this.db.prepare('UPDATE tasks SET execution_json=? WHERE id=?').run(json(payload),id);
    this.addEvent(id,type,payload); return {ok:true};
  }
  finish(id:string,token:string,actor:Actor,status:string,result:string|null,error:string|null) {
    return this.transaction(()=>{
    this.keepLease(id,token,actor);
    if(status==='needs_input'&&result){
      const parsed=JSON.parse(result);
      if(this.collaboration.isProposalConfirmation(id,parsed.questions)){
        status='succeeded';
        result=json({...parsed,questions:[]});
      }
    }
    this.db.prepare('UPDATE tasks SET status=?,result=?,error=?,updated_at=?,lease_token=NULL WHERE id=?').run(status,result,error,now(),id);
    this.addEvent(id,'status',{status}); return this.getTask(id);
    });
  }
  cancel(id:string) {
    const task=this.getTask(id);
    if(['queued','running'].includes(task.status)) {
      this.db.prepare('UPDATE tasks SET status=?,updated_at=?,lease_token=NULL WHERE id=?').run('cancelled',now(),id);
      this.addEvent(id,'status',{status:'cancelled'});
    }
    return this.getTask(id);
  }
}
