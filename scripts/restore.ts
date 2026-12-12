import { DatabaseSync } from 'node:sqlite';
import { mkdirSync, cpSync, existsSync, readFileSync, readdirSync, chmodSync } from 'node:fs';
import { resolve } from 'node:path';
import { createHash } from 'node:crypto';

const source=process.argv[2],target=process.argv[3];
if(!source||!target)throw new Error('用法：restore <备份目录> <新的资料目录>。不会覆盖现有资料。');
const backup=resolve(source),destination=resolve(target);
if(existsSync(destination)&&readdirSync(destination).length)throw new Error('目标目录已有文件，请选择新的空目录。');
const db=new DatabaseSync(resolve(backup,'workspace.sqlite'),{readOnly:true});
try{
  const result=db.prepare('PRAGMA integrity_check').get() as any;
  if(result.integrity_check!=='ok')throw new Error('备份资料库校验失败。');
  for(const row of db.prepare('SELECT id,sha256 FROM attachments').all() as any[]){
    const digest=createHash('sha256').update(readFileSync(resolve(backup,'attachments',row.id))).digest('hex');
    if(digest!==row.sha256)throw new Error('备份照片校验失败。');
  }
}finally{db.close();}
mkdirSync(destination,{recursive:true,mode:0o700});
cpSync(resolve(backup,'workspace.sqlite'),resolve(destination,'workspace.sqlite'));chmodSync(resolve(destination,'workspace.sqlite'),0o600);
cpSync(resolve(backup,'attachments'),resolve(destination,'attachments'),{recursive:true});
if(existsSync(resolve(backup,'owner.secret.json'))){cpSync(resolve(backup,'owner.secret.json'),resolve(destination,'owner.secret.json'));chmodSync(resolve(destination,'owner.secret.json'),0o600);}
console.log('已恢复到新的资料目录。启动服务前请核对目标，现有资料未被覆盖。');
