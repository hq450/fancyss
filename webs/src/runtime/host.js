// Headless Vue 3 host runtime for fancyss 3.7.0.
// Owns all router DBus state, WS-first transport, live status, webtest latency,
// subscriptions, SmartDNS/ChinaDNS settings, backup/pack/restore, and save/apply
// orchestration — with ZERO legacy hidden-DOM inputs and ZERO layer.js calls.

import { reactive } from 'vue';
import { resolveCnNodeIds, serializeCnNodeSelection } from './cn-nodes.js';
import {
  Base64,
  base64_decode_utf8,
  base64_encode_utf8,
  compact_node_json,
  compare,
  compfilter,
  downloadNodeJson,
  E,
  format_node_json,
  getActionProgressMeta,
  htmlEscape,
  isJSON,
  isObjectEmpty,
  normalize_rule_custom_hours,
  trimStr,
  validateWblistFields,
  versionCompare,
} from './utils.js';
import {
  ALLOW_INSECURE_NOTICE,
  CHINADNS_CACHE_DEFAULTS,
  LATENCY_CHINA_URLS,
  LATENCY_FOREIGN_URLS,
  NODE_BOOL_FIELDS,
  NODE_FIELD_REWRITE_LIST,
  SMARTDNS_CACHE_DEFAULTS,
  SMARTDNS_CUSTOM_LIMIT,
  SMARTDNS_GROUP_LIMIT,
  Socks5Form,
  build_anytls_standard_link,
  build_hy2_standard_link,
  build_mieru_standard_link,
  build_naive_standard_link,
  build_node_derived_info,
  build_schema2_postsave_request_pure,
  build_smartdns_dns_payload,
  build_socks5_standard_link,
  build_subscription_profile_scope,
  build_subscription_profiles_payload_from_dbus,
  build_trojan_standard_link,
  build_tuic_standard_link,
  build_xray_standard_link,
  chinadns_decode_cache_cfg,
  chinadns_decode_nocache_text,
  decode_legacy_anytls_pass_if_needed,
  decode_node_conf_for_vue,
  decode_schema2_node_payload_value,
  decode_smartdns_stored_items,
  encode_node_id_spec,
  encode_schema2_node_payload,
  encode_smartdns_payload,
  generate_subscription_profile_id,
  get_chain_broken_info_by_state,
  get_node_card_protocol_class,
  get_node_card_section_display_label,
  get_node_display_type_label,
  get_node_empty_default,
  get_static_node_cfg_err,
  get_tuic_relay_host,
  is_latency_terminal_state,
  is_latency_transient_state,
  is_node_bool_field,
  is_node_runtime_field,
  is_private_ipv4_host,
  is_private_xray_host,
  is_pure_socks_node_conf,
  is_wireguard_node_conf,
  is_truthy_share_value,
  normalize_fss_node_for_ui,
  normalize_schema2_node_timestamp,
  normalize_smartdns_mode_value,
  parse_airport_dns_conflicts,
  parse_cfg_err_map,
  parse_webtest_complete,
  parse_webtest_lines,
  prune_schema2_node_payload,
  sanitize_node_payload_value,
  savedXrayMigration,
  schema2_payload_changes_direct_domains_with_raw,
  schema2_payload_has_material_changes_with_raw,
  schema2_payload_needs_postsave_rebuild_with_raw,
  should_show_xray_flow,
  smartdns_decode_cache_cfg,
  smartdns_decode_nocache_text,
  strip_legacy_node_fields,
  translate_xray_cfg_err,
  validate_xray_node_json,
  format_share_remote_host,
} from './nodes.js';
import { fssUi, uiState } from './ui-state.js';
import { sanitizeSingleLineText, truncateSingleLineText } from '../shunt/schema.js';

const w = typeof window !== 'undefined' ? window : globalThis;

// Reactive shell state consumed by AppShell.vue & global modals
export const shellState = reactive({
  ready: false,
  loading: true,
  loadError: '',
  activeTab: 0,
  userSwitchedTab: false,
  skin: 'ASUSWRT',
  pkg: {
    name: 'fancyss',
    arch: 'unknown',
    type: 'full',
    exta: '',
    fullName: 'fancyss_unknown_full',
    model: 'Router',
    versionLocal: '',
    versionRemote: '',
    versionRemotePrerelease: false,
    hasUpdate: false,
  },
  updateSettings: {
    channel: 'stable',
    proxy: true,
    mirror: 'auto',
    customMirror: '',
  },
  updateCheck: {
    loading: false,
    checked: false,
    ok: false,
    error: '',
    data: null,
  },
  enabled: false,
  mode: '7',
  runningNodeId: '',
  selectedNodeId: '',
  runningNodeName: '',
  runningNodeTypeLabel: '',
  nodeCount: 0,
  proxyIpv6: false,
  ipv6ServiceEnabled: false,
  wsAvailable: false,
  status: {
    ipv6Mode: false,
    foreignText: '国外连接 - Waiting...',
    foreignIpv6Text: '国外IPv6 - Waiting...',
    chinaText: '国内连接 - Waiting...',
    tip: '',
    hasValidPayload: false,
  },
  uptime: {
    baseSeconds: -1,
    syncedAtMs: 0,
    heroTheme: 'globe',
  },
  runtime: {
    state: 'unknown', // 'running' | 'suspended' | 'stopped' | 'unknown'
    suspendCode: '',
    suspendReason: '',
    suspendSince: 0,
  },
  notices: {
    enabled: true,
    fixedItems: [],
    scrollItems: [],
    scrollLines: 1,
    scrollMs: 5000,
    adsUrl1: '',
    adsDes1: '',
  },
  latencySettings: {
    furl: LATENCY_FOREIGN_URLS[0],
    curl: LATENCY_CHINA_URLS[0],
    cnNodes: '',
    cruOpts: '0',
    cruTime: '15',
    webTime: '30',
  },
  statusMonitor: {
    bg: false,
    interval: '2',
    furl: LATENCY_FOREIGN_URLS[0],
    curl: LATENCY_CHINA_URLS[0],
  },
  airportConflicts: null,
  airportSpecialIds: [],
  revisionTick: 0,
});

// Internal authoritative runtime stores (synced to window.* for ss-admin.js / ss-shunt-page.js)
let db_ss = {};
let db_fss = {};
let confs = {};
let ss_nodes = [];
let fss_nodes_raw = {};
let node_max = 0;
let node_nu = 0;
let nodeLatencyStateMap = {};
let invalidLatencyIds = {};
let airportSpecialIdSet = new Set();
let subscribeProfilesState = [];
let subscribeProfileMap = {};
let subscribeProfileScopeMap = {};
let wanDnsAddresses = {};
let wanDnsLoaded = false;
let RULE_SUMMARY_CACHE = null;
let smartdnsDnsGroups = { chn: { version: 1, items: [] }, gfw: { version: 1, items: [] } };
let smartdnsCustomPools = { chn: [], gfw: [] };
let dns_log = { ss_basic_logname: 'dns_cdn' };
let prepared_route_files = {};
let pending_route_callbacks = {};
let route_file_log_outcomes = {};
let route_file_log_errors = {};

let ws_flag = 0;
let ws_enable = 1;
let ws_probe_pending = false;
let ws_probed_once = false;
let wss = null;
let wss_open = 0;
let status_front_ws_direct = false;
let statusFrontPending = false;
let statusFrontHttpPending = false;
let statusBackHttpPending = false;
let statusFrontHasValidPayload = false;
let statusFrontPollTimer = null;
let statusBackPollTimer = null;

function isArmHttpdGuardEnabled() {
  if (typeof w.fssIsArmHttpdGuardEnabled === 'function') return !!w.fssIsArmHttpdGuardEnabled();
  const env = getEnv();
  const arch = (w.PKG_ARCH && w.PKG_ARCH !== 'unknown')
    ? w.PKG_ARCH
    : (env.pkgArch && env.pkgArch !== 'unknown' ? env.pkgArch : (db_ss.ss_basic_pkg_arch || shellState.pkg.arch || ''));
  return String(arch).toLowerCase() === 'arm';
}

function runArmHttpdGate(fn, opts) {
  if (typeof w.fssArmHttpdGate === 'function') return w.fssArmHttpdGate(fn, opts);
  fn(() => {});
  return { cancel: () => false };
}
let statusFrontWsWatchdog = null;
let statusEngineModeKey = '';
let suspendPollTimer = null;
let suspendPollInFlight = false;

let wswt = null;
let batch_test_running = false;
let batch_stop_pending = false;
let batch_test_group_key = '';
let batch_test_group_label = '';
let batch_ws_fallback_started = false;
let batch_ws_completed = false;
let batch_ws_last_message_at = 0;
let batch_ws_watchdog_timer = null;
let batchLatencyPollSeq = 0;
let close_latency_flag = 0;
let webtestSnapshotActive = false;
let webtestSnapshotBuffer = '';

let single_test_running = false;
let single_test_node = null;
let singleLatencySocket = null;
let singleLatencyWsOpenTimer = null;
let singleLatencyWsWatchdogTimer = null;
let singleLatencyWsLastMessageAt = 0;
let singleLatencyWsFallbackStarted = false;
let singleLatencyPollSeq = 0;
let latencyReadEpoch = 0;
let webtestFileWsCache = {};
let webtestFileWsPending = {};
let suppressLatencyCacheReloadOnce = false;

let schema2NodeDirectTimer = 0;
let schema2WebtestWarmTimer = 0;
let schema2NodeDeleteQueue = [];
let schema2NodeDeletePendingMap = {};
let schema2NodeDeleteInFlight = false;
let schema2NodeDeleteRefreshTimer = 0;
let node_auto_migrate_attempted = false;
let referenceNoticeShownTs = '';
let emptyNodePopped = false;
let versionFetched = false;
let messageFetched = false;

let procStatusWs = null;
let realtimeLogStartTimer = null;
let textFilePollStates = {};
let runtimeInitialized = false;
let runtimeLiveBound = false;
let _cfgErrCacheRaw = null;
let _cfgErrCacheObj = {};

const ALL_SS_INPUT_KEYS = [
  'ss_basic_mode',
  'ss_basic_interval', 'ss_basic_status_furl', 'ss_basic_status_curl', 'ss_basic_row', 'ss_basic_hero_theme', 'ss_basic_dns_plan',
  'ss_basic_chng_china_net_1_typ', 'ss_basic_chng_china_udp_1_opt', 'ss_basic_chng_china_udp_1_usr',
  'ss_basic_chng_china_tcp_1_opt', 'ss_basic_chng_china_tcp_1_usr', 'ss_basic_chng_china_dot_1_opt', 'ss_basic_chng_china_dot_1_usr',
  'ss_basic_chng_china_net_2_typ', 'ss_basic_chng_china_udp_2_opt', 'ss_basic_chng_china_udp_2_usr',
  'ss_basic_chng_china_tcp_2_opt', 'ss_basic_chng_china_tcp_2_usr', 'ss_basic_chng_china_dot_2_opt', 'ss_basic_chng_china_dot_2_usr',
  'ss_basic_chng_china_net_3_typ', 'ss_basic_chng_china_udp_3_opt', 'ss_basic_chng_china_udp_3_usr',
  'ss_basic_chng_china_tcp_3_opt', 'ss_basic_chng_china_tcp_3_usr', 'ss_basic_chng_china_dot_3_opt', 'ss_basic_chng_china_dot_3_usr',
  'ss_basic_chng_trust_net_1_typ', 'ss_basic_chng_trust_udp_1_opt', 'ss_basic_chng_trust_udp_1_usr',
  'ss_basic_chng_trust_tcp_1_opt', 'ss_basic_chng_trust_tcp_1_usr', 'ss_basic_chng_trust_dot_1_opt', 'ss_basic_chng_trust_dot_1_usr',
  'ss_basic_chng_trust_net_2_typ', 'ss_basic_chng_trust_udp_2_opt', 'ss_basic_chng_trust_udp_2_usr',
  'ss_basic_chng_trust_tcp_2_opt', 'ss_basic_chng_trust_tcp_2_usr', 'ss_basic_chng_trust_dot_2_opt', 'ss_basic_chng_trust_dot_2_usr',
  'ss_basic_chng_trust_net_3_typ', 'ss_basic_chng_trust_udp_3_opt', 'ss_basic_chng_trust_udp_3_usr',
  'ss_basic_chng_trust_tcp_3_opt', 'ss_basic_chng_trust_tcp_3_usr', 'ss_basic_chng_trust_dot_3_opt', 'ss_basic_chng_trust_dot_3_usr',
  'ss_basic_chng', 'ss_basic_smrt',
  'ss_basic_rule_update', 'ss_basic_rule_update_time', 'ss_basic_rule_update_min', 'ss_basic_rule_update_week',
  'ss_basic_rule_update_day', 'ss_basic_rule_update_inter_pre', 'ss_basic_rule_update_inter_hour',
  'ss_basic_rule_update_inter_day', 'ss_basic_rule_update_custom',
  'ssr_subscribe_mode', 'ss_basic_online_links_proxy', 'ss_basic_online_ua',
  'ss_basic_node_update', 'ss_basic_node_update_day', 'ss_basic_node_update_hr',
  'ss_basic_exclude', 'ss_basic_include',
  'ss_reboot_check', 'ss_basic_week', 'ss_basic_day', 'ss_basic_inter_min', 'ss_basic_inter_hour',
  'ss_basic_inter_day', 'ss_basic_inter_pre', 'ss_basic_time_hour', 'ss_basic_time_min',
  'ss_basic_furl', 'ss_basic_curl', 'ss_basic_cn_nodes', 'ss_basic_lt_web_time', 'ss_basic_lt_cru_opts', 'ss_basic_lt_cru_time',
  'ss_basic_lsocks_port', 'ss_basic_lsocks_scope', 'ss_basic_lsocks_mode', 'ss_basic_lsocks_user', 'ss_basic_proxy_probe_mode',
  'ss_basic_hy2_up_speed', 'ss_basic_hy2_dl_speed', 'ss_basic_hy2_tfo_switch', 'ss_basic_hy2_cg_opt',
];

const ALL_SS_CHECK_KEYS = [
  'ss_basic_status_bg',
  'ss_adv_sub', 'ss_basic_tablet', 'ss_basic_noserver', 'ss_basic_node_cards',
  'ss_basic_enable', 'ss_basic_nonetcheck', 'ss_basic_nochnipcheck', 'ss_basic_nofrnipcheck',
  'ss_basic_dns_hijack',
  'ss_basic_chng_china_dns_1_chk', 'ss_basic_chng_china_dns_2_chk', 'ss_basic_chng_china_dns_3_chk',
  'ss_basic_chng_trust_dns_1_chk', 'ss_basic_chng_trust_dns_2_chk', 'ss_basic_chng_trust_dns_3_chk',
  'ss_basic_block_resov',
  'ss_basic_proxy_newb', 'ss_basic_proxy_ipv6', 'ss_basic_router_proxy', 'ss_basic_sniff_override', 'ss_basic_node_ipv4_only', 'ss_basic_lsocks_enable',
  'ss_basic_udpoff', 'ss_basic_udpall', 'ss_basic_block_quic',
  'ss_basic_sub_ai', 'ss_basic_sub_node_log', 'ss_basic_sub_keep_info_node',
];

const ALL_SS_B64_KEYS = [
  'ss_dnsmasq', 'ss_wan_white_ip', 'ss_wan_white_domain',
  'ss_wan_black_ip', 'ss_wan_black_domain', 'ss_online_links', 'ss_basic_custom',
  'ss_basic_router_domains', 'ss_basic_sniff_exclude', 'ss_basic_lsocks_pass',
];

function jq() {
  return w.jQuery || w.$;
}

function getEnv() {
  return (w.FSS_ENV && typeof w.FSS_ENV === 'object') ? w.FSS_ENV : {};
}

function syncGlobalsToWindow() {
  w.db_ss = db_ss;
  w.db_fss = db_fss;
  w.confs = confs;
  w.ss_nodes = ss_nodes;
  w.nodeLatencyStateMap = nodeLatencyStateMap;
  w.ws_flag = ws_flag;
  w.ws_enable = ws_enable;
  w.ws_probe_pending = ws_probe_pending;
}

function has_legacy_schema1_nodes() {
  return Object.keys(db_ss).some((k) => /^ssconf_basic_name_\d+$/.test(k));
}

function get_node_storage_schema() {
  if (db_fss.fss_data_schema == '2') return 2;
  return has_legacy_schema1_nodes() ? 1 : 2;
}

function get_compare_store() {
  return Object.assign({}, db_ss, db_fss);
}

function get_fss_raw_node(nodeId) {
  if (!nodeId) return null;
  const sid = String(nodeId);
  if (fss_nodes_raw[sid]) return JSON.parse(JSON.stringify(fss_nodes_raw[sid]));
  const blob = db_fss[`fss_node_${sid}`];
  if (!blob) return null;
  try {
    const raw = JSON.parse(base64_decode_utf8(blob));
    fss_nodes_raw[sid] = raw;
    return JSON.parse(JSON.stringify(raw));
  } catch {
    return null;
  }
}

function get_fss_node_ids() {
  if (db_fss.fss_node_order) {
    return String(db_fss.fss_node_order).split(',').filter((x) => x !== '');
  }
  if (Object.keys(fss_nodes_raw).length > 0) {
    return Object.keys(fss_nodes_raw).sort(compare);
  }
  return Object.keys(db_fss)
    .filter((k) => k.indexOf('fss_node_') === 0 && !['fss_node_order', 'fss_node_current', 'fss_node_current_identity', 'fss_node_failover_backup', 'fss_node_failover_identity', 'fss_node_next_id', 'fss_node_config_ts', 'fss_node_catalog_ts', 'fss_node_postsave_ids'].includes(k))
    .map((k) => k.replace('fss_node_', ''))
    .filter((x) => /^\d+$/.test(x))
    .sort(compare);
}

function get_node_identity(nodeId) {
  const sid = nodeId ? String(nodeId) : '';
  if (!sid) return '';
  if (confs[sid] && typeof confs[sid]._identity !== 'undefined') return String(confs[sid]._identity || '');
  const raw = get_fss_raw_node(sid);
  return raw && typeof raw._identity !== 'undefined' ? String(raw._identity || '') : '';
}

function get_subscription_profile_for_node(raw) {
  if (!raw || String(raw._source || '') !== 'subscribe') return null;
  const pid = String(raw._profile_id || '');
  if (pid && subscribeProfileMap[pid]) return subscribeProfileMap[pid];
  const scope = String(raw._source_scope || '');
  if (scope && subscribeProfileScopeMap[scope]) return subscribeProfileScopeMap[scope];
  return null;
}

function subscription_profile_is_enabled(item) {
  return !item || item.enabled !== false;
}

function schema2_node_is_effective_for_ui(raw) {
  if (!raw) return false;
  if (String(raw._source || '') !== 'subscribe') return true;
  const profile = get_subscription_profile_for_node(raw);
  if (!profile) return true;
  return subscription_profile_is_enabled(profile);
}

function get_cfg_err_map() {
  const raw = db_fss && db_fss.fss_data_cfg_err_map ? String(db_fss.fss_data_cfg_err_map) : '';
  if (raw === _cfgErrCacheRaw) return _cfgErrCacheObj;
  _cfgErrCacheRaw = raw;
  _cfgErrCacheObj = parse_cfg_err_map(raw);
  return _cfgErrCacheObj;
}

function get_node_cfg_err_info(nodeId, c) {
  const nid = String(nodeId || (c && c.node) || '');
  const confObj = c || (nid && confs ? confs[nid] : null);
  const curXver = db_fss && db_fss.fss_data_xray_ver ? String(db_fss.fss_data_xray_ver) : '';
  const staticInfo = get_static_node_cfg_err(confObj, curXver);
  if (staticInfo) return staticInfo;
  if (!nid) return null;
  const map = get_cfg_err_map();
  const entry = map ? map[nid] : null;
  if (!entry || !entry.err) return null;
  if (curXver && entry.xver && String(entry.xver) !== curXver) return null;
  if (get_node_storage_schema() === 2) {
    const rawNode = get_fss_raw_node(nid);
    if (rawNode && entry.rev !== undefined && entry.rev !== null) {
      const curRev = parseInt(rawNode._rev || 0, 10) || 0;
      const errRev = parseInt(entry.rev, 10);
      if (!Number.isNaN(errRev) && errRev !== curRev) return null;
    }
  }
  const rawErr = String(entry.err || '');
  const zhReason = translate_xray_cfg_err(rawErr);
  return {
    state: 'config_err',
    shortText: '⚠️配置异常',
    isStatic: false,
    rawErr,
    zhReason,
    xver: String(entry.xver || curXver || ''),
    tip: `配置异常（新版 Xray-core 不支持，非插件故障）：${zhReason}${rawErr ? `；原始报错：${rawErr}` : ''}。批量测速已自动跳过，点击单测可复验，编辑保存后自动清除。`,
  };
}

function build_cfg_err_map_clear_fields(nodeId) {
  const nid = String(nodeId || '');
  if (!nid) return null;
  const map = get_cfg_err_map();
  if (!map || !Object.prototype.hasOwnProperty.call(map, nid)) return null;
  const nextMap = {};
  let count = 0;
  for (const k in map) {
    if (Object.prototype.hasOwnProperty.call(map, k) && String(k) !== nid) {
      nextMap[k] = map[k];
      count++;
    }
  }
  return { fss_data_cfg_err_map: count > 0 ? Base64.encode(JSON.stringify(nextMap)) : '' };
}

// ============================================================================
// Chain Helper (100% DOM-free)
// ============================================================================

export const ChainHelper = {
  normalizeHost(raw) {
    let s = trimStr(raw).toLowerCase();
    if (s.length >= 2 && s.charAt(0) === '[' && s.charAt(s.length - 1) === ']') s = s.slice(1, -1);
    while (s.length > 0 && s.charAt(s.length - 1) === '.') s = s.slice(0, -1);
    return s;
  },
  getNodeHost(nodeId) {
    const c = confs && confs[String(nodeId || '')];
    if (!c) return '';
    const t = String(c.type || '');
    if (t === '6') return this.normalizeHost(c.naive_server);
    if (t === '8') return this.normalizeHost(c.hy2_server);
    if (t === '9') return this.normalizeHost(c.anytls_server);
    if (t === '11') return this.normalizeHost(c.mieru_server);
    if (t === '7' && c.tuic_json) {
      try {
        return this.normalizeHost(get_tuic_relay_host(JSON.parse(Base64.decode(c.tuic_json))));
      } catch {}
    }
    return this.normalizeHost(c.server);
  },
  isNonEmptyAirportKey(v) {
    const s = trimStr(v).toLowerCase();
    return !!s && s !== 'local' && s !== 'sub';
  },
  getAirportMeta(nodeId) {
    const id = String(nodeId || '');
    const c = (confs && confs[id]) || {};
    const raw = get_fss_raw_node(id) || {};
    const src = trimStr(raw._source).toLowerCase();
    const profileId = trimStr(raw._profile_id).toLowerCase();
    const airportId = trimStr(raw._airport_identity).toLowerCase();
    const scope = trimStr(raw._source_scope).toLowerCase();
    const urlHash = trimStr(raw._source_url_hash).toLowerCase();
    const group = trimStr(c.group || raw.group).toLowerCase();
    const isSubscribe =
      src === 'subscribe' || !!profileId || this.isNonEmptyAirportKey(airportId) || this.isNonEmptyAirportKey(scope) || !!urlHash || !!group;
    return { isSubscribe, profileId, airportIdentity: airportId, sourceScope: scope, urlHash, group, identity: String(raw._identity || '') };
  },
  isSameAirport(idA, idB) {
    const a = this.getAirportMeta(idA);
    const b = this.getAirportMeta(idB);
    if (!a.isSubscribe || !b.isSubscribe) return false;
    if (a.profileId && a.profileId === b.profileId) return true;
    if (this.isNonEmptyAirportKey(a.airportIdentity) && a.airportIdentity === b.airportIdentity) return true;
    if (this.isNonEmptyAirportKey(a.sourceScope) && a.sourceScope === b.sourceScope) return true;
    if (a.urlHash && a.urlHash === b.urlHash) return true;
    if (a.group && a.group === b.group) return true;
    return false;
  },
  isRelaySupported(nodeId) {
    const sid = String(nodeId || '');
    const c = confs && confs[sid];
    if (!c || get_node_cfg_err_info(sid, c)) return false;
    const t = String(c.type || '');
    if (['0', '1', '3', '4', '5', '8', '9', '11'].includes(t)) return true;
    if (t === '7') return String(shellState.pkg.type || 'full').toLowerCase() !== 'lite';
    return false;
  },
  isLandingSupported(nodeId) {
    const sid = String(nodeId || '');
    const c = confs && confs[sid];
    if (!c || get_node_cfg_err_info(sid, c)) return false;
    const t = String(c.type || '');
    if (t === '0') return String(c.ss_obfs || '0') !== 'tls';
    return ['3', '4', '5', '8', '11'].includes(t);
  },
  getDisableReason(candidateId, otherId) {
    const cid = String(candidateId || '');
    const oid = String(otherId || '');
    if (!cid || !oid) return '';
    if (cid === oid) return '不可选自身';
    const ma = this.getAirportMeta(cid);
    const mb = this.getAirportMeta(oid);
    if (ma.identity && mb.identity && ma.identity === mb.identity) return '不可选自身';
    if (this.isSameAirport(cid, oid)) return '同机场不可互链';
    const ha = this.getNodeHost(cid);
    const hb = this.getNodeHost(oid);
    if (ha && hb && ha === hb) return '同服务器不可互链';
    return '';
  },
  resolveTargetId(targetId, targetIdentity) {
    const id = String(targetId || '');
    const ident = String(targetIdentity || '');
    if (id && confs && confs[id]) {
      if (!ident) return id;
      const meta = this.getAirportMeta(id);
      if (!meta.identity || meta.identity === ident) return id;
    }
    if (ident && confs) {
      for (const k of Object.keys(confs)) {
        if (this.getAirportMeta(k).identity === ident) return k;
      }
    }
    return '';
  },
  resolveChainPair(c) {
    if (!c || String(c.type || '') !== '10') return { valid: false, brokenReason: '非链式节点' };
    const relayId = this.resolveTargetId(c.chain_relay_id, c.chain_relay_identity);
    const landingId = this.resolveTargetId(c.chain_landing_id, c.chain_landing_identity);
    const relay = relayId ? confs[relayId] : null;
    const landing = landingId ? confs[landingId] : null;
    if (!relay && !landing) return { relayId: '', landingId: '', relay: null, landing: null, valid: false, brokenReason: '前置与落地节点均已失效' };
    if (!relay) return { relayId: '', landingId, relay: null, landing, valid: false, brokenReason: '前置节点已失效' };
    if (!landing) return { relayId, landingId: '', relay, landing: null, valid: false, brokenReason: '落地节点已失效' };
    if (!this.isRelaySupported(relayId)) return { relayId, landingId, relay, landing, valid: false, brokenReason: '前置节点协议不支持' };
    if (!this.isLandingSupported(landingId)) return { relayId, landingId, relay, landing, valid: false, brokenReason: '落地节点协议不支持' };
    const reason = this.getDisableReason(relayId, landingId);
    if (reason) return { relayId, landingId, relay, landing, valid: false, brokenReason: reason };
    return { relayId, landingId, relay, landing, valid: true, brokenReason: '' };
  },
  getChainSummaryText(c) {
    const p = this.resolveChainPair(c);
    if (!p.relay && !p.landing) return '⚠️ 前置与落地节点均已失效';
    if (!p.relay) return `⚠️ 前置节点已失效 → ${p.landing.name || ''}`;
    if (!p.landing) return `${p.relay.name || ''} → ⚠️ 落地节点已失效`;
    const text = `${p.relay.name || `节点${p.relayId}`} → ${p.landing.name || `节点${p.landingId}`}`;
    return p.valid ? text : `⚠️ ${text} (${p.brokenReason})`;
  },
  isLandingQuicUdp(landingId) {
    const c = confs && confs[String(landingId || '')];
    if (!c) return false;
    const t = String(c.type || '');
    if (t === '8') return true;
    if (t === '11' && String(c.mieru_transport || 'TCP').toUpperCase() === 'UDP') return true;
    return (
      t === '4' &&
      String(c.xray_network || '') === 'xhttp' &&
      String(c.xray_network_security || '') === 'tls' &&
      String(c.xray_network_security_alpn_h3 || '') === '1' &&
      String(c.xray_network_security_alpn_h2 || '') !== '1' &&
      String(c.xray_network_security_alpn_http || '') !== '1'
    );
  },
  validateRemote(relayId, landingId, callback) {
    const rId = String(relayId || '');
    const lId = String(landingId || '');
    if (!rId || !lId) return callback(false, '请选择前置节点和落地节点！');
    if (!this.isRelaySupported(rId)) return callback(false, '所选前置节点协议不支持作为链式前置！');
    if (!this.isLandingSupported(lId)) return callback(false, '所选落地节点协议不支持作为链式落地（落地仅支持 Xray 原生协议）！');
    const localErr = this.getDisableReason(rId, lId);
    if (localErr) return callback(false, `链式节点校验失败：${localErr}`);
    const reqId = 1 + Math.floor(Math.random() * 99999999);
    const onReply = (response) => {
      const res = String((response && response.result) || '');
      if (res.indexOf('ERR:') === 0) return callback(false, res.slice(4));
      callback(true, '');
    };
    if (typeof w.fssAdminRequest === 'function') {
      w.fssAdminRequest(reqId, ['run', 'validate-chain', rId, lId], onReply, () => callback(true, ''), { timeout: 10000 });
      return;
    }
    const $ = jq();
    if (!$) return callback(true, '');
    $.ajax({
      type: 'POST',
      contentType: 'application/json',
      cache: false,
      url: '/_api/',
      data: JSON.stringify({ id: reqId, method: 'ss_node_postsave.sh', params: ['validate_chain', rId, lId], fields: {} }),
      dataType: 'json',
      timeout: 10000,
      success: onReply,
      error() {
        callback(true, '');
      },
    });
  },
};

function get_chain_broken_badge_info(c) {
  if (!c || String(c.type || '') !== '10') return null;
  const p = ChainHelper.resolveChainPair(c);
  if (p.valid) return null;
  if (!p.relay && !p.landing) return get_chain_broken_info_by_state('broken_both');
  if (!p.relay) return get_chain_broken_info_by_state('broken_relay');
  if (!p.landing) return get_chain_broken_info_by_state('broken_landing');
  return get_chain_broken_info_by_state('broken_chain', p.brokenReason || '');
}

function get_chain_broken_message(nodeId) {
  const c = confs[String(nodeId || '')];
  if (!c || String(c.type || '') !== '10') return '';
  const p = ChainHelper.resolveChainPair(c);
  if (p.valid) return '';
  if (!p.relay && !p.landing) return '该链式节点的前置/中转节点和出口/落地节点均已经被删除，请编辑该节点添加正确的前置和出口/落地节点！';
  if (!p.relay) return '该链式节点的前置/中转节点已经被删除，请编辑该节点添加正确的前置/中转节点！';
  if (!p.landing) return '该链式节点的出口/落地节点已经被删除，请编辑该节点添加正确的出口/落地节点！';
  return `该链式节点当前不可用（${p.brokenReason || '配置无效'}），请编辑该节点修改前置或出口/落地节点！`;
}

function is_shunt_protocol_supported(nodeId) {
  const c = confs[String(nodeId || '')];
  if (!c) return false;
  switch (String(c.type || '')) {
    case '0': {
      const obfs = String(c.ss_obfs || '0');
      return obfs === '' || obfs === '0' || obfs === 'http';
    }
    case '1':
    case '3':
    case '4':
    case '5':
    case '8':
    case '9':
    case '11':
      return true;
    case '10':
      return ChainHelper.resolveChainPair(c).valid;
    case '7':
      return String(shellState.pkg.type || 'full').toLowerCase() !== 'lite';
    default:
      return false;
  }
}

function is_shunt_supported_node(nodeId) {
  const sid = String(nodeId || '');
  if (!is_shunt_protocol_supported(sid)) return false;
  if (get_node_cfg_err_info(sid, confs[sid])) return false;
  return true;
}

function get_node_display_source_label(c) {
  if (!c || !c.node) return '本地节点';
  const raw = get_fss_raw_node(String(c.node));
  if (raw && String(raw._source || '') === 'subscribe') {
    const profile = get_subscription_profile_for_node(raw);
    if (profile && profile.name) return String(profile.name);
    if (c.group) return String(c.group);
    return '订阅节点';
  }
  return '本地节点';
}

function get_node_display_group_label(nodeId, c) {
  const raw = nodeId ? get_fss_raw_node(String(nodeId)) : null;
  if (raw && String(raw._source || '') === 'subscribe') {
    const profile = get_subscription_profile_for_node(raw);
    if (profile && trimStr(profile.name)) return trimStr(profile.name);
  }
  if (c && c.group) return String(c.group).split('_')[0];
  return '';
}

function get_node_card_order_ids() {
  const order = String(db_ss.ss_basic_node_card_order || '');
  const seen = {};
  const ids = [];
  order.split(',').forEach((item) => {
    const s = trimStr(item);
    if (!s || seen[s]) return;
    seen[s] = true;
    ids.push(s);
  });
  return ids;
}

function get_node_card_sections() {
  const sections = [];
  const sectionMap = {};
  for (let i = 0; i < ss_nodes.length; i++) {
    const nodeId = ss_nodes[i];
    const conf = confs[nodeId];
    if (!conf) continue;
    const raw = get_fss_raw_node(String(nodeId));
    const isSubscribe = raw && String(raw._source || '') === 'subscribe';
    const subProf = isSubscribe ? get_subscription_profile_for_node(raw) : null;
    const profileId = isSubscribe ? String((subProf && subProf.id) || (raw && raw._profile_id) || '') : '';
    const label = get_node_display_source_label(conf);
    const identity = `${isSubscribe ? 'subscribe:' : 'local:'}${label}`;
    if (!sectionMap[identity]) {
      sectionMap[identity] = {
        label: get_node_card_section_display_label(label),
        key: encodeURIComponent(identity),
        profileId,
        priority: isSubscribe ? 1 : 0,
        firstOrder: i,
        nodes: [],
      };
      sections.push(sectionMap[identity]);
    } else if (!sectionMap[identity].profileId && profileId) {
      sectionMap[identity].profileId = profileId;
    }
    sectionMap[identity].nodes.push({ conf, order: i + 1 });
  }
  const order = get_node_card_order_ids();
  const rank = {};
  order.forEach((id, idx) => { rank[id] = idx; });
  sections.forEach((sec) => {
    const orig = {};
    sec.nodes.forEach((n, idx) => { orig[String(n.conf.node)] = idx; });
    sec.nodes.sort((a, b) => {
      const aId = String(a.conf.node);
      const bId = String(b.conf.node);
      const aHas = rank[aId] !== undefined;
      const bHas = rank[bId] !== undefined;
      if (aHas && bHas) return rank[aId] - rank[bId];
      if (aHas) return -1;
      if (bHas) return 1;
      return orig[aId] - orig[bId];
    });
  });
  sections.sort((a, b) => (a.priority !== b.priority ? a.priority - b.priority : a.firstOrder - b.firstOrder));
  return sections;
}

function get_ordered_node_ids() {
  const sections = get_node_card_sections();
  const ordered = [];
  sections.forEach((sec) => {
    sec.nodes.forEach((item) => {
      if (item && item.conf && item.conf.node) ordered.push(String(item.conf.node));
    });
  });
  return ordered.length ? ordered : ss_nodes.slice();
}

function get_first_node_id() {
  const ordered = get_ordered_node_ids();
  return ordered.length ? String(ordered[0]) : '';
}

export function resolve_node_id(nodeId, allowBlank) {
  const sid = nodeId ? String(nodeId) : '';
  if (sid && ss_nodes.indexOf(sid) !== -1) return sid;
  return allowBlank ? '' : get_first_node_id();
}

export function resolve_node_id_by_identity(identity, allowBlank) {
  const ident = String(identity || '');
  if (!ident) return allowBlank ? '' : get_first_node_id();
  let match = '';
  for (let i = 0; i < ss_nodes.length; i++) {
    const id = String(ss_nodes[i] || '');
    if (!id || get_node_identity(id) !== ident) continue;
    if (match) return '';
    match = id;
  }
  return match;
}

export function resolve_node_id_with_identity(nodeId, identity, allowBlank) {
  const resolved = resolve_node_id(nodeId, true);
  if (!identity) return resolved || (allowBlank ? '' : get_first_node_id());
  if (resolved && get_node_identity(resolved) === String(identity)) return resolved;
  return resolve_node_id_by_identity(identity, true);
}

function get_saved_current_node_id() {
  if (get_node_storage_schema() === 2) {
    const resolved = resolve_node_id_with_identity(
      db_fss.fss_node_current || '',
      db_fss.fss_node_current_identity || db_fss.fss_current_node_identity || '',
      true
    );
    db_fss.fss_node_current = resolved;
    if (resolved && !db_fss.fss_node_current_identity) {
      db_fss.fss_node_current_identity = get_node_identity(resolved) || '';
    } else if (!resolved) {
      db_fss.fss_node_current_identity = '';
    }
    return resolved;
  }
  return resolve_node_id(db_ss.ssconf_basic_node || '', true);
}

function get_failover_node_id() {
  if (get_node_storage_schema() === 2) {
    return resolve_node_id_with_identity(
      db_fss.fss_node_failover_backup || '',
      db_fss.fss_node_failover_identity || db_fss.fss_failover_node_identity || '',
      true
    );
  }
  return resolve_node_id(db_ss.ss_failover_s4_3 || '', true);
}

function get_next_node_id() {
  if (get_node_storage_schema() === 2) {
    let nextId = parseInt(db_fss.fss_node_next_id || '0', 10);
    if (!nextId) nextId = node_max ? parseInt(node_max, 10) + 1 : 1;
    return String(nextId);
  }
  return String(node_max + 1);
}

function get_node_persistent_mode(nodeId) {
  const c = nodeId && confs[nodeId];
  const mode = c && c.mode != null ? String(c.mode) : String(db_ss[`ssconf_basic_mode_${nodeId}`] || '');
  if (mode) {
    if (mode === '7' && nodeId && !is_shunt_supported_node(nodeId)) return '2';
    return mode;
  }
  return String(db_ss.ss_basic_mode || '7') === '7' ? (nodeId && !is_shunt_supported_node(nodeId) ? '2' : '7') : '1';
}

function is_node_referenced_by_running_chain(nodeId) {
  const curId = get_saved_current_node_id();
  if (!curId || db_ss.ss_basic_enable !== '1') return false;
  const cur = confs[curId];
  if (!cur || String(cur.type || '') !== '10') return false;
  const pair = ChainHelper.resolveChainPair(cur);
  return String(pair.relayId || '') === String(nodeId) || String(pair.landingId || '') === String(nodeId);
}

// ============================================================================
// Schema 2 Node Upsert & Post-Save Helpers
// ============================================================================

function build_schema2_node_payload(fieldBag, nodeId, source, preserveExisting, touchTs) {
  const payload = {};
  const raw = get_fss_raw_node(nodeId);
  let effectiveSource = source || '';
  let updatedAt = parseInt(touchTs, 10);
  if (Number.isNaN(updatedAt) || updatedAt <= 0) updatedAt = Date.now();
  if (raw) {
    for (const key in raw) {
      if (key.indexOf('_') === 0 || (preserveExisting && !is_node_runtime_field(key))) {
        payload[key] = raw[key];
      }
    }
  }
  payload._schema = 2;
  payload._id = String(nodeId);
  payload._rev = raw && raw._rev ? parseInt(raw._rev, 10) + 1 : 1;
  payload._b64_mode = 'raw';
  if (raw && preserveExisting && effectiveSource === 'manual' && raw._source) {
    effectiveSource = String(raw._source || '') || effectiveSource;
  }
  payload._source = effectiveSource || payload._source || 'manual';
  payload._updated_at = updatedAt;
  payload._created_at = normalize_schema2_node_timestamp(payload._created_at, updatedAt);
  if (payload._source !== 'subscribe') {
    payload._airport_identity = 'local';
    payload._source_scope = 'local';
    payload._source_url_hash = '';
  }
  const suffix = `_${nodeId}`;
  for (const key2 in fieldBag) {
    if (key2.indexOf('ssconf_basic_') !== 0 || key2.slice(-suffix.length) !== suffix) continue;
    const field = key2.substring('ssconf_basic_'.length, key2.length - suffix.length);
    if (is_node_runtime_field(field)) continue;
    const rawValue = fieldBag[key2];
    if (rawValue === '' || typeof rawValue === 'undefined' || rawValue === null) {
      if (is_node_bool_field(field)) payload[field] = '0';
      else if (get_node_empty_default(payload.type, field) !== null) payload[field] = get_node_empty_default(payload.type, field);
      else delete payload[field];
      continue;
    }
    payload[field] = sanitize_node_payload_value(field, rawValue);
  }
  const core = payload.type == '4' ? 'xray' : payload.type == '3' ? 'v2ray' : '';
  if (
    preserveExisting &&
    raw &&
    core &&
    !payload.server &&
    raw.server &&
    raw[`${core}_use_json`] == '1' &&
    payload[`${core}_use_json`] == '1' &&
    raw[`${core}_json`] === payload[`${core}_json`]
  ) {
    payload.server = raw.server;
  }
  if (payload.type == '4' && !payload.xray_prot) payload.xray_prot = 'vless';
  return prune_schema2_node_payload(payload);
}

function build_schema2_upsert_fields(fieldBag, nodeId, source, preserveExisting) {
  const touchTs = String(Date.now());
  const payload = build_schema2_node_payload(fieldBag, nodeId, source, preserveExisting, touchTs);
  const raw = get_fss_raw_node(nodeId);
  const result = {};
  if (!schema2_payload_has_material_changes_with_raw(raw, payload)) return result;
  result[`fss_node_${nodeId}`] = encode_schema2_node_payload(payload);
  result.fss_node_config_ts = touchTs;
  if (schema2_payload_changes_direct_domains_with_raw(raw, payload)) result.fss_node_catalog_ts = touchTs;
  return result;
}

function collect_schema2_postsave_node_ids(fields) {
  const req = build_schema2_postsave_request_pure(1, fields, get_fss_raw_node, get_node_storage_schema());
  return req ? req.params[1] : '';
}

function attach_schema2_postsave_marker(fields) {
  const ids = collect_schema2_postsave_node_ids(fields);
  if (!ids || !fields) return '';
  fields.fss_node_postsave_ids = ids;
  return ids;
}

function build_schema2_postsave_request(id, fields) {
  return build_schema2_postsave_request_pure(id, fields, get_fss_raw_node, get_node_storage_schema());
}

function cancel_schema2_postchange_jobs() {
  if (schema2NodeDirectTimer) { clearTimeout(schema2NodeDirectTimer); schema2NodeDirectTimer = 0; }
  if (schema2WebtestWarmTimer) { clearTimeout(schema2WebtestWarmTimer); schema2WebtestWarmTimer = 0; }
}

function schedule_schema2_node_direct_refresh() {
  if (get_node_storage_schema() !== 2) return;
  if (schema2NodeDirectTimer) clearTimeout(schema2NodeDirectTimer);
  schema2NodeDirectTimer = setTimeout(() => {
    schema2NodeDirectTimer = 0;
    const id = 1 + Math.floor(Math.random() * 99999999);
    if (typeof w.fssAdminRequest === 'function') {
      w.fssAdminRequest(id, ['run', 'node-direct-refresh'], () => {}, () => {});
      return;
    }
    const $ = jq();
    if (!$) return;
    $.ajax({
      type: 'POST',
      contentType: 'application/json',
      cache: false,
      url: '/_api/',
      data: JSON.stringify({ id, method: 'ss_admin.sh', params: ['run,node-direct-refresh'], fields: {} }),
      dataType: 'json',
    });
  }, 200);
}

function schedule_schema2_webtest_warm() {
  if (get_node_storage_schema() !== 2) return;
  if (schema2WebtestWarmTimer) clearTimeout(schema2WebtestWarmTimer);
  schema2WebtestWarmTimer = setTimeout(() => {
    schema2WebtestWarmTimer = 0;
    const id = 1 + Math.floor(Math.random() * 99999999);
    if (typeof w.fssAdminRequest === 'function') {
      w.fssAdminRequest(id, ['run', 'test-warm'], () => {}, () => {});
      return;
    }
    const $ = jq();
    if (!$) return;
    $.ajax({
      type: 'POST',
      contentType: 'application/json',
      cache: false,
      url: '/_api/',
      data: JSON.stringify({ id, method: 'ss_admin.sh', params: ['run,test-warm'], fields: {} }),
      dataType: 'json',
    });
  }, 200);
}

// ============================================================================
// Sync Package Metadata, Node Index & SmartDNS Catalog
// ============================================================================

function sync_pkg_runtime_meta() {
  const env = getEnv();
  const nextName = db_ss.ss_basic_pkg_name || w.PKG_NAME || 'fancyss';
  const nextArch = db_ss.ss_basic_pkg_arch || w.PKG_ARCH || 'unknown';
  const nextType = db_ss.ss_basic_pkg_type || w.PKG_TYPE || 'full';
  const nextExta = db_ss.ss_basic_pkg_exta !== undefined ? db_ss.ss_basic_pkg_exta : (w.PKG_EXTA || '');
  w.PKG_NAME = nextName;
  w.PKG_ARCH = nextArch;
  w.PKG_TYPE = nextType;
  w.PKG_EXTA = nextExta;
  const fullName = `${nextName}_${nextArch}_${nextType}${nextExta}`;
  w.pkg_name = fullName;
  shellState.pkg.name = nextName;
  shellState.pkg.arch = nextArch;
  shellState.pkg.type = nextType;
  shellState.pkg.exta = nextExta;
  shellState.pkg.fullName = fullName;
  shellState.pkg.model = env.model || env.odmpid || env.productid || w.MODEL || 'Router';
  shellState.pkg.versionLocal = db_ss.ss_basic_version_local || '3.7.6';
  const v6Svc = env.ipv6_service || env.ipv6Service || '';
  shellState.ipv6ServiceEnabled = Boolean(v6Svc && v6Svc !== 'disabled');
  shellState.skin = (typeof document !== 'undefined' && document.body && document.body.getAttribute('skin')) || env.sc_skin || env.skin || 'ASUSWRT';
}

function hydrateSmartdnsFromDb() {
  const chnRaw = decode_smartdns_stored_items(db_ss.ss_basic_smrt_chn_dns || '', SMARTDNS_GROUP_LIMIT, false);
  const gfwRaw = decode_smartdns_stored_items(db_ss.ss_basic_smrt_gfw_dns || '', SMARTDNS_GROUP_LIMIT, false);
  smartdnsCustomPools.chn = decode_smartdns_stored_items(db_ss.ss_basic_smrt_custom_chn || '', SMARTDNS_CUSTOM_LIMIT, true);
  smartdnsCustomPools.gfw = decode_smartdns_stored_items(db_ss.ss_basic_smrt_custom_gfw || '', SMARTDNS_CUSTOM_LIMIT, true);
  if (chnRaw.length) {
    smartdnsDnsGroups.chn = { version: 1, items: chnRaw };
  } else {
    const useIsp = db_ss.ss_basic_add_ispdns !== '0';
    const hasIsp1 = wanDnsLoaded ? Boolean(wanDnsAddresses['1']) : true;
    const hasIsp2 = Boolean(wanDnsAddresses['2']);
    const defaults = [];
    if (useIsp && hasIsp1) {
      defaults.push({ id: 'isp_udp_1', proto: 'udp', provider: '活动 WAN 主用 DNS', kind: 'isp', slot: '1', isp: 1, net: 'ipv4' });
    } else {
      defaults.push({ id: 'udp_117.50.10.10_53', proto: 'udp', provider: 'OneDNS', description: '纯净版', kind: 'preset', addr: '117.50.10.10', port: 53, net: 'ipv4' });
    }
    if (useIsp && hasIsp2) {
      defaults.push({ id: 'isp_udp_2', proto: 'udp', provider: '活动 WAN 备用 DNS', kind: 'isp', slot: '2', isp: 1, net: 'ipv4' });
    } else {
      defaults.push({ id: 'udp_117.50.60.30_53', proto: 'udp', provider: 'OneDNS', description: '家庭版', kind: 'preset', addr: '117.50.60.30', port: 53, net: 'ipv4' });
    }
    ['223.5.5.5', '119.29.29.29', '114.114.114.114', '180.184.1.1', '1.2.4.8', '180.76.76.76'].forEach((addr) => {
      defaults.push({ id: `udp_${addr}_53`, proto: 'udp', provider: addr, kind: 'preset', addr, port: 53, net: 'ipv4' });
    });
    smartdnsDnsGroups.chn = build_smartdns_dns_payload(defaults, SMARTDNS_GROUP_LIMIT);
  }
  if (gfwRaw.length) {
    smartdnsDnsGroups.gfw = { version: 1, items: gfwRaw };
  } else {
    smartdnsDnsGroups.gfw = build_smartdns_dns_payload([
      { id: 'tcp_8.8.8.8_53', proto: 'tcp', provider: 'Google DNS', kind: 'preset', addr: '8.8.8.8', port: 53, net: 'ipv4' },
      { id: 'tcp_1.1.1.1_53', proto: 'tcp', provider: 'Cloudflare DNS', kind: 'preset', addr: '1.1.1.1', port: 53, net: 'ipv4' },
    ], SMARTDNS_GROUP_LIMIT);
  }
}

function generate_node_info() {
  const previousConfs = confs;
  confs = {};
  ss_nodes = [];
  fss_nodes_raw = {};
  node_max = 0;

  if (get_node_storage_schema() === 2) {
    const ids = get_fss_node_ids();
    for (let i = 0; i < ids.length; i++) {
      const id = String(ids[i]);
      const numId = parseInt(id, 10);
      if (numId > node_max) node_max = numId;
      const raw = get_fss_raw_node(id);
      if (!raw || !schema2_node_is_effective_for_ui(raw)) continue;
      const normalized = normalize_fss_node_for_ui(id, raw);
      if (normalized) {
        normalized._identity = String(raw._identity || '');
        confs[id] = normalized;
        ss_nodes.push(id);
      }
    }
    // Second pass so Chain nodes can resolve relay/landing names
    for (let i = 0; i < ss_nodes.length; i++) {
      const c = confs[ss_nodes[i]];
      if (c && String(c.type || '') === '10') {
        build_node_derived_info(c, (obj) => ChainHelper.getChainSummaryText(obj));
      }
    }
  } else {
    const p = 'ssconf_basic';
    const seen = {};
    for (const k in db_ss) {
      const m = k.match(/^ssconf_basic_name_(\d+)$/);
      if (m && !seen[m[1]]) {
        seen[m[1]] = true;
        ss_nodes.push(m[1]);
        const n = parseInt(m[1], 10);
        if (n > node_max) node_max = n;
      }
    }
    ss_nodes.sort(compare);
    ss_nodes.forEach((id) => {
      const obj = { node: id };
      NODE_FIELD_REWRITE_LIST.forEach((f) => {
        if (typeof db_ss[`${p}_${f}_${id}`] !== 'undefined') obj[f] = db_ss[`${p}_${f}_${id}`];
      });
      confs[id] = build_node_derived_info(obj, (o) => ChainHelper.getChainSummaryText(o));
    });
  }

  node_nu = ss_nodes.length;
  reconcile_latency_nodes(previousConfs);
  syncShellFromDb();
  syncGlobalsToWindow();
}

export const EMPTY_NODE_ALLOWED_TABS = new Set([0, 1, 7, 9]);

function parse_airport_special_ids(raw) {
  const out = [];
  const seen = new Set();
  String(raw || '').split(',').forEach((part) => {
    const k = trimStr(part).toLowerCase();
    if (!k || k === 'local' || seen.has(k)) return;
    seen.add(k);
    out.push(k);
  });
  return out;
}

function normalize_airport_dns_identity(raw) {
  return trimStr(raw).toLowerCase().replace(/[^a-z0-9]+/g, '_').replace(/^_+|_+$/g, '');
}

function resolve_airport_dns_id_for_profile(item) {
  if (!airportSpecialIdSet.size || !item) return '';
  const pid = String(item.id || '');
  const profileScope = pid ? `profile_${pid}` : '';
  const scope = build_subscription_profile_scope(item);
  const ids = get_fss_node_ids();
  for (let i = 0; i < ids.length; i++) {
    const raw = get_fss_raw_node(ids[i]);
    if (!raw || String(raw._source || '') !== 'subscribe') continue;
    const match = (pid && String(raw._profile_id || '') === pid)
      || (profileScope && String(raw._source_scope || '') === profileScope)
      || (scope && String(raw._source_scope || '') === scope);
    if (!match) continue;
    const aid = trimStr(raw._airport_identity).toLowerCase();
    if (aid && aid !== 'local' && airportSpecialIdSet.has(aid)) return aid;
  }
  const candidates = [
    normalize_airport_dns_identity(item.last_group),
    normalize_airport_dns_identity(item.name),
  ];
  for (let i = 0; i < candidates.length; i++) {
    if (candidates[i] && candidates[i] !== 'local' && airportSpecialIdSet.has(candidates[i])) {
      return candidates[i];
    }
  }
  return '';
}

function enrich_subscription_profiles_airport_dns() {
  subscribeProfilesState.forEach((p) => {
    if (p) p.airportDnsId = resolve_airport_dns_id_for_profile(p);
  });
}

function sync_airport_special_ids(raw) {
  const list = parse_airport_special_ids(raw);
  airportSpecialIdSet = new Set(list);
  shellState.airportSpecialIds = list;
  enrich_subscription_profiles_airport_dns();
}

function is_node_airport_special_dns(nodeId, conf) {
  if (!airportSpecialIdSet.size) return false;
  const sid = String(nodeId || '');
  const c = conf || (sid ? confs[sid] : null);
  if (!c) return false;
  const meta = ChainHelper.getAirportMeta(sid);
  const aid = trimStr(meta.airportIdentity || c._airport_identity).toLowerCase();
  if (aid && aid !== 'local' && airportSpecialIdSet.has(aid)) return true;
  if (String(c.type || '') === '10') {
    const pair = ChainHelper.resolveChainPair(c);
    if (pair.relayId && pair.relayId !== sid) {
      const rAid = trimStr(ChainHelper.getAirportMeta(pair.relayId).airportIdentity).toLowerCase();
      if (rAid && rAid !== 'local' && airportSpecialIdSet.has(rAid)) return true;
    }
    if (pair.landingId && pair.landingId !== sid) {
      const lAid = trimStr(ChainHelper.getAirportMeta(pair.landingId).airportIdentity).toLowerCase();
      if (lAid && lAid !== 'local' && airportSpecialIdSet.has(lAid)) return true;
    }
  }
  return false;
}

function is_plugin_service_enabled() {
  if (typeof w.fssApplySettings !== 'function') return !!shellState.enabled;
  return db_ss.ss_basic_enable === '1';
}

function node_needs_plugin_enable_for_test(nodeId, conf) {
  if (is_plugin_service_enabled()) return false;
  return is_node_airport_special_dns(nodeId, conf);
}

export function get_local_nodes_for_cn_picker() {
  const orderedIds = Array.isArray(ss_nodes) ? ss_nodes : [];
  const out = [];
  for (let i = 0; i < orderedIds.length; i++) {
    const nid = String(orderedIds[i] || '');
    const c = confs[nid];
    if (!nid || !c) continue;
    const meta = ChainHelper.getAirportMeta(nid);
    if (meta.isSubscribe) continue;
    const raw = get_fss_raw_node(nid) || {};
    const t = Number(c.type);
    let srv = String(c.server || '');
    let port = String(c.port || '');
    if (t === 8) { srv = String(c.hy2_server || ''); port = String(c.hy2_port || ''); }
    else if (t === 6) { srv = String(c.naive_server || ''); port = String(c.naive_port || ''); }
    else if (t === 9) { srv = String(c.anytls_server || ''); port = String(c.anytls_port || ''); }
    else if (t === 11) { srv = String(c.mieru_server || ''); port = String(c.mieru_port || ''); }
    else if (t === 10) { srv = String(ChainHelper.getChainSummaryText(c) || ''); port = ''; }
    out.push({
      id: nid,
      displayIdx: i + 1,
      name: String(c.name || `节点 #${nid}`),
      type: t,
      typeLabel: String(get_node_display_type_label(c) || ''),
      protoClass: String(get_node_card_protocol_class(c) || ''),
      server: srv,
      port,
      chainSummary: t === 10 ? String(ChainHelper.getChainSummaryText(c) || '') : '',
      isPureSocks: is_pure_socks_node_conf(c),
      identity: String(raw._identity || c._identity || ''),
      identityPrimary: String(raw._identity_primary || c._identity_primary || ''),
      identitySecondary: String(raw._identity_secondary || c._identity_secondary || ''),
      isSubscribe: false,
    });
  }
  return out;
}

function get_resolved_cn_node_id_set() {
  const raw = String(db_ss.ss_basic_cn_nodes || '');
  if (!raw) return new Set();
  return resolveCnNodeIds(raw, get_local_nodes_for_cn_picker());
}

function is_cn_marked_node(nid) {
  if (!db_ss.ss_basic_cn_nodes) return false;
  return get_resolved_cn_node_id_set().has(String(nid || ''));
}

function is_socks_blocked_from_direct_test(nid, c) {
  return Boolean(c && is_pure_socks_node_conf(c) && !is_cn_marked_node(nid));
}

function all_testable_nodes_need_enable() {
  if (is_plugin_service_enabled() || !airportSpecialIdSet.size || !ss_nodes.length) return false;
  let needCount = 0;
  let testableCount = 0;
  for (let i = 0; i < ss_nodes.length; i++) {
    const nid = String(ss_nodes[i]);
    const c = confs[nid];
    if (!c) continue;
    if (is_socks_blocked_from_direct_test(nid, c) || get_chain_broken_badge_info(c) || get_node_cfg_err_info(nid, c)) continue;
    if (node_needs_plugin_enable_for_test(nid, c)) needCount++;
    else testableCount++;
  }
  return needCount > 0 && testableCount === 0;
}

function clear_stale_need_enable_latency() {
  Object.keys(nodeLatencyStateMap).forEach((id) => {
    if (String(nodeLatencyStateMap[id] || '').trim().toLowerCase() === 'need_enable') {
      delete nodeLatencyStateMap[id];
    }
  });
}

function normalizeDefaultTab(raw) {
  const v = String(raw == null ? '' : raw).trim();
  if (v === '1' || v === '6') return v;
  return '0';
}

function resolveDefaultStartTab(hasNodes) {
  const pref = normalizeDefaultTab(db_ss.ss_basic_tablet);
  if (pref === '1') return 1;
  if (pref === '6') return hasNodes ? 6 : 0;
  return 0;
}

function syncShellFromDb() {
  const savedCur = get_saved_current_node_id();
  shellState.enabled = db_ss.ss_basic_enable === '1';
  if (shellState.enabled) clear_stale_need_enable_latency();
  shellState.mode = String(db_ss.ss_basic_mode || '7');
  shellState.runningNodeId = savedCur;
  if (shellState.selectedNodeId && !confs[shellState.selectedNodeId]) {
    shellState.selectedNodeId = savedCur || '';
  } else if (!shellState.selectedNodeId && savedCur) {
    shellState.selectedNodeId = savedCur;
  }
  const runConf = savedCur ? confs[savedCur] : null;
  shellState.runningNodeName = runConf ? String(runConf.name || `节点 #${savedCur}`) : '';
  shellState.runningNodeTypeLabel = runConf ? get_node_display_type_label(runConf, { includeMigration: false }) : '';
  shellState.nodeCount = ss_nodes.length;
  shellState.proxyIpv6 = db_ss.ss_basic_proxy_ipv6 === '1';
  shellState.status.ipv6Mode = shellState.proxyIpv6;
  shellState.notices.enabled = db_ss.ss_close_mesg !== '0';
  shellState.latencySettings.furl = db_ss.ss_basic_furl || LATENCY_FOREIGN_URLS[0];
  shellState.latencySettings.curl = db_ss.ss_basic_curl || LATENCY_CHINA_URLS[0];
  shellState.latencySettings.cnNodes = String(db_ss.ss_basic_cn_nodes || '');
  shellState.latencySettings.cruOpts = String(db_ss.ss_basic_lt_cru_opts || '0');
  shellState.latencySettings.cruTime = String(db_ss.ss_basic_lt_cru_time || '15');
  shellState.latencySettings.webTime = String(db_ss.ss_basic_lt_web_time || '30');
  shellState.statusMonitor.bg = db_ss.ss_basic_status_bg === '1';
  shellState.statusMonitor.interval = ['1', '2', '3', '4', '5'].includes(String(db_ss.ss_basic_interval || ''))
    ? String(db_ss.ss_basic_interval)
    : '2';
  shellState.statusMonitor.furl = db_ss.ss_basic_status_furl || db_ss.ss_basic_furl || LATENCY_FOREIGN_URLS[0];
  shellState.statusMonitor.curl = db_ss.ss_basic_status_curl || db_ss.ss_basic_curl || LATENCY_CHINA_URLS[0];
  shellState.updateSettings.channel = db_ss.ss_basic_update_channel === 'all' ? 'all' : 'stable';
  shellState.updateSettings.proxy = db_ss.ss_basic_update_proxy !== '0';
  shellState.updateSettings.mirror = ['auto', 'github', 'ghfast', 'ghproxy', 'custom'].includes(String(db_ss.ss_basic_update_mirror || ''))
    ? String(db_ss.ss_basic_update_mirror)
    : 'auto';
  shellState.updateSettings.customMirror = String(db_ss.ss_basic_update_custom_mirror || '').trim();
  shellState.uptime.heroTheme = normalizeHeroTheme(db_ss.ss_basic_hero_theme);
  shellState.airportConflicts = parse_airport_dns_conflicts(db_fss.fss_data_airport_dns_conflicts || '');
  sync_airport_special_ids(db_fss.fss_data_airport_special_ids || '');
  if (!shellState.userSwitchedTab && !shellState.ready) {
    const nextTab = resolveDefaultStartTab(ss_nodes.length > 0);
    const changed = shellState.activeTab !== nextTab;
    shellState.activeTab = nextTab;
    if (changed && w.fssShuntPage && typeof w.fssShuntPage.tab === 'function') {
      w.fssShuntPage.tab(nextTab);
    }
  } else if (ss_nodes.length === 0 && !EMPTY_NODE_ALLOWED_TABS.has(Number(shellState.activeTab))) {
    const fallbackTab = resolveDefaultStartTab(false);
    const changed = shellState.activeTab !== fallbackTab;
    shellState.activeTab = fallbackTab;
    if (changed && w.fssShuntPage && typeof w.fssShuntPage.tab === 'function') {
      w.fssShuntPage.tab(fallbackTab);
    }
  }
  syncUptimeFromSources();
  if (!shellState.enabled) {
    stopSuspendPoll();
    shellState.runtime.state = 'stopped';
    shellState.runtime.suspendCode = '';
    shellState.runtime.suspendReason = '';
    shellState.runtime.suspendSince = 0;
  } else if (shellState.runtime.state === 'stopped') {
    shellState.runtime.state = 'unknown';
  }
  const hostRT = w.__FSS_HOST_RUNTIME__;
  if (shellState.enabled && shellState.runtime.state === 'unknown' && hostRT && (hostRT.runtimeState === 'running' || hostRT.runtimeState === 'suspended')) {
    syncHostRuntimeState(hostRT);
  }
  shellState.revisionTick++;
}

function stopSuspendPoll() {
  if (suspendPollTimer) {
    clearInterval(suspendPollTimer);
    suspendPollTimer = null;
  }
}

function startSuspendPoll() {
  stopSuspendPoll();
  if (!shellState.enabled || shellState.runtime.state !== 'suspended') return;
  if (typeof document !== 'undefined' && document.hidden) return;
  suspendPollTimer = setInterval(() => {
    if (!shellState.enabled || shellState.runtime.state !== 'suspended') {
      stopSuspendPoll();
      return;
    }
    if (typeof document !== 'undefined' && document.hidden) return;
    refreshHostRuntimeState();
  }, 5000);
}

export function syncHostRuntimeState(info) {
  if (!info || typeof info !== 'object') return;
  const prevState = shellState.runtime.state;
  const nextRaw = String(info.runtimeState || '').trim();
  const nextState = !shellState.enabled
    ? 'stopped'
    : (nextRaw === 'running' || nextRaw === 'suspended' || nextRaw === 'stopped' ? nextRaw : 'unknown');
  shellState.runtime.state = nextState;
  if (nextState === 'suspended') {
    shellState.runtime.suspendCode = String(info.suspendCode || 'service_stopped');
    shellState.runtime.suspendReason = String(info.suspendReason || '服务处于挂起状态，等待外网或防火墙恢复后自动拉起');
    shellState.runtime.suspendSince = Number(info.suspendSince || 0) || 0;
    shellState.uptime.baseSeconds = -1;
    shellState.uptime.syncedAtMs = 0;
    stop_front_status_runtime();
    statusFrontHasValidPayload = false;
    shellState.status.hasValidPayload = false;
    startSuspendPoll();
  } else {
    shellState.runtime.suspendCode = '';
    shellState.runtime.suspendReason = '';
    shellState.runtime.suspendSince = 0;
    stopSuspendPoll();
    if (typeof info.uptimeSeconds === 'number') {
      syncUptimeSeconds(info.uptimeSeconds, info.at);
    }
    if (prevState === 'suspended' && nextState === 'running' && shellState.enabled) {
      ws_probed_once = false;
      refresh_dbss(() => {
        if (w.fssShuntPage && typeof w.fssShuntPage.refresh === 'function') {
          try { w.fssShuntPage.refresh(); } catch {}
        }
      });
    }
  }
}

export function refreshHostRuntimeState(opts = null) {
  if (suspendPollInFlight) return Promise.resolve(null);
  if (!shellState.enabled) {
    syncHostRuntimeState({ runtimeState: 'stopped' });
    return Promise.resolve(null);
  }
  const reuseMs = opts && typeof opts.reuseRecentMs === 'number' ? opts.reuseRecentMs : 0;
  if (reuseMs > 0 && isArmHttpdGuardEnabled() && !is_ws_available() &&
      w.__FSS_HOST_RUNTIME__ && (Date.now() - (Number(w.__FSS_HOST_RUNTIME__.at) || 0)) < reuseMs) {
    syncHostRuntimeState(w.__FSS_HOST_RUNTIME__);
    return Promise.resolve(w.__FSS_HOST_RUNTIME__);
  }
  suspendPollInFlight = true;
  return readDiagJsonView('shunt-host', 6000)
    .then(({ data }) => {
      if (data && typeof data === 'object' && typeof data.runtimeState === 'string') {
        w.__FSS_HOST_RUNTIME__ = {
          runtimeState: data.runtimeState,
          suspendCode: String(data.suspendCode || ''),
          suspendReason: String(data.suspendReason || ''),
          suspendSince: Number(data.suspendSince || 0),
          uptimeSeconds: typeof data.uptimeSeconds === 'number' ? data.uptimeSeconds : -1,
          at: Date.now(),
        };
        syncHostRuntimeState(w.__FSS_HOST_RUNTIME__);
      }
      return data;
    })
    .catch(() => null)
    .finally(() => {
      suspendPollInFlight = false;
    });
}

export function syncUptimeSeconds(seconds, atMs) {
  const n = Number(seconds);
  if (!shellState.enabled) {
    shellState.uptime.baseSeconds = -1;
    shellState.uptime.syncedAtMs = 0;
    return;
  }
  if (Number.isFinite(n) && n >= 0) {
    shellState.uptime.baseSeconds = Math.floor(n);
    shellState.uptime.syncedAtMs = Number(atMs) || Date.now();
  }
}

function normalizeHeroTheme(val) {
  const s = String(val || 'globe').trim();
  return s === 'radar' || s === 'none' ? s : 'globe';
}

function syncUptimeFromSources() {
  if (!shellState.enabled) {
    shellState.uptime.baseSeconds = -1;
    shellState.uptime.syncedAtMs = 0;
    return;
  }
  const nowMs = Date.now();
  const startTs = Number(db_ss.ss_basic_start_ts || 0);
  if (Number.isFinite(startTs) && startTs >= 1577836800) {
    const nowSec = Math.floor(nowMs / 1000);
    if (nowSec >= startTs) {
      const dbElapsed = nowSec - startTs;
      const hostHint = w.__FSS_HOST_UPTIME__;
      // Prefer authoritative host monotonic uptime on first load when close, otherwise trust fresh db start_ts (e.g. post-restart)
      if (hostHint && typeof hostHint.seconds === 'number' && hostHint.seconds >= 0 && shellState.uptime.baseSeconds < 0) {
        const hintElapsed = hostHint.seconds + Math.max(0, Math.floor((nowMs - (hostHint.at || nowMs)) / 1000));
        if (Math.abs(hintElapsed - dbElapsed) < 120) {
          shellState.uptime.baseSeconds = hintElapsed;
          shellState.uptime.syncedAtMs = nowMs;
          return;
        }
      }
      shellState.uptime.baseSeconds = dbElapsed;
      shellState.uptime.syncedAtMs = nowMs;
      return;
    }
  }
  const hostHint = w.__FSS_HOST_UPTIME__;
  if (hostHint && typeof hostHint.seconds === 'number' && hostHint.seconds >= 0) {
    const elapsed = hostHint.seconds + Math.max(0, Math.floor((nowMs - (hostHint.at || nowMs)) / 1000));
    shellState.uptime.baseSeconds = elapsed;
    shellState.uptime.syncedAtMs = nowMs;
  }
}

function notify_vue_nodes_sync(immediate = false) {
  shellState.revisionTick++;
  if (w.fssShuntPage && typeof w.fssShuntPage.syncNodes === 'function') {
    w.fssShuntPage.syncNodes(!!immediate);
  }
  if (w.fssShuntPage && typeof w.fssShuntPage.bumpPagesRefresh === 'function') {
    w.fssShuntPage.bumpPagesRefresh();
  }
}

// ============================================================================
// WebSocket Transport Probe & Availability
// ============================================================================

function ws_host_allowed(host) {
  if (!host) return false;
  const env = getEnv();
  if (host === env.lan_ipaddr || host === 'localhost') return true;
  return is_private_ipv4_host(host);
}

function is_ws_transport_allowed() {
  return typeof location !== 'undefined' && location.protocol === 'http:';
}

export function is_ws_available() {
  const host = typeof location !== 'undefined' ? location.hostname : '';
  return ws_flag === 1 && is_ws_transport_allowed() && ws_host_allowed(host);
}

let wsProbeResolve = null;
function beginWsProbePromise() {
  if (w.__fssWsProbePromise && ws_probe_pending) return w.__fssWsProbePromise;
  w.__fssWsProbePromise = new Promise((resolve) => {
    wsProbeResolve = resolve;
  });
  return w.__fssWsProbePromise;
}
function settleWsProbePromise(ok) {
  const fn = wsProbeResolve;
  wsProbeResolve = null;
  if (typeof fn === 'function') fn(Boolean(ok));
}

function setWsSessionHint(ok) {
  try {
    if (typeof sessionStorage === 'undefined') return;
    if (ok) sessionStorage.setItem('fancyss.ws.ok', '1');
    else sessionStorage.removeItem('fancyss.ws.ok');
  } catch {}
}

export function mark_ws_unavailable() {
  ws_probe_pending = false;
  ws_probed_once = true;
  if (ws_flag === 1 || ws_flag === 0) ws_flag = 2;
  shellState.wsAvailable = false;
  setWsSessionHint(false);
  syncGlobalsToWindow();
  settleWsProbePromise(false);
}

export function wait_ws_probe_ready(timeoutMs = 2200) {
  if (!ws_probe_pending) return Promise.resolve(is_ws_available());
  const probe = w.__fssWsProbePromise;
  if (probe && typeof probe.then === 'function') {
    return Promise.race([
      probe.then(() => is_ws_available()),
      new Promise((resolve) => setTimeout(() => resolve(is_ws_available()), timeoutMs)),
    ]);
  }
  return Promise.resolve(is_ws_available());
}

export function try_ws_connect(probeOnly = true) {
  const host = typeof location !== 'undefined' ? location.hostname : '';
  if (ws_enable !== 1 || !is_ws_transport_allowed() || !ws_host_allowed(host) || typeof w.fssAdminSocket !== 'function') {
    ws_probe_pending = false;
    ws_probed_once = true;
    ws_flag = 0;
    shellState.wsAvailable = false;
    setWsSessionHint(false);
    syncGlobalsToWindow();
    settleWsProbePromise(false);
    if (!probeOnly) get_ss_status(false);
    return false;
  }
  ws_probe_pending = true;
  beginWsProbePromise();
  syncGlobalsToWindow();
  let sock;
  try {
    sock = w.fssAdminSocket();
  } catch {
    ws_probe_pending = false;
    ws_probed_once = true;
    ws_flag = 2;
    shellState.wsAvailable = false;
    setWsSessionHint(false);
    syncGlobalsToWindow();
    settleWsProbePromise(false);
    return false;
  }
  let done = false;
  const finishProbe = (flagVal) => {
    if (done) return;
    done = true;
    clearTimeout(timer);
    ws_probe_pending = false;
    ws_probed_once = true;
    ws_flag = flagVal;
    shellState.wsAvailable = ws_flag === 1;
    setWsSessionHint(ws_flag === 1);
    syncGlobalsToWindow();
    settleWsProbePromise(ws_flag === 1);
    try { sock.close(); } catch {}
    if (!probeOnly) get_ss_status(ws_flag === 1);
  };
  const timer = setTimeout(() => finishProbe(3), 2000);
  sock.onopen = () => {
    if (done) return;
    try { sock.send('ping'); } catch { finishProbe(2); }
  };
  sock.onerror = () => finishProbe(2);
  sock.onclose = () => finishProbe(2);
  sock.onmessage = (event) => finishProbe(event.data === 'ws_ok' ? 1 : 0);
  return true;
}

// ============================================================================
// DBus Loaders & Auto-Migration
// ============================================================================

function count_subscription_profile_nodes(item) {
  const ids = get_fss_node_ids();
  let count = 0;
  const pid = String((item || {}).id || '');
  const profileScope = pid ? `profile_${pid}` : '';
  const scope = build_subscription_profile_scope(item);
  for (let i = 0; i < ids.length; i++) {
    const raw = get_fss_raw_node(ids[i]);
    if (!raw || String(raw._source || '') !== 'subscribe') continue;
    if (pid && String(raw._profile_id || '') === pid) { count++; continue; }
    if (profileScope && String(raw._source_scope || '') === profileScope) { count++; continue; }
    if (scope && String(raw._source_scope || '') === scope) count++;
  }
  return count;
}

function set_subscription_profiles_state(payload) {
  const items = payload && Array.isArray(payload.items) ? payload.items : [];
  subscribeProfilesState = [];
  subscribeProfileMap = {};
  subscribeProfileScopeMap = {};
  items.forEach((item) => {
    const copy = Object.assign({}, item || {});
    if (copy.enabled === undefined || copy.enabled === null) copy.enabled = true;
    copy.schedule_enabled = copy.schedule_enabled !== false;
    const cnt = parseInt(copy.node_count, 10);
    copy.node_count = Number.isNaN(cnt) || cnt < 0 ? 0 : cnt;
    copy.airportDnsId = resolve_airport_dns_id_for_profile(copy);
    subscribeProfilesState.push(copy);
    if (copy.id) {
      subscribeProfileMap[copy.id] = copy;
      subscribeProfileScopeMap[`profile_${copy.id}`] = copy;
    }
    const sc = build_subscription_profile_scope(copy);
    if (sc) subscribeProfileScopeMap[sc] = copy;
  });
}

function upsert_subscription_profile_state(item) {
  const items = subscribeProfilesState.slice();
  const idx = items.findIndex((x) => String((x || {}).id || '') === String((item || {}).id || ''));
  if (idx >= 0) items[idx] = item;
  else items.push(item);
  set_subscription_profiles_state({ version: 1, items });
}

function apply_subscription_profiles_result(result) {
  const payload = build_subscription_profiles_payload_from_dbus(result || {}, count_subscription_profile_nodes);
  set_subscription_profiles_state(payload);
}

function unwrap_dbus_result_entry(raw) {
  return raw && raw.result && raw.result[0] && typeof raw.result[0] === 'object' ? raw.result[0] : {};
}

function fetch_dbus_ws_json(view, wantGz) {
  return wait_ws_probe_ready(2000).then((wsOk) => {
    if (!wsOk || typeof w.fssAdminReadWs !== 'function') return null;
    return new Promise((resolve) => {
      w.fssAdminReadWs(view, {
        gzip: !!wantGz,
        timeout: 15000,
        success(text) {
          try {
            const parsed = JSON.parse(String(text || ''));
            resolve(parsed && typeof parsed === 'object' ? parsed : null);
          } catch {
            resolve(null);
          }
        },
        error() {
          resolve(null);
        },
      });
    });
  });
}

function fetch_dbus_prefix(prefix, extraOpts) {
  const wantGz = prefix === 'fss_node' || prefix === 'ss';
  return fetch_dbus_ws_json(`dbus-get ${prefix}`, wantGz).then((parsed) => {
    if (parsed && parsed.result) {
      return { ok: true, result: unwrap_dbus_result_entry(parsed) };
    }
    const $ = jq();
    if (!$) return { ok: false, result: null };
    return fetch_dbus_json($, `/_api/${prefix}`, extraOpts);
  });
}

function fetch_subscription_profiles_dbus(cb) {
  fetch_dbus_prefix('ss_subprof_').then((res) => {
    if (res && res.ok) {
      apply_subscription_profiles_result(res.result || {});
      if (typeof cb === 'function') cb(true, subscribeProfilesState);
    } else {
      if (typeof cb === 'function') cb(false, subscribeProfilesState);
    }
  });
}

function apply_fss_data_result(result) {
  const obj = result && typeof result === 'object' ? result : {};
  db_fss = Object.assign({}, db_fss, obj);
  if (!Object.prototype.hasOwnProperty.call(obj, 'fss_data_cfg_err_map') || !obj.fss_data_cfg_err_map) {
    delete db_fss.fss_data_cfg_err_map;
  }
  if (!Object.prototype.hasOwnProperty.call(obj, 'fss_data_airport_dns_conflicts') || !obj.fss_data_airport_dns_conflicts) {
    delete db_fss.fss_data_airport_dns_conflicts;
  }
  if (!Object.prototype.hasOwnProperty.call(obj, 'fss_data_airport_special_ids') || !obj.fss_data_airport_special_ids) {
    delete db_fss.fss_data_airport_special_ids;
  }
  _cfgErrCacheRaw = null;
  shellState.airportConflicts = parse_airport_dns_conflicts(db_fss.fss_data_airport_dns_conflicts || '');
  sync_airport_special_ids(db_fss.fss_data_airport_special_ids || '');
  syncGlobalsToWindow();
}

function get_fss_data(cb) {
  return fetch_dbus_prefix('fss_data').then((res) => {
    if (res && res.ok) apply_fss_data_result(res.result || {});
    if (typeof cb === 'function') cb(db_fss);
    return db_fss;
  });
}

function apply_fss_node_result(result) {
  const obj = result && typeof result === 'object' ? result : {};
  // Remove stale fss_node_* keys deleted on router
  Object.keys(db_fss).forEach((k) => {
    if (k.indexOf('fss_node_') === 0 && !Object.prototype.hasOwnProperty.call(obj, k)) delete db_fss[k];
  });
  db_fss = Object.assign({}, db_fss, obj);
  syncGlobalsToWindow();
}

function get_fss_node_data(cb) {
  return fetch_dbus_prefix('fss_node').then((res) => {
    if (res && res.ok) apply_fss_node_result(res.result || {});
    if (typeof cb === 'function') cb(db_fss);
    return db_fss;
  });
}

function fetch_dbus_json($, url, extraOpts) {
  return new Promise((resolve) => {
    $.ajax(Object.assign({
      type: 'GET',
      url,
      dataType: 'json',
      cache: false,
      success(data) {
        resolve({ ok: true, result: (data && data.result && data.result[0]) ? data.result[0] : {} });
      },
      error() {
        resolve({ ok: false, result: null });
      },
    }, extraOpts || {}));
  });
}

function apply_fss_bundle_results(fssDataRes, fssNodeRes, subProfRes) {
  // Apply in deterministic dependency order: meta -> nodes -> subscription profile counts
  if (fssDataRes && fssDataRes.ok) apply_fss_data_result(fssDataRes.result);
  if (fssNodeRes && fssNodeRes.ok) apply_fss_node_result(fssNodeRes.result);
  if (subProfRes && subProfRes.ok) apply_subscription_profiles_result(subProfRes.result);
}

function fetch_dbus_bundle_or_http(includeSs, ssExtraOpts) {
  const view = includeSs ? 'dbus-bundle' : 'dbus-fss';
  return fetch_dbus_ws_json(view, true).then((parsed) => {
    if (parsed && (!includeSs || (parsed.ss && parsed.ss.result)) && parsed.fss_data && parsed.fss_node) {
      return {
        ssRes: includeSs ? { ok: true, result: unwrap_dbus_result_entry(parsed.ss) } : null,
        fssDataRes: { ok: true, result: unwrap_dbus_result_entry(parsed.fss_data) },
        fssNodeRes: { ok: true, result: unwrap_dbus_result_entry(parsed.fss_node) },
        subProfRes: { ok: true, result: unwrap_dbus_result_entry(parsed.ss_subprof) },
      };
    }
    const $ = jq();
    if (!$) return null;
    if (isArmHttpdGuardEnabled()) {
      const loadFssSeq = (ssRes) =>
        fetch_dbus_json($, '/_api/fss_data').then((fssDataRes) =>
          fetch_dbus_json($, '/_api/fss_node').then((fssNodeRes) =>
            fetch_dbus_json($, '/_api/ss_subprof_').then((subProfRes) => ({
              ssRes,
              fssDataRes,
              fssNodeRes,
              subProfRes,
            }))
          )
        );
      if (includeSs) {
        return fetch_dbus_json($, '/_api/ss', ssExtraOpts).then((ssRes) => {
          if (!ssRes || !ssRes.ok) {
            return { ssRes, fssDataRes: null, fssNodeRes: null, subProfRes: null };
          }
          return loadFssSeq(ssRes);
        });
      }
      return loadFssSeq(null);
    }
    if (includeSs) {
      return Promise.all([
        fetch_dbus_json($, '/_api/ss', ssExtraOpts),
        fetch_dbus_json($, '/_api/fss_data'),
        fetch_dbus_json($, '/_api/fss_node'),
        fetch_dbus_json($, '/_api/ss_subprof_'),
      ]).then(([ssRes, fssDataRes, fssNodeRes, subProfRes]) => ({ ssRes, fssDataRes, fssNodeRes, subProfRes }));
    }
    return Promise.all([
      fetch_dbus_json($, '/_api/fss_data'),
      fetch_dbus_json($, '/_api/fss_node'),
      fetch_dbus_json($, '/_api/ss_subprof_'),
    ]).then(([fssDataRes, fssNodeRes, subProfRes]) => ({ ssRes: null, fssDataRes, fssNodeRes, subProfRes }));
  });
}

function refresh_fss_bundle(cb) {
  return fetch_dbus_bundle_or_http(false).then((bundle) => {
    if (bundle) apply_fss_bundle_results(bundle.fssDataRes, bundle.fssNodeRes, bundle.subProfRes);
    if (typeof cb === 'function') cb(db_fss);
  });
}

function normalize_latency_val() {
  if (!db_ss.ss_basic_latency_val) db_ss.ss_basic_latency_val = '2';
  if (!db_ss.ss_basic_latency_batch) db_ss.ss_basic_latency_batch = '1';
  if (!db_ss.ss_basic_lt_web_time) db_ss.ss_basic_lt_web_time = '30';
}

function need_auto_migrate_nodes() {
  if (node_auto_migrate_attempted || db_fss.fss_data_schema == '2') return false;
  return Object.keys(db_ss).some((k) => /^ssconf_basic_name_\d+$/.test(k));
}

function auto_migrate_node_storage(cb) {
  node_auto_migrate_attempted = true;
  fssUi.showHotToast({ running: true, title: '正在升级节点数据结构', step: '检测到旧版节点格式，自动迁移至 schema2…' });
  const id = 1 + Math.floor(Math.random() * 99999999);
  const poll = (retry) => {
    get_fss_data((d) => {
      if (d && d.fss_data_schema == '2') {
        fssUi.hideHotToast();
        if (typeof cb === 'function') cb(true);
        return;
      }
      if (retry >= 40) {
        fssUi.hideHotToast();
        fssUi.msg('节点数据自动升级失败，暂时继续使用旧版结构', { tone: 'warn' });
        if (typeof cb === 'function') cb(false);
        return;
      }
      setTimeout(() => poll(retry + 1), 500);
    });
  };
  const onErr = () => {
    fssUi.hideHotToast();
    fssUi.msg('节点数据自动升级失败，暂时继续使用旧版结构', { tone: 'warn' });
    if (typeof cb === 'function') cb(false);
    return true;
  };
  if (typeof w.fssAdminControl === 'function') {
    w.fssAdminControl(id, ['conf-action', 'migrate_schema2'], null, () => poll(0), onErr);
    return;
  }
  const $ = jq();
  $.ajax({
    type: 'POST',
    contentType: 'application/json',
    url: '/_api/',
    data: JSON.stringify({ id, method: 'ss_conf.sh', params: ['migrate_schema2'], fields: '' }),
    dataType: 'json',
    success() { poll(0); },
    error: onErr,
  });
}

export function refresh_dbss(cb) {
  return fetch_dbus_bundle_or_http(true).then((bundle) => {
    if (!bundle || !bundle.ssRes || !bundle.ssRes.ok) {
      if (typeof cb === 'function') cb(false);
      return;
    }
    db_ss = bundle.ssRes.result || {};
    sync_pkg_runtime_meta();
    normalize_latency_val();
    hydrateSmartdnsFromDb();
    apply_fss_bundle_results(bundle.fssDataRes, bundle.fssNodeRes, bundle.subProfRes);
    generate_node_info();
    notify_vue_nodes_sync(true);
    sync_status_polling_after_dbus_refresh();
    if (db_ss.ss_basic_enable === '1') {
      refreshHostRuntimeState();
    } else {
      syncHostRuntimeState({ runtimeState: 'stopped' });
    }
    if (typeof cb === 'function') cb(true);
  });
}

export function refresh_table(cb) {
  refresh_fss_bundle(() => {
    generate_node_info();
    if (is_latency_feature_enabled() && !batch_test_running) {
      if (suppressLatencyCacheReloadOnce) suppressLatencyCacheReloadOnce = false;
      else load_latency_cache();
    }
    notify_vue_nodes_sync(true);
    if (typeof cb === 'function') cb();
  });
}

export function get_dbus_data(cb) {
  return fetch_dbus_bundle_or_http(true, { timeout: 0 }).then((bundle) => {
    if (!bundle || !bundle.ssRes || !bundle.ssRes.ok) {
      shellState.loading = false;
      shellState.loadError = 'skipd 数据读取错误，请检查路由器连接或重新登录。';
      fssUi.alert('数据读取失败', 'skipd 数据读取错误，请检查管理会话或刷新后重试！', 'danger');
      if (typeof cb === 'function') cb(false);
      return;
    }
    db_ss = bundle.ssRes.result || {};
    sync_pkg_runtime_meta();
    normalize_latency_val();
    apply_fss_bundle_results(bundle.fssDataRes, bundle.fssNodeRes, bundle.subProfRes);

    function finishHydrate() {
      hydrateSmartdnsFromDb();
      generate_node_info();
      shellState.ready = true;
      shellState.loading = false;
      shellState.loadError = '';
      if (shellState.activeTab === 1) {
        maybe_start_node_latency_auto_refresh();
      } else if (is_latency_feature_enabled()) {
        load_latency_cache();
      }
      check_reference_notice();
      if (!versionFetched) { versionFetched = true; version_show(); }
      if (!messageFetched) { messageFetched = true; message_show(); }
      notify_vue_nodes_sync(true);
      sync_status_polling_after_dbus_refresh();
      if (db_ss.ss_basic_enable === '1') {
        refreshHostRuntimeState({ reuseRecentMs: 4000 });
      } else {
        syncHostRuntimeState({ runtimeState: 'stopped' });
      }
      if (typeof cb === 'function') cb(true);
    }

    if (need_auto_migrate_nodes()) {
      auto_migrate_node_storage((done) => {
        if (done) get_dbus_data(cb);
        else finishHydrate();
      });
      return;
    }
    finishHydrate();
  });
}

// ============================================================================
// Migration, Reference, Empty-Node, Block & SOCKS5 Dialogs (100% Vue FssUi)
// ============================================================================

function close_node_migration_notice() {
  if (db_fss.fss_data_migration_notice != '1') return;
  const id = 1 + Math.floor(Math.random() * 99999999);
  const fields = { fss_data_migration_notice: '0' };
  const onOk = () => { db_fss.fss_data_migration_notice = '0'; };
  if (typeof w.fssAdminControl === 'function') {
    w.fssAdminControl(id, ['dismiss-notice', 'migration'], fields, onOk, () => true);
    return;
  }
  const $ = jq();
  $.ajax({
    type: 'POST',
    contentType: 'application/json',
    cache: false,
    url: '/_api/',
    data: JSON.stringify({ id, method: 'dummy_script.sh', params: [], fields }),
    dataType: 'json',
    success: onOk,
  });
}

function check_node_migration_notice() {
  if (db_fss.fss_data_schema == '2' && db_fss.fss_data_migration_notice == '1') {
    prepare_route_file(1, () => {
      fssUi.openDialog({
        tone: 'info',
        title: '节点数据升级提醒',
        lead: '检测到本次版本已完成节点数据结构升级',
        items: [
          '1. 老版本 fancyss 无法直接识别新的节点存储结构；',
          '2. 如果未来需要回退旧版本，请先下载「旧版兼容备份」；',
          '3. 关闭此窗口后，可随时到「附加功能 → 备份/恢复」导出配置；',
          '4. 建议回退旧版本前，先在当前新版本导出一次最新配置。',
        ],
        confirmText: '下载旧版兼容备份',
        cancelText: '我已经备份',
        onConfirm() {
          close_node_migration_notice();
          download_prepared_route_file(1, (ok) => {
            if (!ok) fssUi.msg('旧版兼容备份下载失败，请重试', { tone: 'danger' });
          });
        },
        onCancel() {
          close_node_migration_notice();
        },
      });
    });
  }
}

function close_reference_notice() {
  if (!db_fss.fss_data_reference_notice && !db_fss.fss_data_reference_notice_ts) return;
  const id = 1 + Math.floor(Math.random() * 99999999);
  const fields = {
    fss_data_reference_notice: '',
    fss_data_reference_notice_ts: '',
    fss_reference_notice: '',
    fss_reference_notice_ts: '',
  };
  const onOk = () => {
    db_fss.fss_data_reference_notice = '';
    db_fss.fss_data_reference_notice_ts = '';
    referenceNoticeShownTs = '';
  };
  if (typeof w.fssAdminControl === 'function') {
    w.fssAdminControl(id, ['dismiss-notice', 'reference'], fields, onOk, () => true);
    return;
  }
  const $ = jq();
  $.ajax({
    type: 'POST',
    contentType: 'application/json',
    cache: false,
    url: '/_api/',
    data: JSON.stringify({ id, method: 'dummy_script.sh', params: [], fields }),
    dataType: 'json',
    success: onOk,
  });
}

function check_reference_notice() {
  if (db_fss.fss_data_migration_notice == '1') return;
  const raw = db_fss.fss_data_reference_notice || db_fss.fss_reference_notice || '';
  if (!raw) { referenceNoticeShownTs = ''; return; }
  let payload = null;
  try {
    payload = JSON.parse(base64_decode_utf8(raw) || '{}');
  } catch {
    return;
  }
  if (!payload || !Array.isArray(payload.items) || !payload.items.length) return;
  if (referenceNoticeShownTs === String(payload.ts || '')) return;
  referenceNoticeShownTs = String(payload.ts || '');
  fssUi.openDialog({
    tone: 'warn',
    title: '节点引用提醒',
    lead: '订阅后检测到部分节点引用需要你确认处理',
    items: payload.items.map((it) => `${it.title || '引用提醒'}：${it.message || ''}`),
    message: '这些提醒不会自动替你决定最终策略，请按需检查运行节点、节点分组和高级分流配置。',
    confirmText: '我知道了',
    cancelText: '',
    onConfirm: close_reference_notice,
    onCancel: close_reference_notice,
  });
}

function showEmptyNodeDialog() {
  emptyNodePopped = true;
  const hasAds = !!(shellState.notices.adsUrl1 && shellState.notices.adsDes1);
  fssUi.openDialog({
    tone: 'info',
    title: '尚未添加代理节点',
    lead: '当前还没有配置任何代理节点，无法启动服务',
    message: hasAds
      ? `请先前往「更新管理」配置机场订阅（支持链接/文件导入），或在「节点管理」手动添加节点。\n推荐参考：${shellState.notices.adsDes1}`
      : '请先前往「更新管理」配置机场订阅（支持链接/文件导入），或在「节点管理」手动添加节点。',
    confirmText: '配置机场订阅',
    cancelText: '稍后再说',
    onConfirm() {
      switchTab(7);
    },
  });
}

function show_cfg_err_block_dialog(nodeId, info) {
  const c = confs[String(nodeId || '')];
  const name = (c && c.name) ? String(c.name) : `节点 #${nodeId}`;
  fssUi.openDialog({
    tone: 'warn',
    title: '节点配置异常提醒',
    lead: `节点【${name}】配置异常，暂不可启用`,
    badge: '问题来源：Xray-core 上游安全策略不兼容，并非 fancyss 插件故障',
    message: info.zhReason || '当前节点配置不被新版 Xray-core 支持。',
    code: info.rawErr ? `Xray 原始报错：${info.rawErr}` : '',
    confirmText: '去编辑节点',
    cancelText: '取消',
    onConfirm() {
      if (w.fssShuntPage && typeof w.fssShuntPage.openNodeModal === 'function') {
        w.fssShuntPage.openNodeModal(String(nodeId));
      }
    },
  });
}

function show_shunt_node_block_dialog(nodeId) {
  const sid = String(nodeId || '');
  const c = confs[sid] || {};
  const cfgErr = get_node_cfg_err_info(sid, c);
  if (cfgErr) {
    show_cfg_err_block_dialog(sid, cfgErr);
    return;
  }
  let msg = '';
  if (String(c.type || '') === '10') msg = get_chain_broken_message(sid);
  if (!msg) {
    const typeLabel = get_node_display_type_label(c, { includeMigration: false }) || '该';
    msg = String(c.type || '') === '0' && String(c.ss_obfs || '0') === 'tls'
      ? 'SS[tls obfs] 协议节点暂不支持 Xray 分流，请选择 SS 无 obfs / http obfs 节点或切换其它代理模式！'
      : `${typeLabel} 协议节点暂不支持 Xray 分流，请选择其它节点或切换其它代理模式！`;
  }
  fssUi.openDialog({
    tone: 'warn',
    title: '节点选择提醒',
    lead: c.name ? `节点【${c.name}】无法在当前模式下启用` : '当前节点无法启用',
    message: msg,
    confirmText: '我知道了',
    cancelText: '',
  });
}

function show_socks5_direct_confirm_dialog(items, onContinue) {
  const names = items.map((x) => `[SOCKS5] ${x.name}（${x.role}）`);
  fssUi.openDialog({
    tone: 'danger',
    title: 'SOCKS5 节点直连安全提示',
    lead: '即将直接启用独立 SOCKS5 节点，存在安全与封锁风险',
    badge: names.join(' · '),
    items: [
      '明文无加密传输：SOCKS5 是无加密明文代理协议，不具备任何流量混淆与抗审查能力。',
      '海外直连易被封锁：若为海外住宅 IP / 家宽落地，路由器直连极易触发特征拦截或目标封锁。',
      '推荐用法：在「添加节点 → 链式」中设为落地节点，前置搭配加密节点（VLESS / Trojan / Hysteria2 / AnyTLS / Mieru）转发。',
      '例外情况：若该 SOCKS5 位于内网或已经过本地加密隧道转发，可安全继续启用。',
    ],
    confirmText: '已知晓风险，继续使用',
    cancelText: '取消使用',
    onConfirm() {
      if (typeof onContinue === 'function') onContinue();
    },
  });
}

function inspectWireGuardDirectRisk(nodeConf, accountPayload, saveMainPanelNode) {
  let rawJson = '';
  let srv = '';
  if (saveMainPanelNode && accountPayload?.flag === 'wireguard') {
    rawJson = String(accountPayload.wireguardJson || accountPayload.form?.xray_json || '');
    srv = trimStr(accountPayload.wireguardServer || accountPayload.form?.wg_server || '');
  } else if (nodeConf && String(nodeConf.type || '') !== '10' && is_wireguard_node_conf(nodeConf)) {
    srv = trimStr(nodeConf.server || '');
    if (nodeConf.xray_json) {
      rawJson = String(nodeConf.xray_json).trim().startsWith('{') ? String(nodeConf.xray_json) : Base64.decode(nodeConf.xray_json);
    }
  } else {
    return null;
  }
  let hasFinalMask = false;
  if (rawJson) {
    try {
      const doc = JSON.parse(rawJson);
      const ob = Array.isArray(doc?.outbounds) ? doc.outbounds[0] : doc?.outbound;
      if (ob?.streamSettings?.finalmask && typeof ob.streamSettings.finalmask === 'object' && Object.keys(ob.streamSettings.finalmask).length > 0) {
        hasFinalMask = true;
      }
      if (!srv && ob?.settings?.peers?.[0]?.endpoint) {
        const ep = String(ob.settings.peers[0].endpoint).trim();
        srv = ep.startsWith('[') ? ep.replace(/^\[([^\]]+)\].*$/, '$1') : ep.replace(/:[^:]+$/, '');
      }
    } catch {}
  }
  if (hasFinalMask) return null;
  if (srv && is_private_xray_host(srv)) return null;
  return { server: srv };
}

function show_wireguard_direct_confirm_dialog(items, onContinue) {
  const names = items.map((x) => `[WireGuard] ${x.name}（${x.role}）`);
  fssUi.openDialog({
    tone: 'warn',
    title: 'WireGuard 节点直连使用提示',
    lead: 'WireGuard 协议不具备抗审查混淆能力，跨境直连易受 UDP 阻断或限速',
    badge: names.join(' · '),
    items: [
      '强加密但特征明显：WireGuard 内部流量经过加密，但固定 UDP 握手特征在跨境环境下容易触发 QoS 限速或端口阻断。',
      '推荐用法：在「添加节点 → 链式」中设为落地节点（如 Cloudflare WARP / 家宽 WG），前置搭配支持 UDP 的加密节点（VLESS / Trojan / Hysteria2 / AnyTLS / Mieru）转发。',
      '适用直连场景：若用于国内公网/内网异地组网、海外网络直连、WARP 优选或已了解直连特性，可直接继续启用；本提示仅尽提醒义务，不限制功能与测速。',
    ],
    confirmText: '已知晓，继续使用',
    cancelText: '取消',
    onConfirm() {
      if (typeof onContinue === 'function') onContinue();
    },
  });
}

// ============================================================================
// Headless Save & Master Switch
// ============================================================================

function collectAccountNodeFieldsIntoDbus(dbus, nodeSel, payload) {
  const f = payload.form || {};
  const flag = String(payload.flag || '');
  const isTruthy = (v) => v === true || v === 1 || String(v || '') === '1';
  const setF = (k, v) => { dbus[`ssconf_basic_${k}_${nodeSel}`] = v == null ? '' : String(v); };
  const trimF = (k) => trimStr(f[k]);
  const boolF = (k) => (isTruthy(f[k]) ? '1' : '');

  const modeVal = String(payload.mode || shellState.mode || '7');
  setF('mode', modeVal === '7' ? get_node_persistent_mode(nodeSel) : modeVal);

  if (flag === 'shadowsocks') {
    ['server', 'port', 'method', 'ss_obfs_host'].forEach((k) => setF(k, trimF(k)));
    setF('ss_obfs', trimF('ss_obfs') !== '0' ? trimF('ss_obfs') : '');
    setF('password', Base64.encode(trimF('password')));
  } else if (flag === 'shadowsocksR') {
    ['server', 'port', 'method', 'rss_obfs', 'rss_protocol', 'rss_obfs_param', 'rss_protocol_param'].forEach((k) => setF(k, trimF(k)));
    setF('password', Base64.encode(trimF('password')));
  } else if (flag === 'v2ray') {
    if (isTruthy(f.v2ray_use_json)) {
      setF('v2ray_use_json', '1');
      const rawVj = String(f.v2ray_json || '');
      if (!isJSON(rawVj) || rawVj.indexOf('outbound') === -1) {
        fssUi.alert('JSON 格式有误', '输入的 V2Ray 配置不是包含 outbound 的标准 JSON！', 'danger');
        return false;
      }
      setF('v2ray_json', Base64.encode(compact_node_json(rawVj)));
    } else {
      setF('v2ray_use_json', '0');
      setF('v2ray_json', '');
      ['server', 'port', 'v2ray_uuid', 'v2ray_alterid', 'v2ray_security', 'v2ray_network',
        'v2ray_headtype_tcp', 'v2ray_headtype_kcp', 'v2ray_kcp_seed', 'v2ray_headtype_quic',
        'v2ray_grpc_mode', 'v2ray_grpc_authority', 'v2ray_network_path', 'v2ray_network_host',
        'v2ray_network_security', 'v2ray_network_security_sni', 'v2ray_mux_concurrency'].forEach((k) => setF(k, trimF(k)));
      ['v2ray_mux_enable', 'v2ray_network_security_ai', 'v2ray_network_security_alpn_h3',
        'v2ray_network_security_alpn_h2', 'v2ray_network_security_alpn_http'].forEach((k) => setF(k, boolF(k)));
    }
  } else if (flag === 'xray' || flag === 'socks5' || flag === 'wireguard') {
    const xJson = payload.wireguardJson || payload.socksJson || payload.xdriveJson || (isTruthy(f.xray_use_json) ? String(f.xray_json || '') : null);
    if (xJson !== null) {
      const err = validate_xray_node_json(xJson);
      if (err) {
        fssUi.alert('Xray JSON 校验失败', err, 'danger');
        return false;
      }
      setF('xray_use_json', '1');
      setF('xray_json', Base64.encode(compact_node_json(xJson)));
      if (flag === 'wireguard') {
        setF('xray_prot', 'wireguard');
        if (payload.wireguardServer) setF('server', trimStr(payload.wireguardServer));
        if (payload.wireguardPort) setF('port', trimStr(payload.wireguardPort));
      } else if (flag === 'socks5' || Socks5Form.parse(xJson)) {
        setF('xray_prot', 'socks');
      }
    } else {
      setF('xray_use_json', '');
      setF('xray_json', '');
      ['server', 'port', 'xray_uuid', 'xray_encryption', 'xray_network',
        'xray_headtype_tcp', 'xray_headtype_kcp', 'xray_kcp_seed', 'xray_headtype_quic',
        'xray_grpc_mode', 'xray_grpc_authority', 'xray_xhttp_mode', 'xray_xhttp_extra', 'xray_fm',
        'xray_network_path', 'xray_network_host', 'xray_network_security', 'xray_network_security_sni',
        'xray_pcs', 'xray_vcn', 'xray_fingerprint', 'xray_publickey', 'xray_shortid', 'xray_spiderx'].forEach((k) => setF(k, trimF(k)));
      ['xray_network_security_ai', 'xray_network_security_alpn_h3', 'xray_network_security_alpn_h2',
        'xray_network_security_alpn_http', 'xray_show'].forEach((k) => setF(k, boolF(k)));
      const xProt = String(f.xray_prot || 'vless') || 'vless';
      setF('xray_prot', xProt);
      setF('xray_flow', should_show_xray_flow(trimF('xray_network'), trimF('xray_network_security'), xProt, trimF('xray_encryption')) ? trimF('xray_flow') : '');
    }
  } else if (flag === 'trojan') {
    ['server', 'port', 'trojan_uuid', 'trojan_sni', 'trojan_pcs', 'trojan_vcn'].forEach((k) => setF(k, trimF(k)));
    ['trojan_ai', 'trojan_alpn_h3', 'trojan_alpn_h2', 'trojan_alpn_http', 'trojan_tfo'].forEach((k) => setF(k, boolF(k)));
  } else if (flag === 'naive') {
    ['naive_prot', 'naive_server', 'naive_port'].forEach((k) => setF(k, trimF(k)));
    setF('naive_user', String(f.naive_user || ''));
    setF('naive_pass', Base64.encode(String(f.naive_pass || '')));
  } else if (flag === 'tuic') {
    setF('tuic_json', Base64.encode(compact_node_json(String(f.tuic_json || ''))));
  } else if (flag === 'hysteria2') {
    ['hy2_server', 'hy2_port', 'hy2_hop_interval', 'hy2_pass', 'hy2_up', 'hy2_dl',
      'hy2_obfs', 'hy2_obfs_pass', 'hy2_sni', 'hy2_pcs', 'hy2_vcn', 'hy2_cg', 'hy2_fm'].forEach((k) => setF(k, trimF(k)));
    if (payload.normalizedHy2) {
      setF('hy2_port', payload.normalizedHy2.port);
      setF('hy2_hop_interval', payload.normalizedHy2.hopInterval);
    }
    setF('hy2_ai', boolF('hy2_ai'));
    setF('hy2_tfo', boolF('hy2_tfo'));
  } else if (flag === 'anytls') {
    ['anytls_server', 'anytls_port', 'anytls_sni', 'anytls_pcs', 'anytls_pass'].forEach((k) => setF(k, trimF(k)));
    setF('anytls_ai', isTruthy(f.anytls_ai) ? '1' : '0');
  } else if (flag === 'mieru') {
    ['mieru_server', 'mieru_port', 'mieru_transport', 'mieru_user', 'mieru_pass', 'mieru_mux', 'mieru_handshake', 'mieru_mtu', 'mieru_tp'].forEach((k) => setF(k, trimF(k)));
    if (payload.normalizedMieru) {
      setF('mieru_port', payload.normalizedMieru.port);
      setF('mieru_transport', payload.normalizedMieru.transport);
      setF('mieru_mux', payload.normalizedMieru.mux);
      setF('mieru_handshake', payload.normalizedMieru.handshake);
      setF('mieru_mtu', payload.normalizedMieru.mtu);
      setF('mieru_tp', payload.normalizedMieru.tp);
    }
  } else if (flag === 'chain') {
    const rId = trimF('chain_relay_id');
    const lId = trimF('chain_landing_id');
    setF('chain_relay_id', rId);
    setF('chain_relay_identity', get_node_identity(rId) || '');
    setF('chain_landing_id', lId);
    setF('chain_landing_identity', get_node_identity(lId) || '');
  }
  return true;
}

function predictApplyUiMode(action, postDbus, nodeSel) {
  if (action === 'restart' || action === 'stop' || String(db_ss.ss_basic_enable || '0') !== '1') {
    return { expectedUi: 'log', scopeHint: action };
  }
  const ignoredRe = /^(fss_node_postsave_ids|ss_basic_(action|status|wait|start_ts|webtest_ts|webtest_ts_epoch|webtest_all|score|latency_val|latency_batch|tablet|dig_opt|dig_opt_usr|logname|node_cards|node_card_order|noserver|row|hero_theme|version_web|internet6_flag))$/;
  const keys = Object.keys(postDbus || {}).filter((k) => !ignoredRe.test(k));
  if (!keys.length) return { expectedUi: 'toast', scopeHint: 'checking' };

  const isShuntKey = (k) => /^(fss_node_current(_identity)?|ssconf_basic_node)$/.test(k);
  const isDnsKey = (k) => /^(ss_basic_chng($|_)|ss_basic_smrt($|_)|ss_basic_block_resov$|ss_basic_add_ispdns$)/.test(k);
  const isCronKey = (k) => /^(ss_reboot_check|ss_basic_(rule_update(_(time|min|week|day|inter_(pre|hour|day)|custom))?|node_update(_day|_hr)?|lt_cru_(opts|time)|week|day|time_(hour|min)|inter_(pre|min|hour|day)|custom))$/.test(k);
  const isNodeBlobKey = (k) => /^(fss_node_\d+|fss_node_(config|catalog)_ts)$/.test(k);

  let hasCore = false;
  let hasDns = false;
  let hasShunt = false;
  let hasCron = false;
  let hasNodeEdit = false;
  for (let i = 0; i < keys.length; i++) {
    const k = keys[i];
    if (isShuntKey(k)) hasShunt = true;
    else if (isDnsKey(k)) hasDns = true;
    else if (isCronKey(k)) hasCron = true;
    else if (isNodeBlobKey(k)) hasNodeEdit = true;
    else hasCore = true;
  }

  if (hasCore) return { expectedUi: 'log', scopeHint: 'full' };
  if (hasDns && !hasShunt && !hasNodeEdit && !hasCron) return { expectedUi: 'toast', scopeHint: 'dns' };
  if (hasCron && !hasShunt && !hasDns && !hasNodeEdit) return { expectedUi: 'toast', scopeHint: 'cron' };
  if (hasDns && (hasShunt || hasNodeEdit)) return { expectedUi: 'log', scopeHint: 'full' };
  if (hasShunt && !hasDns && !hasCron) {
    const oldId = String(get_saved_current_node_id() || '');
    const newId = String(nodeSel || postDbus.fss_node_current || postDbus.ssconf_basic_node || oldId);
    const oldType = oldId && confs[oldId] ? String(confs[oldId].type || '') : '';
    const newType = newId && confs[newId] ? String(confs[newId].type || '') : '';
    if (oldType === '6' || newType === '6') return { expectedUi: 'log', scopeHint: 'full' };
    return { expectedUi: 'toast', scopeHint: 'shunt' };
  }
  return { expectedUi: 'toast', scopeHint: 'checking' };
}

export function save(opts = {}) {
  const options = (opts && typeof opts === 'object') ? opts : {};
  if (w.fssApplyPending) return false;
  if (!options.bypassShuntSave && w.fssShuntPage && typeof w.fssShuntPage.save === 'function' && w.fssShuntPage.save()) {
    return false;
  }

  const overlay = options.overlay || {};
  const merged = Object.assign({}, db_ss, overlay);
  const enableVal = String(merged.ss_basic_enable !== undefined ? merged.ss_basic_enable : (shellState.enabled ? '1' : '0'));
  const modeVal = String(options.mode || overlay.ss_basic_mode || shellState.mode || db_ss.ss_basic_mode || '7');
  let node_sel = resolve_node_id(options.nodeId || shellState.selectedNodeId || get_saved_current_node_id(), true);
  const accountPayload = options.accountPayload || null;
  const saveMainPanelNode = Boolean(accountPayload && accountPayload.formDirty && accountPayload.form && node_sel);

  if (enableVal === '1' && !node_sel) {
    if (ss_nodes.length === 0) {
      showEmptyNodeDialog();
      return false;
    }
    const vFallback = w.fssShuntPage && typeof w.fssShuntPage.getVirtualMainFallbackNodeId === 'function'
      ? resolve_node_id(w.fssShuntPage.getVirtualMainFallbackNodeId(), true)
      : '';
    if (vFallback) {
      node_sel = vFallback;
    } else {
      fssUi.msg('当前主节点待选，请先在「帐号设置」或「节点管理」中选择一个主节点后再启用插件', { tone: 'warn', time: 4000 });
      return false;
    }
  }

  // Chain remote validation when editing a chain node in Account tab
  if (saveMainPanelNode && accountPayload.flag === 'chain' && options.chainValidated !== true) {
    const rId = trimStr(accountPayload.form.chain_relay_id);
    const lId = trimStr(accountPayload.form.chain_landing_id);
    ChainHelper.validateRemote(rId, lId, (ok, msg) => {
      if (!ok) {
        fssUi.alert('链式代理校验失败', msg || '链式节点配置无效', 'danger');
        return;
      }
      save(Object.assign({}, options, { chainValidated: true }));
    });
    return false;
  }

  const c = node_sel ? confs[node_sel] : null;
  if (enableVal === '1' && c && String(c.type || '') === '10' && !saveMainPanelNode && get_chain_broken_message(node_sel)) {
    show_shunt_node_block_dialog(node_sel);
    return false;
  }
  if (enableVal === '1' && modeVal === '7' && node_sel && !saveMainPanelNode && !is_shunt_supported_node(node_sel)) {
    show_shunt_node_block_dialog(node_sel);
    return false;
  }

  // Standalone SOCKS5 security confirm when enabling
  if (enableVal === '1' && node_sel && options.socksConfirmed !== true) {
    const isSocks =
      (saveMainPanelNode && accountPayload.flag === 'socks5') ||
      (c && String(c.type || '') !== '10' && (is_pure_socks_node_conf(c) || (String(c.type || '') === '4' && String(c.xray_prot || '').toLowerCase() === 'socks')));
    if (isSocks) {
      const name = (c && c.name) || `节点 ${node_sel}`;
      show_socks5_direct_confirm_dialog([{ id: node_sel, name, role: '当前主节点' }], () => {
        save(Object.assign({}, options, { socksConfirmed: true }));
      });
      return false;
    }
  }

  // Standalone public bare WireGuard reminder (non-blocking: reminds user when turning on or switching/editing WG main node)
  if (enableVal === '1' && node_sel && options.wgConfirmed !== true) {
    const wasEnabled = String(db_ss.ss_basic_enable || '0') === '1';
    const prevNodeId = String(get_saved_current_node_id() || '');
    const needsWgNotice = !wasEnabled || prevNodeId !== String(node_sel) || saveMainPanelNode;
    if (needsWgNotice) {
      const wgRisk = inspectWireGuardDirectRisk(c, accountPayload, saveMainPanelNode);
      if (wgRisk) {
        const name = (c && c.name) || `节点 ${node_sel}`;
        show_wireguard_direct_confirm_dialog([{ id: node_sel, name, role: '当前主节点' }], () => {
          save(Object.assign({}, options, { wgConfirmed: true }));
        });
        return false;
      }
    }
  }

  // Validate wblist if included in overlay
  if (options.rawWblist) {
    const err = validateWblistFields(options.rawWblist);
    if (err) {
      fssUi.alert('黑白名单格式错误', err, 'danger');
      return false;
    }
  }

  // Build full candidate DBus map from current saved state + overlay
  const dbus = {};
  ALL_SS_INPUT_KEYS.forEach((k) => {
    if (Object.prototype.hasOwnProperty.call(merged, k)) dbus[k] = String(merged[k] == null ? '' : merged[k]);
  });
  ALL_SS_CHECK_KEYS.forEach((k) => {
    if (Object.prototype.hasOwnProperty.call(merged, k)) dbus[k] = merged[k] == '1' || merged[k] === true ? '1' : '0';
  });
  ALL_SS_B64_KEYS.forEach((k) => {
    if (Object.prototype.hasOwnProperty.call(overlay, k)) {
      dbus[k] = String(overlay[k] == null ? '' : overlay[k]);
    } else if (Object.prototype.hasOwnProperty.call(db_ss, k)) {
      dbus[k] = String(db_ss[k] == null ? '' : db_ss[k]);
    }
  });

  // SmartDNS encoded groups
  if (options.smartdnsGroups) {
    dbus.ss_basic_smrt_chn_dns = encode_smartdns_payload(options.smartdnsGroups.chn, SMARTDNS_GROUP_LIMIT, false);
    dbus.ss_basic_smrt_gfw_dns = encode_smartdns_payload(options.smartdnsGroups.gfw, SMARTDNS_GROUP_LIMIT, false);
    if (options.smartdnsGroups.customChn) {
      dbus.ss_basic_smrt_custom_chn = encode_smartdns_payload(options.smartdnsGroups.customChn, SMARTDNS_CUSTOM_LIMIT, true);
    }
    if (options.smartdnsGroups.customGfw) {
      dbus.ss_basic_smrt_custom_gfw = encode_smartdns_payload(options.smartdnsGroups.customGfw, SMARTDNS_CUSTOM_LIMIT, true);
    }
  }

  dbus.ss_basic_enable = enableVal;
  dbus.ss_basic_mode = modeVal;

  if (get_node_storage_schema() === 2) {
    dbus.fss_node_current = node_sel;
    dbus.fss_node_current_identity = get_node_identity(node_sel) || '';
    const failoverNodeId = get_failover_node_id();
    dbus.fss_node_failover_backup = failoverNodeId || '';
    dbus.fss_node_failover_identity = get_node_identity(failoverNodeId) || '';
    delete dbus.ss_failover_s4_3;
  } else {
    dbus.ssconf_basic_node = node_sel;
  }

  if (saveMainPanelNode) {
    if (!collectAccountNodeFieldsIntoDbus(dbus, node_sel, accountPayload)) return false;
    if (get_node_storage_schema() === 2) {
      Object.assign(dbus, build_schema2_upsert_fields(dbus, node_sel, 'manual', true));
      strip_legacy_node_fields(dbus, node_sel);
    }
    const clearFields = build_cfg_err_map_clear_fields(node_sel);
    if (clearFields) Object.assign(dbus, clearFields);
  }

  stop_front_status_runtime();
  statusFrontHasValidPayload = false;
  shellState.status.hasValidPayload = false;
  set_ss_status_waiting('Waiting....');

  const post_dbus = compfilter(get_compare_store(), dbus);
  attach_schema2_postsave_marker(post_dbus);
  const targetNodeName = enableVal === '1' && node_sel && confs[node_sel] ? String(confs[node_sel].name || '') : '';
  const action = enableVal === '1' ? 'start' : 'stop';
  const nextEnabled = enableVal === '1';
  const toggledMaster = Boolean(options.fromMasterSwitch) && shellState.enabled !== nextEnabled;
  if (toggledMaster) {
    shellState.enabled = nextEnabled;
    if (!nextEnabled) {
      shellState.uptime.baseSeconds = -1;
      shellState.uptime.syncedAtMs = 0;
    }
  }

  if (typeof w.fssApplySettings === 'function') {
    const predicted = predictApplyUiMode(action, post_dbus, node_sel);
    const applyOpts = {
      expectedUi: predicted.expectedUi,
      scopeHint: predicted.scopeHint,
    };
    if (options.bypassShuntSave) applyOpts.bypassShuntSave = true;
    if (toggledMaster) applyOpts.logOpenDelayMs = 220;
    w.fssApplySettings(action, post_dbus, targetNodeName, applyOpts);
  }
  return true;
}

export function toggleMasterEnable(nextEnabled) {
  const wantOn = Boolean(nextEnabled);
  if (typeof w.fssApplySettings !== 'function') {
    // Preview / Mock mode without live router backend
    shellState.enabled = wantOn;
    if (wantOn) {
      shellState.uptime.baseSeconds = 0;
      shellState.uptime.syncedAtMs = Date.now();
    } else {
      shellState.uptime.baseSeconds = -1;
      shellState.uptime.syncedAtMs = 0;
    }
    return true;
  }
  if (wantOn && ss_nodes.length === 0) {
    showEmptyNodeDialog();
    return false;
  }
  // If user is on Advanced Shunt / Node Groups and toggling master switch, bypass shunt tab save intercept
  return save({
    bypassShuntSave: true,
    fromMasterSwitch: true,
    overlay: { ss_basic_enable: wantOn ? '1' : '0' },
  });
}

export function restartPlugin() {
  if (!shellState.enabled) return false;
  if (typeof w.fssApplySettings === 'function') {
    stop_front_status_runtime();
    statusFrontHasValidPayload = false;
    shellState.status.hasValidPayload = false;
    set_ss_status_waiting('Waiting....');
    w.fssApplySettings('restart', {});
    return true;
  }
  // Preview / Mock mode feedback
  shellState.uptime.baseSeconds = 0;
  shellState.uptime.syncedAtMs = Date.now();
  fssUi.msg('模拟重启插件完成（运行时长已重置）', { tone: 'success' });
  return true;
}

// ============================================================================
// Realtime Log Modal & Text File Polling (Wired to Vue FssUi)
// ============================================================================

export function get_backend_action_profile(script, flag) {
  const profile = { logMode: 'none', logDelay: 1500 };
  if (flag && (flag == '1' || flag == '2')) return profile;
  if (/^(ss_config\.sh|ss_conf\.sh|ss_rule_update\.sh|ss_node_subscribe\.sh|ss_xray\.sh|ss_reboot_job\.sh|ss_status_reset\.sh|ss_update\.sh)$/.test(String(script || ''))) {
    profile.logMode = 'realtime';
    if (script === 'ss_conf.sh' || script === 'ss_update.sh') profile.logDelay = 1800;
  }
  return profile;
}

export function schedule_realtime_log_start(delayMs) {
  if (realtimeLogStartTimer) clearTimeout(realtimeLogStartTimer);
  realtimeLogStartTimer = setTimeout(() => {
    realtimeLogStartTimer = null;
    get_realtime_log();
  }, delayMs || 1500);
}

export function clear_realtime_log_start() {
  if (realtimeLogStartTimer) { clearTimeout(realtimeLogStartTimer); realtimeLogStartTimer = null; }
}

function map_temp_url_to_view(url) {
  const path = String(url || '').split('?')[0];
  const fixed = {
    '/_temp/ss_log.txt': 'log-plugin',
    '/_temp/ss_subscribe_log.txt': 'log-subscribe',
    '/_temp/webtest.txt': 'test-cache',
    '/_temp/webtest_bakcup.txt': 'test-backup',
    '/_temp/ss_status_front.txt': 'status-cache',
    '/_temp/dns_cdn.txt': 'log-dns 1',
    '/_temp/dns_cdn_apple.txt': 'log-dns 2',
    '/_temp/dns_cdn_google.txt': 'log-dns 3',
    '/_temp/dns_gfwlist.txt': 'log-dns 4',
    '/_temp/dns_cdn_china.txt': 'log-dns 5',
    '/_temp/dns_dig_result.txt': 'log-dns 6',
  };
  if (fixed[path]) return fixed[path];
  const m = /^\/_temp\/ss_import_([a-f0-9]{32})\.log$/.exec(path);
  return m ? `log-import ${m[1]}` : '';
}

function get_text_file_poll_state(key) {
  if (!textFilePollStates[key]) {
    textFilePollStates[key] = {
      timer: null,
      openTimer: null,
      sock: null,
      buf: [],
      wsFallback: false,
      epoch: 0,
      responseLen: -1,
      noChange: 0,
      attempt: 0,
    };
  }
  return textFilePollStates[key];
}

function close_text_file_poll_sock(state) {
  if (!state) return;
  if (state.openTimer) { clearTimeout(state.openTimer); state.openTimer = null; }
  if (state.sock) {
    const s = state.sock;
    state.sock = null;
    s.onopen = s.onmessage = s.onend = s.onerror = s.onclose = null;
    try { s.close(); } catch {}
  }
}

function clear_text_file_poll_state(key) {
  const st = textFilePollStates[key];
  if (st) {
    st.epoch += 1;
    if (st.timer) { clearTimeout(st.timer); st.timer = null; }
    close_text_file_poll_sock(st);
  }
  delete textFilePollStates[key];
}

function note_text_file_poll_progress(state, response) {
  const len = String(response || '').length;
  if (state.responseLen === len) state.noChange++;
  else state.noChange = 0;
  state.responseLen = len;
}

function poll_text_file(opts) {
  const key = opts.key;
  const state = get_text_file_poll_state(key);
  if (opts.reset) {
    state.epoch += 1;
    state.responseLen = -1;
    state.noChange = 0;
    state.attempt = 0;
    state.wsFallback = false;
    state.buf = [];
    if (state.timer) { clearTimeout(state.timer); state.timer = null; }
    close_text_file_poll_sock(state);
  }
  const epoch = state.epoch;
  const view = map_temp_url_to_view(opts.url);

  const scheduleNext = (delay) => {
    if (textFilePollStates[key] !== state || state.epoch !== epoch) return;
    if (state.timer) clearTimeout(state.timer);
    let nextDelay = delay || 0;
    if (isArmHttpdGuardEnabled() && (state.wsFallback || !view || !is_ws_available())) {
      nextDelay = Math.max(600, nextDelay);
    }
    state.timer = setTimeout(() => {
      state.timer = null;
      if (textFilePollStates[key] !== state || state.epoch !== epoch) return;
      poll_text_file(Object.assign({}, opts, { reset: false }));
    }, nextDelay);
  };

  const handleSuccess = (response) => {
    if (textFilePollStates[key] !== state || state.epoch !== epoch) return;
    state.attempt++;
    const res = opts.onSuccess ? opts.onSuccess(response, state) : null;
    if (res && res.done === false) {
      scheduleNext(res.delay || 0);
      return;
    }
    if (!(res && res.keepState)) clear_text_file_poll_state(key);
  };

  const runHttp = () => {
    if (textFilePollStates[key] !== state || state.epoch !== epoch) return;
    if (typeof w.fssAdminFile !== 'function') return;
    w.fssAdminFile({
      url: opts.url,
      type: opts.type || 'GET',
      dataType: opts.dataType || 'text',
      async: true,
      cache: false,
      timeout: opts.timeout,
      success: handleSuccess,
      error(xhr) {
        if (textFilePollStates[key] !== state || state.epoch !== epoch) return;
        state.attempt++;
        const res = opts.onError ? opts.onError(xhr, state) : null;
        if (res && res.done === false) {
          scheduleNext(res.delay || 0);
          return;
        }
        if (!(res && res.keepState)) clear_text_file_poll_state(key);
      },
    });
  };

  const runTransport = () => {
    if (textFilePollStates[key] !== state || state.epoch !== epoch) return;
    if (!state.wsFallback && view && is_ws_available() && typeof w.fssAdminSocket === 'function') {
      if (state.sock && state.sock.readyState === 1) {
        state.buf = [];
        try {
          state.sock.send(view);
          return;
        } catch {
          close_text_file_poll_sock(state);
          state.wsFallback = true;
          runHttp();
          return;
        }
      }
      close_text_file_poll_sock(state);
      let sock;
      let opened = false;
      try {
        sock = w.fssAdminSocket();
      } catch {
        mark_ws_unavailable();
        state.wsFallback = true;
        runHttp();
        return;
      }
      state.sock = sock;
      state.buf = [];
      const fallback = () => {
        if (textFilePollStates[key] !== state || state.epoch !== epoch) return;
        if (!opened) mark_ws_unavailable();
        close_text_file_poll_sock(state);
        state.wsFallback = true;
        runHttp();
      };
      state.openTimer = setTimeout(() => {
        if (!opened) fallback();
      }, 2500);
      sock.onopen = () => {
        if (textFilePollStates[key] !== state || state.epoch !== epoch || state.sock !== sock) return;
        opened = true;
        if (state.openTimer) { clearTimeout(state.openTimer); state.openTimer = null; }
        state.buf = [];
        try { sock.send(view); } catch { fallback(); }
      };
      sock.onmessage = (ev) => {
        if (textFilePollStates[key] !== state || state.epoch !== epoch || state.sock !== sock) return;
        state.buf.push(String(ev.data == null ? '' : ev.data));
      };
      sock.onend = () => {
        if (textFilePollStates[key] !== state || state.epoch !== epoch || state.sock !== sock) return;
        const text = state.buf.join('\n');
        state.buf = [];
        handleSuccess(text);
      };
      sock.onerror = fallback;
      sock.onclose = fallback;
      return;
    }
    runHttp();
  };

  if (ws_probe_pending && !state.wsFallback && view) {
    wait_ws_probe_ready(2000).then(runTransport);
    return;
  }
  runTransport();
}

export function showSSLoadingBar(metaOverride = null) {
  const meta = metaOverride || getActionProgressMeta(db_ss.ss_basic_action);
  let refreshedAfterFinish = false;
  fssUi.openLogModal({
    title: meta.title,
    subtitle: meta.subtitle,
    text: '',
    running: true,
    onFinish() {
      refreshedAfterFinish = true;
      get_dbus_data();
    },
    onClose() {
      clear_text_file_poll_state('realtime_log');
      clear_realtime_log_start();
      if (!refreshedAfterFinish) {
        get_dbus_data();
      } else {
        sync_status_polling_after_dbus_refresh();
      }
    },
    onRestart() {
      if (typeof w.fssApplySettings === 'function') w.fssApplySettings('restart', {});
    },
  });
}

export function hideSSLoadingBar() {
  clear_text_file_poll_state('realtime_log');
  clear_realtime_log_start();
  fssUi.closeLogModal(true);
}

export function dismiss_loading_bar_without_refresh() {
  clear_text_file_poll_state('realtime_log');
  clear_realtime_log_start();
  fssUi.closeLogModal(false);
}

export function count_down_close(seconds = 5) {
  fssUi.startLogCountdown(seconds);
}

function get_route_action_arg(actionCode) {
  const code = String(actionCode || '');
  if (code === '25') return 1;
  if (code === '26') return 12;
  if (code === '11') return 2;
  return null;
}

export function get_realtime_log() {
  poll_text_file({
    key: 'realtime_log',
    reset: true,
    url: '/_temp/ss_log.txt',
    dataType: 'text',
    onSuccess(response, state) {
      const text = String(response || '');
      if (text.indexOf('XU6J03M6') !== -1) {
        const cleanText = text.replace(/XU6J03M6/g, ' ').trim();
        const routeArg = get_route_action_arg(db_ss.ss_basic_action);
        if (routeArg !== null && route_file_log_outcomes[routeArg]) {
          fssUi.setLogText(cleanText);
          if (route_file_log_outcomes[routeArg] === 'ok') {
            fssUi.finishLogModal({ note: '', ok: true });
            fssUi.startLogCountdown(5);
          } else if (route_file_log_outcomes[routeArg] === 'err') {
            fssUi.finishLogModal({ note: route_file_log_errors[routeArg] || '', ok: false });
          }
          w.submit_flag = '0';
          return { done: true };
        }
        fssUi.setLogText(cleanText);
        fssUi.finishLogModal({ note: '', ok: true });
        if (db_ss.ss_basic_action == '8') {
          refresh_rule_counts();
        }
        fssUi.startLogCountdown(5);
        w.submit_flag = '0';
        return { done: true };
      }
      note_text_file_poll_progress(state, text);
      if (state.noChange > 1000) {
        fssUi.finishLogModal({ note: '日志等待超时，请手动关闭并检查运行状态。', ok: false });
        return { done: true };
      }
      fssUi.setLogText(text.replace(/XU6J03M6/g, ' '));
      return { done: false, delay: 120 };
    },
    onError() {
      return { done: false, delay: 500 };
    },
  });
}

export function push_data(script, arg, obj, flag) {
  const $ = jq();
  if (!flag) showSSLoadingBar();
  const id = 1 + Math.floor(Math.random() * 99999999);
  const actionProfile = get_backend_action_profile(script, flag);
  if (script === 'ss_config.sh') attach_schema2_postsave_marker(obj);
  let postData = { id, method: script, params: [arg], fields: obj };
  if (script === 'dummy_script.sh') postData = build_schema2_postsave_request(id, obj) || postData;
  if (actionProfile.logMode === 'realtime') {
    fssUi.setLogText('');
    schedule_realtime_log_start(actionProfile.logDelay);
  }
  function success(response) {
    if (/^(ss_rule_update\.sh|ss_update\.sh|ss_xray\.sh)$/.test(String(script || '')) && response && response.result === 'busy') {
      clear_realtime_log_start();
      if (!flag) dismiss_loading_bar_without_refresh();
      fssUi.msg('已有更新任务正在执行，请稍后重试。', { tone: 'warn' });
      return;
    }
    if (!response || String(response.result) !== String(id)) return;
    if (flag == '1') {
      if (typeof location !== 'undefined') location.reload();
    } else if (flag != '2' && actionProfile.logMode !== 'realtime') {
      get_realtime_log();
    }
  }
  function onFail(msg) {
    clear_realtime_log_start();
    if (!flag) dismiss_loading_bar_without_refresh();
    fssUi.msg(msg || '操作未确认，请检查管理会话、参数和任务状态。', { tone: 'danger' });
    return true;
  }
  if (typeof w.fssAdminControl === 'function') {
    const argStr = String(arg == null ? '' : arg);
    let adminOp = null;
    if (script === 'ss_config.sh') adminOp = [argStr];
    else if (script === 'ss_conf.sh') adminOp = ['conf-action', argStr];
    else if (script === 'ss_update.sh') adminOp = ['plugin-update', argStr];
    else if (script === 'ss_rule_update.sh') adminOp = ['rule-update', argStr];
    else if (script === 'ss_xray.sh') adminOp = ['xray-update', argStr];
    else if (script === 'ss_reboot_job.sh') adminOp = ['reboot-job', argStr];
    if (adminOp) {
      w.fssAdminControl(id, adminOp, obj, success, onFail);
      return;
    }
  }
  $.ajax({ type: 'POST', contentType: 'application/json', cache: false, url: '/_api/', data: JSON.stringify(postData), dataType: 'json', success });
}

// ============================================================================
// Live Status Engine (Foreign IPv4/IPv6 + China)
// ============================================================================

function status_ipv6_enabled() {
  return db_ss.ss_basic_proxy_ipv6 === '1';
}

function update_ss_status_tip(ipv4Line, ipv6Line, ipv6Mode) {
  if (!ipv6Mode) {
    shellState.status.tip = '';
    return;
  }
  const ipv4Ok = ipv4Line && ipv4Line.indexOf('✓') !== -1;
  const ipv6Fail = ipv6Line && ipv6Line.indexOf('✓') === -1 && ipv6Line.indexOf('Waiting') === -1 && ipv6Line.indexOf('等待') === -1;
  shellState.status.tip = ipv4Ok && ipv6Fail ? '你的代理节点可能不支持 IPv6，建议关闭 IPv6 代理。' : '';
}

function set_ss_status_waiting(text) {
  const ipv6Mode = status_ipv6_enabled();
  shellState.status.ipv6Mode = ipv6Mode;
  shellState.status.foreignText = `${ipv6Mode ? '国外IPv4 - ' : '国外连接 - '}${text}`;
  shellState.status.foreignIpv6Text = `国外IPv6 - ${text}`;
  shellState.status.chinaText = `国内连接 - ${text}`;
  shellState.status.tip = '';
}

function clear_front_status_poll_timer() {
  if (statusFrontPollTimer) { clearTimeout(statusFrontPollTimer); statusFrontPollTimer = null; }
}

function clear_back_status_poll_timer() {
  if (statusBackPollTimer) { clearTimeout(statusBackPollTimer); statusBackPollTimer = null; }
}

function clear_front_status_ws_watchdog() {
  if (statusFrontWsWatchdog) { clearTimeout(statusFrontWsWatchdog); statusFrontWsWatchdog = null; }
}

function close_front_status_socket() {
  if (wss) {
    wss.onopen = wss.onmessage = wss.onend = wss.onerror = wss.onclose = null;
    try { wss.close(); } catch {}
    wss = null;
  }
  wss_open = 0;
  status_front_ws_direct = false;
}

export function stop_front_status_runtime() {
  clear_front_status_poll_timer();
  clear_back_status_poll_timer();
  clear_front_status_ws_watchdog();
  statusFrontPending = false;
  statusFrontHttpPending = false;
  statusBackHttpPending = false;
  close_front_status_socket();
}

function get_status_refresh_delay_ms() {
  const time_plus = Math.pow(2, Number(db_ss.ss_basic_interval || 2)) * 1000;
  const time_base = Math.max(1000, time_plus - 1000);
  const delay = Math.floor(Math.random() * time_base) + time_plus;
  if (isArmHttpdGuardEnabled() && !is_ws_available()) return Math.max(6000, delay);
  return delay;
}

function schedule_next_front_status_poll(delayMs) {
  clear_front_status_poll_timer();
  statusFrontPollTimer = setTimeout(() => {
    statusFrontPollTimer = null;
    if (db_ss.ss_basic_enable !== '1') return;
    if (is_ws_available()) get_ss_status_front_websocket();
    else get_ss_status_front_httpd();
  }, delayMs);
}

function finish_front_status_poll() {
  statusFrontPending = false;
  statusFrontHttpPending = false;
  status_front_ws_direct = false;
  clear_front_status_ws_watchdog();
  const nextDelay = statusFrontHasValidPayload ? get_status_refresh_delay_ms() : 1500;
  schedule_next_front_status_poll(nextDelay);
}

function cleanStatusDisplayText(s) {
  return String(s == null ? '' : s)
    .replace(/&nbsp;/gi, ' ')
    .replace(/<[^>]+>/g, '')
    .replace(/\s{2,}/g, ' ')
    .trim();
}

function apply_ss_status(res) {
  const str = res == null ? '' : String(res);
  if (str && str.indexOf('@@') !== -1) {
    const waiting = str.indexOf('等待') !== -1 || str.indexOf('Waiting') !== -1;
    if (waiting) return false;
    const ipv6Mode = status_ipv6_enabled();
    const hasV6 = str.indexOf('国外IPv4') !== -1 && str.indexOf('国外IPv6') !== -1;
    if (ipv6Mode !== hasV6) return false;
    const arr = str.split('@@').map(cleanStatusDisplayText);
    const expect = ipv6Mode ? 3 : 2;
    if (arr.length < expect || !arr[0] || !arr[expect - 1]) {
      if (!statusFrontHasValidPayload) set_ss_status_waiting('Waiting for first refresh...');
    } else {
      shellState.status.ipv6Mode = ipv6Mode;
      shellState.status.foreignText = arr[0];
      if (ipv6Mode) {
        shellState.status.foreignIpv6Text = arr[1];
        shellState.status.chinaText = arr[2];
        update_ss_status_tip(arr[0], arr[1], true);
      } else {
        shellState.status.chinaText = arr[1];
        shellState.status.tip = '';
      }
      statusFrontHasValidPayload = true;
      shellState.status.hasValidPayload = true;
    }
    return true;
  }
  if (!statusFrontHasValidPayload) set_ss_status_waiting('Waiting ...');
  return false;
}

function setup_status_ws(onFail, isBgCache, onReady) {
  let failHandled = false;
  const triggerFail = () => {
    if (failHandled) return;
    failHandled = true;
    onFail();
  };
  const attachHandlers = () => {
    wss.onerror = wss.onclose = () => {
      wss_open = 0;
      if (!isBgCache && statusFrontPending) {
        statusFrontPending = false;
        clear_front_status_ws_watchdog();
        triggerFail();
        return;
      }
      if (isBgCache) triggerFail();
    };
    wss.onend = () => {
      if (isBgCache && wss_open === 1 && db_ss.ss_basic_enable === '1' && db_ss.ss_basic_status_bg === '1') {
        clear_back_status_poll_timer();
        statusBackPollTimer = setTimeout(get_ss_status_back_websocket, 1500);
      }
    };
    wss.onmessage = (event) => {
      if (!isBgCache && status_front_ws_direct && String(event.data || '').indexOf('@@') === -1) {
        status_front_ws_direct = false;
        if (is_ws_available() && wss && wss.readyState === 1) {
          try {
            wss.send('status');
            return;
          } catch {}
        }
        statusFrontPending = false;
        clear_front_status_ws_watchdog();
        get_ss_status_front_httpd();
        return;
      }
      apply_ss_status(event.data);
      if (!isBgCache && statusFrontPending) finish_front_status_poll();
    };
  };
  if (wss && wss.readyState === 1) {
    wss_open = 1;
    attachHandlers();
    if (typeof onReady === 'function') onReady();
    return true;
  }
  if (!is_ws_available() || typeof w.fssAdminSocket !== 'function') {
    onFail();
    return false;
  }
  let opened = false;
  try {
    wss = w.fssAdminSocket();
  } catch {
    mark_ws_unavailable();
    triggerFail();
    return false;
  }
  let timedOut = false;
  const openTimer = setTimeout(() => {
    timedOut = true;
    wss_open = 0;
    if (!opened) mark_ws_unavailable();
    try { wss.close(); } catch {}
    triggerFail();
  }, 2500);
  wss.onopen = () => {
    if (timedOut) { try { wss.close(); } catch {} return; }
    opened = true;
    clearTimeout(openTimer);
    wss_open = 1;
    attachHandlers();
    if (typeof onReady === 'function') onReady();
  };
  wss.onerror = wss.onclose = () => {
    if (timedOut) return;
    clearTimeout(openTimer);
    wss_open = 0;
    if (!opened) mark_ws_unavailable();
    if (!isBgCache && statusFrontPending) {
      statusFrontPending = false;
      clear_front_status_ws_watchdog();
    }
    triggerFail();
  };
  return true;
}

function get_ss_status_front_httpd() {
  if (statusFrontPending || statusFrontHttpPending || db_ss.ss_basic_enable !== '1') return false;
  if (w.submit_flag === '1') { schedule_next_front_status_poll(5000); return false; }
  statusFrontHttpPending = true;
  w.fssAdminRead('status', {
    timeout: Math.max(12000, get_status_refresh_delay_ms() + 4000),
    silentAuth: true,
    success(payload) { apply_ss_status(payload); },
    error() { if (!statusFrontHasValidPayload) set_ss_status_waiting('Waiting ...'); },
    complete() { finish_front_status_poll(); },
  });
}

function get_ss_status_front_websocket() {
  if (statusFrontPending || db_ss.ss_basic_enable !== '1') return false;
  if (w.submit_flag === '1') { schedule_next_front_status_poll(5000); return false; }
  statusFrontPending = true;
  status_front_ws_direct = true;
  clear_front_status_ws_watchdog();
  statusFrontWsWatchdog = setTimeout(() => {
    statusFrontPending = false;
    status_front_ws_direct = false;
    close_front_status_socket();
    if (is_ws_available()) schedule_next_front_status_poll(1000);
    else get_ss_status_front_httpd();
  }, 25000);
  setup_status_ws(get_ss_status_front_httpd, false, () => {
    try {
      wss.send(status_front_ws_direct ? 'status-native' : 'status');
    } catch {
      statusFrontPending = false;
      status_front_ws_direct = false;
      clear_front_status_ws_watchdog();
      close_front_status_socket();
      schedule_next_front_status_poll(1000);
    }
  });
}

function get_ss_status_back_websocket() {
  clear_back_status_poll_timer();
  if (db_ss.ss_basic_enable !== '1' || db_ss.ss_basic_status_bg !== '1') return;
  try {
    if (!wss || wss.readyState !== 1) {
      wss_open = 0;
      get_ss_status_back_httpd();
      return;
    }
    wss.send('status-cache');
  } catch {
    if (wss_open === 1) statusBackPollTimer = setTimeout(get_ss_status_back_websocket, 1500);
  }
}

function get_ss_status_back_httpd() {
  clear_back_status_poll_timer();
  if (statusBackHttpPending) return;
  if (db_ss.ss_basic_enable !== '1') { set_ss_status_waiting('插件未开启'); return; }
  if (db_ss.ss_basic_status_bg !== '1') return;
  statusBackHttpPending = true;
  w.fssAdminRead('status-cache', {
    timeout: 8000,
    silentAuth: true,
    success(res) { apply_ss_status(trimStr(res)); },
    error() { if (!statusFrontHasValidPayload) set_ss_status_waiting('Waiting....'); },
    complete() {
      if (!statusBackHttpPending) return;
      statusBackHttpPending = false;
      if (db_ss.ss_basic_enable === '1' && db_ss.ss_basic_status_bg === '1' && shellState.runtime.state !== 'suspended') {
        statusBackPollTimer = setTimeout(get_ss_status_back_httpd, isArmHttpdGuardEnabled() ? 3000 : 1500);
      }
    },
  });
}

export function get_ss_status(useWs) {
  const wantWs = typeof useWs === 'undefined' ? is_ws_available() : !!useWs;
  if (db_ss.ss_basic_enable !== '1') {
    stop_front_status_runtime();
    statusFrontHasValidPayload = false;
    shellState.status.hasValidPayload = false;
    set_ss_status_waiting('插件未开启');
    return false;
  }
  if (!statusFrontHasValidPayload) set_ss_status_waiting('Waiting..');
  if (db_ss.ss_basic_status_bg === '1') {
    stop_front_status_runtime();
    if (wantWs) setup_status_ws(get_ss_status_back_httpd, true, get_ss_status_back_websocket);
    else get_ss_status_back_httpd();
  } else {
    if (wantWs) get_ss_status_front_websocket();
    else get_ss_status_front_httpd();
  }
  return true;
}

function wait_ws_probe_then_start_status(retry = 0) {
  if (db_ss.ss_basic_enable !== '1') {
    stop_front_status_runtime();
    statusFrontHasValidPayload = false;
    shellState.status.hasValidPayload = false;
    set_ss_status_waiting('插件未开启');
    return;
  }
  if (ws_probe_pending && retry < 20) {
    setTimeout(() => wait_ws_probe_then_start_status(retry + 1), 120);
    return;
  }
  get_ss_status(is_ws_available());
}

function sync_status_polling_after_dbus_refresh() {
  if (db_ss.ss_basic_enable !== '1') {
    stop_front_status_runtime();
    statusFrontHasValidPayload = false;
    shellState.status.hasValidPayload = false;
    statusEngineModeKey = '0';
    set_ss_status_waiting('插件未开启');
    return;
  }
  if (shellState.runtime.state === 'suspended') {
    stop_front_status_runtime();
    statusFrontHasValidPayload = false;
    shellState.status.hasValidPayload = false;
    return;
  }
  if (typeof document !== 'undefined' && document.hidden && db_ss.ss_basic_status_bg !== '1') {
    return;
  }
  const bgOn = db_ss.ss_basic_status_bg === '1';
  const nextKey = `1:${bgOn ? '1' : '0'}:${status_ipv6_enabled() ? '1' : '0'}:${String(db_ss.ss_basic_interval || '2')}`;
  const hasActiveLoop =
    statusFrontPending ||
    statusFrontHttpPending ||
    statusBackHttpPending ||
    Boolean(statusFrontPollTimer) ||
    Boolean(statusBackPollTimer) ||
    (bgOn && wss_open === 1);

  if (!hasActiveLoop || !statusFrontHasValidPayload || statusEngineModeKey !== nextKey) {
    statusEngineModeKey = nextKey;
    stop_front_status_runtime();
    statusFrontHasValidPayload = false;
    shellState.status.hasValidPayload = false;
    if (!ws_probed_once && !is_ws_available() && ws_enable === 1 && !ws_probe_pending) {
      try_ws_connect(true);
    }
    wait_ws_probe_then_start_status(0);
  }
}

// ============================================================================
// Detailed Proc Status (Wired to Vue FssUi Modals)
// ============================================================================

let procStatusReqSeq = 0;

function readDiagJsonView(viewName, timeoutMs = 15000) {
  return new Promise((resolve, reject) => {
    const hasWs = is_ws_available();
    if (w.fssShuntPage && typeof w.fssShuntPage.readJsonView === 'function') {
      w.fssShuntPage.readJsonView(viewName).then(
        (data) => {
          if (data && typeof data === 'object' && data.ok !== false) {
            resolve({ data, transport: is_ws_available() && hasWs ? 'ws' : 'http' });
          } else {
            reject(new Error('接口返回内容为空或格式无效'));
          }
        },
        (err) => reject(err || new Error('读取诊断数据失败'))
      );
      return;
    }
    if (typeof w.fssAdminRead === 'function') {
      w.fssAdminRead(viewName, {
        timeout: timeoutMs,
        silentAuth: true,
        success(text) {
          try {
            const parsed = JSON.parse(String(text || ''));
            resolve({ data: parsed, transport: 'http' });
          } catch {
            reject(new Error('管理接口返回内容无效'));
          }
        },
        error() {
          reject(new Error('读取失败，请确认管理会话有效'));
        },
      });
      return;
    }
    // Standalone Vite preview mock data
    setTimeout(() => {
      if (viewName === 'process-lite') {
        resolve({
          transport: 'mock',
          data: {
            ok: true,
            schemaVersion: 2,
            generatedAt: Math.floor(Date.now() / 1000),
            elapsedMs: 142,
            enabled: shellState.enabled,
            system: {
              model: shellState.pkg.model || 'GS7',
              fwType: 'koolshare 官改固件',
              fwVer: '3.0.0.6_102_58624_koolcenter',
              kernel: '5.4.281',
              arch: 'aarch64',
              routerTime: new Date().toLocaleString('sv-SE').replace('T', ' '),
              uptimeSec: 172845,
              pluginUptimeSec: shellState.enabled ? 3642 : -1,
              loadAvg: '0.18 0.22 0.19',
              pkgName: shellState.pkg.fullName || 'fancyss_mtk_full',
              pkgVersion: shellState.pkg.versionLocal || '3.7.6',
              mem: { totalKb: 2035324, availKb: 1492100, usedKb: 543224, usedPct: 27 },
              jffs: { totalKb: 15188776, availKb: 13285200, usedPct: 8 },
              tmp: { totalKb: 1017660, availKb: 952100, usedPct: 6 },
              conntrack: { count: 1084, max: 300000, usedPct: 0 },
            },
            runtime: {
              mode: String(shellState.mode || '7'),
              modeName: 'Xray 分流模式',
              proxyCore: 'xray-core',
              nodeId: 'grp_preview',
              nodeName: '综合优选',
              nodeType: '虚拟节点 (综合优选)',
              isVirtualNode: true,
              vnode: {
                id: 'grp_preview',
                name: '综合优选',
                strategy: 'least_load',
                strategyName: '综合优选',
                memberCount: 16,
                healthyCount: 16,
                activeExitTag: 'proxy1050',
                activeExitName: '🇭🇰 香港 05',
                activeExitDelayMs: 41,
                lockedTarget: '',
                lockedTargetName: '',
                totalGroups: 1,
              },
              shunt: {
                deviceGroupCount: 1,
                ruleGroupCount: 3,
                totalVNodes: 1,
                xrayApiReady: true,
                xrayCaps: 'fancyss-vnode:v2',
                xrayVersion: '26.11.9',
                xrayBuild: '676eaf6',
                routeOnly: 'false',
              },
              dns: {
                plan: '1',
                planName: 'ChinaDNS-NG',
                modeName: '国内优先',
                hijack: true,
                listenPort: 1053,
                wanDns: ['223.5.5.5', '119.29.29.29'],
                wanDns6: [],
              },
              network: {
                udpTproxy: true,
                ipv6Enabled: Boolean(shellState.proxyIpv6),
                ipv6Deferred: false,
                bridge: 'br0',
                statusMonitor: '前台按需检测 (4s-7s)',
                ruleDate: '2026-12-27',
                ruleUpdate: '已开启 (每天 04:00)',
                subsUpdate: '关闭',
                subsSummary: '2个（启用2 / 关闭0）',
                nodeCount: shellState.nodeCount || 32,
                nodeDist: 'vless：18个；trojan：8个；ss：6个',
                blackDomain: 3,
                blackIp: 0,
                whiteDomain: 2,
                whiteIp: 1,
              },
            },
            firewallSummary: {
              natReady: true,
              mangleReady: true,
              tproxyV4Active: true,
              tproxyV6Active: false,
              dnsHijackPkts: '128',
              tcpProxyPkts: '4820',
              udpProxyPkts: '14920',
              policyRuleV4Ready: true,
              policyRuleV6Ready: false,
              ipsetCount: 6,
            },
            processes: {
              totalRssKb: 38044,
              items: [
                { group: 'core', name: 'Xray', bin: 'xray', role: '透明代理与分流核心', running: true, expected: true, pids: [17649], ports: [3333, 3341, 10085, 23456], rssKb: 33456, uptimeSec: 3642 },
                { group: 'dns', name: 'ChinaDNS-NG', bin: 'chinadns-ng', role: 'DNS 分流引擎', running: true, expected: true, pids: [28170], ports: [1053], rssKb: 4200, uptimeSec: 3640 },
                { group: 'aux', name: 'status-tool', bin: 'status-tool', role: '状态探测 (前台按需)', running: true, expected: true, pids: [18357], ports: [], rssKb: 252, uptimeSec: 3638 },
                { group: 'aux', name: 'websocketd', bin: 'websocketd', role: 'WebSocket 实时通道', running: true, expected: false, pids: [11524], ports: [803], rssKb: 136, uptimeSec: 172800 },
              ],
            },
            binaries: {
              cached: true,
              items: [
                { group: 'core', name: 'xray', version: '26.11.9', note: 'XTLS/Xray-core 代理核心（fancyss 裁剪与双轨定制版）', extra: '676eaf6', caps: 'fancyss-vnode:v2', url: 'https://github.com/hq450/fancyss/tree/3.0/binaries/xray' },
                { group: 'core', name: 'chinadns-ng', version: '2026.12.27', note: 'DNS 分流引擎（fancyss 维护修改版）', extra: '', caps: 'fancyss-mod', url: 'https://github.com/hq450/chinadns-ng' },
                { group: 'core', name: 'smartdns', version: 'Release46', note: 'DNS 优选与分流引擎（fancyss 补丁修改版）', extra: '', caps: 'fancyss-patch', url: 'https://github.com/hq450/fancyss/tree/3.0/binaries/smartdns/patches' },
                { group: 'zig', name: 'node-tool', version: '0.1.78', note: '节点与分流运行产物构建', extra: '', caps: '', url: 'https://github.com/hq450/node-tool' },
                { group: 'zig', name: 'proc-tool', version: '0.1.6', note: '进程、内存与端口属主探测', extra: '', caps: '', url: 'https://github.com/hq450/fancyss/tree/3.0/tool/proc-tool' },
                { group: 'zig', name: 'websocketd', version: '0.1.8', note: 'WebSocket 实时命令通道 (:803)', extra: '', caps: '', url: 'https://github.com/hq450/ws-tool' },
              ],
            },
            checks: [
              { id: 'procs', level: 'ok', title: '代理与核心进程正常', detail: '所有必选进程存活，代理核心已监听 4 个端口', targetTab: 'processes' },
              { id: 'dns', level: 'ok', title: 'DNS 引擎就绪 (ChinaDNS-NG)', detail: '已监听 :1053，DNS 劫持规则命中 128 包', targetTab: 'network' },
              { id: 'fw', level: 'ok', title: '防火墙、ipset 与策略路由就绪', detail: 'TCP 入口 4820 包 / UDP 入口 14920 包 / ipset 6 个', targetTab: 'network' },
              { id: 'vnode', level: 'ok', title: '虚拟节点双轨调度正常', detail: 'Xray 支持 [fancyss-vnode:v2]，健康成员 16/16', targetTab: 'overview' },
              { id: 'resources', level: 'ok', title: '系统资源水位健康', detail: '内存已用 27%（fancyss 占 37MB），/jffs 剩余 12973MB，conntrack 1084/300000', targetTab: 'overview' },
            ],
          },
        });
      } else if (viewName === 'process-net') {
        resolve({
          transport: 'mock',
          data: {
            ok: true,
            schemaVersion: 2,
            generatedAt: Math.floor(Date.now() / 1000),
            elapsedMs: 118,
            ipsets: [
              { name: 'fss_ignlist_a', type: 'hash:net', family: 'inet', entries: 21, memBytes: 1792, references: 3 },
              { name: 'fss_chnroute_a', type: 'hash:net', family: 'inet', entries: 4107, memBytes: 90752, references: 5 },
              { name: 'fss_gfwlist_a', type: 'hash:net', family: 'inet', entries: 48, memBytes: 3072, references: 0 },
            ],
            policyRoutes: {
              ipv4Rules: ['0:\tfrom all lookup local', '10146:\tfrom all fwmark 0x7 lookup 346', '32766:\tfrom all lookup main'],
              ipv6Rules: ['0:\tfrom all lookup local', '32766:\tfrom all lookup main'],
              tables: [{ family: 'ipv4', table: '346', lines: ['local default dev lo scope host'] }],
            },
            iptablesV4: [
              {
                table: 'nat', chain: 'PREROUTING', policy: 'ACCEPT', packets: '2049', activeRules: 2, totalRules: 3,
                lines: [
                  '  128  8628 SHADOWSOCKS_DNS  udp  --  *  *  0.0.0.0/0  0.0.0.0/0  udp dpt:53',
                  '    0     0 SHADOWSOCKS_DNS  tcp  --  *  *  0.0.0.0/0  0.0.0.0/0  tcp dpt:53',
                  ' 4820  240K SHADOWSOCKS      tcp  --  *  *  0.0.0.0/0  0.0.0.0/0  tcp dpt:!53',
                ],
              },
            ],
            iptablesV6: [],
          },
        });
      } else {
        resolve({
          transport: 'mock',
          data: {
            ok: true,
            schemaVersion: 2,
            generatedAt: Math.floor(Date.now() / 1000),
            elapsedMs: 42,
            probes: [
              { id: 'socks', name: '本地 SOCKS5 入口', endpoint: '127.0.0.1:23456', status: 'ok', latencyMs: 4, detail: '监听正常 (PID 17649)' },
              { id: 'xray_api', name: 'Xray gRPC API', endpoint: '127.0.0.1:10085', status: 'ok', latencyMs: 12, detail: 'gRPC 路由查询响应正常' },
              { id: 'dns', name: '本地 DNS 引擎 (ChinaDNS-NG)', endpoint: '127.0.0.1:1053', status: 'ok', latencyMs: 6, detail: '实测解析 www.baidu.com 成功' },
              { id: 'ws', name: 'WebSocket 实时通道', endpoint: ':803', status: 'ok', latencyMs: 2, detail: 'websocketd 监听正常 (PID 11524)' },
              { id: 'status_tool', name: '状态探测守护 (status-tool)', endpoint: '/tmp/status-tool.sock', status: 'ok', latencyMs: 3, detail: '控制套接字就绪' },
            ],
            recentLogs: { pluginErrors: [], xrayErrors: [], vnodeEvents: [] },
          },
        });
      }
    }, 150);
  });
}

export function close_proc_status() {
  procStatusReqSeq += 1;
  if (procStatusWs) {
    procStatusWs.onopen = procStatusWs.onmessage = procStatusWs.onend = procStatusWs.onerror = procStatusWs.onclose = null;
    try { procStatusWs.close(); } catch {}
    procStatusWs = null;
  }
  fssUi.closeProcStatus();
}

export function get_proc_status() {
  const seq = ++procStatusReqSeq;
  fssUi.openProcStatus();
  return readDiagJsonView('process-lite').then(
    ({ data, transport }) => {
      if (seq !== procStatusReqSeq || !uiState.procStatus.open) return data;
      fssUi.setProcStatusLite(data, transport);
      return data;
    },
    (err) => {
      if (seq !== procStatusReqSeq || !uiState.procStatus.open) return null;
      fssUi.setProcStatusError((err && err.message) || '读取运行状态失败，请确认管理会话有效。');
      return null;
    }
  );
}

export function load_proc_status_net(force = false) {
  if (!force && uiState.procStatus.net) return Promise.resolve(uiState.procStatus.net);
  if (uiState.procStatus.netLoading) return Promise.resolve(uiState.procStatus.net);
  const seq = procStatusReqSeq;
  fssUi.setProcStatusNetLoading(true);
  return readDiagJsonView('process-net').then(
    ({ data }) => {
      if (seq !== procStatusReqSeq) return data;
      fssUi.setProcStatusNet(data);
      return data;
    },
    (err) => {
      if (seq !== procStatusReqSeq) return null;
      fssUi.setProcStatusNetError((err && err.message) || '采集防火墙与路由规则失败。');
      return null;
    }
  );
}

export function run_proc_status_probe() {
  if (uiState.procStatus.probeLoading) return Promise.resolve(uiState.procStatus.probe);
  const seq = procStatusReqSeq;
  fssUi.setProcStatusProbeLoading(true);
  return readDiagJsonView('process-probe').then(
    ({ data }) => {
      if (seq !== procStatusReqSeq) return data;
      fssUi.setProcStatusProbe(data);
      return data;
    },
    (err) => {
      if (seq !== procStatusReqSeq) return null;
      fssUi.setProcStatusProbeError((err && err.message) || '本地通道自检失败。');
      return null;
    }
  );
}

export function refresh_proc_status(includeNet = false) {
  const seq = ++procStatusReqSeq;
  uiState.procStatus.loading = true;
  uiState.procStatus.error = '';
  uiState.procStatus.net = null;
  uiState.procStatus.netError = '';
  uiState.procStatus.probe = null;
  uiState.procStatus.probeError = '';
  return readDiagJsonView('process-lite').then(
    ({ data, transport }) => {
      if (seq !== procStatusReqSeq || !uiState.procStatus.open) return data;
      fssUi.setProcStatusLite(data, transport);
      if (includeNet) load_proc_status_net(true);
      return data;
    },
    (err) => {
      if (seq !== procStatusReqSeq || !uiState.procStatus.open) return null;
      fssUi.setProcStatusError((err && err.message) || '刷新运行状态失败。');
      return null;
    }
  );
}

// ============================================================================
// Webtest / Latency Engine (Zero DOM, Zero layer.msg)
// ============================================================================

function is_latency_feature_enabled() {
  const v = db_ss.ss_basic_latency_val;
  if (v === undefined || v === null || v === '') return true;
  return String(v) !== '0';
}

function should_run_node_latency_live() {
  if (typeof document !== 'undefined' && document.hidden) return false;
  return true;
}

function reset_latency_reads() {
  latencyReadEpoch++;
  webtestFileWsCache = {};
  webtestFileWsPending = {};
}

function close_latency_ws(resetState = true) {
  if (wswt) {
    const s = wswt;
    wswt = null;
    s.onopen = s.onmessage = s.onerror = s.onclose = null;
    try { s.close(); } catch {}
  }
  if (resetState !== false) {
    batch_ws_fallback_started = false;
    batch_ws_completed = false;
  }
  if (batch_ws_watchdog_timer) { clearInterval(batch_ws_watchdog_timer); batch_ws_watchdog_timer = null; }
}

function close_single_latency_ws() {
  if (singleLatencySocket) {
    const s = singleLatencySocket;
    singleLatencySocket = null;
    s.onopen = s.onmessage = s.onerror = s.onclose = null;
    try { s.close(); } catch {}
  }
  if (singleLatencyWsOpenTimer) { clearTimeout(singleLatencyWsOpenTimer); singleLatencyWsOpenTimer = null; }
  if (singleLatencyWsWatchdogTimer) { clearInterval(singleLatencyWsWatchdogTimer); singleLatencyWsWatchdogTimer = null; }
}

function reconcile_latency_nodes(previous) {
  const changed = {};
  Object.keys(previous || {}).forEach((id) => {
    if (!confs[id] || JSON.stringify(previous[id]) !== JSON.stringify(confs[id])) changed[id] = true;
  });
  if (!Object.keys(changed).length) return;
  reset_latency_reads();
  Object.keys(confs).forEach((id) => {
    const c = confs[id];
    if (String(c.type) !== '10') return;
    const pair = ChainHelper.resolveChainPair(c);
    if (changed[pair.relayId] || changed[pair.landingId] || changed[c.chain_relay_id] || changed[c.chain_landing_id]) {
      changed[id] = true;
    }
  });
  Object.keys(changed).forEach((id) => {
    delete nodeLatencyStateMap[id];
    invalidLatencyIds[id] = true;
  });
}

function latency_results_incomplete() {
  return ss_nodes.some((id) => {
    const c = confs[id];
    return (
      c &&
      !is_latency_terminal_state(nodeLatencyStateMap[id]) &&
      !is_socks_blocked_from_direct_test(id, c) &&
      !get_chain_broken_badge_info(c) &&
      !get_node_cfg_err_info(id, c) &&
      !node_needs_plugin_enable_for_test(id, c)
    );
  });
}

function write_webtest(ps, opts = {}) {
  if (!is_latency_feature_enabled()) return;
  const forceTransient = !!opts.forceTransient;
  for (let i = 0; i < ps.length; i++) {
    const nuKey = String(ps[i][0] || '');
    let lag = ps[i][1];
    if (!/^[0-9]+$/.test(nuKey)) continue;
    if (!confs[nuKey] || invalidLatencyIds[nuKey]) continue;
    if (typeof lag === 'string') {
      lag = lag.replace(/\.{3,}/, '');
      for (const prefix of ['testing', 'waiting', 'loading', 'booting', 'queued', 'warming']) {
        if (lag.indexOf(prefix) === 0) { lag = prefix; break; }
      }
    }
    const liveBroken = get_chain_broken_badge_info(confs[nuKey]);
    if (liveBroken) {
      nodeLatencyStateMap[nuKey] = liveBroken.state;
      continue;
    }
    if (is_plugin_service_enabled() && String(lag || '').trim().toLowerCase() === 'need_enable') {
      if (String(nodeLatencyStateMap[nuKey] || '').trim().toLowerCase() === 'need_enable') {
        delete nodeLatencyStateMap[nuKey];
      }
      continue;
    }
    if (typeof lag === 'string' && is_latency_transient_state(lag)) {
      const allowSingle = single_test_running && String(single_test_node) === nuKey;
      if (!forceTransient && !allowSingle) {
        const cur = String(nodeLatencyStateMap[nuKey] || '');
        if (cur && !is_latency_transient_state(cur)) continue;
      }
    }
    nodeLatencyStateMap[nuKey] = String(lag);
  }
  syncGlobalsToWindow();
  notify_vue_nodes_sync(false);
}

function read_webtest_file_ws(path, onSuccess, onError) {
  if (path !== '/tmp/upload/webtest.txt' && path !== '/tmp/upload/webtest_bakcup.txt') {
    if (typeof onError === 'function') onError();
    return false;
  }
  const now = Date.now();
  const cached = webtestFileWsCache[path];
  if (cached && now - cached.ts < 2000) {
    if (typeof onSuccess === 'function') onSuccess(cached.data);
    return true;
  }
  if (webtestFileWsPending[path]) {
    webtestFileWsPending[path].push({ success: onSuccess, error: onError });
    return true;
  }
  if (!is_ws_available() || typeof w.fssAdminSocket !== 'function') {
    if (typeof onError === 'function') onError();
    return false;
  }
  const pending = (webtestFileWsPending[path] = [{ success: onSuccess, error: onError }]);
  const flush = (ok, data) => {
    if (webtestFileWsPending[path] !== pending) return;
    delete webtestFileWsPending[path];
    if (ok) webtestFileWsCache[path] = { ts: Date.now(), data };
    pending.forEach((p) => {
      const fn = ok ? p.success : p.error;
      if (typeof fn === 'function') fn(data);
    });
  };
  let ctl;
  try { ctl = w.fssAdminSocket(); } catch { flush(false); return false; }
  let finished = false;
  let opened = false;
  let buffer = '';
  let quietTimer = null;
  const done = (ok) => {
    if (finished) return;
    finished = true;
    clearTimeout(timer);
    if (quietTimer) clearTimeout(quietTimer);
    ctl.onopen = ctl.onmessage = ctl.onend = ctl.onerror = ctl.onclose = null;
    try { ctl.close(); } catch {}
    flush(ok, buffer);
  };
  const timer = setTimeout(() => {
    if (!opened) mark_ws_unavailable();
    done(false);
  }, 2200);
  ctl.onopen = () => {
    opened = true;
    try { ctl.send(path === '/tmp/upload/webtest.txt' ? 'test-cache' : 'test-backup'); } catch { done(false); }
  };
  ctl.onerror = () => {
    if (!opened) mark_ws_unavailable();
    done(false);
  };
  ctl.onmessage = (ev) => {
    const msg = String(ev.data || '');
    buffer += msg;
    if (msg && msg.charAt(msg.length - 1) !== '\n') buffer += '\n';
    if (quietTimer) clearTimeout(quietTimer);
    quietTimer = setTimeout(() => done(true), 350);
  };
  ctl.onend = () => done(true);
  ctl.onclose = () => {
    if (!opened) mark_ws_unavailable();
    done(buffer.length > 0);
  };
  return true;
}

function load_latency_cache(missingOnly = false) {
  if (!should_run_node_latency_live() || !is_latency_feature_enabled()) return false;
  const epoch = latencyReadEpoch;
  function readCache(backup) {
    const name = backup ? 'webtest_bakcup.txt' : 'webtest.txt';
    function consume(res) {
      if (epoch !== latencyReadEpoch || !is_latency_feature_enabled()) return;
      const data = parse_webtest_complete(res || '');
      const activeSingle = single_test_running && single_test_node ? String(single_test_node) : '';
      const pairs = data.list.filter((item) => {
        if (!item || (activeSingle && String(item[0]) === activeSingle)) return false;
        return is_latency_terminal_state(item[1]) && (!(missingOnly || backup) || !is_latency_terminal_state(nodeLatencyStateMap[item[0]]));
      });
      if (pairs.length) write_webtest(pairs);
      if (!backup && latency_results_incomplete()) {
        readCache(true);
        return;
      }
      notify_vue_nodes_sync(false);
    }
    function fallbackHttp() {
      if (epoch !== latencyReadEpoch || typeof w.fssAdminFile !== 'function') return;
      w.fssAdminFile({
        url: `/_temp/${name}`,
        type: 'GET',
        cache: false,
        dataType: 'text',
        success: consume,
        error() { consume(''); },
      });
    }
    read_webtest_file_ws(`/tmp/upload/${name}`, (res) => {
      if (String(res || '').indexOf('cat:') === 0) fallbackHttp();
      else consume(res);
    }, fallbackHttp);
  }
  if (ws_probe_pending) {
    wait_ws_probe_ready(2000).then(() => {
      if (epoch === latencyReadEpoch) readCache(false);
    });
  } else {
    readCache(false);
  }
  return true;
}

function finish_latency_batch() {
  batch_test_running = false;
  batch_stop_pending = false;
  batch_test_group_key = '';
  batch_test_group_label = '';
  reset_latency_reads();
  Object.keys(nodeLatencyStateMap).forEach((id) => {
    if (!confs[id] || !is_latency_terminal_state(nodeLatencyStateMap[id])) {
      delete nodeLatencyStateMap[id];
    }
  });
  get_fss_data(() => notify_vue_nodes_sync(true));
  if (is_latency_feature_enabled() && latency_results_incomplete()) load_latency_cache(true);
}

function get_latency_data(action, pollSeq) {
  const seq = parseInt(pollSeq || batchLatencyPollSeq, 10) || 0;
  if (seq !== batchLatencyPollSeq || !should_run_node_latency_live() || !is_latency_feature_enabled() || close_latency_flag === 1) return false;
  w.fssAdminFile({
    url: '/_temp/webtest.txt',
    type: 'GET',
    cache: false,
    dataType: 'text',
    success(res) {
      if (seq !== batchLatencyPollSeq || !is_latency_feature_enabled()) return;
      const arr = parse_webtest_lines(res);
      write_webtest(arr);
      if (arr.some((it) => it[0] === 'stop')) finish_latency_batch();
      else setTimeout(() => get_latency_data(action, seq), 1000);
    },
    error() {
      if (seq !== batchLatencyPollSeq || !is_latency_feature_enabled()) return;
      setTimeout(() => get_latency_data(action, seq), 1000);
    },
  });
}

function start_latency_ws(action) {
  if (!is_ws_available() || !should_run_node_latency_live() || typeof w.fssAdminSocket !== 'function') return false;
  close_latency_ws();
  batch_ws_fallback_started = false;
  batch_ws_completed = false;
  batch_ws_last_message_at = Date.now();
  const fallback = () => {
    if (batch_ws_fallback_started || batch_ws_completed) return;
    batch_ws_fallback_started = true;
    close_latency_ws(false);
    batchLatencyPollSeq += 1;
    get_latency_data(action, batchLatencyPollSeq);
  };
  wswt = w.fssAdminSocket();
  batch_ws_watchdog_timer = setInterval(() => {
    if (!batch_test_running || batch_ws_completed || batch_ws_fallback_started) return;
    if (Date.now() - batch_ws_last_message_at >= 3000) fallback();
  }, 1500);
  let opened = false;
  const openTimer = setTimeout(() => { if (!opened) fallback(); }, 1200);
  wswt.onopen = () => {
    opened = true;
    batch_ws_last_message_at = Date.now();
    clearTimeout(openTimer);
    try { wswt.send('test-live'); } catch { fallback(); }
  };
  wswt.onend = () => {
    batch_ws_last_message_at = Date.now();
  };
  wswt.onerror = () => { clearTimeout(openTimer); if (!opened) mark_ws_unavailable(); if (batch_test_running) fallback(); };
  wswt.onclose = () => { clearTimeout(openTimer); if (!opened) mark_ws_unavailable(); if (batch_test_running && !batch_ws_completed) fallback(); };
  wswt.onmessage = (ev) => {
    batch_ws_last_message_at = Date.now();
    const payload = String(ev.data || '');
    if (payload === '__FSS_WEBTEST_SNAPSHOT_BEGIN__') {
      webtestSnapshotActive = true;
      webtestSnapshotBuffer = payload;
      return;
    }
    if (webtestSnapshotActive || payload.indexOf('__FSS_WEBTEST_SNAPSHOT_CHUNK__') !== -1 || payload.indexOf('__FSS_WEBTEST_SNAPSHOT_END__') !== -1) {
      if (!webtestSnapshotActive) { webtestSnapshotActive = true; webtestSnapshotBuffer = ''; }
      webtestSnapshotBuffer += payload;
      if (webtestSnapshotBuffer.indexOf('__FSS_WEBTEST_SNAPSHOT_END__') !== -1) {
        const snap = webtestSnapshotBuffer
          .replace(/__FSS_WEBTEST_SNAPSHOT_BEGIN__|__FSS_WEBTEST_SNAPSHOT_CHUNK__|__FSS_WEBTEST_SNAPSHOT_END__/g, '')
          .split('__FSS_NL__')
          .join('\n')
          .replace(/\n+$/, '');
        webtestSnapshotActive = false;
        webtestSnapshotBuffer = '';
        const arr = parse_webtest_lines(snap);
        write_webtest(arr);
        if (arr.some((it) => it[0] === 'stop')) {
          batch_ws_completed = true;
          close_latency_ws(false);
          finish_latency_batch();
        }
      }
      return;
    }
    const arr = parse_webtest_lines(payload);
    if (!arr.length) return;
    write_webtest(arr);
    if (arr.some((it) => it[0] === 'stop')) {
      batch_ws_completed = true;
      close_latency_ws(false);
      finish_latency_batch();
    }
  };
  return true;
}

function get_latency_data_single(node, retry, pollSeq) {
  const seq = parseInt(pollSeq || singleLatencyPollSeq, 10) || 0;
  if (seq !== singleLatencyPollSeq || !is_latency_feature_enabled()) return false;
  if (retry > 150) {
    write_webtest([[String(node), 'timeout']]);
    single_test_running = false;
    single_test_node = null;
    reset_latency_reads();
    notify_vue_nodes_sync(true);
    return;
  }
  if (typeof w.fssAdminRead !== 'function') return false;
  w.fssAdminRead(`test-node ${node}`, {
    timeout: 6000,
    silentAuth: true,
    success(res) {
      if (seq !== singleLatencyPollSeq || !is_latency_feature_enabled()) return;
      const arr = parse_webtest_lines(res);
      let value = null;
      let hasStop = false;
      arr.forEach(([k, v]) => {
        if (k === 'stop') hasStop = true;
        else if (k === String(node)) value = v;
      });
      const retryMs = isArmHttpdGuardEnabled() ? 600 : 250;
      if (!value) { setTimeout(() => get_latency_data_single(node, retry + 1, seq), retryMs); return; }
      write_webtest([[String(node), value]]);
      if (is_latency_transient_state(value) || !hasStop) {
        setTimeout(() => get_latency_data_single(node, retry + 1, seq), retryMs);
        return;
      }
      single_test_running = false;
      single_test_node = null;
      reset_latency_reads();
      get_fss_data(() => notify_vue_nodes_sync(true));
    },
    error() {
      if (seq !== singleLatencyPollSeq || !single_test_running) return;
      setTimeout(() => get_latency_data_single(node, retry + 1, seq), isArmHttpdGuardEnabled() ? 600 : 300);
    },
  });
}

function start_single_latency_ws(node) {
  if (!is_ws_available() || typeof w.fssAdminSocket !== 'function') return false;
  close_single_latency_ws();
  singleLatencyWsFallbackStarted = false;
  singleLatencySocket = w.fssAdminSocket();
  const ref = singleLatencySocket;
  let opened = false;
  let lastFinal = null;
  singleLatencyWsLastMessageAt = Date.now();
  const fallback = () => {
    if (singleLatencyWsFallbackStarted) return;
    singleLatencyWsFallbackStarted = true;
    close_single_latency_ws();
    singleLatencyPollSeq += 1;
    get_latency_data_single(node, 0, singleLatencyPollSeq);
  };
  singleLatencyWsOpenTimer = setTimeout(() => {
    if (singleLatencySocket === ref && !opened && single_test_running && String(single_test_node) === String(node)) fallback();
  }, 1200);
  singleLatencyWsWatchdogTimer = setInterval(() => {
    if (singleLatencySocket !== ref || !single_test_running || singleLatencyWsFallbackStarted) return;
    if (Date.now() - singleLatencyWsLastMessageAt >= 2500) fallback();
  }, 1000);
  singleLatencySocket.onopen = () => {
    if (singleLatencySocket !== ref) return;
    opened = true;
    singleLatencyWsLastMessageAt = Date.now();
    clearTimeout(singleLatencyWsOpenTimer);
    try { singleLatencySocket.send(`test-node ${node}`); } catch { fallback(); }
  };
  singleLatencySocket.onend = () => {
    if (singleLatencySocket !== ref) return;
    singleLatencyWsLastMessageAt = Date.now();
  };
  singleLatencySocket.onerror = singleLatencySocket.onclose = () => {
    if (singleLatencySocket !== ref) return;
    clearTimeout(singleLatencyWsOpenTimer);
    if (!opened) mark_ws_unavailable();
    singleLatencySocket = null;
    if (single_test_running && String(single_test_node) === String(node) && !singleLatencyWsFallbackStarted) fallback();
  };
  singleLatencySocket.onmessage = (ev) => {
    if (singleLatencySocket !== ref) return;
    singleLatencyWsLastMessageAt = Date.now();
    const arr = parse_webtest_lines(ev.data);
    let nodeVal = null;
    let hasStop = false;
    arr.forEach(([k, v]) => {
      if (k === 'stop') hasStop = true;
      else if (k === String(node)) nodeVal = v;
    });
    if (nodeVal !== null) {
      write_webtest([[String(node), nodeVal]]);
      lastFinal = is_latency_transient_state(nodeVal) ? null : nodeVal;
    }
    if (hasStop && lastFinal !== null) {
      single_test_running = false;
      single_test_node = null;
      reset_latency_reads();
      close_single_latency_ws();
      get_fss_data(() => notify_vue_nodes_sync(true));
    }
  };
  return true;
}

let autoLatencyCheckInFlight = false;

function maybe_start_node_latency_auto_refresh() {
  if (!should_run_node_latency_live() || !node_nu || !is_latency_feature_enabled()) return false;
  if (db_ss.ss_basic_lt_cru_opts === '1' || db_ss.ss_basic_lt_web_time === '0') {
    load_latency_cache();
    return true;
  }
  if (batch_test_running || single_test_running || batch_stop_pending || autoLatencyCheckInFlight) {
    return true;
  }
  latency_test(db_ss.ss_basic_latency_val);
  return true;
}

export function latency_test(action) {
  if (action == '0' || !is_latency_feature_enabled()) return;
  if (all_testable_nodes_need_enable()) {
    notify_vue_nodes_sync(false);
    return;
  }
  const $ = jq();
  if (!$) return;
  if (autoLatencyCheckInFlight) return;
  if (action == '2') {
    cancel_schema2_postchange_jobs();
    batch_stop_pending = false;
    batch_ws_fallback_started = false;
    batch_ws_completed = false;
  }
  autoLatencyCheckInFlight = true;
  const id = 1 + Math.floor(Math.random() * 99999999);
  const onSuccess = (resp) => {
    autoLatencyCheckInFlight = false;
    const r = String((resp && resp.result) || '');
    if (action == '2' && (r.indexOf('ok1') === 0 || r.indexOf('ok4') === 0 || r.indexOf('ok5') === 0)) {
      reset_latency_reads();
      if (r.indexOf('ok4') === 0) invalidLatencyIds = {};
      batch_test_running = true;
      batch_stop_pending = false;
      if (r.indexOf('ok5') === 0) fssUi.msg('节点配置缓存正在重建，请稍候。', { tone: 'info' });
      notify_vue_nodes_sync(true);
      if (!start_latency_ws(action)) {
        batchLatencyPollSeq += 1;
        get_latency_data(action, batchLatencyPollSeq);
      }
      return;
    }
    batch_test_running = false;
    batch_stop_pending = false;
    close_latency_ws();
    load_latency_cache();
    notify_vue_nodes_sync(true);
  };
  const onError = () => {
    autoLatencyCheckInFlight = false;
    batch_test_running = false;
    batch_stop_pending = false;
    close_latency_ws();
    notify_vue_nodes_sync(true);
  };
  if (typeof w.fssAdminRequest === 'function') {
    w.fssAdminRequest(id, ['run', 'test-auto'], onSuccess, onError, { timeout: 60000 });
    return;
  }
  $.ajax({
    type: 'POST',
    contentType: 'application/json',
    async: true,
    cache: false,
    url: '/_api/',
    data: JSON.stringify({ id, method: 'ss_admin.sh', params: ['run,test-auto'], fields: {} }),
    dataType: 'json',
    timeout: 60000,
    success: onSuccess,
    error: onError,
  });
}

export function test_latency_now(testFlag) {
  if (testFlag == 2) {
    if (batch_test_running || single_test_running || batch_stop_pending) {
      fssUi.msg('正在进行节点测速，请等待完成或先点击「停止测速」', { tone: 'warn' });
      return;
    }
    if (schema2NodeDeleteInFlight || schema2NodeDeleteQueue.length > 0) {
      fssUi.msg('正在删除节点，请稍候再测速', { tone: 'warn' });
      return;
    }
    if (all_testable_nodes_need_enable()) {
      fssUi.msg('当前节点均依赖机场专属节点 DNS，请先启用插件后再测速', { tone: 'warn', time: 3800 });
      return;
    }
    cancel_schema2_postchange_jobs();
  }
  const id = Math.floor(Math.random() * 100000000);
  w.fssAdminControl(id, [testFlag == 2 ? 'test-start' : 'test-close'], {}, (resp) => {
    if (resp.result === 'busy') { fssUi.msg('后台正在测速，请稍后再试', { tone: 'warn' }); return; }
    if (String(resp.result) !== String(id)) return;
    if (testFlag == 0) {
      close_latency_ws();
      close_single_latency_ws();
      db_ss.ss_basic_latency_val = '0';
      close_latency_flag = 1;
      batch_test_running = false;
      batch_stop_pending = false;
      batch_test_group_key = '';
      batch_test_group_label = '';
      nodeLatencyStateMap = {};
      reset_latency_reads();
      single_test_running = false;
      single_test_node = null;
      db_ss.ss_basic_webtest_ts = '';
      notify_vue_nodes_sync(true);
    } else if (testFlag == 2) {
      close_latency_ws();
      close_latency_flag = 0;
      db_ss.ss_basic_latency_val = '2';
      batch_test_running = true;
      batch_stop_pending = false;
      batch_test_group_key = '';
      batch_test_group_label = '';
      reset_latency_reads();
      invalidLatencyIds = {};
      nodeLatencyStateMap = {};
      let skippedNeedEnable = 0;
      ss_nodes.forEach((nid) => {
        const c = confs[nid];
        if (!c || is_socks_blocked_from_direct_test(nid, c) || get_chain_broken_badge_info(c) || get_node_cfg_err_info(nid, c)) return;
        if (node_needs_plugin_enable_for_test(nid, c)) {
          nodeLatencyStateMap[nid] = 'need_enable';
          skippedNeedEnable++;
        } else {
          nodeLatencyStateMap[nid] = 'waiting';
        }
      });
      if (skippedNeedEnable > 0) {
        fssUi.msg(`已跳过 ${skippedNeedEnable} 个依赖机场专属 DNS 的节点（请先启用插件），正在测试其余节点`, { tone: 'info', time: 3600 });
      }
      notify_vue_nodes_sync(true);
      if (!start_latency_ws(2)) {
        batchLatencyPollSeq += 1;
        get_latency_data(2, batchLatencyPollSeq);
      }
    }
  });
}

export function test_latency_group(sectionKey) {
  if (!sectionKey || !is_latency_feature_enabled()) return false;
  if (batch_test_running || single_test_running || batch_stop_pending) {
    fssUi.msg('正在进行节点测速，请等待完成或先点击「停止测速」', { tone: 'warn' });
    return false;
  }
  if (schema2NodeDeleteInFlight || schema2NodeDeleteQueue.length > 0) {
    fssUi.msg('正在删除节点，请稍候再测速', { tone: 'warn' });
    return false;
  }
  const targetSection = get_node_card_sections().find((s) => s && s.key === sectionKey);
  if (!targetSection || !targetSection.nodes || !targetSection.nodes.length) return false;
  const nodeIds = [];
  const testableIds = [];
  const needEnableIds = [];
  targetSection.nodes.forEach((item) => {
    const c = item && item.conf;
    if (!c || !c.node) return;
    const nid = String(c.node);
    nodeIds.push(nid);
    if (is_socks_blocked_from_direct_test(nid, c) || get_chain_broken_badge_info(c) || get_node_cfg_err_info(nid, c)) return;
    if (node_needs_plugin_enable_for_test(nid, c)) needEnableIds.push(nid);
    else testableIds.push(nid);
  });
  if (!testableIds.length) {
    if (needEnableIds.length > 0) {
      fssUi.msg(`「${targetSection.label}」依赖机场专属节点 DNS，请先启用插件后再测速`, { tone: 'warn', time: 3800 });
    } else {
      fssUi.msg('本组无可测速节点（纯 SOCKS5、失效链式或配置异常节点已跳过）', { tone: 'warn' });
    }
    return false;
  }
  const spec = encode_node_id_spec(nodeIds);
  if (!spec) return false;
  if (nodeIds.length > 20000 || spec.length > 65535) {
    fssUi.msg('本组超出单次测速上限，请拆分后再试。', { tone: 'warn' });
    return false;
  }
  const staged = spec.length > 480;
  cancel_schema2_postchange_jobs();
  close_latency_ws();
  close_latency_flag = 0;
  batch_test_running = true;
  batch_stop_pending = false;
  batch_test_group_key = targetSection.key;
  batch_test_group_label = targetSection.label;
  notify_vue_nodes_sync(true);
  const rollback = (msg) => {
    batch_test_running = false;
    batch_stop_pending = false;
    batch_test_group_key = '';
    batch_test_group_label = '';
    notify_vue_nodes_sync(true);
    if (msg) fssUi.msg(msg, { tone: 'warn' });
    load_latency_cache();
  };
  const id = 100 + Math.floor(Math.random() * 99999900);
  w.fssAdminControl(
    id,
    staged ? ['test-group'] : ['test-group', spec],
    staged ? { ids: spec } : {},
    (resp) => {
      if (resp.result === 'busy') return rollback('后台正在测速，请稍后再试');
      if (String(resp.result) !== String(id)) return rollback('启动分组测速失败，请稍后重试');
      db_ss.ss_basic_latency_val = '2';
      reset_latency_reads();
      testableIds.forEach((nid) => { delete invalidLatencyIds[nid]; });
      const initialPairs = testableIds.map((nid) => [nid, 'waiting']);
      needEnableIds.forEach((nid) => initialPairs.push([nid, 'need_enable']));
      write_webtest(initialPairs, { forceTransient: true });
      if (needEnableIds.length > 0) {
        fssUi.msg(`本组已跳过 ${needEnableIds.length} 个依赖机场专属 DNS 的节点（请先启用插件）`, { tone: 'info', time: 3600 });
      }
      if (!start_latency_ws(2)) {
        batchLatencyPollSeq += 1;
        get_latency_data(2, batchLatencyPollSeq);
      }
    },
    () => rollback('启动分组测速失败，请检查网络或登录状态')
  );
  return false;
}

export function test_latency_single(node) {
  const sid = String(node || '');
  if (!sid || !is_latency_feature_enabled()) return;
  const c = confs[sid];
  if (c && is_socks_blocked_from_direct_test(sid, c)) {
    fssUi.msg('纯 SOCKS5 节点为明文协议，不建议直连测速；请设为链式落地节点后再测速（或在「延迟测试设置 → 国内落地节点」中标记）', { tone: 'warn' });
    return;
  }
  const broken = c ? get_chain_broken_badge_info(c) : null;
  if (broken) { fssUi.msg(broken.tip, { tone: 'warn' }); return; }
  const cfgErr = c ? get_node_cfg_err_info(sid, c) : null;
  if (cfgErr && cfgErr.isStatic) {
    fssUi.msg(`该节点配置异常，不允许测速：${cfgErr.zhReason || cfgErr.tip}`, { tone: 'warn', time: 4000 });
    return;
  }
  if (c && node_needs_plugin_enable_for_test(sid, c)) {
    fssUi.msg('该节点所属机场依赖专属节点 DNS，请先启用插件后再测速', { tone: 'warn', time: 3800 });
    return;
  }
  cancel_schema2_postchange_jobs();
  if (batch_test_running || batch_stop_pending || single_test_running) {
    fssUi.msg('正在进行节点测速，请等待完成或先点击「停止测速」', { tone: 'warn' });
    return;
  }
  if (schema2NodeDeleteInFlight || schema2NodeDeleteQueue.length > 0) {
    fssUi.msg('正在删除节点，请稍候再测速', { tone: 'warn' });
    return;
  }
  single_test_running = true;
  single_test_node = sid;
  write_webtest([[sid, 'waiting']], { forceTransient: true });
  const id = 100 + Math.floor(Math.random() * 99999900);
  w.fssAdminControl(
    id,
    ['test-single', sid],
    {},
    (resp) => {
      if (resp.result === 'busy') {
        fssUi.msg('后台正在进行批量测速，请稍后再试', { tone: 'warn' });
        single_test_running = false;
        single_test_node = null;
        notify_vue_nodes_sync(true);
        return;
      }
      if (String(resp.result) === String(id)) {
        reset_latency_reads();
        delete invalidLatencyIds[sid];
        if (is_ws_available() && start_single_latency_ws(sid)) return;
        singleLatencyPollSeq += 1;
        setTimeout(() => get_latency_data_single(sid, 0, singleLatencyPollSeq), 300);
      } else {
        single_test_running = false;
        single_test_node = null;
        notify_vue_nodes_sync(true);
      }
    },
    () => {
      single_test_running = false;
      single_test_node = null;
      notify_vue_nodes_sync(true);
    }
  );
}

export function stop_latency_batch() {
  if (!batch_test_running || batch_stop_pending) return;
  batch_stop_pending = true;
  notify_vue_nodes_sync(true);
  const id = 100 + Math.floor(Math.random() * 99999900);
  w.fssAdminControl(
    id,
    ['test-stop'],
    {},
    (resp) => { if (String(resp.result) !== String(id)) { batch_stop_pending = false; notify_vue_nodes_sync(true); } },
    () => { batch_stop_pending = false; notify_vue_nodes_sync(true); }
  );
}

export function clear_latency_cache() {
  const id = 100 + Math.floor(Math.random() * 99999900);
  w.fssAdminControl(id, ['test-clear'], {}, (resp) => {
    if (resp.result === 'busy') { fssUi.msg('正在测速，请稍后重试', { tone: 'warn' }); return; }
    if (String(resp.result) !== String(id)) return;
    close_latency_ws();
    close_single_latency_ws();
    batch_test_running = false;
    batch_stop_pending = false;
    batch_test_group_key = '';
    batch_test_group_label = '';
    nodeLatencyStateMap = {};
    reset_latency_reads();
    db_ss.ss_basic_webtest_ts = '';
    syncGlobalsToWindow();
    notify_vue_nodes_sync(true);
    fssUi.msg('延迟测试缓存已清除', { tone: 'success' });
  });
}

export function save_status_settings(payload) {
  return new Promise((resolve) => {
    const p = payload || shellState.statusMonitor;
    const bgVal = p.bg ? '1' : '0';
    const intervalVal = ['1', '2', '3', '4', '5'].includes(String(p.interval || '')) ? String(p.interval) : '2';
    const furlVal = String(p.furl || LATENCY_FOREIGN_URLS[0]).trim() || LATENCY_FOREIGN_URLS[0];
    const curlVal = String(p.curl || LATENCY_CHINA_URLS[0]).trim() || LATENCY_CHINA_URLS[0];
    const dbus_post = {
      ss_basic_status_bg: bgVal,
      ss_basic_interval: intervalVal,
      ss_basic_status_furl: furlVal,
      ss_basic_status_curl: curlVal,
    };
    if (typeof w.fssAdminControl !== 'function') {
      Object.assign(db_ss, dbus_post);
      syncShellFromDb();
      fssUi.closeStatusMonitor();
      fssUi.msg('主节点状态检测设置已更新（预览模拟）', { tone: 'success' });
      resolve({ ok: true });
      return;
    }
    const post_dbus = compfilter(db_ss, dbus_post);
    if (isObjectEmpty(post_dbus)) {
      fssUi.closeStatusMonitor();
      resolve({ ok: true });
      return;
    }
    const id = 1 + Math.floor(Math.random() * 99999999);
    w.fssAdminControl(
      id,
      ['status-settings'],
      post_dbus,
      (resp) => {
        if (String(resp.result) === String(id)) {
          Object.assign(db_ss, post_dbus);
          syncShellFromDb();
          statusEngineModeKey = '';
          stop_front_status_runtime();
          statusFrontHasValidPayload = false;
          shellState.status.hasValidPayload = false;
          sync_status_polling_after_dbus_refresh();
          fssUi.closeStatusMonitor();
          fssUi.msg('主节点状态检测设置已保存', { tone: 'success' });
          refresh_dbss();
          resolve({ ok: true });
        } else {
          resolve({ ok: false, message: '保存未确认' });
        }
      },
      () => {
        resolve({ ok: false, message: '保存请求失败' });
        return true;
      }
    );
  });
}

export function save_latency_sett(payload) {
  return new Promise((resolve) => {
    const p = payload || shellState.latencySettings;
    const dbus_post = {
      ss_basic_furl: String(p.furl || LATENCY_FOREIGN_URLS[0]),
      ss_basic_curl: String(p.curl || LATENCY_CHINA_URLS[0]),
      ss_basic_lt_web_time: String(p.webTime || '30'),
      ss_basic_lt_cru_opts: String(p.cruOpts || '0'),
      ss_basic_lt_cru_time: String(p.cruTime || '15'),
    };
    const post_dbus = compfilter(db_ss, dbus_post);
    if (isObjectEmpty(post_dbus)) {
      fssUi.closeLatencySettings();
      resolve({ ok: true });
      return;
    }
    let post_para = 0;
    if (Object.prototype.hasOwnProperty.call(post_dbus, 'ss_basic_furl')) post_para += 1;
    if (Object.prototype.hasOwnProperty.call(post_dbus, 'ss_basic_curl')) post_para += 2;
    const id = Math.floor(Math.random() * 100000000);
    w.fssAdminControl(
      id,
      ['test-settings', String(post_para)],
      post_dbus,
      (resp) => {
        if (String(resp.result) === String(id)) {
          fssUi.closeLatencySettings();
          fssUi.msg('延迟测试设置已保存', { tone: 'success' });
          refresh_dbss();
          resolve({ ok: true });
        } else {
          resolve({ ok: false, message: '保存未确认' });
        }
      },
      () => {
        resolve({ ok: false, message: '保存请求失败' });
        return true;
      }
    );
  });
}

export function save_cn_nodes(selectedIds, fallbackLocalNodes) {
  return new Promise((resolve) => {
    const locals = get_local_nodes_for_cn_picker();
    const effectiveLocals = locals.length ? locals : (Array.isArray(fallbackLocalNodes) ? fallbackLocalNodes : []);
    const serialized = serializeCnNodeSelection(selectedIds, effectiveLocals);
    const prev = String(db_ss.ss_basic_cn_nodes || shellState.latencySettings.cnNodes || '');
    const cnt = serialized ? serialized.split(',').length : 0;
    if (serialized === prev) {
      shellState.latencySettings.cnNodes = serialized;
      resolve({ ok: true, unchanged: true, value: serialized, count: cnt });
      return;
    }
    if (typeof w.fssAdminControl !== 'function') {
      db_ss.ss_basic_cn_nodes = serialized;
      shellState.latencySettings.cnNodes = serialized;
      notify_vue_nodes_sync(true);
      resolve({ ok: true, value: serialized, count: cnt });
      return;
    }
    const id = Math.floor(Math.random() * 100000000);
    w.fssAdminControl(
      id,
      ['test-settings', '0'],
      { ss_basic_cn_nodes: serialized },
      (resp) => {
        if (String(resp.result) === String(id)) {
          db_ss.ss_basic_cn_nodes = serialized;
          shellState.latencySettings.cnNodes = serialized;
          notify_vue_nodes_sync(true);
          refresh_dbss();
          resolve({ ok: true, value: serialized, count: cnt });
        } else {
          resolve({ ok: false, message: '保存未确认' });
        }
      },
      () => {
        resolve({ ok: false, message: '保存请求失败' });
        return true;
      }
    );
  });
}

// ============================================================================
// Route File Downloads, Plugin Pack, Restore, Reset, Rules, Cron, Update, Remote Notices
// ============================================================================

function pad2(n) { return n < 10 ? `0${n}` : `${n}`; }

function build_route_file_name(baseName, extName) {
  const model = String(shellState.pkg.model || 'ROUTER').replace(/[^A-Za-z0-9_-]+/g, '_').replace(/^_+|_+$/g, '') || 'ROUTER';
  const now = new Date();
  const tag = `${now.getFullYear()}${pad2(now.getMonth() + 1)}${pad2(now.getDate())}-${pad2(now.getHours())}${pad2(now.getMinutes())}`;
  return `${baseName}_${model}_${tag}.${extName}`;
}

function get_route_file_meta(arg) {
  if (arg == 1) {
    return {
      url: '/_root/files/ssconf_backup.sh',
      statusUrl: '/_root/files/fancyss_export_legacy.status',
      fileName: build_route_file_name('Fancyss_conf_backup', 'sh'),
      probeDelay: 600,
      retryDelay: 500,
      maxRetry: 180,
      logDelay: 500,
      label: '旧版配置导出',
    };
  }
  if (arg == 12) {
    return {
      url: '/_root/files/ssconf_backup_v2.json',
      statusUrl: '/_root/files/fancyss_export_json.status',
      fileName: build_route_file_name('Fancyss_conf_backup', 'json'),
      probeDelay: 500,
      retryDelay: 400,
      maxRetry: 200,
      logDelay: 400,
      label: 'JSON 配置导出',
    };
  }
  return null;
}

function format_route_http_error(actionLabel, xhr, textStatus, extra) {
  const status = xhr && typeof xhr.status === 'number' ? xhr.status : 0;
  if (status === 401 || status === 403) return `${actionLabel}被拒绝（HTTP ${status}），请确认登录状态或反向代理是否放行相关路径。`;
  if (status === 404) return `${actionLabel}文件未找到（HTTP 404），请检查 /koolshare/webs/files 映射或反向代理是否放行 /_root/。`;
  if (status >= 500) return `${actionLabel}服务异常（HTTP ${status}），请查看路由器日志后重试。`;
  if (textStatus === 'parsererror') return `${actionLabel}接口返回格式异常（可能登录已过期或被反向代理拦截）。`;
  if (textStatus === 'timeout') return `${actionLabel}请求超时，请检查网络连接后重试。`;
  if (extra) return `${actionLabel}失败（${extra}）。`;
  return `${actionLabel}请求未送达，请检查网络连接或登录状态。`;
}

function format_route_marker_error(code, fallback) {
  const map = {
    tmp_space_low: '打包取消：/tmp 剩余空间不足，请释放内存后重试。',
    mkdir_failed: '创建临时打包目录失败，请检查 /tmp 状态。',
    missing_install_sh: '缺少 /koolshare/scripts/ss_install.sh，无法生成安装包。',
    invalid_pkg_meta: '插件版本元数据异常，已取消打包。',
    symlink_guard: '检测到插件目录包含异常软链，已取消打包。',
    copy_bin_failed: '复制插件二进制文件失败，请查看上方日志。',
    copy_webs_failed: '复制插件 Web 页面失败，请查看上方日志。',
    asset_incomplete: '插件程序资产不完整，已取消打包。',
    manifest_failed: '生成安装包校验清单失败，请查看上方日志。',
    tar_failed: '压缩归档失败，请检查 /tmp 剩余空间后重试。',
    mv_failed: '保存安装包失败，请检查 /tmp 空间后重试。',
    pack_failed: '插件打包失败，请查看上方日志。',
    json_export_failed: 'JSON 配置导出失败，请查看上方日志后重试。',
    legacy_export_failed: '旧版配置导出失败，请查看上方日志后重试。',
  };
  return map[code] || fallback;
}

function is_html_login_redirect(text) {
  const s = String(text || '');
  return /<html[\s>]/i.test(s) || s.indexOf('Main_Login.asp') !== -1;
}

function direct_download_file(url, fileName) {
  const a = document.createElement('a');
  a.href = `${url}${url.indexOf('?') === -1 ? '?' : '&'}_ts=${Date.now()}`;
  a.download = fileName;
  document.body.appendChild(a);
  a.click();
  document.body.removeChild(a);
}

function download_blob_file(url, fileName, cb) {
  runArmHttpdGate((release) => {
    let released = false;
    const releaseOnce = () => { if (!released) { released = true; release(); } };
    const xhr = new XMLHttpRequest();
    xhr.open('GET', `${url}${url.indexOf('?') === -1 ? '?' : '&'}_dl=${Date.now()}`, true);
    xhr.responseType = 'blob';
    xhr.onloadend = releaseOnce;
    xhr.onabort = releaseOnce;
    xhr.ontimeout = releaseOnce;
    xhr.onload = () => {
      releaseOnce();
      if (xhr.status >= 200 && xhr.status < 300 && xhr.response) {
        const objUrl = URL.createObjectURL(xhr.response);
        const a = document.createElement('a');
        a.href = objUrl;
        a.download = fileName;
        document.body.appendChild(a);
        a.click();
        document.body.removeChild(a);
        setTimeout(() => URL.revokeObjectURL(objUrl), 2000);
        if (typeof cb === 'function') cb(true, '');
        return;
      }
      if (xhr.status >= 400) {
        if (typeof cb === 'function') cb(false, format_route_http_error('下载备份文件', xhr));
        return;
      }
      direct_download_file(url, fileName);
      if (typeof cb === 'function') cb(true, '');
    };
    xhr.onerror = () => {
      releaseOnce();
      direct_download_file(url, fileName);
      if (typeof cb === 'function') cb(true, '');
    };
    try {
      xhr.send();
    } catch (err) {
      releaseOnce();
      direct_download_file(url, fileName);
      if (typeof cb === 'function') cb(true, '');
    }
  }, { priority: 'high' });
}

function flush_route_file_callbacks(arg, ok, message = '', taskStarted = true) {
  prepared_route_files[arg] = !!ok;
  const cbs = pending_route_callbacks[arg] || [];
  pending_route_callbacks[arg] = [];
  cbs.forEach((fn) => { if (typeof fn === 'function') fn(!!ok, message || '', taskStarted); });
}

function poll_route_file_ready(arg, meta, retry, lastStatus = 0, authDenyCount = 0) {
  const probeUrl = meta.statusUrl || meta.url;
  const retryDelay = isArmHttpdGuardEnabled() ? Math.max(800, meta.retryDelay || 400) : (meta.retryDelay || 400);
  runArmHttpdGate((release) => {
    let released = false;
    const releaseOnce = () => { if (!released) { released = true; release(); } };
    const xhr = new XMLHttpRequest();
    xhr.open('GET', `${probeUrl}${probeUrl.indexOf('?') === -1 ? '?' : '&'}_probe=${Date.now()}`, true);
    if (!meta.statusUrl) xhr.responseType = 'blob';
    xhr.onloadend = releaseOnce;
    xhr.onabort = releaseOnce;
    xhr.ontimeout = releaseOnce;
    xhr.onload = () => {
      releaseOnce();
      if (xhr.status >= 200 && xhr.status < 300) {
        if (!meta.statusUrl) return flush_route_file_callbacks(arg, true, '');
        const text = trimStr(xhr.responseText);
        if (text.indexOf('OK|') === 0) return flush_route_file_callbacks(arg, true, '');
        if (text.indexOf('ERR|') === 0) {
          const code = trimStr(text.slice(4));
          return flush_route_file_callbacks(arg, false, format_route_marker_error(code, `${meta.label || '导出文件'}失败，请查看上方日志。`));
        }
        if (is_html_login_redirect(text)) {
          return flush_route_file_callbacks(arg, false, '登录会话已失效或被反向代理重定向，请重新登录后重试。');
        }
      }
      const nextStatus = xhr.status || lastStatus;
      if (xhr.status === 401 || xhr.status === 403) {
        if (authDenyCount >= 1) {
          return flush_route_file_callbacks(arg, false, format_route_http_error(`读取${meta.label || '导出'}状态`, xhr));
        }
        setTimeout(() => poll_route_file_ready(arg, meta, retry + 1, nextStatus, authDenyCount + 1), retryDelay);
        return;
      }
      if (retry >= (meta.maxRetry || 60)) {
        const timeoutMsg = nextStatus === 404
          ? `等待${meta.label || '导出文件'}超时（/_root/files/ 返回 404），请检查 /koolshare/webs/files 映射或反向代理是否放行 /_root/。`
          : (nextStatus ? format_route_http_error(meta.label || '导出文件', { status: nextStatus }) : `等待${meta.label || '导出文件'}超时，请查看日志后重试。`);
        return flush_route_file_callbacks(arg, false, timeoutMsg);
      }
      setTimeout(() => poll_route_file_ready(arg, meta, retry + 1, nextStatus, 0), retryDelay);
    };
    xhr.onerror = () => {
      releaseOnce();
      if (retry >= (meta.maxRetry || 60)) {
        return flush_route_file_callbacks(arg, false, `等待${meta.label || '导出文件'}超时，网络连接异常，请重试。`);
      }
      setTimeout(() => poll_route_file_ready(arg, meta, retry + 1, lastStatus, authDenyCount), retryDelay);
    };
    try {
      xhr.send();
    } catch (err) {
      releaseOnce();
      if (retry >= (meta.maxRetry || 60)) {
        return flush_route_file_callbacks(arg, false, `等待${meta.label || '导出文件'}超时，网络连接异常，请重试。`);
      }
      setTimeout(() => poll_route_file_ready(arg, meta, retry + 1, lastStatus, authDenyCount), retryDelay);
    }
  }, { priority: 'high' });
}

function prepare_route_file(arg, cb) {
  const meta = get_route_file_meta(arg);
  if (!meta) { if (typeof cb === 'function') cb(false, '不支持的导出类型。'); return; }
  if (prepared_route_files[arg] === true) { if (typeof cb === 'function') cb(true, ''); return; }
  if (!pending_route_callbacks[arg]) pending_route_callbacks[arg] = [];
  if (typeof cb === 'function') pending_route_callbacks[arg].push(cb);
  if (prepared_route_files[arg] === 'pending') return;
  prepared_route_files[arg] = 'pending';
  const $ = jq();
  if (!$) {
    flush_route_file_callbacks(arg, false, '页面脚本未就绪，请刷新页面后重试。', false);
    return;
  }
  const id = 1 + Math.floor(Math.random() * 99999999);
  const onResp = (resp) => {
    if (resp && String(resp.result) === String(id)) {
      setTimeout(() => poll_route_file_ready(arg, meta, 0, 0, 0), meta.probeDelay || 600);
    } else {
      flush_route_file_callbacks(arg, false, '路由器未确认导出任务（可能登录已过期），请刷新后重试。', false);
    }
  };
  if (typeof w.fssAdminControl === 'function') {
    w.fssAdminControl(id, ['conf-action', String(arg)], null, onResp, (msg) => {
      flush_route_file_callbacks(arg, false, msg || '路由器未确认导出任务（可能登录已过期），请刷新后重试。', false);
      return true;
    }, { timeout: 30000 });
    return;
  }
  $.ajax({
    type: 'POST',
    contentType: 'application/json',
    url: '/_api/',
    async: true,
    cache: false,
    timeout: 30000,
    data: JSON.stringify({ id, method: 'ss_conf.sh', params: [String(arg)], fields: {} }),
    dataType: 'json',
    success: onResp,
    error(xhr, textStatus) {
      flush_route_file_callbacks(arg, false, format_route_http_error('发起导出任务', xhr, textStatus), false);
    },
  });
}

function download_prepared_route_file(arg, cb) {
  const meta = get_route_file_meta(arg);
  if (meta && prepared_route_files[arg] === true) {
    download_blob_file(meta.url, meta.fileName, cb);
    return;
  }
  prepare_route_file(arg, (ok, msg) => {
    if (ok && meta) download_blob_file(meta.url, meta.fileName, cb);
    else if (typeof cb === 'function') cb(false, msg || '');
  });
}

function poll_plugin_pack_ready(retry, cb, lastStatus = 0, authDenyCount = 0) {
  runArmHttpdGate((release) => {
    let released = false;
    const releaseOnce = () => { if (!released) { released = true; release(); } };
    const xhr = new XMLHttpRequest();
    xhr.open('GET', `/_root/files/fancyss_pack_ready.txt?_probe=${Date.now()}`, true);
    xhr.onloadend = releaseOnce;
    xhr.onabort = releaseOnce;
    xhr.ontimeout = releaseOnce;
    xhr.onload = () => {
      releaseOnce();
      if (xhr.status >= 200 && xhr.status < 300) {
        const text = trimStr(xhr.responseText);
        if (text.indexOf('OK|') === 0) {
          const fileName = trimStr(text.slice(3)) || `${shellState.pkg.fullName}_${shellState.pkg.versionLocal}.tar.gz`;
          prepared_route_files[2] = false;
          route_file_log_outcomes[2] = 'ok';
          route_file_log_errors[2] = '';
          direct_download_file(`/_root/files/${fileName}`, fileName);
          fssUi.finishLogModal({ ok: true });
          fssUi.startLogCountdown(5);
          if (typeof cb === 'function') cb(true, '');
          return;
        }
        if (text.indexOf('ERR|') === 0) {
          const code = trimStr(text.slice(4));
          const msg = format_route_marker_error(code, '插件打包失败，请查看上方日志。');
          prepared_route_files[2] = false;
          route_file_log_outcomes[2] = 'err';
          route_file_log_errors[2] = msg;
          fssUi.finishLogModal({ note: msg, ok: false });
          if (typeof cb === 'function') cb(false, msg);
          return;
        }
        if (is_html_login_redirect(text)) {
          const msg = '登录会话已失效或被反向代理重定向，请重新登录后重试。';
          prepared_route_files[2] = false;
          route_file_log_outcomes[2] = 'err';
          route_file_log_errors[2] = msg;
          fssUi.finishLogModal({ note: msg, ok: false });
          if (typeof cb === 'function') cb(false, msg);
          return;
        }
      }
      const nextStatus = xhr.status || lastStatus;
      if (xhr.status === 401 || xhr.status === 403) {
        if (authDenyCount >= 1) {
          const msg = format_route_http_error('读取打包状态', xhr);
          prepared_route_files[2] = false;
          route_file_log_outcomes[2] = 'err';
          route_file_log_errors[2] = msg;
          fssUi.finishLogModal({ note: msg, ok: false });
          if (typeof cb === 'function') cb(false, msg);
          return;
        }
        setTimeout(() => poll_plugin_pack_ready(retry + 1, cb, nextStatus, authDenyCount + 1), 800);
        return;
      }
      if (retry >= 240) {
        const msg = nextStatus === 404
          ? '等待插件打包超时（/_root/files/ 返回 404），请检查 /koolshare/webs/files 映射或反向代理是否放行 /_root/。'
          : (nextStatus ? format_route_http_error('插件打包', { status: nextStatus }) : '等待插件打包超时，请检查日志后重试。');
        prepared_route_files[2] = false;
        route_file_log_outcomes[2] = 'err';
        route_file_log_errors[2] = msg;
        fssUi.finishLogModal({ note: msg, ok: false });
        if (typeof cb === 'function') cb(false, msg);
        return;
      }
      setTimeout(() => poll_plugin_pack_ready(retry + 1, cb, nextStatus, 0), 800);
    };
    xhr.onerror = () => {
      releaseOnce();
      if (retry >= 240) {
        const msg = '等待插件打包超时，网络连接异常，请重试。';
        prepared_route_files[2] = false;
        route_file_log_outcomes[2] = 'err';
        route_file_log_errors[2] = msg;
        fssUi.finishLogModal({ note: msg, ok: false });
        if (typeof cb === 'function') cb(false, msg);
        return;
      }
      setTimeout(() => poll_plugin_pack_ready(retry + 1, cb, lastStatus, authDenyCount), 800);
    };
    try {
      xhr.send();
    } catch (err) {
      releaseOnce();
      if (retry >= 240) {
        const msg = '等待插件打包超时，网络连接异常，请重试。';
        prepared_route_files[2] = false;
        route_file_log_outcomes[2] = 'err';
        route_file_log_errors[2] = msg;
        fssUi.finishLogModal({ note: msg, ok: false });
        if (typeof cb === 'function') cb(false, msg);
        return;
      }
      setTimeout(() => poll_plugin_pack_ready(retry + 1, cb, lastStatus, authDenyCount), 800);
    }
  }, { priority: 'high' });
}

export function download_route_file(arg, cb) {
  const routeMeta = get_route_file_meta(arg);
  if (routeMeta) {
    const showRouteLog = arg == 1 || arg == 12;
    if (prepared_route_files[arg] === 'pending') {
      if (showRouteLog) fssUi.appendLogText('\n已有导出任务正在进行，请等待当前导出完成。');
      if (typeof cb === 'function') cb(false, '已有导出任务正在进行，请等待完成。');
      return;
    }
    if (showRouteLog) {
      prepared_route_files[arg] = false;
      route_file_log_outcomes[arg] = 'pending';
      route_file_log_errors[arg] = '';
      db_ss.ss_basic_action = arg == 1 ? '25' : '26';
      showSSLoadingBar();
      schedule_realtime_log_start(routeMeta.logDelay || 500);
    }
    prepare_route_file(arg, (ok, msg, taskStarted) => {
      if (ok) {
        download_blob_file(routeMeta.url, routeMeta.fileName, (done, dlMsg) => {
          prepared_route_files[arg] = false;
          if (showRouteLog) {
            if (done === false) {
              const errMsg = dlMsg || '备份文件下载失败，请重试。';
              route_file_log_outcomes[arg] = 'err';
              route_file_log_errors[arg] = errMsg;
              fssUi.finishLogModal({ note: errMsg, ok: false });
            } else {
              route_file_log_outcomes[arg] = 'ok';
              route_file_log_errors[arg] = '';
              fssUi.finishLogModal({ ok: true });
              fssUi.startLogCountdown(5);
            }
          }
          if (typeof cb === 'function') cb(done, dlMsg || '');
        });
      } else {
        const errMsg = msg || '导出文件准备失败，请查看日志后重试。';
        prepared_route_files[arg] = false;
        if (showRouteLog) {
          route_file_log_outcomes[arg] = 'err';
          route_file_log_errors[arg] = errMsg;
          if (taskStarted === false) {
            clear_realtime_log_start();
            clear_text_file_poll_state('realtime_log');
          }
          fssUi.finishLogModal({ note: errMsg, ok: false });
        }
        if (typeof cb === 'function') cb(false, errMsg);
      }
    });
    return;
  }

  let dbusTmp = {};
  if (arg == 2) {
    if (prepared_route_files[2] === 'pending') {
      fssUi.appendLogText('\n已有插件打包任务正在进行，请等待当前打包完成。');
      if (typeof cb === 'function') cb(false, '已有插件打包任务正在进行，请等待完成。');
      return;
    }
    prepared_route_files[2] = 'pending';
    route_file_log_outcomes[2] = 'pending';
    route_file_log_errors[2] = '';
    db_ss.ss_basic_action = '11';
    showSSLoadingBar();
    schedule_realtime_log_start(600);
  }
  if (arg == 10) dbusTmp = dns_log;
  const $ = jq();
  if (!$) {
    const msg = '页面脚本未就绪，请刷新页面后重试。';
    if (arg == 2) {
      prepared_route_files[2] = false;
      route_file_log_outcomes[2] = 'err';
      route_file_log_errors[2] = msg;
      clear_realtime_log_start();
      fssUi.finishLogModal({ note: msg, ok: false });
    }
    if (typeof cb === 'function') cb(false, msg);
    return;
  }
  const id = 1 + Math.floor(Math.random() * 99999999);
  const onFail = (msg) => {
    const errMsg = msg || (arg == 2 ? '路由器未确认插件打包请求（可能登录已过期），请刷新后重试。' : '路由器未确认下载请求，请刷新后重试。');
    if (arg == 2) {
      prepared_route_files[2] = false;
      route_file_log_outcomes[2] = 'err';
      route_file_log_errors[2] = errMsg;
      clear_realtime_log_start();
      clear_text_file_poll_state('realtime_log');
      fssUi.finishLogModal({ note: errMsg, ok: false });
    }
    if (typeof cb === 'function') cb(false, errMsg);
    return true;
  };
  const onResp = (resp) => {
    if (resp && String(resp.result) === String(id)) {
      if (arg == 2) {
        setTimeout(() => poll_plugin_pack_ready(0, cb, 0, 0), 800);
      } else if (arg == 10) {
        const fname = `${dns_log.ss_basic_logname || 'dns_cdn'}.txt`;
        direct_download_file(`/_root/files/${fname}`, fname);
        if (typeof cb === 'function') cb(true, '');
      } else if (arg == 11) {
        direct_download_file('/_root/files/dns_dig_result.txt', 'dns_dig_result.txt');
        if (typeof cb === 'function') cb(true, '');
      }
    } else {
      onFail('');
    }
  };
  if (typeof w.fssAdminControl === 'function') {
    const postFields = arg == 10 ? { ss_basic_logname: String(dns_log.ss_basic_logname || 'dns_cdn') } : null;
    w.fssAdminControl(id, ['conf-action', String(arg)], postFields, onResp, onFail, { timeout: 30000 });
    return;
  }
  $.ajax({
    type: 'POST',
    contentType: 'application/json',
    url: '/_api/',
    async: true,
    cache: false,
    timeout: 30000,
    data: JSON.stringify({ id, method: 'ss_conf.sh', params: [String(arg)], fields: dbusTmp }),
    dataType: 'json',
    success: onResp,
    error(xhr, textStatus) {
      onFail(format_route_http_error(arg == 2 ? '发起插件打包任务' : '发起下载任务', xhr, textStatus));
    },
  });
}

function refresh_rule_counts(doneCallback) {
  const onData = (rules) => {
    if (!rules || typeof rules !== 'object') return;
    RULE_SUMMARY_CACHE = rules;
    notify_vue_nodes_sync(false);
    if (typeof doneCallback === 'function') doneCallback(rules);
  };
  if (w.fssShuntPage && typeof w.fssShuntPage.readJsonView === 'function') {
    w.fssShuntPage.readJsonView('rule-summary').then(onData, () => {});
    return;
  }
  if (typeof w.fssAdminRead === 'function') {
    w.fssAdminRead('rule-summary', {
      success(text) { try { onData(JSON.parse(text)); } catch {} },
    });
  }
}

function applyUpdateCheckResult(res) {
  if (!res || typeof res !== 'object') return;
  shellState.updateCheck.data = res;
  shellState.updateCheck.checked = true;
  shellState.updateCheck.ok = Boolean(res.ok);
  shellState.updateCheck.error = res.ok ? '' : String(res.error || '检查更新失败');
  if (res.local?.version) {
    shellState.pkg.versionLocal = String(res.local.version);
  }
  const ch = shellState.updateSettings.channel === 'all' ? 'all' : 'stable';
  const stable = res.stable && typeof res.stable === 'object' ? res.stable : null;
  const pre = res.prerelease && typeof res.prerelease === 'object' ? res.prerelease : null;
  const localVer = shellState.pkg.versionLocal || db_ss.ss_basic_version_local || '0.0.0';
  const stableNewer = Boolean(stable && stable.version && versionCompare(stable.version, localVer));
  const preNewer = Boolean(pre && pre.version && versionCompare(pre.version, localVer));
  const preGtStable = Boolean(pre && pre.version && (!stable?.version || versionCompare(pre.version, stable.version)));
  if (ch === 'all' && preNewer && preGtStable) {
    shellState.pkg.versionRemote = pre.version;
    shellState.pkg.versionRemotePrerelease = true;
    shellState.pkg.hasUpdate = true;
  } else if (stableNewer) {
    shellState.pkg.versionRemote = stable.version;
    shellState.pkg.versionRemotePrerelease = false;
    shellState.pkg.hasUpdate = true;
  } else {
    shellState.pkg.versionRemote = stable?.version || pre?.version || '';
    shellState.pkg.versionRemotePrerelease = false;
    shellState.pkg.hasUpdate = false;
  }
}

export function check_plugin_update(force = false) {
  shellState.updateCheck.loading = true;
  shellState.updateCheck.error = '';
  const viewName = force ? 'update-check-refresh' : 'update-check';
  return new Promise((resolve) => {
    const finish = (res) => {
      shellState.updateCheck.loading = false;
      if (res && typeof res === 'object') {
        applyUpdateCheckResult(res);
        resolve(res);
      } else {
        const fallback = {
          ok: false,
          error: '检查更新请求失败，请检查网络连接或重试。',
          local: {
            version: shellState.pkg.versionLocal || db_ss.ss_basic_version_local || '0.0.0',
            arch: shellState.pkg.arch || 'unknown',
            edition: shellState.pkg.type || 'full',
            jffs_avail_kb: 0,
            socks_ready: shellState.enabled,
          },
          settings: {
            channel: shellState.updateSettings.channel,
            proxy: shellState.updateSettings.proxy,
            mirror: shellState.updateSettings.mirror,
            custom_mirror: shellState.updateSettings.customMirror,
          },
          source: { mirror: '', via: '', cached: false },
          has_update: false,
          recommended: null,
          stable: null,
          prerelease: null,
        };
        applyUpdateCheckResult(fallback);
        resolve(fallback);
      }
    };
    if (w.fssShuntPage && typeof w.fssShuntPage.readJsonView === 'function') {
      w.fssShuntPage.readJsonView(viewName).then(finish, () => finish(null));
      return;
    }
    if (typeof w.fssAdminRead === 'function') {
      w.fssAdminRead(viewName, {
        success(text) {
          try { finish(JSON.parse(text)); } catch { finish(null); }
        },
        error() { finish(null); },
      });
      return;
    }
    // Preview / standalone mock fallback
    const localVer = shellState.pkg.versionLocal || db_ss.ss_basic_version_local || '3.7.6';
    setTimeout(() => {
      finish({
        ok: true,
        error: '',
        local: {
          version: localVer,
          arch: shellState.pkg.arch || 'hnd_v8',
          edition: shellState.pkg.type || 'full',
          jffs_avail_kb: 24576,
          socks_ready: shellState.enabled,
        },
        settings: {
          channel: shellState.updateSettings.channel,
          proxy: shellState.updateSettings.proxy,
          mirror: shellState.updateSettings.mirror,
          custom_mirror: shellState.updateSettings.customMirror,
        },
        source: { mirror: 'ghfast', via: 'direct', cached: !force },
        has_update: shellState.updateSettings.channel === 'all',
        recommended: shellState.updateSettings.channel === 'all'
          ? { version: '3.7.1', tag: '3.7.1', prerelease: true, channel: 'prerelease' }
          : null,
        stable: {
          version: '3.6.11',
          tag: '3.6.11',
          prerelease: false,
          published_at: '2026-12-18T04:46:40Z',
          notes: ['稳定版基线发布'],
          file: `fancyss_${shellState.pkg.arch || 'hnd_v8'}_${shellState.pkg.type || 'full'}.tar.gz`,
          size: 15702932,
          sha256: 'fa2015263e642a682bd6d4208799eaddc32a24e2c94dab0aae55789f319d0fae',
          has_pkg: true,
          cmp: -1,
          is_newer: false,
        },
        prerelease: {
          version: '3.7.1',
          tag: '3.7.1',
          prerelease: true,
          published_at: '2026-12-27T08:00:00Z',
          notes: ['迁移插件在线更新源至 GitHub Releases，支持多加速源与代理设置', '新增 Pre-release 测试版更新通道与独立检测弹窗'],
          file: `fancyss_${shellState.pkg.arch || 'hnd_v8'}_${shellState.pkg.type || 'full'}.tar.gz`,
          size: 15810560,
          sha256: '0000000000000000000000000000000000000000000000000000000000000000',
          has_pkg: true,
          cmp: 1,
          is_newer: true,
          newer_than_stable: true,
        },
      });
    }, 260);
  });
}

export function save_update_settings(partial = {}) {
  return new Promise((resolve) => {
    const nextChannel = partial.channel !== undefined
      ? (partial.channel === 'all' ? 'all' : 'stable')
      : shellState.updateSettings.channel;
    const nextProxy = partial.proxy !== undefined
      ? Boolean(partial.proxy)
      : shellState.updateSettings.proxy;
    const nextMirror = partial.mirror !== undefined
      ? (['auto', 'github', 'ghfast', 'ghproxy', 'custom'].includes(String(partial.mirror)) ? String(partial.mirror) : 'auto')
      : shellState.updateSettings.mirror;
    const nextCustom = partial.customMirror !== undefined
      ? String(partial.customMirror || '').trim().replace(/\/+$/, '')
      : shellState.updateSettings.customMirror;

    if (nextMirror === 'custom' && !nextCustom) {
      resolve({ ok: false, message: '请填写有效的自定义加速前缀（以 https:// 开头）' });
      return;
    }
    if (nextCustom && !/^https:\/\/[A-Za-z0-9._~:/?#@!%+,=-]+(\{url\}[A-Za-z0-9._~:/?#@!%+,=-]*)?$/.test(nextCustom)) {
      resolve({ ok: false, message: '自定义加速前缀必须为合法的 https:// 地址（可选包含 {url} 占位符）' });
      return;
    }

    const dbus_post = {
      ss_basic_update_channel: nextChannel,
      ss_basic_update_proxy: nextProxy ? '1' : '0',
      ss_basic_update_mirror: nextMirror,
      ss_basic_update_custom_mirror: nextCustom,
    };

    const applyLocal = () => {
      Object.assign(db_ss, dbus_post);
      syncShellFromDb();
      if (shellState.updateCheck.data) {
        applyUpdateCheckResult(shellState.updateCheck.data);
      }
    };

    if (typeof w.fssAdminControl !== 'function') {
      applyLocal();
      resolve({ ok: true });
      return;
    }

    const post_dbus = compfilter(db_ss, dbus_post);
    if (isObjectEmpty(post_dbus)) {
      applyLocal();
      resolve({ ok: true });
      return;
    }

    const id = 1 + Math.floor(Math.random() * 99999999);
    w.fssAdminControl(
      id,
      ['update-settings'],
      post_dbus,
      (resp) => {
        if (String(resp.result) === String(id)) {
          applyLocal();
          refresh_dbss();
          resolve({ ok: true });
        } else {
          resolve({ ok: false, message: '更新设置保存未确认' });
        }
      },
      () => {
        resolve({ ok: false, message: '保存更新设置请求失败' });
        return true;
      }
    );
  });
}

export function update_ss(channel = 'auto') {
  db_ss.ss_basic_action = '7';
  const verb = channel === 'stable'
    ? 'update-stable'
    : (channel === 'prerelease' ? 'update-prerelease' : 'update');
  push_data('ss_update.sh', verb, {});
}

export function version_show() {
  if (!db_ss.ss_basic_version_local) db_ss.ss_basic_version_local = '0.0.0';
  shellState.pkg.versionLocal = db_ss.ss_basic_version_local;
  check_plugin_update(false);
}

export function message_show() {
  const $ = jq();
  if (db_ss.ss_close_mesg == '0') {
    shellState.notices.enabled = false;
    return;
  }
  shellState.notices.enabled = true;
  if (!$) return;
  $.ajax({
    url: `https://gist.githubusercontent.com/hq450/001dd0617a64e11a9492dcf9205a0e03/raw/fancyss_msg.json?_=${Date.now()}`,
    type: 'GET',
    dataType: 'json',
    cache: false,
    timeout: 6000,
    success(res) {
      if (!res || typeof res !== 'object') return;
      if (res.ads_url_1) {
        shellState.notices.adsUrl1 = String(res.ads_url_1).trim();
      }
      if (res.ads_des_1) {
        shellState.notices.adsDes1 = String(res.ads_des_1).trim();
      }

      const rand1 = Math.floor(Math.random() * 100);
      const fixed = [];
      if (res.msg_1 && res.switch_1 && rand1 < Number(res.switch_1) && versionCompare(res.version || '', db_ss.ss_basic_version_local || '')) {
        fixed.push({ id: 'msg_1', html: String(res.msg_1) });
      }
      if (res.msg_2 && res.switch_2 && rand1 < Number(res.switch_2)) {
        fixed.push({ id: 'msg_2', html: String(res.msg_2) });
      }
      shellState.notices.fixedItems = fixed;

      const rand2 = Math.floor(Math.random() * 100);
      const scroll = [];
      for (let i = 3; i < 10; i++) {
        if (res[`msg_${i}`] && res[`switch_${i}`] && rand2 < Number(res[`switch_${i}`])) {
          scroll.push({ id: `msg_${i}`, html: String(res[`msg_${i}`]) });
        }
      }
      shellState.notices.scrollItems = scroll;
      shellState.notices.scrollLines = Number(res.scroll_line) || 1;
      shellState.notices.scrollMs = Number(res.ads_time) || 5000;
    },
    error() {},
  });
}

// ============================================================================
// Node Deletion Queue (Schema 2)
// ============================================================================

function schedule_schema2_node_cache_prune(nodeId) {
  if (!nodeId) return;
  const id = 1 + Math.floor(Math.random() * 99999999);
  if (typeof w.fssAdminRequest === 'function') {
    w.fssAdminRequest(id, ['run', 'node-cache-prune', String(nodeId)], () => {}, () => {});
    return;
  }
  const $ = jq();
  if (!$) return;
  $.ajax({
    type: 'POST',
    contentType: 'application/json',
    cache: false,
    url: '/_api/',
    data: JSON.stringify({ id, method: 'ss_admin.sh', params: [`run,node-cache-prune,${nodeId}`], fields: {} }),
    dataType: 'json',
  });
}

let schema2DeleteTouchedCurrent = false;

function schedule_schema2_node_delete_refresh(delayMs = 200) {
  if (schema2NodeDeleteRefreshTimer) clearTimeout(schema2NodeDeleteRefreshTimer);
  schema2NodeDeleteRefreshTimer = setTimeout(() => {
    schema2NodeDeleteRefreshTimer = 0;
    const needFull = schema2DeleteTouchedCurrent;
    schema2DeleteTouchedCurrent = false;
    const afterRefresh = () => {
      schedule_schema2_node_direct_refresh();
      schedule_schema2_webtest_warm();
      if (w.fssShuntPage && typeof w.fssShuntPage.invalidate === 'function') {
        w.fssShuntPage.invalidate({ delayMs: 80 });
      }
    };
    if (needFull) refresh_dbss(afterRefresh);
    else refresh_table(afterRefresh);
  }, delayMs);
}

function process_schema2_node_delete_queue() {
  if (schema2NodeDeleteInFlight || !schema2NodeDeleteQueue.length) return;
  const nodeId = schema2NodeDeleteQueue.shift();
  const identity = get_node_identity(nodeId);
  if (!identity || !w.fssShuntPage || typeof w.fssShuntPage.remove !== 'function') {
    delete schema2NodeDeletePendingMap[nodeId];
    notify_vue_nodes_sync(true);
    process_schema2_node_delete_queue();
    return;
  }
  schema2NodeDeleteInFlight = true;
  notify_vue_nodes_sync(true);
  w.fssShuntPage.remove('node', nodeId, identity, () => {
    schema2NodeDeleteInFlight = false;
    delete schema2NodeDeletePendingMap[nodeId];
    const wasCurrent =
      String(db_fss.fss_node_current || '') === String(nodeId) ||
      String(db_ss.ssconf_basic_node || '') === String(nodeId) ||
      String(shellState.selectedNodeId || '') === String(nodeId);
    delete confs[nodeId];
    delete fss_nodes_raw[nodeId];
    delete nodeLatencyStateMap[nodeId];
    ss_nodes = ss_nodes.filter((x) => String(x) !== String(nodeId));
    node_nu = ss_nodes.length;
    if (wasCurrent) {
      schema2DeleteTouchedCurrent = true;
      db_fss.fss_node_current = '';
      db_fss.fss_node_current_identity = '';
      delete db_ss.ssconf_basic_node;
      shellState.selectedNodeId = '';
      shellState.runningNodeId = '';
    }
    syncShellFromDb();
    syncGlobalsToWindow();
    notify_vue_nodes_sync(true);
    schedule_schema2_node_cache_prune(nodeId);
    if (schema2NodeDeleteQueue.length) process_schema2_node_delete_queue();
    else schedule_schema2_node_delete_refresh(120);
  }, () => {
    schema2NodeDeleteInFlight = false;
    delete schema2NodeDeletePendingMap[nodeId];
    notify_vue_nodes_sync(true);
    if (schema2NodeDeleteQueue.length) process_schema2_node_delete_queue();
  });
}

function enqueue_schema2_node_delete(nodeId) {
  const sid = String(nodeId || '');
  if (!sid || schema2NodeDeletePendingMap[sid]) return false;
  if (batch_test_running || single_test_running || batch_stop_pending) {
    fssUi.msg('正在测速中，请先停止测速后再删除节点', { tone: 'warn' });
    return false;
  }
  schema2NodeDeletePendingMap[sid] = true;
  schema2NodeDeleteQueue.push(sid);
  notify_vue_nodes_sync(true);
  process_schema2_node_delete_queue();
  return true;
}

// ============================================================================
// Tab Switching
// ============================================================================

export function switchTab(tabIdx) {
  const idx = Number(tabIdx);
  if (shellState.ready && Number(shellState.nodeCount || 0) === 0 && !EMPTY_NODE_ALLOWED_TABS.has(idx)) {
    return false;
  }
  shellState.userSwitchedTab = true;
  shellState.activeTab = idx;
  if (idx === 1 && shellState.ready && is_latency_feature_enabled() && !batch_test_running && !single_test_running && !batch_stop_pending) {
    maybe_start_node_latency_auto_refresh();
  }
  if (w.fssShuntPage && typeof w.fssShuntPage.tab === 'function') {
    w.fssShuntPage.tab(idx);
  }
  return true;
}

// ============================================================================
// Subscription Helper
// ============================================================================

export function call_script_api(method, params, fields, cb, timeout) {
  const id = 1 + Math.floor(Math.random() * 99999999);
  if (method === 'ss_subscribe_profile.sh' && typeof w.fssAdminControl === 'function') {
    const act = Array.isArray(params) && params[0] ? String(params[0]) : '';
    const op = act === 'save' ? ['subprof-save'] : (act === 'delete' ? ['subprof-delete'] : null);
    if (op) {
      w.fssAdminControl(
        id,
        op,
        fields || {},
        (resp) => {
          if (resp && String(resp.result) === String(id)) cb(true, resp.payload || null, null);
          else cb(false, null, (resp && (resp.error || resp.result)) || null);
        },
        (_msg, reason) => {
          cb(false, null, reason || null);
          return true;
        },
        { timeout: Math.max(timeout || 0, 60000) }
      );
      return;
    }
  }
  const $ = jq();
  $.ajax({
    type: 'POST',
    contentType: 'application/json',
    cache: false,
    timeout,
    url: '/_api/',
    data: JSON.stringify({ id, method, params: params || [], fields: fields || {} }),
    dataType: 'json',
    success(resp) {
      if (resp && String(resp.result) === String(id)) cb(true, resp.payload || null, null);
      else cb(false, null, (resp && (resp.error || resp.result)) || null);
    },
    error(_xhr, status) {
      cb(false, null, status);
    },
  });
}

export function call_subscription_profile_api(action, fields, cb) {
  return call_script_api('ss_subscribe_profile.sh', [action], fields, cb, 25000);
}

function runSubscriptionTaskRaw(action, fields, title, profileId, affectsNodeList, onLog, onDone) {
  const id = 100 + Math.floor(Math.random() * 99999900);
  const act = String(action);
  const params = ['subscribe', act];
  if (profileId) params.push(String(profileId));
  let logUrl = '/_temp/ss_subscribe_log.txt';
  if (act === '5') {
    if (!/^[a-f0-9]{32}$/.test(profileId)) {
      if (typeof onDone === 'function') onDone(false, '导入标识无效');
      return;
    }
    logUrl = `/_temp/ss_import_${profileId}.log`;
  }
  const pollKey = `vue_sub_log_${Date.now()}`;
  const finishRefresh = () => {
    if (!affectsNodeList) return;
    fetch_subscription_profiles_dbus(() => {});
    refresh_table(() => {
      fetch_subscription_profiles_dbus(() => {
        if (is_latency_feature_enabled() && db_ss.ss_basic_lt_cru_opts !== '1' && db_ss.ss_basic_lt_web_time !== '0') {
          latency_test(db_ss.ss_basic_latency_val);
        }
        notify_vue_nodes_sync(true);
      });
    });
  };
  const failed = () => {
    if (typeof onLog === 'function') onLog('订阅任务启动未确认，请检查登录状态或稍后重试。', '任务未确认');
    if (typeof onDone === 'function') onDone(false, '任务未确认');
  };
  w.fssAdminControl(id, params, fields || {}, (resp) => {
    if (String(resp && resp.result) !== String(id)) return failed();
    if (typeof onLog === 'function') onLog('', '订阅任务已开始，正在获取日志…');
    poll_text_file({
      key: pollKey,
      reset: true,
      url: logUrl,
      dataType: 'text',
      onSuccess(respText, state) {
        if (String(respText || '').indexOf('XU6J03M6') !== -1) {
          const cleanDone = String(respText).replace(/XU6J03M6/g, '').trim();
          if (typeof onLog === 'function') onLog(cleanDone, '订阅任务已完成');
          finishRefresh();
          if (typeof onDone === 'function') onDone(true, '订阅任务已完成');
          return { done: true };
        }
        note_text_file_poll_progress(state, respText);
        if (typeof onLog === 'function') onLog(respText || '', state.attempt > 1 ? '订阅任务运行中…' : '正在获取日志…');
        if (state.noChange > 1000) {
          if (typeof onDone === 'function') onDone(false, '日志长时间无更新');
          return { done: true };
        }
        return { done: false, delay: 180 };
      },
      onError(_xhr, state) {
        if (typeof onLog === 'function') onLog(state.attempt > 8 ? '暂无订阅日志输出，请稍后重试。' : '', '等待日志文件生成…');
        return { done: false, delay: 300 };
      },
    });
  }, failed);
}

function pushSubscriptionWithModal(action, fields, title, profileId, affectsNodeList) {
  if (w.fssShuntPage && typeof w.fssShuntPage.openSubLogModal === 'function') {
    w.fssShuntPage.openSubLogModal({
      title: title || '订阅更新日志',
      status: '正在启动任务…',
      text: '',
      running: true,
      done: false,
      autoCloseSec: 0,
      onClose() { notify_vue_nodes_sync(true); },
    });
  }
  runSubscriptionTaskRaw(
    action,
    fields || {},
    title || '订阅更新日志',
    profileId || '',
    !!affectsNodeList,
    (text, status) => {
      if (w.fssShuntPage && typeof w.fssShuntPage.patchSubLogModal === 'function') {
        w.fssShuntPage.patchSubLogModal({ text, status: status || '任务运行中…' });
      }
    },
    (ok, finalStatus) => {
      if (w.fssShuntPage && typeof w.fssShuntPage.patchSubLogModal === 'function') {
        w.fssShuntPage.patchSubLogModal({
          running: false,
          done: true,
          status: finalStatus || (ok ? '订阅任务已完成' : '任务结束'),
          autoCloseSec: ok ? 5 : 0,
        });
      }
      if (w.fssShuntPage && typeof w.fssShuntPage.invalidate === 'function') {
        w.fssShuntPage.invalidate({ delayMs: 120 });
      }
      notify_vue_nodes_sync(true);
    }
  );
}

// ============================================================================
// Headless Host Bridges (Consumed by All 9 Vue Tab Apps)
// ============================================================================

function getChainCandidatesForVue(excludeId) {
  const relays = [];
  const landings = [];
  const ex = String(excludeId || '');
  const ordered = get_ordered_node_ids();
  for (let i = 0; i < ordered.length; i++) {
    const nid = String(ordered[i]);
    if (ex && nid === ex) continue;
    const c = confs[nid];
    if (!c || String(c.type || '') === '10') continue;
    const okR = ChainHelper.isRelaySupported(nid);
    const okL = ChainHelper.isLandingSupported(nid);
    if (!okR && !okL) continue;
    const meta = ChainHelper.getAirportMeta(nid);
    const airportKey = meta.isSubscribe
      ? String(meta.profileId || meta.airportIdentity || meta.sourceScope || meta.urlHash || meta.group || '')
      : '';
    const entry = {
      id: nid,
      name: String(c.name || `节点 ${nid}`),
      type: Number(c.type || 0),
      typeLabel: String(get_node_display_type_label(c, { includeMigration: false }) || ''),
      group: String(get_node_display_source_label(c) || '本地节点'),
      host: String(ChainHelper.getNodeHost(nid) || ''),
      identity: String(meta.identity || ''),
      airportKey,
      airportName: String(meta.group || ''),
      isQuicUdp: !!ChainHelper.isLandingQuicUdp(nid),
      latency: nodeLatencyStateMap[nid] != null ? String(nodeLatencyStateMap[nid]) : '',
    };
    if (okR) relays.push(entry);
    if (okL) landings.push(entry);
  }
  return { relays, landings };
}

function getAccountHostSnapshot() {
  const runningId = String(get_saved_current_node_id() || '');
  const selectedId = String(resolve_node_id(shellState.selectedNodeId, true) || runningId || '');
  const node = selectedId ? decode_node_conf_for_vue(selectedId, confs[selectedId], (o) => ChainHelper.resolveChainPair(o)) : null;
  const c = selectedId ? confs[selectedId] : null;
  const cfgErr = selectedId && c ? get_node_cfg_err_info(selectedId, c) : null;
  const curMode = String(shellState.mode || db_ss.ss_basic_mode || '7');
  const savedMode = String(db_ss.ss_basic_mode || curMode || '7');
  const digest = node
    ? [
        node.id, node.name, node.type, node.mode, node.server, node.port,
        node.hy2_server, node.hy2_port, node.anytls_server, node.anytls_port,
        node.mieru_server, node.mieru_port, node.mieru_transport,
        node.naive_server, node.xray_use_json, node.v2ray_use_json,
        node.chain_relay_id, node.chain_landing_id,
        (node.xray_json || '').length, (node.v2ray_json || '').length, (node.tuic_json || '').length,
      ].join('|')
    : '';
  return {
    enabled: shellState.enabled,
    runningId,
    selectedId,
    mode: curMode,
    savedMode,
    mainTargetHint: String(db_fss.fss_data_main_group || ''),
    pkgType: String(shellState.pkg.type || 'full').toLowerCase(),
    node,
    cfgErr: cfgErr ? { tip: cfgErr.tip, zhReason: cfgErr.zhReason || '' } : null,
    chainCandidates: getChainCandidatesForVue(selectedId),
    nodeDigest: digest,
  };
}

function getNodesHostSnapshot() {
  let totalNeedEnableCount = 0;
  const cnIdSet = get_resolved_cn_node_id_set();
  const sections = get_node_card_sections().map((sec) => {
    const list = [];
    let secNeedEnable = 0;
    let secTestableWithoutEnable = 0;
    let secAirportDnsId = '';
    (sec.nodes || []).forEach((item) => {
      const c = item.conf;
      if (!c || !c.node) return;
      const nid = String(c.node);
      const t = Number(c.type);
      if (!secAirportDnsId && t !== 10 && airportSpecialIdSet.size) {
        const meta = ChainHelper.getAirportMeta(nid);
        const aid = trimStr(meta.airportIdentity || c._airport_identity).toLowerCase();
        if (aid && aid !== 'local' && airportSpecialIdSet.has(aid)) secAirportDnsId = aid;
      }
      let srv = String(c.server || '');
      let port = String(c.port || '');
      if (t === 8) { srv = String(c.hy2_server || ''); port = String(c.hy2_port || ''); }
      else if (t === 6) { srv = String(c.naive_server || ''); port = String(c.naive_port || ''); }
      else if (t === 9) { srv = String(c.anytls_server || ''); port = String(c.anytls_port || ''); }
      else if (t === 11) { srv = String(c.mieru_server || ''); port = String(c.mieru_port || ''); }
      else if (t === 10) { srv = String(ChainHelper.getChainSummaryText(c) || ''); port = ''; }
      const isPureSocks = is_pure_socks_node_conf(c);
      const isCnNode = cnIdSet.has(nid);
      const chainBroken = get_chain_broken_badge_info(c);
      const cfgErr = get_node_cfg_err_info(nid, c);
      const airportSpecialDns = is_node_airport_special_dns(nid, c);
      const needsEnableForTest = !is_plugin_service_enabled() && airportSpecialDns;
      if ((!isPureSocks || isCnNode) && !chainBroken && !cfgErr) {
        if (needsEnableForTest) {
          secNeedEnable++;
          totalNeedEnableCount++;
        } else {
          secTestableWithoutEnable++;
        }
      }
      list.push({
        id: nid,
        identity: String(get_node_identity(nid) || ''),
        name: String(c.name || ''),
        type: t,
        typeLabel: String(get_node_display_type_label(c) || ''),
        protoClass: String(get_node_card_protocol_class(c) || ''),
        group: String(get_node_display_group_label(nid, c) || c.group || ''),
        server: srv,
        port,
        ss_obfs: String(c.ss_obfs || ''),
        shuntSupported: is_shunt_supported_node(nid),
        isPureSocks,
        isCnNode,
        airportSpecialDns,
        needsEnableForTest,
        chainSummary: t === 10 ? String(ChainHelper.getChainSummaryText(c) || '') : '',
        chainRelayId: t === 10 ? String(c.chain_relay_id || '') : '',
        chainLandingId: t === 10 ? String(c.chain_landing_id || '') : '',
        chainBroken: chainBroken ? { state: chainBroken.state, shortText: chainBroken.shortText, tip: chainBroken.tip } : null,
        cfgErr: cfgErr ? { tip: cfgErr.tip, zhReason: cfgErr.zhReason || '' } : null,
        latency: nodeLatencyStateMap[nid] != null ? String(nodeLatencyStateMap[nid]) : '',
      });
    });
    return {
      key: String(sec.key || ''),
      label: String(sec.label || ''),
      isSubscribe: Number(sec.priority) === 1,
      profileId: String(sec.profileId || ''),
      airportDnsId: secAirportDnsId,
      needEnableCount: secNeedEnable,
      allNeedEnableForTest: secNeedEnable > 0 && secTestableWithoutEnable === 0,
      nodes: list,
    };
  });
  let subCount = 0;
  subscribeProfilesState.forEach((p) => { if (p && p.enabled !== false && p.url) subCount++; });
  const countWblistLines = (b64) => {
    if (!b64) return 0;
    try {
      const txt = Base64.decode(b64) || '';
      const seen = new Set();
      for (const rawLine of txt.split(/\r?\n/)) {
        const clean = rawLine.replace(/#.*$/, '').trim();
        if (clean) seen.add(clean);
      }
      return seen.size;
    } catch {
      return 0;
    }
  };
  const whiteDomains = countWblistLines(db_ss.ss_wan_white_domain);
  const whiteIps = countWblistLines(db_ss.ss_wan_white_ip);
  const blackDomains = countWblistLines(db_ss.ss_wan_black_domain);
  const blackIps = countWblistLines(db_ss.ss_wan_black_ip);
  const proxyNewb = db_ss.ss_basic_proxy_newb === '1';
  const wblistCounts = {
    whiteDomains,
    whiteIps,
    whiteTotal: whiteDomains + whiteIps,
    blackDomains,
    blackIps,
    proxyNewb,
    blackTotal: blackDomains + blackIps + (proxyNewb ? 1 : 0),
  };
  return {
    enabled: shellState.enabled,
    runningId: String(get_saved_current_node_id() || ''),
    selectedId: String(resolve_node_id(shellState.selectedNodeId, true) || ''),
    latencyEnabled: is_latency_feature_enabled(),
    allNeedEnableForTest: all_testable_nodes_need_enable(),
    needEnableCount: totalNeedEnableCount,
    wblistCounts,
    webtest: {
      batchRunning: !!batch_test_running,
      batchStopPending: !!batch_stop_pending,
      batchGroupKey: String(batch_test_group_key || ''),
      batchGroupLabel: String(batch_test_group_label || ''),
      singleRunning: !!single_test_running,
      singleNodeId: String(single_test_node || ''),
      finishTs: String(db_ss.ss_basic_webtest_ts || ''),
    },
    deletingIds: Object.keys(schema2NodeDeletePendingMap).filter((k) => schema2NodeDeletePendingMap[k]),
    deleteBusy: !!(schema2NodeDeleteInFlight || schema2NodeDeleteQueue.length > 0),
    subscribeLinkCount: subCount,
    preferCards: db_ss.ss_basic_node_cards !== '0',
    hideServer: db_ss.ss_basic_noserver === '1',
    maxRows: (() => {
      const n = Number(db_ss.ss_basic_row);
      return Number.isFinite(n) && n >= 1 && n <= 50 ? Math.round(n) : 16;
    })(),
    sections,
  };
}

function getNodeEditorData(nodeId) {
  const sid = nodeId ? resolve_node_id(String(nodeId), true) : '';
  const c = sid ? confs[sid] : null;
  const cfgErr = sid && c ? get_node_cfg_err_info(sid, c) : null;
  return {
    pkgType: String(shellState.pkg.type || 'full').toLowerCase(),
    isRunning: Boolean(sid && String(get_saved_current_node_id() || '') === sid && shellState.enabled),
    isChainReferenced: Boolean(sid && is_node_referenced_by_running_chain(sid)),
    node: sid ? decode_node_conf_for_vue(sid, c, (o) => ChainHelper.resolveChainPair(o)) : null,
    cfgErr: cfgErr ? { tip: cfgErr.tip, zhReason: cfgErr.zhReason || '' } : null,
    chainCandidates: getChainCandidatesForVue(sid),
  };
}

function getNodeQrData(nodeId) {
  const sid = nodeId ? resolve_node_id(String(nodeId), true) : '';
  const c = sid ? confs[sid] : null;
  if (!c) return { ok: false, error: '未找到该节点，请刷新页面后重试。' };
  const name = String(c.name || `节点 #${sid}`);
  const typeLabel = get_node_display_type_label(c, { includeMigration: false });
  const t = String(c.type || '');
  let serverSummary = '';
  if (t === '10') {
    serverSummary = ChainHelper.getChainSummaryText(c);
  } else {
    const h = t === '6' ? c.naive_server : t === '7' ? c.server : t === '8' ? c.hy2_server : t === '9' ? c.anytls_server : t === '11' ? c.mieru_server : c.server;
    const pt = t === '6' ? c.naive_port : t === '8' ? c.hy2_port : t === '9' ? c.anytls_port : t === '11' ? c.mieru_port : c.port;
    if (h) serverSummary = String(h) + (pt ? `:${pt}` : '');
  }
  const base = { ok: true, id: sid, name, typeLabel, serverSummary };
  const migration = savedXrayMigration(c);
  if (migration) return Object.assign(base, { kind: 'notice', noticeTitle: '节点需迁移', noticeDesc: migration });

  let code;
  if (t === '0') {
    const ssUserInfo = Base64.encode(`${c.method || ''}:${Base64.decode(c.password || '')}@${format_share_remote_host(c.server || '')}:${c.port || ''}`);
    code = c.ss_obfs === 'http' || c.ss_obfs === 'tls'
      ? `ss://${ssUserInfo}/?plugin=obfs-local%3Bobfs%3D${c.ss_obfs}%3Bobfs-host%3D${encodeURIComponent(c.ss_obfs_host || '')}`
      : `ss://${ssUserInfo}`;
    if (c.name) code += `#${encodeURIComponent(c.name)}`;
  } else if (t === '1') {
    const pass = String(c.password || '').replace(/=+/, '');
    const obfsp = Base64.encode(c.rss_obfs_param || '').replace(/=+/, '');
    const protop = Base64.encode(c.rss_protocol_param || '').replace(/=+/, '');
    const rem = Base64.encode(c.name || '').replace(/=+/, '');
    const grp = Base64.encode(c.group || '').replace(/=+/, '');
    const rawSsr = `${c.server || ''}:${c.port || ''}:${c.rss_protocol || ''}:${c.method || ''}:${c.rss_obfs || ''}:${pass}/?obfsparam=${obfsp}&protoparam=${protop}&remarks=${rem}&group=${grp}`;
    code = `ssr://${Base64.encode(rawSsr).replace(/=+/, '').replace(/\+/g, '-').replace(/\//g, '_')}`;
  } else if (t === '3') {
    if (c.v2ray_use_json == '1') {
      code = 1;
    } else {
      const vm = {
        ps: c.name, v: '2', add: c.server, port: c.port, id: c.v2ray_uuid,
        aid: c.v2ray_alterid, net: c.v2ray_network, host: c.v2ray_network_host,
        path: c.v2ray_network_path, tls: c.v2ray_network_security,
      };
      if (c.v2ray_network_security === 'tls') {
        if (c.v2ray_network_security_sni) vm.sni = c.v2ray_network_security_sni;
        const alpn = [];
        if (is_truthy_share_value(c.v2ray_network_security_alpn_h3)) alpn.push('h3');
        if (is_truthy_share_value(c.v2ray_network_security_alpn_h2)) alpn.push('h2');
        if (is_truthy_share_value(c.v2ray_network_security_alpn_http)) alpn.push('http/1.1');
        if (alpn.length) vm.alpn = alpn.join(',');
      }
      if (c.v2ray_network === 'tcp') vm.type = c.v2ray_headtype_tcp;
      else if (c.v2ray_network === 'kcp') vm.type = c.v2ray_headtype_kcp;
      else if (c.v2ray_network === 'quic') vm.type = c.v2ray_headtype_quic;
      code = `vmess://${Base64.encode(JSON.stringify(vm))}`;
    }
  } else if (t === '4') code = build_xray_standard_link(c);
  else if (t === '5') code = build_trojan_standard_link(c);
  else if (t === '6') code = build_naive_standard_link(c);
  else if (t === '7') code = build_tuic_standard_link(c);
  else if (t === '8') code = build_hy2_standard_link(c);
  else if (t === '9') code = build_anytls_standard_link(c);
  else if (t === '11') code = build_mieru_standard_link(c);
  else if (t === '10') code = 'chain-no-qr';
  else code = 4;

  if (c.xray_transport === 'xdrive' && c.xray_use_json == '1') {
    return Object.assign(base, {
      kind: 'raw_json', noticeTitle: '原始 JSON 分享',
      noticeDesc: 'XDRIVE 节点暂无标准二维码规范，请复制或导出原始 JSON 分享或导入。',
      rawJsonText: format_node_json(Base64.decode(c.xray_json || '')), rawJsonFilename: c.name || 'XDRIVE',
    });
  }
  if (code === 'socks5-raw-json') {
    return Object.assign(base, {
      kind: 'raw_json', noticeTitle: '原始 JSON 分享',
      noticeDesc: '此 SOCKS5 节点包含高级自定义配置，暂不支持标准二维码，请复制或导出原始 JSON 分享。',
      rawJsonText: format_node_json(Base64.decode(c.xray_json || '')), rawJsonFilename: c.name || 'SOCKS5',
    });
  }
  if (code === 'tuic-raw-json') {
    return Object.assign(base, {
      kind: 'raw_json', noticeTitle: '原始 JSON 分享',
      noticeDesc: '此 TUIC 节点包含高级配置，暂不支持标准二维码，请复制或导出原始 JSON 分享。',
      rawJsonText: format_node_json(Base64.decode(c.tuic_json || '')), rawJsonFilename: c.name || 'TUIC',
    });
  }
  if (code === 'chain-no-qr') {
    return Object.assign(base, {
      kind: 'chain', noticeTitle: '链式代理节点',
      noticeDesc: `${serverSummary ? `${serverSummary}\n` : ''}链式节点引用本机已有节点，不支持单条二维码分享。`,
    });
  }
  const noticeMap = {
    1: ['暂不支持二维码', '暂不支持 V2Ray JSON 配置的标准二维码生成，请改用原始配置分享。'],
    2: ['暂不支持二维码', 'JSON 配置、旧版 VMess (alterId)、TCP+HTTP 伪装、QUIC 等场景请改用原始配置分享。'],
    3: ['配置信息不完整', '当前 Trojan 节点缺少基础信息，请检查服务器、端口与密码。'],
    4: ['未知节点类型', '无法识别当前节点类型，请检查节点配置是否完整。'],
    5: ['配置信息不完整', '当前 Hysteria2 节点缺少基础信息，请检查服务器与认证密码。'],
    6: ['配置信息不完整', '当前 TUIC 节点缺少基础信息，请检查 JSON 中的 relay.server / uuid / password。'],
    7: ['配置信息不完整', '当前 Naïve 节点缺少基础信息，请检查协议、服务器、账户与密码。'],
    8: ['配置信息不完整', '当前 AnyTLS 节点缺少基础信息，请检查服务器与认证密码。'],
    9: ['配置信息不完整', '当前 Mieru 节点缺少基础信息，请检查服务器、端口、用户名与密码。'],
  };
  if (typeof code === 'number' && noticeMap[code]) {
    return Object.assign(base, { kind: 'notice', noticeTitle: noticeMap[code][0], noticeDesc: noticeMap[code][1] });
  }
  if (typeof code === 'string' && code.indexOf('://') > 0) return Object.assign(base, { kind: 'uri', uri: code });
  return Object.assign(base, { kind: 'notice', noticeTitle: '暂不支持二维码', noticeDesc: '当前节点暂不支持生成标准分享二维码。' });
}

function saveNodeFromVue(payload) {
  return new Promise((resolve) => {
    if (!payload || !payload.form) return resolve({ ok: false, error: '节点表单数据为空。' });
    const isEdit = !!payload.isEdit;
    const flag = String(payload.flag || 'shadowsocks');
    const f = payload.form;
    const targetId = isEdit ? resolve_node_id(String(payload.nodeId || ''), true) : String(get_next_node_id());
    if (!targetId) return resolve({ ok: false, error: '节点编号无效，请刷新页面后重试。' });

    const doCommit = () => {
      let ns = {};
      const p = 'ssconf_basic';
      let nameVal = sanitizeSingleLineText(trimStr(f.name)).trim();
      const modeVal = trimStr(f.mode || '7');
      if (flag === 'chain' && !nameVal) {
        const rC = confs[String(f.chain_relay_id || '')];
        const lC = confs[String(f.chain_landing_id || '')];
        if (rC && lC) nameVal = truncateSingleLineText(`${rC.name || ''} → ${lC.name || ''}`, 64).trim();
      }
      if (!nameVal) return resolve({ ok: false, error: '节点名不能为空！' });

      const isTruthy = (v) => v === true || v === 1 || String(v || '') === '1';
      const setF = (k, v) => { ns[`${p}_${k}_${targetId}`] = v == null ? '' : String(v); };
      const trimF = (k) => trimStr(f[k]);
      const boolF = (k) => (isTruthy(f[k]) ? '1' : '');
      setF('mode', modeVal);
      setF('name', nameVal);

      if (flag === 'shadowsocks') {
        ['server', 'port', 'method', 'ss_obfs', 'ss_obfs_host'].forEach((k) => setF(k, trimF(k)));
        setF('password', Base64.encode(trimF('password')));
        setF('type', '0');
      } else if (flag === 'shadowsocksR') {
        ['server', 'port', 'method', 'rss_protocol', 'rss_protocol_param', 'rss_obfs', 'rss_obfs_param'].forEach((k) => setF(k, trimF(k)));
        setF('password', Base64.encode(trimF('password')));
        setF('type', '1');
      } else if (flag === 'v2ray') {
        if (isTruthy(f.v2ray_use_json)) {
          setF('v2ray_use_json', '1');
          setF('v2ray_json', Base64.encode(compact_node_json(String(f.v2ray_json || ''))));
        } else {
          ['server', 'port', 'v2ray_uuid', 'v2ray_alterid', 'v2ray_security', 'v2ray_network',
            'v2ray_headtype_tcp', 'v2ray_headtype_kcp', 'v2ray_kcp_seed', 'v2ray_headtype_quic',
            'v2ray_grpc_mode', 'v2ray_grpc_authority', 'v2ray_network_path', 'v2ray_network_host',
            'v2ray_network_security', 'v2ray_network_security_sni', 'v2ray_mux_concurrency'].forEach((k) => setF(k, trimF(k)));
          ['v2ray_use_json', 'v2ray_mux_enable', 'v2ray_network_security_ai',
            'v2ray_network_security_alpn_h3', 'v2ray_network_security_alpn_h2', 'v2ray_network_security_alpn_http'].forEach((k) => setF(k, boolF(k)));
        }
        setF('type', '3');
      } else if (flag === 'xray') {
        const xJson = payload.xdriveJson || (isTruthy(f.xray_use_json) ? String(f.xray_json || '') : null);
        if (xJson !== null) {
          const xErr = validate_xray_node_json(xJson);
          if (xErr) return resolve({ ok: false, error: xErr });
          setF('xray_use_json', '1');
          setF('xray_json', Base64.encode(compact_node_json(xJson)));
        } else {
          ['server', 'port', 'xray_uuid', 'xray_encryption', 'xray_flow', 'xray_network',
            'xray_headtype_tcp', 'xray_headtype_kcp', 'xray_kcp_seed', 'xray_headtype_quic',
            'xray_grpc_mode', 'xray_grpc_authority', 'xray_xhttp_mode', 'xray_xhttp_extra', 'xray_fm',
            'xray_network_path', 'xray_network_host', 'xray_network_security', 'xray_network_security_sni',
            'xray_pcs', 'xray_vcn', 'xray_fingerprint', 'xray_publickey', 'xray_shortid', 'xray_spiderx'].forEach((k) => setF(k, trimF(k)));
          ['xray_use_json', 'xray_network_security_ai', 'xray_network_security_alpn_h3',
            'xray_network_security_alpn_h2', 'xray_network_security_alpn_http', 'xray_show'].forEach((k) => setF(k, boolF(k)));
          const xProt = String(f.xray_prot || 'vless') || 'vless';
          if (!should_show_xray_flow(trimF('xray_network'), trimF('xray_network_security'), xProt, trimF('xray_encryption'))) setF('xray_flow', '');
          setF('xray_prot', xProt);
        }
        setF('type', '4');
      } else if (flag === 'trojan') {
        ['server', 'port', 'trojan_uuid', 'trojan_sni', 'trojan_pcs', 'trojan_vcn'].forEach((k) => setF(k, trimF(k)));
        ['trojan_ai', 'trojan_alpn_h3', 'trojan_alpn_h2', 'trojan_alpn_http', 'trojan_tfo'].forEach((k) => setF(k, boolF(k)));
        setF('type', '5');
      } else if (flag === 'naive') {
        ['naive_prot', 'naive_server', 'naive_port'].forEach((k) => setF(k, trimF(k)));
        setF('naive_user', String(f.naive_user || ''));
        setF('naive_pass', Base64.encode(String(f.naive_pass || '')));
        setF('type', '6');
      } else if (flag === 'tuic') {
        setF('tuic_json', Base64.encode(compact_node_json(String(f.tuic_json || ''))));
        setF('type', '7');
      } else if (flag === 'hysteria2') {
        ['hy2_server', 'hy2_port', 'hy2_hop_interval', 'hy2_up', 'hy2_dl', 'hy2_obfs',
          'hy2_obfs_pass', 'hy2_pass', 'hy2_sni', 'hy2_pcs', 'hy2_vcn', 'hy2_cg', 'hy2_fm'].forEach((k) => setF(k, trimF(k)));
        if (payload.normalizedHy2) {
          setF('hy2_port', payload.normalizedHy2.port);
          setF('hy2_hop_interval', payload.normalizedHy2.hopInterval);
        }
        setF('hy2_ai', boolF('hy2_ai'));
        setF('hy2_tfo', boolF('hy2_tfo'));
        setF('type', '8');
      } else if (flag === 'anytls') {
        ['anytls_server', 'anytls_port', 'anytls_sni', 'anytls_pcs', 'anytls_pass'].forEach((k) => setF(k, trimF(k)));
        setF('anytls_ai', boolF('anytls_ai'));
        setF('type', '9');
      } else if (flag === 'mieru') {
        ['mieru_server', 'mieru_port', 'mieru_transport', 'mieru_user', 'mieru_pass', 'mieru_mux', 'mieru_handshake', 'mieru_mtu', 'mieru_tp'].forEach((k) => setF(k, trimF(k)));
        if (payload.normalizedMieru) {
          setF('mieru_port', payload.normalizedMieru.port);
          setF('mieru_transport', payload.normalizedMieru.transport);
          setF('mieru_mux', payload.normalizedMieru.mux);
          setF('mieru_handshake', payload.normalizedMieru.handshake);
          setF('mieru_mtu', payload.normalizedMieru.mtu);
          setF('mieru_tp', payload.normalizedMieru.tp);
        }
        setF('type', '11');
      } else if (flag === 'socks5') {
        const sJson = payload.socksJson || String(f.xray_json || '');
        if (!sJson) return resolve({ ok: false, error: 'SOCKS5 配置构建失败。' });
        setF('xray_use_json', '1');
        setF('xray_prot', 'socks');
        setF('xray_json', Base64.encode(compact_node_json(sJson)));
        setF('type', '4');
      } else if (flag === 'wireguard') {
        const wgJson = payload.wireguardJson || String(f.xray_json || '');
        if (!wgJson) return resolve({ ok: false, error: 'WireGuard 配置构建失败。' });
        setF('xray_use_json', '1');
        setF('xray_prot', 'wireguard');
        setF('xray_json', Base64.encode(compact_node_json(wgJson)));
        setF('server', trimStr(payload.wireguardServer || f.wg_server || ''));
        setF('port', trimStr(payload.wireguardPort || f.wg_port || ''));
        setF('type', '4');
      } else if (flag === 'chain') {
        const rId = trimF('chain_relay_id');
        const lId = trimF('chain_landing_id');
        setF('chain_relay_id', rId);
        setF('chain_relay_identity', get_node_identity(rId) || '');
        setF('chain_landing_id', lId);
        setF('chain_landing_identity', get_node_identity(lId) || '');
        setF('type', '10');
      } else {
        return resolve({ ok: false, error: `不支持的协议类型：${flag}` });
      }

      if (get_node_storage_schema() === 2) {
        if (db_fss.fss_data_schema != '2') {
          ns.fss_data_schema = '2';
        }
        if (!isEdit) {
          const order = get_fss_node_ids();
          order.push(targetId);
          Object.assign(ns, build_schema2_upsert_fields(ns, targetId, 'manual', false));
          ns.fss_node_order = order.join(',');
          ns.fss_node_next_id = String(parseInt(targetId, 10) + 1);
          if (!get_saved_current_node_id()) {
            ns.fss_node_current = targetId;
            ns.fss_node_current_identity = '';
          }
        } else {
          Object.assign(ns, build_schema2_upsert_fields(ns, targetId, 'manual', true));
        }
        strip_legacy_node_fields(ns, targetId);
      } else if (!isEdit) {
        node_max = parseInt(targetId, 10);
      }

      const cfgErrClearFields = isEdit ? build_cfg_err_map_clear_fields(targetId) : null;
      if (cfgErrClearFields) Object.assign(ns, cfgErrClearFields);
      const filteredNs = compfilter(get_compare_store(), ns);
      if (cfgErrClearFields && Object.prototype.hasOwnProperty.call(cfgErrClearFields, 'fss_data_cfg_err_map')) {
        filteredNs.fss_data_cfg_err_map = cfgErrClearFields.fss_data_cfg_err_map;
      }
      const reqId = 1 + Math.floor(Math.random() * 99999999);
      const postData = build_schema2_postsave_request(reqId, filteredNs) || { id: reqId, method: 'dummy_script.sh', params: [], fields: filteredNs };

      if (cfgErrClearFields && Object.prototype.hasOwnProperty.call(cfgErrClearFields, 'fss_data_cfg_err_map')) {
        if (cfgErrClearFields.fss_data_cfg_err_map) db_fss.fss_data_cfg_err_map = cfgErrClearFields.fss_data_cfg_err_map;
        else delete db_fss.fss_data_cfg_err_map;
        _cfgErrCacheRaw = null;
        if (nodeLatencyStateMap[targetId] === 'config_err') delete nodeLatencyStateMap[targetId];
      }
      if (get_node_storage_schema() === 2 && filteredNs[`fss_node_${targetId}`]) {
        if (filteredNs.fss_data_schema) db_fss.fss_data_schema = filteredNs.fss_data_schema;
        db_fss[`fss_node_${targetId}`] = filteredNs[`fss_node_${targetId}`];
        if (filteredNs.fss_node_order) db_fss.fss_node_order = filteredNs.fss_node_order;
        if (filteredNs.fss_node_next_id) db_fss.fss_node_next_id = filteredNs.fss_node_next_id;
        delete fss_nodes_raw[targetId];
        generate_node_info();
        notify_vue_nodes_sync(true);
      }

      const onOk = () => {
        schedule_schema2_node_direct_refresh();
        schedule_schema2_webtest_warm();
        if (w.fssShuntPage && typeof w.fssShuntPage.invalidate === 'function') w.fssShuntPage.invalidate();
        refresh_table(() => notify_vue_nodes_sync(true));
        const msg = `节点「${nameVal}」${isEdit ? '已保存！' : '添加成功！'}`;
        fssUi.msg(msg, { tone: 'success', time: 1800 });
        resolve({ ok: true, nodeId: targetId, message: msg });
      };
      const onErr = (msg) => {
        resolve({ ok: false, error: msg || `${isEdit ? '保存' : '添加'}节点失败，请检查网络连接后重试。` });
        return true;
      };
      if (typeof w.fssAdminControl === 'function') {
        const rebuildIds = postData.method === 'ss_node_postsave.sh' && postData.params && postData.params[1]
          ? String(postData.params[1]).replace(/,/g, '.')
          : '';
        const op = rebuildIds ? ['node-save', rebuildIds] : ['node-save'];
        w.fssAdminControl(reqId, op, filteredNs, onOk, onErr);
        return;
      }
      const $ = jq();
      $.ajax({
        type: 'POST',
        contentType: 'application/json',
        cache: false,
        url: '/_api/',
        data: JSON.stringify(postData),
        dataType: 'json',
        success: onOk,
        error() { onErr(''); },
      });
    };

    if (flag === 'chain') {
      ChainHelper.validateRemote(trimStr(f.chain_relay_id), trimStr(f.chain_landing_id), (ok, msg) => {
        if (!ok) return resolve({ ok: false, error: msg || '链式节点校验未通过。' });
        doCommit();
      });
    } else {
      doCommit();
    }
  });
}

function buildPagesHostBridge() {
  return {
    getDnsSnapshot() {
      // Fresh-install defaults match ss_shunt_engine.sh upstreams() fallback:
      // china: udp://WAN1 + udp://223.5.5.5; trust: tcp://8.8.8.8 + tcp://1.1.1.1.
      const slotDefaults = {
        china: [
          { chk: true, typ: 'udp', udpOpt: 'isp_udp_1', udpUsr: '114.114.114.114', tcpOpt: '223.5.5.5', tcpUsr: '114.114.114.114', dotOpt: 'dns.alidns.com@223.5.5.5', dotUsr: 'dot.pub@1.12.12.21' },
          { chk: true, typ: 'udp', udpOpt: '223.5.5.5', udpUsr: '114.114.115.115', tcpOpt: '119.28.28.28', tcpUsr: '114.114.115.115', dotOpt: 'dns.alidns.com@223.5.5.5', dotUsr: 'dot.pub@1.12.12.21' },
          { chk: false, typ: 'dot', udpOpt: '119.29.29.29', udpUsr: '114.114.115.115', tcpOpt: '119.28.28.28', tcpUsr: '114.114.115.115', dotOpt: 'dns.alidns.com@223.5.5.5', dotUsr: 'dot.pub@1.12.12.21' },
        ],
        trust: [
          { chk: true, typ: 'tcp', udpOpt: '8.8.8.8', udpUsr: '8.8.8.8:53', tcpOpt: '8.8.8.8', tcpUsr: '8.8.8.8:53', dotOpt: 'dns.google.com@8.8.8.8', dotUsr: 'one.one.one.one@1.1.1.1' },
          { chk: true, typ: 'tcp', udpOpt: '1.1.1.1', udpUsr: '8.8.8.8:53', tcpOpt: '1.1.1.1', tcpUsr: '8.8.8.8:53', dotOpt: 'one.one.one.one@1.1.1.1', dotUsr: 'one.one.one.one@1.1.1.1' },
          { chk: false, typ: 'dot', udpOpt: '9.9.9.9', udpUsr: '8.8.8.8:53', tcpOpt: '9.9.9.9', tcpUsr: '8.8.8.8:53', dotOpt: 'dns.google.com@8.8.4.4', dotUsr: 'one.one.one.one@1.1.1.1' },
        ],
      };
      const hasSavedRole = (prefix) => [1, 2, 3].some((i) => {
        const v = db_ss[`ss_basic_chng_${prefix}_dns_${i}_chk`];
        return v === '0' || v === '1';
      });
      const chinaHasSaved = hasSavedRole('china');
      const trustHasSaved = hasSavedRole('trust');
      const readSlot = (prefix, idx, hasSaved) => {
        const p = `ss_basic_chng_${prefix}`;
        const def = slotDefaults[prefix][idx - 1];
        return {
          chk: hasSaved ? (db_ss[`${p}_dns_${idx}_chk`] === '1') : def.chk,
          typ: String(db_ss[`${p}_net_${idx}_typ`] || def.typ),
          udpOpt: String(db_ss[`${p}_udp_${idx}_opt`] || def.udpOpt),
          udpUsr: String(db_ss[`${p}_udp_${idx}_usr`] || def.udpUsr),
          tcpOpt: String(db_ss[`${p}_tcp_${idx}_opt`] || def.tcpOpt),
          tcpUsr: String(db_ss[`${p}_tcp_${idx}_usr`] || def.tcpUsr),
          dotOpt: String(db_ss[`${p}_dot_${idx}_opt`] || def.dotOpt),
          dotUsr: String(db_ss[`${p}_dot_${idx}_usr`] || def.dotUsr),
        };
      };
      const readGlobalDnsData = (key) => {
        if (w && typeof w[key] !== 'undefined' && w[key]) return w[key];
        try {
          if (key === 'china_dnsData' && typeof china_dnsData !== 'undefined') return china_dnsData;
          if (key === 'trust_dnsData' && typeof trust_dnsData !== 'undefined') return trust_dnsData;
        } catch { /* ignore */ }
        return {};
      };
      return {
        enabled: shellState.enabled,
        ipv6ServiceEnabled: shellState.ipv6ServiceEnabled,
        dnsPlan: String(db_ss.ss_basic_dns_plan || '1'),
        chngStrategy: String(db_ss.ss_basic_chng || '3'),
        smrtStrategy: normalize_smartdns_mode_value(db_ss.ss_basic_smrt || '3'),
        chinaSlots: [readSlot('china', 1, chinaHasSaved), readSlot('china', 2, chinaHasSaved), readSlot('china', 3, chinaHasSaved)],
        trustSlots: [readSlot('trust', 1, trustHasSaved), readSlot('trust', 2, trustHasSaved), readSlot('trust', 3, trustHasSaved)],
        blockResov: db_ss.ss_basic_block_resov === '1',
        dnsHijack: ['0', '1', '2'].includes(String(db_ss.ss_basic_dns_hijack ?? '')) ? String(db_ss.ss_basic_dns_hijack) : '1',
        digOpt: String(db_ss.ss_basic_dig_opt || 'www.google.com'),
        digUsr: String(db_ss.ss_basic_dig_opt_usr || ''),
        customDnsmasq: db_ss.ss_dnsmasq ? Base64.decode(db_ss.ss_dnsmasq) : '',
        wanDns: Object.assign({}, wanDnsAddresses),
        chinaDnsData: readGlobalDnsData('china_dnsData'),
        trustDnsData: readGlobalDnsData('trust_dnsData'),
        smrtChnSaved: Boolean(db_ss.ss_basic_smrt_chn_dns),
        smrtChnSelected: (smartdnsDnsGroups.chn && smartdnsDnsGroups.chn.items) ? smartdnsDnsGroups.chn.items.slice() : [],
        smrtGfwSelected: (smartdnsDnsGroups.gfw && smartdnsDnsGroups.gfw.items) ? smartdnsDnsGroups.gfw.items.slice() : [],
        smrtCustomChn: (smartdnsCustomPools.chn || []).slice(),
        smrtCustomGfw: (smartdnsCustomPools.gfw || []).slice(),
        chngCacheCfg: chinadns_decode_cache_cfg(null, db_ss),
        chngNocache: chinadns_decode_nocache_text(null, db_ss),
        smrtCacheCfg: smartdns_decode_cache_cfg(null, db_ss),
        smrtNocache: smartdns_decode_nocache_text(null, db_ss),
        airportConflicts: shellState.airportConflicts,
      };
    },
    refreshWanDns(readView) {
      const req = typeof readView === 'function'
        ? readView('wan-dns-slots')
        : new Promise((resolve) => {
            w.fssAdminRead('wan-dns-slots', {
              success(text) { try { resolve(JSON.parse(text)); } catch { resolve({}); } },
              error() { resolve({}); },
            });
          });
      return req.then((dns) => {
        wanDnsAddresses = dns && typeof dns === 'object' && !Array.isArray(dns) ? dns : {};
        wanDnsLoaded = true;
        if (!db_ss.ss_basic_smrt_chn_dns) hydrateSmartdnsFromDb();
        return wanDnsAddresses;
      }).catch(() => wanDnsAddresses || {});
    },
    applyDns(payload) {
      return new Promise((resolve) => {
        try {
          const overlay = {
            ss_basic_dns_plan: String(payload.dnsPlan || '1'),
            ss_basic_chng: String(payload.chngStrategy || '3'),
            ss_basic_smrt: String(payload.smrtStrategy || '3'),
            ss_basic_block_resov: payload.blockResov ? '1' : '0',
            ss_basic_dns_hijack: ['0', '1', '2'].includes(String(payload.dnsHijack ?? '')) ? String(payload.dnsHijack) : '1',
            ss_dnsmasq: Base64.encode(String(payload.customDnsmasq || '')),
          };
          const writeSlots = (prefix, arr) => {
            for (let i = 0; i < 3; i++) {
              const s = arr && arr[i];
              if (!s) continue;
              const idx = i + 1;
              const p = `ss_basic_chng_${prefix}`;
              overlay[`${p}_dns_${idx}_chk`] = s.chk ? '1' : '0';
              overlay[`${p}_net_${idx}_typ`] = String(s.typ || 'udp');
              overlay[`${p}_udp_${idx}_opt`] = String(s.udpOpt || '');
              overlay[`${p}_udp_${idx}_usr`] = String(s.udpUsr || '');
              overlay[`${p}_tcp_${idx}_opt`] = String(s.tcpOpt || '');
              overlay[`${p}_tcp_${idx}_usr`] = String(s.tcpUsr || '');
              overlay[`${p}_dot_${idx}_opt`] = String(s.dotOpt || '');
              overlay[`${p}_dot_${idx}_usr`] = String(s.dotUsr || '');
            }
          };
          writeSlots('china', payload.chinaSlots);
          writeSlots('trust', payload.trustSlots);
          if (Array.isArray(payload.smrtChnSelected)) smartdnsDnsGroups.chn = build_smartdns_dns_payload(payload.smrtChnSelected, SMARTDNS_GROUP_LIMIT);
          if (Array.isArray(payload.smrtGfwSelected)) smartdnsDnsGroups.gfw = build_smartdns_dns_payload(payload.smrtGfwSelected, SMARTDNS_GROUP_LIMIT);
          if (Array.isArray(payload.smrtCustomChn)) smartdnsCustomPools.chn = build_smartdns_dns_payload(payload.smrtCustomChn, SMARTDNS_CUSTOM_LIMIT).items;
          if (Array.isArray(payload.smrtCustomGfw)) smartdnsCustomPools.gfw = build_smartdns_dns_payload(payload.smrtCustomGfw, SMARTDNS_CUSTOM_LIMIT).items;
          const ok = save({
            overlay,
            smartdnsGroups: {
              chn: smartdnsDnsGroups.chn.items,
              gfw: smartdnsDnsGroups.gfw.items,
              customChn: smartdnsCustomPools.chn,
              customGfw: smartdnsCustomPools.gfw,
            },
          });
          resolve(ok === false ? { ok: false, message: '配置校验未通过，请检查后重试。' } : { ok: true });
        } catch (e) {
          resolve({ ok: false, message: (e && e.message) || '保存 DNS 配置失败' });
        }
      });
    },
    saveSmartDnsCustomPools(chnPool, gfwPool, chnSel, gfwSel) {
      return new Promise((resolve) => {
        smartdnsCustomPools.chn = build_smartdns_dns_payload(chnPool || [], SMARTDNS_CUSTOM_LIMIT).items;
        smartdnsCustomPools.gfw = build_smartdns_dns_payload(gfwPool || [], SMARTDNS_CUSTOM_LIMIT).items;
        if (Array.isArray(chnSel) && chnSel.length) smartdnsDnsGroups.chn = build_smartdns_dns_payload(chnSel, SMARTDNS_GROUP_LIMIT);
        if (Array.isArray(gfwSel) && gfwSel.length) smartdnsDnsGroups.gfw = build_smartdns_dns_payload(gfwSel, SMARTDNS_GROUP_LIMIT);
        const chnVal = encode_smartdns_payload(smartdnsCustomPools.chn, SMARTDNS_CUSTOM_LIMIT, true);
        const gfwVal = encode_smartdns_payload(smartdnsCustomPools.gfw, SMARTDNS_CUSTOM_LIMIT, true);
        db_ss.ss_basic_smrt_custom_chn = chnVal;
        db_ss.ss_basic_smrt_custom_gfw = gfwVal;
        const rpcId = 1 + Math.floor(Math.random() * 99999999);
        w.fssAdminControl(
          rpcId,
          ['smartdns-custom-save'],
          { ss_basic_smrt_custom_chn: chnVal, ss_basic_smrt_custom_gfw: gfwVal },
          () => resolve({ ok: true }),
          () => { resolve({ ok: false }); return true; }
        );
      });
    },
    restartDnsmasq() {
      db_ss.ss_basic_action = '21';
      push_data('ss_conf.sh', '8', {});
      return Promise.resolve({ ok: true });
    },
    startDnsTest(s, digOpt, digUsr, onChunk) {
      const files = { 1: '/_temp/dns_cdn.txt', 2: '/_temp/dns_cdn_apple.txt', 3: '/_temp/dns_cdn_google.txt', 4: '/_temp/dns_gfwlist.txt', 5: '/_temp/dns_cdn_china.txt', 6: '/_temp/dns_dig_result.txt' };
      const names = { 1: 'dns_cdn', 2: 'dns_cdn_apple', 3: 'dns_cdn_google', 4: 'dns_gfwlist', 5: 'dns_cdn_china', 6: 'dns_dig_result' };
      const testNum = String(s);
      dns_log.ss_basic_logname = names[s] || 'dns_cdn';
      let cancelled = false;
      const pollKey = `vue_dns_log_${s}_${Date.now()}`;
      const handle = {
        cancel() { cancelled = true; clear_text_file_poll_state(pollKey); },
        download() { download_route_file(s === 6 ? 11 : 10); },
      };
      const action = ['dns-test', testNum];
      if (s === 6) {
        const optVal = String(digOpt || 'www.google.com').trim();
        const isCustom = optVal === '99';
        let domain = isCustom ? String(digUsr || '').trim() : optVal;
        if (isCustom) {
          domain = domain.replace(/^https?:\/\//i, '').split(/[\s/?#]/)[0].trim();
        }
        if (!domain) {
          if (typeof onChunk === 'function') onChunk('错误：请选择要测试的域名，或填写自定义域名！', true);
          return handle;
        }
        if (domain.length > 253 || !/^[A-Za-z0-9][A-Za-z0-9._-]*[A-Za-z0-9.]$/.test(domain)) {
          if (typeof onChunk === 'function') onChunk(`错误：自定义域名格式不正确：${domain}`, true);
          return handle;
        }
        db_ss.ss_basic_dig_opt = isCustom ? '99' : domain;
        db_ss.ss_basic_dig_opt_usr = isCustom ? domain : String(digUsr || '');
        action.push(domain, isCustom ? 'custom' : 'preset');
      }
      const startPoll = () => {
        if (cancelled) return;
        poll_text_file({
          key: pollKey,
          reset: true,
          url: files[s] || '/_temp/dns_cdn.txt',
          dataType: 'text',
          onSuccess(resp, state) {
            if (cancelled) return { done: true };
            const done = String(resp || '').indexOf('XU6J03M6') !== -1;
            const clean = String(resp || '').replace(/XU6J03M6/g, '').trim();
            if (typeof onChunk === 'function') onChunk(clean, done);
            if (done) return { done: true };
            note_text_file_poll_progress(state, resp);
            if (state.noChange > 50) { if (typeof onChunk === 'function') onChunk(clean, true); return { done: true }; }
            return { done: false, delay: 450 };
          },
          onError() {
            if (!cancelled && typeof onChunk === 'function') onChunk('暂无日志输出或获取日志失败！', true);
            return { done: true };
          },
        });
      };
      const onStartFail = (msg) => {
        if (!cancelled && typeof onChunk === 'function') {
          onChunk(msg || '发起 DNS 解析测试请求失败，请检查登录状态。', true);
        }
        return true;
      };
      const id = 1 + Math.floor(Math.random() * 99999999);
      if (typeof w.fssAdminControl === 'function') {
        w.fssAdminControl(id, action, null, startPoll, onStartFail);
      } else {
        const $ = jq();
        const params = s === 6 ? [testNum, action[2], action[3]] : [testNum];
        $.ajax({
          type: 'POST',
          contentType: 'application/json',
          cache: false,
          url: '/_api/',
          data: JSON.stringify({ id, method: 'ss_dns_test.sh', params, fields: {} }),
          dataType: 'json',
          success: startPoll,
          error() { onStartFail(); },
        });
      }
      return handle;
    },
    readDnsCache(mode, readView) {
      const view = mode === 'smartdns' ? 'smartdns-cache' : 'chinadns-cache';
      if (typeof readView === 'function') return readView(view).catch(() => ({ running: false, error: true }));
      return new Promise((resolve) => {
        w.fssAdminRead(view, {
          success(text) { try { resolve(JSON.parse(text || '{}')); } catch { resolve({ running: false }); } },
          error() { resolve({ running: false, error: true }); },
        });
      });
    },
    saveDnsCache(mode, cfg, nocacheText) {
      return new Promise((resolve) => {
        const isSmart = mode === 'smartdns';
        const cfgB64 = base64_encode_utf8(JSON.stringify(cfg || {}));
        const ncB64 = nocacheText ? base64_encode_utf8(String(nocacheText)) : '';
        const id = 1 + Math.floor(Math.random() * 99999999);
        const action = isSmart ? 'smartdns-cache-save' : 'chinadns-cache-save';
        const fields = isSmart
          ? { ss_basic_smrt_cache_cfg: cfgB64, ss_basic_smrt_nocache: ncB64 }
          : { ss_basic_chng_cache_cfg: cfgB64, ss_basic_chng_nocache: ncB64 };
        w.fssAdminControl(id, [action], fields, (resp) => {
          const r = String((resp && resp.result) || '');
          if (r.indexOf('ok:') === 0) {
            if (isSmart) { db_ss.ss_basic_smrt_cache_cfg = cfgB64; db_ss.ss_basic_smrt_nocache = ncB64; }
            else { db_ss.ss_basic_chng_cache_cfg = cfgB64; db_ss.ss_basic_chng_nocache = ncB64; }
            notify_vue_nodes_sync(false);
            const label = isSmart ? 'SmartDNS' : 'ChinaDNS-NG';
            resolve({ ok: true, result: r, message: r === 'ok:reloaded' ? `配置已保存，${label} 已短暂重启生效` : `配置已保存，将在启动 ${label} 时生效` });
          } else {
            resolve({ ok: false, message: `保存失败：${r || '请检查运行状态'}` });
          }
        }, (msg) => { resolve({ ok: false, message: msg || '保存请求失败，请检查网络连接' }); return true; });
      });
    },
    actionDnsCache(mode, action, arg) {
      return new Promise((resolve) => {
        const isSmart = mode === 'smartdns';
        const params = isSmart
          ? [action === 'snapshot' ? 'smartdns-cache-snapshot' : 'smartdns-cache-flush']
          : action === 'remove' && arg ? ['chinadns-cache-remove', String(arg)] : ['chinadns-cache-flush'];
        const id = 1 + Math.floor(Math.random() * 99999999);
        w.fssAdminControl(id, params, {}, (resp) => {
          const r = String((resp && resp.result) || '');
          if (r.indexOf('ok:') === 0) {
            const label = isSmart ? 'SmartDNS' : 'ChinaDNS-NG';
            const okMsg = r === 'ok:saved' ? '操作已完成（服务当前未运行）'
              : action === 'snapshot' ? 'SmartDNS 缓存快照导出完成'
              : action === 'remove' ? `已精准移除 ${arg} 的缓存`
              : `${label} 缓存已全部清空`;
            resolve({ ok: true, result: r, message: okMsg });
          } else {
            resolve({ ok: false, message: `操作失败：${r || '请检查服务状态'}` });
          }
        }, (msg) => { resolve({ ok: false, message: msg || '请求失败，请检查登录状态' }); return true; });
      });
    },
    getWblistSnapshot() {
      return {
        enabled: shellState.enabled,
        whiteIp: db_ss.ss_wan_white_ip ? Base64.decode(db_ss.ss_wan_white_ip) : '',
        whiteDomain: db_ss.ss_wan_white_domain ? Base64.decode(db_ss.ss_wan_white_domain) : '',
        blackIp: db_ss.ss_wan_black_ip ? Base64.decode(db_ss.ss_wan_black_ip) : '',
        blackDomain: db_ss.ss_wan_black_domain ? Base64.decode(db_ss.ss_wan_black_domain) : '',
        proxyNewb: db_ss.ss_basic_proxy_newb === '1',
      };
    },
    openWblistTab() {
      return switchTab(4);
    },
    applyWblist(payload) {
      return new Promise((resolve) => {
        const rawWblist = {
          whiteIp: String(payload.whiteIp || ''),
          whiteDomain: String(payload.whiteDomain || ''),
          blackIp: String(payload.blackIp || ''),
          blackDomain: String(payload.blackDomain || ''),
        };
        const err = validateWblistFields(rawWblist);
        if (err) return resolve({ ok: false, message: err });
        const overlay = {
          ss_wan_white_ip: Base64.encode(rawWblist.whiteIp),
          ss_wan_white_domain: Base64.encode(rawWblist.whiteDomain),
          ss_wan_black_ip: Base64.encode(rawWblist.blackIp),
          ss_wan_black_domain: Base64.encode(rawWblist.blackDomain),
        };
        const ok = save({ overlay, rawWblist });
        resolve(ok === false ? { ok: false, message: '黑白名单保存未通过校验' } : { ok: true });
      });
    },
    getUpdateSnapshot() {
      const env = getEnv();
      const fallbackSummary = RULE_SUMMARY_CACHE || {
        date: env.update_gfwlist || '',
        gfwlist: { date: env.update_gfwlist || '', count: parseInt(String(env.gfwlist_numbers || '0').replace(/,/g, ''), 10) || 0 },
        chnlist: { count: parseInt(String(env.chnlist_numbers || '0').replace(/,/g, ''), 10) || 0 },
        chnroute: {
          date: env.update_chnroute || '',
          count: parseInt(String(env.chnroute_numbers || '0').replace(/,/g, ''), 10) || 0,
          count_ip: parseInt(String(env.chnroute_ips || '0').replace(/,/g, ''), 10) || 0,
        },
      };
      return {
        enabled: shellState.enabled,
        pkgType: String(shellState.pkg.type || 'full').toLowerCase(),
        ruleSummary: fallbackSummary,
        ruleSchedule: {
          mode: String(db_ss.ss_basic_rule_update || '0'),
          hour: String(db_ss.ss_basic_rule_update_time || '4'),
          min: String(db_ss.ss_basic_rule_update_min || '0'),
          week: String(db_ss.ss_basic_rule_update_week || '1'),
          day: String(db_ss.ss_basic_rule_update_day || '1'),
          interPre: String(db_ss.ss_basic_rule_update_inter_pre || '3'),
          interHour: String(db_ss.ss_basic_rule_update_inter_hour || '12'),
          interDay: String(db_ss.ss_basic_rule_update_inter_day || '3'),
          custom: String(db_ss.ss_basic_rule_update_custom || ''),
        },
        profiles: subscribeProfilesState.slice(),
      };
    },
    refreshRuleSummary(readView) {
      const req = typeof readView === 'function'
        ? readView('rule-summary')
        : new Promise((resolve, reject) => {
            w.fssAdminRead('rule-summary', {
              success(text) { try { resolve(JSON.parse(text)); } catch (e) { reject(e); } },
              error() { reject(new Error('read_failed')); },
            });
          });
      return req.then((rules) => {
        if (rules && typeof rules === 'object') RULE_SUMMARY_CACHE = rules;
        return rules;
      }).catch(() => RULE_SUMMARY_CACHE);
    },
    saveRuleSchedule(sched) {
      const mode = String(sched.mode || '0');
      let customHours = '';
      if (mode === '5') {
        customHours = normalize_rule_custom_hours(sched.custom);
        if (!customHours) return Promise.resolve({ ok: false, message: '自定义小时格式不正确，请填写 0-23 的数字并用逗号分隔（例如：5,17）。' });
      } else {
        customHours = normalize_rule_custom_hours(sched.custom) || '';
      }
      db_ss.ss_basic_action = '8';
      const dbus_post = {
        ss_basic_rule_update: mode,
        ss_basic_rule_update_time: String(sched.hour || '4'),
        ss_basic_rule_update_min: String(sched.min || '0'),
        ss_basic_rule_update_week: String(sched.week || '1'),
        ss_basic_rule_update_day: String(sched.day || '1'),
        ss_basic_rule_update_inter_pre: String(sched.interPre || '3'),
        ss_basic_rule_update_inter_hour: String(sched.interHour || '12'),
        ss_basic_rule_update_inter_day: String(sched.interDay || '3'),
        ss_basic_rule_update_custom: customHours,
      };
      Object.assign(db_ss, dbus_post);
      push_data('ss_rule_update.sh', 1, dbus_post);
      return Promise.resolve({ ok: true });
    },
    updateRulesNow() {
      db_ss.ss_basic_action = '8';
      push_data('ss_rule_update.sh', 2, {});
      return Promise.resolve({ ok: true });
    },
    startXrayUpdate() {
      db_ss.ss_basic_action = '15';
      push_data('ss_xray.sh', 2, {});
      return Promise.resolve({ ok: true });
    },
    loadSubscriptionProfiles() {
      return new Promise((resolve) => {
        fetch_subscription_profiles_dbus((_ok, items) => {
          enrich_subscription_profiles_airport_dns();
          resolve(Array.isArray(items) ? items.slice() : []);
        });
      });
    },
    resolveProfileAirportDnsId(prof) {
      return resolve_airport_dns_id_for_profile(prof);
    },
    loadAirportDns(readView) {
      const reader = typeof readView === 'function'
        ? readView
        : (w.fssShuntPage && typeof w.fssShuntPage.readJsonView === 'function' ? w.fssShuntPage.readJsonView : null);
      if (reader) {
        return reader('airport-dns');
      }
      return new Promise((resolve, reject) => {
        w.fssAdminRead('airport-dns', {
          success(text) { try { resolve(JSON.parse(text)); } catch (e) { reject(e); } },
          error() { reject(new Error('read_failed')); },
        });
      });
    },
    saveSubscriptionProfile(payload) {
      return new Promise((resolve) => {
        const p = Object.assign({}, payload || {});
        if (!p.id) p.id = generate_subscription_profile_id();
        const orig = subscribeProfileMap[p.id] || null;
        const needRefreshNodes = !!orig && subscription_profile_is_enabled(orig) !== !!p.enabled;
        call_script_api('ss_subscribe_profile.sh', ['save'], { ss_subscribe_profile_payload: base64_encode_utf8(JSON.stringify(p)) }, (ok, _unused, err) => {
          if (!ok) {
            const msg = err === 'FSS_PROFILE_JQ_UNAVAILABLE'
              ? '缺少可用的 jq，请覆盖安装当前平台 fancyss 后重试。'
              : err === 'timeout' ? '等待保存结果超时，请重试。' : '保存订阅配置失败，请检查别名和链接后重试。';
            return resolve({ ok: false, message: msg });
          }
          const merged = Object.assign({}, orig || {}, p, {
            id: p.id,
            node_count: parseInt((orig || {}).node_count || 0, 10) || 0,
            last_ok_ts: (orig || {}).last_ok_ts || 0,
            last_error_ts: (orig || {}).last_error_ts || 0,
            last_error: (orig || {}).last_error || '',
          });
          upsert_subscription_profile_state(merged);
          if (needRefreshNodes) refresh_table();
          resolve({ ok: true, item: merged, items: subscribeProfilesState.slice() });
        }, 30000);
      });
    },
    deleteSubscriptionProfile(profileId) {
      return new Promise((resolve) => {
        call_script_api('ss_subscribe_profile.sh', ['delete'], { ss_subscribe_profile_id: profileId }, (ok) => {
          if (!ok) return resolve({ ok: false, message: '删除订阅配置失败' });
          let tries = 0;
          const waitGone = () => {
            fetch_subscription_profiles_dbus((_fok, items) => {
              const still = items.some((x) => String((x || {}).id || '') === String(profileId || ''));
              if (!still || tries >= 10) {
                refresh_table();
                resolve({ ok: true, items: subscribeProfilesState.slice() });
                return;
              }
              tries++;
              setTimeout(waitGone, 250);
            });
          };
          waitGone();
        });
      });
    },
    _runSubscriptionTaskRaw: runSubscriptionTaskRaw,
    runSubscriptionTask(opts) {
      const action = String(opts.action || '3');
      const title = opts.title || '订阅更新日志';
      db_ss.ss_basic_action = '13';
      if (action === '4') {
        const fields = { ss_base64_links: Base64.encode(encodeURIComponent(String(opts.uriText || ''))) };
        runSubscriptionTaskRaw('4', fields, title, '', true, opts.onLog, opts.onDone);
        return Promise.resolve({ ok: true });
      }
      if (action === '5' && opts.file) {
        const bytes = new Uint8Array(16);
        crypto.getRandomValues(bytes);
        const token = Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
        const name = `fss_import_${token}.yaml`;
        const form = new FormData();
        form.append(name, opts.file, name);
        if (typeof opts.onLog === 'function') opts.onLog('正在上传本地节点文件到路由器…', '上传中…');
        const $ = jq();
        $.ajax({
          url: '/_upload',
          type: 'POST',
          data: form,
          processData: false,
          contentType: false,
          success() { runSubscriptionTaskRaw('5', {}, title, token, true, opts.onLog, opts.onDone); },
          error() {
            if (typeof opts.onLog === 'function') opts.onLog('文件上传失败，请重新选择文件后重试。', '上传失败');
            if (typeof opts.onDone === 'function') opts.onDone(false, '上传失败');
          },
        });
        return Promise.resolve({ ok: true });
      }
      runSubscriptionTaskRaw(action, {}, title, opts.profileId || '', true, opts.onLog, opts.onDone);
      return Promise.resolve({ ok: true });
    },
    loadLog(view, cbs) {
      const viewMap = {
        plugin: { ws: 'log-plugin', empty: '获取插件日志失败！' },
        subscribe: { ws: 'log-subscribe', empty: '暂无订阅日志记录。' },
        xray: { ws: 'log-xray', empty: '暂无 Xray 实时日志。' },
        chinadns: { ws: 'log-chinadns', empty: '暂无 ChinaDNS-NG 实时日志。' },
        'smartdns-audit': { ws: 'log-smartdns-audit', empty: '暂无 SmartDNS 查询日志。' },
        'smartdns-error': { ws: 'log-smartdns-error', empty: '暂无 SmartDNS 错误日志。' },
        vnode: { ws: 'log-vnode', empty: '暂无虚拟节点调度日志。' },
      };
      const meta = viewMap[view] || viewMap.plugin;
      const wsCmd = meta.ws;
      const emptyMsg = meta.empty;
      let cancelled = false;
      let sock = null;
      let openTimer = null;
      const loadHttpFallback = () => {
        if (cancelled) return;
        if (typeof w.fssAdminRead !== 'function') {
          if (!cancelled && cbs && cbs.onError) cbs.onError(emptyMsg);
          return;
        }
        w.fssAdminRead(wsCmd, {
          timeout: 12000,
          silentAuth: true,
          success(resp) {
            if (cancelled) return;
            const clean = String(resp || '').replace(/XU6J03M6/g, '');
            if (cbs && cbs.onReplace) cbs.onReplace(clean);
            if (cbs && cbs.onDone) cbs.onDone(true);
          },
          error() {
            if (!cancelled && cbs && cbs.onError) cbs.onError(emptyMsg);
          },
        });
      };
      const startLoad = () => {
        if (cancelled) return;
        if (is_ws_available() && typeof w.fssAdminSocket === 'function') {
          const lines = [];
          let done = false;
          let opened = false;
          const finishWs = () => {
            if (cancelled || done) return;
            done = true;
            if (openTimer) { clearTimeout(openTimer); openTimer = null; }
            if (cbs && cbs.onReplace) cbs.onReplace(lines.join('\n'));
            if (cbs && cbs.onDone) cbs.onDone(true);
            try { if (sock) sock.close(); } catch {}
          };
          const failWs = () => {
            if (cancelled || done) return;
            done = true;
            if (openTimer) { clearTimeout(openTimer); openTimer = null; }
            if (!opened) mark_ws_unavailable();
            try { if (sock) sock.close(); } catch {}
            if (lines.length) {
              if (cbs && cbs.onReplace) cbs.onReplace(lines.join('\n'));
              if (cbs && cbs.onDone) cbs.onDone(true);
            } else {
              loadHttpFallback();
            }
          };
          try {
            sock = w.fssAdminSocket();
            openTimer = setTimeout(() => { if (!opened) failWs(); }, 2500);
            sock.onopen = () => {
              opened = true;
              if (openTimer) { clearTimeout(openTimer); openTimer = null; }
              if (!cancelled) sock.send(wsCmd); else try { sock.close(); } catch {}
            };
            sock.onmessage = (ev) => {
              if (cancelled || done) return;
              if (ev.data === 'XU6J03M6') {
                finishWs();
              } else {
                lines.push(String(ev.data || ''));
                if (lines.length % 40 === 0 && cbs && cbs.onReplace) cbs.onReplace(lines.join('\n'));
              }
            };
            sock.onend = finishWs;
            sock.onerror = failWs;
            sock.onclose = failWs;
          } catch {
            if (!opened) mark_ws_unavailable();
            loadHttpFallback();
          }
        } else {
          loadHttpFallback();
        }
      };
      if (ws_probe_pending) {
        wait_ws_probe_ready(2000).then(startLoad);
      } else {
        startLoad();
      }
      return () => {
        cancelled = true;
        if (openTimer) { clearTimeout(openTimer); openTimer = null; }
        if (sock) { sock.onopen = sock.onmessage = sock.onend = sock.onerror = sock.onclose = null; try { sock.close(); } catch {} sock = null; }
      };
    },
    async getRuntimeLogStatus(readFn) {
      const parseSafe = (raw) => {
        if (!raw) return null;
        if (typeof raw === 'object') return raw;
        try { return JSON.parse(String(raw)); } catch { return null; }
      };
      if (typeof readFn === 'function') {
        try {
          const data = await readFn('log-runtime-status');
          const parsed = parseSafe(data);
          if (parsed) return parsed;
        } catch {}
      }
      if (typeof w.fssAdminRead === 'function') {
        return new Promise((resolve) => {
          w.fssAdminRead('log-runtime-status', {
            timeout: 8000,
            silentAuth: true,
            success(raw) { resolve(parseSafe(raw)); },
            error() { resolve(null); },
          });
        });
      }
      return null;
    },
    enableRuntimeLog(target, opts = {}) {
      return new Promise((resolve) => {
        if (typeof w.fssAdminRequest !== 'function') {
          resolve({ ok: false, message: '管理通道未就绪' });
          return;
        }
        const ttl = ['5', '10', '15', '30'].includes(String(opts.ttlMin || '10')) ? String(opts.ttlMin || '10') : '10';
        let params;
        if (target === 'xray') {
          const level = opts.level === 'warning' ? 'warning' : 'info';
          params = ['run', 'runtime-log-enable', 'xray', level, ttl];
        } else if (target === 'chinadns') {
          params = ['run', 'runtime-log-enable', 'chinadns', ttl];
        } else {
          resolve({ ok: false, message: '不支持的实时日志类型' });
          return;
        }
        const id = 1 + Math.floor(Math.random() * 99999999);
        w.fssAdminRequest(
          id,
          params,
          (reply) => {
            if (reply && String(reply.result) === String(id)) {
              resolve({ ok: true });
            } else {
              resolve({ ok: false, message: '开启实时日志失败，请确认对应服务正在运行' });
            }
          },
          () => resolve({ ok: false, message: '开启实时日志请求失败' })
        );
      });
    },
    disableRuntimeLog(target) {
      return new Promise((resolve) => {
        if (typeof w.fssAdminRequest !== 'function') {
          resolve({ ok: false, message: '管理通道未就绪' });
          return;
        }
        if (target !== 'xray' && target !== 'chinadns') {
          resolve({ ok: false, message: '不支持的实时日志类型' });
          return;
        }
        const id = 1 + Math.floor(Math.random() * 99999999);
        w.fssAdminRequest(
          id,
          ['run', 'runtime-log-disable', target],
          (reply) => {
            if (reply && String(reply.result) === String(id)) resolve({ ok: true });
            else resolve({ ok: false, message: '关闭实时日志失败' });
          },
          () => resolve({ ok: false, message: '关闭实时日志请求失败' })
        );
      });
    },
    clearRuntimeLog(kind) {
      return new Promise((resolve) => {
        if (typeof w.fssAdminRequest !== 'function') {
          resolve({ ok: false, message: '管理通道未就绪' });
          return;
        }
        const allowed = ['xray', 'chinadns', 'smartdns-audit', 'smartdns-error', 'vnode'];
        if (!allowed.includes(String(kind || ''))) {
          resolve({ ok: false, message: '不支持清空此日志' });
          return;
        }
        const id = 1 + Math.floor(Math.random() * 99999999);
        w.fssAdminRequest(
          id,
          ['run', 'runtime-log-clear', String(kind)],
          (reply) => {
            if (reply && String(reply.result) === String(id)) resolve({ ok: true });
            else resolve({ ok: false, message: '清空日志失败' });
          },
          () => resolve({ ok: false, message: '清空日志请求失败' })
        );
      });
    },
    setVNodeLogMode(mode) {
      return new Promise((resolve) => {
        if (typeof w.fssAdminRequest !== 'function') {
          resolve({ ok: false, message: '管理通道未就绪' });
          return;
        }
        const m = String(mode);
        if (m !== '0' && m !== '1' && m !== '2') {
          resolve({ ok: false, message: '不支持的日志档位' });
          return;
        }
        const id = 1 + Math.floor(Math.random() * 99999999);
        w.fssAdminRequest(
          id,
          ['run', 'runtime-vnode-log-mode', m],
          (reply) => {
            if (reply && String(reply.result) === String(id)) resolve({ ok: true });
            else resolve({ ok: false, message: '保存虚拟节点日志档位失败' });
          },
          () => resolve({ ok: false, message: '保存虚拟节点日志档位请求失败' })
        );
      });
    },
    getAddonsSnapshot() {
      return {
        enabled: shellState.enabled,
        mode: String(db_ss.ss_basic_mode || '7'),
        routerDomains: db_ss.ss_basic_router_domains ? Base64.decode(db_ss.ss_basic_router_domains) : '',
        sniffExclude: db_ss.ss_basic_sniff_exclude ? Base64.decode(db_ss.ss_basic_sniff_exclude) : '',
        savedSniffOverride: db_ss.ss_basic_sniff_override !== '0',
        lanIp: String(getEnv().lan_ipaddr || (typeof window !== 'undefined' && window.location ? window.location.hostname : '') || '192.168.50.1'),
        localSocks: {
          enabled: db_ss.ss_basic_lsocks_enable === '1',
          port: String(db_ss.ss_basic_lsocks_port || '10808'),
          scope: db_ss.ss_basic_lsocks_scope === 'wan' ? 'wan' : 'lan',
          mode: db_ss.ss_basic_lsocks_mode === 'direct' ? 'direct' : 'proxy',
          user: String(db_ss.ss_basic_lsocks_user || ''),
          pass: db_ss.ss_basic_lsocks_pass ? Base64.decode(db_ss.ss_basic_lsocks_pass) : '',
          activePort: String(db_ss.ss_basic_lsocks_active_port || ''),
        },
        reboot: {
          mode: String(db_ss.ss_reboot_check || '0'),
          week: String(db_ss.ss_basic_week || '1'),
          day: String(db_ss.ss_basic_day || '1'),
          interPre: String(db_ss.ss_basic_inter_pre || '1'),
          interMin: String(db_ss.ss_basic_inter_min || '10'),
          interHour: String(db_ss.ss_basic_inter_hour || '1'),
          interDay: String(db_ss.ss_basic_inter_day || '1'),
          custom: db_ss.ss_basic_custom ? Base64.decode(db_ss.ss_basic_custom) : '',
          hour: String(db_ss.ss_basic_time_hour || '0'),
          min: String(db_ss.ss_basic_time_min || '0'),
        },
        uiPrefs: {
          row: String(db_ss.ss_basic_row || '16'),
          nodeCards: db_ss.ss_basic_node_cards !== '0',
          defaultTab: normalizeDefaultTab(db_ss.ss_basic_tablet),
          defaultNodesTab: db_ss.ss_basic_tablet === '1',
          hideServer: db_ss.ss_basic_noserver === '1',
          heroTheme: normalizeHeroTheme(db_ss.ss_basic_hero_theme),
        },
        behavior: {
          proxyIpv6: db_ss.ss_basic_proxy_ipv6 === '1',
          routerProxy: db_ss.ss_basic_router_proxy !== '0',
          sniffOverride: db_ss.ss_basic_sniff_override !== '0',
          nodeIpv4Only: db_ss.ss_basic_node_ipv4_only === '1',
          proxyNewb: db_ss.ss_basic_proxy_newb !== '0',
          noNetCheck: db_ss.ss_basic_nonetcheck !== '0',
          noChnIpCheck: db_ss.ss_basic_nochnipcheck !== '0',
          noFrnIpCheck: db_ss.ss_basic_nofrnipcheck === '1',
          proxyProbeMode: ['0', '1', '2'].includes(String(db_ss.ss_basic_proxy_probe_mode || '0'))
            ? String(db_ss.ss_basic_proxy_probe_mode || '0')
            : '0',
        },
      };
    },
    exportBackup(kind) {
      return new Promise((resolve) => {
        download_route_file(kind === 'legacy' ? 1 : 12, (ok, message) =>
          resolve(ok === false ? { ok: false, message: message || '导出配置失败，请查看日志后重试' } : { ok: true })
        );
      });
    },
    packPlugin() {
      return new Promise((resolve) => {
        download_route_file(2, (ok, message) =>
          resolve(ok === false ? { ok: false, message: message || '插件打包失败，请查看日志后重试' } : { ok: true })
        );
      });
    },
    restoreBackupFile(file, kind) {
      return new Promise((resolve) => {
        if (!file) return resolve({ ok: false, message: '未选择备份文件' });
        const key = kind === 'sh' ? 'ssconf_backup.sh' : 'ssconf_backup.json';
        db_ss.ss_basic_action = '9';
        const formData = new FormData();
        formData.append(key, file);
        const $ = jq();
        $.ajax({
          url: '/_upload',
          type: 'POST',
          cache: false,
          data: formData,
          processData: false,
          contentType: false,
          complete(res) {
            if (res && res.status === 200) {
              push_data('ss_conf.sh', '4', {});
              resolve({ ok: true, message: '备份文件上传完成，正在执行配置恢复' });
            } else {
              resolve({ ok: false, message: '备份文件上传失败，请检查连接后重试' });
            }
          },
        });
      });
    },
    resetAllConfig() {
      db_ss.ss_basic_action = '10';
      push_data('ss_conf.sh', '3', {});
      return Promise.resolve({ ok: true });
    },
    saveRebootCron(sched) {
      db_ss.ss_basic_action = '16';
      const customRaw = String(sched.custom || '');
      const dbus_post = {
        ss_reboot_check: String(sched.mode || '0'),
        ss_basic_week: String(sched.week || '1'),
        ss_basic_day: String(sched.day || '1'),
        ss_basic_inter_min: String(sched.interMin || '10'),
        ss_basic_inter_hour: String(sched.interHour || '1'),
        ss_basic_inter_day: String(sched.interDay || '1'),
        ss_basic_inter_pre: String(sched.interPre || '1'),
        ss_basic_custom: customRaw ? Base64.encode(customRaw) : '',
        ss_basic_time_hour: String(sched.hour || '0'),
        ss_basic_time_min: String(sched.min || '0'),
      };
      Object.assign(db_ss, dbus_post);
      push_data('ss_reboot_job.sh', 1, dbus_post);
      return Promise.resolve({ ok: true });
    },
    saveAddonsUiPref(dbusKey, val) {
      return new Promise((resolve) => {
        const allowed = { ss_basic_row: 1, ss_basic_node_cards: 1, ss_basic_tablet: 1, ss_basic_noserver: 1, ss_basic_hero_theme: 1 };
        if (!allowed[dbusKey]) return resolve({ ok: false, message: '不支持的配置项' });
        const strVal = dbusKey === 'ss_basic_hero_theme'
          ? normalizeHeroTheme(val)
          : (dbusKey === 'ss_basic_tablet' ? normalizeDefaultTab(val) : String(val == null ? '' : val));
        db_ss[dbusKey] = strVal;
        if (dbusKey === 'ss_basic_hero_theme') {
          shellState.uptime.heroTheme = strVal;
        }
        const id = 1 + Math.floor(Math.random() * 99999999);
        const onOk = () => { notify_vue_nodes_sync(true); resolve({ ok: true }); };
        const onErr = (msg) => { resolve({ ok: false, message: msg || '保存界面偏好失败，请检查登录状态' }); return true; };
        if (typeof w.fssAdminControl === 'function') {
          w.fssAdminControl(id, ['ui-pref-save'], { [dbusKey]: strVal }, onOk, onErr);
          return;
        }
        const $ = jq();
        $.ajax({
          type: 'POST',
          contentType: 'application/json',
          cache: false,
          url: '/_api/',
          data: JSON.stringify({ id, method: 'dummy_script.sh', params: [], fields: { [dbusKey]: strVal } }),
          dataType: 'json',
          success: onOk,
          error() { onErr(''); },
        });
      });
    },
    applyAddons(beh) {
      return new Promise((resolve) => {
        const overlay = {
          ss_basic_proxy_ipv6: beh.proxyIpv6 ? '1' : '0',
          ss_basic_router_proxy: beh.routerProxy !== false ? '1' : '0',
          ss_basic_sniff_override: beh.sniffOverride !== false ? '1' : '0',
          ss_basic_node_ipv4_only: beh.nodeIpv4Only ? '1' : '0',
          ss_basic_proxy_newb: beh.proxyNewb ? '1' : '0',
          ss_basic_nonetcheck: beh.noNetCheck ? '1' : '0',
          ss_basic_nochnipcheck: beh.noChnIpCheck ? '1' : '0',
          ss_basic_nofrnipcheck: beh.noFrnIpCheck ? '1' : '0',
          ss_basic_proxy_probe_mode: ['0', '1', '2'].includes(String(beh.proxyProbeMode || '0'))
            ? String(beh.proxyProbeMode || '0')
            : '0',
        };
        const ok = save({ overlay });
        resolve(ok === false ? { ok: false, message: '配置校验未通过，请检查后重试' } : { ok: true });
      });
    },
    saveRouterProxyDomains(domainsText) {
      return new Promise((resolve) => {
        const b64 = domainsText ? base64_encode_utf8(String(domainsText)) : '';
        const id = 1 + Math.floor(Math.random() * 99999999);
        w.fssAdminControl(id, ['router-proxy-save'], { ss_basic_router_domains: b64 }, (resp) => {
          const r = String((resp && resp.result) || '');
          if (r.indexOf('ok:') === 0) {
            db_ss.ss_basic_router_domains = b64;
            notify_vue_nodes_sync(false);
            resolve({
              ok: true,
              result: r,
              message: r === 'ok:reloaded'
                ? '本机代理域名已保存，分流 DNS 已热重载生效'
                : '本机代理域名已保存，将在启动插件或开启本机代理后生效',
            });
          } else {
            resolve({ ok: false, message: `保存失败：${r || '请检查运行状态'}` });
          }
        }, (msg) => { resolve({ ok: false, message: msg || '请求超时或网络异常，请检查登录状态' }); return true; });
      });
    },
    saveSniffExcludeDomains(domainsText) {
      return new Promise((resolve) => {
        const b64 = domainsText ? base64_encode_utf8(String(domainsText)) : '';
        if (shellState.enabled && db_ss.ss_basic_sniff_override !== '0') {
          const ok = save({ overlay: { ss_basic_sniff_exclude: b64 } });
          if (ok === false) {
            resolve({ ok: false, message: '配置校验未通过或当前正在应用其他变更，请稍后重试' });
          } else {
            db_ss.ss_basic_sniff_exclude = b64;
            notify_vue_nodes_sync(false);
            resolve({ ok: true, result: 'ok:applying', message: '排除域名已提交，正在受控重启 Xray 使其生效' });
          }
          return;
        }
        const id = 1 + Math.floor(Math.random() * 99999999);
        w.fssAdminControl(id, ['sniff-exclude-save'], { ss_basic_sniff_exclude: b64 }, (resp) => {
          const r = String((resp && resp.result) || '');
          if (r.indexOf('ok:') === 0) {
            db_ss.ss_basic_sniff_exclude = b64;
            notify_vue_nodes_sync(false);
            resolve({
              ok: true,
              result: 'ok:saved',
              message: '域名覆写排除名单已保存，将在开启插件与域名覆写后生效',
            });
          } else {
            resolve({ ok: false, message: `保存失败：${r || '请检查运行状态'}` });
          }
        }, (msg) => { resolve({ ok: false, message: msg || '请求超时或网络异常，请检查登录状态' }); return true; });
      });
    },
    saveLocalSocks(cfg) {
      return new Promise((resolve) => {
        const c = cfg && typeof cfg === 'object' ? cfg : {};
        const en = c.enabled ? '1' : '0';
        const portNum = Math.floor(Number(String(c.port ?? '10808').trim()));
        const portStr = Number.isFinite(portNum) && portNum >= 1024 && portNum <= 65535 ? String(portNum) : '';
        const scope = c.scope === 'wan' ? 'wan' : 'lan';
        const mode = c.mode === 'direct' ? 'direct' : 'proxy';
        const user = String(c.user || '').replace(/[\r\n\t]/g, '');
        const passRaw = String(c.pass || '').replace(/[\r\n]/g, '');
        if (en === '1') {
          if (!portStr) {
            resolve({ ok: false, message: '监听端口须为 1024–65535 之间的整数' });
            return;
          }
          if (user.length > 128 || passRaw.length > 128) {
            resolve({ ok: false, message: '账号或密码长度不能超过 128 个字符' });
            return;
          }
          if (scope === 'wan' && (!user || !passRaw)) {
            resolve({ ok: false, message: '监听范围包含 WAN 时必须同时设置账号和密码' });
            return;
          }
          if (Boolean(user) !== Boolean(passRaw)) {
            resolve({ ok: false, message: '账号和密码需要同时填写，或同时留空' });
            return;
          }
        }
        const passB64 = passRaw ? base64_encode_utf8(passRaw) : '';
        const fields = {
          ss_basic_lsocks_enable: en,
          ss_basic_lsocks_port: portStr || '10808',
          ss_basic_lsocks_scope: scope,
          ss_basic_lsocks_mode: mode,
          ss_basic_lsocks_user: user,
          ss_basic_lsocks_pass: passB64,
        };
        const wasEnabled = db_ss.ss_basic_lsocks_enable === '1';
        if (shellState.enabled && (wasEnabled || en === '1')) {
          const ok = save({ overlay: fields });
          if (ok === false) {
            resolve({ ok: false, message: '配置校验未通过或当前正在应用其他变更，请稍后重试' });
          } else {
            Object.assign(db_ss, fields);
            notify_vue_nodes_sync(false);
            resolve({ ok: true, result: 'ok:applying', message: '本机 SOCKS5 配置已提交应用' });
          }
          return;
        }
        const id = 1 + Math.floor(Math.random() * 99999999);
        w.fssAdminControl(id, ['local-socks-save'], fields, (resp) => {
          const r = String((resp && resp.result) || '');
          if (r.indexOf('ok:') === 0) {
            Object.assign(db_ss, fields);
            notify_vue_nodes_sync(false);
            resolve({
              ok: true,
              result: 'ok:saved',
              message: en === '1' ? '本机 SOCKS5 配置已保存，将在启动插件后生效' : '本机 SOCKS5 配置已保存',
            });
          } else {
            resolve({ ok: false, message: `保存失败：${r || '请检查运行状态'}` });
          }
        }, (msg) => { resolve({ ok: false, message: msg || '请求超时或网络异常，请检查登录状态' }); return true; });
      });
    },
  };
}

// ============================================================================
// Lifecycle & Global Exports
// ============================================================================

function stopAllLiveSockets() {
  stop_front_status_runtime();
  stopSuspendPoll();
  close_latency_ws(false);
  close_single_latency_ws();
  if (procStatusWs) { try { procStatusWs.close(); } catch {} procStatusWs = null; }
}

export function initFssRuntime() {
  if (runtimeInitialized) return;
  runtimeInitialized = true;

  sync_pkg_runtime_meta();

  // Bind global compatibility surface for ss-admin.js, ss-shunt-page.js, and existing Vue tabs
  w.E = E;
  w.Base64 = Base64;
  w.base64_encode_utf8 = base64_encode_utf8;
  w.base64_decode_utf8 = base64_decode_utf8;
  w.htmlEscape = htmlEscape;
  w.downloadNodeJson = downloadNodeJson;
  w.FssUi = fssUi;
  w.is_ws_available = is_ws_available;
  w.__fssMarkWsUnavailable = mark_ws_unavailable;
  w.__fssWaitWsProbe = wait_ws_probe_ready;
  w.get_dbus_data = get_dbus_data;
  w.refresh_dbss = refresh_dbss;
  w.refresh_table = refresh_table;
  w.save = save;
  w.push_data = push_data;
  w.showSSLoadingBar = showSSLoadingBar;
  w.hideSSLoadingBar = hideSSLoadingBar;
  w.dismiss_loading_bar_without_refresh = dismiss_loading_bar_without_refresh;
  w.count_down_close = count_down_close;
  w.get_realtime_log = get_realtime_log;
  w.get_proc_status = get_proc_status;
  w.close_proc_status = close_proc_status;
  w.download_route_file = download_route_file;
  w.update_ss = update_ss;
  w.reload_Soft_Center = () => { location.href = '/Module_Softcenter.asp'; };

  // Node & Account callbacks used by ss-shunt-page.js buildNodesHost()
  w.fssPagesHostBridge = buildPagesHostBridge();
  w.fssGetAccountHostSnapshot = getAccountHostSnapshot;
  w.fssGetNodesHostSnapshot = getNodesHostSnapshot;
  w.fssGetNodeEditorData = getNodeEditorData;
  w.fssGetNodeQrData = getNodeQrData;
  w.fssSaveNodeFromVue = saveNodeFromVue;
  w.fssGetChainCandidatesForVue = getChainCandidatesForVue;

  w.fssSyncCurrentMainNodeFromVue = (id) => {
    const sid = resolve_node_id(String(id || ''), true);
    if (!sid) return;
    db_fss.fss_node_current = sid;
    db_ss.ssconf_basic_node = sid;
    const ident = get_node_identity(sid);
    if (ident) db_fss.fss_node_current_identity = ident;
    db_fss.fss_data_main_group = 'main';
    shellState.selectedNodeId = sid;
    notify_vue_nodes_sync(true);
  };
  w.fssSelectAccountNodeFromVue = (id) => {
    const sid = resolve_node_id(String(id || ''), true);
    if (!sid) return;
    if (shellState.mode === '7' && !is_shunt_supported_node(sid)) {
      show_shunt_node_block_dialog(sid);
      return;
    }
    shellState.selectedNodeId = sid;
    notify_vue_nodes_sync(true);
  };
  w.fssSelectAccountModeFromVue = (mode) => {
    const m = String(mode || '7');
    const sid = resolve_node_id(shellState.selectedNodeId, true);
    if (m === '7' && sid && !is_shunt_supported_node(sid)) {
      show_shunt_node_block_dialog(sid);
      return;
    }
    shellState.mode = m;
    notify_vue_nodes_sync(true);
  };
  w.fssApplyAccountFromVue = (payload) =>
    new Promise((resolve) => {
      try {
        const nodeId = resolve_node_id(String((payload && payload.nodeId) || shellState.selectedNodeId || ''), true);
        if (nodeId) shellState.selectedNodeId = nodeId;
        if (payload && payload.mode) shellState.mode = String(payload.mode);
        const ok = save({
          nodeId,
          mode: payload && payload.mode ? String(payload.mode) : shellState.mode,
          accountPayload: payload || null,
        });
        resolve(ok === false ? { ok: false, error: '配置未通过校验' } : { ok: true });
      } catch (e) {
        resolve({ ok: false, error: (e && e.message) || '保存帐号设置失败' });
      }
    });

  w.select_node_card = (id) => {
    const sid = resolve_node_id(String(id || ''), true);
    if (!sid) return;
    if (get_chain_broken_message(sid)) { show_shunt_node_block_dialog(sid); return; }
    const cfgErr = get_node_cfg_err_info(sid, confs[sid]);
    if (cfgErr) { show_cfg_err_block_dialog(sid, cfgErr); return; }
    if (shellState.mode === '7' && !is_shunt_supported_node(sid)) { show_shunt_node_block_dialog(sid); return; }
    shellState.selectedNodeId = sid;
    notify_vue_nodes_sync(true);
  };
  w.select_default_node = (o) => {
    if (o === 1) {
      shellState.selectedNodeId = get_saved_current_node_id();
      shellState.enabled = db_ss.ss_basic_enable === '1';
      notify_vue_nodes_sync(true);
    }
  };
  w.fssDeleteNodeById = (id) => enqueue_schema2_node_delete(String(id || ''));
  w.fssBatchDeleteNodes = (ids) => {
    if (!Array.isArray(ids) || !ids.length) return;
    ids.forEach((id) => enqueue_schema2_node_delete(String(id || '')));
  };
  w.fssSaveNodeOrder = (order) => {
    if (get_node_storage_schema() !== 2 || !Array.isArray(order) || !order.length) return;
    const clean = order.map((x) => String(x || '')).filter(Boolean);
    const fields = compfilter(db_ss, { ss_basic_node_card_order: clean.join(',') });
    db_ss.ss_basic_node_card_order = clean.join(',');
    notify_vue_nodes_sync(true);
    if (!Object.keys(fields).length) return;
    const id = 1 + Math.floor(Math.random() * 99999999);
    if (typeof w.fssAdminControl === 'function') {
      w.fssAdminControl(id, ['node-order-save'], fields, () => {}, () => {
        fssUi.msg('卡片顺序保存失败，请刷新后重试', { tone: 'danger' });
        return true;
      });
      return;
    }
    const $ = jq();
    $.ajax({
      type: 'POST',
      contentType: 'application/json',
      cache: false,
      url: '/_api/',
      data: JSON.stringify({ id, method: 'dummy_script.sh', params: [], fields }),
      dataType: 'json',
      error() { fssUi.msg('卡片顺序保存失败，请刷新后重试', { tone: 'danger' }); },
    });
  };
  w.fssSyncSubscribeSection = (profileId) => {
    const pid = trimStr(profileId);
    db_ss.ss_basic_action = '13';
    pushSubscriptionWithModal('3', {}, pid ? '单订阅同步日志' : '订阅更新日志', pid, true);
  };
  w.get_online_nodes = (action) => {
    if (action == 0 || action == 1) {
      fssUi.confirm(
        '删除节点确认',
        action == 0 ? '确定删除全部节点吗？删除操作无法撤销。' : '确定删除订阅节点吗？删除操作无法撤销。',
        { tone: 'danger', confirmText: '确认删除' }
      ).then((ok) => {
        if (ok) pushSubscriptionWithModal(String(action), {}, '清理节点日志', '', true);
      });
    } else {
      pushSubscriptionWithModal(String(action || '3'), {}, '订阅更新日志', '', true);
    }
  };
  w.test_latency_single = test_latency_single;
  w.test_latency_group = test_latency_group;
  w.test_latency_now = test_latency_now;
  w.stop_latency_batch = stop_latency_batch;
  w.clear_latency_cache = clear_latency_cache;
  w.enable_latency_feature = () => test_latency_now(2);
  w.open_latency_sett = () => fssUi.openLatencySettings();
  w.save_latency_sett = save_latency_sett;
  w.fssSwitchTab = switchTab;
  w.FssRuntime = {
    shellState,
    switchTab,
    toggleMasterEnable,
    restartPlugin,
    syncUptimeSeconds,
    syncHostRuntimeState,
    refreshHostRuntimeState,
    save,
    get_dbus_data,
    refresh_dbss,
    update_ss,
    check_plugin_update,
    save_update_settings,
    get_proc_status,
    close_proc_status,
    load_proc_status_net,
    run_proc_status_probe,
    refresh_proc_status,
    save_status_settings,
    save_latency_sett,
    get_local_nodes_for_cn_picker,
    save_cn_nodes,
    download_route_file,
    openHelp: () => fssUi.openHelp(),
  };

  if (!runtimeLiveBound && typeof document !== 'undefined') {
    runtimeLiveBound = true;
    document.addEventListener('visibilitychange', () => {
      if (document.hidden) {
        if (db_ss.ss_basic_status_bg !== '1') {
          stop_front_status_runtime();
        }
        stopSuspendPoll();
        close_latency_ws(false);
        close_single_latency_ws();
      } else {
        if (db_ss.ss_basic_enable === '1') {
          if (shellState.runtime.state === 'suspended') {
            refreshHostRuntimeState();
            startSuspendPoll();
          } else {
            sync_status_polling_after_dbus_refresh();
          }
        }
        if (shellState.activeTab === 1 && is_latency_feature_enabled()) {
          if (batch_test_running) {
            if (!start_latency_ws(2)) {
              batchLatencyPollSeq += 1;
              get_latency_data(2, batchLatencyPollSeq);
            }
          } else if (shellState.ready) {
            maybe_start_node_latency_auto_refresh();
          } else {
            load_latency_cache();
          }
        }
      }
    });
    w.addEventListener('pagehide', stopAllLiveSockets);
    w.addEventListener('beforeunload', stopAllLiveSockets);
  }

  // Kick off WS probe + DBus load in parallel (sync_status_polling_after_dbus_refresh starts status automatically)
  try_ws_connect(true);
  get_dbus_data((ok) => {
    if (ok) {
      check_node_migration_notice();
    }
  });
}

export {
  LATENCY_FOREIGN_URLS,
  LATENCY_CHINA_URLS,
  SMARTDNS_CACHE_DEFAULTS,
  CHINADNS_CACHE_DEFAULTS,
};
