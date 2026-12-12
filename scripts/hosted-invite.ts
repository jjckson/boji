import { existsSync, mkdtempSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { tmpdir } from 'node:os';
import QRCode from 'qrcode';
import { AccountHub } from '../service/hub.js';
import { invitationSchema, invitationURL } from '../service/connection-schema.js';
import { runtimeRoot } from '../service/paths.js';

// Server-local invitation for hosted accounts while Sign in with Apple is unavailable.
// Creates an account in the hub, issues a one-time owner pairing code prefixed with the account id,
// and writes a QR code the App's existing "扫码接入资料服务" flow accepts. No HTTP admin endpoint exists.
// Usage: pnpm hosted:invite <备注名> <手机可访问的 https 地址> [二维码.png]
const [label,advertisedURL,outputArg]=process.argv.slice(2);
if(!label||!advertisedURL)throw new Error('用法：pnpm hosted:invite <备注名> <手机可访问的 https 地址> [二维码.png]');
// Validate the address before creating anything, so a typo leaves no orphan account behind.
const baseURL=invitationSchema.shape.baseURL.parse(advertisedURL);
const output=outputArg?resolve(outputArg):resolve(mkdtempSync(resolve(tmpdir(),'boji-hosted-invite-')),'invite.png');
if(existsSync(output))throw new Error('二维码文件已存在，请换一个路径：'+output);
const hub=new AccountHub(resolve(process.env.BOJI_HOSTED_ROOT??resolve(runtimeRoot,'hosted')));
try{
  const account=hub.createInvitedAccount(label);
  let result:{accountID:string,label:string,expiresAt:string};
  try{
    const pairing=hub.tenant(account.accountID).store.createPairing('我的 iPhone','owner');
    const url=invitationURL({version:1,serviceName:('波吉托管 · '+account.label).slice(0,100),baseURL,code:account.accountID+'.'+pairing.code,expiresAt:pairing.expiresAt});
    const bytes=await QRCode.toBuffer(url,{width:720,margin:4,errorCorrectionLevel:'M'});
    // Exclusive creation: never overwrite an existing file or follow a pre-created symlink.
    writeFileSync(output,bytes,{mode:0o600,flag:'wx'});
    result={accountID:account.accountID,label:account.label,expiresAt:pairing.expiresAt};
  }catch(error){
    // No QR code means nobody can ever reach this account; remove it rather than leave an orphan.
    await hub.deleteAccount(account.accountID);
    throw error;
  }
  console.log(JSON.stringify({...result,qrFile:output,baseURL,message:'把二维码发给这位用户，在波吉「设置 › 扫码接入资料服务」扫描。十分钟有效，只能使用一次。'},null,2));
}finally{await hub.close();}
