// Wire shape and incomplete replies. End-to-end coverage is in shunt-bridge.py.
import { strict as assert } from 'node:assert';
import { createHash } from 'node:crypto';
import { createFssBridge, profileDigest } from '../src/shunt/host-bridge.js';
for(const length of [0,1,55,56,57,1535,1536,1537,65535,1048576]){
  const bytes=Uint8Array.from({length},(_,i)=>(i*79+33)%256);
  assert.equal(profileDigest(bytes),createHash('sha256').update(bytes).digest('hex'));
}
const id='request_1',nonce='e'.repeat(32),baseRev=2;
const request={requestId:id,baseRev,planId:'p',candidateDigest:'c',profiles:{rev:2}};
function fake(answer,damage=''){
  const connect=()=>{
    const emit=data=>queueMicrotask(()=>socket.onmessage({data}));
    const socket={close(){},send(packet){
      if(packet.startsWith('BEGIN ')) emit('PROFILE-AUTH open '+nonce);
      if(packet.startsWith('confirm open ')) emit('PROFILE-READY '+nonce);
      if(packet.startsWith('END ')) emit('PROFILE-AUTH commit '+nonce);
      if(!packet.startsWith('confirm commit '))return;
      emit('PROFILE-ACCEPTED '+id);
      const data=new TextEncoder().encode(JSON.stringify(answer));
      const digest=damage==='hash'?'0'.repeat(64):profileDigest(data);
      emit(['PROFILE-RESULT',id,data.length,digest].join(' '));
      if(damage!=='empty')emit('DATA '+(damage==='order'?1:0)+' '+btoa(String.fromCharCode(...data)));
      emit('PROFILE-END '+id);
    }};
    queueMicrotask(()=>socket.onopen());
    return socket;
  };
  return createFssBridge({connect,client:nonce,grant:async()=>{}});
}
const valid={...request,method:'applyChanges',ok:true,status:'applied',savedRev:3,appliedRev:3};
assert.deepEqual(await fake(valid).applyChanges(request),valid);
for (const invalid of [{},{ok:true},{...valid,method:'saveProfiles'},{...valid,requestId:'else'},
  {...valid,baseRev:1},{...valid,planId:'else'},{...valid,candidateDigest:'else'},{...valid,status:'saved'},
  {...valid,appliedRev:2},{...valid,savedRev:1,appliedRev:1}]) {
  await assert.rejects(fake(invalid).applyChanges(request));
}
for (const damage of ['hash','empty','order'])await assert.rejects(fake(valid,damage).applyChanges(request));
await assert.rejects(fake(valid).saveProfiles(request));
await assert.rejects(fake({method:'getApplyStatus',requestId:id,done:true,ok:true,result:{...valid,requestId:'else'}}).getApplyStatus(id));
await assert.rejects(fake(valid).applyChanges({...request,profiles:{junk:'x'.repeat(1048576)}}));
console.log('10 digest lengths, one valid receipt and 16 error paths passed');
