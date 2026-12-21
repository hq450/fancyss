import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { writeFile,readFile } from 'node:fs/promises';
import { rejectMatrix } from './reject.mjs';
import { createFssBridge,profileDigest } from '../../../../webs/src/shunt/host-bridge.js';
import { scenario } from './scenario.mjs';
const exec=promisify(execFile);
const root=process.argv[2];
let seq=100;
const options=(user,cut)=>({
  client:user.repeat(32),
  connect:()=>{
    const w=new WebSocket('ws://127.0.0.1:39827/',{headers:{Origin:'http://127.0.0.1',Cookie:'asus_token=private-'+user}});
    if(cut) w.addEventListener('message',e=>{if(e.data.startsWith('PROFILE-ACCEPTED'))w.close()});
    return w;
  },
  grant:async(...fields)=>{
    const id=++seq;
    await exec('busybox',['sh',root+'/ss_admin.sh',String(id),['profile-grant',...fields].join(',')]);
    if(await readFile(root+'/approval.'+id,'utf8')!==['FSS-GRANT',id,fields[1],fields[0]].join('.'))throw Error('grant mismatch');
  }
});
try {
  const rejected=await rejectMatrix(options,profileDigest,(nonce,file)=>writeFile(root+'/bridge-private/t-'+nonce+'/'+file,'0\n'));
  const result=await scenario(createFssBridge,options,s=>console.error(s),v=>writeFile(root+'/page-rev',v));
    let crossCookie=false;
  try {await createFssBridge({...options('b'),client:options('a').client}).getApplyStatus('apply_lost')}catch{crossCookie=true}
  if(!crossCookie)throw Error('cross cookie result');
  console.log(JSON.stringify({...result,rejected,crossCookie}));
} catch(e) {
  console.error(String(e.message).split('\n')[0].slice(0,90),e.stack.split('\n').filter(l=>l.includes('file://')).slice(0,3));
  process.exitCode=1;
}
