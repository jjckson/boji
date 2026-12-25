import { createHash, createHmac, randomBytes, randomInt, timingSafeEqual } from 'node:crypto';
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import type { DatabaseSync } from 'node:sqlite';
import { DomainError } from './store.js';
import { runtimeRoot } from './paths.js';

export interface EmailSender { send(email:string,code:string):Promise<void> }
export function configuredEmailSender():EmailSender|undefined {
  // The private file stays outside the repository and app bundle. Environment
  // settings remain supported for hosted deployments and explicit overrides.
  const file=process.env.BOJI_EMAIL_CONFIG_FILE??resolve(runtimeRoot,'secrets','resend.json');
  let saved:{apiKey?:string;from?:string}={};
  if(existsSync(file)){
    try{saved=JSON.parse(readFileSync(file,'utf8'));}
    catch{throw new Error('波吉发信私密配置无效。');}
    if(!saved||typeof saved!=='object')throw new Error('波吉发信私密配置无效。');
  }
  const key=process.env.BOJI_RESEND_API_KEY??saved.apiKey,from=process.env.BOJI_EMAIL_FROM??saved.from;
  if(!key||!from)return undefined;
  return {async send(email,code){
    const response=await fetch('https://api.resend.com/emails',{method:'POST',signal:AbortSignal.timeout(10000),
      headers:{Authorization:'Bearer '+key,'Content-Type':'application/json'},
      body:JSON.stringify({from,to:[email],subject:'波吉登录验证码',text:`你的波吉验证码是 ${code}，10 分钟内有效。请勿转发。如果不是你本人操作，请忽略此邮件。`})});
    if(!response.ok)throw new Error('email_delivery_failed');
  }};
}
export interface HumanChallenge {
  challengeID: string;
  salt: string;
  difficulty: number;
  expiresAt: string;
  signature: string;
}
export interface HumanCheckProof {
  challengeID: string;
  nonce: number;
  signature: string;
}
export function hasLeadingZeroBits(digest: Buffer, bits: number): boolean {
  const fullBytes = bits >> 3;
  for (let i = 0; i < fullBytes; i++) {
    if (digest[i] !== 0) return false;
  }
  const rem = bits & 7;
  if (rem > 0) {
    const mask = (0xff << (8 - rem)) & 0xff;
    if ((digest[fullBytes]! & mask) !== 0) return false;
  }
  return true;
}
export function solveHumanChallenge(salt: string, difficulty: number): number {
  for (let nonce = 0; nonce <= 10_000_000; nonce++) {
    const digest = createHash('sha256').update(`${salt}:${nonce}`).digest();
    if (hasLeadingZeroBits(digest, difficulty)) return nonce;
  }
  throw new Error('human_challenge_unsolved');
}
const hash=(text:string)=>createHash('sha256').update(text).digest('hex');
/** Durable, bounded challenges; no plaintext code in database, logs or API responses. */
export class EmailIdentity {
  private key:Buffer;
  constructor(
    readonly db:DatabaseSync,
    root:string,
    readonly sender?:EmailSender,
    readonly clock=Date.now,
    readonly requireHumanVerification=true,
    readonly humanDifficulty=14,
    private readonly review?:{publish(to:string,id:string,code:string,expires:number):void},
  ){
    const file=resolve(root,'email-signing.key');
    if(!existsSync(file))writeFileSync(file,randomBytes(32),{mode:0o600,flag:'wx'});
    this.key=readFileSync(file);
    db.exec(`CREATE TABLE IF NOT EXISTS email_challenges(id TEXT PRIMARY KEY,email TEXT NOT NULL,code_hash TEXT NOT NULL,binding TEXT NOT NULL,expires INTEGER NOT NULL,attempts INTEGER NOT NULL DEFAULT 0,ready INTEGER NOT NULL DEFAULT 0);
      CREATE TABLE IF NOT EXISTS human_challenges(id TEXT PRIMARY KEY,salt TEXT NOT NULL,difficulty INTEGER NOT NULL,expires INTEGER NOT NULL,consumed INTEGER NOT NULL DEFAULT 0);
      CREATE TABLE IF NOT EXISTS email_limits(bucket TEXT NOT NULL,at INTEGER NOT NULL);
      CREATE INDEX IF NOT EXISTS email_limit_time ON email_limits(at);`);
  }
  private digest(id:string,code:string){return createHmac('sha256',this.key).update(id+':'+code).digest('hex');}
  private signHuman(id:string,salt:string,difficulty:number,expires:number){
    return createHmac('sha256',this.key).update(`human:${id}:${salt}:${difficulty}:${expires}`).digest('hex');
  }
  issueHumanChallenge(ip:string):HumanChallenge{
    const at=this.clock(),ipKey=hash('human-ip:'+ip),expires=at+300000;
    const id=randomBytes(24).toString('base64url'),salt=randomBytes(16).toString('hex');
    const difficulty=this.humanDifficulty;
    this.db.exec('BEGIN IMMEDIATE');
    try{
      this.db.prepare('DELETE FROM email_limits WHERE at<?').run(at-3600000);
      this.db.prepare('DELETE FROM human_challenges WHERE expires<?').run(at);
      const row=this.db.prepare('SELECT COUNT(*) AS n FROM email_limits WHERE bucket=?').get(ipKey) as any;
      if(row.n>=60)throw new DomainError(429,'human_rate_limited','验证请求过于频繁，请稍后再试。');
      this.db.prepare('INSERT INTO email_limits VALUES(?,?)').run(ipKey,at);
      this.db.prepare('INSERT INTO human_challenges(id,salt,difficulty,expires) VALUES(?,?,?,?)').run(id,salt,difficulty,expires);
      this.db.exec('COMMIT');
    }catch(error){this.db.exec('ROLLBACK');throw error;}
    return {challengeID:id,salt,difficulty,expiresAt:new Date(expires).toISOString(),signature:this.signHuman(id,salt,difficulty,expires)};
  }
  async start(email:string,ip:string,binding:string,humanCheck?:HumanCheckProof){
    if(!this.sender)throw new DomainError(503,'email_unavailable','邮箱登录尚未开放，现有资料与 Agent 连接不受影响。');
    const at=this.clock(),emailKey=hash('email:'+email),ipKey=hash('ip:'+ip);
    this.db.exec('BEGIN IMMEDIATE');
    try{
      this.db.prepare('DELETE FROM email_limits WHERE at<?').run(at-3600000);
      this.db.prepare('DELETE FROM email_challenges WHERE expires<?').run(at);
      this.db.prepare('DELETE FROM human_challenges WHERE expires<?').run(at);
      if(this.requireHumanVerification){
        if(!humanCheck)throw new DomainError(403,'human_check_required','请先点击完成人机验证。');
        const h=this.db.prepare('SELECT * FROM human_challenges WHERE id=?').get(humanCheck.challengeID) as any;
        const invalid=()=>new DomainError(403,'human_check_failed','人机验证已过期或无效，请重新点击验证。');
        if(!h||h.consumed||h.expires<=at)throw invalid();
        const expectedSig=this.signHuman(h.id,h.salt,h.difficulty,h.expires);
        const givenSig=Buffer.from(humanCheck.signature,'hex');
        const expectedBuf=Buffer.from(expectedSig,'hex');
        if(givenSig.length!==expectedBuf.length||!timingSafeEqual(expectedBuf,givenSig))throw invalid();
        const powDigest=createHash('sha256').update(`${h.salt}:${humanCheck.nonce}`).digest();
        if(!hasLeadingZeroBits(powDigest,h.difficulty))throw invalid();
        this.db.prepare('UPDATE human_challenges SET consumed=1 WHERE id=?').run(h.id);
      }
      for(const [bucket,max] of [[emailKey,5],[ipKey,30]] as const){
        const row=this.db.prepare('SELECT COUNT(*) AS n,MAX(at) AS latest FROM email_limits WHERE bucket=?').get(bucket) as any;
        if(row.n>=max||(bucket===emailKey&&row.latest!==null&&at-row.latest<60000))throw new DomainError(429,'email_rate_limited','验证码请求过于频繁，请稍后再试。');
      }
      for(const bucket of [emailKey,ipKey])this.db.prepare('INSERT INTO email_limits VALUES(?,?)').run(bucket,at);
      this.db.exec('COMMIT');
    }catch(error){this.db.exec('ROLLBACK');throw error;}
    const id=randomBytes(32).toString('base64url'),code=randomInt(1000000).toString().padStart(6,'0');
    this.db.prepare('INSERT INTO email_challenges(id,email,code_hash,binding,expires) VALUES(?,?,?,?,?)').run(id,email,this.digest(id,code),binding,at+600000);
    try{await this.sender.send(email,code);}catch{
      this.db.prepare('DELETE FROM email_challenges WHERE id=?').run(id);
      throw new DomainError(503,'email_delivery_failed','验证码暂时无法发送，请稍后重试。');
    }
    this.db.prepare('UPDATE email_challenges SET ready=1 WHERE id=?').run(id);
    if(!binding)this.review?.publish(email,id,code,at+600000);
    return {challengeID:id,expiresAt:new Date(at+600000).toISOString(),retryAfter:60};
  }
  verify(id:string,code:string,binding:string){
    const fail=()=>new DomainError(401,'invalid_code','验证码错误或已过期，请重新获取。');
    let email:string|null=null;
    this.db.exec('BEGIN IMMEDIATE');
    try{
      const row=this.db.prepare('SELECT * FROM email_challenges WHERE id=?').get(id) as any;
      if(!row||!row.ready||row.expires<=this.clock()||row.attempts>=5||row.binding!==binding)throw fail();
      this.db.prepare('UPDATE email_challenges SET attempts=attempts+1 WHERE id=?').run(id);
      if(timingSafeEqual(Buffer.from(row.code_hash,'hex'),Buffer.from(this.digest(id,code),'hex'))){
        this.db.prepare('DELETE FROM email_challenges WHERE id=?').run(id);email=row.email;
      }
      this.db.exec('COMMIT');
    }catch(error){this.db.exec('ROLLBACK');throw error;}
    if(email===null)throw fail();
    return email;
  }
}
