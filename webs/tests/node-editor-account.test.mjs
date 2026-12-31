import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  PROTOCOL_TABS,
  buildHy2BaseFinalmask,
  buildSampleJson,
  buildSocks5XrayJson,
  buildWireGuardXrayJson,
  buildXdriveXrayJson,
  computeProtocolVisibility,
  computeProtocolWarnings,
  createEmptyNodeForm,
  isProtocolShuntSupported,
  normalizeHy2Ports,
  normalizeMieruPortOrRange,
  normalizeNodeForEditor,
  parseShareUriToNodeForm,
  parseSocks5QuickString,
  parseSocks5XrayJson,
  parseWireGuardConf,
  parseWireGuardReserved,
  parseWireGuardXrayJson,
  parseXdriveFromXrayJson,
  protocolFlagToType,
  typeToProtocolFlag,
  validateNodeForm,
} from '../src/shunt/node-form-schema.js';
import {
  build_mieru_standard_link,
  build_xray_standard_link,
  get_node_card_protocol_class,
  get_node_display_type_label,
  is_node_raw_secret_field,
  is_wireguard_node_conf,
  prune_schema2_node_payload,
} from '../src/runtime/nodes.js';
import { createMockBridge } from '../src/shunt/bridge.js';
import { encodeQrMatrix } from '../src/shunt/qr-encoder.js';
import { HINTS, getHintContent } from '../src/shunt/hints.js';
import { HINT_SIZE_WIDTHS, parseInlineTokens, tokenizeCode, normalizeHintContent, extractHintPlainText } from '../src/shunt/hintRichText.js';
import { useShuntStore } from '../src/shared/useShuntStore.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const websDir = path.resolve(__dirname, '..');
const repoDir = path.resolve(websDir, '..');

let passed = 0;
function test(name, fn) {
  fn();
  passed++;
}
async function testAsync(name, fn) {
  await fn();
  passed++;
}

// 1. Protocol tab mapping & lite package filtering
test('PROTOCOL_TABS maps all 13 protocols and preserves fullOnly flags', () => {
  assert.equal(PROTOCOL_TABS.length, 13);
  assert.equal(protocolFlagToType('shadowsocks'), '0');
  assert.equal(protocolFlagToType('shadowsocksR'), '1');
  assert.equal(protocolFlagToType('v2ray'), '3');
  assert.equal(protocolFlagToType('xray'), '4');
  assert.equal(protocolFlagToType('socks5'), '4');
  assert.equal(protocolFlagToType('wireguard'), '4');
  assert.equal(protocolFlagToType('trojan'), '5');
  assert.equal(protocolFlagToType('naive'), '6');
  assert.equal(protocolFlagToType('tuic'), '7');
  assert.equal(protocolFlagToType('hysteria2'), '8');
  assert.equal(protocolFlagToType('anytls'), '9');
  assert.equal(protocolFlagToType('mieru'), '11');
  assert.equal(protocolFlagToType('chain'), '10');

  assert.equal(typeToProtocolFlag('11'), 'mieru');
  assert.equal(PROTOCOL_TABS.find((t) => t.flag === 'mieru')?.fullOnly, false);
  assert.equal(typeToProtocolFlag('4', { xray_prot: 'wireguard' }), 'wireguard');
  assert.equal(PROTOCOL_TABS.find((t) => t.flag === 'wireguard')?.fullOnly, false);
  assert.equal(typeToProtocolFlag('4', { xray_prot: 'socks' }), 'socks5');
  assert.equal(typeToProtocolFlag('4', { isSocks5: true }), 'socks5');
  assert.equal(typeToProtocolFlag('4', { xray_network: 'xhttp' }), 'xray');

  const liteTabs = PROTOCOL_TABS.filter((p) => !p.fullOnly);
  assert.equal(liteTabs.length, 11);
  assert(liteTabs.some((p) => p.flag === 'mieru'));
  assert(liteTabs.some((p) => p.flag === 'wireguard'));
  assert(!liteTabs.some((p) => p.flag === 'naive' || p.flag === 'tuic'));
});

// 2. Unified visibility engine across modal & account contexts
test('computeProtocolVisibility mirrors SS obfs modal vs account context parity', () => {
  const f = createEmptyNodeForm('shadowsocks');
  f.mode = '3';
  f.ss_obfs = 'http';
  const visModal = computeProtocolVisibility(f, { context: 'modal' });
  const visAccount = computeProtocolVisibility(f, { context: 'account' });
  assert.equal(visModal.ss_on, true);
  assert.equal(visModal.ss_obfs_allowed, false); // hidden in modal when mode=3
  assert.equal(visAccount.ss_obfs_allowed, true); // shown in Tab 0 account panel
  assert.equal(visAccount.ss_obfs_host_on, true);
});

test('computeProtocolVisibility handles VLESS REALITY, XHTTP, XDRIVE, and JSON modes', () => {
  const f = createEmptyNodeForm('xray');
  f.xray_network = 'tcp';
  f.xray_network_security = 'reality';
  let vis = computeProtocolVisibility(f, { context: 'modal' });
  assert.equal(vis.xray_on, true);
  assert.equal(vis.x_json_off, true);
  assert.equal(vis.x_real_on, true);
  assert.equal(vis.x_tls_on, false);
  assert.equal(vis.x_flow_on, true);

  f.xray_network = 'xhttp';
  f.xray_network_security = 'tls';
  vis = computeProtocolVisibility(f, { context: 'modal' });
  assert.equal(vis.x_xhttp_on, true);
  assert.equal(vis.x_flow_on, false);
  assert.equal(vis.x_tls_on, true);
  assert.equal(vis.x_host_on, true);
  assert.equal(vis.x_path_on, true);

  f.xray_network = 'xdrive';
  f.xray_network_security = 'tls';
  vis = computeProtocolVisibility(f, { context: 'modal' });
  assert.equal(vis.x_drive_on, true);

  f.xray_use_json = true;
  vis = computeProtocolVisibility(f, { context: 'modal' });
  assert.equal(vis.x_json_on, true);
  assert.equal(vis.x_json_off, false);
  assert.equal(vis.basic_server_on, false);
});

test('computeProtocolVisibility handles Trojan, Hy2, AnyTLS, Naïve, TUIC, SOCKS5, Chain', () => {
  const tj = createEmptyNodeForm('trojan');
  assert.equal(computeProtocolVisibility(tj).trojan_on, true);
  assert.equal(computeProtocolVisibility(tj).trojan_ai_off, true);
  tj.trojan_ai = '1';
  assert.equal(computeProtocolVisibility(tj).trojan_ai_off, false);

  const hy2 = createEmptyNodeForm('hysteria2');
  hy2.hy2_obfs = '1';
  hy2.hy2_ai = '1';
  const vHy2 = computeProtocolVisibility(hy2);
  assert.equal(vHy2.hy2_on, true);
  assert.equal(vHy2.hy2_obfs_on, true);
  assert.equal(vHy2.hy2_ai_off, false);

  assert.equal(computeProtocolVisibility(createEmptyNodeForm('anytls')).anytls_on, true);
  assert.equal(computeProtocolVisibility(createEmptyNodeForm('naive')).naive_on, true);
  assert.equal(computeProtocolVisibility(createEmptyNodeForm('tuic')).tuic_on, true);
  assert.equal(computeProtocolVisibility(createEmptyNodeForm('socks5')).socks5_on, true);
  assert.equal(computeProtocolVisibility(createEmptyNodeForm('chain')).chain_on, true);
});

// 3. A1 mode preservation & normalization
test('normalizeNodeForEditor preserves existing node mode (A1 rule) and decodes SOCKS5/XDRIVE', () => {
  const normalized = normalizeNodeForEditor({
    id: '12',
    name: 'My Mode 2 Node',
    type: '4',
    mode: '2',
    server: 'edge.example.com',
    port: '443',
    xray_uuid: '11111111-2222-3333-4444-555555555555',
    xray_network: 'ws',
    xray_network_security: 'tls',
  });
  assert.equal(normalized.mode, '2');
  assert.equal(normalized.flag, 'xray');
  assert.equal(normalized.xray_encryption, 'none');

  const rawSocks = buildSocks5XrayJson('10.0.0.2', '1080', 'alice', 'secret');
  assert.equal(rawSocks.ok, true);
  const sockForm = normalizeNodeForEditor({ id: '13', type: '4', mode: '7', xray_use_json: '1', xray_json: rawSocks.json });
  assert.equal(sockForm.flag, 'socks5');
  assert.equal(sockForm.socks_server, '10.0.0.2');
  assert.equal(sockForm.socks_port, '1080');
  assert.equal(sockForm.socks_user, 'alice');
  assert.equal(sockForm.socks_pass, 'secret');
});

// 4. Shunt support & validation guards
test('isProtocolShuntSupported enforces Naïve, SS tls obfs, and lite TUIC guards', () => {
  assert.equal(isProtocolShuntSupported('xray', '0', 'full'), true);
  assert.equal(isProtocolShuntSupported('naive', '0', 'full'), false);
  assert.equal(isProtocolShuntSupported('shadowsocks', 'tls', 'full'), false);
  assert.equal(isProtocolShuntSupported('shadowsocks', 'http', 'full'), true);
  assert.equal(isProtocolShuntSupported('tuic', '0', 'full'), true);
  assert.equal(isProtocolShuntSupported('tuic', '0', 'lite'), false);
});

test('validateNodeForm blocks invalid allowInsecure, retired transports, bad Hy2 ports, and invalid JSON', () => {
  // allowInsecure blocked
  const badTls = createEmptyNodeForm('xray');
  badTls.name = 'Insecure Node';
  badTls.server = 'a.example.com';
  badTls.port = '443';
  badTls.xray_uuid = '11111111-2222-3333-4444-555555555555';
  badTls.xray_network = 'ws';
  badTls.xray_network_security = 'tls';
  badTls.xray_network_security_ai = true;
  let res = validateNodeForm(badTls, { context: 'modal', forEnable: true });
  assert.equal(res.ok, false);
  assert.match(res.error, /allowInsecure/);

  // retired transport blocked
  const retired = createEmptyNodeForm('xray');
  retired.name = 'Old H2';
  retired.server = 'a.example.com';
  retired.port = '443';
  retired.xray_network = 'h2';
  res = validateNodeForm(retired, { context: 'modal' });
  assert.equal(res.ok, false);

  // Hy2 valid port hopping normalization
  const hy2 = createEmptyNodeForm('hysteria2');
  hy2.name = 'Hy2 Hop';
  hy2.hy2_server = 'hy2.example.com';
  hy2.hy2_port = '8443, 20000-20099';
  hy2.hy2_hop_interval = '30';
  hy2.hy2_pass = 'pass';
  res = validateNodeForm(hy2, { context: 'modal' });
  assert.equal(res.ok, true);
  assert.equal(res.normalizedHy2.port, '8443,20000-20099');

  // Hy2 invalid port rejected
  hy2.hy2_port = '99999';
  assert.equal(validateNodeForm(hy2, { context: 'modal' }).ok, false);

  // TUIC JSON validation
  const tuic = createEmptyNodeForm('tuic');
  tuic.name = 'TUIC Sample';
  tuic.tuic_json = buildSampleJson('tuic-v2');
  assert.equal(validateNodeForm(tuic, { context: 'modal' }).ok, true);
  tuic.tuic_json = '{bad json';
  assert.equal(validateNodeForm(tuic, { context: 'modal' }).ok, false);

  // Warnings engine surfaces allowInsecure notice live
  const warns = computeProtocolWarnings(badTls);
  assert(warns.some((w) => w.includes('allowInsecure')));
});

// 5. SOCKS5 / XDRIVE / Hy2 FinalMask helpers
test('SOCKS5 quick string, XDRIVE JSON round-trip, and Hy2 FinalMask base generator work', () => {
  const parsed = parseSocks5QuickString('192.168.1.2:1080:bob:p@ss');
  assert.equal(parsed.address, '192.168.1.2');
  assert.equal(parsed.port, '1080');
  assert.equal(parsed.user, 'bob');
  assert.equal(parsed.pass, 'p@ss');
  const raw = buildSocks5XrayJson(parsed.address, parsed.port, parsed.user, parsed.pass);
  assert.equal(raw.ok, true);
  const rawSocksDoc = JSON.parse(raw.json);
  assert.equal(rawSocksDoc.outbounds[0].settings.address, '192.168.1.2');
  assert.equal(rawSocksDoc.outbounds[0].settings.servers, undefined);
  const back = parseSocks5XrayJson(raw.json);
  assert.equal(back.isSimple, true);
  assert.equal(back.address, '192.168.1.2');
  assert.equal(back.port, '1080');
  assert.equal(back.user, 'bob');
  // Legacy nested servers[] SOCKS5 JSON remains readable
  const legacySocks = parseSocks5XrayJson(JSON.stringify({
    outbounds: [{ protocol: 'socks', settings: { servers: [{ address: '10.1.2.3', port: 1088, users: [{ user: 'u1', pass: 'p1' }] }] } }],
  }));
  assert.equal(legacySocks.isSimple, true);
  assert.equal(legacySocks.address, '10.1.2.3');
  assert.equal(legacySocks.user, 'u1');

  const xd = createEmptyNodeForm('xray');
  xd.name = 'Test-XDrive-S3';
  xd.xray_network = 'xdrive';
  xd.server = 'xdrive.example.com';
  xd.port = '443';
  xd.xray_uuid = '11111111-2222-3333-4444-555555555555';
  xd.xray_encryption = 'mlkem768x25519plus.native.0rtt.abc';
  xd.xdrive.service = 's3';
  xd.xdrive.endpoint = 'https://s3.example.com/my-bucket';
  xd.xdrive.secrets = ['AKIA123', 'SECRET456', ''];
  xd.xdrive.s3.region = 'auto';
  xd.xdrive.s3.prefix = 'xray-folder';
  const builtXd = buildXdriveXrayJson(xd);
  assert.equal(typeof builtXd, 'string');
  const builtXdDoc = JSON.parse(builtXd);
  assert.equal(builtXdDoc.outbounds[0].settings.address, 'xdrive.example.com');
  assert.equal(builtXdDoc.outbounds[0].settings.vnext, undefined);
  assert.equal(builtXdDoc.outbounds[0].mux, undefined);
  assert.equal(builtXdDoc.outbounds[0].settings.multiplex.maxInnerConns, 8);
  assert.equal(builtXdDoc.outbounds[0].settings.multiplex.xudpMaxInnerConns, 8);
  assert.equal(builtXdDoc.outbounds[0].streamSettings.xdriveSettings.endpoint, 'https://s3.example.com/my-bucket');
  assert.equal(builtXdDoc.outbounds[0].streamSettings.xdriveSettings.remoteFolder, undefined);
  assert.deepEqual(builtXdDoc.outbounds[0].streamSettings.xdriveSettings.s3, { region: 'auto', prefix: 'xray-folder' });
  assert.equal(validateNodeForm(xd).ok, true);
  const parsedXd = parseXdriveFromXrayJson(builtXd);
  assert.ok(parsedXd);
  assert.equal(parsedXd.server, 'xdrive.example.com');
  assert.equal(parsedXd.xdrive.service, 's3');
  assert.equal(parsedXd.xdrive.endpoint, 'https://s3.example.com/my-bucket');
  assert.equal(parsedXd.xdrive.s3.prefix, 'xray-folder');
  assert.equal(parsedXd.xdrive.muxConcurrency, '8');

  // Legacy v26.12.22 S3 JSON auto-upgrades into v26.12.31 endpoint + s3.prefix
  const legacyS3Parsed = parseXdriveFromXrayJson(JSON.stringify({
    outbounds: [{
      protocol: 'vless',
      settings: { address: 'storage.example.com', port: 443, id: '11111111-2222-3333-4444-555555555555', encryption: 'enc-key' },
      streamSettings: {
        network: 'xdrive',
        security: 'tls',
        xdriveSettings: {
          service: 's3',
          remoteFolder: 'fancyss',
          secrets: ['AK', 'SK'],
          s3: { endpoint: 'https://storage.example.com', region: 'us-east-1', bucket: 'my-bucket', pathStyle: false },
        },
      },
    }],
  }));
  assert.ok(legacyS3Parsed);
  assert.equal(legacyS3Parsed.xdrive.endpoint, 'https://my-bucket.storage.example.com');
  assert.equal(legacyS3Parsed.xdrive.s3.prefix, 'fancyss');

  // Xray v26.12.31 DB backend (PostgreSQL & Redis) round-trip + validation
  const xdDb = createEmptyNodeForm('xray');
  xdDb.name = 'Test-XDrive-PG';
  xdDb.xray_network = 'xdrive';
  xdDb.server = 'pg.example.org';
  xdDb.port = '5432';
  xdDb.xray_uuid = '11111111-2222-3333-4444-555555555555';
  xdDb.xray_encryption = 'mlkem768x25519plus.native.0rtt.abc';
  xdDb.xdrive.service = 'db';
  xdDb.xdrive.endpoint = 'postgres://pg.example.org/mydb/objects';
  xdDb.xdrive.secrets = ['dbuser', 'dbpass', ''];
  assert.equal(validateNodeForm(xdDb).ok, true);
  const builtDb = JSON.parse(buildXdriveXrayJson(xdDb));
  assert.equal(builtDb.outbounds[0].streamSettings.xdriveSettings.service, 'db');
  assert.equal(builtDb.outbounds[0].streamSettings.xdriveSettings.endpoint, 'postgres://pg.example.org/mydb/objects');
  assert.deepEqual(builtDb.outbounds[0].streamSettings.xdriveSettings.secrets, ['dbuser', 'dbpass']);

  const xdRedis = createEmptyNodeForm('xray');
  xdRedis.name = 'Test-XDrive-Redis';
  xdRedis.xray_network = 'xdrive';
  xdRedis.server = 'r.example.org';
  xdRedis.port = '6379';
  xdRedis.xray_uuid = '11111111-2222-3333-4444-555555555555';
  xdRedis.xray_encryption = 'mlkem768x25519plus.native.0rtt.abc';
  xdRedis.xdrive.service = 'db';
  xdRedis.xdrive.endpoint = 'redis://r.example.org/0';
  xdRedis.xdrive.db.prefix = 'link-a';
  xdRedis.xdrive.secrets = ['redispass', '', ''];
  assert.equal(validateNodeForm(xdRedis).ok, true);
  const builtRedis = JSON.parse(buildXdriveXrayJson(xdRedis));
  assert.deepEqual(builtRedis.outbounds[0].streamSettings.xdriveSettings.db, { prefix: 'link-a' });
  assert.deepEqual(builtRedis.outbounds[0].streamSettings.xdriveSettings.secrets, ['redispass']);

  // Legacy nested vnext + top-level mux XDRIVE JSON remains readable
  const legacyXd = parseXdriveFromXrayJson(JSON.stringify({
    outbounds: [{
      protocol: 'vless',
      settings: { vnext: [{ address: 'old.example.com', port: 443, users: [{ id: '11111111-2222-3333-4444-555555555555', encryption: 'enc-key' }] }] },
      streamSettings: { network: 'xdrive', security: 'tls', xdriveSettings: { service: 'local', remoteFolder: '/tmp/xd' } },
      mux: { enabled: true, concurrency: 16, xudpConcurrency: 32, xudpProxyUDP443: 'allow' },
    }],
  }));
  assert.ok(legacyXd);
  assert.equal(legacyXd.server, 'old.example.com');
  assert.equal(legacyXd.xdrive.endpoint, '/tmp/xd');
  assert.equal(legacyXd.xdrive.muxConcurrency, '16');
  assert.equal(legacyXd.xdrive.xudpConcurrency, '32');
  assert.equal(legacyXd.xdrive.xudpProxyUDP443, 'allow');

  const normPorts = normalizeHy2Ports('443, 20000-20010');
  assert.equal(normPorts.ok, true);
  const fm = buildHy2BaseFinalmask({ hy2_obfs: '1', hy2_obfs_pass: 'salam' });
  assert.equal(fm.udp[0].type, 'salamander');
});

// 6. All 9 Share URI parsers
test('parseShareUriToNodeForm parses all 9 supported URI formats accurately', () => {
  // SS SIP002 + obfs
  const ssCred = Buffer.from('aes-256-gcm:my-ss-pass').toString('base64');
  let r = parseShareUriToNodeForm(`ss://${ssCred}@ss.example.com:8388?plugin=obfs-local%3Bobfs%3Dhttp%3Bobfs-host%3Dbing.com#HK-SS`);
  assert.equal(r.ok, true);
  assert.equal(r.form.flag, 'shadowsocks');
  assert.equal(r.form.server, 'ss.example.com');
  assert.equal(r.form.port, '8388');
  assert.equal(r.form.method, 'aes-256-gcm');
  assert.equal(r.form.password, 'my-ss-pass');
  assert.equal(r.form.ss_obfs, 'http');
  assert.equal(r.form.ss_obfs_host, 'bing.com');
  assert.equal(r.form.name, 'HK-SS');

  // SSR
  const ssrPass = Buffer.from('ssr-pw').toString('base64url');
  const ssrRemark = Buffer.from('JP-SSR').toString('base64url');
  const ssrBody = Buffer.from(`ssr.example.com:443:auth_aes128_md5:aes-256-cfb:tls1.2_ticket_auth:${ssrPass}/?remarks=${ssrRemark}`).toString('base64url');
  r = parseShareUriToNodeForm(`ssr://${ssrBody}`);
  assert.equal(r.ok, true);
  assert.equal(r.form.flag, 'shadowsocksR');
  assert.equal(r.form.password, 'ssr-pw');
  assert.equal(r.form.name, 'JP-SSR');

  // VMess
  const vmessPayload = Buffer.from(JSON.stringify({
    ps: 'SG-VMess', add: 'vm.example.com', port: 443, id: '11111111-2222-3333-4444-555555555555',
    aid: 0, net: 'ws', path: '/vm', host: 'cdn.example.com', tls: 'tls', sni: 'vm.example.com',
  })).toString('base64');
  r = parseShareUriToNodeForm(`vmess://${vmessPayload}`);
  assert.equal(r.ok, true);
  assert.equal(r.form.flag, 'v2ray');
  assert.equal(r.form.v2ray_network, 'ws');
  assert.equal(r.form.v2ray_network_security, 'tls');

  // VLESS REALITY
  r = parseShareUriToNodeForm('vless://11111111-2222-3333-4444-555555555555@vless.example.com:443?type=tcp&security=reality&flow=xtls-rprx-vision&fp=chrome&sni=www.microsoft.com&pbk=PUBKEY123&sid=ab12#US-REALITY');
  assert.equal(r.ok, true);
  assert.equal(r.form.flag, 'xray');
  assert.equal(r.form.xray_network_security, 'reality');
  assert.equal(r.form.xray_flow, 'xtls-rprx-vision');
  assert.equal(r.form.xray_publickey, 'PUBKEY123');
  assert.equal(r.form.xray_shortid, 'ab12');

  // Trojan
  r = parseShareUriToNodeForm('trojan://tj-secret@tj.example.com:443?sni=tj.example.com&alpn=h2,http/1.1#TW-Trojan');
  assert.equal(r.ok, true);
  assert.equal(r.form.flag, 'trojan');
  assert.equal(r.form.trojan_uuid, 'tj-secret');
  assert.equal(r.form.trojan_alpn_h2, true);

  // Hysteria2
  r = parseShareUriToNodeForm('hy2://hy2-secret@hy2.example.com:8443?mport=20000-20099&sni=hy2.example.com&obfs=salamander&obfs-password=salpw#JP-Hy2');
  assert.equal(r.ok, true);
  assert.equal(r.form.flag, 'hysteria2');
  assert.equal(r.form.hy2_port, '20000-20099');
  assert.equal(r.form.hy2_obfs, '1');
  assert.equal(r.form.hy2_obfs_pass, 'salpw');

  // AnyTLS (including Shadowrocket peer + hpkp cert pin & validation)
  r = parseShareUriToNodeForm('anytls://at-secret@at.example.com:8443?peer=cdn.example.net&insecure=0&hpkp=33%3A28%3A5C%3A58%3A23%3A56%3A16%3A6C%3A64%3A58%3A39%3A21%3AF9%3ACF%3A98%3A17%3AB1%3A3F%3A3D%3A85%3A12%3A70%3ACB%3AE2%3A01%3AA9%3A42%3AED%3A83%3AAF%3A08%3A87#KR-AnyTLS');
  assert.equal(r.ok, true);
  assert.equal(r.form.flag, 'anytls');
  assert.equal(r.form.anytls_pass, 'at-secret');
  assert.equal(r.form.anytls_sni, 'cdn.example.net');
  assert.equal(r.form.anytls_pcs, '33:28:5C:58:23:56:16:6C:64:58:39:21:F9:CF:98:17:B1:3F:3D:85:12:70:CB:E2:01:A9:42:ED:83:AF:08:87');
  assert.equal(r.form.anytls_ai, false);
  assert.equal(validateNodeForm(r.form, { context: 'modal' }).ok, true);
  r.form.anytls_pcs = 'invalid-pin';
  assert.equal(validateNodeForm(r.form, { context: 'modal' }).ok, false);

  // TUIC
  r = parseShareUriToNodeForm('tuic://11111111-2222-3333-4444-555555555555:tuic-pw@tuic.example.com:443?sni=tuic.example.com#DE-TUIC');
  assert.equal(r.ok, true);
  assert.equal(r.form.flag, 'tuic');
  assert.ok(JSON.parse(r.form.tuic_json).server.includes('tuic.example.com:443'));

  // SOCKS5
  r = parseShareUriToNodeForm('socks5://alice:bob@10.10.0.5:1080#LAN-SOCKS');
  assert.equal(r.ok, true);
  assert.equal(r.form.flag, 'socks5');
  assert.equal(r.form.socks_server, '10.10.0.5');
  assert.equal(r.form.socks_user, 'alice');
});

// 7. Mock Bridge account & node editor round-trip
await testAsync('MockBridge supports full AccountSettings & NodeEditorModal lifecycle', async () => {
  const b = createMockBridge();
  const snap0 = b.nodesHost.getAccountSnapshot();
  assert.equal(snap0.selectedId, '1');
  assert.equal(snap0.node.xray_network, 'xhttp');
  assert.ok(snap0.chainCandidates.relays.length >= 5);

  const editData = b.nodesHost.getNodeEditorData('5');
  assert.equal(editData.node.xray_network_security, 'reality');
  assert.equal(editData.node.xray_flow, 'xtls-rprx-vision');

  // Add a new Hy2 node
  const addForm = createEmptyNodeForm('hysteria2');
  addForm.name = '单元测试 Hy2';
  addForm.hy2_server = 'unit.example.com';
  addForm.hy2_port = '8443';
  addForm.hy2_pass = 'unit-pass';
  const addRes = await b.nodesHost.saveNode({
    isEdit: false,
    flag: 'hysteria2',
    type: '8',
    form: addForm,
    normalizedHy2: { port: '8443', hopInterval: '' },
  });
  assert.equal(addRes.ok, true);
  assert.ok(addRes.nodeId);

  // Edit the newly added node
  addForm.name = '单元测试 Hy2 (已编辑)';
  const editRes = await b.nodesHost.saveNode({
    isEdit: true,
    nodeId: addRes.nodeId,
    flag: 'hysteria2',
    type: '8',
    form: addForm,
    normalizedHy2: { port: '8443', hopInterval: '' },
  });
  assert.equal(editRes.ok, true);
  assert.equal(b.nodesHost.getNodeEditorData(addRes.nodeId).node.name, '单元测试 Hy2 (已编辑)');

  // Account Settings switch node + mode + inline edit apply
  b.nodesHost.selectAccountNode(addRes.nodeId);
  b.nodesHost.selectAccountMode('2');
  const applyRes = await b.nodesHost.applyAccountForm({
    nodeId: addRes.nodeId,
    mode: '2',
    flag: 'hysteria2',
    type: '8',
    form: { ...addForm, hy2_sni: 'edited.example.com' },
    formDirty: true,
  });
  assert.equal(applyRes.ok, true);
  const snap1 = b.nodesHost.getAccountSnapshot();
  assert.equal(snap1.runningId, addRes.nodeId);
  assert.equal(snap1.savedMode, '2');
  assert.equal(snap1.node.hy2_sni, 'edited.example.com');
});

// 8. Static wiring & token invariants across Vue + ASP + host JS
test('Static wiring invariants across Vue SFCs, entries, tokens, ss-shunt-page.js, and ASP', () => {
  const entries = fs.readFileSync(path.join(websDir, 'src/entries/shunt-v2.js'), 'utf8');
  assert.match(entries, /export function mountAppShell/);
  assert.match(entries, /export function unmountAppShell/);

  const tokens = fs.readFileSync(path.join(websDir, 'src/styles/tokens.css'), 'utf8');
  assert.match(tokens, /#fss_app_v2/);

  const hostJs = fs.readFileSync(path.join(repoDir, 'fancyss/res/ss-shunt-page.js'), 'utf8');
  assert.match(hostJs, /mountAppShell/);
  assert.match(hostJs, /openNodeModal/);
  assert.match(hostJs, /currentTab = -1/);

  const asp = fs.readFileSync(path.join(repoDir, 'fancyss/webs/Module_shadowsocks.asp'), 'utf8');
  const appShell = fs.readFileSync(path.join(websDir, 'src/components/AppShell.vue'), 'utf8');
  const runtimeHost = fs.readFileSync(path.join(websDir, 'src/runtime/host.js'), 'utf8');
  assert.match(asp, /id="fss_app_v2"/);
  assert(!asp.includes('/res/layer/layer.js'), 'Module_shadowsocks.asp must not load layer.js');
  assert.match(appShell, /id="fss_account_v2"/);
  assert.match(appShell, /<GlobalOverlays/);
  assert.match(runtimeHost, /w\.fssGetAccountHostSnapshot\s*=/);
  assert.match(runtimeHost, /w\.fssApplyAccountFromVue\s*=/);
  assert.match(runtimeHost, /w\.fssGetNodeEditorData\s*=/);
  assert.match(runtimeHost, /w\.fssSaveNodeFromVue\s*=/);

  for (const sfc of ['NodeProtocolForm.vue', 'NodeEditorModal.vue', 'AccountSettingsApp.vue', 'QrCodeModal.vue']) {
    const src = fs.readFileSync(path.join(websDir, 'src/components', sfc), 'utf8');
    assert(!src.includes('--fss-brand-ink'), `${sfc} must not use undefined --fss-brand-ink token`);
  }
  assert.match(tokens, /--fss-qr-dark-bg/);
  const qrSrc = fs.readFileSync(path.join(websDir, 'src/components/QrCodeModal.vue'), 'utf8');
  assert.match(qrSrc, /useModalA11y\(\(\) => isOpen\.value,\s*modalRef,/);
  assert.match(hostJs, /openQrModal/);
  assert.match(hostJs, /getNodeQrData/);
  assert.match(runtimeHost, /w\.fssGetNodeQrData\s*=/);
});

// 9. QR encoder bit-exact matrix, UTF-8, M->L fallback & mockNodesHost.getNodeQrData
test('encodeQrMatrix produces valid QR matrices across protocols, UTF-8, and capacity fallback', () => {
  const vless = 'vless://11111111-2222-3333-4444-555555555555@edge.example.com:443?encryption=none&security=reality&sni=www.microsoft.com&fp=chrome#香港专线';
  const qr = encodeQrMatrix(vless, 'M');
  assert.equal(qr.level, 'M');
  assert.equal(qr.size, qr.version * 4 + 17);
  assert.equal(qr.modules.length, qr.size);
  assert.ok(qr.path.startsWith('M') && qr.path.endsWith('z'));
  // Verify 7x7 finder pattern at top-left, bottom-left, top-right
  for (const [r0, c0] of [[0, 0], [qr.size - 7, 0], [0, qr.size - 7]]) {
    for (let r = 0; r < 7; r++) {
      for (let c = 0; c < 7; c++) {
        const expected = r === 0 || r === 6 || c === 0 || c === 6 || (r >= 2 && r <= 4 && c >= 2 && c <= 4);
        assert.equal(qr.modules[r0 + r][c0 + c], expected);
      }
    }
  }
  // Long payload (>2331 bytes) auto-falls back from M to L cleanly
  const huge = encodeQrMatrix('vless://uuid@example.com:443?' + 'a'.repeat(2400), 'M');
  assert.equal(huge.level, 'L');
  assert.ok(huge.version >= 35 && huge.version <= 40);
  // Empty payload throws
  assert.throws(() => encodeQrMatrix(''), /Empty/);
});

test('mockNodesHost.getNodeQrData returns standard URI, missing error, and encodes cleanly', () => {
  const b = createMockBridge();
  const snap = b.nodesHost.getSnapshot();
  const firstId = snap.sections[0].nodes[0].id;
  const qrInfo = b.nodesHost.getNodeQrData(firstId);
  assert.equal(qrInfo.ok, true);
  assert.equal(qrInfo.kind, 'uri');
  assert.ok(qrInfo.uri.includes('://'));
  const encoded = encodeQrMatrix(qrInfo.uri, 'M');
  assert.ok(encoded.size >= 21 && encoded.path.length > 50);

  const missing = b.nodesHost.getNodeQrData('99999');
  assert.equal(missing.ok, false);
});

// 10. Curated Hints, Tailscale-style Modal / Width Tiers / Tabs / Highlighter, Anti-Autofill & Invariants
test('Hints catalog, Scheme D FssIcon, JsonCodeEditor, anti-autofill, chain options, drag-reorder and virtual 1..N invariants', () => {
  for (const key of ['mode', 'use_json', 'uuid', 'vmess_security', 'vless_encryption', 'vless_flow', 'network', 'path_host', 'finalmask', 'tls_sni_alpn', 'reality', 'allow_insecure', 'mux', 'hy2_ports', 'tuic_json', 'socks5_chain', 'chain_proxy', 'node_group_strategy', 'shunt_udp_quic', 'shunt_ports', 'status_check', 'dns_plan', 'dns_strategy', 'dns_block_resov', 'dns_custom_dnsmasq']) {
    const h = getHintContent(key);
    const norm = normalizeHintContent(h);
    assert.ok(norm && norm.title && HINT_SIZE_WIDTHS[norm.size], `Missing or invalid hint for ${key}`);
    assert.ok(norm.blocks.length > 0 || norm.tabs.length > 0, `Hint ${key} must have blocks or tabs`);
  }
  // Verify every single hint in catalog satisfies the structured schema
  for (const [k, raw] of Object.entries(HINTS)) {
    const norm = normalizeHintContent(raw);
    assert.ok(norm && norm.title && HINT_SIZE_WIDTHS[raw.size], `Hint ${k} must declare valid size tier (sm/md/lg/xl)`);
    assert.ok(norm.blocks.length > 0 || norm.tabs.every((t) => t.blocks.length > 0), `Hint ${k} must have non-empty content`);
  }
  assert.equal(getHintContent('nonexistent_key'), null);

  // Verify recovered 3.5.11 critical hints & inline/code tokenizers
  assert.ok(extractHintPlainText(getHintContent('dns_block_resov')).includes('Adobe'), 'dns_block_resov must warn Adobe users');
  assert.ok(extractHintPlainText(getHintContent('dns_plan')).includes('40 MB'), 'dns_plan must include SmartDNS RAM guidance');
  assert.ok(extractHintPlainText(getHintContent('shunt_udp_quic')).includes('HTTP/3'), 'shunt_udp_quic must explain QUIC HTTP/3 fallback');
  assert.ok(extractHintPlainText(getHintContent('status_check')).includes('ipconfig /flushdns'), 'status_check must include client DNS flush commands');
  assert.equal(getHintContent('status_check').tabs.length, 3, 'status_check should use 3 semantic tabs');

  const inlineToks = parseInlineTokens('使用 **AEAD** 配置 `allowInsecure` 见 [文档](https://example.com)');
  assert.deepEqual(inlineToks.map((t) => t.kind), ['text', 'strong', 'text', 'code', 'text', 'link']);
  // Disallow unsafe javascript: links
  assert.equal(parseInlineTokens('[xss](javascript:alert(1))').some((t) => t.kind === 'link'), false);
  const jsonLines = tokenizeCode('{"key": 42, "ok": true}', 'json');
  assert.ok(jsonLines[0].some((t) => t.cls === 'key') && jsonLines[0].some((t) => t.cls === 'num') && jsonLines[0].some((t) => t.cls === 'bool'));
  const confLines = tokenizeCode('address=/nas.home/192.168.50.10', 'conf');
  assert.ok(confLines[0].some((t) => t.cls === 'key') && confLines[0].some((t) => t.cls === 'num'));

  const npfSrc = fs.readFileSync(path.join(websDir, 'src/components/NodeProtocolForm.vue'), 'utf8');
  assert(!/type="password"|:type="[^"]*password/.test(npfSrc), 'NodeProtocolForm must not use native type=password (defeats 1Password/LastPass injection)');
  assert.match(npfSrc, /fss-secret-masked/);
  assert.match(npfSrc, /data-1p-ignore/);
  assert.match(npfSrc, /<JsonCodeEditor/);
  assert.match(npfSrc, /formatChainOptionLabel/);
  assert.match(npfSrc, /relayOptionGroups/);
  assert.match(npfSrc, /landingOptionGroups/);

  const nodesSrc = fs.readFileSync(path.join(websDir, 'src/components/NodesApp.vue'), 'utf8');
  assert.match(nodesSrc, /move:\s*\(\{\s*from,\s*to\s*\}\)\s*=>\s*moveNodeInSection/);
  assert.match(nodesSrc, /touchMode:\s*'longpress'/);
  assert(!nodesSrc.includes('data-fss-touch-drag'), 'Node cards must use long-press touch drag rather than touch-action:none data-fss-touch-drag');
  assert(nodesSrc.includes('data-fss-touch-longpress'), 'Node cards must mark long-press touch targets');
  const reorderSrc = fs.readFileSync(path.join(websDir, 'src/shunt/reorder.js'), 'utf8');
  assert(reorderSrc.includes('function touchPress(') && reorderSrc.includes("opt.touchMode !== 'longpress'"), 'vReorder must support long-press touch drag mode');
  assert(!nodesSrc.includes('fss-nc-grip'), 'Card drag grip icon must be removed');
  assert(!nodesSrc.includes('整组建组'), 'Section header 整组建组 button must be removed');
  assert.match(nodesSrc, /更新订阅/);
  assert.match(nodesSrc, /测试延迟/);
  assert.match(nodesSrc, /CARD_VIEW_TARGET_ROWS\s*=\s*9/);
  assert.match(nodesSrc, /TABLE_VIEW_TARGET_ROWS\s*=\s*16/);

  const iconSrc = fs.readFileSync(path.join(websDir, 'src/components/FssIcon.vue'), 'utf8');
  assert.match(iconSrc, /CYBER_PATHS/);
  assert.match(iconSrc, /DUOTONE_PATHS/);

  const hintModalSrc = fs.readFileSync(path.join(websDir, 'src/components/HintModal.vue'), 'utf8');
  assert.match(hintModalSrc, /findPluginBodyRect/);

  const runtimeHostSrc = fs.readFileSync(path.join(websDir, 'src/runtime/host.js'), 'utf8');
  assert.match(runtimeHostSrc, /w\.fssSyncSubscribeSection\s*=/);
  assert.match(runtimeHostSrc, /profileId:\s*String\(sec\.profileId/);

  // Virtual continuous 1..N sequence stays contiguous even after deletions create sparse DBus IDs
  const b = createMockBridge();
  const st = useShuntStore(b, false);
  st.syncNodesHost();
  const initIds = b.nodesHost.getSnapshot().sections.flatMap((s) => s.nodes.map((n) => n.id));
  assert.ok(initIds.length >= 4);
  const delTarget = initIds[1];
  assert.equal(b.nodesHost.deleteNode(delTarget), true);
  st.syncNodesHost();
  const afterIds = b.nodesHost.getSnapshot().sections.flatMap((s) => s.nodes.map((n) => n.id));
  assert.equal(afterIds.length, initIds.length - 1);
  // Every remaining node has strictly contiguous 1..N virtual sequence regardless of ID gap
  afterIds.forEach((id, i) => {
    assert.equal(st.nodeDisplayIndexMap.value.get(id), i + 1);
  });

  // Drag reorder updates virtual sequence continuously 1..N
  const swapped = [...afterIds];
  [swapped[0], swapped[1]] = [swapped[1], swapped[0]];
  b.nodesHost.saveOrder(swapped);
  st.syncNodesHost();
  const reorderedIds = b.nodesHost.getSnapshot().sections.flatMap((s) => s.nodes.map((n) => n.id));
  reorderedIds.forEach((id, i) => {
    assert.equal(st.nodeDisplayIndexMap.value.get(id), i + 1);
  });
});

// 11. AccountSettingsApp Virtual Node banner, committedMainTarget & blocked-plan quota surfacing
await (async () => {
  const accSrc = fs.readFileSync(path.join(websDir, 'src/components/AccountSettingsApp.vue'), 'utf8');
  assert.match(accSrc, /v-if="statusBanner" class="fss-banner"/);
  assert.match(accSrc, /committedMainTarget/);
  assert.match(accSrc, /restoreMainTarget/);

  const b = createMockBridge();
  const origPlan = b.planChanges.bind(b);
  let blockNext = true;
  b.planChanges = async (req) => {
    const plan = await origPlan(req);
    if (blockNext) {
      return {
        ...plan,
        ok: false,
        status: 'blocked',
        planId: null,
        appliedRev: null,
        canSaveDraft: false,
        errors: [{
          code: 'quota_exceeded',
          field: 'maxSidecars',
          used: 17,
          limit: 16,
          message: '超过有效资源上限，计划保留全部需求，不能裁剪后应用。',
        }],
      };
    }
    return plan;
  };
  const st = useShuntStore(b, false);
  const detach = st.attach();
  await detach.ready;

  const prevMain = st.profiles.value.main_target || null;
  st.profiles.value.main_target = { kind: 'group', group_id: 'grp_hk_auto', label_snapshot: '🇭🇰 港台自动优选' };
  const okBlocked = await st.commitProfilesImmediate();
  assert.equal(okBlocked, false);
  assert.ok(st.statusBanner.value && st.statusBanner.value.tone === 'error');
  assert.match(st.statusBanner.value.text, /旁路协议节点数.*超限（已用 17 \/ 上限 16）/);
  assert.doesNotMatch(st.statusBanner.value.text, /未收到有效的执行计划/);

  // restore & succeed when unblocked
  if (prevMain) st.profiles.value.main_target = prevMain;
  else delete st.profiles.value.main_target;
  blockNext = false;
  st.profiles.value.main_target = { kind: 'group', group_id: 'grp_hk_auto', label_snapshot: '🇭🇰 港台自动优选' };
  const okApplied = await st.commitProfilesImmediate();
  assert.equal(okApplied, true);
  assert.equal(st.runningProfiles.value.main_target?.group_id, 'grp_hk_auto');
  detach();
  passed++;
})();

// 12. Mieru protocol full-stack schema, validation, URI parse/build & hints
test('Mieru schema, validator, mierus:// + mieru:// protobuf URI, share-link round-trip and hints', () => {
  const mf = createEmptyNodeForm('mieru', { pkgType: 'lite' });
  assert.equal(mf.type, '11');
  assert.equal(mf.mode, '7');
  assert.equal(mf.mieru_transport, 'TCP');
  assert.equal(mf.mieru_mux, 'MULTIPLEXING_LOW');
  assert.equal(mf.mieru_handshake, 'HANDSHAKE_STANDARD');
  assert.equal(computeProtocolVisibility(mf).mieru_on, true);
  assert.equal(isProtocolShuntSupported('mieru', '0', 'lite'), true);
  assert.equal(isProtocolShuntSupported('mieru', '0', 'full'), true);

  // Validation
  mf.name = 'LA Mieru UDP';
  mf.mieru_server = '23.106.155.137';
  mf.mieru_port = '28810-28820';
  mf.mieru_transport = 'UDP';
  mf.mieru_user = 'alice';
  mf.mieru_pass = 's3cr3t!';
  mf.mieru_mtu = '1350';
  let v = validateNodeForm(mf, { context: 'modal', pkgType: 'lite' });
  assert.equal(v.ok, true);
  assert.equal(v.normalizedMieru.port, '28810-28820');
  assert.equal(v.normalizedMieru.mtu, '1350');

  assert.equal(normalizeMieruPortOrRange('20200-20200').port, '20200');
  assert.equal(normalizeMieruPortOrRange('20210-20200').ok, false);
  assert.equal(normalizeMieruPortOrRange('70000').ok, false);

  mf.mieru_mtu = '1200';
  assert.equal(validateNodeForm(mf, { context: 'modal' }).ok, false);
  mf.mieru_mtu = '1350';
  mf.mieru_user = 'x'.repeat(65);
  assert.equal(validateNodeForm(mf, { context: 'modal' }).ok, false);
  mf.mieru_user = 'alice';

  // Official mierus:// round-trip
  const shareUri = build_mieru_standard_link(mf);
  assert.equal(typeof shareUri, 'string');
  assert.match(shareUri, /^mierus:\/\/alice:s3cr3t!@23\.106\.155\.137\?/);
  const parsed = parseShareUriToNodeForm(shareUri, { pkgType: 'lite' });
  assert.equal(parsed.ok, true);
  assert.equal(parsed.form.flag, 'mieru');
  assert.equal(parsed.form.name, 'LA Mieru UDP');
  assert.equal(parsed.form.mieru_server, '23.106.155.137');
  assert.equal(parsed.form.mieru_port, '28810-28820');
  assert.equal(parsed.form.mieru_transport, 'UDP');
  assert.equal(parsed.form.mieru_user, 'alice');
  assert.equal(parsed.form.mieru_pass, 's3cr3t!');
  assert.equal(parsed.form.mieru_mtu, '1350');

  // Official mieru://<base64-protobuf> ClientConfig parse
  // ClientConfig{ profiles: [ClientProfile{ profileName:"pb-node", user:{name:"u1",password:"p1"},
  //   servers:[{domainName:"m.example.com", portBindings:[{port:28801, protocol:1}]}],
  //   multiplexing:{level:3}, handshakeMode:2 }], activeProfile:"pb-node" }
  const pbStr = (fnum, str) => {
    const b = Buffer.from(str, 'utf8');
    return Buffer.concat([Buffer.from([(fnum << 3) | 2, b.length]), b]);
  };
  const pbMsg = (fnum, buf) => Buffer.concat([Buffer.from([(fnum << 3) | 2, buf.length]), buf]);
  const pbVar = (fnum, n) => {
    const out = [(fnum << 3) | 0];
    let v = n;
    while (v >= 0x80) { out.push((v & 0x7f) | 0x80); v >>= 7; }
    out.push(v);
    return Buffer.from(out);
  };
  const binding = Buffer.concat([pbVar(1, 28801), pbVar(2, 1)]);
  const srv = Buffer.concat([pbStr(2, 'm.example.com'), pbMsg(3, binding)]);
  const usr = Buffer.concat([pbStr(1, 'u1'), pbStr(2, 'p1')]);
  const muxMsg = pbVar(1, 3); // MIDDLE
  const prof = Buffer.concat([pbStr(1, 'pb-node'), pbMsg(2, usr), pbMsg(3, srv), pbMsg(5, muxMsg), pbVar(6, 2)]);
  const cfg = Buffer.concat([pbMsg(1, prof), pbStr(2, 'pb-node')]);
  const pbUri = `mieru://${cfg.toString('base64url')}`;
  const parsedPb = parseShareUriToNodeForm(pbUri);
  assert.equal(parsedPb.ok, true);
  assert.equal(parsedPb.form.name, 'pb-node');
  assert.equal(parsedPb.form.mieru_server, 'm.example.com');
  assert.equal(parsedPb.form.mieru_port, '28801');
  assert.equal(parsedPb.form.mieru_transport, 'TCP');
  assert.equal(parsedPb.form.mieru_user, 'u1');
  assert.equal(parsedPb.form.mieru_pass, 'p1');
  assert.equal(parsedPb.form.mieru_mux, 'MULTIPLEXING_MIDDLE');
  assert.equal(parsedPb.form.mieru_handshake, 'HANDSHAKE_NO_WAIT');

  // Runtime node helpers
  assert.equal(is_node_raw_secret_field('mieru_pass'), true);
  assert.equal(get_node_display_type_label({ type: '11' }), 'Mieru');
  assert.equal(get_node_card_protocol_class({ type: '11' }), 'proto-mieru');
  const pruned = prune_schema2_node_payload({
    type: '11', name: 'M1', mieru_server: '1.2.3.4', mieru_port: '28801',
    mieru_user: 'u', mieru_pass: 'p', hy2_server: 'should-drop',
  });
  assert.equal(pruned.mieru_transport, 'TCP');
  assert.equal(pruned.mieru_mux, 'MULTIPLEXING_LOW');
  assert.equal(pruned.mieru_handshake, 'HANDSHAKE_STANDARD');
  assert.equal(pruned.hy2_server, undefined);

  // Hints
  for (const key of ['mieru_ports', 'mieru_transport', 'mieru_mux', 'mieru_handshake', 'mieru_mtu', 'mieru_tp']) {
    assert.ok(HINTS[key] && getHintContent(key), `Missing Mieru hint: ${key}`);
  }
});

// 13. WireGuard protocol full-stack schema, .conf / URI parse, Xray JSON & header check
test('WireGuard schema, validator, reserved/conf/URI parsing, share-link round-trip, hints and AppShell header', () => {
  assert.ok(PROTOCOL_TABS.some((t) => t.flag === 'wireguard' && t.type === '4' && !t.fullOnly));
  assert.equal(protocolFlagToType('wireguard'), '4');
  assert.equal(typeToProtocolFlag('4', { xray_prot: 'wireguard' }), 'wireguard');

  const wf = createEmptyNodeForm('wireguard');
  assert.equal(wf.flag, 'wireguard');
  assert.equal(wf.type, '4');
  assert.equal(wf.xray_prot, 'wireguard');
  assert.equal(wf.wg_port, '51820');
  assert.equal(wf.wg_address, '10.0.0.2/32');

  const vis = computeProtocolVisibility(wf, { context: 'modal' });
  assert.equal(vis.wireguard_on, true);
  assert.equal(vis.wireguard_form_on, true);
  assert.equal(vis.xray_json_toggle_on, true);
  assert.equal(vis.x_json_on, false);

  // Reserved formats: CSV, bracketed array, Base64 (CAoM -> [8, 10, 12])
  assert.deepEqual(parseWireGuardReserved('12, 34, 56').bytes, [12, 34, 56]);
  assert.deepEqual(parseWireGuardReserved('[1, 2, 3]').bytes, [1, 2, 3]);
  assert.deepEqual(parseWireGuardReserved('CAoM').bytes, [8, 10, 12]);
  assert.equal(parseWireGuardReserved('1,2').ok, false);

  // Form validation & JSON build + parse round-trip
  wf.name = 'LA WireGuard';
  wf.wg_server = '23.106.155.137';
  wf.wg_port = '51820';
  wf.wg_secret_key = 'c2VjcmV0a2V5MTIzNDU2Nzg5MDEyMzQ1Njc4OTAxMjM=';
  wf.wg_public_key = 'cHVibGlja2V5MTIzNDU2Nzg5MDEyMzQ1Njc4OTAxMjM=';
  wf.wg_address = '10.66.66.2/32';
  wf.wg_reserved = 'CAoM';
  wf.wg_mtu = '1280';
  wf.wg_keepalive = '25';
  wf.wg_remote_dns = '1.1.1.1, 1.0.0.1';
  const v = validateNodeForm(wf, { context: 'modal' });
  assert.equal(v.ok, true);
  assert.equal(v.wireguardServer, '23.106.155.137');
  assert.equal(v.wireguardPort, '51820');
  const doc = JSON.parse(v.wireguardJson);
  assert.equal(doc.outbounds[0].protocol, 'wireguard');
  assert.equal(doc.outbounds[0].settings.noKernelTun, true);
  assert.deepEqual(doc.outbounds[0].settings.reserved, [8, 10, 12]);
  assert.equal(doc.outbounds[0].settings.peers[0].endpoint, '23.106.155.137:51820');

  const back = parseWireGuardXrayJson(v.wireguardJson);
  assert.equal(back.isSimple, true);
  assert.equal(back.server, '23.106.155.137');
  assert.equal(back.reserved, '8,10,12');
  assert.equal(back.keepalive, '25');

  // normalizeNodeForEditor hydrates saved WireGuard JSON back to wireguard tab
  const hydrated = normalizeNodeForEditor({
    id: '55',
    type: '4',
    mode: '2',
    name: 'LA WireGuard',
    xray_prot: 'wireguard',
    xray_use_json: '1',
    xray_json: v.wireguardJson,
  });
  assert.equal(hydrated.flag, 'wireguard');
  assert.equal(hydrated.xray_use_json, false);
  assert.equal(hydrated.wg_server, '23.106.155.137');
  assert.equal(hydrated.wg_reserved, '8,10,12');
  assert.equal(hydrated.mode, '2');

  // Official .conf parsing
  const conf = [
    '# Name: Office WG',
    '[Interface]',
    'PrivateKey = priv_key_demo',
    'Address = 10.77.0.2/32',
    'DNS = 10.77.0.1',
    'MTU = 1380',
    '[Peer]',
    'PublicKey = pub_key_demo',
    'PresharedKey = psk_demo',
    'Endpoint = 23.106.155.137:51820',
    'AllowedIPs = 0.0.0.0/0, ::/0',
    'PersistentKeepalive = 20',
  ].join('\n');
  const parsedConf = parseShareUriToNodeForm(conf);
  assert.equal(parsedConf.ok, true);
  assert.equal(parsedConf.form.flag, 'wireguard');
  assert.equal(parsedConf.form.name, 'Office WG');
  assert.equal(parsedConf.form.wg_mtu, '1380');
  assert.equal(parsedConf.form.wg_keepalive, '20');
  assert.equal(parsedConf.form.wg_remote_dns, '10.77.0.1');

  // Share-link export & re-import round-trip
  const wgNodeConf = {
    type: '4',
    name: 'LA WireGuard',
    xray_prot: 'wireguard',
    xray_use_json: '1',
    xray_json: Buffer.from(v.wireguardJson, 'utf8').toString('base64'),
  };
  assert.equal(is_wireguard_node_conf(wgNodeConf), true);
  assert.equal(get_node_display_type_label(wgNodeConf), 'WireGuard');
  assert.equal(get_node_card_protocol_class(wgNodeConf), 'proto-wireguard');
  const uri = build_xray_standard_link(wgNodeConf);
  assert.match(uri, /^wireguard:\/\//);
  const reparsed = parseShareUriToNodeForm(uri);
  assert.equal(reparsed.ok, true);
  assert.equal(reparsed.form.flag, 'wireguard');
  assert.equal(reparsed.form.wg_server, '23.106.155.137');
  assert.equal(reparsed.form.wg_port, '51820');
  assert.equal(reparsed.form.wg_reserved, '8,10,12');

  // Hints & AppShell header
  for (const key of ['wg_overview', 'wg_address', 'wg_reserved', 'wg_remote_dns', 'wg_finalmask']) {
    assert.ok(HINTS[key] && getHintContent(key), `Missing WireGuard hint: ${key}`);
  }
  const appShellSrc = fs.readFileSync(path.join(websDir, 'src/components/AppShell.vue'), 'utf8');
  assert.ok(appShellSrc.includes("name: 'WireGuard'"), 'AppShell header must include WireGuard');
  assert.ok(!appShellSrc.includes('class="fss-promo-ind"'), 'AppShell header must remove 1/3 2/3 ad scroll progress badge');
  assert.ok(buildSampleJson('wireguard').includes('"protocol": "wireguard"'));
});

console.log(`node-editor-account.test.mjs: ${passed} tests passed!`);
