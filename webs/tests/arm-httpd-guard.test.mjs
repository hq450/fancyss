import { strict as assert } from 'node:assert';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const websDir = path.resolve(__dirname, '..');
const repoDir = path.resolve(websDir, '..');

const adminJs = fs.readFileSync(path.join(repoDir, 'fancyss/res/ss-admin.js'), 'utf8');
const shuntPageJs = fs.readFileSync(path.join(repoDir, 'fancyss/res/ss-shunt-page.js'), 'utf8');
const hostSrc = fs.readFileSync(path.join(websDir, 'src/runtime/host.js'), 'utf8');

// Minimal jQuery Deferred + $.ajax mock that faithfully exercises callbacks,
// .done/.fail/.always, .abort(), and concurrency tracking.
function createMockJQuery(transportImpl) {
  function Deferred() {
    let state = 'pending';
    let resolvedArgs = null;
    let resolvedCtx = null;
    const doneCbs = [];
    const failCbs = [];
    const alwaysCbs = [];

    const promiseApi = {
      state: () => state,
      done(fn) {
        if (typeof fn === 'function') {
          if (state === 'resolved') fn.apply(resolvedCtx, resolvedArgs);
          else if (state === 'pending') doneCbs.push(fn);
        }
        return this;
      },
      fail(fn) {
        if (typeof fn === 'function') {
          if (state === 'rejected') fn.apply(resolvedCtx, resolvedArgs);
          else if (state === 'pending') failCbs.push(fn);
        }
        return this;
      },
      always(fn) {
        if (typeof fn === 'function') {
          if (state !== 'pending') fn.apply(resolvedCtx, resolvedArgs);
          else alwaysCbs.push(fn);
        }
        return this;
      },
    };

    return {
      promise(target) {
        return target ? Object.assign(target, promiseApi) : Object.assign({}, promiseApi);
      },
      resolveWith(ctx, args) {
        if (state !== 'pending') return this;
        state = 'resolved';
        resolvedCtx = ctx;
        resolvedArgs = Array.from(args || []);
        for (const fn of doneCbs) fn.apply(resolvedCtx, resolvedArgs);
        for (const fn of alwaysCbs) fn.apply(resolvedCtx, resolvedArgs);
        return this;
      },
      rejectWith(ctx, args) {
        if (state !== 'pending') return this;
        state = 'rejected';
        resolvedCtx = ctx;
        resolvedArgs = Array.from(args || []);
        for (const fn of failCbs) fn.apply(resolvedCtx, resolvedArgs);
        for (const fn of alwaysCbs) fn.apply(resolvedCtx, resolvedArgs);
        return this;
      },
    };
  }

  function jq() {}
  jq.Deferred = Deferred;
  jq.extend = (...args) => Object.assign({}, ...args);
  jq.ajax = function ajax(urlOrOpts, maybeOpts) {
    const opts = typeof urlOrOpts === 'object' ? Object.assign({}, urlOrOpts) : Object.assign({}, maybeOpts, { url: urlOrOpts });
    return transportImpl(opts, Deferred);
  };
  return jq;
}

function loadAdminSandbox({ pkgArch, cooldownMs = 25, transportImpl }) {
  const jq = createMockJQuery(transportImpl);
  const sandbox = {
    URL,
    Date,
    Math,
    JSON,
    String,
    Number,
    Array,
    Object,
    RegExp,
    Error,
    Promise,
    setTimeout,
    clearTimeout,
    console,
    performance: { now: () => Date.now() },
    jQuery: jq,
    $: jq,
    PKG_ARCH: pkgArch,
    FSS_ENV: { pkgArch },
    __fssArmHttpdCooldownMs: cooldownMs,
    location: { protocol: 'https:', hostname: '192.168.88.1', origin: 'https://192.168.88.1:8443', href: 'https://192.168.88.1:8443/Module_shadowsocks.asp' },
  };
  sandbox.window = sandbox;
  vm.createContext(sandbox);
  vm.runInContext(adminJs, sandbox, { filename: 'ss-admin.js' });
  return { sandbox, jq };
}

function delay(ms) {
  return new Promise((r) => setTimeout(r, ms));
}

// 1. Static invariants: ARM-only gate & host/shunt-page integration
assert(adminJs.includes('function fssIsArmHttpdGuardEnabled()'), 'ss-admin.js must define fssIsArmHttpdGuardEnabled');
assert(adminJs.includes('function fssArmHttpdGate('), 'ss-admin.js must expose fssArmHttpdGate');
assert(adminJs.includes('function fssInstallArmAjaxGuard('), 'ss-admin.js must install $.ajax guard');
assert(hostSrc.includes('function isArmHttpdGuardEnabled()'), 'host.js must define isArmHttpdGuardEnabled');
assert(hostSrc.includes('function runArmHttpdGate('), 'host.js must define runArmHttpdGate');
assert(hostSrc.includes('refreshHostRuntimeState({ reuseRecentMs: 4000 })'), 'host.js finishHydrate must allow reusing fresh shunt-host on ARM HTTP');
assert(hostSrc.includes('let statusBackHttpPending = false;'), 'host.js must prevent get_ss_status_back_httpd self-overlap');
assert(shuntPageJs.includes('function isArmHttpdGuard()'), 'ss-shunt-page.js must gate ARM polling adjustments');

// 2. Non-ARM platforms (hnd, hnd_v8, qca, ipq32, ipq64, mtk) must be 100% pass-through (parallel, zero delay)
for (const arch of ['hnd', 'hnd_v8', 'qca', 'ipq32', 'ipq64', 'mtk']) {
  let active = 0;
  let maxActive = 0;
  const { sandbox, jq } = loadAdminSandbox({
    pkgArch: arch,
    cooldownMs: 40,
    transportImpl(opts, Deferred) {
      const dfd = Deferred();
      const xhr = dfd.promise({ status: 200, readyState: 4, abort() {} });
      active++;
      if (active > maxActive) maxActive = active;
      setTimeout(() => {
        active--;
        if (opts.success) opts.success({ ok: true }, 'success', xhr);
        if (opts.complete) opts.complete(xhr, 'success');
        dfd.resolveWith(opts, [{ ok: true }, 'success', xhr]);
      }, 20);
      return xhr;
    },
  });
  assert.equal(sandbox.fssIsArmHttpdGuardEnabled(), false, `${arch} must NOT enable ARM httpd guard`);
  await Promise.all([
    new Promise((r) => jq.ajax({ url: '/_api/ss', success: r })),
    new Promise((r) => jq.ajax({ url: '/_api/fss_data', success: r })),
    new Promise((r) => jq.ajax({ url: '/_api/fss_node', success: r })),
    new Promise((r) => jq.ajax({ url: '/_api/ss_subprof_', success: r })),
  ]);
  assert.equal(maxActive, 4, `${arch} must remain fully parallel without ARM throttling`);
}

// 3. ARM platform: strict concurrency=1, cooldown gap enforcement, priority ordering, dedup, abort, external bypass, XHR gate
{
  let active = 0;
  let maxActive = 0;
  let lastEndAt = 0;
  const starts = [];
  const gaps = [];
  const order = [];
  let externalRanConcurrently = false;
  let shouldThrowOnce = false;

  const { sandbox, jq } = loadAdminSandbox({
    pkgArch: 'arm',
    cooldownMs: 30,
    transportImpl(opts, Deferred) {
      if (opts.url.startsWith('https://gist.githubusercontent.com/')) {
        const dfd = Deferred();
        const xhr = dfd.promise({ status: 200, readyState: 4, abort() {} });
        if (active > 0) externalRanConcurrently = true;
        setTimeout(() => {
          if (opts.success) opts.success({ ok: true }, 'success', xhr);
          dfd.resolveWith(opts, [{ ok: true }, 'success', xhr]);
        }, 5);
        return xhr;
      }
      if (shouldThrowOnce) {
        shouldThrowOnce = false;
        throw new Error('synthetic sync ajax error');
      }
      const dfd = Deferred();
      let timer = null;
      let settled = false;
      const now = Date.now();
      if (lastEndAt > 0) gaps.push(now - lastEndAt);
      starts.push({ url: opts.url, data: opts.data || '', at: now });
      active++;
      if (active > maxActive) maxActive = active;
      const xhr = dfd.promise({
        status: 0,
        readyState: 1,
        statusText: '',
        abort(st) {
          if (settled) return;
          settled = true;
          clearTimeout(timer);
          active--;
          lastEndAt = Date.now();
          xhr.status = 0;
          xhr.statusText = st || 'abort';
          if (opts.error) opts.error(xhr, 'abort', xhr.statusText);
          if (opts.complete) opts.complete(xhr, 'abort');
          dfd.rejectWith(opts, [xhr, 'abort', xhr.statusText]);
        },
      });
      timer = setTimeout(() => {
        if (settled) return;
        settled = true;
        active--;
        lastEndAt = Date.now();
        xhr.status = 200;
        xhr.readyState = 4;
        xhr.statusText = 'OK';
        let tag = opts.url;
        if (opts.data) {
          try {
            const j = JSON.parse(opts.data);
            if (j.params && j.params[0]) tag = j.params[0];
          } catch {}
        }
        order.push(tag);
        if (opts.success) opts.success({ result: 'ok', tag }, 'success', xhr);
        if (opts.complete) opts.complete(xhr, 'success');
        dfd.resolveWith(opts, [{ result: 'ok', tag }, 'success', xhr]);
      }, 15);
      return xhr;
    },
  });

  assert.equal(sandbox.fssIsArmHttpdGuardEnabled(), true, 'arm must enable ARM httpd guard');
  assert.equal(sandbox.fssIsHttpdProxyUrl('/_api/ss'), true);
  assert.equal(sandbox.fssIsHttpdProxyUrl('/_temp/webtest.txt?x=1'), true);
  assert.equal(sandbox.fssIsHttpdProxyUrl('/_root/files/a.txt'), true);
  assert.equal(sandbox.fssIsHttpdProxyUrl('/_upload'), true);
  assert.equal(sandbox.fssIsHttpdProxyUrl('/res/app/shunt-v2.css'), false);
  assert.equal(sandbox.fssIsHttpdProxyUrl('https://gist.githubusercontent.com/a'), false);
  assert.equal(sandbox.fssIsHttpdProxyUrl('https://192.168.88.1:8443/_api/ss'), true);

  // Enqueue a realistic burst:
  // 1) Initial GET /_api/ss (high, starts immediately)
  // 2) External Gist request (must NOT be blocked by ARM queue)
  // 3) 3 duplicate low-priority status-cache polls (older 2 must be deduped!)
  // 4) 1 low-priority shunt-monitor poll
  // 5) 1 high-priority GET /_api/fss_data (must jump ahead of low-priority polls!)
  // 6) 1 queued high-priority request that gets aborted BEFORE starting (must NEVER hit transport!)
  // 7) 1 raw XHR gated via fssArmHttpdGate (high priority, must respect concurrency=1!)
  let dedupCancelled = 0;
  let queuedAbortErr = 0;
  let queuedAbortComplete = 0;
  let queuedAbortFail = 0;
  let gateOverlap = false;

  const p1 = new Promise((r) => jq.ajax({ url: '/_api/ss', success: r }));
  const pExt = new Promise((r) => jq.ajax({ url: 'https://gist.githubusercontent.com/test.json', success: r }));

  const makePost = (p0, onDone, onErr) => jq.ajax({
    type: 'POST',
    url: '/_api/',
    data: JSON.stringify({ id: 1, method: 'ss_admin.sh', params: [p0], fields: {} }),
    success: onDone,
    error: onErr,
  });

  makePost('read,status-cache', () => { throw new Error('stale status-cache #1 should have been deduped'); }, () => { dedupCancelled++; });
  makePost('read,status-cache', () => { throw new Error('stale status-cache #2 should have been deduped'); }, () => { dedupCancelled++; });
  const pStatus3 = new Promise((r) => makePost('read,status-cache', r));
  const pMonitor = new Promise((r) => makePost('read,shunt-monitor', r));
  const pFssData = new Promise((r) => jq.ajax({ url: '/_api/fss_data', success: r }));

  const abortedReq = jq.ajax({
    url: '/_api/should_never_fire',
    error(_xhr, st) { if (st === 'abort') queuedAbortErr++; },
    complete(_xhr, st) { if (st === 'abort') queuedAbortComplete++; },
  });
  abortedReq.fail((_xhr, st) => { if (st === 'abort') queuedAbortFail++; });
  abortedReq.abort();

  const pGate = new Promise((resolve) => {
    sandbox.fssArmHttpdGate((release) => {
      if (active > 0) gateOverlap = true;
      order.push('xhr:/_root/files/status');
      setTimeout(() => {
        release();
        resolve();
      }, 15);
    }, { priority: 'high' });
  });

  await Promise.all([p1, pExt, pFssData, pGate, pStatus3, pMonitor]);

  assert.equal(maxActive, 1, `ARM must strictly keep maxConcurrent=1, got ${maxActive}`);
  assert.equal(gateOverlap, false, 'fssArmHttpdGate must never overlap with active $.ajax proxy call');
  assert.equal(externalRanConcurrently, true, 'External URL must bypass ARM httpd queue');
  assert.equal(dedupCancelled, 2, '2 stale duplicate low-priority polls must be cancelled cleanly');
  assert.equal(queuedAbortErr, 1, 'aborted queued request must invoke error("abort")');
  assert.equal(queuedAbortComplete, 1, 'aborted queued request must invoke complete("abort")');
  assert.equal(queuedAbortFail, 1, 'aborted queued request must reject .fail()');
  assert(!order.includes('/_api/should_never_fire'), 'aborted queued request must never reach transport');
  assert.deepEqual(
    order,
    ['/_api/ss', '/_api/fss_data', 'xhr:/_root/files/status', 'read,status-cache', 'read,shunt-monitor'],
    `High-priority tasks must execute before low-priority telemetry (got: ${JSON.stringify(order)})`
  );
  // Every consecutive proxy transition must respect the cooldown gap (allow small timer jitter).
  assert(gaps.length >= 3, 'expected multiple cooldown intervals');
  for (const g of gaps) {
    assert(g >= 24, `expected cooldown gap >= 24ms (configured 30ms), got ${g}ms`);
  }

  // Test synchronous throw recovery (queue must NOT deadlock)
  shouldThrowOnce = true;
  let syncErrCaught = false;
  const pFail = new Promise((r) => {
    jq.ajax({ url: '/_api/sync_throw', error() { syncErrCaught = true; r(); } });
  });
  const pAfter = new Promise((r) => {
    jq.ajax({ url: '/_api/after_throw', success: r });
  });
  await Promise.all([pFail, pAfter]);
  assert.equal(syncErrCaught, true, 'sync throw inside origAjax must trigger error callback');

  // Test in-flight abort releases slot cleanly
  let inflightAborted = false;
  const inflightReq = jq.ajax({
    url: '/_api/inflight_abort',
    error(_xhr, st) { if (st === 'abort') inflightAborted = true; },
  });
  await delay(5);
  inflightReq.abort();
  const pAfterAbort = new Promise((r) => jq.ajax({ url: '/_api/after_inflight_abort', success: r }));
  await pAfterAbort;
  assert.equal(inflightAborted, true, 'in-flight abort must invoke error("abort") and release slot');

  const st = sandbox.__fssArmHttpdQueue.getStats();
  assert.equal(st.maxConcurrentObserved, 1, 'queue stats must confirm maxConcurrentObserved === 1');
  assert.equal(st.active, 0, 'queue must have 0 active requests after completion');
  assert.equal(st.queuedHigh, 0, 'high queue must be empty');
  assert.equal(st.queuedLow, 0, 'low queue must be empty');
}

console.log('PASS: ARM-only httpd proxy serializer, priority/dedup/abort/cooldown and non-ARM pass-through verified');
