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

// Two-stage fast loadProfiles + background loadCatalog over pure WS + host latencies.
{
  const cmds = [];
  const connect = () => {
    const emit = data => queueMicrotask(() => socket.onmessage({ data }));
    const socket = {
      close() {},
      send(packet) {
        if (!packet.startsWith('READ ')) return;
        cmds.push(packet);
        const parts = packet.split(' ');
        const reqId = parts[1];
        const stage = parts[5] || '';
        emit('PROFILE-ACCEPTED ' + reqId);
        const payload = stage === 'catalog'
          ? {
              ok: true, status: 'ok', method: 'loadProfiles', requestId: reqId,
              catalogOnly: true, catalogRev: 'cat-1', rulesetRev: 'rs-1',
              nodes: [{ id: '1', name: 'Main' }, { id: '2', name: 'Unused' }],
              lanDevices: [{ ip: '192.168.7.10', mac: 'aa:bb:cc:dd:ee:ff', name: '192.168.7.10' }],
              runningNodes: null,
            }
          : {
              ok: true, status: 'ok', method: 'loadProfiles', requestId: reqId,
              schemaVersion: 2, savedRev: 5, appliedRev: 5, runtimeState: 'applied',
              partialCatalog: true, catalogRev: 'cat-1', rulesetRev: 'rs-1',
              profiles: { version: 2, rev: 5, devices: [] }, $appliedSame: true,
              context: { mainMode: 7, currentNode: { id: '1', name: 'Main' }, nodes: [{ id: '1', name: 'Main' }], presets: [] },
              $runningSame: true,
            };
        const gz = new Uint8Array(gzipSync(Buffer.from(JSON.stringify(payload), 'utf8')));
        emit(['PROFILE-RESULT-GZ', reqId, gz.length, profileDigest(gz)].join(' '));
        emit('DATA 0 ' + Buffer.from(gz).toString('base64'));
        emit('PROFILE-END ' + reqId);
      },
    };
    queueMicrotask(() => socket.onopen());
    return socket;
  };
  const bridge = createFssBridge({
    connect,
    client: nonce,
    grant: async () => { throw new Error('unexpected grant'); },
    getLatencies: () => ({ '1': '42', '2': 'timeout' }),
  });
  const stage1 = await bridge.loadProfiles({ stage: 'fast' });
  assert.equal(stage1.partialCatalog, true);
  assert.equal(bridge.getNodes().length, 1);
  assert.equal(bridge.getLatencies()['1'], '42');
  const stage2 = await bridge.loadCatalog();
  assert.equal(stage2.catalogOnly, true);
  assert.equal(bridge.getNodes().length, 2);
  assert.equal(bridge.getLanDevices().length, 1);
  assert(cmds[0].endsWith(' ' + nonce + ' gz fast'));
  assert(cmds[1].endsWith(' ' + nonce + ' gz catalog'));
}

// One-shot prefetch cache: instant hit, in-flight coalescing, key mismatch invalidation.
{
  let wsOpens = 0, keyState = 'k1', releasePending = null;
  const connect = () => {
    wsOpens++;
    const emit = data => queueMicrotask(() => socket.onmessage({ data }));
    const socket = {
      close() {},
      send(packet) {
        if (!packet.startsWith('READ ')) return;
        const reqId = packet.split(' ')[1];
        const finish = () => {
          emit('PROFILE-ACCEPTED ' + reqId);
          const payload = {
            ok: true, status: 'ok', method: 'loadProfiles', requestId: reqId,
            schemaVersion: 2, savedRev: 5, appliedRev: 5, runtimeState: 'applied',
            partialCatalog: true, catalogRev: 'cat-1', rulesetRev: 'rs-1',
            profiles: { version: 2, rev: 5, devices: [] }, $appliedSame: true,
            context: { mainMode: 7, currentNode: { id: '1', name: 'Main' }, nodes: [{ id: '1', name: 'Main' }], presets: [] },
            $runningSame: true,
          };
          const raw = new TextEncoder().encode(JSON.stringify(payload));
          emit(['PROFILE-RESULT', reqId, raw.length, profileDigest(raw)].join(' '));
          emit('DATA 0 ' + Buffer.from(raw).toString('base64'));
          emit('PROFILE-END ' + reqId);
        };
        if (wsOpens === 2) { releasePending = finish; }
        else finish();
      },
    };
    queueMicrotask(() => socket.onopen());
    return socket;
  };
  const bridge = createFssBridge({
    connect,
    client: nonce,
    prefetchKey: () => keyState,
    grant: async () => { throw new Error('unexpected grant'); },
  });
  // 1. Prefetch completes -> loadProfiles consumes it with 0 extra WS opens.
  await bridge.prefetchFast('k1');
  assert.equal(wsOpens, 1);
  assert.equal(bridge.hasFreshPrefetch('k1'), true);
  const hit = await bridge.loadProfiles({ stage: 'fast' });
  assert.equal(hit.ok, true);
  assert.equal(wsOpens, 1);
  assert.equal(bridge.hasFreshPrefetch('k1'), false);

  // 2. In-flight prefetch coalesces with concurrent loadProfiles (still 1 WS open!).
  const inflight = bridge.prefetchFast('k1');
  const joined = bridge.loadProfiles({ stage: 'fast' });
  await new Promise(r => setTimeout(r, 10));
  assert.equal(wsOpens, 2);
  releasePending();
  await inflight;
  const joinedRes = await joined;
  assert.equal(joinedRes.ok, true);
  assert.equal(wsOpens, 2);

  // 3. Stale key discards prefetch and triggers a fresh fetch.
  await bridge.prefetchFast('k1');
  assert.equal(wsOpens, 3);
  keyState = 'k2';
  const fresh = await bridge.loadProfiles({ stage: 'fast' });
  assert.equal(fresh.ok, true);
  assert.equal(wsOpens, 4);
}

// Multi-chunk 768-char WS DATA streaming (200-node gzipped catalog), truncation check,
// and preserving full catalog nodes across repeat fast reloads with same catalogRev.
{
  const all200 = Array.from({ length: 200 }, (_, i) => ({
    id: String(i + 1),
    identity: `id_${i + 1}`,
    name: `节点 ${i + 1} - 🇭🇰 香港专线 ${i + 1}`,
    type: 4,
    typeName: 'VLESS',
    group: i < 9 ? 'BE88U测试节点' : 'ssLinks_d1eb',
  }));
  let truncateNext = false;
  const connect = () => {
    const emit = data => queueMicrotask(() => socket.onmessage({ data }));
    const socket = {
      close() {},
      send(packet) {
        if (!packet.startsWith('READ ')) return;
        const parts = packet.split(' ');
        const reqId = parts[1];
        const isCatalog = parts.includes('catalog');
        emit('PROFILE-ACCEPTED ' + reqId);
        const payload = isCatalog
          ? {
              ok: true, status: 'ok', method: 'loadProfiles', requestId: reqId,
              catalogOnly: true, catalogRev: 'cat-200', rulesetRev: 'rs-1',
              nodes: all200, lanDevices: [], tailscalePeers: [], presetMeta: {}, runningNodes: null,
            }
          : {
              ok: true, status: 'ok', method: 'loadProfiles', requestId: reqId,
              schemaVersion: 2, savedRev: 9, appliedRev: 9, runtimeState: 'applied',
              partialCatalog: true, catalogRev: 'cat-200', rulesetRev: 'rs-1',
              profiles: { version: 2, rev: 9, devices: [] }, $appliedSame: true,
              context: {
                mainMode: 7, currentNode: all200[0], nodes: all200.slice(0, 23),
                presets: [], catalogRev: 'cat-200', rulesetRev: 'rs-1',
              },
              $runningSame: true,
            };
        const gz = new Uint8Array(gzipSync(Buffer.from(JSON.stringify(payload), 'utf8')));
        const b64 = Buffer.from(gz).toString('base64');
        emit(['PROFILE-RESULT-GZ', reqId, gz.length, profileDigest(gz)].join(' '));
        let idx = 0;
        for (let off = 0; off < b64.length; off += 768) {
          if (truncateNext && idx === 1) break;
          emit(`DATA ${idx} ${b64.slice(off, off + 768)}`);
          idx++;
        }
        emit('PROFILE-END ' + reqId);
      },
    };
    queueMicrotask(() => socket.onopen());
    return socket;
  };
  const bridge = createFssBridge({
    connect,
    client: nonce,
    grant: async () => { throw new Error('unexpected grant'); },
  });
  const s1 = await bridge.loadProfiles({ stage: 'fast' });
  assert.equal(s1.partialCatalog, true);
  assert.equal(bridge.getNodes().length, 23);

  const s2 = await bridge.loadCatalog();
  assert.equal(s2.nodes.length, 200);
  assert.equal(bridge.getNodes().length, 200);

  // Repeat fast reload with same catalogRev must NOT shrink host.nodes back to 23.
  await bridge.loadProfiles({ stage: 'fast', usePrefetch: false });
  assert.equal(bridge.getNodes().length, 200);

  // Truncated multi-chunk response must be rejected cleanly.
  truncateNext = true;
  await assert.rejects(bridge.loadCatalog());
}

// Structured error passthrough in commit(), rich getApplyStatus stages, and _preAdmission tagging.
{
  // 1. commit('applyChanges') returns structured ok:false error even without planId/candidateDigest.
  const bridgeErr = { ok: false, status: 'failed', method: 'applyChanges', requestId: id, message: '未取得有效回执（Xray 校验失败）' };
  const res = await fake(bridgeErr).applyChanges(request);
  assert.equal(res.ok, false);
  assert.equal(res.status, 'failed');
  assert.match(res.message, /Xray 校验失败/);

  // Mismatched planId on ok:false must still be rejected.
  await assert.rejects(fake({ ...bridgeErr, planId: 'wrong_plan' }).applyChanges(request));

  // 2. getApplyStatus returns structured ok:false (e.g. denied) and stage:not_found/applying cleanly.
  const denied = await fake({ ok: false, status: 'denied', method: 'getApplyStatus', requestId: id, message: '会话不匹配' }).getApplyStatus(id);
  assert.equal(denied.ok, false);
  assert.equal(denied.done, false);
  assert.equal(denied.stage, 'denied');
  assert.equal(denied.message, '会话不匹配');

  const notFound = await fake({ ok: true, method: 'getApplyStatus', requestId: id, done: false, stage: 'not_found', message: '未找到记录' }).getApplyStatus(id);
  assert.equal(notFound.ok, true);
  assert.equal(notFound.done, false);
  assert.equal(notFound.stage, 'not_found');

  const applying = await fake({ ok: true, method: 'getApplyStatus', requestId: id, done: false, stage: 'applying', stageDetail: '正在重载 DNS' }).getApplyStatus(id);
  assert.equal(applying.stage, 'applying');
  assert.equal(applying.stageDetail, '正在重载 DNS');

  // 3. Pre-admission FSS-DENIED before END sets _preAdmission = true; post-ACCEPTED close does not.
  const connectDenied = () => {
    const emit = data => queueMicrotask(() => socket.onmessage({ data }));
    const socket = { close() {}, send(pkt) { if (pkt.startsWith('BEGIN ')) emit('FSS-DENIED'); } };
    queueMicrotask(() => socket.onopen());
    return socket;
  };
  let caughtPre = null;
  try {
    await createFssBridge({ connect: connectDenied, client: nonce, grant: async () => {} }).applyChanges(request);
  } catch (e) { caughtPre = e; }
  assert.ok(caughtPre && caughtPre._preAdmission === true, 'FSS-DENIED before END must be _preAdmission');

  const connectMidDrop = () => {
    const emit = data => queueMicrotask(() => socket.onmessage({ data }));
    const socket = {
      close() {},
      send(pkt) {
        if (pkt.startsWith('BEGIN ')) emit('PROFILE-READY ' + nonce);
        if (pkt === 'END ' + nonce) {
          emit('PROFILE-ACCEPTED ' + id);
          queueMicrotask(() => socket.onclose());
        }
      },
    };
    queueMicrotask(() => socket.onopen());
    return socket;
  };
  let caughtPost = null;
  try {
    await createFssBridge({ connect: connectMidDrop, client: nonce, grant: async () => {} }).applyChanges(request);
  } catch (e) { caughtPost = e; }
  assert.ok(caughtPost && !caughtPost._preAdmission, 'socket drop after END/ACCEPTED must NOT be _preAdmission');
}

console.log('10 digest lengths, pure WS, multi-chunk 768B 200-node catalog, two-stage fast+catalog, prefetch cache, gzip+dedup, HTTP fallback, preAdmission/getApplyStatus and error paths passed');
