// Wire shape and incomplete replies. End-to-end coverage is in shunt-bridge.py.
import { strict as assert } from 'node:assert';
import { createHash } from 'node:crypto';
import { gzipSync } from 'node:zlib';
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

// Single-grant READ fast-path for zero-payload loadProfiles.
{
  let grantPhases = [], sawRead = false;
  const connect = () => {
    const emit = data => queueMicrotask(() => socket.onmessage({ data }));
    let reqId = '';
    const socket = {
      close() {},
      send(packet) {
        if (packet.startsWith('READ ')) {
          sawRead = true;
          reqId = packet.split(' ')[1];
          emit('PROFILE-AUTH read ' + nonce);
        }
        if (packet.startsWith('confirm read ')) {
          emit('PROFILE-ACCEPTED ' + reqId);
          const payload = {
            ok: true, status: 'ok', method: 'loadProfiles', requestId: reqId,
            schemaVersion: 2, savedRev: 2, appliedRev: 2, runtimeState: 'applied',
            profiles: { version: 2, rev: 2 }, appliedProfiles: { version: 2, rev: 2 },
            context: { mainMode: 7, nodes: [] }, runningContext: { mainMode: 7, nodes: [] },
          };
          const data = new TextEncoder().encode(JSON.stringify(payload));
          emit(['PROFILE-RESULT', reqId, data.length, profileDigest(data)].join(' '));
          emit('DATA 0 ' + btoa(String.fromCharCode(...data)));
          emit('PROFILE-END ' + reqId);
        }
      },
    };
    queueMicrotask(() => socket.onopen());
    return socket;
  };
  const bridge = createFssBridge({
    connect,
    client: nonce,
    grant: async (_n, phase) => { grantPhases.push(phase); },
  });
  const loaded = await bridge.loadProfiles();
  assert.equal(sawRead, true);
  assert.deepEqual(grantPhases, ['read']);
  assert.equal(loaded.ok, true);
  assert.equal(loaded.savedRev, 2);
}

// Pure WS verified session (0 grant calls) + gzip response + compact dedup hydration.
{
  let grantCalls = 0;
  let seenCmd = '';
  const connect = () => {
    const emit = data => queueMicrotask(() => socket.onmessage({ data }));
    let reqId = '';
    const socket = {
      close() {},
      send(packet) {
        if (packet.startsWith('READ ')) {
          seenCmd = packet;
          const parts = packet.split(' ');
          reqId = parts[1];
          assert.equal(parts[3], nonce);
          assert.equal(parts[4], 'gz');
          emit('PROFILE-ACCEPTED ' + reqId);
          const payload = {
            ok: true, status: 'ok', method: 'loadProfiles', requestId: reqId,
            schemaVersion: 2, savedRev: 5, appliedRev: 5, runtimeState: 'applied',
            profiles: { version: 2, rev: 5, devices: [] }, $appliedSame: true,
            context: { mainMode: 7, nodes: [{ id: '1', name: 'A' }], presets: [{ id: 'ai' }] },
            $runningSame: true,
          };
          const gz = new Uint8Array(gzipSync(Buffer.from(JSON.stringify(payload), 'utf8')));
          emit(['PROFILE-RESULT-GZ', reqId, gz.length, profileDigest(gz)].join(' '));
          emit('DATA 0 ' + Buffer.from(gz).toString('base64'));
          emit('PROFILE-END ' + reqId);
        }
      },
    };
    queueMicrotask(() => socket.onopen());
    return socket;
  };
  const bridge = createFssBridge({
    connect,
    client: nonce,
    grant: async () => { grantCalls++; },
  });
  const loaded = await bridge.loadProfiles();
  assert.equal(grantCalls, 0);
  assert(seenCmd.endsWith(' ' + nonce + ' gz'));
  assert.deepEqual(loaded.appliedProfiles, loaded.profiles);
  assert.deepEqual(loaded.runningContext, loaded.context);
  assert.equal(loaded.$appliedSame, undefined);
  assert.equal(loaded.$runningSame, undefined);
}

// Pure WS verified session on BEGIN (0 grant calls) + partial runningContext dedup.
{
  let grantCalls = 0;
  const connect = () => {
    const emit = data => queueMicrotask(() => socket.onmessage({ data }));
    let reqId = '';
    const socket = {
      close() {},
      send(packet) {
        if (packet.startsWith('BEGIN ')) {
          const parts = packet.split(' ');
          reqId = parts[1];
          assert.equal(parts[5], nonce);
          assert.equal(parts[6], 'gz');
          emit('PROFILE-READY ' + nonce);
        } else if (packet === 'END ' + nonce) {
          emit('PROFILE-ACCEPTED ' + reqId);
          const payload = { ...valid, requestId: reqId };
          const raw = new TextEncoder().encode(JSON.stringify(payload));
          emit(['PROFILE-RESULT', reqId, raw.length, profileDigest(raw)].join(' '));
          emit('DATA 0 ' + Buffer.from(raw).toString('base64'));
          emit('PROFILE-END ' + reqId);
        }
      },
    };
    queueMicrotask(() => socket.onopen());
    return socket;
  };
  const bridge = createFssBridge({ connect, client: nonce, grant: async () => { grantCalls++; } });
  const res = await bridge.applyChanges(request);
  assert.equal(grantCalls, 0);
  assert.equal(res.status, 'applied');
}

// HTTP /_api/ fallback when WS is unavailable (never opens WebSocket).
{
  let wsOpened = 0, httpCalls = 0;
  const bridge = createFssBridge({
    wsAvailable: () => false,
    connect: () => { wsOpened++; throw new Error('must not open ws'); },
    client: nonce,
    httpFallback: async (method, reqId, _body, _digest, client, wantGz) => {
      httpCalls++;
      assert.equal(method, 'loadProfiles');
      assert.equal(client, nonce);
      assert.equal(wantGz, true);
      const payload = {
        ok: true, status: 'ok', method, requestId: reqId,
        schemaVersion: 2, savedRev: 4, appliedRev: 3, runtimeState: 'draft_pending',
        profiles: { version: 2, rev: 4, devices: [] },
        appliedProfiles: { version: 2, rev: 3, devices: [] },
        context: { mainMode: 7, nodes: [{ id: '1' }], presets: [{ id: 'gfw' }] },
        runningContext: { mainMode: 7, $nodesSame: true, $presetsSame: true },
      };
      const gz = new Uint8Array(gzipSync(Buffer.from(JSON.stringify(payload), 'utf8')));
      return { compressed: true, bytes: gz, length: gz.length, hash: profileDigest(gz) };
    },
  });
  const loaded = await bridge.loadProfiles();
  assert.equal(wsOpened, 0);
  assert.equal(httpCalls, 1);
  assert.deepEqual(loaded.runningContext.nodes, loaded.context.nodes);
  assert.deepEqual(loaded.runningContext.presets, loaded.context.presets);
}

console.log('10 digest lengths, pure WS, gzip+dedup, HTTP fallback and 16 error paths passed');
