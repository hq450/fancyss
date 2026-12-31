// The management page is commonly HTTP, where SubtleCrypto is unavailable.
// Standard SHA-256 of the UTF-8 request, also checked independently by Zig.
const K = new Uint32Array([
  0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
  0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
  0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
  0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
  0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
  0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
  0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
  0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2
]);
export function profileDigest(bytes) {
  const h = new Uint32Array([0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19]);
  const block = new Uint8Array(Math.ceil((bytes.length + 9) / 64) * 64);
  block.set(bytes);
  block[bytes.length] = 128;
  const v = new DataView(block.buffer);
  v.setUint32(block.length - 4, bytes.length * 8);
  const w = new Uint32Array(64);
  const r = (n,b) => (n >>> b) | (n << (32 - b));
  for (let off = 0; off < block.length; off += 64) {
    for (let i = 0; i < 16; i++) w[i] = v.getUint32(off + 4 * i);
    for (let i = 16; i < 64; i++) {
      const x = w[i-15], y = w[i-2];
      w[i] = w[i-16] + (r(x,7)^r(x,18)^(x>>>3)) + w[i-7] + (r(y,17)^r(y,19)^(y>>>10));
    }
    let [a,b,c,d,e,f,g,z] = h;
    for (let i = 0; i < 64; i++) {
      const t = z + (r(e,6)^r(e,11)^r(e,25)) + ((e&f)^(~e&g)) + K[i] + w[i];
      const u = (r(a,2)^r(a,13)^r(a,22)) + ((a&b)^(a&c)^(b&c));
      z=g; g=f; f=e; e=(d+t)>>>0; d=c; c=b; b=a; a=(t+u)>>>0;
    }
    [a,b,c,d,e,f,g,z].forEach((n,i) => { h[i] += n; });
  }
  return Array.from(h, n => n.toString(16).padStart(8,'0')).join('');
}

const copy = x => JSON.parse(JSON.stringify(x));
const token = () => Array.from(crypto.getRandomValues(new Uint8Array(16)), b => b.toString(16).padStart(2,'0')).join('');
function pageKey() {
  const name = 'fancyss.shunt.page.v2';
  try {
    const existing = sessionStorage.getItem(name);
    if (/^[a-f0-9]{32}$/.test(existing)) return existing;
    const secret = token();
    sessionStorage.setItem(name,secret);
    return secret;
  } catch { return token(); }
}

async function decodeReplyBytes(bytes, compressed) {
  if (!compressed) return new TextDecoder('utf-8', { fatal: true }).decode(bytes);
  if (typeof DecompressionStream !== 'function') throw new Error('浏览器不支持解压响应。');
  const stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream('gzip'));
  const buf = await new Response(stream).arrayBuffer();
  return new TextDecoder('utf-8', { fatal: true }).decode(new Uint8Array(buf));
}

function hydrateProfileReply(data) {
  if (!data || typeof data !== 'object') return data;
  if (data.$appliedSame && data.profiles) {
    data.appliedProfiles = copy(data.profiles);
    delete data.$appliedSame;
  }
  if (data.context && data.$runningSame) {
    data.runningContext = copy(data.context);
    delete data.$runningSame;
  } else if (data.context && data.runningContext && typeof data.runningContext === 'object') {
    if (data.runningContext.$nodesSame) {
      data.runningContext.nodes = copy(data.context.nodes || []);
      delete data.runningContext.$nodesSame;
    }
    if (data.runningContext.$presetsSame) {
      data.runningContext.presets = copy(data.context.presets || []);
      delete data.runningContext.$presetsSame;
    }
    if (data.runningContext.$presetMetaSame) {
      data.runningContext.presetMeta = copy(data.context.presetMeta || {});
      delete data.runningContext.$presetMetaSame;
    }
  }
  return data;
}

function hasCachedWsOk() {
  try {
    return typeof location !== 'undefined' && location.protocol === 'http:' &&
      typeof sessionStorage !== 'undefined' && sessionStorage.getItem('fancyss.ws.ok') === '1';
  } catch {
    return false;
  }
}

async function waitWsProbe() {
  if (typeof window === 'undefined' || !window.ws_probe_pending) return;
  if (hasCachedWsOk()) return;
  const probe = window.__fssWsProbePromise;
  if (probe && typeof probe.then === 'function') {
    await Promise.race([probe, new Promise(resolve => setTimeout(resolve, 1800))]);
    return;
  }
  const deadline = Date.now() + 1800;
  while (window.ws_probe_pending && Date.now() < deadline) {
    await new Promise(resolve => setTimeout(resolve, 25));
  }
}

// Each transaction prefers a pure WebSocket channel when available, avoiding
// per-request /_api/ calls. Falls back to /_api/ HTTP only when WS is unavailable.
export function profileTransport({
  grant = typeof window !== 'undefined' ? window.fssAdminProfileGrant : undefined,
  connect,
  httpFallback,
  wsAvailable,
  client = pageKey(),
  gzip = typeof DecompressionStream === 'function',
} = {}) {
  const customConnect = typeof connect === 'function';
  const open = connect || (() => new WebSocket('ws://' + location.hostname + ':803/'));
  const getHttp = () => (typeof httpFallback === 'function'
    ? httpFallback
    : (typeof window !== 'undefined' && typeof window.fssAdminProfileHttp === 'function' ? window.fssAdminProfileHttp : null));
  const checkWsAvailable = () => {
    if (typeof wsAvailable === 'function') return !!wsAvailable();
    if (customConnect) return true;
    if (typeof window !== 'undefined' && typeof window.is_ws_available === 'function') {
      if (window.is_ws_available()) return true;
      if (window.ws_probe_pending && hasCachedWsOk()) return true;
      return false;
    }
    return typeof location !== 'undefined' && location.protocol === 'http:';
  };
  async function verifyAndDecode(method, id, bytes, length, hash, compressed) {
    if (!length || bytes.length !== length || profileDigest(bytes) !== hash) {
      throw new Error('响应不完整或与本次请求不匹配。');
    }
    const text = await decodeReplyBytes(bytes, compressed);
    const data = hydrateProfileReply(JSON.parse(text));
    if (data?.requestId !== id || data.method !== method || typeof data.ok !== 'boolean') {
      throw new Error('响应不完整或与本次请求不匹配。');
    }
    return data;
  }
  function preAdmissionError(msg) {
    const err = new Error(msg);
    err._preAdmission = true;
    return err;
  }
  async function exchangeHttp(method, id, body, digest, wantGz, stage) {
    const http = getHttp();
    if (!http) throw preAdmissionError('WebSocket 不可用且未找到 HTTP 回退接口。');
    const res = await http(method, id, body, digest, client, wantGz, stage);
    return verifyAndDecode(method, id, res.bytes, res.length, res.hash, !!res.compressed);
  }
  return async function exchange(method, params, opts = {}) {
    const id = params.requestId || token();
    if (typeof id!=='string' || !/^[A-Za-z0-9_-]{1,64}$/.test(id) || /[\r\n]/.test(id)) throw preAdmissionError('请求编号无效。');
    const body = new TextEncoder().encode(JSON.stringify({...params,requestId:id,method}));
    if (body.length > 1048576) throw preAdmissionError('高级分流请求超过 1 MiB。');
    const digest = profileDigest(body);
    const fastRead = method === 'loadProfiles' && (!params || Object.keys(params).length === 0);
    const readStage = fastRead && (opts.stage === 'fast' || opts.stage === 'catalog') ? opts.stage : '';
    const wantGz = !!gzip && typeof DecompressionStream === 'function';
    const count = Math.ceil(body.length / 1536);
    if (!customConnect) await waitWsProbe();
    if (!checkWsAvailable()) {
      return exchangeHttp(method, id, body, digest, wantGz, readStage);
    }
    try {
      return await new Promise((resolve,reject) => {
        let socket;
        try { socket = open(); } catch (e) { const err = preAdmissionError('无法建立 WebSocket 连接，请重试。'); err._wsOpenFailed = true; reject(err); return; }
        let state = fastRead ? 'read' : 'open', nonce, length, hash, compressed = false, offset = 0, chunks = [], finished = false, opened = false, dispatched = false;
        const timer = setTimeout(() => fail(dispatched ? '请求超时，请查询原请求结果。' : '请求超时（未送达路由器），请重试。'), 300000);
        const openTimer = !customConnect ? setTimeout(() => { if (!opened) fail('连接超时（未建立通道），请重试。', true, true); }, 2500) : null;
        function finish(error,data) {
          if (finished) return;
          finished = true;
          clearTimeout(timer);
          if (openTimer) clearTimeout(openTimer);
          try { socket.close(); } catch {}
          if (error) reject(error); else resolve(data);
        }
        function fail(s, openFail = false, preAdmission = !dispatched) {
          const err = new Error(s || '响应不完整或与本次请求不匹配。');
          if (openFail) err._wsOpenFailed = true;
          if (preAdmission) err._preAdmission = true;
          finish(err);
        }
        function sendChunks(readyNonce) {
          nonce = readyNonce;
          state = 'commit';
          for (let i=0;i<count;i++) {
            const part = body.subarray(i*1536,(i+1)*1536);
            socket.send('PART ' + i + ' ' + btoa(String.fromCharCode(...part)));
          }
          dispatched = true;
          socket.send('END ' + nonce);
        }
        socket.onerror = socket.onclose = () => fail(
          dispatched ? '连接已断开，请查询原请求结果。' : '与路由器的连接已断开（请求尚未提交），请重试。',
          !opened,
          !dispatched
        );
        socket.onopen = () => {
          opened = true;
          if (openTimer) clearTimeout(openTimer);
          socket.send('profile ' + method);
          const cmd = fastRead
            ? ['READ', id, digest, client, ...(wantGz ? ['gz'] : []), ...(readStage ? [readStage] : [])]
            : ['BEGIN', id, body.length, count, digest, client, ...(wantGz ? ['gz'] : [])];
          socket.send(cmd.join(' '));
        };
        socket.onmessage = async event => {
          if (finished) return;
          try {
            const line = String(event.data);
            if (line === 'FSS-DENIED') return fail('登录已失效或请求未通过校验，请重新登录后重试。', false, state !== 'header' && state !== 'data');
            const auth = /^PROFILE-AUTH (open|commit|read) ([0-9a-f]{32})$/.exec(line);
            if (auth && auth[1] === state && (!nonce || auth[2] === nonce)) {
              const phase = state;
              nonce = auth[2]; state = 'authorizing';
              if (phase === 'commit') dispatched = true;
              try {
                await grant(nonce,phase,method,id,digest,client);
              } catch (gErr) {
                if (gErr && typeof gErr === 'object' && (phase !== 'commit' || gErr._authDenied)) {
                  gErr._preAdmission = true;
                }
                throw gErr;
              }
              if (finished) return;
              state = phase === 'open' ? 'ready' : 'accepted';
              socket.send('confirm ' + phase + ' ' + nonce);
            } else if ((state === 'ready' || state === 'open') && /^PROFILE-READY ([0-9a-f]{32})$/.test(line)) {
              const readyNonce = line.slice(14);
              if (nonce && readyNonce !== nonce) return fail();
              sendChunks(readyNonce);
            } else if ((state === 'accepted' || state === 'read' || state === 'commit') && line === 'PROFILE-ACCEPTED ' + id) {
              dispatched = true;
              state = 'header';
            } else if (state === 'header') {
              const m = /^(PROFILE-RESULT(?:-GZ)?) ([\w-]+) ([1-9]\d{0,6}) ([a-f0-9]{64})$/.exec(line);
              if (!m || m[2]!==id || +m[3]>8388608) return fail();
              compressed = m[1] === 'PROFILE-RESULT-GZ';
              length=+m[3]; hash=m[4]; state='data';
            } else if (state === 'data' && line === 'PROFILE-END ' + id) {
              if (offset !== 4 * Math.ceil(length / 3)) return fail();
              const bytes=Uint8Array.from(atob(chunks.join('')), c => c.charCodeAt(0));
              const data = await verifyAndDecode(method, id, bytes, length, hash, compressed);
              finish(null,data);
            } else if (state === 'data') {
              const expectedB64 = 4 * Math.ceil(length / 3);
              const m=/^DATA (0|[1-9]\d*) ([A-Za-z0-9+/=]{1,8192})$/.exec(line);
              if (!m || +m[1]!==chunks.length || offset + m[2].length > expectedB64) return fail();
              chunks.push(m[2]); offset+=m[2].length;
            } else fail();
          } catch (err) {
            if (!dispatched && err && typeof err === 'object') err._preAdmission = true;
            finish(err);
          }
        };
      });
    } catch (err) {
      // Only fall back to HTTP if the WS handshake never even opened (no side effects sent).
      if (err && err._wsOpenFailed && !customConnect && getHttp()) {
        try { if (typeof sessionStorage !== 'undefined') sessionStorage.removeItem('fancyss.ws.ok'); } catch {}
        if (typeof window !== 'undefined' && typeof window.__fssMarkWsUnavailable === 'function') {
          window.__fssMarkWsUnavailable();
        }
        return exchangeHttp(method, id, body, digest, wantGz, readStage);
      }
      throw err;
    }
  };
}

export function createFssBridge(options={}) {
  const send = profileTransport(options);
  let host={}, previewScope;
  const PREFETCH_TTL_MS = 30000;
  let prefetched = null;
  function pageScope() { return options.pageScope?.() ?? ''; }
  function currentPrefetchKey() { return options.prefetchKey?.() ?? ''; }
  function clearPrefetch() { prefetched = null; }
  function hasFreshPrefetch(key = currentPrefetchKey()) {
    if (!prefetched || prefetched.key !== key) return false;
    if (prefetched.promise) return true;
    return !!prefetched.data && (Date.now() - prefetched.at) < PREFETCH_TTL_MS;
  }
  function prefetchFast(key = currentPrefetchKey()) {
    if (hasFreshPrefetch(key)) return prefetched.promise || Promise.resolve(prefetched.data);
    const entry = { key, at: Date.now(), promise: null, data: null };
    prefetched = entry;
    entry.promise = send('loadProfiles', {}, { stage: 'fast' }).then(data => {
      if (prefetched === entry) {
        entry.promise = null;
        if (data?.ok && data.status === 'ok' && data.context && data.profiles) {
          entry.data = data;
          entry.at = Date.now();
        } else {
          prefetched = null;
        }
      }
      return data;
    }).catch(() => {
      if (prefetched === entry) prefetched = null;
      return null;
    });
    return entry.promise;
  }
  const listeners=new Set();
  async function commit(method,req) {
    clearPrefetch();
    if(!req?.requestId || !req.planId || !req.candidateDigest) {
      const err = new Error('缺少预览凭据。');
      err._preAdmission = true;
      throw err;
    }
    if (options.pageScope && previewScope!==pageScope()) return {...req,ok:false,conflict:true,status:'conflict',message:'页面设置已变化，请重试。'};
    const res=await send(method,req);
    if (!res || typeof res.ok !== 'boolean') throw new Error('未取得对应的操作回执。');
    if (!res.ok) {
      if ((res.baseRev !== undefined && res.baseRev !== null && res.baseRev !== req.baseRev) ||
          (res.planId !== undefined && res.planId !== null && res.planId !== req.planId) ||
          (res.candidateDigest !== undefined && res.candidateDigest !== null && res.candidateDigest !== req.candidateDigest)) {
        throw new Error('未取得对应的操作回执。');
      }
      return res;
    }
    if (res.baseRev!==req.baseRev || res.planId!==req.planId || res.candidateDigest!==req.candidateDigest ||
        !Number.isSafeInteger(res.savedRev) ||
        (method==='applyChanges' ? !['applied','noop'].includes(res.status) || res.appliedRev!==res.savedRev || res.savedRev<req.baseRev :
          res.status!=='saved' || res.savedRev<=req.baseRev)) throw new Error('未取得对应的操作回执。');
    return res;
  }
  return {
    bridgeVersion:2,profileSchemaVersion:2,isMock:false,
    getSkin:()=>options.skin?.() || host.skin || 'ASUSWRT',
    getMainMode:()=>host.mainMode, getProxyIpv6:()=>host.proxyIpv6,
    getCurrentNode:()=>copy(host.currentNode||null),getNodes:()=>copy(host.nodes||[]),
    getCapabilities:()=>copy(host.capabilities||null),getLimits:()=>copy(host.limits||null),
    getPresets:()=>copy(host.presets||[]),getLanDevices:()=>copy(host.lanDevices||[]),
    getTailscalePeers:()=>copy(host.tailscalePeers||[]),getPresetMeta:()=>copy(host.presetMeta||{}),
    getTrafficStats:()=>copy(host.trafficStats||{}),getSlots:()=>copy(host.slots||{}),
    getOccupiedPorts:()=>copy(host.occupiedPorts||[]),
    getCatalogRev:()=>host.catalogRev,getRulesetRev:()=>host.rulesetRev,
    getLatencies:()=>copy(options.getLatencies?.()||{}),
    getStatusSettings:()=>options.getStatusSettings?.()||null,
    setStatusSettings:val=>options.setStatusSettings?.(val),
    bindEditor:controller=>options.bindEditor?.(controller),
    onReady:()=>options.onReady?.(),
    onUpdate(fn) {listeners.add(fn);return ()=>listeners.delete(fn);},
    openNodeEditor:id=>options.openNodeEditor?.(id),
    nodesHost:options.nodesHost||null,
    pagesHost:options.pagesHost||null,
    ui:options.ui||null,
    prefetchFast,
    clearPrefetch,
    hasFreshPrefetch,
    readPreset:(baseRev,id)=>send('readPreset',{baseRev,preset:{id}}),
    savePreset:(baseRev,preset)=>{ clearPrefetch(); return send('savePreset',{baseRev,preset}); },
    deletePreset:(baseRev,id)=>{ clearPrefetch(); return send('deletePreset',{baseRev,preset:{id}}); },
    overrideGroup:(groupId,targetTag='')=>send('overrideGroup',{groupId,targetTag}),
    probeGroups:()=>send('probeGroups',{}),
    async loadProfiles(opts) {
      const stage = opts?.stage === 'fast' ? 'fast' : '';
      let data = null;
      if (stage === 'fast' && opts?.usePrefetch !== false && prefetched) {
        const key = currentPrefetchKey();
        const entry = prefetched;
        prefetched = null;
        if (entry.key === key) {
          if (entry.data && (Date.now() - entry.at) < PREFETCH_TTL_MS) {
            data = entry.data;
          } else if (entry.promise) {
            const awaited = await entry.promise;
            if (awaited?.ok && awaited.status === 'ok' && awaited.context && awaited.profiles) {
              data = awaited;
            }
          }
        }
      } else if (stage !== 'fast') {
        clearPrefetch();
      }
      if (!data) data = await send('loadProfiles',{},stage ? {stage} : undefined);
      if(data.ok && (data.status!=='ok' || !data.context || !data.profiles || data.schemaVersion!==2 || data.profiles.version!==2 || data.profiles.rev!==data.savedRev || data.appliedProfiles?.rev!==data.appliedRev || !Number.isSafeInteger(data.appliedRev) || data.appliedRev>data.savedRev)) throw new Error('档案响应不完整。');
      const nextHost = data.context || {};
      if (data.partialCatalog && host?.catalogRev && nextHost.catalogRev === host.catalogRev &&
          Array.isArray(host.nodes) && host.nodes.length > (Array.isArray(nextHost.nodes) ? nextHost.nodes.length : 0)) {
        nextHost.nodes = host.nodes;
      }
      host = nextHost;
      for(const fn of listeners) fn();
      return data;
    },
    async loadCatalog() {
      const data=await send('loadProfiles',{},{stage:'catalog'});
      if(!data.ok || data.status!=='ok' || !data.catalogOnly || !Array.isArray(data.nodes)) throw new Error('节点目录响应不完整。');
      host={...host,nodes:data.nodes,lanDevices:Array.isArray(data.lanDevices)?data.lanDevices:(host.lanDevices||[]),
        tailscalePeers:Array.isArray(data.tailscalePeers)?data.tailscalePeers:(host.tailscalePeers||[]),
        presetMeta:(data.presetMeta && typeof data.presetMeta==='object')?data.presetMeta:(host.presetMeta||{}),
        catalogRev:data.catalogRev??host.catalogRev,rulesetRev:data.rulesetRev??host.rulesetRev};
      for(const fn of listeners) fn();
      return data;
    },
    async planChanges({baseRev,profiles,mainNodeId}) {
      const before=pageScope();
      const payload=mainNodeId ? {baseRev,profiles,mainNodeId:String(mainNodeId)} : {baseRev,profiles};
      const r=await send('planChanges',payload);
      if(before!==pageScope())throw new Error('页面设置已变化，请重试。');
      previewScope=before;
      if(r.ok && (r.baseRev!==baseRev || !r.planId || !r.candidateDigest || !Number.isInteger(r.tier) ||
        r.tier<0 || r.tier>4 || !Array.isArray(r.errors) || !Array.isArray(r.affectedDevices))) throw new Error('预览结果不完整。');
      return r;
    },
    saveProfiles:req=>commit('saveProfiles',req),
    async discardDraft(req) {
      clearPrefetch();
      const r=await send('discardDraft',req);
      if(r.ok && (!['discarded','noop'].includes(r.status) || !Number.isSafeInteger(r.savedRev) ||
        r.savedRev!==r.appliedRev || r.savedRev<req.baseRev)) throw new Error('无法核对草稿修订。');
      return r;
    },
    applyChanges:req=>commit('applyChanges',req),
    async getApplyStatus(requestId) {
      const status=await send('getApplyStatus',{requestId});
      if (!status || typeof status !== 'object' || typeof status.ok !== 'boolean') {
        throw new Error('无法核对原请求结果（路由器响应格式无效）。');
      }
      if (!status.ok) {
        return {
          ok: false,
          done: false,
          stage: status.status || 'error',
          message: status.message || '无法核对原请求结果。',
        };
      }
      if (typeof status.done !== 'boolean' || (status.done && (!status.result ||
        status.result.requestId!==requestId || status.result.method!=='applyChanges'))) {
        throw new Error('无法核对原请求结果。');
      }
      return status;
    }
  };
}
