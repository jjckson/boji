import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { z } from 'zod';

const credentialSchema=z.object({baseURL:z.string().url(),token:z.string().min(1),id:z.string()});
export type Credential=z.infer<typeof credentialSchema>;
export function readCredential(service='com.boji.worker',path=process.env.BOJI_WORKER_CONFIG):Credential {
  if(path) return credentialSchema.parse(JSON.parse(readFileSync(path,'utf8')));
  return credentialSchema.parse(JSON.parse(execFileSync('/usr/bin/security',['find-generic-password','-s',service,'-a','boji','-w'],{encoding:'utf8',stdio:['ignore','pipe','ignore']}).trim()));
}
export function saveCredential(value:Credential,path?:string,service='com.boji.worker') {
  if(path) writeFileSync(path,JSON.stringify(value),{mode:0o600});
  else execFileSync('/usr/bin/security',['add-generic-password','-U','-s',service,'-a','boji','-w',JSON.stringify(value)],{stdio:'ignore'});
}
