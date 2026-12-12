import { DatabaseSync, backup } from 'node:sqlite';
import { mkdirSync, cpSync, writeFileSync, existsSync, readFileSync, chmodSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { resolve } from 'node:path';
import { dataRoot, runtimeRoot } from '../service/paths.js';

const source=dataRoot;
const destination=resolve(process.argv[2]??resolve(runtimeRoot,'backups',new Date().toISOString().replace(/[:.]/g,'-')));
mkdirSync(destination,{recursive:true,mode:0o700});
const db=new DatabaseSync(resolve(source,'workspace.sqlite'),{readOnly:true});
await backup(db,resolve(destination,'workspace.sqlite'));
cpSync(resolve(source,'attachments'),resolve(destination,'attachments'),{recursive:true});
const verified=new DatabaseSync(resolve(destination,'workspace.sqlite'),{readOnly:true});
const result=verified.prepare('PRAGMA integrity_check').get() as any;
if(result.integrity_check!=='ok')throw new Error('备份完整性检查未通过。');
for(const row of verified.prepare('SELECT id,sha256 FROM attachments').all() as any[]){
  const digest=createHash('sha256').update(readFileSync(resolve(destination,'attachments',row.id))).digest('hex');
  if(digest!==row.sha256)throw new Error('备份照片校验未通过：'+row.id);
}
const owner=resolve(source,'owner.secret.json');
if(existsSync(owner)){cpSync(owner,resolve(destination,'owner.secret.json'));chmodSync(resolve(destination,'owner.secret.json'),0o600);}
chmodSync(resolve(destination,'workspace.sqlite'),0o600);
writeFileSync(resolve(destination,'manifest.json'),JSON.stringify({createdAt:new Date().toISOString(),integrity:'ok',ownerSecretIncluded:existsSync(owner),records:verified.prepare('SELECT COUNT(*) AS count FROM records').get(),attachments:verified.prepare('SELECT COUNT(*) AS count FROM attachments').get()},null,2),{mode:0o600});
verified.close();db.close();console.log('备份完成并通过完整性检查：'+destination);
