import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { tmpdir } from 'node:os';
import QRCode from 'qrcode';
import { dataRoot } from '../service/paths.js';

const baseURL=process.env.BOJI_SERVICE_URL??'http://127.0.0.1:8787';
// The advertised address must be explicitly supplied; localhost on an iPhone is not this Mac.
const advertisedURL=process.argv[2];
if(!advertisedURL) throw new Error('用法：pnpm pair:qr https://你的手机资料服务地址 [二维码.png]。手机 API 必须可达，不能填只转发 /mcp 的网关。');
const owner=JSON.parse(readFileSync(resolve(dataRoot,'owner.secret.json'),'utf8'));
const response=await fetch(baseURL+'/v1/pairing/invitation',{method:'POST',headers:{Authorization:'Bearer '+owner.token,'Content-Type':'application/json'},body:JSON.stringify({baseURL:advertisedURL,serviceName:process.env.BOJI_SERVICE_NAME??'我的波吉资料服务'})});
if(!response.ok) throw new Error('生成扫码邀请失败：'+response.status);
const invitation=await response.json() as {url:string,invitation:{expiresAt:string,baseURL:string}};
const output=process.argv[3]?resolve(process.argv[3]):resolve(mkdtempSync(resolve(tmpdir(),'boji-pairing-')),'pairing.png');
const bytes=await QRCode.toBuffer(invitation.url,{width:720,margin:4,errorCorrectionLevel:'M'});
// Exclusive creation prevents overwriting existing files or following a pre-created symlink.
writeFileSync(output,bytes,{mode:0o600,flag:'wx'});
console.log(JSON.stringify({qrFile:output,baseURL:invitation.invitation.baseURL,expiresAt:invitation.invitation.expiresAt,message:'在波吉设置中扫码，核对地址并确认。二维码十分钟有效，请勿转发。'},null,2));
