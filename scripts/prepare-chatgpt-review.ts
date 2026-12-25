import {mkdirSync,writeFileSync,existsSync,chmodSync} from 'node:fs';
import {resolve} from 'node:path';
import {generateReviewer,reviewStore} from '../service/chatgpt/review.js';
const root=resolve('private-data','chatgpt-review');
mkdirSync(root,{recursive:true,mode:0o700});chmodSync(root,0o700);
if(!existsSync(resolve(root,'verifier.json'))){
  const {credentials,config}=generateReviewer();
  writeFileSync(resolve(root,'reviewer.secret.json'),JSON.stringify(credentials),{flag:'wx',mode:0o600});
  writeFileSync(resolve(root,'verifier.json'),JSON.stringify(config),{flag:'wx',mode:0o600});
}
const store=reviewStore(resolve(root,'synthetic'));
try{console.log('Reviewer fixture prepared locally:',store.listRecords('workout').length,'synthetic workouts. No credentials in package.');}
finally{store.close()}
