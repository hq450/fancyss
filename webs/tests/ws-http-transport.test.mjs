import { strict as assert } from 'node:assert';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { gzipSync } from 'node:zlib';
import { createFssBridge, profileDigest } from '../src/shunt/host-bridge.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const websDir = path.resolve(__dirname, '..');
const repoDir = path.resolve(websDir, '..');

const hostSrc = fs.readFileSync(path.join(websDir, 'src/runtime/host.js'), 'utf8');
const bridgeSrc = fs.readFileSync(path.join(websDir, 'src/shunt/host-bridge.js'), 'utf8');
const adminJs = fs.readFileSync(path.join(repoDir, 'fancyss/res/ss-admin.js'), 'utf8');
const shuntPageJs = fs.readFileSync(path.join(repoDir, 'fancyss/res/ss-shunt-page.js'), 'utf8');
const viewsSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_admin_views.sh'), 'utf8');
const confSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_conf.sh'), 'utf8');

// 1. Static invariants guaranteeing WS-first when WS is up, and complete HTTP fallback when WS is down.
assert(hostSrc.includes('function map_temp_url_to_view('), 'poll_text_file must map /_temp/* to admin views for WS transport');
assert(hostSrc.includes('wswt.onend = () => {'), 'batch webtest watchdog must refresh on WS onend');
assert(hostSrc.includes('singleLatencySocket.onend = () => {'), 'single webtest watchdog must refresh on WS onend');
assert(hostSrc.includes('ctl.onend = () => done(true);'), 'webtest cache WS reader must settle on empty FSS-END');
assert(hostSrc.includes("w.fssAdminRead(`test-node ${node}`"), 'HTTP single latency fallback must use lightweight test-node view');
assert(hostSrc.includes('if (!ws_probed_once && !is_ws_available()'), 'status refresh must not re-probe a failed WS on every DBus refresh');
assert(hostSrc.includes("readDiagJsonView('process-lite')") && hostSrc.includes('w.fssShuntPage.readJsonView(viewName)') && hostSrc.includes('w.fssAdminRead(viewName'), 'proc status v2 must use WS-first readJsonView with HTTP fssAdminRead fallback');
assert(viewsSh.includes('process-lite)') && viewsSh.includes('process-net)') && viewsSh.includes('process-probe)'), 'ss_admin_views.sh must expose structured process-lite/net/probe views');
assert(!hostSrc.includes("push_data('ss_conf.sh', '8', is_ws_available() ? {} : '')"), 'restartDnsmasq must pass object fields in HTTP mode');
assert(!hostSrc.includes("push_data('ss_conf.sh', '3', '')"), 'resetAllConfig must pass object fields in HTTP mode');
assert(hostSrc.includes('if (!start_latency_ws(2)) {\n              batchLatencyPollSeq += 1;\n              get_latency_data(2, batchLatencyPollSeq);'), 'visibilitychange must resume HTTP batch latency polling when WS is unavailable');

assert(adminJs.includes('"/_temp/dns_cdn.txt":"log-dns 1"'), 'ss-admin.js fssAdminFile must map DNS test files to log-dns views');
assert(adminJs.includes('applyWs.onend = function()'), 'fssApplySettings must handle applyWs onend fallback');
assert(adminJs.includes('__FSS_B64__ '), 'ss-admin.js fssAdminSocket must reassemble chunked __FSS_B64__ WS JSON payloads');

assert(shuntPageJs.includes('function waitProbeIfPending()'), 'ss-shunt-page.js read() must wait for WS probe before deciding WS vs HTTP');
assert(shuntPageJs.includes("ws_open_timeout"), 'ss-shunt-page.js readWs() must have bounded WS open timeout');

assert(bridgeSrc.includes('const openTimer = !customConnect ? setTimeout('), 'host-bridge.js profileTransport must bound WS handshake open timeout');
assert(viewsSh.includes('/bin/sh /koolshare/scripts/ss_status.sh ws'), 'status-native view must fall back in-process instead of triggering WS deny');
assert(viewsSh.includes('log-dns)'), 'ss_admin_views.sh must expose log-dns view');

// 1b. Export & offline pack robustness invariants (issue #34011)
assert(
  confSh.includes('if [ ! -L /koolshare/webs/files ] || [ "$(readlink /koolshare/webs/files 2>/dev/null)" != "/tmp/files" ]; then') &&
    confSh.includes('rm -rf /koolshare/webs/files'),
  'ss_conf.sh prepare_download_dir must replace non-symlink /koolshare/webs/files directory (e.g. from usb2jffs)'
);
assert(
  confSh.includes('/tmp/files/fancyss_pack_ready.txt') &&
    confSh.includes('/tmp/files/fancyss_export_json.status') &&
    confSh.includes('/tmp/files/fancyss_export_legacy.status'),
  'ss_conf.sh must write dot-free status markers for export & pack tasks'
);
assert(
  !hostSrc.includes("'_root/files/") && !hostSrc.includes('`_root/files/'),
  'host.js must use absolute /_root/files/ paths rather than relative _root/files/'
);
assert(
  hostSrc.includes("'/_root/files/fancyss_export_json.status'") &&
    hostSrc.includes("'/_root/files/fancyss_export_legacy.status'") &&
    hostSrc.includes('/_root/files/fancyss_pack_ready.txt'),
  'host.js must poll dot-free export/pack status markers'
);
assert(
  hostSrc.includes("contentType: 'application/json'") &&
    hostSrc.includes("method: 'ss_conf.sh', params: [String(arg)]"),
  'host.js ss_conf.sh POST /_api/ requests must send JSON contentType and string params'
);
assert(
  hostSrc.includes('download_route_file(kind === \'legacy\' ? 1 : 12, (ok, message) =>') &&
    hostSrc.includes('download_route_file(2, (ok, message) =>'),
  'host.js exportBackup and packPlugin must forward concrete failure messages'
);

// 2. Runtime test: profileTransport uses pure WS when wsAvailable=true (0 HTTP calls),
//    and pure HTTP when wsAvailable=false (0 WS opens) across read + write methods.
const nonce = 'b'.repeat(32);
{
  let wsOpens = 0;
  let httpCalls = 0;
  const connect = () => {
    wsOpens++;
    const emit = (data) => queueMicrotask(() => socket.onmessage({ data }));
    let reqId = '';
    const socket = {
      close() {},
      send(pkt) {
        if (pkt.startsWith('READ ')) {
          reqId = pkt.split(' ')[1];
          emit(`PROFILE-ACCEPTED ${reqId}`);
          const payload = {
            ok: true, status: 'ok', method: 'loadProfiles', requestId: reqId,
            schemaVersion: 2, savedRev: 1, appliedRev: 1, runtimeState: 'applied',
            profiles: { version: 2, rev: 1, devices: [] }, $appliedSame: true,
            context: { mainMode: 7, nodes: [] }, $runningSame: true,
          };
          const gz = new Uint8Array(gzipSync(Buffer.from(JSON.stringify(payload), 'utf8')));
          emit(`PROFILE-RESULT-GZ ${reqId} ${gz.length} ${profileDigest(gz)}`);
          emit(`DATA 0 ${Buffer.from(gz).toString('base64')}`);
          emit(`PROFILE-END ${reqId}`);
        } else if (pkt.startsWith('BEGIN ')) {
          reqId = pkt.split(' ')[1];
          emit(`PROFILE-READY ${nonce}`);
        } else if (pkt === `END ${nonce}`) {
          emit(`PROFILE-ACCEPTED ${reqId}`);
          const payload = { ok: true, status: 'ok', method: 'probeGroups', requestId: reqId, observatory: {} };
          const raw = new TextEncoder().encode(JSON.stringify(payload));
          emit(`PROFILE-RESULT ${reqId} ${raw.length} ${profileDigest(raw)}`);
          emit(`DATA 0 ${Buffer.from(raw).toString('base64')}`);
          emit(`PROFILE-END ${reqId}`);
        }
      },
    };
    queueMicrotask(() => socket.onopen());
    return socket;
  };
  const bridge = createFssBridge({
    wsAvailable: () => true,
    connect,
    client: nonce,
    httpFallback: async () => { httpCalls++; throw new Error('must not call HTTP when WS is available'); },
    grant: async () => { throw new Error('unexpected grant'); },
  });
  const loaded = await bridge.loadProfiles();
  assert.equal(loaded.ok, true);
  const probed = await bridge.probeGroups();
  assert.equal(probed.ok, true);
  assert.equal(wsOpens, 2);
  assert.equal(httpCalls, 0);
}

{
  let wsOpens = 0;
  const httpMethods = [];
  const bridge = createFssBridge({
    wsAvailable: () => false,
    connect: () => { wsOpens++; throw new Error('must not open WS when WS is unavailable'); },
    client: nonce,
    httpFallback: async (method, reqId, _body, _digest, _client, _gz, stage) => {
      httpMethods.push(`${method}:${stage || ''}`);
      let payload;
      if (method === 'loadProfiles' && stage === 'catalog') {
        payload = { ok: true, status: 'ok', method, requestId: reqId, catalogOnly: true, catalogRev: 'c1', rulesetRev: 'r1', nodes: [{ id: '1', name: 'N1' }] };
      } else if (method === 'loadProfiles') {
        payload = {
          ok: true, status: 'ok', method, requestId: reqId,
          schemaVersion: 2, savedRev: 2, appliedRev: 2, runtimeState: 'applied',
          profiles: { version: 2, rev: 2, devices: [] }, $appliedSame: true,
          context: { mainMode: 7, nodes: [] }, $runningSame: true,
        };
      } else {
        payload = { ok: true, status: 'ok', method, requestId: reqId, observatory: { outbounds: [] } };
      }
      const raw = new TextEncoder().encode(JSON.stringify(payload));
      return { compressed: false, bytes: raw, length: raw.length, hash: profileDigest(raw) };
    },
  });
  await bridge.loadProfiles({ stage: 'fast' });
  await bridge.loadCatalog();
  await bridge.probeGroups();
  await bridge.overrideGroup('grp_1', 'proxy1');
  assert.equal(wsOpens, 0);
  assert.deepEqual(httpMethods, ['loadProfiles:fast', 'loadProfiles:catalog', 'probeGroups:', 'overrideGroup:']);
}

console.log('PASS: WS-first preference and complete HTTP fallback invariants verified');
