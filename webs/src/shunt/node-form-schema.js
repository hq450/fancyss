// Unified single-source-of-truth schema, reactive visibility engine, validator,
// XDRIVE / SOCKS5 / Hy2 FinalMask JSON helpers, and single-link URI parser shared
// by AccountSettingsApp (Tab 0 帐号设置) and NodeEditorModal (添加/编辑节点弹窗).

import { sanitizeSingleLineText, truncateSingleLineText } from './schema.js';

function formatImportedNodeName(raw, fallback = '') {
  const primary = sanitizeSingleLineText(raw ?? '').trim();
  return truncateSingleLineText(primary || fallback, 64).trim();
}

export const PROTOCOL_TABS = [
  { flag: 'shadowsocks', type: '0', label: 'SS', fullLabel: 'Shadowsocks', fullOnly: false },
  { flag: 'shadowsocksR', type: '1', label: 'SSR', fullLabel: 'ShadowsocksR', fullOnly: false },
  { flag: 'v2ray', type: '3', label: 'VMess', fullLabel: 'V2Ray (VMess)', fullOnly: false },
  { flag: 'xray', type: '4', label: 'VLESS', fullLabel: 'Xray (VLESS / JSON)', fullOnly: false },
  { flag: 'trojan', type: '5', label: 'Trojan', fullLabel: 'Trojan', fullOnly: false },
  { flag: 'naive', type: '6', label: 'Naïve', fullLabel: 'NaïveProxy', fullOnly: true },
  { flag: 'tuic', type: '7', label: 'TUIC', fullLabel: 'TUIC', fullOnly: true },
  { flag: 'hysteria2', type: '8', label: 'Hysteria2', fullLabel: 'Hysteria2', fullOnly: false },
  { flag: 'anytls', type: '9', label: 'AnyTLS', fullLabel: 'AnyTLS', fullOnly: false },
  { flag: 'mieru', type: '11', label: 'Mieru', fullLabel: 'Mieru', fullOnly: false },
  { flag: 'wireguard', type: '4', label: 'WireGuard', fullLabel: 'WireGuard', fullOnly: false },
  { flag: 'socks5', type: '4', label: 'SOCKS5', fullLabel: 'SOCKS5', fullOnly: false },
  { flag: 'chain', type: '10', label: '链式', fullLabel: '链式代理', fullOnly: false },
];

export const MAIN_MODE_OPTIONS = [
  { value: '1', label: 'gfw黑名单模式' },
  { value: '2', label: '大陆白名单模式' },
  { value: '3', label: '游戏模式' },
  { value: '5', label: '全局代理模式' },
  { value: '7', label: 'xray分流模式' },
];

export const SS_METHODS = [
  'none', 'rc4', 'rc4-md5', 'rc4-md5-6',
  'aes-128-gcm', 'aes-192-gcm', 'aes-256-gcm',
  'aes-128-cfb', 'aes-192-cfb', 'aes-256-cfb',
  'aes-128-ctr', 'aes-192-ctr', 'aes-256-ctr',
  'camellia-128-cfb', 'camellia-192-cfb', 'camellia-256-cfb',
  'bf-cfb', 'cast5-cfb', 'idea-cfb', 'rc2-cfb', 'seed-cfb',
  'salsa20', 'chacha20', 'chacha20-ietf',
  'chacha20-ietf-poly1305', 'xchacha20-ietf-poly1305', 'plain',
  '2022-blake3-aes-128-gcm', '2022-blake3-aes-256-gcm', '2022-blake3-chacha20-poly1305',
];

export const SS_OBFS_OPTIONS = [
  { value: '0', label: '关闭' },
  { value: 'tls', label: 'tls' },
  { value: 'http', label: 'http' },
];

export const SSR_PROTOCOLS = [
  'origin', 'verify_simple', 'verify_sha1', 'auth_sha1', 'auth_sha1_v2', 'auth_sha1_v4',
  'auth_aes128_md5', 'auth_aes128_sha1',
  'auth_chain_a', 'auth_chain_b', 'auth_chain_c', 'auth_chain_d', 'auth_chain_e', 'auth_chain_f',
];

export const SSR_OBFS = ['plain', 'http_simple', 'http_post', 'tls1.2_ticket_auth'];

export const V2RAY_SECURITY_OPTIONS = [
  { value: 'auto', label: '自动 [auto]' },
  { value: 'none', label: '不加密 [none]' },
  { value: 'aes-128-cfb', label: 'aes-128-cfb' },
  { value: 'aes-128-gcm', label: 'aes-128-gcm' },
  { value: 'chacha20-poly1305', label: 'chacha20-poly1305' },
  { value: 'zero', label: 'zero' },
];

export const V2RAY_NETWORK_OPTIONS = [
  { value: 'tcp', label: 'raw (tcp)' },
  { value: 'kcp', label: 'kcp' },
  { value: 'ws', label: 'ws' },
  { value: 'grpc', label: 'grpc' },
  { value: 'httpupgrade', label: 'httpupgrade' },
];

export const XRAY_NETWORK_OPTIONS = [
  { value: 'tcp', label: 'raw (tcp)' },
  { value: 'kcp', label: 'kcp' },
  { value: 'ws', label: 'ws' },
  { value: 'grpc', label: 'grpc' },
  { value: 'httpupgrade', label: 'httpupgrade' },
  { value: 'xhttp', label: 'xhttp' },
  { value: 'xdrive', label: 'xdrive' },
];

export const HEAD_TCP_OPTIONS = [
  { value: 'none', label: '不伪装' },
  { value: 'http', label: '伪装 http' },
];

export const HEAD_KCP_OPTIONS = [
  { value: 'none', label: '不伪装' },
  { value: 'srtp', label: '伪装视频通话 (srtp)' },
  { value: 'utp', label: '伪装 BT 下载 (uTP)' },
  { value: 'wechat-video', label: '伪装微信视频通话' },
  { value: 'dtls', label: 'dtls' },
  { value: 'wireguard', label: 'wireguard' },
];

export const GRPC_MODE_OPTIONS = ['gun', 'multi'];
export const XHTTP_MODE_OPTIONS = ['auto', 'packet-up', 'stream-up', 'stream-one'];

export const XRAY_FLOW_OPTIONS = [
  { value: '', label: 'none' },
  { value: 'xtls-rprx-vision', label: 'xtls-rprx-vision' },
  { value: 'xtls-rprx-vision-udp443', label: 'xtls-rprx-vision-udp443' },
];

export const V2RAY_TLS_OPTIONS = [
  { value: 'none', label: '关闭' },
  { value: 'tls', label: 'tls' },
];

export const XRAY_TLS_OPTIONS = [
  { value: 'none', label: '关闭' },
  { value: 'tls', label: 'tls' },
  { value: 'reality', label: 'reality' },
];

export const FINGERPRINT_OPTIONS = [
  { value: '', label: '默认（留空）' },
  { value: 'chrome', label: 'chrome' },
  { value: 'firefox', label: 'firefox' },
  { value: 'safari', label: 'safari' },
  { value: 'ios', label: 'ios' },
  { value: 'android', label: 'android' },
  { value: 'edge', label: 'edge' },
  { value: '360', label: '360' },
  { value: 'qq', label: 'qq' },
  { value: 'random', label: 'random' },
  { value: 'randomized', label: 'randomized' },
];

export const NAIVE_PROT_OPTIONS = ['https', 'quic'];

export const HY2_OBFS_OPTIONS = [
  { value: '0', label: '停用' },
  { value: '1', label: 'salamander' },
];

export const HY2_CONGESTION_OPTIONS = ['reno', 'bbr', 'brutal', 'force-brutal'];

export const MIERU_TRANSPORT_OPTIONS = [
  { value: 'TCP', label: 'TCP' },
  { value: 'UDP', label: 'UDP' },
];

export const MIERU_MUX_OPTIONS = [
  { value: 'MULTIPLEXING_OFF', label: '关闭 (OFF)' },
  { value: 'MULTIPLEXING_LOW', label: '低 (LOW · 默认)' },
  { value: 'MULTIPLEXING_MIDDLE', label: '中 (MIDDLE)' },
  { value: 'MULTIPLEXING_HIGH', label: '高 (HIGH)' },
];

export const MIERU_HANDSHAKE_OPTIONS = [
  { value: 'HANDSHAKE_STANDARD', label: '标准握手 (STANDARD · 默认)' },
  { value: 'HANDSHAKE_NO_WAIT', label: '0-RTT 免等待 (NO_WAIT)' },
];

export const XDRIVE_SERVICE_OPTIONS = [
  { value: 's3', label: 'S3 / R2 / OSS / MinIO' },
  { value: 'db', label: '数据库 (PostgreSQL / MySQL / Redis)' },
  { value: 'google-drive', label: 'Google Drive' },
  { value: 'template', label: 'HTTP 自定义模板' },
  { value: 'local', label: '本地目录 (local)' },
];

export const ALLOW_INSECURE_NOTICE =
  '开启了已移除的允许不安全 / 跳过证书验证 (allowInsecure)。Xray-core 新版本已于 2026-06-01 彻底移除该不安全参数（此为 Xray-core 上游安全策略，并非 fancyss 插件故障）；请取消勾选“允许不安全 / 跳过证书验证”，升级服务端使用正规证书，或改用 pinnedPeerCertSha256 / verifyPeerCertByName。';

export const XDRIVE_SECURITY_HINT = 'XDRIVE 的传输安全请选择 TLS 或关闭。';

export const NODE_EMPTY_DEFAULTS = {
  '0': { mode: '7', ss_obfs: '0' },
  '1': { mode: '7', rss_protocol: 'origin', rss_obfs: 'plain' },
  '3': {
    mode: '7', v2ray_alterid: '0', v2ray_security: 'auto', v2ray_network: 'tcp',
    v2ray_headtype_tcp: 'none', v2ray_headtype_kcp: 'none', v2ray_headtype_quic: 'none',
    v2ray_grpc_mode: 'multi', v2ray_network_security: 'none',
  },
  '4': {
    mode: '7', xray_alterid: '0', xray_encryption: 'none', xray_network: 'tcp',
    xray_headtype_tcp: 'none', xray_headtype_kcp: 'none', xray_headtype_quic: 'none',
    xray_grpc_mode: 'gun', xray_xhttp_mode: 'auto', xray_network_security: 'none',
  },
  '5': { mode: '7' },
  '6': { mode: '2', naive_prot: 'https' },
  '7': { mode: '7' },
  '8': { mode: '7', hy2_obfs: '0' },
  '9': { mode: '7', anytls_ai: '0' },
  '10': { mode: '7' },
  '11': { mode: '7', mieru_transport: 'TCP', mieru_mux: 'MULTIPLEXING_LOW', mieru_handshake: 'HANDSHAKE_STANDARD' },
};

export function typeToProtocolFlag(type, extra = {}) {
  const t = String(type ?? '0');
  if (t === '0') return 'shadowsocks';
  if (t === '1') return 'shadowsocksR';
  if (t === '3') return 'v2ray';
  if (t === '4') {
    if (extra.isWireGuard || String(extra.xray_prot || '').toLowerCase() === 'wireguard') return 'wireguard';
    if (extra.isSocks5 || String(extra.xray_prot || '').toLowerCase() === 'socks') return 'socks5';
    return 'xray';
  }
  if (t === '5') return 'trojan';
  if (t === '6') return 'naive';
  if (t === '7') return 'tuic';
  if (t === '8') return 'hysteria2';
  if (t === '9') return 'anytls';
  if (t === '10') return 'chain';
  if (t === '11') return 'mieru';
  return 'shadowsocks';
}

export function protocolFlagToType(flag) {
  const hit = PROTOCOL_TABS.find((t) => t.flag === flag);
  return hit ? hit.type : '0';
}

export function createEmptyXdriveState() {
  return {
    service: 's3',
    endpoint: '',
    remoteFolder: '',
    secrets: ['', '', ''],
    s3: { prefix: 'fancyss', region: 'us-east-1' },
    db: { prefix: '' },
    template: {
      putUrl: '', putMethod: 'PUT',
      getUrl: '', getMethod: 'GET',
      deleteUrl: '', deleteMethod: 'DELETE',
      listUrl: '', listMethod: 'GET',
      namesRegex: '', flatten: 'default',
      authType: 'none', authHeader: '', tokenUrl: '',
    },
    muxEnabled: true,
    muxConcurrency: '8',
    xudpConcurrency: '8',
    xudpProxyUDP443: 'reject',
  };
}

export function createEmptyNodeForm(flag = 'shadowsocks', opts = {}) {
  const pkgType = String(opts.pkgType || 'full').toLowerCase();
  const type = protocolFlagToType(flag);
  const modeDefault = flag === 'naive' || (flag === 'tuic' && pkgType === 'lite') ? '2' : '7';
  return {
    id: '',
    flag,
    type,
    mode: modeDefault,
    name: '',
    server: '',
    port: '',
    password: '',
    method: 'aes-256-cfb',
    // SS
    ss_obfs: '0',
    ss_obfs_host: '',
    // SSR
    rss_protocol: 'origin',
    rss_protocol_param: '',
    rss_obfs: 'plain',
    rss_obfs_param: '',
    // V2Ray (VMess)
    v2ray_use_json: false,
    v2ray_uuid: '',
    v2ray_alterid: '0',
    v2ray_security: 'auto',
    v2ray_network: 'tcp',
    v2ray_headtype_tcp: 'none',
    v2ray_headtype_kcp: 'none',
    v2ray_kcp_seed: '',
    v2ray_headtype_quic: 'none',
    v2ray_grpc_mode: 'multi',
    v2ray_grpc_authority: '',
    v2ray_network_host: '',
    v2ray_network_path: '',
    v2ray_network_security: 'none',
    v2ray_network_security_ai: false,
    v2ray_network_security_alpn_h3: false,
    v2ray_network_security_alpn_h2: false,
    v2ray_network_security_alpn_http: false,
    v2ray_network_security_sni: '',
    v2ray_mux_enable: false,
    v2ray_mux_concurrency: '8',
    v2ray_json: '',
    // Xray (VLESS / JSON / XDRIVE)
    xray_prot: flag === 'socks5' ? 'socks' : (flag === 'wireguard' ? 'wireguard' : 'vless'),
    xray_use_json: false,
    xray_uuid: '',
    xray_encryption: 'none',
    xray_flow: '',
    xray_network: 'tcp',
    xray_headtype_tcp: 'none',
    xray_headtype_kcp: 'none',
    xray_kcp_seed: '',
    xray_headtype_quic: 'none',
    xray_grpc_mode: 'multi',
    xray_grpc_authority: '',
    xray_xhttp_mode: 'auto',
    xray_xhttp_extra: '',
    xray_fm: '',
    xray_network_host: '',
    xray_network_path: '',
    xray_network_security: 'none',
    xray_network_security_ai: false,
    xray_network_security_alpn_h3: false,
    xray_network_security_alpn_h2: false,
    xray_network_security_alpn_http: false,
    xray_show: false,
    xray_fingerprint: '',
    xray_network_security_sni: '',
    xray_pcs: '',
    xray_vcn: '',
    xray_publickey: '',
    xray_shortid: '',
    xray_spiderx: '',
    xray_json: '',
    xdrive: createEmptyXdriveState(),
    // SOCKS5 (stored as Xray socks JSON)
    socks_server: '',
    socks_port: '1080',
    socks_user: '',
    socks_pass: '',

    // WireGuard (stored as type=4 + xray_use_json=1 + xray_prot=wireguard)
    wg_server: '',
    wg_port: '51820',
    wg_secret_key: '',
    wg_public_key: '',
    wg_psk: '',
    wg_address: '10.0.0.2/32',
    wg_reserved: '',
    wg_mtu: '',
    wg_keepalive: '',
    wg_allowed_ips: '',
    wg_remote_dns: '',
    wg_fm: '',
    // Trojan
    trojan_uuid: '',
    trojan_ai: false,
    trojan_pcs: '',
    trojan_vcn: '',
    trojan_sni: '',
    trojan_alpn_h3: false,
    trojan_alpn_h2: false,
    trojan_alpn_http: false,
    trojan_tfo: false,
    // NaïveProxy
    naive_prot: 'https',
    naive_server: '',
    naive_port: '443',
    naive_user: '',
    naive_pass: '',
    // TUIC
    tuic_json: '',
    // Hysteria2
    hy2_server: '',
    hy2_port: '443',
    hy2_hop_interval: '',
    hy2_pass: '',
    hy2_up: '',
    hy2_dl: '',
    hy2_tfo: false,
    hy2_obfs: '0',
    hy2_obfs_pass: '',
    hy2_sni: '',
    hy2_ai: false,
    hy2_pcs: '',
    hy2_vcn: '',
    hy2_cg: 'bbr',
    hy2_fm: '',
    // AnyTLS
    anytls_server: '',
    anytls_port: '443',
    anytls_pass: '',
    anytls_sni: '',
    anytls_pcs: '',
    anytls_ai: false,
    // Mieru
    mieru_server: '',
    mieru_port: '',
    mieru_transport: 'TCP',
    mieru_user: '',
    mieru_pass: '',
    mieru_mux: 'MULTIPLEXING_LOW',
    mieru_handshake: 'HANDSHAKE_STANDARD',
    mieru_mtu: '',
    mieru_tp: '',
    // Chain
    chain_relay_id: '',
    chain_landing_id: '',
  };
}

export function removedXrayTransport(network) {
  return ['h2', 'h3', 'http', 'quic'].includes(String(network || '').toLowerCase());
}

export function removedXrayFlow(value) {
  return Boolean(value) && value !== 'xtls-rprx-vision' && value !== 'xtls-rprx-vision-udp443';
}

export function hasVlessSeedEncryption(protocol, encryption) {
  const p = String(protocol || 'vless').toLowerCase();
  const e = String(encryption || '').trim().toLowerCase();
  return p === 'vless' && e !== '' && e !== 'none';
}

export function shouldShowXrayFlow(network, security, protocol = 'vless', encryption = '') {
  const net = String(network || 'tcp').toLowerCase();
  const sec = String(security || 'none').toLowerCase();
  if (hasVlessSeedEncryption(protocol, encryption)) return true;
  return net === 'tcp' && (sec === 'tls' || sec === 'reality');
}

export function isProtocolShuntSupported(flag, ssObfs = '0', pkgType = 'full') {
  if (flag === 'naive') return false;
  if (flag === 'tuic' && String(pkgType || 'full').toLowerCase() === 'lite') return false;
  if (flag === 'shadowsocks' && String(ssObfs || '0') === 'tls') return false;
  return true;
}

export function getProtocolShuntBlockMessage(flag, ssObfs = '0') {
  if (flag === 'naive') return 'Naïve 协议节点暂不支持 Xray 分流，请选择其它使用模式！';
  if (flag === 'tuic') return 'TUIC 协议节点在当前 Lite 包中暂不支持 Xray 分流，请选择其它使用模式！';
  if (flag === 'shadowsocks' && String(ssObfs || '0') === 'tls') {
    return 'SS[tls obfs] 协议节点暂不支持 Xray 分流，请选择 SS 无 obfs / http obfs 或使用其它使用模式！';
  }
  return '当前协议节点暂不支持 Xray 分流，请选择其它使用模式！';
}

/**
 * SINGLE SOURCE OF TRUTH for protocol field visibility shared between
 * AccountSettingsApp (context: 'account') and NodeEditorModal (context: 'modal').
 * Mirrors Module_shadowsocks.asp getNodeCtx() + verifyFields() 1:1.
 */
export function computeProtocolVisibility(form, opts = {}) {
  const context = opts.context || 'modal'; // 'modal' | 'account'
  const flag = form.flag || typeToProtocolFlag(form.type, { xray_prot: form.xray_prot });

  const ss_on = flag === 'shadowsocks';
  const ssr_on = flag === 'shadowsocksR';
  const v2ray_on = flag === 'v2ray';
  const socks5_on = flag === 'socks5';
  const wireguard_on = flag === 'wireguard';
  const xray_on = flag === 'xray';
  const trojan_on = flag === 'trojan';
  const naive_on = flag === 'naive';
  const tuic_on = flag === 'tuic';
  const hy2_on = flag === 'hysteria2';
  const anytls_on = flag === 'anytls';
  const mieru_on = flag === 'mieru';
  const chain_on = flag === 'chain';

  const v_json_on = v2ray_on && Boolean(form.v2ray_use_json);
  const v_json_off = v2ray_on && !v_json_on;
  const v_net = String(form.v2ray_network || 'tcp');
  const v_head_tcp = String(form.v2ray_headtype_tcp || 'none');
  const v_net_tcp = v_net === 'tcp';
  const v_net_kcp = v_net === 'kcp' && Boolean(form.v2ray_kcp_seed || (form.v2ray_headtype_kcp || 'none') !== 'none');
  const v_net_quic = v_net === 'quic';
  const v_net_grpc = v_net === 'grpc';
  const v_host_on = v_net === 'ws' || v_net === 'h2' || v_net === 'quic' || v_net === 'httpupgrade' || (v_net === 'tcp' && v_head_tcp === 'http');
  const v_path_on = v_host_on || v_net === 'grpc';
  const v_tls_on = String(form.v2ray_network_security || 'none') === 'tls';
  const v_mux_on = Boolean(form.v2ray_mux_enable);

  const xray_json_toggle_on = context === 'account' ? (xray_on || socks5_on || wireguard_on) : (xray_on || wireguard_on);
  const x_json_on = (xray_on || wireguard_on || (context === 'account' && socks5_on)) && Boolean(form.xray_use_json);
  const x_json_off = xray_on && !x_json_on;
  const socks5_form_on = socks5_on && !(context === 'account' && form.xray_use_json);
  const wireguard_form_on = wireguard_on && !form.xray_use_json;
  const x_net = String(form.xray_network || 'tcp');
  const x_head_tcp = String(form.xray_headtype_tcp || 'none');
  const x_drive_on = x_json_off && x_net === 'xdrive';
  const x_net_tcp = x_net === 'tcp';
  const x_net_kcp = x_net === 'kcp' && Boolean(form.xray_kcp_seed || (form.xray_headtype_kcp || 'none') !== 'none');
  const x_net_quic = x_net === 'quic';
  const x_net_grpc = x_net === 'grpc';
  const x_xhttp_on = x_net === 'xhttp';
  const x_host_on = x_net === 'ws' || x_net === 'h2' || x_net === 'quic' || x_net === 'httpupgrade' || x_net === 'xhttp' || (x_net === 'tcp' && x_head_tcp === 'http');
  const x_path_on = x_host_on || x_net === 'grpc';
  const x_tls_on = String(form.xray_network_security || 'none') === 'tls';
  const x_real_on = !x_drive_on && String(form.xray_network_security || 'none') === 'reality';
  const x_ai_on = Boolean(form.xray_network_security_ai);
  const x_ai_off = x_drive_on || !x_ai_on;
  const x_flow_on = x_drive_on
    ? Boolean(form.xray_flow)
    : (removedXrayFlow(form.xray_flow) || shouldShowXrayFlow(x_net, form.xray_network_security, form.xray_prot || 'vless', form.xray_encryption));

  const ss_obfs_allowed = context === 'modal' ? (ss_on && String(form.mode || '7') !== '3') : ss_on;
  const ss_obfs_host_on = ss_obfs_allowed && String(form.ss_obfs || '0') !== '0';

  const trojan_ai_off = !form.trojan_ai;
  const hy2_ai_off = !form.hy2_ai;
  const anytls_ai_off = !form.anytls_ai;
  const hy2_obfs_on = hy2_on && String(form.hy2_obfs || '0') !== '0';

  const basic_server_on = ss_on || ssr_on || v_json_off || x_json_off || trojan_on;
  const basic_pass_on = ss_on || ssr_on;

  return {
    ss_on, ssr_on, v2ray_on, xray_on, socks5_on, socks5_form_on, wireguard_on, wireguard_form_on,
    trojan_on, naive_on, tuic_on, hy2_on, anytls_on, mieru_on, chain_on,
    basic_server_on, basic_pass_on,
    ss_obfs_allowed, ss_obfs_host_on,
    v_json_on, v_json_off, v_net_tcp, v_net_kcp, v_net_quic, v_net_grpc, v_host_on, v_path_on, v_tls_on, v_mux_on,
    xray_json_toggle_on, x_json_on, x_json_off, x_drive_on,
    x_net_tcp, x_net_kcp, x_net_quic, x_net_grpc, x_xhttp_on, x_host_on, x_path_on,
    x_tls_on, x_real_on, x_ai_on, x_ai_off, x_flow_on,
    trojan_ai_off, hy2_ai_off, anytls_ai_off, hy2_obfs_on,
    v_path_label: v_net_grpc ? 'serviceName' : '路径 (path)',
    x_path_label: x_net_grpc ? 'serviceName' : '路径 (path)',
  };
}

function isPrivateIpv4(ip) {
  if (!/^\d+\.\d+\.\d+\.\d+$/.test(ip)) return false;
  const parts = ip.split('.').map((p) => Number(p));
  if (parts.some((n, i) => !Number.isInteger(n) || n < 0 || n > 255 || String(n) !== ip.split('.')[i])) return false;
  return parts[0] === 127 || parts[0] === 10 ||
    (parts[0] === 192 && parts[1] === 168) ||
    (parts[0] === 169 && parts[1] === 254) ||
    (parts[0] === 172 && parts[1] >= 16 && parts[1] <= 31);
}

export function isPrivateXrayHost(rawHost) {
  let h = String(rawHost || '').trim().toLowerCase().replace(/^\[|\]$/g, '').replace(/%.*$/, '').replace(/\.+$/, '');
  if (!h) return false;
  if (/^::ffff:\d+\.\d+\.\d+\.\d+$/.test(h)) h = h.slice(7);
  if (isPrivateIpv4(h)) return true;
  if (/^\d+\.\d+\.\d+\.\d+$/.test(h)) return false;
  if (h.includes(':')) {
    return h === '::1' || /^::0*1$/.test(h) || /^(0+:){7}0*1$/.test(h) || /^f[cd][0-9a-f]{2}:/.test(h) || /^fe[89ab][0-9a-f]:/.test(h);
  }
  if (h === 'localhost' || /\.(local|lan|home\.arpa|internal|localhost)$/.test(h)) return true;
  return !h.includes('.');
}

export function computeProtocolWarnings(form, opts = {}) {
  const includeAi = opts.includeAi !== false;
  const flag = form.flag || typeToProtocolFlag(form.type, { xray_prot: form.xray_prot });
  const warnings = [];

  if (flag === 'trojan') {
    if (includeAi && form.trojan_ai) warnings.push(ALLOW_INSECURE_NOTICE);
    return warnings;
  }
  if (flag === 'hysteria2') {
    if (includeAi && form.hy2_ai) warnings.push(ALLOW_INSECURE_NOTICE);
    return warnings;
  }
  if (flag !== 'v2ray' && flag !== 'xray') return warnings;

  const isXray = flag === 'xray';
  const useJson = isXray ? Boolean(form.xray_use_json) : Boolean(form.v2ray_use_json);
  if (useJson) {
    const rawJson = String(isXray ? form.xray_json : form.v2ray_json || '');
    if (/"allowInsecure"\s*:\s*true/i.test(rawJson)) {
      warnings.push('自定义 JSON 中包含 allowInsecure: true。Xray-core 新版本已于 2026-06-01 彻底移除该不安全参数（此为 Xray-core 上游安全策略），请改用正规证书或 pinnedPeerCertSha256 / verifyPeerCertByName。');
    }
    return warnings;
  }

  const net = String(isXray ? form.xray_network : form.v2ray_network || 'tcp').toLowerCase();
  if (isXray && net === 'xdrive') {
    const sec = String(form.xray_network_security || 'none').toLowerCase();
    if (sec && sec !== 'tls' && sec !== 'none') warnings.push(XDRIVE_SECURITY_HINT);
    return warnings;
  }

  if (removedXrayTransport(net)) {
    const replacement = net === 'quic' ? 'XHTTP stream-one + HTTP/3' : 'XHTTP stream-one + HTTP/2 或 HTTP/3';
    warnings.push(`Xray 已移除旧传输 ${net}。请确认服务端支持 ${replacement} 后重配路径与 TLS。`);
  }
  const sec = String(isXray ? form.xray_network_security : form.v2ray_network_security || 'none').toLowerCase();
  const flow = isXray ? String(form.xray_flow || '') : '';
  if (sec === 'xtls' || removedXrayFlow(flow)) {
    warnings.push('Xray-core 新版已移除旧 XTLS 安全层或非 Vision 流控，请改用 TLS/REALITY + Vision。');
  }
  const kcpHead = String(isXray ? form.xray_headtype_kcp : form.v2ray_headtype_kcp || 'none');
  const kcpSeed = String(isXray ? form.xray_kcp_seed : form.v2ray_kcp_seed || '');
  if (net === 'kcp' && (kcpSeed || kcpHead !== 'none')) {
    warnings.push('Xray-core 新版 mKCP 已弃用旧 seed 和 header 伪装参数，请改用 FinalMask 并清除旧字段。');
  }
  const enc = isXray ? String(form.xray_encryption || '').toLowerCase() : '';
  if (isXray && (!sec || sec === 'none') && (!enc || enc === 'none') && form.server && !isPrivateXrayHost(form.server)) {
    warnings.push('Xray-core 新版本仅允许内网/本地地址使用明文 VLESS，已禁止公网地址使用无加密传输（未开启 TLS/REALITY 且未配置 VLESS 加密）。');
  }
  const ai = isXray ? Boolean(form.xray_network_security_ai) : Boolean(form.v2ray_network_security_ai);
  if (sec === 'tls' && ai && includeAi) {
    warnings.push(ALLOW_INSECURE_NOTICE);
  }
  return warnings;
}

// ---------------------------------------------------------------------------
// JSON & SOCKS5 / Hy2 FinalMask / XDRIVE helpers
// ---------------------------------------------------------------------------

const XRAY_JSON_TOKENS = /"(?:\\.|[^"\\])*"|-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?/g;
class NumericLiteral {
  constructor(text) { this.text = text; }
  toString() { return this.text; }
}

export function parseXrayJson(text) {
  const parsed = JSON.parse(text);
  const numbers = [];
  const indexed = text.replace(XRAY_JSON_TOKENS, (token) => {
    if (token[0] === '"') return token;
    numbers.push(token);
    return String(numbers.length - 1);
  });
  if (numbers.every((literal) => String(Number(literal)) === literal)) return parsed;
  return JSON.parse(indexed, (_key, value) => {
    if (typeof value !== 'number') return value;
    const literal = numbers[value];
    return String(Number(literal)) === literal ? Number(literal) : new NumericLiteral(literal);
  });
}

export function formatXrayJson(value) {
  const numbers = [];
  let i = 0;
  const encoded = JSON.stringify(value, (_key, item) => {
    if (item instanceof NumericLiteral) { numbers.push(item.text); return 0; }
    if (typeof item === 'number') numbers.push(String(item));
    return item;
  }, 2);
  return encoded.replace(XRAY_JSON_TOKENS, (token) => (token[0] === '"' ? token : numbers[i++]));
}

function xdriveFilled(value) {
  return typeof value === 'string' && value.length > 0;
}

function xdriveValidHttpUrl(value) {
  if (!xdriveFilled(value) || !/^https?:\/\/[^/?#\s]+/i.test(value) || /[\x00-\x1f\x7f]/.test(value)) return false;
  try {
    new URL(value.replace(/(\[[0-9a-f:.]+)%25[^\]]+\]/i, '$1]'));
    return true;
  } catch {
    return false;
  }
}

function xdriveValidConcurrency(value) {
  return value == null || (typeof value === 'number' && Math.floor(value) === value && value >= 0 && value <= 32767);
}

function buildLegacyS3EndpointUrl(rawEndpoint, bucket, pathStyle) {
  const ep = String(rawEndpoint || '').trim();
  const b = String(bucket || '').trim();
  if (!ep || !b) return ep;
  if (pathStyle === false || pathStyle === 'false') {
    const idx = ep.indexOf('://');
    if (idx > 0) {
      const prefix = ep.slice(0, idx + 3);
      const rest = ep.slice(idx + 3);
      if (rest) return `${prefix}${b}.${rest}`;
    }
  }
  return `${ep.replace(/\/+$/, '')}/${b}`;
}

function xdriveValidS3Name(name) {
  if (!xdriveFilled(name) || /[\\\x00-\x1f\x7f]/.test(name)) return false;
  return !name.replace(/\/$/, '').split('/').some((part) => !part || part === '.' || part === '..');
}

function validateXdriveS3(storage) {
  const s3 = storage.s3 || {};
  const secrets = storage.secrets || [];
  const topEndpoint = xdriveFilled(storage.endpoint)
    ? storage.endpoint
    : (xdriveFilled(storage.remoteFolder) && /^https?:\/\//i.test(storage.remoteFolder) ? storage.remoteFolder : '');

  if (topEndpoint) {
    // Xray v26.12.31 unified S3 bucket endpoint + optional s3.{region,prefix}
    if (!xdriveValidHttpUrl(topEndpoint) || /^https?:\/\/[^/?#]*@/i.test(topEndpoint) || /[?#\\]|%2f/i.test(topEndpoint)) {
      return 'S3 桶地址 (endpoint) 请填写完整 HTTP(S) 桶 URL（如 https://s3.example.org/bucket），不能含凭据、查询参数或片段。';
    }
    if (s3.region != null && (typeof s3.region !== 'string' || /[\x00-\x20\x7f/,]/.test(s3.region))) {
      return 'S3 Region 不能含空格、逗号、斜杠或控制字符，可留空。';
    }
    if (s3.prefix != null && s3.prefix !== '' && (typeof s3.prefix !== 'string' || !xdriveValidS3Name(s3.prefix))) {
      return 'S3 对象前缀 (s3.prefix) 请填写相对路径（如 fancyss），不能含空路径段、反斜杠、. 或 .. 段，留空默认 xdrive。';
    }
  } else if (xdriveFilled(s3.endpoint)) {
    // Legacy v26.12.22 S3 JSON (auto-upgraded at runtime by node-tool)
    const endpoint = s3.endpoint;
    if (!xdriveValidHttpUrl(endpoint) || /^https?:\/\/[^/?#]*@/i.test(endpoint) || /[?#\\]|%(?![\da-f]{2})/i.test(endpoint)) {
      return 'S3 Endpoint 请填写 HTTP(S) 地址，去掉凭据、查询参数和片段。';
    }
    if (s3.region != null && (typeof s3.region !== 'string' || /[\x00-\x20\x7f/,]/.test(s3.region))) {
      return 'S3 Region 不能含空格、逗号、斜杠或控制字符，可留空。';
    }
    if (!xdriveFilled(s3.bucket) || /^[.]{1,2}$|[\\/\x00-\x1f\x7f]/.test(s3.bucket)) {
      return 'S3 Bucket 请填写桶名，不能包含路径分隔符。';
    }
    if (s3.pathStyle != null && typeof s3.pathStyle !== 'boolean') {
      return 'S3 Path style 请选择 true、false 或默认值。';
    }
    if (s3.pathStyle === false) {
      const host = endpoint.slice(endpoint.indexOf('//') + 2).split(/[/:]/)[0];
      if (host.charAt(0) === '[' || (/^(?:\d{1,3}\.){3}\d{1,3}$/.test(host) && host.split('.').every((n) => String(Number(n)) === n && Number(n) <= 255))) {
        return 'S3 Endpoint 使用 IP 地址时，请将 Path style 设为 true 或默认值。';
      }
      if (/[^a-z0-9.-]|\.\.|^\.|\.$/.test(s3.bucket)) {
        return 'Path style 为 false 时，Bucket 只能用小写字母、数字、短横线和点，点不能连续或位于首尾。';
      }
    }
    const prefix = storage.remoteFolder;
    if (!xdriveValidS3Name(prefix)) {
      return 'S3 存储前缀请填写相对路径，如 fancyss/data，不能含空路径段、反斜杠、. 或 .. 段。';
    }
  } else {
    return 'S3 桶地址 (endpoint) 请填写完整 HTTP(S) 桶 URL（如 https://s3.example.org/bucket）。';
  }
  if (!Array.isArray(secrets) || !xdriveFilled(secrets[0]) || /[ /,\t]/.test(secrets[0])) {
    return '请填写 S3 Access Key ID，不能含空格、斜杠、逗号或制表符。';
  }
  if (!xdriveFilled(secrets[1])) return '请填写 S3 Secret Access Key。';
  if (secrets.length > 3) return 'S3 凭据仅支持 Access Key ID、Secret Access Key 和选填的 Session Token。';
  const labels = ['Access Key ID', 'Secret Access Key', 'Session Token'];
  for (let i = 0; i < secrets.length; i++) {
    if (typeof secrets[i] !== 'string' || /[\x00-\x08\x0a-\x1f\x7f]/.test(secrets[i])) {
      return `S3 ${labels[i]} 必须是单行字符串，不能含非法控制字符。`;
    }
  }
  return '';
}

function xdriveValidDbPart(part) {
  return xdriveFilled(part) && part !== '.' && part !== '..' && part.length <= 128 && !/[/\\{}\x00\r\n ]/.test(part);
}

function validateXdriveDb(storage) {
  const raw = String(storage.endpoint || storage.remoteFolder || '');
  if (!raw || /[?#%@ \t\r\n]/.test(raw)) {
    return '数据库地址 (endpoint) 请填写 mysql://、postgres:// 或 redis:// 地址，不能含凭据、空格、%、查询参数或片段。';
  }
  const m = /^(postgres|mysql|redis):\/\/([^/]+)\/(.+)$/i.exec(raw);
  if (!m) {
    return '数据库地址格式应为 mysql://host/db/table、postgres://host/db/table 或 redis://host/0。';
  }
  const scheme = m[1].toLowerCase();
  const hostPort = m[2];
  const pathRest = m[3];
  if (!hostPort || hostPort.endsWith(':')) {
    return '数据库地址的主机或端口格式无效。';
  }
  const secrets = storage.secrets || [];
  const db = storage.db && typeof storage.db === 'object' ? storage.db : {};
  if (scheme === 'redis') {
    if (pathRest.includes('/') || !/^\d+$/.test(pathRest) || Number(pathRest) > 2147483647) {
      return 'Redis 地址需包含数字库号且不能带表名，例如 redis://host/0。';
    }
    if (db.prefix != null && db.prefix !== '' && (typeof db.prefix !== 'string' || !xdriveValidDbPart(db.prefix))) {
      return 'Redis 键前缀 (db.prefix) 格式无效，不能含空格、斜杠或花括号。';
    }
    if (db.autoCreateTable != null || db.deleteBatchSize || db.prefetchCount || db.prefetchBytes || db.disablePrefetch || db.maxOpenConns || db.maxIdleConns) {
      return 'Redis 后端仅支持 db.prefix，不支持 SQL 表与连接池参数。';
    }
    if (!Array.isArray(secrets) || secrets.length < 1 || secrets.length > 2 || !xdriveFilled(secrets[0]) || !xdriveFilled(secrets[secrets.length - 1])) {
      return 'Redis 凭据请填写 ["密码"] 或 ["用户名", "密码"]。';
    }
    return '';
  }
  const slashIdx = pathRest.indexOf('/');
  if (slashIdx <= 0) {
    return `${scheme.toUpperCase()} 地址需包含 /数据库名/表名，例如 ${scheme}://host/mydb/objects。`;
  }
  const dbName = pathRest.slice(0, slashIdx);
  const tableName = pathRest.slice(slashIdx + 1);
  if (!xdriveValidDbPart(dbName)) return '数据库名称无效，不能含空格、斜杠或特殊符号。';
  if (!/^[A-Za-z_][A-Za-z0-9_]{0,62}$/.test(tableName)) {
    return 'SQL 表名需以字母或下划线开头，仅含字母、数字与下划线（最长 63 字符）。';
  }
  if (xdriveFilled(db.prefix)) return 'SQL 数据库使用 endpoint 中的表名，不能再设置 db.prefix。';
  if (!Array.isArray(secrets) || secrets.length !== 2 || !xdriveFilled(secrets[0]) || !xdriveFilled(secrets[1]) || secrets[0].includes('\0') || secrets[1].includes('\0')) {
    return 'SQL 数据库凭据请填写用户名和密码两项。';
  }
  if (db.deleteBatchSize != null && (db.deleteBatchSize < 0 || db.deleteBatchSize > 64)) return 'db.deleteBatchSize 不能超过 64。';
  if (db.prefetchCount != null && (db.prefetchCount < 0 || db.prefetchCount > 32)) return 'db.prefetchCount 不能超过 32。';
  if (db.prefetchBytes != null && (db.prefetchBytes < 0 || db.prefetchBytes > 8 * 1024 * 1024)) return 'db.prefetchBytes 不能超过 8 MiB。';
  if (db.maxOpenConns != null && (db.maxOpenConns < 0 || db.maxOpenConns > 128)) return 'db.maxOpenConns 不能超过 128。';
  if (db.maxIdleConns != null && db.maxOpenConns != null && db.maxIdleConns > db.maxOpenConns) return 'db.maxIdleConns 不能大于 db.maxOpenConns。';
  return '';
}

function xdriveHasCaptureGroup(pattern) {
  if (!xdriveFilled(pattern)) return false;
  let depth = 0;
  let capture = false;
  const groups = pattern.replace(/\\Q[\s\S]*?(?:\\E|$)|\\[\s\S]|\[\^?\]?(?:\\[\s\S]|\[:\w+:\]|[^\]\\])*\]/g, '');
  for (let i = 0; i < groups.length; i++) {
    if (groups[i] === '(') {
      depth++;
      if (/^\(\?(?:[=!]|<[=!])/.test(groups.slice(i))) return false;
      if (groups[i + 1] !== '?' || /^\(\?P?<\w+>/.test(groups.slice(i))) capture = true;
    } else if (groups[i] === ')' && --depth < 0) {
      return false;
    }
  }
  return depth === 0 && capture;
}

function validateXdriveTemplate(storage) {
  const tmpl = storage.template || {};
  const auth = tmpl.auth || {};
  const ops = ['put', 'get', 'delete', 'list'];
  const secrets = storage.secrets == null ? [] : storage.secrets;
  if (!Array.isArray(secrets) || secrets.some((v) => typeof v !== 'string')) return '模板 secrets 请使用字符串数组。';
  for (let i = 0; i < ops.length; i++) {
    const op = tmpl[ops[i]] || {};
    const label = ops[i].toUpperCase();
    const url = xdriveFilled(op.url) && op.url.replace(/\{(folder|secret(\d+)|name|prefix|data)\}/g, (_match, key, index) => {
      if (index !== undefined) return secrets[index] || '';
      return key === 'folder' ? (storage.endpoint || storage.remoteFolder || '') : 'example';
    });
    if (!xdriveValidHttpUrl(url)) return `模板 ${label} URL 在替换变量后必须是完整的 HTTP(S) 地址。`;
    if (op.method != null && (typeof op.method !== 'string' || /[^!#$%&'*+.^_`|~0-9A-Za-z-]/.test(op.method))) {
      return `模板 ${label} 方法请填写 HTTP 方法名（如 PROPFIND），或留空使用 GET。`;
    }
  }
  if (!xdriveHasCaptureGroup(tmpl.list?.namesRegex)) {
    return '列表名称正则需要成对的括号和至少一个捕获组，第一个捕获组用于提取对象名。';
  }
  if (tmpl.flatten != null && typeof tmpl.flatten !== 'boolean') {
    return '扁平化对象名请选择 true、false 或默认值。';
  }
  const header = (auth.header || {}).Authorization;
  if ((auth.type === 'static' || auth.type === 'oauth2') && header != null &&
    (typeof header !== 'string' || /[\x00-\x08\x0a-\x1f\x7f]/.test(header))) {
    return 'Authorization 头请填写单行字符串。';
  }
  if (auth.type && !['none', 'basic', 'static', 'oauth2'].includes(auth.type)) {
    return '模板认证方式请选择 none、static、basic 或 oauth2。';
  }
  if (auth.type === 'oauth2' && !xdriveValidHttpUrl(auth.tokenUrl)) {
    return '使用 OAuth2 时请填写完整的 HTTP(S) Token URL。';
  }
  return '';
}

export function validateXdriveStorage(storage, mux) {
  const m = mux && typeof mux === 'object' ? mux : null;
  const s = storage || {};
  if (m) {
    if (Object.prototype.hasOwnProperty.call(m, 'enabled')) {
      if (m.enabled !== true) return 'XDRIVE 的「启用 Mux」必须选择 true。';
      if (!xdriveValidConcurrency(m.concurrency)) return 'Mux 并发请填写 0–32767 的整数，或留空。';
      if (!xdriveValidConcurrency(m.xudpConcurrency)) return 'XUDP 并发请填写 0–32767 的整数，或留空。';
    } else {
      if (!xdriveValidConcurrency(m.maxInnerConns)) return 'Mux 并发请填写 0–32767 的整数，或留空。';
      if (!xdriveValidConcurrency(m.xudpMaxInnerConns)) return 'XUDP 并发请填写 0–32767 的整数，或留空。';
    }
    if (m.xudpProxyUDP443 === 'skip') return 'XDRIVE 的 xudpProxyUDP443 不支持 skip。';
  }
  if (s.endpoint != null && typeof s.endpoint !== 'string') return '存储地址 / 目录 (endpoint) 必须是字符串。';
  if (s.remoteFolder != null && typeof s.remoteFolder !== 'string') return '存储目录 / 前缀必须是字符串。';
  if (xdriveFilled(s.endpoint) && xdriveFilled(s.remoteFolder) && s.endpoint !== s.remoteFolder) {
    return 'XDRIVE 的 endpoint 与 remoteFolder 不能同时填写且不一致。';
  }
  const topEndpoint = xdriveFilled(s.endpoint) ? s.endpoint : (s.remoteFolder || '');
  switch (s.service) {
    case 's3': return validateXdriveS3(s);
    case 'db': return validateXdriveDb(s);
    case 'template': return validateXdriveTemplate(s);
    case 'Google Drive':
    case 'google-drive': {
      if (!xdriveFilled(topEndpoint) || /[\s/]/.test(topEndpoint)) {
        return 'Drive 目录 ID 请填写文件夹 ID，例如分享地址中 folders/ 后面的 ID。';
      }
      const names = ['Client ID', 'Client Secret', 'Refresh Token'];
      for (let i = 0; i < names.length; i++) {
        if (!Array.isArray(s.secrets) || !xdriveFilled(s.secrets[i])) return `请填写 Google Drive 的 ${names[i]}。`;
      }
      return s.secrets.length === 3 ? '' : 'Google Drive 只使用三项凭据。';
    }
    case 'local':
      return xdriveFilled(topEndpoint) && !topEndpoint.includes('\0') ? '' : '请填写可读写的本地存储目录。';
    default:
      return '请选择 XDRIVE 存储后端。';
  }
}

export function compactNodeJson(value) {
  return String(value || '').replace(/"(?:\\.|[^"\\])*"|[ \t\r\n]+/g, (token) => (token.charAt(0) === '"' ? token : ''));
}

export function prettyNodeJson(value) {
  const s = String(value || '').trim();
  if (!s) return '';
  try {
    return formatXrayJson(parseXrayJson(s));
  } catch {
    return s;
  }
}

function safeDecodeUri(s) {
  try { return decodeURIComponent(String(s || '')); } catch { return String(s || ''); }
}

function decodeBase64Flexible(raw) {
  const s = String(raw || '').trim();
  if (!s) return null;
  try {
    let norm = s.replace(/-/g, '+').replace(/_/g, '/');
    while (norm.length % 4 !== 0) norm += '=';
    if (typeof atob === 'function') {
      const bin = atob(norm);
      const bytes = Uint8Array.from(bin, (c) => c.charCodeAt(0));
      return new TextDecoder().decode(bytes);
    }
    return Buffer.from(norm, 'base64').toString('utf8');
  } catch {
    return null;
  }
}

function splitHostPort(hp) {
  const text = String(hp || '').trim();
  if (!text) return null;
  let host = '';
  let port = '';
  if (text.startsWith('[')) {
    const idx = text.indexOf(']');
    if (idx <= 1) return null;
    host = text.slice(1, idx);
    if (text.charAt(idx + 1) === ':') port = text.slice(idx + 2);
  } else {
    const lastColon = text.lastIndexOf(':');
    if (lastColon <= 0 || text.indexOf(':') !== lastColon) return null;
    host = text.slice(0, lastColon);
    port = text.slice(lastColon + 1);
  }
  if (!host || !/^\d+$/.test(port)) return null;
  const p = Number(port);
  if (p < 1 || p > 65535) return null;
  return { address: host, port: String(p) };
}

export function parseSocks5QuickString(raw) {
  const text = String(raw || '').trim();
  if (!text) return null;
  const schemeMatch = /^socks5?:\/\/(.+)$/i.exec(text);
  if (schemeMatch) {
    let body = schemeMatch[1];
    let name = '';
    const hashIdx = body.indexOf('#');
    if (hashIdx >= 0) {
      name = safeDecodeUri(body.slice(hashIdx + 1));
      body = body.slice(0, hashIdx);
    }
    const qIdx = body.indexOf('?');
    if (qIdx >= 0) body = body.slice(0, qIdx);
    body = body.replace(/\/+$/, '');
    let user = '';
    let pass = '';
    let hpPart = body;
    const atIdx = body.lastIndexOf('@');
    if (atIdx >= 0) {
      const authRaw = body.slice(0, atIdx);
      hpPart = body.slice(atIdx + 1);
      const dec = !authRaw.includes(':') && /^[A-Za-z0-9+/_-]+={0,2}$/.test(authRaw) ? decodeBase64Flexible(authRaw) : null;
      if (dec && dec.includes(':') && !/[\x00-\x08\x0e-\x1f]/.test(dec)) {
        const c = dec.indexOf(':');
        user = dec.slice(0, c);
        pass = dec.slice(c + 1);
      } else {
        const unq = safeDecodeUri(authRaw);
        const c = unq.indexOf(':');
        if (c >= 0) { user = unq.slice(0, c); pass = unq.slice(c + 1); }
        else user = unq;
      }
    } else {
      const fullDec = decodeBase64Flexible(body);
      if (fullDec && fullDec.includes('@')) {
        const bAt = fullDec.lastIndexOf('@');
        const bAuth = fullDec.slice(0, bAt);
        hpPart = fullDec.slice(bAt + 1);
        const c = bAuth.indexOf(':');
        if (c >= 0) { user = bAuth.slice(0, c); pass = bAuth.slice(c + 1); }
      }
    }
    const hp = splitHostPort(hpPart);
    if (!hp) return null;
    return { address: hp.address, port: hp.port, user, pass, name };
  }
  if (!text.includes('://') && text.includes(':')) {
    let host = '';
    let rest = '';
    if (text.startsWith('[')) {
      const ci = text.indexOf(']:');
      if (ci > 1) { host = text.slice(1, ci); rest = text.slice(ci + 2); }
    } else {
      const parts = text.split(':');
      if (parts.length === 2 || parts.length >= 4) {
        host = parts[0];
        rest = text.slice(text.indexOf(':') + 1);
      }
    }
    if (host && rest) {
      const rp = rest.split(':');
      if (/^\d+$/.test(rp[0])) {
        const p = Number(rp[0]);
        if (p >= 1 && p <= 65535) {
          if (rp.length === 1) return { address: host, port: String(p), user: '', pass: '', name: '' };
          if (rp.length >= 3) return { address: host, port: String(p), user: rp[1], pass: rp.slice(2).join(':'), name: '' };
        }
      }
    }
  }
  return null;
}

export function parseSocks5XrayJson(text) {
  const s = String(text || '').trim();
  if (!s) return null;
  let doc;
  try { doc = JSON.parse(s); } catch { return null; }
  if (!doc || typeof doc !== 'object') return null;
  const outbounds = Array.isArray(doc.outbounds) ? doc.outbounds : (doc.outbound && typeof doc.outbound === 'object' ? [doc.outbound] : null);
  const ob = outbounds?.[0];
  if (!ob || String(ob.protocol || '').toLowerCase() !== 'socks') return null;
  const settings = ob.settings && typeof ob.settings === 'object' ? ob.settings : {};
  let address = '', port = '', user = '', pass = '';
  let serverCount = 0, userCount = 0, extraServerKeys = false;
  if (Array.isArray(settings.servers) && settings.servers.length > 0 && settings.servers[0]) {
    serverCount = settings.servers.length;
    const srv = settings.servers[0];
    address = String(srv.address || '');
    port = srv.port !== undefined && srv.port !== null && srv.port !== '' ? String(srv.port) : '';
    if (Array.isArray(srv.users) && srv.users.length > 0 && srv.users[0]) {
      userCount = srv.users.length;
      user = String(srv.users[0].user || '');
      pass = String(srv.users[0].pass || '');
    }
    extraServerKeys = Object.keys(srv).some((k) => !['address', 'port', 'users', 'ota'].includes(k));
  } else if (settings.address) {
    serverCount = 1;
    address = String(settings.address || '');
    port = settings.port !== undefined && settings.port !== null && settings.port !== '' ? String(settings.port) : '';
    user = String(settings.user || '');
    pass = String(settings.pass || '');
    extraServerKeys = Object.keys(settings).some((k) => !['address', 'port', 'user', 'pass', 'level', 'email'].includes(k));
  }
  const extraDoc = Object.keys(doc).some((k) => k !== 'outbounds' && k !== 'outbound');
  const extraOb = Object.keys(ob).some((k) => !['protocol', 'settings', 'tag'].includes(k));
  const isSimple = !extraDoc && !extraOb && !extraServerKeys && outbounds.length === 1 && serverCount === 1 && userCount <= 1 && Boolean(address) && /^\d+$/.test(port);
  return { address, port, user, pass, isSimple };
}

export function buildSocks5XrayJson(address, port, user = '', pass = '') {
  const addr = String(address || '').trim();
  const portStr = String(port || '').trim();
  if (!addr) return { ok: false, error: 'SOCKS5 服务器地址不能为空！' };
  if (!/^\d+$/.test(portStr)) return { ok: false, error: 'SOCKS5 端口请填写 1–65535 的整数！' };
  const portNum = Number(portStr);
  if (portNum < 1 || portNum > 65535) return { ok: false, error: 'SOCKS5 端口请填写 1–65535 的整数！' };
  const settings = { address: addr, port: portNum };
  if (String(user || '') !== '' || String(pass || '') !== '') {
    settings.user = String(user || '');
    settings.pass = String(pass || '');
  }
  const doc = { outbounds: [{ protocol: 'socks', settings }] };
  return { ok: true, json: JSON.stringify(doc, null, 2), address: addr, port: String(portNum) };
}

export function parseWireGuardReserved(raw) {
  const s = String(raw || '').trim();
  if (!s) return { ok: true, bytes: null, text: '' };
  const inner = (s.startsWith('[') && s.endsWith(']')) ? s.slice(1, -1).trim() : s;
  if (inner.includes(',')) {
    const parts = inner.split(',').map((x) => x.trim()).filter(Boolean);
    if (parts.length !== 3) return { ok: false, error: 'Reserved 须为 3 个 0–255 的整数（如 12,34,56）或 3 字节 Base64（如 AAAA）。' };
    const bytes = [];
    for (const p of parts) {
      if (!/^\d+$/.test(p)) return { ok: false, error: 'Reserved 须为 3 个 0–255 的整数（如 12,34,56）或 3 字节 Base64。' };
      const n = Number(p);
      if (n < 0 || n > 255) return { ok: false, error: 'Reserved 每个字节须在 0–255 范围内。' };
      bytes.push(n);
    }
    return { ok: true, bytes, text: bytes.join(',') };
  }
  const b64 = s.replace(/\s+/g, '').replace(/-/g, '+').replace(/_/g, '/');
  const padded = b64 + '='.repeat((4 - (b64.length % 4)) % 4);
  try {
    const rawStr = typeof atob === 'function' ? atob(padded) : Buffer.from(padded, 'base64').toString('binary');
    if (rawStr.length === 3) {
      const bytes = [rawStr.charCodeAt(0) & 0xff, rawStr.charCodeAt(1) & 0xff, rawStr.charCodeAt(2) & 0xff];
      return { ok: true, bytes, text: bytes.join(',') };
    }
  } catch {}
  return { ok: false, error: 'Reserved 格式无效，请填写 3 个整数（如 12,34,56 或 [12,34,56]）或 3 字节 Base64（如 AAAA）。' };
}

function splitWgCsv(raw) {
  return String(raw || '')
    .split(/[,\n]+/)
    .map((x) => x.trim())
    .filter(Boolean);
}

export function parseWireGuardXrayJson(text) {
  const s = String(text || '').trim();
  if (!s) return null;
  let doc;
  try { doc = JSON.parse(s); } catch { return null; }
  if (!doc || typeof doc !== 'object') return null;
  const outbounds = Array.isArray(doc.outbounds) ? doc.outbounds : (doc.outbound && typeof doc.outbound === 'object' ? [doc.outbound] : null);
  const ob = outbounds?.[0];
  if (!ob || String(ob.protocol || '').toLowerCase() !== 'wireguard') return null;
  const st = ob.settings && typeof ob.settings === 'object' ? ob.settings : {};
  const peers = Array.isArray(st.peers) ? st.peers : [];
  const p0 = peers[0] && typeof peers[0] === 'object' ? peers[0] : {};
  const ep = String(p0.endpoint || '').trim();
  const hp = splitHostPort(ep);
  const server = hp ? hp.address : ep.replace(/^\[|\]$/g, '');
  const port = hp ? hp.port : '';
  const secretKey = String(st.secretKey || '').trim();
  const publicKey = String(p0.publicKey || '').trim();
  const psk = String(p0.preSharedKey || p0.psk || '').trim();
  const address = Array.isArray(st.address) ? st.address.map((x) => String(x || '').trim()).filter(Boolean).join(', ') : '';
  const reserved = Array.isArray(st.reserved) && st.reserved.length === 3 ? st.reserved.join(',') : (typeof st.reserved === 'string' ? st.reserved : '');
  const mtu = st.mtu !== undefined && st.mtu !== null && String(st.mtu) !== '' ? String(st.mtu) : '';
  const keepalive = p0.keepAlive !== undefined && p0.keepAlive !== null && String(p0.keepAlive) !== '' ? String(p0.keepAlive) : '';
  const allowedIPs = Array.isArray(p0.allowedIPs) ? p0.allowedIPs.map((x) => String(x || '').trim()).filter(Boolean).join(', ') : '';
  const remoteDns = Array.isArray(st.remoteDNS) ? st.remoteDNS.map((x) => String(x || '').trim()).filter(Boolean).join(', ') : '';
  const stream = ob.streamSettings && typeof ob.streamSettings === 'object' ? ob.streamSettings : null;
  const fmObj = stream?.finalmask && typeof stream.finalmask === 'object' && !Array.isArray(stream.finalmask) ? stream.finalmask : null;
  const fm = fmObj ? JSON.stringify(fmObj) : '';
  const extraDoc = Object.keys(doc).some((k) => k !== 'outbounds' && k !== 'outbound');
  const extraOb = Object.keys(ob).some((k) => !['protocol', 'settings', 'streamSettings', 'tag'].includes(k));
  const extraStream = stream ? Object.keys(stream).some((k) => k !== 'finalmask') : false;
  const isSimple = !extraDoc && !extraOb && !extraStream && outbounds.length === 1 && peers.length <= 1;
  return { server, port, secretKey, publicKey, psk, address, reserved, mtu, keepalive, allowedIPs, remoteDns, fm, isSimple };
}

export function buildWireGuardXrayJson(form) {
  const server = String(form?.wg_server || '').trim().replace(/^\[|\]$/g, '');
  const portStr = String(form?.wg_port || '').trim();
  const secretKey = String(form?.wg_secret_key || '').trim();
  const publicKey = String(form?.wg_public_key || '').trim();
  const psk = String(form?.wg_psk || '').trim();
  const addrs = splitWgCsv(form?.wg_address);
  const allowed = splitWgCsv(form?.wg_allowed_ips);
  const dnsList = splitWgCsv(form?.wg_remote_dns);
  const mtuStr = String(form?.wg_mtu ?? '').trim();
  const kaStr = String(form?.wg_keepalive ?? '').trim();
  const fmRaw = String(form?.wg_fm || '').trim();

  if (!server) return { ok: false, error: 'WireGuard 对端服务器地址不能为空！' };
  if (!/^\d+$/.test(portStr) || Number(portStr) < 1 || Number(portStr) > 65535) {
    return { ok: false, error: 'WireGuard 对端端口请填写 1–65535 的整数！' };
  }
  if (!secretKey) return { ok: false, error: 'WireGuard 本地私钥 (PrivateKey / secretKey) 不能为空！' };
  if (!publicKey) return { ok: false, error: 'WireGuard 对端公钥 (PublicKey) 不能为空！' };
  if (!addrs.length) return { ok: false, error: 'WireGuard 本机隧道地址 (Address) 不能为空（如 10.0.0.2/32）！' };

  let mtuNum = 0;
  if (mtuStr) {
    if (!/^\d+$/.test(mtuStr) || Number(mtuStr) < 576 || Number(mtuStr) > 65535) {
      return { ok: false, error: 'WireGuard MTU 请填写 576–65535 的整数，或留空使用默认 1420。' };
    }
    mtuNum = Number(mtuStr);
  }
  let kaNum = 0;
  if (kaStr) {
    if (!/^\d+$/.test(kaStr) || Number(kaStr) < 0 || Number(kaStr) > 65535) {
      return { ok: false, error: 'WireGuard KeepAlive 请填写 0–65535 的整数秒数。' };
    }
    kaNum = Number(kaStr);
  }
  const resCheck = parseWireGuardReserved(form?.wg_reserved);
  if (!resCheck.ok) return { ok: false, error: resCheck.error };

  let fmObj = null;
  if (fmRaw) {
    try {
      fmObj = JSON.parse(fmRaw);
      if (!fmObj || typeof fmObj !== 'object' || Array.isArray(fmObj)) {
        return { ok: false, error: 'FinalMask 必须是有效的 JSON 对象！' };
      }
    } catch {
      return { ok: false, error: 'FinalMask 不是有效的 JSON 对象！' };
    }
  }

  const endpoint = server.includes(':') ? `[${server}]:${Number(portStr)}` : `${server}:${Number(portStr)}`;
  const peer = { publicKey };
  if (psk) peer.preSharedKey = psk;
  peer.endpoint = endpoint;
  if (allowed.length) peer.allowedIPs = allowed;
  if (kaNum > 0) peer.keepAlive = kaNum;

  const settings = {
    secretKey,
    address: addrs,
    peers: [peer],
  };
  if (mtuNum > 0) settings.mtu = mtuNum;
  if (resCheck.bytes) settings.reserved = resCheck.bytes;
  if (dnsList.length) settings.remoteDNS = dnsList;
  settings.noKernelTun = true;

  const outbound = { protocol: 'wireguard', settings };
  if (fmObj && Object.keys(fmObj).length > 0) {
    outbound.streamSettings = { finalmask: fmObj };
  }
  return {
    ok: true,
    json: JSON.stringify({ outbounds: [outbound] }, null, 2),
    server,
    port: String(Number(portStr)),
  };
}

export function parseWireGuardConf(raw) {
  const text = String(raw || '').replace(/^\uFEFF/, '');
  if (!/^\s*\[Interface\]\s*$/im.test(text) || !/^\s*\[Peer\]\s*$/im.test(text)) return null;
  let sec = '';
  let name = '';
  let secretKey = '';
  let publicKey = '';
  let psk = '';
  let endpoint = '';
  let mtu = '';
  let keepalive = '';
  let reserved = '';
  const addrs = [];
  const dnsList = [];
  const allowed = [];
  let peerStarted = false;
  let peerDone = false;

  for (const rawLine of text.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line) continue;
    if (line.startsWith('#') || line.startsWith(';')) {
      const body = line.slice(1).trim();
      const nm = /^name\s*[:=]\s*(.+)$/i.exec(body);
      if (nm && !name) name = nm[1].trim();
      const rm = /^reserved\s*[:=]\s*(.+)$/i.exec(body);
      if (rm && !reserved) reserved = rm[1].trim();
      continue;
    }
    if (/^\[Interface\]$/i.test(line)) { sec = 'iface'; continue; }
    if (/^\[Peer\]$/i.test(line)) {
      if (peerStarted) { peerDone = true; continue; }
      sec = 'peer';
      peerStarted = true;
      continue;
    }
    if (peerDone) continue;
    const eq = line.indexOf('=');
    if (eq < 0) continue;
    const k = line.slice(0, eq).trim().toLowerCase();
    const v = line.slice(eq + 1).replace(/\s+#.*$/, '').trim();
    if (!v) continue;
    if (sec === 'iface') {
      if (k === 'privatekey') secretKey = v;
      else if (k === 'address') addrs.push(...splitWgCsv(v));
      else if (k === 'dns') dnsList.push(...splitWgCsv(v));
      else if (k === 'mtu') mtu = v;
      else if (k === 'reserved') reserved = v;
    } else if (sec === 'peer') {
      if (k === 'publickey') publicKey = v;
      else if (k === 'presharedkey') psk = v;
      else if (k === 'endpoint') endpoint = v;
      else if (k === 'allowedips') allowed.push(...splitWgCsv(v));
      else if (k === 'persistentkeepalive' || k === 'keepalive') keepalive = v;
      else if (k === 'reserved') reserved = v;
    }
  }
  const hp = splitHostPort(endpoint);
  if (!secretKey || !publicKey || !hp) return null;
  const resNorm = parseWireGuardReserved(reserved);
  return {
    name: name || `WireGuard-${hp.address}`,
    server: hp.address,
    port: hp.port,
    secretKey,
    publicKey,
    psk,
    address: addrs.join(', ') || '10.0.0.2/32',
    reserved: resNorm.ok ? resNorm.text : reserved,
    mtu,
    keepalive,
    allowedIPs: allowed.join(', '),
    remoteDns: dnsList.join(', '),
  };
}

export function parseXdriveFromXrayJson(rawJson) {
  const s = String(rawJson || '').trim();
  if (!s) return null;
  let doc;
  try { doc = JSON.parse(s); } catch { return null; }
  const ob = Array.isArray(doc?.outbounds) ? doc.outbounds[0] : doc?.outbound;
  if (!ob || ob.protocol !== 'vless' || ob.streamSettings?.network !== 'xdrive') return null;
  const settings = ob.settings && typeof ob.settings === 'object' ? ob.settings : {};
  const srv = settings.vnext?.[0] || settings;
  const usr = srv.users?.[0] || settings;
  const stream = ob.streamSettings || {};
  const xd = stream.xdriveSettings || {};
  const tls = stream.tlsSettings || {};
  const mplex = settings.multiplex && typeof settings.multiplex === 'object' ? settings.multiplex : null;
  const legacyMux = ob.mux && typeof ob.mux === 'object' ? ob.mux : null;
  const mux = mplex || legacyMux || {};
  const s3 = xd.s3 || {};
  const db = xd.db || {};
  const tmpl = xd.template || {};
  const auth = tmpl.auth || {};
  const alpn = Array.isArray(tls.alpn) ? tls.alpn : [];
  const normService = xd.service === 'Google Drive' ? 'google-drive' : (xd.service || 's3');
  let endpoint = String(xd.endpoint || xd.remoteFolder || '');
  let s3Prefix = String(s3.prefix || '');
  // Auto-upgrade legacy v26.12.22 S3 JSON (s3.endpoint + s3.bucket + s3.pathStyle + remoteFolder)
  if (normService === 's3' && !xd.endpoint && xdriveFilled(s3.endpoint)) {
    endpoint = buildLegacyS3EndpointUrl(s3.endpoint, s3.bucket, s3.pathStyle);
    if (!s3Prefix && xdriveFilled(xd.remoteFolder)) s3Prefix = String(xd.remoteFolder);
  }
  return {
    server: String(srv.address || ''),
    port: srv.port != null ? String(srv.port) : '443',
    xray_uuid: String(usr.id || ''),
    xray_encryption: String(usr.encryption || ''),
    xray_flow: String(usr.flow || ''),
    xray_network: 'xdrive',
    xray_network_security: String(stream.security || 'tls'),
    xray_network_security_sni: String(tls.serverName || ''),
    xray_fingerprint: String(tls.fingerprint || ''),
    xray_pcs: String(tls.pinnedPeerCertSha256 || ''),
    xray_vcn: String(tls.verifyPeerCertByName || ''),
    xray_network_security_alpn_h3: alpn.includes('h3'),
    xray_network_security_alpn_h2: alpn.includes('h2'),
    xray_network_security_alpn_http: alpn.includes('http/1.1'),
    xdrive: {
      service: normService,
      endpoint,
      remoteFolder: endpoint,
      secrets: [
        String(xd.secrets?.[0] || ''),
        String(xd.secrets?.[1] || ''),
        String(xd.secrets?.[2] || ''),
      ],
      s3: {
        prefix: s3Prefix,
        region: String(s3.region || ''),
      },
      db: {
        prefix: String(db.prefix || ''),
      },
      template: {
        putUrl: String(tmpl.put?.url || ''),
        putMethod: String(tmpl.put?.method || 'PUT'),
        getUrl: String(tmpl.get?.url || ''),
        getMethod: String(tmpl.get?.method || 'GET'),
        deleteUrl: String(tmpl.delete?.url || ''),
        deleteMethod: String(tmpl.delete?.method || 'DELETE'),
        listUrl: String(tmpl.list?.url || ''),
        listMethod: String(tmpl.list?.method || 'GET'),
        namesRegex: String(tmpl.list?.namesRegex || ''),
        flatten: tmpl.flatten === true ? 'true' : tmpl.flatten === false ? 'false' : 'default',
        authType: String(auth.type || 'none'),
        authHeader: String(auth.header?.Authorization || ''),
        tokenUrl: String(auth.tokenUrl || ''),
      },
      muxEnabled: mplex ? true : (legacyMux ? legacyMux.enabled !== false : true),
      muxConcurrency: (mux.maxInnerConns ?? mux.concurrency) != null ? String(mux.maxInnerConns ?? mux.concurrency) : '8',
      xudpConcurrency: (mux.xudpMaxInnerConns ?? mux.xudpConcurrency) != null ? String(mux.xudpMaxInnerConns ?? mux.xudpConcurrency) : '8',
      xudpProxyUDP443: String(mux.xudpProxyUDP443 || 'reject'),
    },
  };
}

export function buildXdriveXrayJson(form) {
  const xd = form.xdrive || createEmptyXdriveState();
  const svc = xd.service === 'Google Drive' ? 'google-drive' : (xd.service || 's3');
  const portNum = Number(String(form.port || '443').trim());
  const sec = String(form.xray_network_security || 'tls');
  const streamSettings = {
    network: 'xdrive',
    security: sec,
  };
  if (sec === 'tls') {
    const tlsSettings = {};
    if (String(form.xray_network_security_sni || '').trim()) tlsSettings.serverName = String(form.xray_network_security_sni).trim();
    if (String(form.xray_fingerprint || '').trim()) tlsSettings.fingerprint = String(form.xray_fingerprint).trim();
    if (String(form.xray_pcs || '').trim()) tlsSettings.pinnedPeerCertSha256 = String(form.xray_pcs).trim();
    if (String(form.xray_vcn || '').trim()) tlsSettings.verifyPeerCertByName = String(form.xray_vcn).trim();
    const alpn = [];
    if (form.xray_network_security_alpn_h3) alpn.push('h3');
    if (form.xray_network_security_alpn_h2) alpn.push('h2');
    if (form.xray_network_security_alpn_http) alpn.push('http/1.1');
    if (alpn.length) tlsSettings.alpn = alpn;
    streamSettings.tlsSettings = tlsSettings;
  }
  if (String(form.xray_fm || '').trim()) {
    try { streamSettings.finalmask = JSON.parse(form.xray_fm); } catch {}
  }

  let endpoint = String(xd.endpoint || '').trim();
  if (!endpoint && svc === 's3' && xd.s3?.endpoint) {
    endpoint = buildLegacyS3EndpointUrl(xd.s3.endpoint, xd.s3.bucket, xd.s3.pathStyle);
  }
  if (!endpoint && svc !== 's3') {
    endpoint = String(xd.remoteFolder || '').trim();
  }

  const xdriveSettings = {
    service: svc,
  };
  if (endpoint || svc !== 'template') {
    xdriveSettings.endpoint = endpoint;
  }
  if (svc === 's3') {
    const secrets = [String(xd.secrets?.[0] || ''), String(xd.secrets?.[1] || '')];
    if (String(xd.secrets?.[2] || '')) secrets.push(String(xd.secrets[2]));
    xdriveSettings.secrets = secrets;
    const s3 = {};
    const region = String(xd.s3?.region || '').trim();
    const prefix = String(xd.s3?.prefix ?? '').trim() || (!xd.endpoint && String(xd.remoteFolder || '').trim() ? String(xd.remoteFolder).trim() : '');
    if (region) s3.region = region;
    if (prefix) s3.prefix = prefix;
    if (Object.keys(s3).length) xdriveSettings.s3 = s3;
  } else if (svc === 'db') {
    const isRedis = /^redis:\/\//i.test(endpoint);
    if (isRedis) {
      const secrets = [];
      if (String(xd.secrets?.[0] || '')) secrets.push(String(xd.secrets[0]));
      if (String(xd.secrets?.[1] || '')) secrets.push(String(xd.secrets[1]));
      xdriveSettings.secrets = secrets;
      const dbPrefix = String(xd.db?.prefix || '').trim();
      if (dbPrefix) xdriveSettings.db = { prefix: dbPrefix };
    } else {
      xdriveSettings.secrets = [
        String(xd.secrets?.[0] || ''),
        String(xd.secrets?.[1] || ''),
      ];
    }
  } else if (svc === 'google-drive') {
    xdriveSettings.secrets = [
      String(xd.secrets?.[0] || ''),
      String(xd.secrets?.[1] || ''),
      String(xd.secrets?.[2] || ''),
    ];
  } else if (svc === 'template') {
    const t = xd.template || {};
    const secrets = (xd.secrets || []).filter((s) => String(s || '') !== '');
    if (secrets.length) xdriveSettings.secrets = secrets;
    const template = {
      put: { url: String(t.putUrl || '').trim(), ...(t.putMethod ? { method: String(t.putMethod).trim() } : {}) },
      get: { url: String(t.getUrl || '').trim(), ...(t.getMethod ? { method: String(t.getMethod).trim() } : {}) },
      delete: { url: String(t.deleteUrl || '').trim(), ...(t.deleteMethod ? { method: String(t.deleteMethod).trim() } : {}) },
      list: {
        url: String(t.listUrl || '').trim(),
        ...(t.listMethod ? { method: String(t.listMethod).trim() } : {}),
        namesRegex: String(t.namesRegex || ''),
      },
    };
    if (t.flatten === 'true') template.flatten = true;
    else if (t.flatten === 'false') template.flatten = false;
    if (t.authType && t.authType !== 'none') {
      template.auth = { type: t.authType };
      if ((t.authType === 'static' || t.authType === 'oauth2') && t.authHeader) {
        template.auth.header = { Authorization: t.authHeader };
      }
      if (t.authType === 'oauth2' && t.tokenUrl) template.auth.tokenUrl = t.tokenUrl;
    }
    xdriveSettings.template = template;
  }
  streamSettings.xdriveSettings = xdriveSettings;

  const settings = {
    address: String(form.server || '').trim(),
    port: Number.isFinite(portNum) ? portNum : 443,
    id: String(form.xray_uuid || '').trim(),
    encryption: String(form.xray_encryption || '').trim(),
  };
  if (String(form.xray_flow || '').trim()) settings.flow = String(form.xray_flow).trim();
  if (xd.muxEnabled !== false) {
    const multiplex = {};
    if (String(xd.muxConcurrency ?? '').trim() !== '') multiplex.maxInnerConns = Number(xd.muxConcurrency);
    if (String(xd.xudpConcurrency ?? '').trim() !== '') multiplex.xudpMaxInnerConns = Number(xd.xudpConcurrency);
    if (xd.xudpProxyUDP443) multiplex.xudpProxyUDP443 = xd.xudpProxyUDP443;
    if (Object.keys(multiplex).length) settings.multiplex = multiplex;
  }

  const doc = {
    outbounds: [{
      protocol: 'vless',
      settings,
      streamSettings,
    }],
  };
  return JSON.stringify(doc, null, 2);
}

export function normalizeMieruPortOrRange(raw) {
  const s = String(raw || '').trim();
  if (!s) return { ok: false, error: 'Mieru 端口不能为空！支持单端口（如 20123）或端口范围（如 20200-20210）。' };
  const m = /^(\d+)(?:-(\d+))?$/.exec(s);
  if (!m) {
    return { ok: false, error: 'Mieru 端口格式无效，请填写 1–65535 的单端口或 start-end 范围（如 20200-20210）。' };
  }
  const p1 = Number(m[1]);
  const p2 = m[2] !== undefined ? Number(m[2]) : null;
  if (p1 < 1 || p1 > 65535 || (p2 !== null && (p2 < p1 || p2 > 65535))) {
    return { ok: false, error: 'Mieru 端口必须在 1–65535 之间，且端口范围需满足起始端口 ≤ 结束端口。' };
  }
  return { ok: true, port: p2 !== null && p2 !== p1 ? `${p1}-${p2}` : String(p1) };
}

export function normalizeHy2Ports(portStr, hopIntervalStr) {
  const rawPorts = String(portStr || '443').trim().split(/[,/]/);
  const normalized = [];
  for (const rawItem of rawPorts) {
    const item = rawItem.trim();
    const m = /^(\d+)(?:[-:](\d+))?$/.exec(item);
    if (!m) {
      return { ok: false, error: '请填写 1–65535 的端口，可用逗号组合端口和起止范围，例如 443,5000-5010 或 5000:5010。' };
    }
    const p1 = Number(m[1]);
    const p2 = m[2] ? Number(m[2]) : null;
    if (p1 < 1 || p1 > 65535 || (p2 !== null && (p2 < p1 || p2 > 65535))) {
      return { ok: false, error: '请填写 1–65535 的端口，可用逗号组合端口和起止范围，例如 443,5000-5010 或 5000:5010。' };
    }
    normalized.push(p2 !== null ? `${p1}-${p2}` : String(p1));
  }
  const sec = String(hopIntervalStr || '').trim();
  if (sec && (!/^\d+$/.test(sec) || Number(sec) < 5 || Number(sec) > 2147483647)) {
    return { ok: false, error: '跳转间隔需填写至少 5 秒的整数，留空使用 30 秒。' };
  }
  return { ok: true, port: normalized.join(','), hopInterval: sec ? String(Number(sec)) : '' };
}

export function buildHy2BaseFinalmask(form) {
  const out = {};
  const udp = [];
  const normPort = String(form.hy2_port || '').replace(/\s+/g, '').replace(/\//g, ',').replace(/:/g, '-');
  const hasRange = normPort.includes(',') || normPort.includes('-');
  if (String(form.hy2_obfs || '0') === '1' && String(form.hy2_obfs_pass || '').trim()) {
    udp.push({ type: 'salamander', settings: { password: String(form.hy2_obfs_pass).trim() } });
  }
  if (hasRange) {
    let iv = /^\d+$/.test(String(form.hy2_hop_interval || '').trim()) ? Number(form.hy2_hop_interval) : 30;
    if (iv < 5) iv = 30;
    udp.push({ type: 'udphop', settings: { mode: 'intervalLocal,intervalRemote', remotePorts: normPort, interval: iv } });
  }
  if (udp.length) out.udp = udp;
  return out;
}

export function buildSampleJson(kind) {
  if (kind === 'xdrive') {
    return JSON.stringify({
      outbounds: [{
        protocol: 'vless',
        settings: {
          address: 'storage.example.com',
          port: 443,
          id: '',
          encryption: '',
          multiplex: { maxInnerConns: 8, xudpMaxInnerConns: 8 },
        },
        streamSettings: {
          network: 'xdrive',
          security: 'tls',
          tlsSettings: { serverName: 'storage.example.com' },
          xdriveSettings: {
            service: 's3',
            endpoint: 'https://storage.example.com/fancyss',
            secrets: ['', ''],
            s3: { region: 'us-east-1', prefix: 'fancyss' },
          },
        },
      }],
    }, null, 2);
  }
  if (kind === 'socks5') {
    return JSON.stringify({
      outbounds: [{
        protocol: 'socks',
        settings: { address: '1.2.3.4', port: 1080, user: 'username', pass: 'password' },
      }],
    }, null, 2);
  }
  if (kind === 'wireguard') {
    return JSON.stringify({
      outbounds: [{
        protocol: 'wireguard',
        settings: {
          secretKey: 'your-private-key-base64',
          address: ['10.66.66.2/32'],
          peers: [{
            publicKey: 'peer-public-key-base64',
            endpoint: '1.2.3.4:51820',
            allowedIPs: ['0.0.0.0/0', '::/0'],
            keepAlive: 25,
          }],
          mtu: 1420,
          noKernelTun: true,
        },
      }],
    }, null, 2);
  }
  if (kind === 'tuic-relay') {
    return JSON.stringify({
      relay: {
        server: 'example.com:443',
        uuid: '00000000-0000-0000-0000-000000000000',
        password: 'your-password',
        sni: 'example.com',
        congestion_control: 'bbr',
        alpn: ['h3'],
        udp_relay_mode: 'native',
        zero_rtt_handshake: false,
      },
      log_level: 'warn',
    }, null, 2);
  }
  if (kind === 'tuic-v2' || kind === 'tuic-v2-ech') {
    const tls = { sni: 'example.com', alpn: ['h3'] };
    if (kind === 'tuic-v2-ech') tls.ech_config_list = '/koolshare/configs/fancyss/provider.ech';
    return JSON.stringify({
      server: 'example.com:443',
      uuid: '00000000-0000-0000-0000-000000000000',
      password: 'your-password',
      udp_relay_mode: 'native',
      zero_rtt_handshake: false,
      tls,
      backend: { mode: 'quinn', quinn: { congestion_control: { controller: 'bbr' } } },
      log_level: 'warn',
    }, null, 2);
  }
  return '';
}

/**
 * Hydrate a plain node object (from host or mock) into a normalized Vue form state.
 * Preserves existing node mode per A1 rule.
 */
export function normalizeNodeForEditor(rawNode, opts = {}) {
  if (!rawNode || typeof rawNode !== 'object') {
    return createEmptyNodeForm(opts.defaultFlag || 'shadowsocks', opts);
  }
  const type = String(rawNode.type ?? '0');
  const defaults = NODE_EMPTY_DEFAULTS[type] || {};
  const socksParsed = type === '4' && (rawNode.xray_use_json === '1' || rawNode.xray_use_json === true) && rawNode.xray_json
    ? parseSocks5XrayJson(rawNode.xray_json)
    : null;
  const wgParsed = type === '4' && (rawNode.xray_use_json === '1' || rawNode.xray_use_json === true) && rawNode.xray_json
    ? parseWireGuardXrayJson(rawNode.xray_json)
    : null;
  const xdriveParsed = type === '4' && (rawNode.xray_use_json === '1' || rawNode.xray_use_json === true) && rawNode.xray_json
    ? parseXdriveFromXrayJson(rawNode.xray_json)
    : null;
  const isSimpleSocks = Boolean(socksParsed && socksParsed.isSimple);
  const flag = isSimpleSocks
    ? 'socks5'
    : (wgParsed ? 'wireguard' : typeToProtocolFlag(type, { xray_prot: rawNode.xray_prot }));

  const base = createEmptyNodeForm(flag, opts);
  const boolKeys = new Set([
    'v2ray_use_json', 'v2ray_mux_enable', 'v2ray_network_security_ai',
    'v2ray_network_security_alpn_h3', 'v2ray_network_security_alpn_h2', 'v2ray_network_security_alpn_http',
    'xray_use_json', 'xray_network_security_ai', 'xray_network_security_alpn_h3',
    'xray_network_security_alpn_h2', 'xray_network_security_alpn_http', 'xray_show',
    'trojan_ai', 'trojan_alpn_h3', 'trojan_alpn_h2', 'trojan_alpn_http', 'trojan_tfo',
    'hy2_ai', 'hy2_tfo', 'anytls_ai',
  ]);

  base.id = String(rawNode.id || rawNode.node || '');
  base.type = type;
  base.flag = flag;

  for (const key of Object.keys(base)) {
    if (key === 'flag' || key === 'type' || key === 'xdrive') continue;
    if (rawNode[key] !== undefined && rawNode[key] !== null) {
      if (boolKeys.has(key)) {
        base[key] = rawNode[key] === true || rawNode[key] === '1' || rawNode[key] === 1;
      } else {
        let val = String(rawNode[key]);
        if ((val === '') && Object.prototype.hasOwnProperty.call(defaults, key)) {
          val = String(defaults[key]);
        }
        if ((key === 'v2ray_network' || key === 'xray_network') && val.toLowerCase() === 'raw') {
          val = 'tcp';
        }
        base[key] = val;
      }
    } else if (Object.prototype.hasOwnProperty.call(defaults, key)) {
      if (boolKeys.has(key)) base[key] = defaults[key] === '1';
      else base[key] = String(defaults[key]);
    }
  }

  // Preserve original mode verbatim when present (A1 invariant); fallback to type default if blank
  if (rawNode.mode !== undefined && rawNode.mode !== null && String(rawNode.mode) !== '') {
    base.mode = String(rawNode.mode);
  }

  if (isSimpleSocks && socksParsed) {
    base.socks_server = socksParsed.address;
    base.socks_port = socksParsed.port || '1080';
    base.socks_user = socksParsed.user || '';
    base.socks_pass = socksParsed.pass || '';
    base.xray_use_json = false;
    base.xray_prot = 'socks';
  } else if (wgParsed) {
    base.wg_server = wgParsed.server || String(rawNode.server || '');
    base.wg_port = wgParsed.port || String(rawNode.port || '51820');
    base.wg_secret_key = wgParsed.secretKey || '';
    base.wg_public_key = wgParsed.publicKey || '';
    base.wg_psk = wgParsed.psk || '';
    base.wg_address = wgParsed.address || '10.0.0.2/32';
    base.wg_reserved = wgParsed.reserved || '';
    base.wg_mtu = wgParsed.mtu || '';
    base.wg_keepalive = wgParsed.keepalive || '';
    base.wg_allowed_ips = wgParsed.allowedIPs || '';
    base.wg_remote_dns = wgParsed.remoteDns || '';
    base.wg_fm = wgParsed.fm || '';
    base.xray_use_json = !wgParsed.isSimple;
    base.xray_prot = 'wireguard';
  } else if (xdriveParsed) {
    Object.assign(base, xdriveParsed);
    base.xray_use_json = false;
  }

  return base;
}

/**
 * Full form validation returning `{ ok, error, normalized }` for both Add/Edit Modal and Account Settings.
 */
export function validateNodeForm(form, opts = {}) {
  const context = opts.context || 'modal'; // 'modal' | 'account'
  const pkgType = String(opts.pkgType || 'full').toLowerCase();
  const forEnable = Boolean(opts.forEnable);
  const flag = form.flag || typeToProtocolFlag(form.type, { xray_prot: form.xray_prot });

  if (context === 'modal') {
    if (flag !== 'chain' && !String(form.name || '').trim()) {
      return { ok: false, error: '节点别名不能为空！' };
    }
    if (String(form.mode || '') === '7' && !isProtocolShuntSupported(flag, form.ss_obfs, pkgType)) {
      return { ok: false, error: getProtocolShuntBlockMessage(flag, form.ss_obfs) };
    }
  }

  if (flag === 'shadowsocks' || flag === 'shadowsocksR') {
    if (!String(form.server || '').trim()) return { ok: false, error: '服务器地址不能为空！' };
    if (!String(form.port || '').trim()) return { ok: false, error: '服务器端口不能为空！' };
  }

  if (flag === 'v2ray') {
    const warns = computeProtocolWarnings(form, { includeAi: forEnable });
    if (warns.length) return { ok: false, error: warns[0] };
    if (form.v2ray_use_json) {
      const txt = String(form.v2ray_json || '').trim();
      if (!txt) return { ok: false, error: 'V2Ray JSON 配置不能为空！' };
      let parsed;
      try { parsed = JSON.parse(txt); } catch { return { ok: false, error: '输入的 V2Ray 配置不是标准 JSON 格式！' }; }
      if (!txt.includes('outbound') || !parsed || typeof parsed !== 'object') {
        return { ok: false, error: 'V2Ray JSON 配置缺少 outbound / outbounds 字段！' };
      }
    }
  }

  if (flag === 'xray') {
    const isXdrive = !form.xray_use_json && form.xray_network === 'xdrive';
    if (isXdrive) {
      const built = buildXdriveXrayJson(form);
      const sec = String(form.xray_network_security || 'none');
      if (sec && sec !== 'tls' && sec !== 'none') return { ok: false, error: XDRIVE_SECURITY_HINT };
      if (!String(form.server || '').trim() || !String(form.port || '').trim() || !String(form.xray_uuid || '').trim() || !String(form.xray_encryption || '').trim() || form.xray_encryption === 'none' || String(form.xray_flow || '').trim()) {
        return { ok: false, error: 'XDRIVE 需要 VLESS 服务端地址、端口、UUID 及服务端配套的 encryption，flow 请留空。' };
      }
      try {
        const parsed = JSON.parse(built);
        const ob = parsed.outbounds[0];
        const err = validateXdriveStorage(ob.streamSettings.xdriveSettings, ob.settings?.multiplex ?? ob.mux);
        if (err) return { ok: false, error: err };
      } catch {}
      return { ok: true, xdriveJson: built };
    }
    const warns = computeProtocolWarnings(form, { includeAi: forEnable });
    if (warns.length) return { ok: false, error: warns[0] };
    if (form.xray_use_json) {
      const txt = String(form.xray_json || '').trim();
      if (!txt) return { ok: false, error: 'Xray JSON 配置不能为空！' };
      let parsed;
      try { parsed = JSON.parse(txt); } catch { return { ok: false, error: '请输入有效的 Xray JSON！' }; }
      const ob = Array.isArray(parsed?.outbounds) ? parsed.outbounds[0] : parsed?.outbound;
      if (!ob || typeof ob !== 'object') return { ok: false, error: 'Xray JSON 需要包含 outbound / outbounds 配置！' };
      if (/"allowInsecure"\s*:\s*true/i.test(txt)) {
        return { ok: false, error: '自定义 JSON 中包含已移除的 allowInsecure: true，请改用正规证书或 pinnedPeerCertSha256。' };
      }
    } else {
      for (const [field, label] of [['xray_fm', 'FinalMask fm'], ['xray_xhttp_extra', 'XHTTP extra']]) {
        if (field === 'xray_xhttp_extra' && form.xray_network !== 'xhttp') continue;
        const txt = String(form[field] || '').trim();
        if (!txt) continue;
        try {
          const obj = JSON.parse(txt);
          if (!obj || typeof obj !== 'object' || Array.isArray(obj)) {
            return { ok: false, error: `${label} 必须是有效的 JSON 对象！` };
          }
        } catch {
          return { ok: false, error: `${label} 不是有效的 JSON 对象！` };
        }
      }
    }
  }

  if (flag === 'socks5') {
    if (context === 'account' && form.xray_use_json) {
      const txt = String(form.xray_json || '').trim();
      if (!txt) return { ok: false, error: 'Xray JSON 配置不能为空！' };
      try { JSON.parse(txt); } catch { return { ok: false, error: '请输入有效的 Xray JSON！' }; }
    } else {
      const built = buildSocks5XrayJson(form.socks_server, form.socks_port, form.socks_user, form.socks_pass);
      if (!built.ok) return { ok: false, error: built.error };
      return { ok: true, socksJson: built.json };
    }
  }

  if (flag === 'wireguard') {
    if (form.xray_use_json) {
      const txt = String(form.xray_json || '').trim();
      if (!txt) return { ok: false, error: 'WireGuard Xray JSON 配置不能为空！' };
      let parsed;
      try { parsed = JSON.parse(txt); } catch { return { ok: false, error: '请输入有效的 Xray JSON！' }; }
      const ob = Array.isArray(parsed?.outbounds) ? parsed.outbounds[0] : parsed?.outbound;
      if (!ob || String(ob.protocol || '').toLowerCase() !== 'wireguard') {
        return { ok: false, error: 'WireGuard JSON 出站需包含 protocol: "wireguard"。' };
      }
      const wgP = parseWireGuardXrayJson(txt);
      return {
        ok: true,
        wireguardJson: txt,
        wireguardServer: wgP?.server || '',
        wireguardPort: wgP?.port || '',
      };
    } else {
      const built = buildWireGuardXrayJson(form);
      if (!built.ok) return { ok: false, error: built.error };
      return {
        ok: true,
        wireguardJson: built.json,
        wireguardServer: built.server,
        wireguardPort: built.port,
      };
    }
  }

  if (flag === 'trojan' && forEnable && form.trojan_ai) {
    return { ok: false, error: ALLOW_INSECURE_NOTICE };
  }

  if (flag === 'tuic') {
    const txt = String(form.tuic_json || '').trim();
    if (!txt) return { ok: false, error: '请填写有效的 TUIC 客户端 JSON！' };
    let cfg;
    try { cfg = JSON.parse(txt); } catch { return { ok: false, error: '请填写有效的 TUIC 客户端 JSON！' }; }
    const srv = cfg?.server ?? cfg?.relay?.server;
    if (typeof srv !== 'string' || !srv.trim()) {
      return { ok: false, error: '请填写 TUIC 服务器地址和端口（2.x 使用顶层 server，旧节点使用 relay.server）。' };
    }
    const tls = { ...(cfg.relay || {}), ...(cfg.tls || {}) };
    if (tls.ech_config_list && tls.disable_sni) {
      return { ok: false, error: 'ECH 需要发送 SNI，请关闭 disable_sni。' };
    }
    if (cfg.backend?.mode === 'quiche' && (tls.disable_sni || tls.disable_native_certs || (Array.isArray(tls.certificates) && tls.certificates.length))) {
      return { ok: false, error: 'Quiche 使用系统信任库。自定义 CA、disable_sni 和 disable_native_certs 需要 Quinn。' };
    }
  }

  if (flag === 'hysteria2') {
    if (forEnable && form.hy2_ai) return { ok: false, error: ALLOW_INSECURE_NOTICE };
    const norm = normalizeHy2Ports(form.hy2_port, form.hy2_hop_interval);
    if (!norm.ok) return { ok: false, error: norm.error };
    if (String(form.hy2_fm || '').trim()) {
      try {
        const obj = JSON.parse(form.hy2_fm);
        if (!obj || typeof obj !== 'object' || Array.isArray(obj)) {
          return { ok: false, error: 'Hysteria2 FinalMask 必须是有效的 JSON 对象！' };
        }
      } catch {
        return { ok: false, error: 'Hysteria2 FinalMask 不是有效的 JSON 对象！' };
      }
    }
    return { ok: true, normalizedHy2: norm };
  }

  if (flag === 'anytls') {
    const rawPcs = String(form.anytls_pcs || '').trim();
    if (rawPcs) {
      const parts = rawPcs.split(/[,;\n]+/).map((s) => s.trim()).filter(Boolean);
      const bad = parts.find((p) => {
        const cleaned = p.replace(/^sha256[:/]/i, '').replace(/[:\-\s]/g, '');
        return !/^[0-9a-fA-F]{64}$/.test(cleaned);
      });
      if (bad) {
        return { ok: false, error: 'AnyTLS pinnedPeerCertSha256 格式无效，需为 64 位十六进制 SHA-256 指纹（支持冒号分隔或逗号多指纹）。' };
      }
    }
  }

  if (flag === 'mieru') {
    const srv = String(form.mieru_server || '').trim();
    if (!srv) return { ok: false, error: 'Mieru 服务器地址不能为空！' };
    const normPort = normalizeMieruPortOrRange(form.mieru_port);
    if (!normPort.ok) return { ok: false, error: normPort.error };
    const transport = String(form.mieru_transport || 'TCP').trim().toUpperCase();
    if (transport !== 'TCP' && transport !== 'UDP') {
      return { ok: false, error: 'Mieru 传输协议仅支持 TCP 或 UDP。' };
    }
    const user = String(form.mieru_user || '').trim();
    const pass = String(form.mieru_pass || '').trim();
    if (!user) return { ok: false, error: 'Mieru 用户名不能为空！' };
    if (!pass) return { ok: false, error: 'Mieru 密码不能为空！' };
    const utf8Len = (str) => (typeof TextEncoder !== 'undefined' ? new TextEncoder().encode(str).length : Buffer.byteLength(str, 'utf8'));
    if (utf8Len(user) > 64) return { ok: false, error: 'Mieru 用户名长度不能超过 64 字节。' };
    if (utf8Len(pass) > 64) return { ok: false, error: 'Mieru 密码长度不能超过 64 字节。' };
    const mtuRaw = String(form.mieru_mtu ?? '').trim();
    let mtuNorm = '';
    if (mtuRaw) {
      if (!/^\d+$/.test(mtuRaw) || Number(mtuRaw) < 1280 || Number(mtuRaw) > 1500) {
        return { ok: false, error: 'Mieru MTU 需填写 1280–1500 的整数，或留空使用默认值 (1400)。' };
      }
      mtuNorm = String(Number(mtuRaw));
    }
    const mux = String(form.mieru_mux || 'MULTIPLEXING_LOW').trim();
    const hs = String(form.mieru_handshake || 'HANDSHAKE_STANDARD').trim();
    const tp = String(form.mieru_tp || '').trim();
    if (tp && !/^[A-Za-z0-9+/_=-]+$/.test(tp)) {
      return { ok: false, error: 'Mieru 流量特征 (traffic-pattern) 需为 Base64 编码字符串，或留空。' };
    }
    return {
      ok: true,
      normalizedMieru: { port: normPort.port, transport, mux, handshake: hs, mtu: mtuNorm, tp },
    };
  }

  if (flag === 'chain') {
    if (!String(form.chain_relay_id || '').trim() || !String(form.chain_landing_id || '').trim()) {
      return { ok: false, error: '请选择前置（中转）节点和落地（出口）节点！' };
    }
    if (String(form.chain_relay_id) === String(form.chain_landing_id)) {
      return { ok: false, error: '前置节点与落地节点不能相同！' };
    }
  }

  return { ok: true };
}

// ---------------------------------------------------------------------------
// Single Share-Link URI Quick Parser (ss / ssr / vmess / vless / trojan / hy2 / anytls / tuic / socks5)
// ---------------------------------------------------------------------------

function parseQuery(qs) {
  const out = {};
  for (const part of String(qs || '').split('&')) {
    if (!part) continue;
    const eq = part.indexOf('=');
    const k = safeDecodeUri(eq >= 0 ? part.slice(0, eq) : part).toLowerCase();
    const v = eq >= 0 ? safeDecodeUri(part.slice(eq + 1)) : '';
    if (k) out[k] = v;
  }
  return out;
}

function decodeBase64ToBytes(raw) {
  const s = String(raw || '').trim();
  if (!s) return null;
  try {
    let norm = s.replace(/-/g, '+').replace(/_/g, '/');
    while (norm.length % 4 !== 0) norm += '=';
    if (typeof atob === 'function') {
      const bin = atob(norm);
      return Uint8Array.from(bin, (c) => c.charCodeAt(0));
    }
    return new Uint8Array(Buffer.from(norm, 'base64'));
  } catch {
    return null;
  }
}

function encodeBytesToBase64(bytes) {
  if (!bytes || !bytes.length) return '';
  if (typeof btoa === 'function') {
    let bin = '';
    for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
    return btoa(bin);
  }
  return Buffer.from(bytes).toString('base64');
}

function readProtoFields(buf) {
  const fields = [];
  let i = 0;
  const readVarint = () => {
    let val = 0n;
    let shift = 0n;
    while (i < buf.length) {
      const b = buf[i++];
      val |= BigInt(b & 0x7f) << shift;
      if ((b & 0x80) === 0) return Number(val);
      shift += 7n;
      if (shift > 63n) return null;
    }
    return null;
  };
  while (i < buf.length) {
    const tag = readVarint();
    if (tag === null) return null;
    const num = tag >>> 3;
    const wire = tag & 7;
    if (wire === 0) {
      const v = readVarint();
      if (v === null) return null;
      fields.push({ num, wire, val: v });
    } else if (wire === 2) {
      const len = readVarint();
      if (len === null || len < 0 || i + len > buf.length) return null;
      fields.push({ num, wire, bytes: buf.slice(i, i + len) });
      i += len;
    } else if (wire === 1) {
      if (i + 8 > buf.length) return null;
      i += 8;
    } else if (wire === 5) {
      if (i + 4 > buf.length) return null;
      i += 4;
    } else {
      return null;
    }
  }
  return fields;
}

function normMieruMux(raw) {
  const s = String(raw || '').trim().toUpperCase();
  if (!s) return 'MULTIPLEXING_LOW';
  if (s === 'MULTIPLEXING_OFF' || s === 'OFF' || s === 'NONE' || s === '1') return 'MULTIPLEXING_OFF';
  if (s === 'MULTIPLEXING_LOW' || s === 'LOW' || s === '2') return 'MULTIPLEXING_LOW';
  if (s === 'MULTIPLEXING_MIDDLE' || s === 'MIDDLE' || s === 'MEDIUM' || s === '3') return 'MULTIPLEXING_MIDDLE';
  if (s === 'MULTIPLEXING_HIGH' || s === 'HIGH' || s === '4') return 'MULTIPLEXING_HIGH';
  return 'MULTIPLEXING_LOW';
}

function normMieruHandshake(raw) {
  const s = String(raw || '').trim().toUpperCase();
  if (!s) return 'HANDSHAKE_STANDARD';
  if (s === 'HANDSHAKE_NO_WAIT' || s === 'NO_WAIT' || s === 'NOWAIT' || s === '2') return 'HANDSHAKE_NO_WAIT';
  return 'HANDSHAKE_STANDARD';
}

function parseMieruQueryList(qs) {
  const out = {};
  const ports = [];
  const protocols = [];
  for (const part of String(qs || '').split('&')) {
    if (!part) continue;
    const eq = part.indexOf('=');
    const k = safeDecodeUri(eq >= 0 ? part.slice(0, eq) : part).toLowerCase();
    const v = eq >= 0 ? safeDecodeUri(part.slice(eq + 1)) : '';
    if (!k) continue;
    if (k === 'port') ports.push(v);
    else if (k === 'protocol' || k === 'transport') protocols.push(v);
    out[k] = v;
  }
  return { q: out, ports, protocols };
}

function parseMieruProtobufUri(b64Part, nameHint, opts) {
  const bytes = decodeBase64ToBytes(b64Part);
  if (!bytes || !bytes.length) return null;
  const top = readProtoFields(bytes);
  if (!top) return null;
  const td = new TextDecoder();
  let activeProfile = '';
  const rawProfiles = [];
  for (const f of top) {
    if (f.num === 1 && f.wire === 2) rawProfiles.push(f.bytes);
    else if (f.num === 2 && f.wire === 2) activeProfile = td.decode(f.bytes);
  }
  if (!rawProfiles.length) return null;
  let chosen = null;
  for (const pb of rawProfiles) {
    const pf = readProtoFields(pb);
    if (!pf) continue;
    let pName = '';
    for (const f of pf) {
      if (f.num === 1 && f.wire === 2) pName = td.decode(f.bytes);
    }
    if (!chosen || (activeProfile && pName === activeProfile)) {
      chosen = { pf, pName };
      if (activeProfile && pName === activeProfile) break;
    }
  }
  if (!chosen) return null;
  let user = '', pass = '', host = '', port = '', transport = 'TCP';
  let mtu = '', mux = 'MULTIPLEXING_LOW', hs = 'HANDSHAKE_STANDARD', tp = '';
  for (const f of chosen.pf) {
    if (f.num === 2 && f.wire === 2) {
      const uf = readProtoFields(f.bytes) || [];
      for (const u of uf) {
        if (u.num === 1 && u.wire === 2) user = td.decode(u.bytes);
        else if (u.num === 2 && u.wire === 2) pass = td.decode(u.bytes);
      }
    } else if (f.num === 3 && f.wire === 2 && !host) {
      const sf = readProtoFields(f.bytes) || [];
      let ipAddr = '', domain = '';
      for (const s of sf) {
        if (s.num === 1 && s.wire === 2) ipAddr = td.decode(s.bytes);
        else if (s.num === 2 && s.wire === 2) domain = td.decode(s.bytes);
        else if (s.num === 3 && s.wire === 2 && !port) {
          const bf = readProtoFields(s.bytes) || [];
          let bPort = 0, bProto = 1, bRange = '';
          for (const b of bf) {
            if (b.num === 1 && b.wire === 0) bPort = b.val;
            else if (b.num === 2 && b.wire === 0) bProto = b.val;
            else if (b.num === 3 && b.wire === 2) bRange = td.decode(b.bytes);
          }
          if (bRange) port = bRange;
          else if (bPort > 0 && bPort <= 65535) port = String(bPort);
          transport = bProto === 2 ? 'UDP' : 'TCP';
        }
      }
      host = domain || ipAddr;
    } else if (f.num === 4 && f.wire === 0 && f.val >= 1280 && f.val <= 1500) {
      mtu = String(f.val);
    } else if (f.num === 5 && f.wire === 2) {
      const mf = readProtoFields(f.bytes) || [];
      for (const m of mf) {
        if (m.num === 1 && m.wire === 0) mux = normMieruMux(String(m.val));
      }
    } else if (f.num === 6 && f.wire === 0) {
      hs = normMieruHandshake(String(f.val));
    } else if (f.num === 7 && f.wire === 2 && f.bytes.length) {
      tp = encodeBytesToBase64(f.bytes);
    }
  }
  const normPort = normalizeMieruPortOrRange(port);
  if (!host || !user || !pass || !normPort.ok) return null;
  const form = createEmptyNodeForm('mieru', opts);
  form.name = formatImportedNodeName(nameHint || chosen.pName, `Mieru-${host}`);
  form.mieru_server = host;
  form.mieru_port = normPort.port;
  form.mieru_transport = transport;
  form.mieru_user = user;
  form.mieru_pass = pass;
  form.mieru_mux = mux;
  form.mieru_handshake = hs;
  form.mieru_mtu = mtu;
  form.mieru_tp = tp;
  return { ok: true, form, summary: `Mieru · ${host}:${normPort.port} (${transport})` };
}

export function parseShareUriToNodeForm(rawText, opts = {}) {
  const text = String(rawText || '').trim();
  if (!text) return { ok: false, error: '请先粘贴节点分享链接。' };

  // 1. SOCKS5 / ip:port:user:pass
  if (/^socks5?:\/\//i.test(text) || (!text.includes('://') && text.includes(':'))) {
    const s = parseSocks5QuickString(text);
    if (s) {
      const f = createEmptyNodeForm('socks5', opts);
      f.name = formatImportedNodeName(s.name, `SOCKS5-${s.address}`);
      f.socks_server = s.address;
      f.socks_port = s.port;
      f.socks_user = s.user || '';
      f.socks_pass = s.pass || '';
      return { ok: true, form: f, summary: `SOCKS5 · ${s.address}:${s.port}` };
    }
  }

  // 2. VMess (`vmess://<base64-json>`)
  if (/^vmess:\/\//i.test(text)) {
    const dec = decodeBase64Flexible(text.slice(8).trim());
    if (!dec) return { ok: false, error: 'VMess 链接 Base64 解码失败。' };
    let cfg;
    try { cfg = JSON.parse(dec); } catch { return { ok: false, error: 'VMess 链接不是有效的 JSON。' }; }
    const f = createEmptyNodeForm('v2ray', opts);
    f.name = formatImportedNodeName(cfg.ps || cfg.name, String(cfg.add || ''));
    f.server = String(cfg.add || '');
    f.port = String(cfg.port || '443');
    f.v2ray_uuid = String(cfg.id || '');
    f.v2ray_alterid = String(cfg.aid ?? '0');
    f.v2ray_security = String(cfg.scy || 'auto');
    const net = String(cfg.net || 'tcp').toLowerCase();
    f.v2ray_network = net === 'raw' ? 'tcp' : net;
    if (f.v2ray_network === 'tcp') f.v2ray_headtype_tcp = String(cfg.type || 'none');
    if (f.v2ray_network === 'kcp') f.v2ray_headtype_kcp = String(cfg.type || 'none');
    if (f.v2ray_network === 'grpc') f.v2ray_grpc_mode = String(cfg.type || 'multi');
    f.v2ray_network_host = String(cfg.host || '');
    f.v2ray_network_path = String(cfg.path || '');
    f.v2ray_network_security = String(cfg.tls || 'none') === 'tls' ? 'tls' : 'none';
    f.v2ray_network_security_sni = String(cfg.sni || cfg.host || '');
    const alpn = String(cfg.alpn || '').toLowerCase();
    f.v2ray_network_security_alpn_h3 = alpn.includes('h3');
    f.v2ray_network_security_alpn_h2 = alpn.includes('h2');
    f.v2ray_network_security_alpn_http = alpn.includes('http/1.1');
    return { ok: true, form: f, summary: `VMess · ${f.server}:${f.port}` };
  }

  // 3. VLESS (`vless://uuid@host:port?params#name`)
  if (/^vless:\/\//i.test(text)) {
    let body = text.slice(8);
    let name = '';
    const hi = body.indexOf('#');
    if (hi >= 0) { name = safeDecodeUri(body.slice(hi + 1)); body = body.slice(0, hi); }
    let q = {};
    const qi = body.indexOf('?');
    if (qi >= 0) { q = parseQuery(body.slice(qi + 1)); body = body.slice(0, qi); }
    const ai = body.indexOf('@');
    if (ai < 0) return { ok: false, error: 'VLESS 链接缺少 @ 分隔符。' };
    const uuid = safeDecodeUri(body.slice(0, ai));
    const hp = splitHostPort(body.slice(ai + 1).replace(/\/+$/, ''));
    if (!hp) return { ok: false, error: 'VLESS 服务器地址或端口无效。' };
    const f = createEmptyNodeForm('xray', opts);
    f.name = formatImportedNodeName(name, `VLESS-${hp.address}`);
    f.server = hp.address;
    f.port = hp.port;
    f.xray_uuid = uuid;
    f.xray_encryption = q.encryption || 'none';
    f.xray_flow = q.flow || '';
    const net = (q.type || 'tcp').toLowerCase();
    f.xray_network = net === 'raw' ? 'tcp' : net;
    if (f.xray_network === 'tcp') f.xray_headtype_tcp = q.headertype || 'none';
    if (f.xray_network === 'grpc') {
      f.xray_grpc_mode = q.mode || 'gun';
      f.xray_grpc_authority = q.authority || '';
      f.xray_network_path = q.servicename || q.path || '';
    } else {
      f.xray_network_path = q.path || '';
    }
    if (f.xray_network === 'xhttp') {
      f.xray_xhttp_mode = q.mode || 'auto';
      if (q.extra) f.xray_xhttp_extra = q.extra;
    }
    if (q.fm) f.xray_fm = q.fm;
    f.xray_network_host = q.host || '';
    f.xray_network_security = (q.security || 'none').toLowerCase();
    f.xray_network_security_sni = q.sni || '';
    f.xray_fingerprint = q.fp || '';
    f.xray_publickey = q.pbk || '';
    f.xray_shortid = q.sid || '';
    f.xray_spiderx = q.spx || '';
    f.xray_pcs = q.pcs || '';
    f.xray_vcn = q.vcn || '';
    f.xray_network_security_ai = q.allowinsecure === '1' || q.insecure === '1';
    const alpn = (q.alpn || '').toLowerCase();
    f.xray_network_security_alpn_h3 = alpn.includes('h3');
    f.xray_network_security_alpn_h2 = alpn.includes('h2');
    f.xray_network_security_alpn_http = alpn.includes('http/1.1');
    return { ok: true, form: f, summary: `VLESS · ${hp.address}:${hp.port}` };
  }

  // 4. Trojan (`trojan://pass@host:port?params#name`)
  if (/^trojan:\/\//i.test(text)) {
    let body = text.slice(9);
    let name = '';
    const hi = body.indexOf('#');
    if (hi >= 0) { name = safeDecodeUri(body.slice(hi + 1)); body = body.slice(0, hi); }
    let q = {};
    const qi = body.indexOf('?');
    if (qi >= 0) { q = parseQuery(body.slice(qi + 1)); body = body.slice(0, qi); }
    const ai = body.lastIndexOf('@');
    if (ai < 0) return { ok: false, error: 'Trojan 链接格式无效。' };
    const pass = safeDecodeUri(body.slice(0, ai));
    const hp = splitHostPort(body.slice(ai + 1).replace(/\/+$/, ''));
    if (!hp) return { ok: false, error: 'Trojan 服务器地址或端口无效。' };
    const f = createEmptyNodeForm('trojan', opts);
    f.name = formatImportedNodeName(name, `Trojan-${hp.address}`);
    f.server = hp.address;
    f.port = hp.port;
    f.trojan_uuid = pass;
    f.trojan_sni = q.sni || q.peer || '';
    f.trojan_ai = q.allowinsecure === '1' || q.insecure === '1';
    f.trojan_pcs = q.pcs || '';
    f.trojan_vcn = q.vcn || '';
    f.trojan_tfo = q.tfo === '1';
    const alpn = (q.alpn || '').toLowerCase();
    f.trojan_alpn_h3 = alpn.includes('h3');
    f.trojan_alpn_h2 = alpn.includes('h2');
    f.trojan_alpn_http = alpn.includes('http/1.1');
    return { ok: true, form: f, summary: `Trojan · ${hp.address}:${hp.port}` };
  }

  // 5. Hysteria2 (`hysteria2://` or `hy2://`)
  if (/^(?:hysteria2|hy2):\/\//i.test(text)) {
    let body = text.replace(/^(?:hysteria2|hy2):\/\//i, '');
    let name = '';
    const hi = body.indexOf('#');
    if (hi >= 0) { name = safeDecodeUri(body.slice(hi + 1)); body = body.slice(0, hi); }
    let q = {};
    const qi = body.indexOf('?');
    if (qi >= 0) { q = parseQuery(body.slice(qi + 1)); body = body.slice(0, qi); }
    const ai = body.lastIndexOf('@');
    if (ai < 0) return { ok: false, error: 'Hysteria2 链接格式无效。' };
    const pass = safeDecodeUri(body.slice(0, ai));
    const hpRaw = body.slice(ai + 1).replace(/\/+$/, '');
    const hp = splitHostPort(hpRaw) || { address: hpRaw.replace(/^\[|\]$/g, ''), port: '443' };
    const f = createEmptyNodeForm('hysteria2', opts);
    f.name = formatImportedNodeName(name, `Hy2-${hp.address}`);
    f.hy2_server = hp.address;
    f.hy2_port = q.mport ? q.mport.replace(/:/g, '-') : hp.port;
    f.hy2_pass = pass;
    f.hy2_sni = q.sni || '';
    f.hy2_ai = q.insecure === '1' || q.allowinsecure === '1';
    if (q.obfs && q.obfs.toLowerCase() === 'salamander') {
      f.hy2_obfs = '1';
      f.hy2_obfs_pass = q['obfs-password'] || '';
    }
    if (q.pinsha256) f.hy2_pcs = q.pinsha256;
    if (q.hopinterval) f.hy2_hop_interval = String(q.hopinterval).replace(/s$/i, '');
    return { ok: true, form: f, summary: `Hysteria2 · ${f.hy2_server}:${f.hy2_port}` };
  }

  // 6. AnyTLS (`anytls://pass@host:port?sni=...&insecure=1#name`)
  if (/^anytls:\/\//i.test(text)) {
    let body = text.slice(9);
    let name = '';
    const hi = body.indexOf('#');
    if (hi >= 0) { name = safeDecodeUri(body.slice(hi + 1)); body = body.slice(0, hi); }
    let q = {};
    const qi = body.indexOf('?');
    if (qi >= 0) { q = parseQuery(body.slice(qi + 1)); body = body.slice(0, qi); }
    const ai = body.lastIndexOf('@');
    if (ai < 0) return { ok: false, error: 'AnyTLS 链接格式无效。' };
    const pass = safeDecodeUri(body.slice(0, ai));
    const hp = splitHostPort(body.slice(ai + 1).replace(/\/+$/, ''));
    if (!hp) return { ok: false, error: 'AnyTLS 服务器地址或端口无效。' };
    const f = createEmptyNodeForm('anytls', opts);
    f.name = formatImportedNodeName(name, `AnyTLS-${hp.address}`);
    f.anytls_server = hp.address;
    f.anytls_port = hp.port;
    f.anytls_pass = pass;
    f.anytls_sni = q.sni || q.peer || '';
    const pcsCandidate = q.pcs || q.hpkp || q.pinsha256 || (q.fingerprint && /^[0-9a-fA-F:\-\s]{64,}$/.test(q.fingerprint) ? q.fingerprint : '');
    f.anytls_pcs = pcsCandidate || '';
    f.anytls_ai = q.insecure === '1' || q.allowinsecure === '1' || q.allow_insecure === '1' || q['skip-cert-verify'] === '1' || q.skip_cert_verify === '1';
    return { ok: true, form: f, summary: `AnyTLS · ${hp.address}:${hp.port}` };
  }

  // 7. Shadowsocks (`ss://base64(method:pass)@host:port#name` or `ss://base64(method:pass@host:port)#name`)
  if (/^ss:\/\//i.test(text)) {
    let body = text.slice(5);
    let name = '';
    const hi = body.indexOf('#');
    if (hi >= 0) { name = safeDecodeUri(body.slice(hi + 1)); body = body.slice(0, hi); }
    let q = {};
    const qi = body.indexOf('?');
    if (qi >= 0) { q = parseQuery(body.slice(qi + 1)); body = body.slice(0, qi); }
    let method = '', password = '', hp = null;
    if (body.includes('@')) {
      const ai = body.lastIndexOf('@');
      const userInfo = body.slice(0, ai);
      const dec = userInfo.includes(':') ? safeDecodeUri(userInfo) : (decodeBase64Flexible(userInfo) || safeDecodeUri(userInfo));
      const c = dec.indexOf(':');
      if (c < 0) return { ok: false, error: 'SS 链接加密方式/密码格式无效。' };
      method = dec.slice(0, c);
      password = dec.slice(c + 1);
      hp = splitHostPort(body.slice(ai + 1).replace(/\/+$/, ''));
    } else {
      const dec = decodeBase64Flexible(body);
      if (!dec || !dec.includes('@')) return { ok: false, error: 'SS Base64 链接格式无效。' };
      const ai = dec.lastIndexOf('@');
      const auth = dec.slice(0, ai);
      const c = auth.indexOf(':');
      if (c < 0) return { ok: false, error: 'SS 认证信息无效。' };
      method = auth.slice(0, c);
      password = auth.slice(c + 1);
      hp = splitHostPort(dec.slice(ai + 1).replace(/\/+$/, ''));
    }
    if (!hp) return { ok: false, error: 'SS 服务器地址或端口无效。' };
    const f = createEmptyNodeForm('shadowsocks', opts);
    f.name = formatImportedNodeName(name, `SS-${hp.address}`);
    f.server = hp.address;
    f.port = hp.port;
    f.method = method;
    f.password = password;
    if (q.plugin && q.plugin.includes('obfs')) {
      const om = /obfs=(http|tls)/i.exec(q.plugin);
      const hm = /obfs-host=([^;]+)/i.exec(q.plugin);
      if (om) f.ss_obfs = om[1].toLowerCase();
      if (hm) f.ss_obfs_host = hm[1];
    }
    if (f.ss_obfs === 'tls' && f.mode === '7') f.mode = '2';
    return { ok: true, form: f, summary: `SS · ${hp.address}:${hp.port}` };
  }

  // 8. ShadowsocksR (`ssr://<base64>`)
  if (/^ssr:\/\//i.test(text)) {
    const dec = decodeBase64Flexible(text.slice(6).trim());
    if (!dec) return { ok: false, error: 'SSR 链接 Base64 解码失败。' };
    const [mainPart, paramPart = ''] = dec.split('/?');
    const parts = mainPart.split(':');
    if (parts.length < 6) return { ok: false, error: 'SSR 链接字段不完整。' };
    const passDec = decodeBase64Flexible(parts[5]) ?? parts[5];
    const q = parseQuery(paramPart);
    const f = createEmptyNodeForm('shadowsocksR', opts);
    f.server = parts[0];
    f.port = parts[1];
    f.rss_protocol = parts[2] || 'origin';
    f.method = parts[3] || 'aes-256-cfb';
    f.rss_obfs = parts[4] || 'plain';
    f.password = passDec;
    f.rss_obfs_param = q.obfsparam ? (decodeBase64Flexible(q.obfsparam) || '') : '';
    f.rss_protocol_param = q.protoparam ? (decodeBase64Flexible(q.protoparam) || '') : '';
    f.name = formatImportedNodeName(q.remarks ? (decodeBase64Flexible(q.remarks) || '') : '', `SSR-${f.server}`);
    return { ok: true, form: f, summary: `SSR · ${f.server}:${f.port}` };
  }

  // 9. TUIC (`tuic://uuid:pass@host:port?sni=...&congestion_control=bbr&alpn=h3#name`)
  if (/^tuic:\/\//i.test(text)) {
    if (String(opts.pkgType || 'full').toLowerCase() === 'lite') {
      return { ok: false, error: '当前 Lite 版本不支持 TUIC 协议。' };
    }
    let body = text.slice(7);
    let name = '';
    const hi = body.indexOf('#');
    if (hi >= 0) { name = safeDecodeUri(body.slice(hi + 1)); body = body.slice(0, hi); }
    let q = {};
    const qi = body.indexOf('?');
    if (qi >= 0) { q = parseQuery(body.slice(qi + 1)); body = body.slice(0, qi); }
    const ai = body.lastIndexOf('@');
    if (ai < 0) return { ok: false, error: 'TUIC 链接格式无效。' };
    const auth = body.slice(0, ai);
    const ci = auth.indexOf(':');
    const uuid = safeDecodeUri(ci >= 0 ? auth.slice(0, ci) : auth);
    const pass = safeDecodeUri(ci >= 0 ? auth.slice(ci + 1) : '');
    const hp = splitHostPort(body.slice(ai + 1).replace(/\/+$/, ''));
    if (!hp) return { ok: false, error: 'TUIC 服务器地址或端口无效。' };
    const f = createEmptyNodeForm('tuic', opts);
    f.name = formatImportedNodeName(name, `TUIC-${hp.address}`);
    const alpn = q.alpn ? q.alpn.split(',').map((x) => x.trim()).filter(Boolean) : ['h3'];
    f.tuic_json = JSON.stringify({
      server: `${hp.address}:${hp.port}`,
      uuid,
      password: pass,
      udp_relay_mode: q.udp_relay_mode || 'native',
      zero_rtt_handshake: q.zero_rtt_handshake === '1' || q.zero_rtt_handshake === 'true',
      tls: {
        sni: q.sni || hp.address,
        alpn,
        ...(q.disable_sni === '1' ? { disable_sni: true } : {}),
      },
      backend: {
        mode: 'quinn',
        quinn: { congestion_control: { controller: q.congestion_control || 'bbr' } },
      },
      log_level: 'warn',
    }, null, 2);
    return { ok: true, form: f, summary: `TUIC · ${hp.address}:${hp.port}` };
  }

  // 10. Mieru (`mierus://user:pass@host?port=...&protocol=...#name` or `mieru://<base64-protobuf>`)
  if (/^mierus?:\/\//i.test(text)) {
    const isMieruBare = /^mieru:\/\//i.test(text);
    let body = text.replace(/^mierus?:\/\//i, '');
    let name = '';
    const hi = body.indexOf('#');
    if (hi >= 0) { name = safeDecodeUri(body.slice(hi + 1)); body = body.slice(0, hi); }
    if (isMieruBare && !body.includes('@')) {
      const protoRes = parseMieruProtobufUri(body, name, opts);
      if (protoRes) return protoRes;
      return { ok: false, error: 'Mieru Protobuf 分享链接解析失败，请确认链接完整有效。' };
    }
    let q = {};
    let qPorts = [];
    let qProtos = [];
    const qi = body.indexOf('?');
    if (qi >= 0) {
      const parsedQ = parseMieruQueryList(body.slice(qi + 1));
      q = parsedQ.q;
      qPorts = parsedQ.ports;
      qProtos = parsedQ.protocols;
      body = body.slice(0, qi);
    }
    const ai = body.lastIndexOf('@');
    if (ai < 0) return { ok: false, error: 'Mieru 链接缺少 user:pass@ 认证段。' };
    const auth = body.slice(0, ai);
    const ci = auth.indexOf(':');
    if (ci < 0) return { ok: false, error: 'Mieru 链接认证段格式需为 username:password。' };
    const user = safeDecodeUri(auth.slice(0, ci));
    const pass = safeDecodeUri(auth.slice(ci + 1));
    const hostPortRaw = body.slice(ai + 1).replace(/\/+$/, '');
    let host = '';
    let portStr = qPorts[0] || '';
    const hp = splitHostPort(hostPortRaw);
    if (hp) {
      host = hp.address;
      if (!portStr) portStr = hp.port;
    } else {
      host = hostPortRaw.replace(/^\[|\]$/g, '');
    }
    if (!host) return { ok: false, error: 'Mieru 服务器地址无效。' };
    const normPort = normalizeMieruPortOrRange(portStr);
    if (!normPort.ok) return { ok: false, error: normPort.error };
    const protoRaw = String(qProtos[0] || 'TCP').trim().toUpperCase();
    const transport = protoRaw === 'UDP' ? 'UDP' : 'TCP';
    const f = createEmptyNodeForm('mieru', opts);
    f.name = formatImportedNodeName(name || q.profile, `Mieru-${host}`);
    f.mieru_server = host;
    f.mieru_port = normPort.port;
    f.mieru_transport = transport;
    f.mieru_user = user;
    f.mieru_pass = pass;
    f.mieru_mux = normMieruMux(q.multiplexing || q.mux);
    f.mieru_handshake = normMieruHandshake(q['handshake-mode'] || q.handshake);
    if (q.mtu && /^\d+$/.test(q.mtu) && Number(q.mtu) >= 1280 && Number(q.mtu) <= 1500) {
      f.mieru_mtu = String(Number(q.mtu));
    }
    if (q['traffic-pattern'] || q.tp) f.mieru_tp = q['traffic-pattern'] || q.tp;
    return { ok: true, form: f, summary: `Mieru · ${host}:${normPort.port} (${transport})` };
  }

  // 11. WireGuard (`wireguard://` / `wg://` URI or official `[Interface]/[Peer]` .conf)
  if (/^(wireguard|wg):\/\//i.test(text)) {
    let body = text.replace(/^(wireguard|wg):\/\//i, '');
    let name = '';
    const hi = body.indexOf('#');
    if (hi >= 0) { name = safeDecodeUri(body.slice(hi + 1)); body = body.slice(0, hi); }
    let queryStr = '';
    const qi = body.indexOf('?');
    if (qi >= 0) { queryStr = body.slice(qi + 1); body = body.slice(0, qi); }
    const ql = {};
    if (queryStr) {
      for (const pair of queryStr.split('&')) {
        if (!pair) continue;
        const eq = pair.indexOf('=');
        const k = safeDecodeUri(eq >= 0 ? pair.slice(0, eq) : pair).trim().toLowerCase();
        const v = safeDecodeUri(eq >= 0 ? pair.slice(eq + 1) : '').trim();
        if (k) ql[k] = v;
      }
    }

    let secretKey = '';
    let hostPortRaw = body.replace(/\/+$/, '');
    const ai = hostPortRaw.lastIndexOf('@');
    if (ai >= 0) {
      secretKey = safeDecodeUri(hostPortRaw.slice(0, ai));
      hostPortRaw = hostPortRaw.slice(ai + 1);
    }
    if (!secretKey) secretKey = ql.secretkey || ql.privatekey || ql['private-key'] || '';
    const hp = splitHostPort(hostPortRaw);
    if (!hp) return { ok: false, error: 'WireGuard 链接缺少有效的 host:port。' };
    const publicKey = ql.publickey || ql['public-key'] || ql['peer-public-key'] || ql.pub || '';
    if (!secretKey || !publicKey) return { ok: false, error: 'WireGuard 链接缺少私钥或对端公钥 (publickey)。' };
    const resCheck = parseWireGuardReserved(ql.reserved || '');
    if (!resCheck.ok) return { ok: false, error: resCheck.error };

    const f = createEmptyNodeForm('wireguard', opts);
    f.name = formatImportedNodeName(name, `WireGuard-${hp.address}`);
    f.wg_server = hp.address;
    f.wg_port = hp.port;
    f.wg_secret_key = secretKey;
    f.wg_public_key = publicKey;
    f.wg_psk = ql.presharedkey || ql['pre-shared-key'] || ql.psk || '';
    const addrParts = [...splitWgCsv(ql.address || ql.ip || ql['local-address'] || ''), ...splitWgCsv(ql.ipv6 || '')];
    f.wg_address = addrParts.length ? addrParts.join(', ') : '10.0.0.2/32';
    f.wg_reserved = resCheck.text;
    f.wg_mtu = ql.mtu || '';
    f.wg_keepalive = ql.keepalive || ql['persistent-keepalive'] || ql.persistentkeepalive || '';
    f.wg_remote_dns = splitWgCsv(ql.dns || ql.remotedns || ql['remote-dns'] || '').join(', ');
    f.wg_allowed_ips = splitWgCsv(ql.allowedips || ql['allowed-ips'] || '').join(', ');
    if (ql.fm || ql.finalmask) f.wg_fm = ql.fm || ql.finalmask;
    return { ok: true, form: f, summary: `WireGuard · ${hp.address}:${hp.port}` };
  }

  const wgConf = parseWireGuardConf(text);
  if (wgConf) {
    const f = createEmptyNodeForm('wireguard', opts);
    f.name = formatImportedNodeName(wgConf.name);
    f.wg_server = wgConf.server;
    f.wg_port = wgConf.port;
    f.wg_secret_key = wgConf.secretKey;
    f.wg_public_key = wgConf.publicKey;
    f.wg_psk = wgConf.psk;
    f.wg_address = wgConf.address;
    f.wg_reserved = wgConf.reserved;
    f.wg_mtu = wgConf.mtu;
    f.wg_keepalive = wgConf.keepalive;
    f.wg_allowed_ips = wgConf.allowedIPs;
    f.wg_remote_dns = wgConf.remoteDns;
    return { ok: true, form: f, summary: `WireGuard .conf · ${wgConf.server}:${wgConf.port}` };
  }

  return { ok: false, error: '暂不支持的链接协议（支持 ss / ssr / vmess / vless / trojan / hy2 / anytls / mierus / mieru / wireguard / .conf / tuic / socks5）。' };
}
