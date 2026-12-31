// Pure, DOM-free node, SmartDNS, subscription, share-link, and webtest helpers
// extracted cleanly from legacy Module_shadowsocks.asp so Vue 3 components and
// Node offline tests share the exact same single source of truth.

import {
  Base64,
  base64_decode_utf8,
  base64_encode_utf8,
  compact_node_json,
  compare,
  format_node_json,
  isArray,
  trimStr,
} from './utils.js';
import { validateXdriveStorage } from '../shunt/node-form-schema.js';

export const ALLOW_INSECURE_NOTICE =
  '开启了已移除的允许不安全 / 跳过证书验证 (allowInsecure)。Xray-core 新版本已于 2026-06-01 彻底移除该不安全参数（此为 Xray-core 上游安全策略，并非 fancyss 插件故障）；请取消勾选“允许不安全 / 跳过证书验证”，升级服务端使用正规证书，或改用 pinnedPeerCertSha256 / verifyPeerCertByName。';

export const SMARTDNS_STORAGE_PREFIX = 'j1:';
export const SMARTDNS_GROUP_LIMIT = 16;
export const SMARTDNS_CUSTOM_LIMIT = 32;
export const SMARTDNS_LEGACY_MODE_MAP = { '4': '1', '5': '2', '6': '3' };
export const SMARTDNS_PROTO_LIST = ['udp', 'tcp', 'dot', 'doh', 'h3', 'doq'];

export const SMARTDNS_CACHE_DEFAULTS = {
  enable: 1,
  size: 4096,
  ttl_min: 0,
  ttl_max: 600,
  ttl_reply_max: 60,
  prefetch: 1,
  serve_expired: 1,
  serve_expired_ttl: 3600,
  serve_expired_reply_ttl: 3,
  persist: 0,
  checkpoint: 3600,
};

export const CHINADNS_CACHE_DEFAULTS = {
  enable: 1,
  size: 4096,
  ttl_min: 0,
  ttl_max: 600,
  nodata_ttl: 60,
  stale: 3600,
  refresh: 20,
  persist: 0,
  verdict_enable: 1,
  verdict_size: 4096,
  verdict_persist: 0,
};

export const LATENCY_FOREIGN_URLS = [
  'http://www.google.com/generate_204',
  'http://www.gstatic.com/generate_204',
  'http://connectivitycheck.gstatic.com/generate_204',
  'http://connectivitycheck.android.com/generate_204',
  'http://clients1.google.com/generate_204',
  'http://clients3.google.com/generate_204',
  'http://play.googleapis.com/generate_204',
  'http://www.youtube.com/generate_204',
  'http://cp.cloudflare.com/generate_204',
  'http://cp.cloudflare.com',
  'http://edge-http.microsoft.com/captiveportal/generate_204',
  'http://captive.v2ex.co/generate_204',
  'http://connectivity-check.ubuntu.com',
  'http://developer.google.cn/generate_204',
  'http://captive.apple.com',
  'http://captive.apple.com/hotspot-detect.html',
  'http://detectportal.firefox.com/success.txt',
  'http://nmcheck.gnome.org/check_network_status.txt',
  'http://networkcheck.kde.org',
  'http://www.msftconnecttest.com/connecttest.txt',
  'http://www.google.com',
  'http://www.google.com.hk',
  'http://www.google.com.tw',
];

export const LATENCY_CHINA_URLS = [
  'http://connectivitycheck.platform.hicloud.com/generate_204',
  'http://connectivitycheck.platform.hihonorcloud.com/generate_204',
  'http://connectivitycheck.cbg-app.huawei.com/generate_204',
  'http://connect.rom.miui.com/generate_204',
  'http://wifi.vivo.com.cn/generate_204',
  'http://conn1.oppomobile.com/generate_204',
  'http://conn2.oppomobile.com/generate_204',
  'http://connectivity.samsung.com.cn/generate_204',
  'http://www.qualcomm.cn/generate_204',
  'http://www.google.cn/generate_204',
  'http://developers.google.cn/generate_204',
  'http://g.cn/generate_204',
  'http://www.265.com/generate_204',
  'http://www.baidu.com',
  'http://www.sina.com',
  'http://www.weibo.com',
  'http://www.163.com',
  'http://www.apple.com/library/test/success.html',
  'http://www.msftconnecttest.com/connecttest.txt',
];

export const NODE_BOOL_FIELDS = [
  'v2ray_use_json', 'v2ray_mux_enable', 'v2ray_network_security_ai',
  'v2ray_network_security_alpn_h3', 'v2ray_network_security_alpn_h2', 'v2ray_network_security_alpn_http',
  'xray_use_json', 'xray_network_security_ai',
  'xray_network_security_alpn_h3', 'xray_network_security_alpn_h2', 'xray_network_security_alpn_http',
  'xray_show', 'trojan_ai', 'trojan_alpn_h3', 'trojan_alpn_h2', 'trojan_alpn_http', 'trojan_tfo',
  'hy2_ai', 'hy2_tfo', 'anytls_ai',
];

export const NODE_B64_FIELDS = ['password', 'naive_pass', 'v2ray_json', 'xray_json', 'tuic_json'];
export const NODE_RUNTIME_FIELDS = ['latency', 'ping'];

export const NODE_EMPTY_DEFAULT_FIELDS_BY_TYPE = {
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

export const NODE_STORAGE_COMMON_FIELDS = ['group', 'name', 'mode', 'type'];
export const NODE_STORAGE_FIELDS_BY_TYPE = {
  '0': ['server', 'port', 'method', 'password', 'ss_obfs', 'ss_obfs_host'],
  '1': ['server', 'port', 'method', 'password', 'rss_protocol', 'rss_protocol_param', 'rss_obfs', 'rss_obfs_param'],
  '3': [
    'server', 'port', 'v2ray_uuid', 'v2ray_alterid', 'v2ray_security', 'v2ray_network',
    'v2ray_headtype_tcp', 'v2ray_headtype_kcp', 'v2ray_kcp_seed', 'v2ray_headtype_quic',
    'v2ray_grpc_mode', 'v2ray_grpc_authority', 'v2ray_network_path', 'v2ray_network_host',
    'v2ray_network_security', 'v2ray_network_security_ai',
    'v2ray_network_security_alpn_h3', 'v2ray_network_security_alpn_h2', 'v2ray_network_security_alpn_http',
    'v2ray_network_security_sni', 'v2ray_mux_concurrency', 'v2ray_json', 'v2ray_use_json', 'v2ray_mux_enable',
  ],
  '4': [
    'server', 'port', 'xray_uuid', 'xray_alterid', 'xray_prot', 'xray_encryption', 'xray_flow', 'xray_network',
    'xray_headtype_tcp', 'xray_headtype_kcp', 'xray_kcp_seed', 'xray_headtype_quic',
    'xray_grpc_mode', 'xray_grpc_authority', 'xray_xhttp_mode', 'xray_xhttp_extra', 'xray_fm',
    'xray_network_path', 'xray_network_host', 'xray_network_security', 'xray_network_security_ai',
    'xray_network_security_alpn_h3', 'xray_network_security_alpn_h2', 'xray_network_security_alpn_http',
    'xray_network_security_sni', 'xray_pcs', 'xray_vcn', 'xray_fingerprint',
    'xray_publickey', 'xray_shortid', 'xray_spiderx', 'xray_show', 'xray_json', 'xray_use_json',
  ],
  '5': [
    'server', 'port', 'trojan_ai', 'trojan_alpn_h3', 'trojan_alpn_h2', 'trojan_alpn_http',
    'trojan_uuid', 'trojan_sni', 'trojan_pcs', 'trojan_vcn', 'trojan_tfo',
    'trojan_plugin', 'trojan_obfs', 'trojan_obfshost', 'trojan_obfsuri',
  ],
  '6': ['naive_prot', 'naive_server', 'naive_port', 'naive_user', 'naive_pass'],
  '7': ['tuic_json'],
  '8': [
    'hy2_server', 'hy2_port', 'hy2_hop_interval', 'hy2_pass', 'hy2_up', 'hy2_dl',
    'hy2_obfs', 'hy2_obfs_pass', 'hy2_sni', 'hy2_pcs', 'hy2_vcn', 'hy2_ai', 'hy2_tfo', 'hy2_cg', 'hy2_fm',
  ],
  '9': [
    'anytls_server', 'anytls_port', 'anytls_pass', 'anytls_sni', 'anytls_pcs',
    'anytls_no_reuse', 'anytls_dial_timeout', 'anytls_idle_check', 'anytls_idle_timeout', 'anytls_min_idle', 'anytls_ai',
  ],
  '10': ['chain_relay_id', 'chain_relay_identity', 'chain_landing_id', 'chain_landing_identity'],
  '11': ['mieru_server', 'mieru_port', 'mieru_transport', 'mieru_user', 'mieru_pass', 'mieru_mux', 'mieru_handshake', 'mieru_mtu', 'mieru_tp'],
};

export const NODE_FIELD_REWRITE_LIST = [
  'name', 'server', 'mode', 'port', 'password', 'method',
  'rss_protocol', 'rss_protocol_param', 'rss_obfs', 'rss_obfs_param', 'ss_obfs', 'ss_obfs_host', 'latency', 'group',
  'v2ray_uuid', 'v2ray_alterid', 'v2ray_security', 'v2ray_network', 'v2ray_headtype_tcp', 'v2ray_headtype_kcp',
  'v2ray_kcp_seed', 'v2ray_headtype_quic', 'v2ray_grpc_mode', 'v2ray_grpc_authority', 'v2ray_network_path',
  'v2ray_network_host', 'v2ray_network_security', 'v2ray_network_security_ai', 'v2ray_network_security_alpn_h3',
  'v2ray_network_security_alpn_h2', 'v2ray_network_security_alpn_http', 'v2ray_network_security_sni',
  'v2ray_mux_concurrency', 'v2ray_json', 'v2ray_use_json', 'v2ray_mux_enable',
  'xray_uuid', 'xray_alterid', 'xray_prot', 'xray_encryption', 'xray_flow', 'xray_network', 'xray_headtype_tcp',
  'xray_headtype_kcp', 'xray_kcp_seed', 'xray_headtype_quic', 'xray_grpc_mode', 'xray_grpc_authority',
  'xray_xhttp_mode', 'xray_xhttp_extra', 'xray_fm', 'xray_network_path', 'xray_network_host', 'xray_network_security',
  'xray_network_security_ai', 'xray_network_security_alpn_h3', 'xray_network_security_alpn_h2',
  'xray_network_security_alpn_http', 'xray_network_security_sni', 'xray_pcs', 'xray_vcn', 'xray_fingerprint',
  'xray_publickey', 'xray_shortid', 'xray_spiderx', 'xray_show', 'xray_json', 'tuic_json', 'xray_use_json', 'type',
  'trojan_ai', 'trojan_alpn_h3', 'trojan_alpn_h2', 'trojan_alpn_http', 'trojan_uuid', 'trojan_sni',
  'trojan_pcs', 'trojan_vcn', 'trojan_tfo', 'naive_prot', 'naive_server', 'naive_port', 'naive_user', 'naive_pass',
  'hy2_server', 'hy2_port', 'hy2_hop_interval', 'hy2_pass', 'hy2_up', 'hy2_dl', 'hy2_obfs', 'hy2_obfs_pass',
  'hy2_sni', 'hy2_pcs', 'hy2_vcn', 'hy2_ai', 'hy2_tfo', 'hy2_cg', 'hy2_fm',
  'anytls_server', 'anytls_port', 'anytls_pass', 'anytls_sni', 'anytls_pcs', 'anytls_no_reuse', 'anytls_dial_timeout',
  'anytls_idle_check', 'anytls_idle_timeout', 'anytls_min_idle', 'anytls_ai',
  'chain_relay_id', 'chain_relay_identity', 'chain_landing_id', 'chain_landing_identity',
  'mieru_server', 'mieru_port', 'mieru_transport', 'mieru_user', 'mieru_pass', 'mieru_mux', 'mieru_handshake', 'mieru_mtu', 'mieru_tp',
];

export const SCHEMA2_NODE_DIRECT_FIELDS = {
  type: true, server: true, naive_server: true, hy2_server: true, anytls_server: true, mieru_server: true,
  chain_relay_id: true, chain_landing_id: true,
  v2ray_use_json: true, v2ray_json: true, xray_use_json: true, xray_json: true, tuic_json: true,
};

export const SCHEMA2_NODE_COMPARE_IGNORE_FIELDS = { _rev: true, _updated_at: true, _source: true };
export const SCHEMA2_NODE_POSTSAVE_IGNORE_FIELDS = {
  _rev: true, _updated_at: true, _source: true, _profile_id: true, _airport_identity: true,
  _source_scope: true, _source_url_hash: true, _identity: true, _identity_primary: true,
  _identity_secondary: true, _identity_ver: true, _schema: true, _id: true, _created_at: true,
  _b64_mode: true, group: true, mode: true,
};

export function is_node_bool_field(field) {
  return NODE_BOOL_FIELDS.indexOf(field) !== -1;
}

export function is_node_b64_field(field) {
  return NODE_B64_FIELDS.indexOf(field) !== -1;
}

export function is_node_runtime_field(field) {
  return NODE_RUNTIME_FIELDS.indexOf(field) !== -1;
}

export function is_node_raw_secret_field(field) {
  return field === 'anytls_pass' || field === 'mieru_pass';
}

export function decode_legacy_anytls_pass_if_needed(value) {
  const text = String(value == null ? '' : value);
  if (!text) return '';
  return text;
}

export function get_node_empty_default_map(type) {
  return NODE_EMPTY_DEFAULT_FIELDS_BY_TYPE[String(type || '')] || {};
}

export function get_node_empty_default(type, field) {
  const defaults = get_node_empty_default_map(type);
  return Object.prototype.hasOwnProperty.call(defaults, field) ? defaults[field] : null;
}

export function normalize_node_empty_default(type, field, value) {
  const defaultValue = get_node_empty_default(type, field);
  if ((value === '' || typeof value === 'undefined' || value === null) && defaultValue !== null) {
    return defaultValue;
  }
  return value;
}

export function get_schema2_allowed_field_map(type) {
  const map = {};
  const nodeType = String(type || '');
  for (let i = 0; i < NODE_STORAGE_COMMON_FIELDS.length; i++) map[NODE_STORAGE_COMMON_FIELDS[i]] = true;
  const typeFields = NODE_STORAGE_FIELDS_BY_TYPE[nodeType] || [];
  for (let j = 0; j < typeFields.length; j++) map[typeFields[j]] = true;
  return map;
}

export function prune_schema2_node_payload(payload) {
  const pruned = {};
  const allowed = get_schema2_allowed_field_map(payload.type);
  for (const key in payload) {
    if (key.indexOf('_') === 0 || allowed[key]) pruned[key] = payload[key];
  }
  if (pruned.type == '4' && !pruned.xray_prot) pruned.xray_prot = 'vless';
  for (const defaultField in get_node_empty_default_map(pruned.type)) {
    if (allowed[defaultField]) {
      pruned[defaultField] = normalize_node_empty_default(pruned.type, defaultField, pruned[defaultField]);
    } else {
      delete pruned[defaultField];
    }
  }
  for (let i = 0; i < NODE_BOOL_FIELDS.length; i++) {
    const boolField = NODE_BOOL_FIELDS[i];
    if (allowed[boolField]) pruned[boolField] = pruned[boolField] == '1' ? '1' : '0';
    else delete pruned[boolField];
  }
  return pruned;
}

export function sanitize_node_payload_value(field, value) {
  let v = value === null || typeof value === 'undefined' ? '' : String(value);
  if (is_node_raw_secret_field(field)) return decode_legacy_anytls_pass_if_needed(v);
  if (is_node_b64_field(field) && v) {
    if ((field === 'v2ray_json' || field === 'xray_json' || field === 'tuic_json') && /^\s*\{/.test(v)) return v;
    try {
      return Base64.decode(v);
    } catch {
      return v;
    }
  }
  if (is_node_bool_field(field)) return v == '1' ? '1' : '0';
  return v;
}

export function normalize_schema2_node_timestamp(value, fallbackValue) {
  const parsed = parseInt(value, 10);
  if (Number.isNaN(parsed) || parsed <= 0) return fallbackValue;
  if (parsed < 1000000000000) return parsed * 1000;
  return parsed;
}

export function decode_schema2_node_payload_value(value) {
  if (!value) return null;
  try {
    return JSON.parse(base64_decode_utf8(String(value)));
  } catch {
    return null;
  }
}

export function encode_schema2_node_payload(payload) {
  return base64_encode_utf8(JSON.stringify(payload));
}

export function get_schema2_compare_field_value(raw, field) {
  let value = '';
  let type = '';
  if (raw && typeof raw[field] !== 'undefined' && raw[field] !== null) value = String(raw[field]);
  if (raw && typeof raw.type !== 'undefined' && raw.type !== null) type = String(raw.type);
  if (is_node_bool_field(field)) return value == '1' ? '1' : '0';
  return normalize_node_empty_default(type, field, value);
}

export function schema2_payload_needs_postsave_rebuild_with_raw(raw, payload) {
  if (!payload) return false;
  if (!raw) return true;
  const keys = {};
  for (const key in raw) {
    if (!Object.prototype.hasOwnProperty.call(raw, key) || SCHEMA2_NODE_POSTSAVE_IGNORE_FIELDS[key] || is_node_runtime_field(key)) continue;
    keys[key] = 1;
  }
  for (const key in payload) {
    if (!Object.prototype.hasOwnProperty.call(payload, key) || SCHEMA2_NODE_POSTSAVE_IGNORE_FIELDS[key] || is_node_runtime_field(key)) continue;
    keys[key] = 1;
  }
  for (const key in keys) {
    if (get_schema2_compare_field_value(raw, key) !== get_schema2_compare_field_value(payload, key)) return true;
  }
  return false;
}

export function schema2_payload_has_material_changes_with_raw(raw, payload) {
  if (!raw) return true;
  const keys = {};
  for (const key in raw) {
    if (!Object.prototype.hasOwnProperty.call(raw, key) || SCHEMA2_NODE_COMPARE_IGNORE_FIELDS[key] || is_node_runtime_field(key)) continue;
    keys[key] = 1;
  }
  for (const key in payload) {
    if (!Object.prototype.hasOwnProperty.call(payload, key) || SCHEMA2_NODE_COMPARE_IGNORE_FIELDS[key] || is_node_runtime_field(key)) continue;
    keys[key] = 1;
  }
  for (const key in keys) {
    if (get_schema2_compare_field_value(raw, key) !== get_schema2_compare_field_value(payload, key)) return true;
  }
  return false;
}

export function schema2_payload_changes_direct_domains_with_raw(raw, payload) {
  if (!raw) return true;
  for (const field in SCHEMA2_NODE_DIRECT_FIELDS) {
    if (get_schema2_compare_field_value(raw, field) !== get_schema2_compare_field_value(payload, field)) return true;
  }
  return false;
}

export function strip_legacy_node_fields(fieldBag, nodeId) {
  const suffix = `_${nodeId}`;
  for (const key in fieldBag) {
    if (key === 'ssconf_basic_node') {
      delete fieldBag[key];
      continue;
    }
    if (key.indexOf('ssconf_basic_') === 0 && key.slice(-suffix.length) === suffix) {
      delete fieldBag[key];
    }
  }
  return fieldBag;
}

export function schema2_b64_value_for_ui(raw, field, value) {
  if (!value) return '';
  if (raw && (raw._b64_mode === 'raw' || (raw._source && raw._source !== 'subscribe'))) {
    return Base64.encode(value);
  }
  return value;
}

// ============================================================================
// Xray / V2Ray / TUIC / SOCKS5 Migration & Validation
// ============================================================================

export function removedXrayTransport(network) {
  return ['h2', 'h3', 'http', 'quic'].indexOf(String(network || '').toLowerCase()) !== -1;
}

export function removedXrayFlow(value) {
  return !!value && value !== 'xtls-rprx-vision' && value !== 'xtls-rprx-vision-udp443';
}

export function xrayMigrationMessage(network) {
  if (!removedXrayTransport(network)) return '';
  const replacement = String(network).toLowerCase() === 'quic'
    ? 'XHTTP stream-one + HTTP/3'
    : 'XHTTP stream-one + HTTP/2 或 HTTP/3';
  return `Xray 已移除旧传输 ${network}。请向服务商获取新配置，或确认服务端支持 ${replacement} 后重配路径与 TLS；使用 HTTP/3 时请选择 xhttp 传输、开启 TLS 并仅勾选 ALPN h3。`;
}

export function is_private_ipv4_host(ip) {
  if (!ip || !/^\d+\.\d+\.\d+\.\d+$/.test(ip)) return false;
  const parts = ip.split('.');
  for (let i = 0; i < 4; i++) {
    const n = parseInt(parts[i], 10);
    if (Number.isNaN(n) || n < 0 || n > 255 || String(n) !== parts[i]) return false;
    parts[i] = n;
  }
  return (
    parts[0] === 127 ||
    parts[0] === 10 ||
    (parts[0] === 192 && parts[1] === 168) ||
    (parts[0] === 169 && parts[1] === 254) ||
    (parts[0] === 172 && parts[1] >= 16 && parts[1] <= 31)
  );
}

export function is_private_xray_host(rawHost) {
  let h = trimStr(rawHost).toLowerCase().replace(/^\[|\]$/g, '').replace(/%.*$/, '').replace(/\.+$/, '');
  if (!h) return false;
  if (/^::ffff:\d+\.\d+\.\d+\.\d+$/.test(h)) h = h.slice(7);
  if (is_private_ipv4_host(h)) return true;
  if (/^\d+\.\d+\.\d+\.\d+$/.test(h)) return false;
  if (h.indexOf(':') !== -1) {
    return h === '::1' || /^::0*1$/.test(h) || /^(0+:){7}0*1$/.test(h) || /^f[cd][0-9a-f]{2}:/.test(h) || /^fe[89ab][0-9a-f]:/.test(h);
  }
  if (h === 'localhost' || /\.(local|lan|home\.arpa|internal|localhost)$/.test(h)) return true;
  if (h.indexOf('.') === -1) return true;
  return false;
}

export function xraySettingsMigration(net, header, seed, security, flow, kind, server, encryption, allowInsecure) {
  const messages = [xrayMigrationMessage(net)];
  if (security === 'xtls' || removedXrayFlow(flow)) {
    messages.push('Xray-core 新版已移除旧 XTLS 安全层或非 Vision 流控（并非 fancyss 插件故障）。请升级服务端配置并改用 TLS/REALITY + Vision，或切换合规节点。');
  }
  if (net === 'kcp' && (seed || (header || 'none') !== 'none')) {
    messages.push('Xray-core 新版 mKCP 已弃用旧 seed 和 header 伪装参数（并非 fancyss 插件故障）。请与服务端对齐 FinalMask 配置并清除旧字段。');
  }
  const secLow = String(security || '').toLowerCase();
  const encLow = String(encryption || '').toLowerCase();
  const netLow = String(net || '').toLowerCase();
  if (
    kind === 'xray' &&
    netLow !== 'xdrive' &&
    (secLow === '' || secLow === 'none') &&
    (encLow === '' || encLow === 'none') &&
    server &&
    !is_private_xray_host(server)
  ) {
    messages.push('Xray-core 新版本仅允许内网/本地地址使用明文 VLESS，已禁止公网地址使用无加密传输（未开启 TLS/REALITY 且未配置 VLESS 加密）。此为 Xray-core 上游安全策略，并非 fancyss 插件故障；请升级服务端开启 TLS/REALITY 或 VLESS 加密，或切换其它节点。');
  }
  if (secLow === 'tls' && allowInsecure && netLow !== 'xdrive') {
    messages.push(ALLOW_INSECURE_NOTICE);
  }
  return messages.filter(Boolean).join(' ').trim();
}

export function savedXrayMigration(c) {
  if (!c) return '';
  const t = String(c.type || '');
  if (t === '5') return String(c.trojan_ai || '') === '1' ? ALLOW_INSECURE_NOTICE : '';
  if (t === '8') return String(c.hy2_ai || '') === '1' ? ALLOW_INSECURE_NOTICE : '';
  const p = t === '4' ? 'xray_' : t === '3' ? 'v2ray_' : '';
  if (!p) return '';
  if (c[`${p}use_json`] == '1') {
    const jb64 = String(c[`${p}json`] || '');
    if (jb64) {
      try {
        const trimmed = jb64.trim();
        const jtxt = trimmed.startsWith('{') ? trimmed : Base64.decode(trimmed);
        if (/"allowInsecure"\s*:\s*true/i.test(jtxt)) {
          return '自定义 JSON 中包含 allowInsecure: true。Xray-core 新版本已于 2026-06-01 彻底移除该不安全参数（此为 Xray-core 上游安全策略，并非 fancyss 插件故障），请升级服务端使用正规证书，或改用 pinnedPeerCertSha256 / verifyPeerCertByName。';
        }
      } catch {
        // ignore decode error
      }
    }
    return '';
  }
  const kind = t === '4' ? 'xray' : 'v2ray';
  const net = String(c[`${p}network`] || '').toLowerCase();
  const sec = String(c[`${p}network_security`] || '').toLowerCase();
  const ai = String(c[`${p}network_security_ai`] || '') === '1';
  if (kind === 'xray') {
    const xp = String(c.xray_prot || '').toLowerCase();
    if (xp === 'socks' || xp === 'socks5' || xp === 'wireguard' || net === 'xdrive') return '';
    if (xp === 'vmess') return sec === 'tls' && ai ? ALLOW_INSECURE_NOTICE : '';
  }
  return xraySettingsMigration(
    c[`${p}network`],
    c[`${p}headtype_kcp`],
    c[`${p}kcp_seed`],
    c[`${p}network_security`],
    c[`${p}flow`],
    kind,
    c.server,
    c.xray_encryption,
    ai
  );
}

export function has_vless_seed_encryption(protocol, encryption) {
  const prot = String(protocol || 'vless').toLowerCase();
  const enc = trimStr(encryption).toLowerCase();
  return prot === 'vless' && enc !== '' && enc !== 'none';
}

export function should_show_xray_flow(network, security, protocol, encryption) {
  const net = String(network || 'tcp').toLowerCase();
  const sec = String(security || 'none').toLowerCase();
  if (has_vless_seed_encryption(protocol, encryption)) return true;
  return (net === 'tcp' || net === 'raw') && (sec === 'tls' || sec === 'reality');
}

export function get_xray_json_outbound(config) {
  if (!config || typeof config !== 'object') return null;
  const outbound = config.outbound || config.outbounds;
  return Array.isArray(outbound) ? outbound[0] : outbound;
}

export const XDRIVE_SECURITY_HINT = 'XDRIVE 的传输安全请选择 TLS 或关闭。';
export function xdriveSecurityWarning(security) {
  return security == null || security === '' || security === 'tls' || security === 'none' ? '' : XDRIVE_SECURITY_HINT;
}

export function validate_xray_node_json(value) {
  let outbound = null;
  try {
    outbound = get_xray_json_outbound(JSON.parse(value));
  } catch {
    return '请输入有效的 Xray JSON。';
  }
  if (!outbound || typeof outbound !== 'object') return 'Xray JSON 需要包含出站配置。';
  const stream = outbound.streamSettings || {};
  if (stream.network !== 'xdrive') return '';
  const settings = outbound.settings && typeof outbound.settings === 'object' ? outbound.settings : {};
  const server = (settings.vnext || [])[0] || settings;
  const account = (server.users || [])[0] || settings;
  const storage = stream.xdriveSettings || {};
  const mux = settings.multiplex ?? outbound.mux ?? null;
  const securityWarning = xdriveSecurityWarning(stream.security);
  if (securityWarning) return securityWarning;
  if (outbound.protocol !== 'vless' || !server.address || !server.port || !account.id || !account.encryption || account.encryption === 'none' || account.flow) {
    return 'XDRIVE 需要 VLESS 服务端地址、UUID 及服务端配套的 encryption，flow 请留空。';
  }
  return validateXdriveStorage(storage, mux);
}

export function get_tuic_relay_server(value) {
  let tuicJson = value;
  if (!tuicJson) return '';
  if (typeof tuicJson === 'string') {
    try {
      tuicJson = JSON.parse(tuicJson);
    } catch {
      return '';
    }
  }
  if (!tuicJson || typeof tuicJson !== 'object') return '';
  const server = tuicJson.server == null ? (tuicJson.relay && tuicJson.relay.server) : tuicJson.server;
  return typeof server === 'string' ? server : '';
}

export function split_share_host_port(server) {
  let s = trimStr(server);
  let host = '';
  let port = '';
  if (!s) return { host: '', port: '' };
  if (s.charAt(0) === '[') {
    const closeIdx = s.indexOf(']');
    if (closeIdx > 1) {
      host = s.substring(1, closeIdx);
      if (s.charAt(closeIdx + 1) === ':') port = s.substring(closeIdx + 2);
    }
  } else {
    const firstColon = s.indexOf(':');
    const lastColon = s.lastIndexOf(':');
    if (firstColon !== -1 && firstColon === lastColon) {
      host = s.substring(0, lastColon);
      port = s.substring(lastColon + 1);
    } else {
      host = s;
    }
  }
  return { host, port };
}

export function get_tuic_relay_host(value) {
  const relayServer = get_tuic_relay_server(value);
  if (!relayServer) return '';
  const split = split_share_host_port(relayServer);
  return split.host || relayServer;
}

export function format_share_remote_host(host) {
  const h = trimStr(host);
  if (!h) return '';
  if (h.indexOf(':') !== -1 && h.charAt(0) !== '[') return `[${h}]`;
  return h;
}

export function is_truthy_share_value(v) {
  return v === true || v === 1 || String(v || '') === '1' || String(v || '').toLowerCase() === 'true';
}

export function append_share_query_param(params, key, value) {
  if (value !== undefined && value !== null && String(value) !== '') {
    params.push(`${encodeURIComponent(key)}=${encodeURIComponent(String(value))}`);
  }
}

export function is_pure_socks_node_conf(c) {
  if (!c) return false;
  const t = String(c.type || '');
  if (t !== '4' && t !== '3') return false;
  if (t === '4' && c.xray_use_json !== '1') return false;
  if (t === '3' && c.v2ray_use_json !== '1') return false;
  const p = String(c.protoc || c.xray_prot || '').toLowerCase();
  return p === 'socks' || p === 'socks5';
}

export function is_wireguard_node_conf(c) {
  if (!c) return false;
  const t = String(c.type || '');
  if (t !== '4') return false;
  const p = String(c.protoc || c.xray_prot || '').toLowerCase();
  if (p === 'wireguard') return true;
  if (c.xray_use_json === '1' && c.xray_json) {
    try {
      const raw = String(c.xray_json).trim().startsWith('{') ? String(c.xray_json) : Base64.decode(c.xray_json);
      const ob = get_xray_json_outbound(JSON.parse(raw));
      return Boolean(ob && String(ob.protocol || '').toLowerCase() === 'wireguard');
    } catch {
      return false;
    }
  }
  return false;
}

export const Socks5Form = (() => {
  function safeDecodeUriPart(str) {
    try {
      return decodeURIComponent(String(str || ''));
    } catch {
      return String(str || '');
    }
  }
  function tryDecodeBase64Creds(raw) {
    const s = safeDecodeUriPart(trimStr(raw));
    if (!s || s.indexOf(':') >= 0 || !/^[A-Za-z0-9+/_-]+={0,2}$/.test(s)) return null;
    try {
      let norm = s.replace(/-/g, '+').replace(/_/g, '/');
      while (norm.length % 4 !== 0) norm += '=';
      const dec = Base64.decode(norm);
      if (dec && dec.indexOf(':') >= 0 && !/[\x00-\x08\x0e-\x1f]/.test(dec)) return dec;
    } catch {
      // ignore
    }
    return null;
  }
  function parseHostPort(hp) {
    const text = trimStr(hp);
    if (!text) return null;
    let host = '';
    let port = '';
    if (text.charAt(0) === '[') {
      const closeIdx = text.indexOf(']');
      if (closeIdx <= 1) return null;
      host = text.substring(1, closeIdx);
      if (text.charAt(closeIdx + 1) === ':') port = text.substring(closeIdx + 2);
    } else {
      const lastColon = text.lastIndexOf(':');
      if (lastColon <= 0 || text.indexOf(':') !== lastColon) return null;
      host = text.substring(0, lastColon);
      port = text.substring(lastColon + 1);
    }
    if (!host || !/^\d+$/.test(port)) return null;
    const p = parseInt(port, 10);
    if (p < 1 || p > 65535) return null;
    return { address: host, port: String(p) };
  }
  function parseQuickString(raw) {
    const text = trimStr(raw);
    if (!text) return null;
    const schemeMatch = /^socks5?:\/\/(.+)$/i.exec(text);
    if (schemeMatch) {
      let body = schemeMatch[1];
      let remark = '';
      const hashIdx = body.indexOf('#');
      if (hashIdx >= 0) {
        remark = safeDecodeUriPart(body.substring(hashIdx + 1));
        body = body.substring(0, hashIdx);
      }
      const qIdx = body.indexOf('?');
      if (qIdx >= 0) body = body.substring(0, qIdx);
      body = body.replace(/\/+$/, '');
      let user = '';
      let pass = '';
      let hpPart = body;
      const atIdx = body.lastIndexOf('@');
      if (atIdx >= 0) {
        const authRaw = body.substring(0, atIdx);
        hpPart = body.substring(atIdx + 1);
        const decodedB64 = tryDecodeBase64Creds(authRaw);
        if (decodedB64 !== null) {
          const c1 = decodedB64.indexOf(':');
          user = decodedB64.substring(0, c1);
          pass = decodedB64.substring(c1 + 1);
        } else {
          const c2 = authRaw.indexOf(':');
          if (c2 >= 0) {
            user = safeDecodeUriPart(authRaw.substring(0, c2));
            pass = safeDecodeUriPart(authRaw.substring(c2 + 1));
          } else {
            const authUnquoted = safeDecodeUriPart(authRaw);
            const c3 = authUnquoted.indexOf(':');
            if (c3 >= 0) {
              user = authUnquoted.substring(0, c3);
              pass = authUnquoted.substring(c3 + 1);
            } else {
              user = authUnquoted;
            }
          }
        }
      } else {
        const fullB64 = tryDecodeBase64Creds(body);
        if (fullB64 && fullB64.indexOf('@') >= 0) {
          const bAt = fullB64.lastIndexOf('@');
          const bAuth = fullB64.substring(0, bAt);
          hpPart = fullB64.substring(bAt + 1);
          const bColon = bAuth.indexOf(':');
          if (bColon >= 0) {
            user = bAuth.substring(0, bColon);
            pass = bAuth.substring(bColon + 1);
          }
        }
      }
      const parsedHp = parseHostPort(hpPart);
      if (!parsedHp) return null;
      return { address: parsedHp.address, port: parsedHp.port, user, pass, name: remark };
    }
    if (text.indexOf('://') < 0 && text.indexOf(':') > 0) {
      let host = '';
      let rest = '';
      if (text.charAt(0) === '[') {
        const ci = text.indexOf(']:');
        if (ci <= 1) return null;
        host = text.substring(1, ci);
        rest = text.substring(ci + 2);
      } else {
        const fi = text.indexOf(':');
        host = text.substring(0, fi);
        rest = text.substring(fi + 1);
      }
      const parts = rest.split(':');
      if (!host || !parts.length || !/^\d+$/.test(parts[0])) return null;
      const p = parseInt(parts[0], 10);
      if (p < 1 || p > 65535) return null;
      return {
        address: host,
        port: String(p),
        user: parts.length >= 2 ? parts[1] : '',
        pass: parts.length >= 3 ? parts.slice(2).join(':') : '',
        name: '',
      };
    }
    return null;
  }
  function parse(rawJson) {
    if (!rawJson || typeof rawJson !== 'string') return null;
    let obj;
    try {
      obj = JSON.parse(rawJson);
    } catch {
      return null;
    }
    const ob = get_xray_json_outbound(obj);
    if (!ob || String(ob.protocol || '').toLowerCase() !== 'socks') return null;
    const settings = ob.settings && typeof ob.settings === 'object' ? ob.settings : {};
    const srv = Array.isArray(settings.servers) && settings.servers.length ? settings.servers[0] : settings;
    if (!srv || !srv.address || !srv.port) return null;
    const u = Array.isArray(srv.users) && srv.users.length ? (srv.users[0] || {}) : srv;
    const extraObKeys = Object.keys(ob).filter((k) => !['protocol', 'settings', 'tag'].includes(k));
    const isSimple =
      extraObKeys.length === 0 &&
      (!obj.outbounds || obj.outbounds.length === 1) &&
      (!settings.servers || settings.servers.length === 1);
    return {
      address: String(srv.address || ''),
      port: String(srv.port || ''),
      user: String(u.user || ''),
      pass: String(u.pass || ''),
      isSimple,
    };
  }
  function buildJson(opts) {
    const settings = { address: trimStr(opts.address), port: parseInt(opts.port, 10) || 1080 };
    if (opts.user || opts.pass) {
      settings.user = String(opts.user || '');
      settings.pass = String(opts.pass || '');
    }
    return JSON.stringify({ outbounds: [{ protocol: 'socks', settings }] });
  }
  return { parse, parseXrayJson: parse, buildJson, parseQuickString };
})();

// ============================================================================
// Protocol Display Labels, Share Links, Cfg Errors & Airport DNS Conflicts
// ============================================================================

export function normalize_protocol_display_label(raw) {
  const text = trimStr(raw);
  switch (text.toLowerCase()) {
    case 'ss':
    case 'shadowsocks':
      return 'SS';
    case 'ssr':
      return 'SSR';
    case 'vmess':
      return 'VMess';
    case 'vless':
      return 'VLESS';
    case 'trojan':
      return 'Trojan';
    case 'naive':
      return 'Naïve';
    case 'tuic':
      return 'TUIC';
    case 'hy2':
    case 'hysteria2':
      return 'Hysteria2';
    case 'anytls':
      return 'AnyTLS';
    case 'mieru':
      return 'Mieru';
    case 'socks':
    case 'socks5':
      return 'SOCKS5';
    case 'http':
      return 'HTTP';
    case 'wireguard':
      return 'WireGuard';
    case 'freedom':
      return 'Freedom';
    case 'blackhole':
      return 'Blackhole';
    case 'json':
      return 'JSON';
    default:
      return text;
  }
}

export function get_node_display_type_label(c, options) {
  const includeMigration = !(options && options.includeMigration === false);
  if (!c || typeof c.type === 'undefined') return '';
  switch (String(c.type || '')) {
    case '0':
      return c.ss_obfs === 'http' || c.ss_obfs === 'tls' ? 'SS[obfs]' : 'SS';
    case '1':
      return 'SSR';
    case '3':
      if (includeMigration && savedXrayMigration(c)) return `${c.v2ray_network || 'tcp'}（需迁移）`;
      if (c.v2ray_use_json == '1') return normalize_protocol_display_label(c.protoc) || 'JSON';
      return normalize_protocol_display_label(c.protoc || 'vmess') || 'VMess';
    case '4':
      if (includeMigration && savedXrayMigration(c)) return `${c.xray_network || 'tcp'}（需迁移）`;
      if (c.xray_use_json == '1') return normalize_protocol_display_label(c.protoc || c.xray_prot) || 'JSON';
      return normalize_protocol_display_label(c.protoc || c.xray_prot || 'vless') || 'VLESS';
    case '5':
      return 'Trojan';
    case '6':
      return 'Naïve';
    case '7':
      return 'TUIC';
    case '8':
      return 'Hysteria2';
    case '9':
      return 'AnyTLS';
    case '10':
      return 'Chain';
    case '11':
      return 'Mieru';
    default:
      return 'unknown';
  }
}

export function get_node_card_protocol_class(c) {
  if (!c) return 'proto-other';
  const t = String(c.type || '');
  if (t === '0') return 'proto-ss';
  if (t === '1') return 'proto-ssr';
  if (t === '3') return 'proto-vmess';
  if (t === '4') {
    if (is_wireguard_node_conf(c) || String(c.xray_prot || '').toLowerCase() === 'wireguard') return 'proto-wireguard';
    if (is_pure_socks_node_conf(c) || String(c.xray_prot || '').toLowerCase() === 'socks') return 'proto-socks';
    return String(c.xray_prot || '').toLowerCase() === 'vmess' ? 'proto-vmess' : 'proto-vless';
  }
  if (t === '5') return 'proto-trojan';
  if (t === '6') return 'proto-naive';
  if (t === '7') return 'proto-tuic';
  if (t === '8') return 'proto-hy2';
  if (t === '9') return 'proto-anytls';
  if (t === '10') return 'proto-chain';
  if (t === '11') return 'proto-mieru';
  return 'proto-other';
}

export function translate_xray_cfg_err(rawErr) {
  const s = trimStr(rawErr);
  const low = s.toLowerCase();
  if (low.indexOf('vless without tls') !== -1 || low.indexOf('vless without') !== -1) {
    return 'Xray-core 新版本已禁止不安全的公网明文 VLESS 节点（未开启 TLS / REALITY 且未配置 VLESS 加密）。这是 Xray-core 上游安全策略而非 fancyss 插件故障，请升级服务端开启 TLS/REALITY 或更换合规节点';
  }
  if (low.indexOf('trojan without tls') !== -1) {
    return 'Xray-core 新版本已禁止公网明文 Trojan 节点（未开启 TLS）。这是 Xray-core 上游安全策略而非 fancyss 插件故障，请升级服务端开启 TLS';
  }
  if (low.indexOf('unknown cipher') !== -1 || low.indexOf('cipher method') !== -1) {
    return 'Xray-core 不支持当前节点的加密方式（非 fancyss 插件故障），请修改为受支持的加密方法或升级服务端';
  }
  if (low.indexOf('uuid') !== -1) return '节点的 UUID 格式无效，请检查并修正 UUID';
  if (low.indexOf('publickey') !== -1 || low.indexOf('public key') !== -1 || low.indexOf('shortid') !== -1 || low.indexOf('reality') !== -1) {
    return 'Reality 参数（公钥 / ShortId / 指纹等）格式有误，请检查 Reality 配置';
  }
  if (low.indexOf('allowinsecure') !== -1) {
    return 'Xray-core 新版本已于 2026-06-01 彻底移除不安全的 allowInsecure 参数（非 fancyss 插件故障），请升级服务端使用正规证书，或改用 pinnedPeerCertSha256 / verifyPeerCertByName';
  }
  if (low.indexOf('port') !== -1) return '节点端口配置非法，请检查端口号（1-65535）';
  if (low.indexOf('parse json') !== -1 || low.indexOf('invalid character') !== -1 || low.indexOf('unmarshal') !== -1) {
    return '自定义 JSON 配置存在语法错误或字段类型不匹配，请检查 JSON 内容';
  }
  return '当前节点配置不被新版 Xray-core 支持（非 fancyss 插件故障），请升级服务端或修改节点参数';
}

export function get_static_node_cfg_err(c, xrayVer = '') {
  if (!c) return null;
  const msg = savedXrayMigration(c);
  if (!msg) return null;
  return {
    state: 'config_err',
    shortText: '⚠️配置异常',
    isStatic: true,
    rawErr: '',
    zhReason: msg,
    xver: String(xrayVer || ''),
    tip: `配置异常（新版 Xray-core 不支持，非插件故障）：${msg}。批量测速已自动跳过，请编辑节点升级配置。`,
  };
}

export function parse_cfg_err_map(rawB64) {
  if (!rawB64) return {};
  try {
    const parsed = JSON.parse(Base64.decode(String(rawB64)));
    return parsed && typeof parsed === 'object' && !Array.isArray(parsed) ? parsed : {};
  } catch {
    return {};
  }
}

export function parse_airport_dns_conflicts(rawB64) {
  if (!rawB64) return null;
  try {
    const txt = Base64.decode(String(rawB64));
    if (!txt) return null;
    const obj = JSON.parse(txt);
    if (!obj || typeof obj !== 'object' || !obj.count || !Array.isArray(obj.items) || !obj.items.length) return null;
    return obj;
  } catch {
    return null;
  }
}

export function get_chain_broken_info_by_state(state, reason = '') {
  if (state === 'broken_both') {
    return { state: 'broken_both', shortText: '⚠️缺双端', tip: '该链式节点的前置/中转节点和出口/落地节点均已经被删除，已跳过测速；请编辑该节点修复' };
  }
  if (state === 'broken_relay') {
    return { state: 'broken_relay', shortText: '⚠️缺入口', tip: '该链式节点的前置/中转节点已经被删除，已跳过测速；请编辑该节点修复' };
  }
  if (state === 'broken_landing') {
    return { state: 'broken_landing', shortText: '⚠️缺出口', tip: '该链式节点的出口/落地节点已经被删除，已跳过测速；请编辑该节点修复' };
  }
  if (state === 'broken_chain') {
    return { state: 'broken_chain', shortText: '⚠️链失效', tip: `该链式节点当前不可用${reason ? `（${reason}）` : ''}，已跳过测速；请编辑该节点修复` };
  }
  return null;
}

export function build_socks5_standard_link(parsed, name) {
  if (!parsed || !parsed.address || !parsed.port) return 2;
  let auth = '';
  if (parsed.user || parsed.pass) {
    auth = `${encodeURIComponent(parsed.user || '')}:${encodeURIComponent(parsed.pass || '')}@`;
  }
  let uri = `socks5://${auth}${format_share_remote_host(parsed.address)}:${parsed.port}`;
  if (name) uri += `#${encodeURIComponent(name)}`;
  return uri;
}

export function build_wireguard_standard_link(ob, name) {
  if (!ob || typeof ob !== 'object') return 2;
  const st = ob.settings && typeof ob.settings === 'object' ? ob.settings : {};
  const peers = Array.isArray(st.peers) ? st.peers : [];
  if (peers.length !== 1) return 2;
  const p0 = peers[0] || {};
  const ep = trimStr(p0.endpoint);
  const secretKey = trimStr(st.secretKey);
  const publicKey = trimStr(p0.publicKey);
  if (!ep || !secretKey || !publicKey) return 2;
  let host = '';
  let port = '';
  if (ep.startsWith('[')) {
    const m = /^\[([^\]]+)\]:(\d+)$/.exec(ep);
    if (!m) return 2;
    host = m[1];
    port = m[2];
  } else {
    const idx = ep.lastIndexOf(':');
    if (idx <= 0) return 2;
    host = ep.slice(0, idx);
    port = ep.slice(idx + 1);
  }
  const params = [];
  append_share_query_param(params, 'publickey', publicKey);
  if (Array.isArray(st.address) && st.address.length) {
    append_share_query_param(params, 'address', st.address.join(','));
  }
  if (Array.isArray(st.reserved) && st.reserved.length === 3) {
    append_share_query_param(params, 'reserved', st.reserved.join(','));
  }
  if (st.mtu) append_share_query_param(params, 'mtu', String(st.mtu));
  if (p0.preSharedKey) append_share_query_param(params, 'presharedkey', String(p0.preSharedKey));
  if (p0.keepAlive) append_share_query_param(params, 'keepalive', String(p0.keepAlive));
  if (Array.isArray(st.remoteDNS) && st.remoteDNS.length) {
    append_share_query_param(params, 'dns', st.remoteDNS.join(','));
  }
  if (Array.isArray(p0.allowedIPs) && p0.allowedIPs.length) {
    const aStr = p0.allowedIPs.join(',');
    if (aStr !== '0.0.0.0/0,::/0' && aStr !== '0.0.0.0/0,::0/0') {
      append_share_query_param(params, 'allowedips', aStr);
    }
  }
  if (ob.streamSettings?.finalmask && typeof ob.streamSettings.finalmask === 'object') {
    append_share_query_param(params, 'fm', JSON.stringify(ob.streamSettings.finalmask));
  }
  let uri = `wireguard://${encodeURIComponent(secretKey)}@${format_share_remote_host(host)}:${port}`;
  if (params.length) uri += `?${params.join('&')}`;
  if (name) uri += `#${encodeURIComponent(name)}`;
  return uri;
}

export function build_xray_standard_link(c) {
  if (!c) return 2;
  if (c.xray_use_json == '1') {
    if (c.xray_json) {
      const rawText = String(c.xray_json).trim().startsWith('{') ? String(c.xray_json) : Base64.decode(c.xray_json);
      const parsedSocks = Socks5Form.parse(rawText);
      if (parsedSocks) {
        return parsedSocks.isSimple ? build_socks5_standard_link(parsedSocks, c.name) : 'socks5-raw-json';
      }
      try {
        const ob = get_xray_json_outbound(JSON.parse(rawText));
        if (ob && String(ob.protocol || '').toLowerCase() === 'wireguard') {
          return build_wireguard_standard_link(ob, c.name);
        }
      } catch {}
    }
    return 2;
  }
  const protocol = c.xray_prot || 'vless';
  if (protocol !== 'vless' && protocol !== 'vmess') return 2;
  if (!c.server || !c.port || !c.xray_uuid) return 2;
  if (protocol === 'vmess' && c.xray_alterid && c.xray_alterid != '0') return 2;
  const network = c.xray_network || 'tcp';
  if (removedXrayTransport(network)) return 2;
  if (network === 'tcp' && c.xray_headtype_tcp === 'http') return 2;
  const security = c.xray_network_security || 'none';
  if (security === 'reality' && !c.xray_publickey) return 2;
  const params = [];
  append_share_query_param(params, 'type', network);
  append_share_query_param(params, 'encryption', c.xray_encryption || (protocol === 'vmess' ? 'auto' : 'none'));
  append_share_query_param(params, 'flow', c.xray_flow);
  if (network === 'grpc') {
    append_share_query_param(params, 'serviceName', c.xray_network_path);
    append_share_query_param(params, 'authority', c.xray_grpc_authority);
    append_share_query_param(params, 'mode', c.xray_grpc_mode);
  } else {
    if (network === 'tcp' && c.xray_headtype_tcp && c.xray_headtype_tcp !== 'none') {
      append_share_query_param(params, 'headerType', c.xray_headtype_tcp);
    }
    if (network === 'kcp') {
      if (c.xray_headtype_kcp && c.xray_headtype_kcp !== 'none') append_share_query_param(params, 'headerType', c.xray_headtype_kcp);
      append_share_query_param(params, 'seed', c.xray_kcp_seed);
    }
    if (network === 'ws' || network === 'httpupgrade' || network === 'xhttp') {
      append_share_query_param(params, 'host', c.xray_network_host);
      append_share_query_param(params, 'path', c.xray_network_path);
    }
    if (network === 'xhttp') {
      append_share_query_param(params, 'mode', c.xray_xhttp_mode);
      append_share_query_param(params, 'extra', c.xray_xhttp_extra);
    }
  }
  append_share_query_param(params, 'fm', c.xray_fm);
  if (security !== 'none') append_share_query_param(params, 'security', security);
  if (security === 'tls' || security === 'reality') {
    append_share_query_param(params, 'sni', c.xray_network_security_sni);
    append_share_query_param(params, 'fp', c.xray_fingerprint || (security === 'reality' ? 'chrome' : ''));
  }
  if (security === 'tls') {
    if (is_truthy_share_value(c.xray_network_security_ai)) {
      append_share_query_param(params, 'allowInsecure', '1');
    } else {
      append_share_query_param(params, 'pcs', c.xray_pcs);
      append_share_query_param(params, 'vcn', c.xray_vcn);
    }
    const alpn = [];
    if (is_truthy_share_value(c.xray_network_security_alpn_h3)) alpn.push('h3');
    if (is_truthy_share_value(c.xray_network_security_alpn_h2)) alpn.push('h2');
    if (is_truthy_share_value(c.xray_network_security_alpn_http)) alpn.push('http/1.1');
    if (alpn.length) append_share_query_param(params, 'alpn', alpn.join(','));
  }
  if (security === 'reality') {
    append_share_query_param(params, 'pbk', c.xray_publickey);
    append_share_query_param(params, 'sid', c.xray_shortid);
    append_share_query_param(params, 'spx', c.xray_spiderx);
  }
  let uri = `${protocol}://${encodeURIComponent(c.xray_uuid)}@${format_share_remote_host(c.server)}:${c.port}`;
  if (params.length) uri += `?${params.join('&')}`;
  if (c.name) uri += `#${encodeURIComponent(c.name)}`;
  return uri;
}

export function build_trojan_standard_link(c) {
  if (!c || !c.server || !c.port || !c.trojan_uuid) return 3;
  const params = [];
  append_share_query_param(params, 'security', 'tls');
  append_share_query_param(params, 'sni', c.trojan_sni);
  if (is_truthy_share_value(c.trojan_ai)) {
    append_share_query_param(params, 'allowInsecure', '1');
  } else {
    append_share_query_param(params, 'pcs', c.trojan_pcs);
    append_share_query_param(params, 'vcn', c.trojan_vcn);
  }
  if (is_truthy_share_value(c.trojan_tfo)) append_share_query_param(params, 'tfo', '1');
  const alpn = [];
  if (is_truthy_share_value(c.trojan_alpn_h3)) alpn.push('h3');
  if (is_truthy_share_value(c.trojan_alpn_h2)) alpn.push('h2');
  if (is_truthy_share_value(c.trojan_alpn_http)) alpn.push('http/1.1');
  if (alpn.length) append_share_query_param(params, 'alpn', alpn.join(','));
  if (c.trojan_obfs === 'websocket') {
    append_share_query_param(params, 'type', 'ws');
    append_share_query_param(params, 'host', c.trojan_obfshost);
    append_share_query_param(params, 'path', c.trojan_obfsuri);
  } else if (c.trojan_plugin) {
    append_share_query_param(params, 'plugin', c.trojan_plugin);
    append_share_query_param(params, 'obfs', c.trojan_obfs);
    append_share_query_param(params, 'obfs-host', c.trojan_obfshost);
    append_share_query_param(params, 'obfs-uri', c.trojan_obfsuri);
  }
  let uri = `trojan://${encodeURIComponent(c.trojan_uuid)}@${format_share_remote_host(c.server)}:${c.port}`;
  if (params.length) uri += `?${params.join('&')}`;
  if (c.name) uri += `#${encodeURIComponent(c.name)}`;
  return uri;
}

export function build_naive_standard_link(c) {
  if (!c || !c.naive_server || !c.naive_user || !c.naive_pass) return 7;
  const prot = c.naive_prot || 'https';
  if (prot !== 'https' && prot !== 'quic') return 7;
  let password = '';
  try {
    password = Base64.decode(c.naive_pass);
  } catch {
    password = '';
  }
  if (!password) return 7;
  let uri = `naive+${prot}://${encodeURIComponent(c.naive_user)}:${encodeURIComponent(password)}@${format_share_remote_host(c.naive_server)}`;
  if (c.naive_port) uri += `:${c.naive_port}`;
  if (c.name) uri += `#${encodeURIComponent(c.name)}`;
  return uri;
}

export function build_tuic_standard_link(c) {
  if (!c || !c.tuic_json) return 6;
  let json;
  try {
    json = JSON.parse(Base64.decode(c.tuic_json));
  } catch {
    return 6;
  }
  if (json && get_tuic_relay_server(json) && Object.keys(json).some((k) => !['relay', 'local', 'log_level', 'lazy'].includes(k))) {
    return 'tuic-raw-json';
  }
  if (json && json.relay) {
    const uriFields = [
      'server', 'uuid', 'password', 'ip', 'sni', 'server_name', 'alpn', 'udp_relay_mode',
      'congestion_control', 'skip_cert_verify', 'disable_sni', 'zero_rtt_handshake', 'startup_mode', 'lazy',
    ];
    if (Object.keys(json.relay).some((k) => !uriFields.includes(k))) return 'tuic-raw-json';
  }
  if (!json || !json.relay || !json.relay.server || !json.relay.uuid || !json.relay.password) return 6;
  const relay = json.relay;
  const serverInfo = split_share_host_port(relay.server);
  if (!serverInfo.host) return 6;
  const params = [];
  if (relay.skip_cert_verify != null) append_share_query_param(params, 'allow_insecure', is_truthy_share_value(relay.skip_cert_verify) ? '1' : '0');
  append_share_query_param(params, 'alpn', isArray(relay.alpn) ? relay.alpn.join(',') : relay.alpn);
  append_share_query_param(params, 'congestion_control', relay.congestion_control);
  append_share_query_param(params, 'udp_relay_mode', relay.udp_relay_mode);
  append_share_query_param(params, 'sni', relay.sni || relay.server_name);
  if (relay.disable_sni != null) append_share_query_param(params, 'disable_sni', is_truthy_share_value(relay.disable_sni) ? '1' : '0');
  if (relay.zero_rtt_handshake != null) append_share_query_param(params, 'zero_rtt_handshake', is_truthy_share_value(relay.zero_rtt_handshake) ? '1' : '0');
  append_share_query_param(params, 'ip', relay.ip);
  let uri = `tuic://${encodeURIComponent(relay.uuid)}:${encodeURIComponent(relay.password)}@${format_share_remote_host(serverInfo.host)}`;
  if (serverInfo.port) uri += `:${serverInfo.port}`;
  if (params.length) uri += `?${params.join('&')}`;
  if (c.name) uri += `#${encodeURIComponent(c.name)}`;
  return uri;
}

export function build_hy2_standard_link(c) {
  if (!c || !c.hy2_server || !c.hy2_pass) return 5;
  const params = [];
  const host = format_share_remote_host(c.hy2_server);
  const auth = encodeURIComponent(c.hy2_pass);
  const port = c.hy2_port || '';
  let obfs = c.hy2_obfs;
  if (obfs == '1') obfs = 'salamander';
  else if (obfs == '0') obfs = '';
  append_share_query_param(params, 'obfs', obfs);
  append_share_query_param(params, 'obfs-password', c.hy2_obfs_pass);
  append_share_query_param(params, 'sni', c.hy2_sni);
  if (is_truthy_share_value(c.hy2_ai)) append_share_query_param(params, 'insecure', '1');
  append_share_query_param(params, 'pinSHA256', c.hy2_pcs);
  if (c.hy2_hop_interval) append_share_query_param(params, 'hopInterval', `${c.hy2_hop_interval}s`);
  let uri = `hysteria2://${auth}@${host}`;
  if (port && port !== '443') uri += `:${port}`;
  uri += '/';
  if (params.length) uri += `?${params.join('&')}`;
  if (c.name) uri += `#${encodeURIComponent(c.name)}`;
  return uri;
}

export function build_anytls_standard_link(c) {
  if (!c || !c.anytls_server || !c.anytls_pass) return 8;
  const password = decode_legacy_anytls_pass_if_needed(c.anytls_pass);
  if (!password) return 8;
  const params = [];
  append_share_query_param(params, 'disable-reuse', c.anytls_no_reuse);
  append_share_query_param(params, 'dial-timeout', c.anytls_dial_timeout);
  append_share_query_param(params, 'idle-session-check-interval', c.anytls_idle_check);
  append_share_query_param(params, 'idle-session-timeout', c.anytls_idle_timeout);
  append_share_query_param(params, 'min-idle-session', c.anytls_min_idle);
  append_share_query_param(params, 'sni', c.anytls_sni);
  append_share_query_param(params, 'pcs', c.anytls_pcs);
  if (is_truthy_share_value(c.anytls_ai)) append_share_query_param(params, 'insecure', '1');
  let uri = `anytls://${encodeURIComponent(password)}@${format_share_remote_host(c.anytls_server)}`;
  if (c.anytls_port) uri += `:${c.anytls_port}`;
  uri += '/';
  if (params.length) uri += `?${params.join('&')}`;
  if (c.name) uri += `#${encodeURIComponent(c.name)}`;
  return uri;
}

export function build_mieru_standard_link(c) {
  if (!c || !c.mieru_server || !c.mieru_port || !c.mieru_user || !c.mieru_pass) return 9;
  const host = format_share_remote_host(c.mieru_server);
  const port = trimStr(c.mieru_port);
  const transport = String(c.mieru_transport || 'TCP').toUpperCase() === 'UDP' ? 'UDP' : 'TCP';
  const params = [];
  append_share_query_param(params, 'profile', c.name || 'default');
  append_share_query_param(params, 'port', port);
  append_share_query_param(params, 'protocol', transport);
  if (c.mieru_mtu) append_share_query_param(params, 'mtu', c.mieru_mtu);
  append_share_query_param(params, 'multiplexing', c.mieru_mux || 'MULTIPLEXING_LOW');
  append_share_query_param(params, 'handshake-mode', c.mieru_handshake || 'HANDSHAKE_STANDARD');
  if (c.mieru_tp) append_share_query_param(params, 'traffic-pattern', c.mieru_tp);
  let uri = `mierus://${encodeURIComponent(c.mieru_user)}:${encodeURIComponent(c.mieru_pass)}@${host}`;
  if (params.length) uri += `?${params.join('&')}`;
  if (c.name) uri += `#${encodeURIComponent(c.name)}`;
  return uri;
}

export function build_node_derived_info(obj, getChainSummary) {
  if (!obj) return obj;
  if (obj.type == '7' && obj.tuic_json) {
    try {
      const tuicJson = JSON.parse(Base64.decode(obj.tuic_json));
      const tuicServer = get_tuic_relay_host(tuicJson);
      if (tuicServer) obj.server = tuicServer;
    } catch {
      // ignore
    }
  }
  if (obj.type == '9' && obj.anytls_server) obj.server = obj.anytls_server;
  if (obj.type == '11' && obj.mieru_server) obj.server = obj.mieru_server;
  if (obj.type == '10' && typeof getChainSummary === 'function') obj.server = getChainSummary(obj);

  let jsonField = '';
  if (obj.v2ray_use_json == '1' && obj.v2ray_json) jsonField = obj.v2ray_json;
  if (obj.xray_use_json == '1' && obj.xray_json) jsonField = obj.xray_json;
  if (jsonField) {
    try {
      const json = JSON.parse(Base64.decode(jsonField));
      let serverAddr = '';
      let serverProt = '';
      const parseOutbound = (target) => {
        if (!target) return;
        if (target.settings && isArray(target.settings.servers) && target.settings.servers.length && target.settings.servers[0]) {
          serverAddr = target.settings.servers[0].address || serverAddr;
        }
        if (target.settings && isArray(target.settings.vnext) && target.settings.vnext.length && target.settings.vnext[0]) {
          serverAddr = target.settings.vnext[0].address || serverAddr;
        }
        if (!serverAddr && target.settings && target.settings.address) serverAddr = target.settings.address;
        serverProt = target.protocol || serverProt;
        if (target.streamSettings && target.streamSettings.network === 'xdrive') obj.xray_transport = 'xdrive';
      };
      if ('outbound' in json) parseOutbound(isArray(json.outbound) ? json.outbound[0] : json.outbound);
      if ('outbounds' in json) parseOutbound(isArray(json.outbounds) ? json.outbounds[0] : json.outbounds);
      if (serverProt === 'shadowsocks') serverProt = 'ss';
      obj.server = serverAddr;
      obj.protoc = serverProt;
    } catch {
      // ignore
    }
  }
  return obj;
}

export function normalize_fss_node_for_ui(nodeId, raw, getChainSummary) {
  if (!raw) return null;
  const obj = { node: String(nodeId), type: String(raw.type || '') };
  for (const field in raw) {
    if (field.indexOf('_') === 0 || is_node_runtime_field(field)) continue;
    const value = typeof raw[field] === 'undefined' || raw[field] === null ? '' : String(raw[field]);
    if (is_node_b64_field(field) && value) {
      obj[field] = schema2_b64_value_for_ui(raw, field, value);
    } else if (is_node_raw_secret_field(field)) {
      obj[field] = decode_legacy_anytls_pass_if_needed(value);
    } else if (is_node_bool_field(field)) {
      obj[field] = value == '1' ? '1' : '0';
    } else {
      obj[field] = normalize_node_empty_default(obj.type, field, value);
    }
  }
  for (let i = 0; i < NODE_BOOL_FIELDS.length; i++) {
    const f = NODE_BOOL_FIELDS[i];
    obj[f] = obj[f] == '1' ? '1' : '0';
  }
  for (const defaultField in get_node_empty_default_map(obj.type)) {
    obj[defaultField] = normalize_node_empty_default(obj.type, defaultField, obj[defaultField]);
  }
  obj.server = typeof raw.server === 'undefined' ? '' : String(raw.server);
  if (!obj.xray_prot && obj.type === '4') obj.xray_prot = 'vless';
  return build_node_derived_info(obj, getChainSummary);
}

// ============================================================================
// SmartDNS & ChinaDNS Pure Payload / Cache Encoders & Decoders
// ============================================================================

export function normalize_smartdns_mode_value(value) {
  const s = String(value || '');
  return SMARTDNS_LEGACY_MODE_MAP[s] || s || '3';
}

export function smartdns_short_hash(str) {
  let h = 2166136261;
  const s = String(str || '');
  for (let i = 0; i < s.length; i++) {
    h ^= s.charCodeAt(i);
    h += (h << 1) + (h << 4) + (h << 7) + (h << 8) + (h << 24);
  }
  return (h >>> 0).toString(16);
}

export function smartdns_clamp_int(val, lo, hi, def) {
  const n = parseInt(val, 10);
  if (Number.isNaN(n)) return def;
  if (n < lo) return lo;
  if (n > hi) return hi;
  return n;
}

export function normalize_smartdns_dns_item(item) {
  if (!item || typeof item !== 'object') return null;
  const proto = String(item.proto || '').toLowerCase();
  if (SMARTDNS_PROTO_LIST.indexOf(proto) === -1) return null;
  const kind = item.kind === 'isp' ? 'isp' : item.kind === 'custom' ? 'custom' : 'preset';
  const normalized = {
    id: String(item.id || ''),
    proto,
    provider: String(item.provider || ''),
    description: String(item.description || ''),
    kind,
    isp: kind === 'isp' ? 1 : 0,
  };
  if (normalized.kind === 'isp') {
    const slot = String(item.slot || '');
    if (!['1', '2', 'v6_1', 'v6_2'].includes(slot)) return null;
    normalized.slot = slot;
    normalized.id = normalized.id || `isp_udp_${slot}`;
    normalized.net = String(item.net || 'ipv4');
    return normalized;
  }
  if (proto === 'dot') {
    normalized.host = trimStr(item.host);
    normalized.host_ip = trimStr(item.host_ip);
    normalized.port = parseInt(item.port || 853, 10) || 853;
    normalized.net = String(item.net || ((normalized.host_ip || normalized.host).indexOf(':') !== -1 ? 'ipv6' : 'ipv4'));
    if (!normalized.host) return null;
    if (kind !== 'custom' && !normalized.host_ip) return null;
    normalized.id =
      normalized.id ||
      (kind === 'custom'
        ? `cus_dot_${smartdns_short_hash(`${normalized.host}:${normalized.port}@${normalized.host_ip}`)}`
        : `dot_${normalized.host}_${normalized.host_ip}_${normalized.port}`);
    return normalized;
  }
  if (proto === 'doh' || proto === 'h3') {
    normalized.url = trimStr(item.url);
    normalized.host = trimStr(item.host);
    normalized.host_ip = trimStr(item.host_ip);
    normalized.port = parseInt(item.port || 443, 10) || 443;
    if (!normalized.url) return null;
    if (proto === 'doh' && !/^https:\/\/[A-Za-z0-9._:\[\]-]+(\/[A-Za-z0-9._~\/?=&%+:@-]*)?$/.test(normalized.url)) return null;
    if (proto === 'h3' && !/^h3:\/\/[A-Za-z0-9._:\[\]-]+(\/[A-Za-z0-9._~\/?=&%+:@-]*)?$/.test(normalized.url)) return null;
    if (!normalized.host) {
      const um = normalized.url.match(/^[a-z0-9]+:\/\/(?:\[([^\]]+)\]|([^\/:?#]+))/i);
      normalized.host = um ? (um[1] || um[2] || '') : '';
    }
    normalized.net = String(item.net || ((normalized.host_ip || normalized.host).indexOf(':') !== -1 ? 'ipv6' : 'ipv4'));
    normalized.id = normalized.id || `cus_${proto}_${smartdns_short_hash(`${normalized.url}@${normalized.host_ip}`)}`;
    return normalized;
  }
  if (proto === 'doq') {
    normalized.url = trimStr(item.url);
    normalized.host = trimStr(item.host);
    normalized.host_ip = trimStr(item.host_ip);
    normalized.port = parseInt(item.port || 853, 10) || 853;
    if (!normalized.url && normalized.host) {
      const fmtH = normalized.host.indexOf(':') !== -1 ? `[${normalized.host}]` : normalized.host;
      normalized.url = `quic://${fmtH}:${normalized.port}`;
    }
    if (!normalized.url || !/^quic:\/\/[A-Za-z0-9._:\[\]-]+(:[0-9]{1,5})?$/.test(normalized.url)) return null;
    if (!normalized.host) {
      const qm = normalized.url.match(/^quic:\/\/(?:\[([^\]]+)\]|([^\/:?#]+))(?::(\d+))?$/i);
      if (qm) {
        normalized.host = qm[1] || qm[2] || '';
        if (qm[3]) normalized.port = parseInt(qm[3], 10) || 853;
      }
    }
    normalized.net = String(item.net || ((normalized.host_ip || normalized.host).indexOf(':') !== -1 ? 'ipv6' : 'ipv4'));
    normalized.id = normalized.id || `cus_doq_${smartdns_short_hash(`${normalized.url}@${normalized.host_ip}`)}`;
    return normalized;
  }
  normalized.addr = trimStr(item.addr);
  normalized.port = parseInt(item.port || 53, 10) || 53;
  normalized.net = String(item.net || (normalized.addr.indexOf(':') !== -1 ? 'ipv6' : 'ipv4'));
  if (!normalized.addr) return null;
  normalized.id =
    normalized.id ||
    `${kind === 'custom' ? 'cus_' : ''}${proto}_${
      kind === 'custom' ? smartdns_short_hash(`${normalized.addr}:${normalized.port}`) : `${normalized.addr}_${normalized.port}`
    }`;
  return normalized;
}

export function build_smartdns_dns_payload(items, limit = SMARTDNS_GROUP_LIMIT) {
  const seen = {};
  const payload = [];
  const list = Array.isArray(items) ? items : [];
  for (let i = 0; i < list.length; i++) {
    const normalized = normalize_smartdns_dns_item(list[i]);
    if (!normalized || !normalized.id || seen[normalized.id]) continue;
    seen[normalized.id] = true;
    payload.push(normalized);
    if (payload.length >= limit) break;
  }
  return { version: 1, items: payload };
}

export function encode_smartdns_payload(items, limit = SMARTDNS_GROUP_LIMIT, emptyAsBlank = false) {
  const payload = build_smartdns_dns_payload(items || [], limit);
  if (emptyAsBlank && !payload.items.length) return '';
  return SMARTDNS_STORAGE_PREFIX + base64_encode_utf8(JSON.stringify(payload));
}

export function decode_smartdns_stored_items(storedValue, limit = SMARTDNS_GROUP_LIMIT, forceCustom = false) {
  let encoded = String(storedValue || '');
  if (encoded.indexOf(SMARTDNS_STORAGE_PREFIX) === 0) encoded = encoded.slice(SMARTDNS_STORAGE_PREFIX.length);
  let rawItems = [];
  if (encoded) {
    try {
      const parsed = JSON.parse(base64_decode_utf8(encoded));
      if (parsed && Array.isArray(parsed.items)) rawItems = parsed.items;
    } catch {
      rawItems = [];
    }
  }
  if (forceCustom) {
    rawItems = rawItems
      .filter((x) => x && typeof x === 'object')
      .map((x) => ({ ...x, kind: 'custom', isp: 0 }));
  }
  return build_smartdns_dns_payload(rawItems, limit).items;
}

export function smartdns_decode_cache_cfg(b64, dbSs = null) {
  const out = { ...SMARTDNS_CACHE_DEFAULTS };
  const raw = b64 || (dbSs && dbSs.ss_basic_smrt_cache_cfg) || '';
  if (!raw) return out;
  try {
    const obj = JSON.parse(Base64.decode(raw));
    if (obj && typeof obj === 'object') {
      out.enable = smartdns_clamp_int(obj.enable, 0, 1, 1);
      out.size = smartdns_clamp_int(obj.size, 0, 65536, 4096);
      out.ttl_min = smartdns_clamp_int(obj.ttl_min, 0, 86400, 0);
      out.ttl_max = smartdns_clamp_int(obj.ttl_max, 0, 604800, 600);
      out.ttl_reply_max = smartdns_clamp_int(obj.ttl_reply_max, 0, 86400, 60);
      out.prefetch = smartdns_clamp_int(obj.prefetch, 0, 1, 1);
      out.serve_expired = smartdns_clamp_int(obj.serve_expired, 0, 1, 1);
      out.serve_expired_ttl = smartdns_clamp_int(obj.serve_expired_ttl, 0, 604800, 3600);
      out.serve_expired_reply_ttl = smartdns_clamp_int(obj.serve_expired_reply_ttl, 0, 3600, 3);
      out.persist = smartdns_clamp_int(obj.persist, 0, 1, 0);
      out.checkpoint = smartdns_clamp_int(obj.checkpoint, 60, 86400, 3600);
    }
  } catch {
    // ignore
  }
  return out;
}

export function smartdns_decode_nocache_text(b64, dbSs = null) {
  const raw = typeof b64 === 'string' ? b64 : (dbSs && dbSs.ss_basic_smrt_nocache) || '';
  const cfgRaw = (dbSs && dbSs.ss_basic_smrt_cache_cfg) || '';
  if (!raw) return cfgRaw ? '' : 'asuscomm.com';
  try {
    return Base64.decode(raw) || '';
  } catch {
    return '';
  }
}

export function chinadns_decode_cache_cfg(b64, dbSs = null) {
  const out = { ...CHINADNS_CACHE_DEFAULTS };
  const raw = b64 || (dbSs && dbSs.ss_basic_chng_cache_cfg) || '';
  if (!raw) return out;
  try {
    const obj = JSON.parse(Base64.decode(raw));
    if (obj && typeof obj === 'object') {
      out.enable = smartdns_clamp_int(obj.enable, 0, 1, 1);
      out.size = smartdns_clamp_int(obj.size, 0, 65536, 4096);
      out.ttl_min = smartdns_clamp_int(obj.ttl_min, 0, 86400, 0);
      out.ttl_max = smartdns_clamp_int(obj.ttl_max, 0, 604800, 600);
      out.nodata_ttl = smartdns_clamp_int(obj.nodata_ttl, 0, 3600, 60);
      out.stale = smartdns_clamp_int(obj.stale, 0, 604800, 3600);
      out.refresh = smartdns_clamp_int(obj.refresh, 0, 100, 20);
      out.persist = smartdns_clamp_int(obj.persist, 0, 1, 0);
      out.verdict_enable = smartdns_clamp_int(obj.verdict_enable, 0, 1, 1);
      out.verdict_size = smartdns_clamp_int(obj.verdict_size, 0, 65536, 4096);
      out.verdict_persist = smartdns_clamp_int(obj.verdict_persist, 0, 1, 0);
    }
  } catch {
    // ignore
  }
  return out;
}

export function chinadns_decode_nocache_text(b64, dbSs = null) {
  const raw = typeof b64 === 'string' ? b64 : (dbSs && dbSs.ss_basic_chng_nocache) || '';
  const cfgRaw = (dbSs && dbSs.ss_basic_chng_cache_cfg) || '';
  if (!raw) return cfgRaw ? '' : 'asuscomm.com';
  try {
    return Base64.decode(raw) || '';
  } catch {
    return '';
  }
}

// ============================================================================
// Subscription Profile Pure Builders
// ============================================================================

export function slugify_subscription_profile_identity(raw, fallback = 'sub') {
  const slug = String(raw || '').toLowerCase().replace(/[^a-z0-9]+/g, '_').replace(/^_+|_+$/g, '');
  return slug || String(fallback || 'sub');
}

export function build_subscription_profile_scope(item) {
  const o = item || {};
  const lastGroup = trimStr(o.last_group);
  const lastUrlHash = trimStr(o.last_url_hash);
  if (!lastGroup) return '';
  let scope = slugify_subscription_profile_identity(lastGroup, 'sub');
  if (lastUrlHash) scope += `_${lastUrlHash}`;
  return scope;
}

export function parse_subscription_profile_record(raw) {
  const s = trimStr(raw);
  if (!s) return null;
  if (s.charAt(0) === '{') {
    try {
      return JSON.parse(s);
    } catch {
      // fall through
    }
  }
  try {
    return JSON.parse(base64_decode_utf8(s));
  } catch {
    return null;
  }
}

export function build_subscription_profile_item(profileId, profileJson, stateJson, countNodesFn = null) {
  const profile = profileJson || {};
  const state = stateJson || {};
  const item = {
    id: String(profile.id || profileId || ''),
    name: String(profile.name || ''),
    url: String(profile.url || ''),
    enabled: profile.enabled !== false,
    subscribe_mode: String(profile.subscribe_mode || '7'),
    download_policy: String((profile.download && profile.download.policy) || profile.download_policy || 'auto'),
    ua_mode: String((profile.ua && profile.ua.mode) || profile.ua_mode || 'fixed'),
    ua_preset: String((profile.ua && profile.ua.preset) || profile.ua_preset || 'default'),
    ua_custom: String((profile.ua && profile.ua.custom) || profile.ua_custom || ''),
    exclude: String((profile.filter && profile.filter.exclude) || profile.exclude || ''),
    include: String((profile.filter && profile.filter.include) || profile.include || ''),
    keep_info_node: true,
    allow_insecure:
      (((profile.flags && profile.flags.allow_insecure) === true) || profile.allow_insecure === true) &&
      !(((profile.flags && profile.flags.force_secure) === true) || profile.force_secure === true),
    force_secure: ((profile.flags && profile.flags.force_secure) === true) || profile.force_secure === true,
    node_log: true,
    hy2_up: String((profile.hy2 && profile.hy2.up) || profile.hy2_up || ''),
    hy2_dl: String((profile.hy2 && profile.hy2.dl) || profile.hy2_dl || ''),
    hy2_tfo_switch: String((profile.hy2 && profile.hy2.tfo_switch) || profile.hy2_tfo_switch || '2'),
    hy2_cg_opt: String((profile.hy2 && profile.hy2.cg_opt) || profile.hy2_cg_opt || 'bbr'),
    schedule_enabled: ((profile.schedule && profile.schedule.enabled) !== false) && profile.schedule_enabled !== false,
    schedule_type: String((profile.schedule && profile.schedule.type) || profile.schedule_type || '1'),
    schedule_week: String((profile.schedule && profile.schedule.week) || profile.schedule_week || '1'),
    schedule_day: String((profile.schedule && profile.schedule.day) || profile.schedule_day || '7'),
    schedule_hour: String((profile.schedule && profile.schedule.hour) || profile.schedule_hour || '3'),
    schedule_minute: String((profile.schedule && profile.schedule.minute) || profile.schedule_minute || '5'),
    schedule_interval_value: String((profile.schedule && profile.schedule.interval_value) || profile.schedule_interval_value || '1'),
    schedule_interval_unit: String((profile.schedule && profile.schedule.interval_unit) || profile.schedule_interval_unit || '2'),
    schedule_custom_hours: String((profile.schedule && profile.schedule.custom_hours) || profile.schedule_custom_hours || ''),
    last_ok_ts: parseInt(state.last_ok_ts || 0, 10) || 0,
    last_error_ts: parseInt(state.last_error_ts || 0, 10) || 0,
    last_error: String(state.last_error || ''),
    last_url_hash: String(state.last_url_hash || ''),
    last_group: String(state.last_group || ''),
    last_download_tool: String(state.last_download_tool || ''),
    last_download_path: String(state.last_download_path || ''),
    last_ua_mode: String(state.last_ua_mode || ''),
    last_ua_preset: String(state.last_ua_preset || ''),
  };
  item.node_count = typeof countNodesFn === 'function' ? countNodesFn(item) : 0;
  return item;
}

export function build_subscription_profiles_payload_from_dbus(result, countNodesFn = null) {
  const payload = { version: 1, items: [] };
  const prefix = 'ss_subprof_';
  const rawIds = trimStr((result || {}).ss_subprof_ids);
  const ids = rawIds ? rawIds.split(',').map((x) => trimStr(x)).filter(Boolean) : [];
  const seen = {};
  ids.forEach((id) => { seen[id] = true; });
  for (const key in result || {}) {
    if (!Object.prototype.hasOwnProperty.call(result, key)) continue;
    if (key === 'ss_subprof_ids' || key.indexOf(prefix) !== 0 || /_state$/.test(key)) continue;
    const pid = key.slice(prefix.length);
    if (!pid || seen[pid]) continue;
    ids.push(pid);
    seen[pid] = true;
  }
  for (let j = 0; j < ids.length; j++) {
    const curId = ids[j];
    const pJson = parse_subscription_profile_record((result || {})[prefix + curId]);
    const sJson = parse_subscription_profile_record((result || {})[`${prefix}${curId}_state`]) || {};
    if (!pJson) continue;
    payload.items.push(build_subscription_profile_item(curId, pJson, sJson, countNodesFn));
  }
  return payload;
}

export function generate_subscription_profile_id() {
  const rand = Math.floor(Math.random() * 0xffff).toString(16).padStart(4, '0');
  return `sub_${Date.now().toString(36)}_${rand}`;
}

// ============================================================================
// Webtest Pure Parsers & Encoders
// ============================================================================

export function is_latency_transient_state(value) {
  const v = String(value || '');
  return (
    v.indexOf('waiting') === 0 ||
    v.indexOf('loading') === 0 ||
    v.indexOf('booting') === 0 ||
    v.indexOf('queued') === 0 ||
    v.indexOf('warming') === 0 ||
    v.indexOf('testing') === 0
  );
}

export function is_latency_terminal_state(value) {
  const v = trimStr(value);
  if (!v || v === '-') return false;
  return !is_latency_transient_state(v);
}

export function encode_node_id_spec(nodeIds) {
  const nums = [];
  const seen = {};
  for (let i = 0; i < (nodeIds || []).length; i++) {
    const n = parseInt(nodeIds[i], 10);
    if (!n || n <= 0 || seen[n]) continue;
    seen[n] = true;
    nums.push(n);
  }
  if (!nums.length) return '';
  nums.sort(compare);
  const parts = [];
  let start = nums[0];
  let prev = nums[0];
  for (let j = 1; j < nums.length; j++) {
    if (nums[j] === prev + 1 && nums[j] - start <= 2000) {
      prev = nums[j];
    } else {
      parts.push(start === prev ? String(start) : `${start}-${prev}`);
      start = nums[j];
      prev = nums[j];
    }
  }
  parts.push(start === prev ? String(start) : `${start}-${prev}`);
  return parts.join('.');
}

export function parse_webtest_lines(res) {
  const array = [];
  String(res || '').split(/\r?\n/).forEach((line) => {
    if (!line) return;
    const idx = line.indexOf('>');
    if (idx === -1) return;
    const key = line.substring(0, idx).trim();
    const val = line.substring(idx + 1).trim();
    if (!key) return;
    array.push([key, val]);
  });
  return array;
}

export function parse_webtest_complete(res) {
  const lines = String(res || '').split(/\r?\n/);
  const merged = {};
  let hasStop = false;
  lines.forEach((line) => {
    const idx = line.indexOf('>');
    if (idx === -1) return;
    const key = line.substring(0, idx).trim();
    const val = line.substring(idx + 1).trim();
    if (!key || key === 'refresh') return;
    if (key === 'stop') {
      hasStop = true;
      return;
    }
    if (Object.prototype.hasOwnProperty.call(merged, key) && is_latency_terminal_state(merged[key]) && is_latency_transient_state(val)) {
      return;
    }
    merged[key] = val;
  });
  const list = Object.entries(merged);
  return { list, complete: hasStop && list.length > 0 };
}

export function get_node_card_section_display_label(label) {
  const text = String(label || '');
  const match = text.match(/^(.*)_([0-9a-fA-F]{4})$/);
  return match && match[1] ? match[1] : text;
}

export function decode_node_conf_for_vue(nodeId, c, chainPairResolver = null) {
  if (!c) return null;
  const out = { id: String(nodeId) };
  for (const k in c) {
    if (!Object.prototype.hasOwnProperty.call(c, k) || k === 'node' || k === 'protoc' || k.indexOf('_') === 0) continue;
    out[k] = c[k] == null ? '' : String(c[k]);
  }
  if (out.password) {
    try { out.password = Base64.decode(out.password); } catch {}
  }
  if (out.naive_pass) {
    try { out.naive_pass = Base64.decode(out.naive_pass); } catch {}
  }
  if (out.anytls_pass) {
    out.anytls_pass = decode_legacy_anytls_pass_if_needed(out.anytls_pass);
  }
  if (out.v2ray_json) {
    try { out.v2ray_json = format_node_json(Base64.decode(out.v2ray_json)); } catch {}
  }
  if (out.xray_json) {
    try { out.xray_json = format_node_json(Base64.decode(out.xray_json)); } catch {}
  }
  if (out.tuic_json) {
    try { out.tuic_json = format_node_json(Base64.decode(out.tuic_json)); } catch {}
  }
  if (String(out.type || '') === '10' && typeof chainPairResolver === 'function') {
    const pair = chainPairResolver(c);
    if (pair && pair.relayId) out.chain_relay_id = String(pair.relayId);
    if (pair && pair.landingId) out.chain_landing_id = String(pair.landingId);
  }
  return out;
}

export function build_schema2_postsave_request_pure(id, fields, getRawNode, schema = 2) {
  if (schema != 2 || !fields) return null;
  const ids = [];
  const seen = {};
  for (const key in fields) {
    if (!Object.prototype.hasOwnProperty.call(fields, key)) continue;
    const match = key.match(/^fss_node_(\d+)$/);
    if (!match || seen[match[1]]) continue;
    const payload = decode_schema2_node_payload_value(fields[key]);
    const raw = typeof getRawNode === 'function' ? getRawNode(match[1]) : null;
    if (!schema2_payload_needs_postsave_rebuild_with_raw(raw, payload)) continue;
    seen[match[1]] = true;
    ids.push(match[1]);
  }
  if (!ids.length) return null;
  return { id, method: 'ss_node_postsave.sh', params: ['rebuild', ids.join(',')], fields };
}

export { compact_node_json, format_node_json };
