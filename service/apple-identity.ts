import { createPublicKey, verify as verifySignature, type KeyObject } from 'node:crypto';
import { DomainError } from './store.js';

// Verifies "Sign in with Apple" identity tokens on the server without third-party JWT libraries.
// Only the stable `sub` is used to derive an account id; email is optional and never stored by the hub.

export interface AppleIdentity { sub:string; email?:string; emailVerified:boolean }
export interface IdentityVerifier { verify(identityToken:string,options?:{nonce?:string}):Promise<AppleIdentity> }
const b64url=(value:string)=>Buffer.from(value.replace(/-/g,'+').replace(/_/g,'/'),'base64');

export class AppleIdentityVerifier implements IdentityVerifier {
  private keys:Map<string,KeyObject>=new Map();
  private fetchedAt=0;
  constructor(private audiences:string[],private options:{jwksURL?:string;issuer?:string;fetch?:typeof fetch;cacheMs?:number}={}) {
    if(!audiences.length)throw new Error('缺少 Apple 登录的 audience（App 的 bundle identifier）。');
  }
  private async loadKeys(force=false) {
    const cacheMs=this.options.cacheMs??3600000;
    if(!force&&this.keys.size&&Date.now()-this.fetchedAt<cacheMs)return;
    const response=await (this.options.fetch??fetch)(this.options.jwksURL??'https://appleid.apple.com/auth/keys',{signal:AbortSignal.timeout(8000)});
    if(!response.ok)throw new DomainError(503,'apple_keys_unavailable','暂时无法核对 Apple 登录，请稍后重试。');
    const body=await response.json() as {keys:Array<Record<string,string>>};
    const next=new Map<string,KeyObject>();
    for(const jwk of body.keys??[]){ try{ if(jwk.kty==='RSA'&&jwk.kid)next.set(jwk.kid,createPublicKey({key:jwk,format:'jwk'})); }catch{} }
    if(!next.size)throw new DomainError(503,'apple_keys_unavailable','Apple 公钥格式无效。');
    this.keys=next;this.fetchedAt=Date.now();
  }
  async verify(identityToken:string,options:{nonce?:string}={}):Promise<AppleIdentity> {
    const parts=identityToken.split('.');
    if(parts.length!==3||identityToken.length>8192)throw new DomainError(401,'apple_token_invalid','Apple 登录凭据格式无效。');
    let header:any,payload:any;
    try{header=JSON.parse(b64url(parts[0]!).toString('utf8'));payload=JSON.parse(b64url(parts[1]!).toString('utf8'));}
    catch{throw new DomainError(401,'apple_token_invalid','Apple 登录凭据无法解析。');}
    if(header.alg!=='RS256'||typeof header.kid!=='string')throw new DomainError(401,'apple_token_invalid','Apple 登录凭据算法不受支持。');
    await this.loadKeys();
    let key=this.keys.get(header.kid);
    if(!key){await this.loadKeys(true);key=this.keys.get(header.kid);}
    if(!key)throw new DomainError(401,'apple_token_invalid','Apple 登录凭据使用了未知密钥。');
    const valid=verifySignature('sha256',Buffer.from(parts[0]+'.'+parts[1]),key,b64url(parts[2]!));
    if(!valid)throw new DomainError(401,'apple_token_invalid','Apple 登录凭据签名无效。');
    const now=Math.floor(Date.now()/1000);
    if(payload.iss!==(this.options.issuer??'https://appleid.apple.com'))throw new DomainError(401,'apple_token_invalid','Apple 登录凭据签发者无效。');
    const aud=Array.isArray(payload.aud)?payload.aud:[payload.aud];
    if(!aud.some((value:unknown)=>typeof value==='string'&&this.audiences.includes(value)))throw new DomainError(401,'apple_token_invalid','Apple 登录凭据不属于这个 App。');
    if(typeof payload.exp!=='number'||payload.exp<=now)throw new DomainError(401,'apple_token_expired','Apple 登录凭据已过期，请重新登录。');
    if(typeof payload.iat==='number'&&payload.iat>now+300)throw new DomainError(401,'apple_token_invalid','Apple 登录凭据时间无效。');
    if(options.nonce!==undefined&&payload.nonce!==options.nonce)throw new DomainError(401,'apple_token_invalid','Apple 登录凭据与本次登录不匹配。');
    if(typeof payload.sub!=='string'||!payload.sub)throw new DomainError(401,'apple_token_invalid','Apple 登录凭据缺少用户标识。');
    return {sub:payload.sub,email:typeof payload.email==='string'?payload.email:undefined,emailVerified:payload.email_verified===true||payload.email_verified==='true'};
  }
}
