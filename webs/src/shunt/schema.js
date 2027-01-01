// Canonical data model, strict validators, conflict analyzer, rule diagnostics,
// Tier 0-4 apply planner, reference back-query, and accurate traffic tracer for
// /koolshare/configs/fancyss/shunt_profiles.json (Schema v2, fancyss 3.6.12).

import { createPresetCatalog } from './presets.js';
import { stable, nodeEvidence, planContextKey, previewToken } from './planContext.js';

export { planContextKey };
export const SCHEMA_VERSION = 2;

export const MODE_LABELS = {
  0: '不通过代理',
  1: 'GFWList 模式',
  2: '大陆白名单',
  3: '游戏模式',
  5: '全局模式',
  6: '回国模式',
  7: 'Xray 分流',
};

// The same device can switch between kernel-only and per-device Xray policy.
const DEVICE_MODES = [
  { value: 0, tone: 'direct', badge: '直连', subtitle: '所有流量直连，跳过后续设备规则。' },
  { value: 1, tone: 'kernel', shortLabel: 'GFWList', badge: '按名单', subtitle: '主要代理 GFWList 和黑名单目标。' },
  { value: 2, tone: 'kernel', badge: '日常上网', subtitle: '大陆 IP 通常直连，海外和黑名单走代理。' },
  { value: 3, tone: 'kernel', badge: '游戏联机', subtitle: '大陆白名单分流，建议全端口并启用 UDP。' },
  { value: 5, tone: 'all', badge: '全量', subtitle: '除系统豁免和白名单外，全部交给代理。' },
  { value: 6, tone: 'kernel', badge: '境外使用', subtitle: '在境外使用国内节点访问国内服务。' },
  { value: 7, tone: 'xray', badge: '专属规则', subtitle: '按本设备的专属规则选择出口。' },
].map(item => ({ ...item, label: MODE_LABELS[item.value] }));

export function kernelModeOptions(mainMode, { remaining } = {}) {
  const follow = {
    label: `跟随主模式（${MODE_LABELS[mainMode]}）`, shortLabel: '跟随主模式',
    tone: 'kernel', badge: '随主模式切换',
  };
  if (remaining) return [
    { ...follow, value: 'follow', subtitle: '未匹配的设备沿用主模式，端口可单独设置。' },
    {
      ...DEVICE_MODES[0], disabled: false,
      subtitle: '未匹配的设备全部直连，代理设置暂不生效。',
    },
  ];
  // 回国模式（mode 6）暂未完成全链路验证，前端入口暂隐并列入 future todo
  return DEVICE_MODES.filter((item) => item.value !== 6);
}

export function getProxyCoreLabel(node, mainMode = 7) {
  if (Number(mainMode) === 7) return 'Xray 代理';
  const t = Number(node?.type);
  switch (t) {
    case 0: return 'SS 代理';
    case 1: return 'SSR 代理';
    case 3: return 'V2Ray 代理';
    case 4: return 'Xray 代理';
    case 5: return 'Trojan 代理';
    case 6: return 'NaïveProxy 代理';
    case 7: return 'TUIC 代理';
    case 8: return 'Hysteria2 代理';
    case 9: return 'AnyTLS 代理';
    case 10: return '链式代理';
    case 11: return 'Mieru 代理';
    default:
      return node?.typeName ? `${node.typeName} 代理` : '代理核心';
  }
}

export const PORT_PRESETS = [
  { value: 'common', shortLabel: '常用 TCP 端口', label: '常用端口 (22,80,443,8080,8443)', ports: '22,80,443,8080,8443' },
  { value: 'all', shortLabel: '全部 TCP 端口', label: '全部端口 (all)', ports: 'all' },
  { value: 'web', shortLabel: '网页端口 (80,443)', label: '网页端口 (80,443)', ports: '80,443' },
  { value: '443', shortLabel: '仅 HTTPS (443)', label: '仅 HTTPS (443)', ports: '443' },
  { value: 'custom', shortLabel: '自定义 TCP 端口', label: '自定义端口', ports: '' },
];

export const RULE_PORT_PRESETS = [
  { value: '', label: '全部端口' },
  { value: '80,443', label: '80,443' },
  { value: '443', label: '443' },
  { value: '22,80,443,8080,8443', label: '常用端口' },
  { value: '50000-65535', label: '高端口 (50000-65535)' },
];

export const PROTOCOL_OPTIONS = [
  { value: 'bittorrent', label: 'BitTorrent (BT / P2P)' },
  { value: 'quic', label: 'QUIC (HTTP/3)' },
  { value: 'tls', label: 'TLS' },
  { value: 'http', label: 'HTTP' },
];

export const NETWORK_OPTIONS = [
  { value: 'tcp,udp', label: 'TCP + UDP' },
  { value: 'tcp', label: '仅 TCP' },
  { value: 'udp', label: '仅 UDP' },
];

export const MATCH_MODE_LABELS = {
  ip: 'IPv4 / CIDR',
  ip_mac: 'IP + MAC',
  mac: '仅 MAC',
};

export const INGRESS_MODES = [
  {
    value: 'chnroute',
    label: '大陆白名单引流',
    shortLabel: '大陆白名单',
    badge: '默认 · 均衡',
    tone: 'chnroute',
    subtitle: '大陆 IP 通常直连，其他目标交给 Xray。',
  },
  {
    value: 'on_demand',
    label: '按需引流',
    shortLabel: '按需引流',
    badge: '共享候选 · 轻量',
    tone: 'on_demand',
    subtitle: '共享候选 IP 和黑名单目标进入 Xray。',
  },
  {
    value: 'all',
    label: '全局引流',
    shortLabel: '全局引流',
    badge: '极客 · 高开销',
    tone: 'all',
    subtitle: '国内外都进 Xray，国内直连需另设规则。',
  },
];

export function normalizeIngressMode(mode) {
  const s = String(mode || '').trim().toLowerCase();
  if (s === 'on_demand' || s === 'ondemand' || s === 'gfwlist' || s === '1') return 'on_demand';
  if (s === 'all' || s === 'global' || s === '5') return 'all';
  return 'chnroute';
}

export function getIngressModeInfo(mode) {
  const norm = normalizeIngressMode(mode);
  return INGRESS_MODES.find((m) => m.value === norm) || INGRESS_MODES[0];
}

// Distinct connection palette (used purely for distinguishing node wires, never success/failure)
export const OUTBOUND_PALETTE = [
  { stroke: '#38bdf8', soft: 'rgba(56, 189, 248, 0.14)', border: 'rgba(56, 189, 248, 0.42)', text: '#7dd3fc' },
  { stroke: '#a78bfa', soft: 'rgba(167, 139, 250, 0.14)', border: 'rgba(167, 139, 250, 0.42)', text: '#c4b5fd' },
  { stroke: '#fbbf24', soft: 'rgba(251, 191, 36, 0.14)', border: 'rgba(251, 191, 36, 0.42)', text: '#fde68a' },
  { stroke: '#2dd4bf', soft: 'rgba(45, 212, 191, 0.14)', border: 'rgba(45, 212, 191, 0.42)', text: '#5eead4' },
  { stroke: '#fb923c', soft: 'rgba(251, 146, 60, 0.14)', border: 'rgba(251, 146, 60, 0.42)', text: '#fdba74' },
  { stroke: '#f472b6', soft: 'rgba(244, 114, 182, 0.14)', border: 'rgba(244, 114, 182, 0.42)', text: '#f9a8d4' },
];

export const DEFAULT_LIMITS = {
  maxDevices: 56,
  maxKernelCards: 32,
  maxXrayCards: 24,
  maxRules: 64,
  maxTargets: 256,
  maxGroups: 16,
  maxGroupMembers: 128,
  maxRoundRobinMembers: 16,
  maxSidecars: 16,
  isLite: false,
};

export function getGroupMemberCap(strategy, limits = DEFAULT_LIMITS) {
  const base = Math.max(1, Number(limits?.maxGroupMembers || DEFAULT_LIMITS.maxGroupMembers));
  if (strategy === 'round_robin') {
    const rr = Math.max(1, Number(limits?.maxRoundRobinMembers || DEFAULT_LIMITS.maxRoundRobinMembers));
    return Math.min(base, rr);
  }
  return base;
}

export const GROUP_STRATEGIES = [
  {
    value: 'least_load',
    label: '综合优选',
    shortLabel: '综合优选',
    badge: '推荐 · 最稳',
    desc: '按延迟抖动、平均延迟与失败率综合排序，始终挑出最稳定的 1 个健康节点，不随机跳 IP。',
  },
  {
    value: 'failover',
    label: '自动容灾',
    shortLabel: '主备容灾',
    badge: '严格顺序',
    desc: '按成员顺序优先走第 1 个存活节点；主节点探活失败自动切备，恢复后自动切回（单出口）。',
  },
  {
    value: 'least_ping',
    label: '最低延迟',
    shortLabel: '最低延迟',
    badge: '速度优先',
    desc: '持续探测全部成员延迟，始终选出当前 RTT 最低的 1 个健康节点（单出口）。',
  },
  {
    value: 'round_robin',
    label: '负载均衡',
    shortLabel: '轮询均衡',
    badge: '多节点轮询',
    desc: '在全部存活节点之间按新连接依次轮询分摊流量，自动跳过离线节点（多出口并行）。',
  },
  {
    value: 'manual',
    label: '手动选择',
    shortLabel: '手动选择',
    badge: '固定指定',
    desc: '固定走手动指定的 1 个成员（对齐 Clash select），永不自动切换；支持实时探活测速与毫秒级无感热切。',
  },
];

export const GROUP_FALLBACK_MODES = [
  { value: 'first_member', label: '回退首个成员节点' },
  { value: 'main', label: '回退系统主节点' },
  { value: 'direct', label: '回退 Xray 直连 (DIRECT)' },
  { value: 'block', label: '回退 Xray 屏蔽 (REJECT)' },
  { value: 'node', label: '回退指定备用节点' },
];

export const GROUP_PROTOCOL_OPTIONS = [
  { value: 'xray', label: 'Xray / VLESS / VMess' },
  { value: 'hysteria2', label: 'Hysteria2' },
  { value: 'anytls', label: 'AnyTLS' },
  { value: 'mieru', label: 'Mieru' },
  { value: 'trojan', label: 'Trojan' },
  { value: 'ss', label: 'Shadowsocks' },
  { value: 'tuic', label: 'TUIC' },
  { value: 'v2ray', label: 'V2Ray' },
  { value: 'ssr', label: 'SSR' },
  { value: 'chain', label: '链式代理' },
];

export const GROUP_PROBE_URL_OPTIONS = [
  { value: 'http://www.gstatic.com/generate_204', label: 'Google Gstatic 204（默认）— www.gstatic.com' },
  { value: 'http://www.google.com/generate_204', label: 'Google 204 — www.google.com' },
  { value: 'http://connectivitycheck.gstatic.com/generate_204', label: 'Android Gstatic 204 — connectivitycheck.gstatic.com' },
  { value: 'http://connectivitycheck.android.com/generate_204', label: 'Android 连通性 204 — connectivitycheck.android.com' },
  { value: 'http://clients1.google.com/generate_204', label: 'Google Clients1 204 — clients1.google.com' },
  { value: 'http://clients3.google.com/generate_204', label: 'Google Clients3 204 — clients3.google.com' },
  { value: 'http://play.googleapis.com/generate_204', label: 'Google Play 204 — play.googleapis.com' },
  { value: 'http://www.youtube.com/generate_204', label: 'YouTube 204 — www.youtube.com' },
  { value: 'http://cp.cloudflare.com/generate_204', label: 'Cloudflare 204 — cp.cloudflare.com' },
  { value: 'http://edge-http.microsoft.com/captiveportal/generate_204', label: 'Microsoft Edge 204 — edge-http.microsoft.com' },
  { value: 'http://captive.v2ex.co/generate_204', label: 'V2EX Captive 204 — captive.v2ex.co' },
  { value: 'http://developer.google.cn/generate_204', label: 'Google Developers CN 204 — developer.google.cn' },
];

export const GROUP_CONNECTIVITY_URL_OPTIONS = [
  { value: '', label: '关闭（不预检本地 WAN 连通性）' },
  { value: 'http://connectivitycheck.platform.hicloud.com/generate_204', label: '华为云 204（推荐）— connectivitycheck.platform.hicloud.com' },
  { value: 'http://connectivitycheck.platform.hihonorcloud.com/generate_204', label: '荣耀云 204 — connectivitycheck.platform.hihonorcloud.com' },
  { value: 'http://connectivitycheck.cbg-app.huawei.com/generate_204', label: '华为 CBG 204 — connectivitycheck.cbg-app.huawei.com' },
  { value: 'http://connect.rom.miui.com/generate_204', label: '小米 MIUI 204 — connect.rom.miui.com' },
  { value: 'http://wifi.vivo.com.cn/generate_204', label: 'vivo 204 — wifi.vivo.com.cn' },
  { value: 'http://conn1.oppomobile.com/generate_204', label: 'OPPO 1 204 — conn1.oppomobile.com' },
  { value: 'http://conn2.oppomobile.com/generate_204', label: 'OPPO 2 204 — conn2.oppomobile.com' },
  { value: 'http://connectivity.samsung.com.cn/generate_204', label: '三星中国 204 — connectivity.samsung.com.cn' },
  { value: 'http://www.qualcomm.cn/generate_204', label: '高通中国 204 — www.qualcomm.cn' },
  { value: 'http://www.google.cn/generate_204', label: 'Google CN 204 — www.google.cn' },
  { value: 'http://developers.google.cn/generate_204', label: 'Google Developers CN 204 — developers.google.cn' },
  { value: 'http://g.cn/generate_204', label: 'g.cn 204 — g.cn' },
  { value: 'http://www.265.com/generate_204', label: '265 204 — www.265.com' },
];

// Strategy-specific optimal Xray burstObservatory & leastLoad defaults derived
// from Xray-core's Go implementation (strategy_leastload.go, healthping.go,
// healthping_result.go, burstobserver.go, strategy_failover.go):
// - least_load: sorts by nanosecond RTTDeviation first; sampling=6 smooths
//   jitter (2x old 3) while keeping super-cycle bounded (60s*6=6min),
//   maxRTT=1000ms filters slow routes, tolerance=1% ejects a dead active node
//   on its VERY FIRST failed probe (~60s avg failover instead of 4+ min).
// Per-strategy dual-track defaults:
// - Fast track (主动让位): active exit high-frequency watch (enabled on least_load/least_ping/failover; disabled on round_robin/manual)
// - Slow track (竞争取代): stratified staggered standby checks + hysteresis competition
export const GROUP_FAST_INTERVAL_OPTIONS = Object.freeze([
  { value: 1, label: '2s – 3s（极快）' },
  { value: 2, label: '4s – 7s（较快 · 默认）' },
  { value: 3, label: '8s – 15s（均衡）' },
  { value: 4, label: '16s – 31s（较慢）' },
  { value: 5, label: '32s – 63s（极慢）' },
]);

export const GROUP_FAST_STRATEGIES = Object.freeze(['least_load', 'least_ping', 'failover']);
export const GROUP_COMPETE_STRATEGIES = Object.freeze(['least_load', 'least_ping']);

const BASE_FAST_DEFAULTS = Object.freeze({
  fast_interval_level: 2,
  fast_c1_enabled: true,
  fast_c1_count: 3,
  fast_c2_enabled: false,
  fast_c2_window: 15,
  fast_c2_limit: 4,
  fast_c3_enabled: false,
  fast_c3_window: 10,
  fast_c3_rtt_ms: 500,
});

export const STRATEGY_PROBE_DEFAULTS = Object.freeze({
  least_load: Object.freeze({
    interval_sec: 60,
    timeout_ms: 3000,
    sampling: 6,
    max_rtt_ms: 1000,
    tolerance_pct: 1,
    compete_enabled: true,
    switch_tolerance_ms: 30,
    switch_cooldown_sec: 180,
    failback_enabled: true,
    fast_enabled: true,
    ...BASE_FAST_DEFAULTS,
  }),
  failover: Object.freeze({
    interval_sec: 45,
    timeout_ms: 2500,
    sampling: 2,
    max_rtt_ms: 1000,
    tolerance_pct: 1,
    compete_enabled: true,
    switch_tolerance_ms: 0,
    switch_cooldown_sec: 0,
    failback_enabled: true,
    fast_enabled: true,
    ...BASE_FAST_DEFAULTS,
  }),
  least_ping: Object.freeze({
    interval_sec: 60,
    timeout_ms: 3000,
    sampling: 3,
    max_rtt_ms: 1000,
    tolerance_pct: 1,
    compete_enabled: true,
    switch_tolerance_ms: 20,
    switch_cooldown_sec: 60,
    failback_enabled: true,
    fast_enabled: true,
    ...BASE_FAST_DEFAULTS,
  }),
  round_robin: Object.freeze({
    interval_sec: 45,
    timeout_ms: 3000,
    sampling: 2,
    max_rtt_ms: 1000,
    tolerance_pct: 1,
    compete_enabled: false,
    switch_tolerance_ms: 0,
    switch_cooldown_sec: 0,
    failback_enabled: false,
    fast_enabled: false,
    ...BASE_FAST_DEFAULTS,
  }),
  manual: Object.freeze({
    interval_sec: 180,
    timeout_ms: 3000,
    sampling: 2,
    max_rtt_ms: 1000,
    tolerance_pct: 1,
    compete_enabled: false,
    switch_tolerance_ms: 0,
    switch_cooldown_sec: 0,
    failback_enabled: false,
    fast_enabled: false,
    ...BASE_FAST_DEFAULTS,
  }),
});

export const DEFAULT_GROUP_PROBE = {
  url: 'http://www.gstatic.com/generate_204',
  connectivity: '',
  ...STRATEGY_PROBE_DEFAULTS.least_load,
};

export function getStrategyProbeDefaults(strategy) {
  const s = STRATEGY_PROBE_DEFAULTS[strategy] || STRATEGY_PROBE_DEFAULTS.least_load;
  return {
    url: DEFAULT_GROUP_PROBE.url,
    connectivity: DEFAULT_GROUP_PROBE.connectivity,
    ...s,
  };
}

export function getGroupStrategyInfo(strategy) {
  return GROUP_STRATEGIES.find((s) => s.value === strategy) || GROUP_STRATEGIES[0];
}

export function nodeProtocolKey(node) {
  const n = Number(node?.type);
  switch (n) {
    case 0: return 'ss';
    case 1: return 'ssr';
    case 3: return 'v2ray';
    case 4: return 'xray';
    case 5: return 'trojan';
    case 6: return 'naive';
    case 7: return 'tuic';
    case 8: return 'hysteria2';
    case 9: return 'anytls';
    case 10: return 'chain';
    case 11: return 'mieru';
    default: return 'unknown';
  }
}

export function isSidecarProtocolKey(proto) {
  return proto === 'ssr' || proto === 'tuic' || proto === 'anytls';
}

export function nodeSidecarRef(node, allNodes = []) {
  if (!node) return null;
  const proto = nodeProtocolKey(node);
  if (isSidecarProtocolKey(proto)) return { id: String(node.id || ''), proto };
  if (proto === 'chain') {
    const rid = String(node.chain_relay_id || '');
    const rident = String(node.chain_relay_identity || '');
    const relay = (Array.isArray(allNodes) ? allNodes : []).find(
      (n) => (rident && n?.identity === rident) || (rid && String(n?.id || '') === rid)
    );
    if (relay) {
      const rproto = nodeProtocolKey(relay);
      if (isSidecarProtocolKey(rproto)) return { id: String(relay.id || ''), proto: rproto };
    }
  }
  return null;
}

export function groupUsesBalancer(group, evalRes, allNodes = [], limits = null) {
  if (!group || !evalRes?.validMembers?.length) return false;
  if (group.strategy !== 'manual') return true;
  const lim = limits || DEFAULT_LIMITS;
  const maxTuic = Number.isFinite(Number(lim.maxTuic)) ? Number(lim.maxTuic) : 2;
  const maxSsr = Number.isFinite(Number(lim.maxSsr)) ? Number(lim.maxSsr) : 3;
  const maxSidecars = Number.isFinite(Number(lim.maxSidecars)) ? Number(lim.maxSidecars) : 16;
  const maxAnytls = lim.maxAnytls != null && Number.isFinite(Number(lim.maxAnytls)) ? Number(lim.maxAnytls) : null;
  const maxProcs = lim.maxSidecarProcesses != null && Number.isFinite(Number(lim.maxSidecarProcesses)) ? Number(lim.maxSidecarProcesses) : null;
  const seen = new Set();
  let tuic = 0;
  let ssr = 0;
  let anytls = 0;
  for (const m of evalRes.validMembers) {
    const sc = nodeSidecarRef(m.node, allNodes);
    if (!sc || !sc.id || seen.has(sc.id)) continue;
    seen.add(sc.id);
    if (sc.proto === 'tuic') tuic++;
    else if (sc.proto === 'ssr') ssr++;
    else if (sc.proto === 'anytls') anytls++;
  }
  const total = tuic + ssr + anytls;
  const procs = tuic + ssr + (anytls > 0 ? 1 : 0);
  return tuic <= maxTuic &&
    ssr <= maxSsr &&
    total <= maxSidecars &&
    (maxAnytls === null || anytls <= maxAnytls) &&
    (maxProcs === null || procs <= maxProcs);
}

export function isNodeEligibleForGroup(node, capabilities = null) {
  if (!node || !node.id) return false;
  const proto = nodeProtocolKey(node);
  if (proto === 'unknown' || proto === 'naive') return false;
  if (capabilities?.unsupportedProtocols?.some((p) => String(p).toLowerCase() === proto)) return false;
  if (node.retired === true) return false;
  if (node.shuntSupported === false) return false;
  if (node.cfgErr) return false;
  if (proto === 'ss') {
    const obfs = String(node.ss_obfs || '').trim().toLowerCase();
    if (obfs && obfs !== '0' && obfs !== 'http') return false;
  }
  return true;
}

export function isValidSingleLineText(value) {
  if (typeof value !== 'string') return false;
  for (let i = 0; i < value.length; i++) {
    const code = value.charCodeAt(i);
    if (code === 0 || code === 0x0d || code === 0x0a) return false;
    if (code >= 0xd800 && code <= 0xdbff) {
      if (i + 1 >= value.length) return false;
      const next = value.charCodeAt(i + 1);
      if (next < 0xdc00 || next > 0xdfff) return false;
      i++;
      continue;
    }
    if (code >= 0xdc00 && code <= 0xdfff) return false;
  }
  return true;
}

export function sanitizeSingleLineText(value) {
  const raw = value == null ? '' : String(value);
  let out = '';
  for (let i = 0; i < raw.length; i++) {
    const code = raw.charCodeAt(i);
    if (code === 0) continue;
    if (code === 0x0d || code === 0x0a) {
      out += ' ';
      continue;
    }
    if (code >= 0xd800 && code <= 0xdbff) {
      if (i + 1 < raw.length) {
        const next = raw.charCodeAt(i + 1);
        if (next >= 0xdc00 && next <= 0xdfff) {
          out += raw[i] + raw[i + 1];
          i++;
        }
      }
      continue;
    }
    if (code >= 0xdc00 && code <= 0xdfff) continue;
    out += raw[i];
  }
  return out;
}

export function truncateSingleLineText(value, maxCodePoints) {
  const clean = sanitizeSingleLineText(value);
  const cap = Number(maxCodePoints);
  if (!Number.isFinite(cap) || cap <= 0) return '';
  return Array.from(clean).slice(0, Math.floor(cap)).join('');
}

export function createNodeGroup(overrides = {}) {
  const strategy = GROUP_STRATEGIES.some((s) => s.value === overrides.strategy) ? overrides.strategy : 'least_load';
  const stratProbe = getStrategyProbeDefaults(strategy);
  const rawProbe = overrides.probe || {};
  const fallback_mode = GROUP_FALLBACK_MODES.some((f) => f.value === overrides.fallback_mode) ? overrides.fallback_mode : 'first_member';
  const normMember = (m) => {
    const nodeId = m?.node_id ? sanitizeSingleLineText(m.node_id).trim() : '';
    return {
      ...(nodeId ? { node_id: nodeId } : {}),
      identity: sanitizeSingleLineText(m?.identity || ''),
      label_snapshot: sanitizeSingleLineText(m?.label_snapshot || '').trim(),
    };
  };
  const rawMaxRtt = rawProbe.max_rtt_ms;
  const maxRttNum = rawMaxRtt === undefined || rawMaxRtt === null || rawMaxRtt === ''
    ? stratProbe.max_rtt_ms
    : Number(rawMaxRtt);
  const max_rtt_ms = Number.isFinite(maxRttNum)
    ? (maxRttNum <= 0 ? 0 : Math.max(100, Math.min(15000, Math.round(maxRttNum))))
    : stratProbe.max_rtt_ms;
  const rawTol = rawProbe.tolerance_pct;
  const tolNum = rawTol === undefined || rawTol === null || rawTol === ''
    ? stratProbe.tolerance_pct
    : Number(rawTol);
  const tolerance_pct = Number.isFinite(tolNum)
    ? Math.max(0, Math.min(100, Math.round(tolNum)))
    : stratProbe.tolerance_pct;
  const clampInt = (raw, fallback, minV, maxV) => {
    if (raw === undefined || raw === null || raw === '') return fallback;
    const n = Number(raw);
    if (!Number.isFinite(n)) return fallback;
    return Math.max(minV, Math.min(maxV, Math.round(n)));
  };
  const readBool = (raw, fallback) => (typeof raw === 'boolean' ? raw : fallback);
  const supportsFast = GROUP_FAST_STRATEGIES.includes(strategy);
  const fast_enabled = supportsFast ? readBool(rawProbe.fast_enabled, stratProbe.fast_enabled) : false;
  const fast_c2_window = clampInt(rawProbe.fast_c2_window, stratProbe.fast_c2_window, 5, 20);
  const fast_c2_limit = clampInt(rawProbe.fast_c2_limit, stratProbe.fast_c2_limit, 1, Math.max(1, fast_c2_window - 1));
  let fast_c1_enabled = readBool(rawProbe.fast_c1_enabled, stratProbe.fast_c1_enabled);
  const fast_c2_enabled = readBool(rawProbe.fast_c2_enabled, stratProbe.fast_c2_enabled);
  const fast_c3_enabled = readBool(rawProbe.fast_c3_enabled, stratProbe.fast_c3_enabled);
  if (fast_enabled && !fast_c1_enabled && !fast_c2_enabled && !fast_c3_enabled) {
    fast_c1_enabled = true;
  }
  const rawFallbackTarget = fallback_mode === 'node' && overrides.fallback_target
    ? normalizeTarget(overrides.fallback_target)
    : null;
  const effectiveFallbackTarget = rawFallbackTarget && rawFallbackTarget.kind !== 'unknown' ? rawFallbackTarget : null;
  const effectiveFallbackMode = fallback_mode === 'node' && !effectiveFallbackTarget ? 'first_member' : fallback_mode;
  return {
    id: overrides.id ?? uid('grp'),
    name: sanitizeSingleLineText(overrides.name || '').trim(),
    strategy,
    members: Array.isArray(overrides.members) ? overrides.members.map(normMember) : [],
    selected_member: overrides.selected_member && typeof overrides.selected_member === 'object' ? normMember(overrides.selected_member) : null,
    probe: {
      url: sanitizeSingleLineText(rawProbe.url || stratProbe.url).trim() || stratProbe.url,
      connectivity: sanitizeSingleLineText(rawProbe.connectivity || '').trim(),
      interval_sec: clampInt(rawProbe.interval_sec, stratProbe.interval_sec, 15, 600),
      timeout_ms: clampInt(rawProbe.timeout_ms, stratProbe.timeout_ms, 500, 15000),
      sampling: clampInt(rawProbe.sampling, stratProbe.sampling, 1, 10),
      max_rtt_ms,
      tolerance_pct,
      compete_enabled: readBool(rawProbe.compete_enabled, stratProbe.compete_enabled),
      switch_tolerance_ms: clampInt(rawProbe.switch_tolerance_ms, stratProbe.switch_tolerance_ms, 0, 500),
      switch_cooldown_sec: clampInt(rawProbe.switch_cooldown_sec, stratProbe.switch_cooldown_sec, 0, 3600),
      failback_enabled: readBool(rawProbe.failback_enabled, stratProbe.failback_enabled),
      fast_enabled,
      fast_interval_level: clampInt(rawProbe.fast_interval_level, stratProbe.fast_interval_level, 1, 5),
      fast_c1_enabled,
      fast_c1_count: clampInt(rawProbe.fast_c1_count, stratProbe.fast_c1_count, 2, 5),
      fast_c2_enabled,
      fast_c2_window,
      fast_c2_limit,
      fast_c3_enabled,
      fast_c3_window: clampInt(rawProbe.fast_c3_window, stratProbe.fast_c3_window, 3, 20),
      fast_c3_rtt_ms: clampInt(rawProbe.fast_c3_rtt_ms, stratProbe.fast_c3_rtt_ms, 100, 5000),
    },
    fallback_mode: effectiveFallbackMode,
    fallback_target: effectiveFallbackMode === 'node' ? effectiveFallbackTarget : null,
  };
}

export function cloneNodeGroup(group) {
  const copy = JSON.parse(JSON.stringify(group));
  return createNodeGroup({
    ...copy,
    id: uid('grp'),
    name: copy.name ? `${copy.name} (副本)` : '',
  });
}

export function getNodeGroups(profiles) {
  return Array.isArray(profiles?.node_groups) ? profiles.node_groups : [];
}

export function getMainTarget(profiles) {
  const mt = profiles?.main_target;
  if (mt && mt.kind === 'group' && mt.group_id) {
    return { kind: 'group', group_id: String(mt.group_id), label_snapshot: sanitizeSingleLineText(mt.label_snapshot || '') };
  }
  return { kind: 'main' };
}

export function evaluateGroupMembers(group, nodes = [], { capabilities = null, limits = DEFAULT_LIMITS, sourceNodes = [] } = {}) {
  const hardCap = getGroupMemberCap(group?.strategy, limits);
  const seen = new Set();
  const members = [];
  let unresolvedCount = 0;

  const addRef = (m) => {
    const resolved = resolveNodeTarget({ kind: 'node', node_id: m?.node_id, identity: m?.identity, label_snapshot: m?.label_snapshot }, nodes, null, sourceNodes);
    if (!validResolution(resolved) || !resolved.node) {
      unresolvedCount++;
      members.push({
        node: null,
        nodeId: String(m?.node_id || ''),
        identity: String(m?.identity || ''),
        tag: '',
        label: m?.label_snapshot || (m?.node_id ? `节点 #${m.node_id}` : '未知节点'),
        status: resolved.status || 'missing',
        reason: resolved.reason || '节点不存在',
      });
      return;
    }
    const n = resolved.node;
    if (!isNodeEligibleForGroup(n, capabilities)) {
      unresolvedCount++;
      members.push({
        node: n,
        nodeId: String(n.id),
        identity: String(n.identity || ''),
        tag: '',
        label: n.name || `节点 #${n.id}`,
        status: 'unsupported',
        reason: shuntNodeProblem(n) || '该协议不支持加入虚拟节点',
      });
      return;
    }
    if (seen.has(String(n.id))) return;
    seen.add(String(n.id));
    members.push({
      node: n,
      nodeId: String(n.id),
      identity: String(n.identity || ''),
      tag: 'proxy' + n.id,
      label: n.name || `节点 #${n.id}`,
      status: resolved.status,
      reason: resolved.reason || '',
    });
  };

  for (const m of group?.members || []) {
    if (members.filter((x) => x.tag).length >= hardCap) break;
    addRef(m);
  }

  const validMembers = members.filter((m) => Boolean(m.tag));
  let selectedMember = null;
  if (group?.strategy === 'manual' && validMembers.length) {
    const sm = group.selected_member;
    if (sm && typeof sm === 'object') {
      selectedMember = validMembers.find((m) =>
        (sm.node_id && String(m.nodeId) === String(sm.node_id)) ||
        (sm.identity && m.identity && m.identity === sm.identity)
      ) || null;
    }
    if (!selectedMember) selectedMember = validMembers[0];
  }
  return { members, validMembers, selectedMember, unresolvedCount };
}

export function groupUsageReferences(profiles, groupId, mainMode = 7) {
  const hits = [];
  if (!profiles || !groupId) return hits;
  if (profiles.main_target?.kind === 'group' && profiles.main_target.group_id === groupId) {
    hits.push({ scope: 'main_target', label: '全局主出口', active: true });
  }
  for (const tree of referenceTrees(profiles, mainMode)) {
    for (const r of tree.card.rules || []) {
      if (r.target?.kind === 'group' && r.target.group_id === groupId) {
        hits.push({
          scope: 'rule',
          cardId: tree.cardId,
          ruleId: r.id,
          label: `${tree.cardName} · ${r.name || '规则'}`,
          active: tree.active && r.enabled !== false,
        });
      }
    }
    if (tree.card.default_target?.kind === 'group' && tree.card.default_target.group_id === groupId) {
      const onDemand = normalizeIngressMode(tree.gate?.ingress_mode) === 'on_demand';
      hits.push({
        scope: 'default',
        cardId: tree.cardId,
        ruleId: '__default__',
        label: `${tree.cardName} · 兜底出站`,
        active: tree.active && !onDemand,
      });
    }
  }
  return hits;
}

export function uid(prefix = 'id') {
  return `${prefix}_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 7)}`;
}

// ==================== Strict Validators ====================

export function isValidIpv4(str) {
  const s = String(str || '').trim();
  if (!s || s.includes('/')) return false;
  const parts = s.split('.');
  if (parts.length !== 4) return false;
  for (const p of parts) {
    if (!/^(0|[1-9][0-9]{0,2})$/.test(p) || Number(p) > 255) return false;
  }
  return true;
}

export function isValidIpv4OrCidr(str) {
  const s = String(str || '').trim();
  if (!s) return false;
  const pieces = s.split('/');
  if (pieces.length > 2) return false;
  const [ip, mask] = pieces;
  if (ip !== ip.trim() || !isValidIpv4(ip)) return false;
  if (mask !== undefined) {
    if (!/^[0-9]+$/.test(mask)) return false;
    const m = Number(mask);
    if (m < 1 || m > 32) return false;
  }
  return true;
}

export function parseIpv6ToBigInt(str) {
  const raw = String(str || '').trim();
  if (!raw || raw.includes('/') || raw.includes('%')) return null;
  if (!/^[0-9a-fA-F:]+$/.test(raw)) return null;
  const doubleColons = raw.match(/::/g);
  if (doubleColons && doubleColons.length > 1) return null;
  let groups = [];
  if (raw.includes('::')) {
    const [left, right] = raw.split('::');
    const l = left ? left.split(':') : [];
    const r = right ? right.split(':') : [];
    const missing = 8 - (l.length + r.length);
    if (missing < 1) return null;
    groups = [...l, ...Array(missing).fill('0'), ...r];
  } else {
    groups = raw.split(':');
    if (groups.length !== 8) return null;
  }
  let val = 0n;
  for (const g of groups) {
    if (!/^[0-9a-fA-F]{1,4}$/.test(g)) return null;
    val = (val << 16n) | BigInt(parseInt(g, 16));
  }
  return val;
}

export function isValidIpv6(str) {
  return parseIpv6ToBigInt(str) !== null;
}

export function isValidIpv6OrCidr(str) {
  const s = String(str || '').trim();
  if (!s) return false;
  const pieces = s.split('/');
  if (pieces.length > 2) return false;
  const [ip, mask] = pieces;
  if (ip !== ip.trim() || !isValidIpv6(ip)) return false;
  if (mask !== undefined) {
    if (!/^[0-9]+$/.test(mask)) return false;
    const m = Number(mask);
    if (m < 1 || m > 128) return false;
  }
  return true;
}

export function isValidIpOrCidr(str) {
  return isValidIpv4OrCidr(str) || isValidIpv6OrCidr(str);
}

export function validateMac(str) {
  const s = String(str || '').trim().toUpperCase();
  if (!/^([0-9A-F]{2}:){5}[0-9A-F]{2}$/.test(s)) {
    return { ok: false, reason: 'MAC 地址格式无效（示例：AA:BB:CC:DD:EE:FF）' };
  }
  if (s === '00:00:00:00:00:00') {
    return { ok: false, reason: '不能使用全零 MAC 地址' };
  }
  if (s === 'FF:FF:FF:FF:FF:FF') {
    return { ok: false, reason: '不能使用广播 MAC 地址' };
  }
  const firstOctet = parseInt(s.slice(0, 2), 16);
  if ((firstOctet & 1) === 1) {
    return { ok: false, reason: '不能使用组播 MAC 地址（首字节最低位不可为奇数）' };
  }
  return { ok: true, value: s };
}

export function isValidMac(str) {
  return validateMac(str).ok;
}

export function parsePortExprSlots(str) {
  const s = String(str || '').trim();
  if (!s) return { ok: true, empty: true, slots: 0, ranges: [] };
  const segs = s.split(',');
  let slots = 0;
  const ranges = [];
  for (const seg of segs) {
    const t = seg.trim();
    if (/^[0-9]+$/.test(t)) {
      const p = Number(t);
      if (p < 1 || p > 65535) return { ok: false, reason: `端口号 ${t} 超出 1–65535 范围`, slots: 0, ranges: [] };
      slots += 1;
      ranges.push([p, p]);
    } else if (/^[0-9]+-[0-9]+$/.test(t)) {
      const [a, b] = t.split('-').map(Number);
      if (a < 1 || b > 65535 || a > b) {
        return { ok: false, reason: `端口范围 ${t} 无效（需满足 1 <= 起始 <= 结束 <= 65535）`, slots: 0, ranges: [] };
      }
      slots += 2;
      ranges.push([a, b]);
    } else {
      return { ok: false, reason: `端口片段 "${t || '(空)'}" 格式无效`, slots: 0, ranges: [] };
    }
  }
  return { ok: true, empty: false, slots, ranges };
}

export function validatePortExpr(str, { required = false, maxSlots = 0 } = {}) {
  const parsed = parsePortExprSlots(str);
  if (!parsed.ok) return parsed;
  if (required && parsed.empty) {
    return { ok: false, reason: '选择自定义端口时不能为空（示例：80,443,8080-8090）', slots: 0, ranges: [] };
  }
  if (maxSlots > 0 && parsed.slots > maxSlots) {
    return {
      ok: false,
      reason: `自定义端口共占用 ${parsed.slots} 个 multiport 槽位，超出单条 iptables 规则上限（${maxSlots} 槽，端口段占 2 槽）`,
      slots: parsed.slots,
      ranges: parsed.ranges,
    };
  }
  return parsed;
}

export function isValidPortExpr(str, opts = {}) {
  return validatePortExpr(str, opts).ok;
}

export function portMatchesExpr(portNum, expr) {
  const p = Number(portNum);
  if (!Number.isFinite(p) || p < 1 || p > 65535) return false;
  const s = String(expr || '').trim();
  if (!s || s === 'all') return true;
  const parsed = parsePortExprSlots(s);
  if (!parsed.ok) return false;
  return parsed.ranges.some(([a, b]) => p >= a && p <= b);
}

export function getGatePortsExpr(gate) {
  const p = gate?.ports || 'common';
  if (p === 'all') return 'all';
  if (p === 'web') return '80,443';
  if (p === '443') return '443';
  if (p === 'custom') return String(gate?.custom_ports || '').trim();
  return '22,80,443,8080,8443';
}

// Strict line-by-line domain parser: preserves commas and semicolons inside regexp:...
export function parseCustomDomainsLines(text) {
  return String(text || '')
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter((line) => line && !line.startsWith('#'));
}

export function validateCustomDomainLine(line) {
  const s = String(line || '').trim();
  if (!s) return { ok: true };
  if (s.startsWith('regexp:')) {
    const pattern = s.slice(7);
    if (!pattern) return { ok: false, reason: 'regexp: 后不能为空' };
    try {
      // eslint-disable-next-line no-new
      new RegExp(pattern);
      return { ok: true, kind: 'regexp' };
    } catch (e) {
      return { ok: false, reason: `正则表达式语法错误：${e.message}` };
    }
  }
  if (s.startsWith('geosite:')) {
    const tag = s.slice(8);
    return /^[a-zA-Z0-9._@-]+$/.test(tag)
      ? { ok: true, kind: 'geosite' }
      : { ok: false, reason: 'geosite: 标签名格式无效' };
  }
  if (s.startsWith('keyword:')) {
    const kw = s.slice(8);
    return kw.length > 0 && !/\s/.test(kw)
      ? { ok: true, kind: 'keyword' }
      : { ok: false, reason: 'keyword: 不能为空且不能包含空格' };
  }
  const host = s.startsWith('full:') ? s.slice(5) : s.startsWith('domain:') ? s.slice(7) : s;
  if (!host || /\s/.test(host) || host.includes('/') || host.includes(':')) {
    return { ok: false, reason: '域名不能含空格、协议头或路径（支持 domain:/full:/keyword:/regexp: 前缀）' };
  }
  if (!/^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)+$/.test(host)) {
    return { ok: false, reason: `域名 "${host}" 格式无效` };
  }
  return { ok: true, kind: s.startsWith('full:') ? 'full' : 'domain' };
}

export function validateCustomDomainLines(text) {
  const rawLines = String(text || '').split(/\r?\n/);
  const items = [];
  const errors = [];
  rawLines.forEach((raw, idx) => {
    const line = raw.trim();
    if (!line || line.startsWith('#')) return;
    const res = validateCustomDomainLine(line);
    if (!res.ok) errors.push({ line: idx + 1, value: line, reason: res.reason });
    else items.push(line);
  });
  return { ok: errors.length === 0, items, errors };
}

export function parseCustomIpsLines(text) {
  return String(text || '')
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter((line) => line && !line.startsWith('#'));
}

export function validateCustomIpLine(line) {
  const s = String(line || '').trim();
  if (!s) return { ok: true };
  if (s.startsWith('geoip:')) {
    const tag = s.slice(6);
    return /^[a-zA-Z0-9_-]+$/.test(tag)
      ? { ok: true, kind: 'geoip' }
      : { ok: false, reason: 'geoip: 标签格式无效' };
  }
  if (isValidIpv4OrCidr(s)) return { ok: true, kind: 'ipv4' };
  if (isValidIpv6OrCidr(s)) return { ok: true, kind: 'ipv6' };
  return { ok: false, reason: `"${s}" 不是合法的 IPv4、IPv6 或 CIDR 网段` };
}

export function validateCustomIpLines(text) {
  const rawLines = String(text || '').split(/\r?\n/);
  const items = [];
  const errors = [];
  rawLines.forEach((raw, idx) => {
    const line = raw.trim();
    if (!line || line.startsWith('#')) return;
    const res = validateCustomIpLine(line);
    if (!res.ok) errors.push({ line: idx + 1, value: line, reason: res.reason });
    else items.push(line);
  });
  return { ok: errors.length === 0, items, errors };
}

// ==================== IPv4 / IPv6 Range & CIDR Math ====================

export function ipv4ToInt(ip) {
  if (!isValidIpv4(ip)) return null;
  const p = ip.trim().split('.').map(Number);
  return (((p[0] << 24) >>> 0) | (p[1] << 16) | (p[2] << 8) | p[3]) >>> 0;
}

export function parseIpv4Range(str) {
  const s = String(str || '').trim();
  if (!isValidIpv4OrCidr(s)) return null;
  const [ip, maskStr] = s.split('/');
  const base = ipv4ToInt(ip);
  const prefix = maskStr !== undefined ? Number(maskStr) : 32;
  const mask = prefix === 0 ? 0 : (0xffffffff << (32 - prefix)) >>> 0;
  const start = (base & mask) >>> 0;
  const end = (start | (~mask >>> 0)) >>> 0;
  return { start, end, prefix, isCidr: maskStr !== undefined && prefix < 32 };
}

export function ipMatchesCidr(ipStr, cidrStr) {
  const ip = String(ipStr || '').trim();
  const cidr = String(cidrStr || '').trim();
  if (!ip || !cidr) return false;
  if (isValidIpv4(ip) && isValidIpv4OrCidr(cidr)) {
    const n = ipv4ToInt(ip);
    const r = parseIpv4Range(cidr);
    return r !== null && n >= r.start && n <= r.end;
  }
  if (isValidIpv6(ip) && isValidIpv6OrCidr(cidr)) {
    const val = parseIpv6ToBigInt(ip);
    const [baseStr, maskStr] = cidr.split('/');
    const base = parseIpv6ToBigInt(baseStr);
    const prefix = maskStr !== undefined ? Number(maskStr) : 128;
    if (val === null || base === null) return false;
    const shift = BigInt(128 - prefix);
    return (val >> shift) === (base >> shift);
  }
  return false;
}

// ==================== Factories & Normalization ====================

export function createDefaultGate(overrides = {}) {
  return {
    ingress_mode: 'chnroute',
    ports: 'common',
    custom_ports: '',
    udp: true,
    quic_block: true,
    ...overrides,
    ingress_mode: normalizeIngressMode(overrides?.ingress_mode),
  };
}

export function isCardStandby(card) {
  return card?.enabled === true && !(card.members || []).some((m) => m?.enabled !== false);
}

export function isDeviceActive(card, mainMode = 7) {
  void mainMode;
  return card?.enabled === true && (card.members || []).some((m) => m?.enabled !== false);
}

export function formatMemberTarget(member) {
  if (!member) return '';
  const mm = member.match_mode || 'ip';
  if (mm === 'mac') return member.mac || '';
  if (mm === 'ip_mac') return member.ip || member.mac || '';
  return member.ip || '';
}

export function cardDisplayName(card) {
  if (!card) return '未命名策略';
  if (card.name && String(card.name).trim()) return String(card.name).trim();
  const first = (card.members || [])[0];
  if (first) return first.label || formatMemberTarget(first) || '未命名策略';
  return '未命名策略';
}

export function formatCardMembersSummary(card) {
  const members = Array.isArray(card?.members) ? card.members : [];
  if (!members.length) return '待命模板';
  const active = members.filter((m) => m.enabled !== false);
  if (!active.length) return `${members.length} 台已暂停`;
  if (members.length === 1) return formatMemberTarget(members[0]) || '未设地址';
  return active.length === members.length ? `${members.length} 台设备` : `${active.length}/${members.length} 台设备`;
}

export function createMember(overrides = {}) {
  const mac = String(overrides?.mac || '').trim().toUpperCase();
  const ip = String(overrides?.ip || '').trim();
  const rawMatch = overrides?.match_mode;
  const match_mode =
    rawMatch === 'ip' || rawMatch === 'ip_mac' || rawMatch === 'mac'
      ? rawMatch
      : (mac && ip ? 'ip_mac' : mac ? 'mac' : 'ip');
  const ipv6_mode =
    overrides?.ipv6_mode === 'skip' || overrides?.ipv6_mode === 'mac'
      ? overrides.ipv6_mode
      : match_mode === 'ip'
        ? 'skip'
        : 'mac';
  return {
    id: overrides?.id ?? uid('m'),
    label: sanitizeSingleLineText(overrides?.label || '').trim(),
    enabled: overrides?.enabled !== false,
    match_mode,
    ip: match_mode === 'mac' ? '' : ip,
    mac: match_mode === 'ip' ? '' : mac,
    mac_hint: sanitizeSingleLineText(overrides?.mac_hint || '').trim().toUpperCase(),
    ipv6_mode,
  };
}

// One policy card holds 0..N device members sharing one gate, one firewall subchain, and one Xray inbound.
export function createDevice(overrides = {}) {
  const mode = Number(overrides.mode ?? 2);
  const members = Array.isArray(overrides.members)
    ? overrides.members.map((m) => createMember(m))
    : [];
  const device = {
    enabled: true,
    name: '',
    icon: 'device',
    port_slot: null,
    rules: [],
    default_target: { kind: 'main' },
    outbound_order: ['direct', 'block', 'main'],
    global_ack: false,
    global_ack_digest: '',
    ...overrides,
    id: overrides.id ?? uid('device'),
    name: sanitizeSingleLineText(overrides.name ?? ''),
    mode,
    members,
    gate: createDefaultGate({ ports: mode === 7 ? 'all' : 'common', ...overrides.gate }),
  };
  return device;
}

export function cloneDevice(card) {
  const copy = JSON.parse(JSON.stringify(card));
  return createDevice({
    ...copy,
    id: uid('device'),
    name: copy.name ? `${copy.name} (副本)` : '',
    members: [],
    port_slot: null,
    global_ack: false,
    global_ack_digest: '',
    rules: (copy.rules || []).map((r) => ({ ...r, id: uid('r') })),
  });
}

export function cloneRule(rule) {
  const copy = JSON.parse(JSON.stringify(rule));
  return {
    ...copy,
    id: uid('r'),
    name: copy.name ? `${copy.name} (副本)` : '',
  };
}

export function createRule(overrides = {}) {
  return {
    id: uid('r'),
    enabled: true,
    name: '',
    match_type: 'preset',
    preset_id: '',
    custom_domains: [],
    custom_ips: [],
    protocol: [],
    network: 'tcp,udp',
    port: '',
    target: { kind: 'main' },
    ...overrides,
    name: sanitizeSingleLineText(overrides.name ?? ''),
  };
}

// Uses real fancyss preset ID `chnlist` (site:["cn"], ip:["cn","private"]) from rules_ng2/meta/presets.json.
// Returns null if `chnlist` is unavailable so UI never falsely claims CN protection succeeded.
export function createCnDirectRule(presets = []) {
  const chn = cnPreset(presets);
  if (!chn) return null;
  return createRule({
    name: chn.label || chn.name || '国内常见 (CN)',
    match_type: 'preset',
    preset_id: chn.id,
    network: 'tcp,udp',
    port: '',
    target: { kind: 'direct' },
  });
}

export function normalizeTarget(t) {
  if (!t || typeof t !== 'object') return { kind: 'unknown', raw: t ?? null };
  if (t.kind === 'direct' || t.kind === 'block' || t.kind === 'main') {
    return { kind: t.kind };
  }
  if (t.kind === 'group' && t.group_id) {
    return {
      kind: 'group',
      group_id: String(t.group_id),
      label_snapshot: sanitizeSingleLineText(t.label_snapshot || ''),
    };
  }
  if (t.kind === 'node' && (t.node_id || t.identity)) {
    return {
      kind: 'node',
      ...(t.node_id ? { node_id: String(t.node_id) } : {}),
      identity: sanitizeSingleLineText(t.identity || ''),
      label_snapshot: sanitizeSingleLineText(t.label_snapshot || ''),
    };
  }
  if (t.kind === 'unknown') {
    return { kind: 'unknown', raw: 'raw' in t ? t.raw : t };
  }
  // Preserve unrecognized target kinds safely instead of silently converting to direct!
  return { kind: 'unknown', raw: JSON.parse(JSON.stringify(t)) };
}

export function targetToKey(target) {
  const t = normalizeTarget(target);
  if (t.kind === 'group') return `group:${t.group_id}`;
  if (t.kind === 'node') {
    return t.identity ? `node:${t.node_id || ''}@${t.identity}` : `node:${t.node_id}`;
  }
  if (t.kind === 'unknown') return 'unknown';
  return t.kind;
}

export function targetToShortKey(target) {
  const t = normalizeTarget(target);
  if (t.kind === 'group') return `group:${t.group_id}`;
  if (t.kind === 'node') return `node:${t.node_id}`;
  return t.kind;
}

// Use the current physical ID for graph connections. Unresolved references
// stay separate from whoever now owns that ID. "main" remains a distinct
// logical choice even when its traffic comes from the same proxyN counter.
export function resolveOutboundKey(target, nodes = [], currentNode = null, nodeGroups = []) {
  const t = normalizeTarget(target);
  if (t.kind === 'group') {
    const found = (nodeGroups || []).find((g) => g.id === t.group_id);
    return found ? `group:${found.id}` : `unresolved:group:${t.group_id}`;
  }
  if (t.kind !== 'node') return t.kind;
  const resolved = resolveNodeTarget(t, nodes, currentNode);
  return resolved.node ? 'node:' + resolved.node.id : 'unresolved:' + targetToKey(t);
}

const shuntNodeTypes = new Set([0, 1, 3, 4, 5, 7, 8, 9, 10, 11]);

export function shuntNodeProblem(node) {
  if (!node) return '未取得当前节点';
  if (node.cfgErr) return String(node.cfgErr);
  if (node.shuntSupported === false || !shuntNodeTypes.has(node.type)) {
    return node.unsupportedReason || `协议 ${node.typeName || node.type || '未知'} 不支持作为 Xray 分流出站`;
  }
  return '';
}

// Index one catalog snapshot. Do not cache across subscription or editor updates.
function indexNodeCatalog(rows, source = false) {
  const key = source ? 'sourceNodes' : 'nodes';
  if (!Array.isArray(rows)) throw new TypeError(key + ' 必须为数组');
  const byId = new Map(), byIdentity = new Map();
  for (const [i, n] of rows.entries()) {
    const path = key + '[' + i + ']';
    if (!record(n) || !isText(n.id) || !positiveId.test(n.id) || byId.has(n.id)) {
      throw new TypeError(path + '.id 无效或重复');
    }
    if (own(n, 'identity') && (!isText(n.identity) || (n.identity && !nonEmpty(n.identity)))) {
      throw new TypeError(path + '.identity 无效');
    }
    if (!source) {
      if (!natural(n.type)) throw new TypeError(path + '.type 无效');
      if (own(n, 'shuntSupported') && !boolean(n.shuntSupported)) throw new TypeError(path + '.shuntSupported 无效');
      if (own(n, 'cfgErr') && !isText(n.cfgErr)) throw new TypeError(path + '.cfgErr 无效');
    }
    byId.set(n.id, n);
    if (n.identity) {
      if (!byIdentity.has(n.identity)) byIdentity.set(n.identity, []);
      byIdentity.get(n.identity).push(n);
    }
  }
  return { byId, byIdentity };
}

function indexReferenceContext({ nodes, currentNode = null, sourceNodes = [], presets = [], customPresets = [] }) {
  return {
    nodes: indexNodeCatalog(nodes === undefined ? (currentNode ? [currentNode] : []) : nodes),
    currentNode,
    sourceNodes: indexNodeCatalog(sourceNodes, true),
    catalog: createPresetCatalog(presets, customPresets),
  };
}

function catalogById(nodes, id) {
  return Array.isArray(nodes) ? nodes.find(n => String(n.id) === id) : nodes.byId.get(id);
}

export function fixedNodeProblem(node) {
  return shuntNodeProblem(node) || (!nonEmpty(node.identity) ? '缺少稳定身份，无法固定绑定' : '');
}

// Preserve the selected key while the catalog changes under an open editor.
// If that key disappears, show the original intent rather than the first row.
export function preservedNodeOption(key, previous, nodes, nodeGroups = []) {
  if (key?.startsWith('group:')) {
    const gid = key.slice(6);
    const grp = (nodeGroups || []).find((g) => g.id === gid);
    if (grp) return null;
    const label = previous?.label_snapshot || gid;
    return { key, label: `${label}（分组已删除）` };
  }
  if (!key?.startsWith('node:')) return null;
  const saved = keyToTarget(key, [], previous);
  const resolved = resolveNodeTarget(saved, nodes);
  if (resolved.node && targetToKey({ ...saved, node_id: resolved.node.id }) === key) return null;
  const hint = resolved.reason || '已按节点身份重新匹配';
  return { key, label: resolved.label + '（' + hint + '）' };
}

export function validResolution(result) {
  return result.status === 'exact' || result.status === 'rebound';
}

function proxyResolution(node, kind, status, sourceId = '') {
  const problem = shuntNodeProblem(node);
  const tag = problem ? '' : 'proxy' + node.id;
  const moved = status === 'rebound' && sourceId && sourceId !== String(node.id);
  return {
    kind, node, status: problem ? 'unsupported' : status,
    label: node.name || '节点 #' + node.id, statsTag: tag, outboundTag: tag,
    reboundFromId: moved ? sourceId : '',
    reason: problem || (moved ? `节点编号已从 #${sourceId} 变更为 #${node.id}（已按身份自动跟随）` : ''),
  };
}

// A legacy ID is evidence only in the immutable source catalog supplied by
// migration. Looking it up in today's catalog can redirect to a different user.
export function resolveNodeTarget(target, nodes, currentNode = null, sourceNodes = [], nodeGroups = [], mainTarget = null) {
  const nt = normalizeTarget(target);
  if (nt.kind === 'direct') {
    return { status: 'exact', kind: 'direct', label: 'Xray直连', statsTag: 'direct', outboundTag: 'direct' };
  }
  if (nt.kind === 'block') {
    return { status: 'exact', kind: 'block', label: 'Xray屏蔽', statsTag: 'block', outboundTag: 'reject' };
  }
  if (nt.kind === 'group') {
    const group = (nodeGroups || []).find((g) => g.id === nt.group_id) || null;
    if (!group) {
      return {
        status: 'missing',
        kind: 'group',
        groupId: nt.group_id,
        label: (nt.label_snapshot || `分组 ${nt.group_id}`) + '（已删除）',
        statsTag: '',
        outboundTag: '',
        balancerTag: '',
        reason: `虚拟节点「${nt.label_snapshot || nt.group_id}」不存在或已删除，请重新选择`,
      };
    }
    const label = group.name || group.id;
    const list = Array.isArray(nodes) ? nodes : [...(nodes?.byId?.values?.() || [])];
    const evalRes = evaluateGroupMembers(group, list, { sourceNodes });
    if (evalRes.regexError) {
      return {
        status: 'missing',
        kind: 'group',
        group,
        groupId: group.id,
        label,
        statsTag: '',
        outboundTag: '',
        balancerTag: group.strategy === 'manual' ? '' : 'bal_' + group.id,
        reason: evalRes.regexError,
      };
    }
    if (!evalRes.validMembers.length) {
      return {
        status: 'missing',
        kind: 'group',
        group,
        groupId: group.id,
        label: `${label}（无可用节点）`,
        statsTag: '',
        outboundTag: '',
        balancerTag: group.strategy === 'manual' ? '' : 'bal_' + group.id,
        reason: `虚拟节点「${label}」当前没有可用的成员节点`,
      };
    }
    const isManual = group.strategy === 'manual';
    const usesBal = groupUsesBalancer(group, evalRes, list);
    const sel = isManual ? (evalRes.selectedMember || evalRes.validMembers[0]) : null;
    return {
      status: 'exact',
      kind: 'group',
      group,
      groupId: group.id,
      label,
      statsTag: usesBal ? '' : (sel?.tag || ''),
      outboundTag: usesBal ? ('bal_' + group.id) : (sel?.tag || ''),
      balancerTag: usesBal ? ('bal_' + group.id) : '',
      usesBalancer: usesBal,
      strategy: group.strategy,
      selectedMember: sel,
      memberCount: evalRes.validMembers.length,
      memberTags: evalRes.validMembers.map((m) => m.tag),
    };
  }
  if (nt.kind === 'main') {
    if (mainTarget && mainTarget.kind === 'group' && mainTarget.group_id) {
      const grpRes = resolveNodeTarget(mainTarget, nodes, currentNode, sourceNodes, nodeGroups);
      return {
        ...grpRes,
        kind: 'main',
        isVirtualMain: true,
      };
    }
    // getCurrentNode() can lag a subscription refresh. A supplied list,
    // even an empty one, always owns the current row and its capabilities.
    if (nodes !== undefined && currentNode?.id) {
      const current = catalogById(nodes, String(currentNode.id));
      // A compact catalog can omit revision data exposed by the detailed
      // current-node endpoint. Never transfer metadata across an ID reuse.
      if (current?.identity && current.identity === currentNode.identity && String(current.id) === String(currentNode.id)) {
        const supplement = {};
        for (const key of ['rev', '_rev', 'configDigest']) {
          if (current[key] == null && currentNode[key] != null) supplement[key] = currentNode[key];
        }
        if (Object.keys(supplement).length) currentNode = { ...current, ...supplement };
        else currentNode = current;
      } else currentNode = current;
    }
    if (!currentNode?.id) {
      return { status: 'missing', kind: 'main', isVirtualMain: false, label: '当前主节点', reason: '未取得当前主节点，无法确认实际出站。' };
    }
    return { ...proxyResolution(currentNode, 'main', 'exact'), isVirtualMain: false };
  }
  if (nt.kind !== 'node') {
    return { status: 'unknown', kind: 'unknown', label: '未识别出站', reason: '来自较新版本或未知格式的目标类型' };
  }

  nodes ??= [];
  const id = nt.node_id || '';
  const fromSource = !nt.identity && id && (!Array.isArray(sourceNodes) || sourceNodes.length)
    ? catalogById(Array.isArray(sourceNodes) ? indexNodeCatalog(sourceNodes, true) : sourceNodes, id)?.identity : '';
  const identity = nt.identity || fromSource || '';
  const byId = id ? catalogById(nodes, id) : null;
  const missing = {
    status: 'missing', kind: 'node', identity, statsTag: '', outboundTag: '',
    label: (nt.label_snapshot || `节点 #${id || '?'}`) + '（已失效）',
  };
  if (!nonEmpty(identity)) {
    return { ...missing, reason: '缺少原始节点身份，无法确认当前编号是否仍指向同一节点，请重新选择。' };
  }
  if (byId?.identity === identity) return { ...proxyResolution(byId, 'node', 'exact'), identity };
  const matches = Array.isArray(nodes) ? nodes.filter(n => n.identity === identity) : nodes.byIdentity.get(identity) || [];
  if (matches.length === 1) return { ...proxyResolution(matches[0], 'node', 'rebound', id), identity };
  if (matches.length > 1) {
    return {
      ...missing, status: 'ambiguous', candidates: matches,
      label: (nt.label_snapshot || `节点 #${id || '?'}`) + '（身份冲突）',
      reason: `发现 ${matches.length} 个同身份候选节点，需人工确认`,
    };
  }
  const reused = byId ? `（#${id} 现已被【${byId.name || id}】复用，已拒绝错误绑定）` : '';
  return { ...missing, reason: `原节点身份 ${identity} 不存在${reused}，请重新选择` };
}

export function keyToTarget(key, nodes = [], prevTarget = null, nodeGroups = []) {
  if (key === 'direct' || key === 'block' || key === 'main') {
    return { kind: key };
  }
  if (key === '__preserve__' && prevTarget) {
    return normalizeTarget(prevTarget);
  }
  if (key && key.startsWith('group:')) {
    const group_id = key.slice(6);
    const found = (nodeGroups || []).find((g) => g.id === group_id);
    return {
      kind: 'group',
      group_id,
      label_snapshot: sanitizeSingleLineText(found?.name || (prevTarget?.kind === 'group' && prevTarget.group_id === group_id ? prevTarget.label_snapshot || '' : '')),
    };
  }
  if (key && key.startsWith('node:')) {
    const rest = key.slice(5);
    const split = rest.indexOf('@');
    const idPart = split < 0 ? rest : rest.slice(0, split);
    const identPart = split < 0 ? '' : rest.slice(split + 1);
    // If previous target matches this exact key and is missing/ambiguous, preserve it untouched
    if (prevTarget && prevTarget.kind === 'node' && targetToKey(prevTarget) === key) {
      const resolved = resolveNodeTarget(prevTarget, nodes);
      if (!validResolution(resolved)) {
        return normalizeTarget(prevTarget);
      }
      if (resolved.node) {
        return {
          kind: 'node',
          node_id: String(resolved.node.id),
          identity: sanitizeSingleLineText(resolved.node.identity || ''),
          label_snapshot: sanitizeSingleLineText(resolved.node.name || ''),
        };
      }
    }
    const found = resolveNodeTarget({ kind: 'node', node_id: idPart, identity: identPart }, nodes).node;
    if (found) {
      return {
        kind: 'node',
        node_id: String(found.id),
        identity: sanitizeSingleLineText(found.identity || ''),
        label_snapshot: sanitizeSingleLineText(found.name || ''),
      };
    }
    return {
      kind: 'node',
      ...(idPart ? { node_id: idPart } : {}),
      identity: sanitizeSingleLineText(identPart || ''),
      label_snapshot: sanitizeSingleLineText(prevTarget?.identity === identPart ? prevTarget?.label_snapshot || '' : ''),
    };
  }
  return normalizeTarget(prevTarget);
}

export function createDefaultProfiles() {
  return {
    version: SCHEMA_VERSION,
    rev: 1,
    updated_at: Math.floor(Date.now() / 1000),
    default_gate: createDefaultGate({ ingress_mode: 'chnroute', ports: 'common', udp: true, quic_block: true }),
    default_acl_mode: 'follow',
    devices: [],
    remaining_xray: {
      rules: [],
      default_target: { kind: 'main' },
      outbound_order: ['direct', 'block', 'main'],
      global_ack: false,
      global_ack_digest: '',
    },
  };
}

export function normalizeDefaultAclMode(val) {
  if (val === 0) return 0;
  return 'follow';
}

export function resolveDefaultKernelMode(profiles, mainMode = 7) {
  const m = Number(mainMode || 7);
  return normalizeDefaultAclMode(profiles?.default_acl_mode) === 0 ? 0 : m;
}

const record = value => value !== null && typeof value === 'object' && !Array.isArray(value);
const nonEmpty = value => typeof value === 'string' && value.trim().length > 0;
const systemIds = ['remaining', 'remaining_xray', 'default_kernel', '__default__', '__main__', '__blacklist__', '__ondemand_direct__', '__group__'];
const gateKeys = ['ingress_mode', 'ports', 'custom_ports', 'udp', 'quic_block'];
const treeKeys = ['rules', 'default_target', 'outbound_order', 'global_ack', 'global_ack_digest'];
const v2DeviceRequired = ['id', 'enabled', 'mode', 'members', 'port_slot', 'gate', ...treeKeys];
const v2DeviceOptional = ['name', 'icon'];
const v2MemberRequired = ['id', 'enabled', 'match_mode', 'ipv6_mode'];
const v2MemberOptional = ['label', 'ip', 'mac', 'mac_hint'];
const positiveId = /^[1-9][0-9]*$/;
// Use explicit UTF-16 code-unit validation instead of a Unicode-flag surrogate-range regex,
// which triggers WebKit/Safari Yarr mid-surrogate-pair false positives on emoji/flag icons.
const isText = isValidSingleLineText;
const own = (obj, key) => Object.prototype.hasOwnProperty.call(obj, key);
const child = (path, key) => path ? path + '.' + key : key;
const boolean = value => typeof value === 'boolean';
const natural = value => Number.isSafeInteger(value) && value >= 0;

// Validate persisted shapes without calling any factory first. The same
// condition/target checks protect physical-rule previews during editing.
function profileValidator() {
  const issues = [];
  const ids = new Set();
  const slots = new Set();
  const fail = (path, code, message, ctx) => issues.push({ path: path || '$', code, message, ...ctx });
  function fields(obj, path, ctx, required, optional = []) {
    if (!record(obj)) {
      fail(path, 'type', '必须为对象', ctx);
      return false;
    }
    for (const key of required) {
      if (!own(obj, key)) fail(child(path, key), 'required', '缺少必填字段', ctx);
    }
    for (const key of Object.keys(obj)) {
      if (!required.includes(key) && !optional.includes(key)) fail(child(path, key), 'unknown_field', '无法识别的字段', ctx);
    }
    return true;
  }
  function check(obj, path, ctx, key, valid, code = 'type', message = '字段类型无效') {
    if (own(obj, key) && !valid(obj[key])) fail(child(path, key), code, message, ctx);
  }
  function choice(obj, path, ctx, key, values) {
    check(obj, path, ctx, key, value => values.includes(value), 'invalid_enum', '不支持该取值');
  }
  function array(obj, path, ctx, key, visit) {
    if (!own(obj, key)) return;
    const items = obj[key], at = child(path, key);
    if (!Array.isArray(items)) return fail(at, 'type', '必须为数组', ctx);
    for (let i = 0; i < items.length; i++) visit(items[i], at + '[' + i + ']');
  }
  function checkId(obj, path, ctx) {
    const id = obj.id;
    if (!own(obj, 'id')) return;
    if (typeof id !== 'string' || !/^[A-Za-z0-9_-]{1,64}$/.test(id)) {
      fail(path + '.id', 'invalid_id', 'ID 必须由 1–64 个英文字母、数字、下划线或连字符组成', ctx);
    } else if (systemIds.includes(id)) {
      fail(path + '.id', 'reserved_id', 'ID 为系统保留值', ctx);
    } else if (ids.has(id)) {
      fail(path + '.id', 'duplicate_id', '设备和规则 ID 必须全局唯一', ctx);
    } else ids.add(id);
  }
  function target(t, path, ctx) {
    const node = t?.kind === 'node';
    const grp = t?.kind === 'group';
    if (!fields(t, path, ctx, grp ? ['kind', 'group_id'] : ['kind'], node ? ['node_id', 'identity', 'label_snapshot'] : grp ? ['label_snapshot'] : [])) return;
    choice(t, path, ctx, 'kind', ['direct', 'block', 'main', 'node', 'group']);
    if (grp) {
      check(t, path, ctx, 'group_id', v => typeof v === 'string' && /^[A-Za-z0-9_-]{1,64}$/.test(v), 'invalid_id', '节点分组 ID 无效');
      check(t, path, ctx, 'label_snapshot', isText);
      return;
    }
    if (!node) return;
    check(t, path, ctx, 'node_id', id => isText(id) && positiveId.test(id),
      'invalid_target', '节点编号必须为无前导零的正整数字符串');
    check(t, path, ctx, 'identity', isText);
    check(t, path, ctx, 'label_snapshot', isText);
    if (!own(t, 'node_id') && !nonEmpty(t.identity)) fail(path, 'invalid_target', '缺少节点编号或稳定身份', ctx);
  }
  function checkGroupMember(m, path, ctx) {
    if (!fields(m, path, ctx, [], ['node_id', 'identity', 'label_snapshot'])) return;
    check(m, path, ctx, 'node_id', id => id === '' || (isText(id) && positiveId.test(id)), 'invalid_target', '节点编号须为正整数字符串');
    check(m, path, ctx, 'identity', isText);
    check(m, path, ctx, 'label_snapshot', isText);
    if (!nonEmpty(m.node_id || '') && !nonEmpty(m.identity || '')) fail(path, 'invalid_target', '缺少节点编号或稳定身份', ctx);
  }
  function checkNodeGroup(g, path) {
    const ctx = typeof g?.id === 'string' ? { group_id: g.id } : {};
    if (!fields(g, path, ctx, ['id', 'strategy'],
      ['name', 'members', 'selected_member', 'probe', 'fallback_mode', 'fallback_target'])) return;
    checkId(g, path, ctx);
    check(g, path, ctx, 'name', isText);
    choice(g, path, ctx, 'strategy', GROUP_STRATEGIES.map(s => s.value));
    array(g, path, ctx, 'members', (m, at) => checkGroupMember(m, at, ctx));
    if (own(g, 'selected_member') && g.selected_member !== null) {
      checkGroupMember(g.selected_member, path + '.selected_member', ctx);
    }
    if (own(g, 'probe') && g.probe !== null) {
      const pp = path + '.probe';
      if (fields(g.probe, pp, ctx, [], [
        'url', 'connectivity', 'interval_sec', 'timeout_ms', 'sampling', 'max_rtt_ms', 'tolerance_pct',
        'compete_enabled', 'switch_tolerance_ms', 'switch_cooldown_sec', 'failback_enabled',
        'fast_enabled', 'fast_interval_level', 'fast_c1_enabled', 'fast_c1_count',
        'fast_c2_enabled', 'fast_c2_window', 'fast_c2_limit',
        'fast_c3_enabled', 'fast_c3_window', 'fast_c3_rtt_ms',
      ])) {
        check(g.probe, pp, ctx, 'url', isText);
        check(g.probe, pp, ctx, 'connectivity', v => isText(v) && (v === '' || /^https?:\/\//.test(v)), 'invalid_url', '断网预检 URL 须为空或以 http:// / https:// 开头');
        check(g.probe, pp, ctx, 'interval_sec', v => Number.isSafeInteger(v) && v >= 15 && v <= 600, 'invalid_range', '探测间隔须在 15–600 秒之间');
        check(g.probe, pp, ctx, 'timeout_ms', v => Number.isSafeInteger(v) && v >= 500 && v <= 15000, 'invalid_range', '探测超时须在 500–15000 毫秒之间');
        check(g.probe, pp, ctx, 'sampling', v => Number.isSafeInteger(v) && v >= 1 && v <= 10, 'invalid_range', '采样窗口须在 1–10 之间');
        check(g.probe, pp, ctx, 'max_rtt_ms', v => Number.isSafeInteger(v) && (v === 0 || (v >= 100 && v <= 15000)), 'invalid_range', '最大延迟须为 0（不限制）或 100–15000 毫秒');
        check(g.probe, pp, ctx, 'tolerance_pct', v => Number.isSafeInteger(v) && v >= 0 && v <= 100, 'invalid_range', '最大失败率须在 0–100% 之间');
        check(g.probe, pp, ctx, 'compete_enabled', boolean);
        check(g.probe, pp, ctx, 'switch_tolerance_ms', v => Number.isSafeInteger(v) && v >= 0 && v <= 500, 'invalid_range', '切换容差须在 0–500 毫秒之间');
        check(g.probe, pp, ctx, 'switch_cooldown_sec', v => Number.isSafeInteger(v) && v >= 0 && v <= 3600, 'invalid_range', '切换冷却须在 0–3600 秒之间');
        check(g.probe, pp, ctx, 'failback_enabled', boolean);
        check(g.probe, pp, ctx, 'fast_enabled', boolean);
        check(g.probe, pp, ctx, 'fast_interval_level', v => Number.isSafeInteger(v) && v >= 1 && v <= 5, 'invalid_range', '主出口探活档位须为 1–5');
        check(g.probe, pp, ctx, 'fast_c1_enabled', boolean);
        check(g.probe, pp, ctx, 'fast_c1_count', v => Number.isSafeInteger(v) && v >= 2 && v <= 5, 'invalid_range', '连续故障次数须在 2–5 之间');
        check(g.probe, pp, ctx, 'fast_c2_enabled', boolean);
        check(g.probe, pp, ctx, 'fast_c2_window', v => Number.isSafeInteger(v) && v >= 5 && v <= 20, 'invalid_range', '故障率统计窗口须在 5–20 之间');
        check(g.probe, pp, ctx, 'fast_c2_limit', v => Number.isSafeInteger(v) && v >= 1 && v <= 19, 'invalid_range', '窗口故障阈值须在 1–19 之间');
        check(g.probe, pp, ctx, 'fast_c3_enabled', boolean);
        check(g.probe, pp, ctx, 'fast_c3_window', v => Number.isSafeInteger(v) && v >= 3 && v <= 20, 'invalid_range', '高延迟统计窗口须在 3–20 之间');
        check(g.probe, pp, ctx, 'fast_c3_rtt_ms', v => Number.isSafeInteger(v) && v >= 100 && v <= 5000, 'invalid_range', '平均延迟让位阈值须在 100–5000 毫秒之间');
      }
    }
    choice(g, path, ctx, 'fallback_mode', GROUP_FALLBACK_MODES.map(f => f.value));
    if (own(g, 'fallback_target') && g.fallback_target !== null) {
      target(g.fallback_target, path + '.fallback_target', ctx);
    }
  }
  function checkRule(r, path, parent = {}) {
    const ctx = typeof r?.id === 'string' ? { ...parent, rule_id: r.id } : parent;
    const required = ['id', 'enabled', 'match_type', 'network', 'target', 'port'];
    if (!fields(r, path, ctx, required, ['name', 'preset_id', 'custom_domains', 'custom_ips', 'protocol'])) return;
    checkId(r, path, ctx);
    check(r, path, ctx, 'enabled', boolean);
    check(r, path, ctx, 'name', isText);
    choice(r, path, ctx, 'match_type', ['preset', 'protocol', 'custom', 'any']);
    choice(r, path, ctx, 'network', NETWORK_OPTIONS.map(n => n.value));
    check(r, path, ctx, 'port', value => isText(value) && (value === '' || validatePortExpr(value, { required: true }).ok),
      'invalid_port', '目标端口须为空字符串或 1–65535 的端口列表');
    if (own(r, 'target')) target(r.target, path + '.target', ctx);
    check(r, path, ctx, 'preset_id', isText);
    if (r.match_type === 'preset' && !nonEmpty(r.preset_id)) fail(path + '.preset_id', 'required', '缺少预设 ID', ctx);
    if (r.match_type === 'protocol' && !r.protocol?.length) fail(path + '.protocol', 'required', '请选择至少一个协议', ctx);
    if (r.match_type === 'custom' && !r.custom_domains?.length && !r.custom_ips?.length) {
      fail(path, 'required', '自定义规则需要至少一条域名或地址', ctx);
    }
    array(r, path, ctx, 'protocol', (value, at) => {
      if (!PROTOCOL_OPTIONS.some(o => o.value === value)) fail(at, 'invalid_enum', '不支持该嗅探协议', ctx);
    });
    array(r, path, ctx, 'custom_domains', (value, at) => {
      if (!isText(value) || !nonEmpty(value) || !validateCustomDomainLine(value).ok) fail(at, 'invalid_domain', '自定义域名无效', ctx);
    });
    array(r, path, ctx, 'custom_ips', (value, at) => {
      if (!isText(value) || !nonEmpty(value) || !validateCustomIpLine(value).ok) fail(at, 'invalid_ip', '自定义地址或网段无效', ctx);
    });
  }
  function tree(obj, path, ctx) {
    if (own(obj, 'default_target')) target(obj.default_target, path + '.default_target', ctx);
    check(obj, path, ctx, 'global_ack', boolean);
    check(obj, path, ctx, 'global_ack_digest', isText);
    const seen = new Set();
    array(obj, path, ctx, 'outbound_order', (key, at) => {
      if (!isText(key) || !/^(?:main|direct|block|group:[A-Za-z0-9_-]{1,64}|node:[1-9][0-9]*(?:@(?=.*\S).+)?)$/.test(key)) {
        fail(at, 'invalid_target', '出站排序键无效', ctx);
      } else if (seen.has(key)) fail(at, 'duplicate_target', '出站排序键重复', ctx);
      else seen.add(key);
    });
    array(obj, path, ctx, 'rules', (rule, at) => checkRule(rule, at, ctx));
  }
  function gate(g, path, ctx) {
    if (!fields(g, path, ctx, gateKeys, [])) return;
    choice(g, path, ctx, 'ingress_mode', INGRESS_MODES.map(m => m.value));
    choice(g, path, ctx, 'ports', PORT_PRESETS.map(p => p.value));
    for (const key of ['udp', 'quic_block']) check(g, path, ctx, key, boolean);
    check(g, path, ctx, 'custom_ports', isText);
    if (g.ports === 'custom' && own(g, 'custom_ports') && (g.custom_ports == null || isText(g.custom_ports))) {
      const v = validatePortExpr(g.custom_ports, { required: true, maxSlots: 15 });
      if (!v.ok) fail(path + '.custom_ports', 'invalid_port', v.reason, ctx);
    }
  }
  function checkMember(m, path, ctx, seenMembers) {
    if (!fields(m, path, ctx, v2MemberRequired, v2MemberOptional)) return;
    const mid = m.id;
    if (typeof mid !== 'string' || !/^[A-Za-z0-9_-]{1,64}$/.test(mid)) {
      fail(path + '.id', 'invalid_id', '成员 ID 必须由 1–64 个英文字母、数字、下划线或连字符组成', ctx);
    } else if (seenMembers.has(mid)) {
      fail(path + '.id', 'duplicate_id', '同一策略卡内的成员 ID 不能重复', ctx);
    } else seenMembers.add(mid);
    check(m, path, ctx, 'enabled', boolean);
    for (const key of ['label', 'mac_hint']) check(m, path, ctx, key, isText);
    choice(m, path, ctx, 'match_mode', ['ip', 'mac', 'ip_mac']);
    choice(m, path, ctx, 'ipv6_mode', m.match_mode === 'ip' ? ['skip'] : m.match_mode === 'mac' ? ['mac'] : ['mac', 'skip']);
    if (m.match_mode !== 'mac' && !own(m, 'ip')) fail(path + '.ip', 'required', '缺少匹配 IP', ctx);
    if (m.match_mode !== 'ip' && !own(m, 'mac')) fail(path + '.mac', 'required', '缺少匹配 MAC', ctx);
    check(m, path, ctx, 'ip', value => isText(value) &&
      ((m.match_mode === 'mac' && value === '') || (m.match_mode === 'ip_mac' ? isValidIpv4(value) : isValidIpv4OrCidr(value))),
      'invalid_ip', m.match_mode === 'ip_mac' ? '联合匹配需要单个 IPv4 地址' : 'IPv4 地址或网段无效');
    check(m, path, ctx, 'mac', value => isText(value) &&
      ((m.match_mode === 'ip' && value === '') || isValidMac(value)), 'invalid_mac', '需要有效的单播 MAC 地址');
  }
  function device(c, path) {
    const ctx = typeof c?.id === 'string' ? { device_id: c.id } : {};
    if (!fields(c, path, ctx, v2DeviceRequired, v2DeviceOptional)) return;
    checkId(c, path, ctx);
    check(c, path, ctx, 'enabled', boolean);
    for (const key of ['name', 'icon']) check(c, path, ctx, key, isText);
    choice(c, path, ctx, 'mode', DEVICE_MODES.map(m => m.value));
    const seenMembers = new Set();
    array(c, path, ctx, 'members', (member, at) => checkMember(member, at, ctx, seenMembers));
    if (own(c, 'port_slot') && c.port_slot !== null) {
      if (!Number.isInteger(c.port_slot) || c.port_slot < 3341 || c.port_slot > 3399) {
        fail(path + '.port_slot', 'invalid_slot', '槽位必须为空或 3341–3399 的整数', ctx);
      } else if (slots.has(c.port_slot)) fail(path + '.port_slot', 'duplicate_slot', '入口槽位重复', ctx);
      else slots.add(c.port_slot);
    }
    if (own(c, 'gate')) gate(c.gate, path + '.gate', ctx);
    tree(c, path, ctx);
  }
  function document(raw) {
    const required = ['version', 'rev', 'updated_at', 'default_acl_mode', 'default_gate', 'devices', 'remaining_xray'];
    if (!fields(raw, '', {}, required, ['node_groups', 'main_target'])) return;
    check(raw, '', {}, 'version', v => v === SCHEMA_VERSION, 'unsupported_version', '不支持的配置版本');
    for (const key of ['rev', 'updated_at']) check(raw, '', {}, key, natural, 'type', '必须为非负安全整数');
    if (own(raw, 'main_target') && raw.main_target !== null) {
      const mt = raw.main_target;
      const isGrp = mt?.kind === 'group';
      if (fields(mt, 'main_target', {}, isGrp ? ['kind', 'group_id'] : ['kind'], isGrp ? ['label_snapshot'] : [])) {
        choice(mt, 'main_target', {}, 'kind', ['main', 'group']);
        if (isGrp) {
          check(mt, 'main_target', {}, 'group_id', v => typeof v === 'string' && /^[A-Za-z0-9_-]{1,64}$/.test(v), 'invalid_id', '主出口节点分组 ID 无效');
          check(mt, 'main_target', {}, 'label_snapshot', isText);
        }
      }
    }
    array(raw, '', {}, 'node_groups', (g, path) => checkNodeGroup(g, path));
    choice(raw, '', {}, 'default_acl_mode', [0, 'follow']);
    if (own(raw, 'default_gate')) gate(raw.default_gate, 'default_gate', {});
    array(raw, '', {}, 'devices', (card, path) => device(card, path));
    const rem = raw.remaining_xray;
    if (own(raw, 'remaining_xray') && fields(rem, 'remaining_xray', {}, treeKeys, [])) {
      tree(rem, 'remaining_xray', {});
    }
  }
  return { issues, document, checkRule };
}

function ruleShapeError(rule) {
  const validator = profileValidator();
  validator.checkRule(rule, 'rule');
  return validator.issues[0]?.message || '';
}

export function validateProfileStructure(raw) {
  const { document, issues } = profileValidator();
  document(raw);
  return { ok: issues.length === 0, issues, errors: issues.map(e => e.path + ' ' + e.message) };
}

function requireProfile(raw) {
  const validation = validateProfileStructure(raw);
  if (!validation.ok) {
    const error = new TypeError(validation.errors[0]);
    error.issues = validation.issues;
    throw error;
  }
  return raw;
}

function normalizeRuleTree(card = {}) {
  return {
    rules: (card.rules ?? []).map(r => createRule({
      ...r, enabled: r.enabled !== false && r.enabled !== '0', target: normalizeTarget(r.target),
    })),
    default_target: normalizeTarget(card.default_target ?? { kind: 'main' }),
    outbound_order: [...(card.outbound_order ?? ['direct', 'block', 'main'])],
    global_ack: Boolean(card.global_ack),
    global_ack_digest: String(card.global_ack_digest || ''),
  };
}

export function normalizeProfiles(raw) {
  if (Number.isSafeInteger(raw?.version) && raw.version > SCHEMA_VERSION) {
    return { ...JSON.parse(JSON.stringify(raw)), __futureSchema: true };
  }
  requireProfile(raw);
  const devices = (raw.devices || []).map(c => createDevice({ ...c, ...normalizeRuleTree(c) }));
  return requireProfile({
    version: SCHEMA_VERSION,
    rev: raw.rev ?? 1,
    updated_at: raw.updated_at ?? 0,
    default_gate: createDefaultGate({ ...raw.default_gate }),
    default_acl_mode: resolveDefaultKernelMode(raw) === 0 ? 0 : 'follow',
    devices,
    remaining_xray: normalizeRuleTree(raw.remaining_xray),
    ...(Array.isArray(raw.node_groups) ? { node_groups: raw.node_groups.map(createNodeGroup) } : {}),
    ...(raw.main_target && raw.main_target.kind === 'group' ? { main_target: normalizeTarget(raw.main_target) } : {}),
  });
}

// ==================== IP Stack Status & 4D Conflict Analysis ====================

export function isMemberIpv6Enabled(member) {
  const mm = member?.match_mode || 'ip';
  const mac = String(member?.mac || '').trim();
  const ipv6Mode = member?.ipv6_mode || (mm === 'ip' ? 'skip' : 'mac');
  return Boolean((mm === 'mac' || (mm === 'ip_mac' && ipv6Mode === 'mac')) && isValidMac(mac));
}

export function getDeviceIpStackStatus(card, { isRemaining = false, proxyIpv6 = false } = {}) {
  if (!proxyIpv6) {
    return {
      code: 'v4',
      label: 'IPv4',
      shortLabel: 'IPv4',
      dualStack: false,
      warn: false,
      tip: '当前未开启全局 IPv6 代理，仅处理 IPv4 流量',
    };
  }
  if (isRemaining) {
    return {
      code: 'v4v6',
      label: 'IPv4 + IPv6',
      shortLabel: '双栈',
      dualStack: true,
      warn: false,
      tip: '已开启 IPv6 代理：下方规则同时对 IPv4 与 IPv6 流量生效',
    };
  }
  const activeMembers = (card?.members || []).filter((m) => m.enabled !== false);
  if (!activeMembers.length) {
    return {
      code: 'standby',
      label: '待命',
      shortLabel: '待命模板',
      dualStack: false,
      warn: false,
      tip: '当前策略未启用任何适用设备，处于待命模板状态，不占用防火墙和 Xray 入站资源。',
    };
  }
  const v6Count = activeMembers.filter(isMemberIpv6Enabled).length;
  if (v6Count === activeMembers.length) {
    return {
      code: 'v4v6',
      label: 'IPv4 + IPv6',
      shortLabel: '双栈',
      dualStack: true,
      warn: false,
      tip: activeMembers.length === 1 && activeMembers[0].match_mode === 'ip_mac'
        ? 'IPv4 同时校验 IP 和 MAC，IPv6 仅按 MAC 匹配。'
        : '所有适用设备均按 MAC 覆盖 IPv4 与 IPv6 流量。',
    };
  }
  if (v6Count > 0) {
    return {
      code: 'v4v6_partial',
      label: '部分双栈',
      shortLabel: '部分仅 IPv4',
      dualStack: true,
      warn: true,
      tip: `共 ${activeMembers.length} 台适用设备，其中 ${activeMembers.length - v6Count} 台采用纯 IP/CIDR 或跳过 IPv6，其 IPv6 流量将继续匹配后续策略。`,
    };
  }
  return {
    code: 'v4_only',
    label: '仅 IPv4',
    shortLabel: '仅匹配 IPv4',
    dualStack: false,
    warn: true,
    tip: '当前适用设备仅匹配 IPv4，IPv6 流量将继续匹配后续策略或剩余主机。需要接管双栈请改用 IP + MAC 或仅 MAC。',
  };
}

function memberScope(card, member, cardType, proxyIpv6) {
  const mm = member.match_mode || 'ip';
  const ip = String(member.ip || '').trim();
  const mac = String(member.mac || '').trim().toUpperCase();
  const ipv6Mode = member.ipv6_mode || (mm === 'ip' ? 'skip' : 'mac');
  const v4Range = mm !== 'mac' ? parseIpv4Range(ip) : null;
  const v4Active = mm === 'mac' ? isValidMac(mac) : Boolean(v4Range) && (mm !== 'ip_mac' || isValidMac(mac));
  const v6Active = Boolean(proxyIpv6 && (mm === 'mac' || (mm === 'ip_mac' && ipv6Mode === 'mac')) && isValidMac(mac));
  return {
    id: card.id,
    memberId: member.id,
    memberLabel: member.label || formatMemberTarget(member) || '未命名设备',
    name: cardDisplayName(card),
    cardType,
    match_mode: mm,
    ip,
    mac: isValidMac(mac) ? mac : '',
    v4Range,
    isCidr: Boolean(v4Range?.isCidr),
    v4Active,
    v6Active,
  };
}

function compareScopes(upper, lower) {
  // Returns { v4: 'none'|'full'|'partial'|'neighbor', v6: 'none'|'full' }
  let v4 = 'none';
  if (upper.v4Active && lower.v4Active) {
    if (upper.match_mode === 'mac') {
      if (lower.match_mode === 'mac' || lower.match_mode === 'ip_mac') {
        if (upper.mac === lower.mac) v4 = 'full';
      } else {
        v4 = 'neighbor';
      }
    } else if (upper.match_mode === 'ip') {
      if (lower.match_mode === 'mac') {
        v4 = 'neighbor';
      } else if (upper.v4Range && lower.v4Range) {
        if (upper.v4Range.start <= lower.v4Range.start && upper.v4Range.end >= lower.v4Range.end) {
          v4 = 'full';
        } else if (upper.v4Range.start <= lower.v4Range.end && upper.v4Range.end >= lower.v4Range.start) {
          v4 = 'partial';
        }
      }
    } else if (upper.match_mode === 'ip_mac') {
      if (lower.match_mode === 'ip_mac' && upper.v4Range && lower.v4Range) {
        const ipSame = upper.v4Range.start <= lower.v4Range.start && upper.v4Range.end >= lower.v4Range.end;
        if (ipSame && upper.mac === lower.mac) v4 = 'full';
      } else if (lower.match_mode === 'ip' && upper.v4Range && lower.v4Range) {
        if (upper.v4Range.start <= lower.v4Range.end && upper.v4Range.end >= lower.v4Range.start) {
          v4 = 'partial';
        }
      } else if (lower.match_mode === 'mac' && upper.mac === lower.mac) {
        v4 = 'partial';
      }
    }
  }

  let v6 = 'none';
  if (upper.v6Active && lower.v6Active && upper.mac && lower.mac && upper.mac === lower.mac) {
    v6 = 'full';
  }
  return { v4, v6 };
}

function probeMemberAgainstPrior(s, priorScopes) {
  const upperHits = [];
  let v4Covered = false;
  let v4Partial = false;
  let v4Neighbor = false;
  let v6Covered = false;
  let fullBlocker = null;
  const ranges = [];

  for (const up of priorScopes) {
    const cmp = compareScopes(up, s);
    if (cmp.v4 === 'none' && cmp.v6 === 'none') continue;
    if (cmp.v4 === 'neighbor' && cmp.v6 === 'none') {
      const sameName = up.memberLabel && s.memberLabel && up.memberLabel === s.memberLabel;
      if (!sameName) continue;
      v4Neighbor = true;
    }
    if (cmp.v4 === 'full') v4Covered = true;
    if (cmp.v4 === 'partial') v4Partial = true;
    if (cmp.v4 === 'partial' && up.match_mode === 'ip' && s.v4Range) {
      ranges.push(up.v4Range);
    }
    if (cmp.v6 === 'full') v6Covered = true;
    if ((cmp.v4 === 'full' || !s.v4Active) && (cmp.v6 === 'full' || !s.v6Active)) {
      if (!fullBlocker) fullBlocker = up;
    }
    upperHits.push({
      id: up.id,
      memberId: up.memberId,
      name: up.name,
      cardType: up.cardType,
      isCidr: up.isCidr,
      v4: cmp.v4,
      v6: cmp.v6,
    });
  }

  if (!upperHits.length) return null;
  if (!v4Covered && ranges.length) {
    let next = s.v4Range.start;
    for (const range of ranges.sort((a, b) => a.start - b.start)) {
      if (range.start > next) break;
      next = Math.max(next, range.end + 1);
    }
    v4Covered = next > s.v4Range.end;
  }

  let level = 'partial_overlap';
  let badge = '⚠ 部分重叠';
  let summary = '';
  const primary = fullBlocker || upperHits[0];
  const v4FullyShadowed = !s.v4Active || v4Covered;
  const v6FullyShadowed = !s.v6Active || v6Covered;

  if (v4FullyShadowed && v6FullyShadowed && (v4Covered || v6Covered)) {
    level = 'full_shadow';
    badge = '⚠ 已被遮蔽';
    summary = `上方策略【${primary.name}】优先级更高并已完全覆盖设备「${s.memberLabel}」，此成员不会收到流量。`;
  } else if (v4Covered && s.v6Active && !v6Covered) {
    level = 'v4_only_shadow';
    badge = '⚠ IPv4 被接管';
    summary = `上方策略【${primary.name}】已优先接管「${s.memberLabel}」的 IPv4 流量；此处仅对 IPv6 生效。`;
  } else if (v6Covered && s.v4Active && !v4Covered) {
    level = 'v6_only_shadow';
    badge = '⚠ IPv6 被接管';
    summary = `上方策略【${primary.name}】已按相同 MAC 优先接管「${s.memberLabel}」的 IPv6 流量；此处仅对 IPv4 生效。`;
  } else if (v4Neighbor && !v4Partial) {
    level = 'neighbor_dependent';
    badge = 'ℹ 可能重叠';
    summary = `上方策略【${primary.name}】与「${s.memberLabel}」可能指向同一终端（取决于路由器当前 ARP 邻居绑定）。`;
  } else {
    level = 'partial_overlap';
    badge = '⚠ 部分地址重叠';
    summary = `「${s.memberLabel}」与上方策略【${primary.name}】存在部分网段或条件重叠，重叠部分优先命中上方策略。`;
  }

  if (v4Covered && !fullBlocker && upperHits.length > 1) {
    const names = [...new Set(upperHits.filter(h => h.v4 !== 'neighbor' || h.v6 === 'full').map(h => h.name))];
    summary = '上方多张策略【' + names.join('、') + '】共同覆盖「' + s.memberLabel + '」' +
      (v6FullyShadowed ? '的全部匹配范围。' : '的 IPv4 范围，IPv6 仍可命中。');
  }
  return {
    memberId: s.memberId,
    memberLabel: s.memberLabel,
    level,
    badge,
    summary,
    primaryUpstream: primary,
    fullBlocker,
    upstreams: upperHits,
  };
}

// Two-phase per-card analysis: siblings in the same policy card share one subchain and never conflict with each other.
export function analyzeCardConflicts(profiles, { proxyIpv6 = false, mainMode = 7 } = {}) {
  const result = new Map(); // cardId -> ConflictReport (with memberConflicts map)
  const activeCards = (profiles?.devices || []).filter(c => isDeviceActive(c, mainMode));
  const priorScopes = [];

  for (const card of activeCards) {
    const curScopes = (card.members || [])
      .filter(m => m.enabled !== false)
      .map(m => memberScope(card, m, 'device', proxyIpv6));
    const memberConflicts = {};
    const hitList = [];

    for (const s of curScopes) {
      const hit = probeMemberAgainstPrior(s, priorScopes);
      if (hit) {
        memberConflicts[s.memberId] = hit;
        hitList.push(hit);
      }
    }

    // Commit current card's members to priorScopes AFTER probing all siblings
    for (const s of curScopes) priorScopes.push(s);

    if (!hitList.length) continue;
    const allFull = curScopes.length > 0 && hitList.length === curScopes.length && hitList.every(h => h.level === 'full_shadow');
    const someFull = hitList.some(h => h.level === 'full_shadow');
    const first = hitList.find(h => h.level === 'full_shadow') || hitList[0];
    const allUpstreams = hitList.flatMap(h => h.upstreams);
    const uniqueUpstreamIds = [...new Set(allUpstreams.map(u => u.id))];

    let level = first.level;
    let badge = first.badge;
    let summary = first.summary;

    if (allFull) {
      level = 'full_shadow';
      badge = '⚠ 已被上方策略遮蔽';
      summary = curScopes.length === 1
        ? `上方策略【${first.primaryUpstream.name}】优先级更高并已完全覆盖本策略匹配范围，本策略不会收到流量。`
        : `本策略内全部 ${curScopes.length} 台启用设备均已被上方策略覆盖，本策略不会收到流量。`;
    } else if (someFull && curScopes.length > 1) {
      const shadowedNames = hitList.filter(h => h.level === 'full_shadow').map(h => h.memberLabel);
      level = 'partial_overlap';
      badge = `⚠ ${shadowedNames.length} 台设备被遮蔽`;
      summary = `本策略内设备【${shadowedNames.join('、')}】已被上方策略完全覆盖，其余设备仍正常工作。`;
    }

    result.set(card.id, {
      cardId: card.id,
      cardType: 'device',
      level,
      badge,
      summary,
      primaryUpstream: first.primaryUpstream,
      canSafePauseUpstream: allFull && uniqueUpstreamIds.length === 1 && Boolean(first.fullBlocker) && !first.fullBlocker.isCidr,
      upstreams: allUpstreams,
      memberConflicts,
    });
  }
  return result;
}

// ==================== Outbounds, CN Protection & Rule Helpers ====================

export function isOnDemandProtocolUnsupported(rule) {
  if (normalizeTarget(rule?.target).kind === 'direct') return false;
  if (rule?.match_type === 'protocol' || rule?.match_type === 'any') return true;
  if (rule?.match_type !== 'custom') return false;
  return !rule.custom_domains?.some(isProjectableDomain) && !rule.custom_ips?.length;
}

export function hasActiveDirectRule(rules = []) {
  return rules.some((r) => r.enabled !== false && normalizeTarget(r.target).kind === 'direct');
}

function cnPreset(presets, customPresets = []) {
  try {
    const record = presets.find(p => p.id === 'chnlist' && !p.custom && !p.customPreset &&
      Array.isArray(p.site) && Array.isArray(p.ip));
    if (!record) return null;
    const resolved = createPresetCatalog(presets, customPresets).resolve('chnlist');
    return resolved.status === 'exact' && resolved.domains.includes('geosite:cn') &&
      resolved.ips.includes('geoip:cn') && resolved.ips.includes('geoip:private') ? record : null;
  } catch {
    return null;
  }
}

// Before the complete rule, an earlier non-direct match can preempt part of
// CN traffic. Its absence cannot be proven from a display sample or the label.
export function hasCnDirectProtection(rules = [], presets = [], customPresets = []) {
  for (const r of rules) {
    if (!r.enabled) continue;
    if (normalizeTarget(r.target).kind !== 'direct') return false;
    if (r.match_type === 'preset' && r.preset_id === 'chnlist' &&
        r.network === 'tcp,udp' && r.port === '') return !!cnPreset(presets, customPresets);
  }
  return false;
}

// Pure-global consent covers this effective rule order, resolved catalog and
// the source priority leading up to this device. Ignore inactive rules,
// names, icons, MAC hints, outbound display order and confirmation fields.
export function globalRiskKey(profiles, card, gate, ctx) {
  const id = card.id || 'remaining_xray';
  const scope = [];
  for (const c of profiles.devices) {
    if (!isDeviceActive(c, ctx.mainMode ?? 7)) continue;
    const members = (c.members || [])
      .filter(m => m.enabled !== false)
      .map(m => [m.match_mode, m.match_mode === 'mac' ? '' : m.ip, m.match_mode === 'ip' ? '' : m.mac, m.ipv6_mode]);
    scope.push([c.id, c.mode, members]);
    if (c.id === id) break;
  }
  const rules = card.rules.filter(r => r.enabled).map(r => [
    r.id, r.match_type, r.network, r.port, targetToKey(r.target),
    r.match_type === 'preset' ? r.preset_id : r.match_type === 'protocol' ? r.protocol :
      r.match_type === 'custom' ? [r.custom_domains, r.custom_ips] : null,
  ]);
  return previewToken('global', [id, scope, rules, gate, targetToKey(card.default_target),
    profiles.default_acl_mode, planContextKey(ctx)]);
}

export function isServerGlobalDigest(digest) {
  return typeof digest === 'string' && /^sha256:[0-9a-f]{64}$/.test(digest);
}

export function globalAcknowledged(profiles, card, gate, ctx) {
  if (card?.global_ack !== true || !card.global_ack_digest) return false;
  const jsKey = globalRiskKey(profiles, card, gate, ctx);
  if (card.global_ack_digest === jsKey) return true;
  const id = card.id || 'remaining_xray';
  const bound = ctx?.serverGlobalAcks?.[id];
  return Boolean(bound && bound.serverDigest === card.global_ack_digest && bound.jsKey === jsKey);
}

export function hasActiveProxyOrBlockRule(rules = []) {
  return rules.some((r) => {
    if (r.enabled === false) return false;
    const k = normalizeTarget(r.target).kind;
    return k === 'main' || k === 'node' || k === 'group' || k === 'block';
  });
}

export function resolveMainTargetInfo(mainTarget, nodes = [], currentNode = null, nodeGroups = []) {
  if (mainTarget && mainTarget.kind === 'group' && mainTarget.group_id) {
    const resolved = resolveNodeTarget(mainTarget, nodes, currentNode, [], nodeGroups);
    const grp = resolved.group || null;
    const strat = grp ? getGroupStrategyInfo(grp.strategy).shortLabel : '虚拟节点';
    const label = grp?.name || mainTarget.label_snapshot || resolved.label || '虚拟节点';
    return {
      isVirtual: true,
      group: grp,
      groupId: mainTarget.group_id,
      label,
      strategyLabel: strat,
      optionLabel: `${label} [${strat}]`,
      problem: validResolution(resolved) ? '' : (resolved.reason || '虚拟节点不可用'),
      resolved,
    };
  }
  const label = currentNode?.name || '跟随主节点';
  return {
    isVirtual: false,
    group: null,
    groupId: '',
    label,
    strategyLabel: '',
    optionLabel: label,
    problem: shuntNodeProblem(currentNode),
    resolved: null,
  };
}

export function buildOrderedOutbounds(
  rules,
  defaultTarget,
  savedOrder = [],
  nodes,
  currentNode = null,
  options = {}
) {
  const includeDefault = options.includeDefault !== false;
  const includeSystemWhite = Boolean(options.includeSystemWhite);
  const includeSystemBlack = Boolean(options.includeSystemBlack);
  const includeImplicitDirect = Boolean(options.includeImplicitDirect);
  const nodeGroups = options.nodeGroups || [];
  const mainTarget = options.mainTarget || null;
  const referenced = new Map();
  const ensure = (target) => {
    const t = normalizeTarget(target);
    const key = resolveOutboundKey(t, nodes, currentNode, nodeGroups);
    if (!referenced.has(key)) {
      referenced.set(key, {
        key,
        target: t,
        activeRuleIds: [],
        pausedRuleIds: [],
        isDefault: false,
        isSystemWhite: false,
        isSystemBlack: false,
        isImplicitDirect: false,
      });
    }
    return referenced.get(key);
  };

  if (includeSystemWhite) {
    ensure({ kind: 'direct' }).isSystemWhite = true;
  }
  for (const r of rules) {
    const entry = ensure(r.target);
    if (r.enabled !== false) {
      entry.activeRuleIds.push(r.id);
    } else {
      entry.pausedRuleIds.push(r.id);
    }
  }
  if (includeSystemBlack) {
    ensure({ kind: 'main' }).isSystemBlack = true;
  }
  if (includeImplicitDirect) {
    ensure({ kind: 'direct' }).isImplicitDirect = true;
  }
  if (includeDefault && defaultTarget) {
    const defEntry = ensure(defaultTarget);
    defEntry.isDefault = true;
  }

  const defaultRank = (key) => {
    if (key === 'direct') return 0;
    if (key === 'block') return 1;
    if (key === 'main') return 2;
    return 3;
  };

  const keys = Array.from(referenced.keys());
  const savedIdx = new Map();
  if (Array.isArray(savedOrder)) {
    savedOrder.forEach((k, i) => {
      if (typeof k !== 'string') return;
      const key = k.startsWith('node:') && k.includes('@')
        ? resolveOutboundKey(keyToTarget(k, nodes), nodes, currentNode)
        : k;
      if (!savedIdx.has(key)) savedIdx.set(key, i);
    });
  }

  const ordered = [];
  const inSaved = keys.filter((k) => savedIdx.has(k)).sort((a, b) => savedIdx.get(a) - savedIdx.get(b));
  const notInSaved = keys.filter((k) => !savedIdx.has(k)).sort((a, b) => defaultRank(a) - defaultRank(b));

  if (inSaved.length === 0) {
    ordered.push(...notInSaved);
  } else {
    const headNew = notInSaved.filter((k) => defaultRank(k) <= 1);
    const tailNew = notInSaved.filter((k) => defaultRank(k) > 1);
    ordered.push(...headNew, ...inSaved, ...tailNew);
  }

  let proxyColorIdx = 0;
  const shownStats = new Set();
  return ordered.map((key) => {
    const info = referenced.get(key);
    const resolved = resolveNodeTarget(info.target, nodes, currentNode, [], nodeGroups, mainTarget);
    const kind = info.target.kind;
    let label = resolved.label || '未知出站';
    let subLabel = '';
    let statsTag = resolved.statsTag || '';
    let color = { stroke: '#38bdf8', soft: 'rgba(56,189,248,0.14)', border: 'rgba(56,189,248,0.42)', text: '#7dd3fc' };
    let cfgErr = '';
    let latency = '';
    const isVirtualMain = kind === 'main' && Boolean(resolved.isVirtualMain);

    if (kind === 'direct') {
      label = 'Xray直连';
      subLabel = 'DIRECT';
      statsTag = 'direct';
      color = { stroke: '#34d399', soft: 'rgba(52,211,153,0.14)', border: 'rgba(52,211,153,0.42)', text: '#6ee7b7' };
    } else if (kind === 'block') {
      label = 'Xray屏蔽';
      subLabel = 'REJECT';
      statsTag = 'block';
      color = { stroke: '#fb7185', soft: 'rgba(251,113,133,0.14)', border: 'rgba(251,113,133,0.44)', text: '#fda4af' };
    } else if (kind === 'group') {
      label = resolved.label;
      subLabel = resolved.group ? getGroupStrategyInfo(resolved.group.strategy).shortLabel : '虚拟节点';
      cfgErr = resolved.status !== 'exact' ? (resolved.reason || '虚拟节点不可用') : '';
      color = { stroke: '#a78bfa', soft: 'rgba(167,139,250,0.14)', border: 'rgba(167,139,250,0.44)', text: '#c4b5fd' };
    } else if (kind === 'main') {
      if (isVirtualMain) {
        label = resolved.label;
        subLabel = resolved.group ? getGroupStrategyInfo(resolved.group.strategy).shortLabel : '虚拟节点';
        statsTag = resolved.statsTag || '';
        cfgErr = resolved.status !== 'exact' ? (resolved.reason || '虚拟节点不可用') : '';
        color = { stroke: '#a78bfa', soft: 'rgba(167,139,250,0.14)', border: 'rgba(167,139,250,0.44)', text: '#c4b5fd' };
      } else {
        label = resolved.label;
        subLabel = '主节点';
        statsTag = resolved.statsTag || '';
        latency = resolved.node?.latency ?? '';
        if (resolved.reason) cfgErr = resolved.reason;
        color = OUTBOUND_PALETTE[proxyColorIdx % OUTBOUND_PALETTE.length];
        proxyColorIdx++;
      }
    } else if (kind === 'node') {
      if (resolved.node) {
        label = resolved.node.name;
        subLabel = resolved.node.group || resolved.node.typeName || `节点 #${resolved.node.id}`;
        statsTag = resolved.statsTag;
        cfgErr = resolved.node.cfgErr || (resolved.status === 'unsupported' ? resolved.reason : '');
        latency = resolved.node.latency ?? '';
      } else {
        label = resolved.label;
        subLabel = '请重新选择';
        cfgErr = resolved.reason || '节点不存在';
      }
      color = OUTBOUND_PALETTE[proxyColorIdx % OUTBOUND_PALETTE.length];
      proxyColorIdx++;
    } else {
      cfgErr = resolved.reason || '未识别目标';
      color = { stroke: '#94a3b8', soft: 'rgba(148,163,184,0.12)', border: 'rgba(148,163,184,0.36)', text: '#cbd5e1' };
    }

    const hasSystemRef = Boolean(info.isSystemWhite || info.isSystemBlack || info.isImplicitDirect);
    const pausedOnly = info.activeRuleIds.length === 0 && !info.isDefault && !hasSystemRef && info.pausedRuleIds.length > 0;
    const systemOnly = info.activeRuleIds.length === 0 && info.pausedRuleIds.length === 0 && !info.isDefault && hasSystemRef;
    const statsDedupeKey = statsTag || (resolved.groupId ? `group:${resolved.groupId}` : '');
    const sharedStats = !!statsDedupeKey && shownStats.has(statsDedupeKey);
    if (statsDedupeKey) shownStats.add(statsDedupeKey);

    return {
      ...info,
      target: kind === 'node' && resolved.node
        ? { ...info.target, node_id: String(resolved.node.id) }
        : info.target,
      orderKey: kind === 'node' && resolved.node
        ? targetToKey({ ...info.target, node_id: String(resolved.node.id) })
        : targetToKey(info.target),
      resolvedNodeId: resolved.node?.id != null ? String(resolved.node.id) : '',
      kind,
      isVirtualMain,
      label,
      subLabel,
      statsTag,
      color,
      cfgErr,
      latency,
      sharedStats,
      referenceKey: referenceChoiceKey(info.target, resolved.node),
      resolveStatus: resolved.status,
      reboundFromId: resolved.reboundFromId || '',
      balancerTag: resolved.balancerTag || '',
      groupId: resolved.groupId || '',
      groupStrategy: resolved.strategy || '',
      groupMemberTags: resolved.memberTags || [],
      selectedMember: resolved.selectedMember || null,
      pausedOnly,
      systemOnly,
    };
  });
}

// Group physical proxy nodes into optgroup sections aligned with NodesApp
// (本地节点 first, then each airport subscription by user-configured alias).
export function buildGroupedNodeOptions(nodes = [], nodeSections = []) {
  const list = Array.isArray(nodes) ? nodes : [];
  const sections = Array.isArray(nodeSections) ? nodeSections : [];
  if (!sections.length) {
    return list.length ? [{ key: 'all', label: '指定代理节点', isSubscribe: false, nodes: list }] : [];
  }
  const byId = new Map(list.map((n) => [String(n.id), n]));
  const seen = new Set();
  const localNodes = [];
  const subGroups = [];

  for (const sec of sections) {
    const isSub = Boolean(sec.isSubscribe);
    const bucket = [];
    for (const hn of sec.nodes || []) {
      const nid = String(hn.id || '');
      if (!nid || seen.has(nid)) continue;
      seen.add(nid);
      const cat = byId.get(nid);
      bucket.push(
        cat
          ? {
              ...cat,
              typeLabel: cat.typeLabel || hn.typeLabel || cat.typeName || '',
              typeName: cat.typeName || hn.typeLabel || '',
              latency: cat.latency || hn.latency || '',
            }
          : {
              id: nid,
              identity: String(hn.identity || ''),
              name: String(hn.name || `节点 #${nid}`),
              type: Number(hn.type),
              typeLabel: String(hn.typeLabel || ''),
              typeName: String(hn.typeLabel || ''),
              group: isSub ? String(sec.label || '') : '',
              ss_obfs: String(hn.ss_obfs || ''),
              shuntSupported: hn.shuntSupported !== false,
              cfgErr: hn.cfgErr || null,
              latency: hn.latency || '',
            }
      );
    }
    if (!bucket.length) continue;
    if (!isSub) {
      localNodes.push(...bucket);
    } else {
      subGroups.push({
        key: String(sec.key || `sub:${sec.label || ''}`),
        label: String(sec.label || '订阅节点'),
        isSubscribe: true,
        nodes: bucket,
      });
    }
  }

  const extraNodes = [];
  for (const n of list) {
    const nid = String(n.id || '');
    if (!nid || seen.has(nid)) continue;
    seen.add(nid);
    extraNodes.push(n);
  }
  if (extraNodes.length) localNodes.push(...extraNodes);

  const out = [];
  if (localNodes.length) {
    out.push({ key: '__local__', label: '本地节点', isSubscribe: false, nodes: localNodes });
  }
  out.push(...subGroups);
  return out;
}

const NODE_TYPE_SHORT_LABELS = {
  0: 'SS',
  1: 'SSR',
  3: 'VMess',
  4: 'VLESS',
  5: 'Trojan',
  6: 'Naïve',
  7: 'TUIC',
  8: 'Hysteria2',
  9: 'AnyTLS',
  10: '链式代理',
  11: 'SOCKS5',
};

export function formatPhysicalNodeOptionLabel(node, displayIdx = '', suffix = '') {
  if (!node) return '';
  const idx = displayIdx !== '' && displayIdx !== null && displayIdx !== undefined ? String(displayIdx) : '';
  const idxPart = idx ? `${idx}. ` : '';
  const proto = String(node.typeLabel || node.typeName || NODE_TYPE_SHORT_LABELS[Number(node.type)] || '节点').trim() || '节点';
  const name = String(node.name || `节点 #${node.id || ''}`).trim();
  const lat = node.latency && /^\d+$/.test(String(node.latency)) ? ` · ${node.latency}ms` : '';
  const tail = suffix ? ` · ${suffix}` : '';
  return `${idxPart}【${proto}】${name}${lat}${tail}`;
}

export function formatVirtualNodeOptionLabel(group, vSeq = 0, memberCount = null) {
  if (!group) return '';
  const seqNum = Number(vSeq) || 0;
  const seqPart = seqNum > 0 ? `V${seqNum}. ` : '';
  const strat = getGroupStrategyInfo(group.strategy).label;
  const cnt = memberCount !== null && memberCount !== undefined
    ? Number(memberCount) || 0
    : (Array.isArray(group.members) ? group.members.length : 0);
  return `${seqPart}【虚拟节点】${group.name || group.id || '虚拟节点'} · ${strat} (${cnt}节点)`;
}

// ==================== Formatters & Descriptions ====================

export function normalizeTrafficStats(raw) {
  if (!raw || typeof raw !== 'object') {
    return { ready: false, status: 'unavailable', summary: {}, stats: {} };
  }
  const summary = raw.summary || {};
  const readyFlag = summary.traffic_ready !== undefined ? summary.traffic_ready : raw.traffic_ready;
  const age = raw.updated_at ? Date.now() / 1000 - Number(raw.updated_at) : 0;
  const stale = raw.stale === true || age > 30;
  const problem = raw.paused ? 'paused' : raw.error ? 'error' : raw.enabled === 0 ? 'disabled' :
    stale ? 'stale' : Number(readyFlag || 0) !== 1 ? 'unavailable' : '';
  const ready = !problem;
  const status = problem || 'ready';
  return {
    ready,
    status,
    summary,
    stats: raw.stats || {},
  };
}

export function formatBytes(bytes) {
  const n = Number(bytes);
  if (!Number.isFinite(n) || n < 0) return '0 B';
  if (n < 1024) return `${Math.round(n)} B`;
  const units = ['KB', 'MB', 'GB', 'TB'];
  let val = n / 1024;
  let u = 0;
  while (val >= 1024 && u < units.length - 1) {
    val /= 1024;
    u++;
  }
  return val >= 100 ? `${val.toFixed(0)} ${units[u]}` : val >= 10 ? `${val.toFixed(1)} ${units[u]}` : `${val.toFixed(2)} ${units[u]}`;
}

export function formatLatency(raw) {
  if (raw === null || raw === undefined) return { text: '', level: 'na' };
  const s = String(raw).trim();
  if (!s) return { text: '', level: 'na' };
  const lower = s.toLowerCase();
  if (lower === 'need_enable') {
    return { text: '需启用', level: 'na' };
  }
  if (lower === 'failed' || lower === 'failed!' || lower === 'timeout' || lower === 'timeout!' || lower === 'config_err') {
    return { text: lower.startsWith('timeout') ? '超时' : '失败', level: 'bad' };
  }
  const num = Number(s.replace(/ms$/i, '').trim());
  if (Number.isFinite(num) && num >= 0) {
    const rounded = Math.round(num);
    const level = rounded <= 100 ? 'fast' : rounded <= 200 ? 'good' : rounded <= 350 ? 'mid' : 'bad';
    return { text: `${rounded}ms`, level };
  }
  return { text: s, level: 'na' };
}

export function describeGateShort(gate) {
  const parts = [];
  if (gate.ports === 'all') parts.push('全端口');
  else if (gate.ports === 'web') parts.push('80,443');
  else if (gate.ports === '443') parts.push('443');
  else if (gate.ports === 'custom' && gate.custom_ports) parts.push(gate.custom_ports);
  else parts.push('常用端口');

  parts.push(gate.udp ? 'UDP 开' : 'UDP 关');
  if (gate.quic_block) parts.push('禁 QUIC');
  return parts;
}

export function describeRuleCondition(rule, presets = []) {
  const chips = [];
  if (rule.match_type === 'protocol' && rule.protocol?.length) {
    chips.push(rule.protocol.map((p) => p.toUpperCase()).join('/'));
  } else if (rule.match_type === 'preset' && rule.preset_id) {
    const p = presets.find((x) => x.id === rule.preset_id);
    if (!p) chips.push(`⚠缺失:${rule.preset_id}`);
    else if ((p.label || p.name) !== rule.name) chips.push(p.label || p.name);
  } else if (rule.match_type === 'custom') {
    const dCount = rule.custom_domains?.length || 0;
    const iCount = rule.custom_ips?.length || 0;
    if (dCount && iCount) chips.push(`${dCount}域或${iCount}IP`);
    else if (dCount) chips.push(`${dCount}域名`);
    else if (iCount) chips.push(`${iCount}IP`);
  } else if (rule.match_type === 'any') {
    chips.push('任意目标');
  }

  if (rule.network && rule.network !== 'tcp,udp') {
    chips.push(rule.network.toUpperCase());
  }
  if (rule.port) {
    chips.push(`:${rule.port}`);
  }
  return chips;
}

// ==================== Accurate Xray Physical Rule Compilation Preview ====================

// Keep display metadata and samples separate from the materialized rule
// conditions. A duplicate, missing or corrupt entry must never be previewed
// using the first matching object.
export function presetChoices(presets) {
  const catalog = createPresetCatalog(presets);
  const choices = new Map();
  for (const item of presets) {
    if (choices.has(item.id)) continue;
    const resolved = catalog.resolve(item.id);
    const name = item.name || item.label || item.id;
    choices.set(item.id, { ...item, name, status: resolved.status,
      problem: resolved.status === 'exact' ? '' : presetMessage(item.id, resolved.status) });
  }
  return [...choices.values()];
}

export const PRESET_CATEGORY_ORDER = ['代理与平台', '流媒体与娱乐', '网络与工具', '直连推荐'];
export const PRESET_DIRECT_ORDER = ['chnlist', 'cn', 'google-cn', 'apple-cn', 'microsoft-cn', 'games-cn'];
const PRESET_MEDIA_SET = new Set([
  'media', 'youtube', 'netflix', 'disney', 'max', 'primevideo',
  'appletv', 'spotify', 'tiktok', 'bilibili', 'bahamut', 'games', 'pubg',
]);
const PRESET_TOOLS_SET = new Set(['networktest', 'connectivity-check', 'trackerslist']);
export const FANCYSS_RULES_GITHUB_BASE = 'https://github.com/hq450/fancyss/blob/3.0/rules_ng2';

export function getPresetCategory(item, meta = null) {
  if (item?.custom || item?.customPreset || item?.extra) return '定制规则';
  const id = String(item?.id || '');
  const policy = String(meta?.policy || item?.policy || 'proxy').toLowerCase();
  if (PRESET_DIRECT_ORDER.includes(id) || policy === 'direct') return '直连推荐';
  if (PRESET_TOOLS_SET.has(id)) return '网络与工具';
  if (PRESET_MEDIA_SET.has(id)) return '流媒体与娱乐';
  return '代理与平台';
}

export function getPresetIcon(item, meta = null) {
  const id = String(item?.id || '');
  const policy = String(meta?.policy || item?.policy || 'proxy').toLowerCase();
  if (item?.custom || item?.customPreset || item?.extra) return '🧩';
  if (policy === 'direct') return '🟢';
  const map = {
    ai: '🤖', openai: '🤖', claude: '🧠', gemini: '✨',
    telegram: '✈️', twitter: '💬', 'social-media': '💬', discord: '🎧',
    github: '💻', google: '🌐', apple: '🍎', cloudflare: '☁️', 'cloudflare-cdn': '🌩️',
    media: '🎬', youtube: '▶️', netflix: '🎞️', disney: '🏰',
    max: '🎥', primevideo: '📺', appletv: '📱', spotify: '🎵',
    tiktok: '🎶', bilibili: '📼', bahamut: '🐉', games: '🎮', pubg: '🎯',
    networktest: '📈', 'connectivity-check': '🧭', trackerslist: '🧲',
    microsoft: '🪟', scholar: '🎓', bybit: '💸', cryptocurrency: '₿',
    paypal: '💳', proxy: '🛡️', gfw: '🚧',
  };
  if (map[id]) return map[id];
  return policy === 'neutral' ? '🟡' : '🔵';
}

export function groupBuiltinPresets(presets = [], metaItems = {}) {
  const buckets = new Map();
  const extraOrder = [];
  for (const item of presets || []) {
    if (!item || !item.id) continue;
    const cat = getPresetCategory(item, metaItems?.[item.id] || null);
    if (!buckets.has(cat)) {
      buckets.set(cat, []);
      if (!PRESET_CATEGORY_ORDER.includes(cat)) extraOrder.push(cat);
    }
    buckets.get(cat).push(item);
  }
  const directBucket = buckets.get('直连推荐');
  if (directBucket && directBucket.length > 1) {
    directBucket.sort((a, b) => {
      const ia = PRESET_DIRECT_ORDER.indexOf(String(a.id || ''));
      const ib = PRESET_DIRECT_ORDER.indexOf(String(b.id || ''));
      return (ia === -1 ? 999 : ia) - (ib === -1 ? 999 : ib);
    });
  }
  const groups = [];
  for (const cat of [...PRESET_CATEGORY_ORDER, ...extraOrder]) {
    const items = buckets.get(cat);
    if (items && items.length) {
      groups.push({ key: cat, label: cat, items });
    }
  }
  return groups;
}

export function getPresetRuleGithubUrl(assetType, assetName) {
  const dir = assetType === 'ip' ? 'ip' : 'site';
  return `${FANCYSS_RULES_GITHUB_BASE}/${dir}/${encodeURIComponent(String(assetName || ''))}.txt`;
}

export function getPresetAssetLinks(item, meta = null) {
  if (!item || item.custom || item.customPreset || item.extra) {
    return { site: [], ip: [] };
  }
  const id = String(item.id || '');
  let siteIds = Array.isArray(item.site)
    ? item.site.filter(Boolean).map(String)
    : Array.isArray(item.site_assets)
      ? item.site_assets.filter(Boolean).map(String)
      : [];
  let ipIds = Array.isArray(item.ip)
    ? item.ip.filter(Boolean).map(String)
    : Array.isArray(item.ip_assets)
      ? item.ip_assets.filter(Boolean).map(String)
      : [];
  if (!siteIds.length && Number(meta?.siteCount || 0) > 0 && id) {
    siteIds = [id === 'chnlist' ? 'cn' : id === 'cloudflare-cdn' ? 'cloudflare' : id];
  }
  if (!ipIds.length && Number(meta?.ipCount || 0) > 0 && id) {
    ipIds = id === 'chnlist' ? ['cn', 'private'] : [id === 'cloudflare-cdn' ? 'cloudflare' : id];
  }
  return {
    site: [...new Set(siteIds)].map((name) => ({
      name,
      path: `rules_ng2/site/${name}.txt`,
      url: getPresetRuleGithubUrl('site', name),
    })),
    ip: [...new Set(ipIds)].map((name) => ({
      name,
      path: `rules_ng2/ip/${name}.txt`,
      url: getPresetRuleGithubUrl('ip', name),
    })),
  };
}

function tracePresets(presets, customPresets) {
  const catalog = createPresetCatalog(presets, customPresets);
  const active = [];
  for (const p of [...presets, ...customPresets]) {
    const resolved = catalog.resolve(p.id);
    if (resolved.status !== 'exact') continue;
    const custom = p.custom || own(p, 'domain_b64') || own(p, 'ip_b64') || customPresets.includes(p);
    active.push(custom ? { id: p.id, custom: true, domains: resolved.domains, ips: resolved.ips } : p);
  }
  return active;
}

export function presetMessage(id, status) {
  const reason = status === 'missing' ? '已删除或缺失' : status === 'ambiguous' ? 'ID 重复' : '内容为空或格式不受支持';
  return `规则集「${id}」${reason}，请重新选择或修复规则库。`;
}

export function buildXrayPhysicalRules(rule, {
  inboundTag = '', presets = [], customPresets = [], nodes, currentNode = null, sourceNodes = [], catalog, nodeGroups = [], mainTarget = null,
} = {}) {
  if (ruleShapeError(rule) || rule.enabled === false) return [];
  const resolved = resolveNodeTarget(rule.target, nodes, currentNode, sourceNodes, nodeGroups, mainTarget);
  if (!validResolution(resolved)) return [];
  const targetField = resolved.balancerTag ? { balancerTag: resolved.balancerTag } : { outboundTag: resolved.outboundTag };
  const base = { type: 'field' };
  if (inboundTag) base.inboundTag = [inboundTag];
  if (rule.network && rule.network !== 'tcp,udp') base.network = rule.network;
  if (rule.port) base.port = rule.port;

  const out = [];
  if (rule.match_type === 'preset' && rule.preset_id) {
    const preset = (catalog || createPresetCatalog(presets, customPresets)).resolve(rule.preset_id);
    if (preset.status !== 'exact') return [];
    if (preset.domains.length) out.push({ ...base, domain: [...preset.domains], ...targetField });
    if (preset.ips.length) out.push({ ...base, ip: [...preset.ips], ...targetField });
  } else if (rule.match_type === 'protocol' && rule.protocol?.length) {
    out.push({ ...base, protocol: [...rule.protocol], ...targetField });
  } else if (rule.match_type === 'custom') {
    // CRITICAL: Separate domain and IP into 2 physical rules because fields within one Xray rule are logical AND!
    if (rule.custom_domains?.length) out.push({ ...base, domain: [...rule.custom_domains], ...targetField });
    if (rule.custom_ips?.length) out.push({ ...base, ip: [...rule.custom_ips], ...targetField });
  } else if (rule.match_type === 'any') {
    out.push({ ...base, network: rule.network || 'tcp,udp', ...targetField });
  }
  return out;
}

export function buildXrayRulePreview(rule, scope = '', currentNode = null, presets = [], nodes, nodeGroups = [], mainTarget = null) {
  const inboundTag = typeof scope === 'object' ? scope?.inboundTag || '' : scope || '';
  const list = buildXrayPhysicalRules(rule, { inboundTag, presets, nodes, currentNode, nodeGroups, mainTarget });
  return list.length === 1 ? list[0] : list;
}

// ==================== Comprehensive Rule Diagnostics Engine ====================

export function runRuleDiagnostics(profiles, ctx = {}) {
  const { mainMode = 7, proxyIpv6 = false, nodes, currentNode = null, presets = [], limits = DEFAULT_LIMITS,
    capabilities = null, customPresets = [], sourceNodes = [] } = ctx;
  const issues = [];
  const lim = { ...DEFAULT_LIMITS, ...(limits || {}) };
  const push = (issue) => issues.push({ id: `diag_${issues.length + 1}`, ...issue });

  if (profiles?.__futureSchema || Number(profiles?.version || 1) > SCHEMA_VERSION) {
    push({
      severity: 'error',
      category: 'schema',
      title: `不支持的未来配置版本 (v${profiles?.version})`,
      detail: '当前页面支持 Schema v1 和 v2，已自动切换为只读保护以防覆盖较新配置。',
    });
    return { issues, errors: issues, warnings: [], infos: [], quota: {} };
  }

  const structure = validateProfileStructure(profiles);
  if (!structure.ok) {
    for (const error of structure.issues) {
      const remaining = /^(default_gate|remaining_xray)\./.test(error.path);
      push({
        ...error, severity: 'error', category: 'schema', title: '分流档案结构无效',
        cardId: error.device_id || (remaining ? (mainMode === 7 ? 'remaining_xray' : 'default_kernel') : ''),
        ruleId: error.rule_id || '', detail: error.path + ' ' + error.message,
      });
    }
    return { issues, errors: issues, warnings: [], infos: [], quota: {}, conflicts: new Map() };
  }
  const conflicts = analyzeCardConflicts(profiles, { proxyIpv6: proxyIpv6 && capabilities?.xtMacV6 !== false, mainMode });
  const active = profiles.devices.filter(c => isDeviceActive(c, mainMode));
  const kCards = active.filter(c => c.mode !== 7);
  const xCards = active.filter(c => c.mode === 7);

  // Quota check: cards
  if (profiles.devices.length > lim.maxDevices) {
    push({ severity: 'error', category: 'quota', title: '设备总数超限',
      detail: `共 ${profiles.devices.length} 台设备，当前设备上限为 ${lim.maxDevices} 台。` });
  }
  if (kCards.length > lim.maxKernelCards) {
    push({
      severity: 'error',
      category: 'quota',
      title: `已启用的普通模式设备超限（${kCards.length} / ${lim.maxKernelCards}）`,
      detail: '请合并网段或暂停部分设备。',
    });
  }
  if (xCards.length > lim.maxXrayCards) {
    push({
      severity: 'error',
      category: 'quota',
      title: `Xray 专属入站数量超限（${xCards.length} / ${lim.maxXrayCards}）`,
      detail: `每台启用 Xray 分流的设备需要独立入站，当前上限为 ${lim.maxXrayCards} 个。`,
    });
  }

  // Validate each active policy card and its enabled members once, independent of its mode.
  for (const card of active) {
    const name = cardDisplayName(card);
    const scope = { cardType: 'device', cardId: card.id };
    const invalid = (title, detail) => push({
      ...scope, severity: 'error', category: 'validation', title: '【' + name + '】' + title, detail,
    });
    const hit = conflicts.get(card.id);
    if (hit) {
      push({ ...scope, severity: hit.level.endsWith('_shadow') ? 'warn' : 'info', category: 'conflict',
        title: '【' + name + '】' + hit.badge.replace(/^⚠\s*|^ℹ\s*/, ''), detail: hit.summary });
    }
    for (const member of (card.members || []).filter(m => m.enabled !== false)) {
      if (member.match_mode === 'ip' && !isValidIpv4OrCidr(member.ip)) invalid('成员 IP/CIDR 无效', '请输入合法 IPv4 地址或 CIDR。');
      if (member.match_mode === 'ip_mac' && !isValidIpv4(member.ip)) invalid('IP+MAC 仅支持单 IPv4', '请输入单个 IPv4 地址。');
      if (member.match_mode !== 'ip') {
        const mv = validateMac(member.mac);
        if (!mv.ok) invalid('成员 MAC 地址无效', mv.reason);
      }
    }
    if (card.mode !== 0 && card.gate.ports === 'custom') {
      const pv = validatePortExpr(card.gate.custom_ports, { required: true, maxSlots: 15 });
      if (!pv.ok) invalid('自定义端口非法', pv.reason);
    }
    const stackStatus = getDeviceIpStackStatus(card, { proxyIpv6 });
    if (proxyIpv6 && (stackStatus.code === 'v4_only' || stackStatus.code === 'v4v6_partial')) {
      push({ ...scope, severity: 'info', category: 'ipv6', title: '【' + name + '】' + stackStatus.shortLabel,
        detail: stackStatus.tip });
    }
  }

  // A direct default bypasses this gate. Explicit followers still use
  // the remaining Xray rule tree through their own kernel gates.
  const defaultGateActive = resolveDefaultKernelMode(profiles, mainMode) !== 0;
  if (defaultGateActive && profiles.default_gate.ports === 'custom') {
    const pv = validatePortExpr(profiles.default_gate.custom_ports, { required: true, maxSlots: 15 });
    if (!pv.ok) {
      push({
        severity: 'error',
        category: 'validation',
        cardType: mainMode === 7 ? 'xray' : 'kernel',
        cardId: mainMode === 7 ? 'remaining_xray' : 'default_kernel',
        title: '【剩余主机】自定义端口非法',
        detail: pv.reason,
      });
    }
  }

  // 2. Validate Xray cards & remaining_xray (only active in Mode 7)
  let activeRuleCount = 0;
  let physicalRuleCount = 0;
  const activeProxyTargets = new Set();
  const activeSidecars = new Map();
  function countTarget(node) {
    if (!node?.id) return;
    const id = String(node.id);
    if (activeProxyTargets.has(id)) return;
    activeProxyTargets.add(id);
    const type = Number(node.type);
    if ([1, 7, 9].includes(type)) activeSidecars.set(id, type);
    if (type === 10 && node.chain_relay_id) {
      const relay = resolveNodeTarget({ kind: 'node', node_id: node.chain_relay_id, identity: node.chain_relay_identity }, nodes);
      if (validResolution(relay)) countTarget(relay.node);
    }
  }
  const onDemandCards = [];

  let catalog, live, source;
  try {
    ({ catalog, nodes: live, sourceNodes: source } =
      indexReferenceContext({ nodes, currentNode, sourceNodes, presets, customPresets }));
  } catch (err) {
    push({ severity: 'error', category: 'schema', title: '引用目录无效', detail: err.message });
    return { issues, errors: issues, warnings: [], infos: [], quota: {}, conflicts };
  }

  // Include inactive records in diagnostics, but never load a sidecar or
  // consume a quota slot for them. The same traversal drives reverse lookups.
  const nodeGroups = getNodeGroups(profiles);
  const activeGroupIds = new Set();
  if (profiles.main_target?.kind === 'group' && profiles.main_target.group_id) {
    const mr = resolveNodeTarget(profiles.main_target, live, currentNode, source, nodeGroups);
    if (!validResolution(mr)) {
      push({ severity: 'error', category: 'group', title: '全局主出口分组不可用', detail: mr.reason || '所选节点分组不可用' });
    } else {
      activeGroupIds.add(mr.groupId);
    }
  }
  visitReferences(profiles, mainMode, (target, scope, presetId) => {
    const { cardType, cardId, cardName, ruleId, ruleName, active } = scope;
    const issue = (category, reason) => push({
      severity: active ? 'error' : 'warn', category, cardType, cardId, ruleId,
      title: `【${cardName}】${ruleName || ruleId} · ${active ? '引用无效' : '保留的引用待修复'}`,
      detail: active ? reason : '当前未使用，重新启用前请修复。' + reason,
    });
    if (presetId) {
      const { status } = catalog.resolve(presetId);
      if (status !== 'exact') issue('preset', presetMessage(presetId, status));
    }
    const resolved = resolveNodeTarget(target, live, currentNode, source, nodeGroups);
    if (!validResolution(resolved)) {
      if (active || resolved.kind !== 'main') issue(resolved.kind === 'group' ? 'group' : 'node', resolved.reason);
    } else if (active) {
      if (resolved.kind === 'group') activeGroupIds.add(resolved.groupId);
      else if (resolved.node) countTarget(resolved.node);
    }
  });

  // Validate active & inactive node groups and register active group members into target/sidecar quotas.
  const allLiveNodes = [...live.byId.values()];
  if (activeGroupIds.size > (lim.maxGroups ?? 16)) {
    push({
      severity: 'error',
      category: 'quota',
      title: `启用中的节点分组数量超限（${activeGroupIds.size} / ${lim.maxGroups ?? 16}）`,
      detail: `当前有 ${activeGroupIds.size} 个被规则或主出口引用的节点分组，超出上限 ${lim.maxGroups ?? 16}。`,
    });
  }
  for (const grp of nodeGroups) {
    const isRef = activeGroupIds.has(grp.id);
    const evalRes = evaluateGroupMembers(grp, allLiveNodes, { capabilities, limits: lim, sourceNodes: source });
    if (evalRes.regexError) {
      push({
        severity: isRef ? 'error' : 'warn',
        category: 'group',
        title: `节点分组【${grp.name || grp.id}】正则无效`,
        detail: evalRes.regexError,
      });
    }
    if (isRef) {
      const usesBal = groupUsesBalancer(grp, evalRes, allLiveNodes, lim);
      if (grp.strategy === 'manual' && !usesBal) {
        const picked = evalRes.selectedMember?.node || evalRes.validMembers[0]?.node;
        if (picked) countTarget(picked);
      } else {
        for (const m of evalRes.validMembers) countTarget(m.node);
      }
      if (grp.fallback_mode === 'node' && grp.fallback_target) {
        const fb = resolveNodeTarget(grp.fallback_target, live, currentNode, source, nodeGroups);
        if (validResolution(fb) && fb.node) countTarget(fb.node);
      }
    }
  }

  const usesXray = mainMode === 7 || xCards.length > 0 || activeGroupIds.size > 0;
  if (usesXray) {
    if (profiles.main_target?.kind !== 'group') {
      const main = resolveNodeTarget({ kind: 'main' }, live, currentNode);
      if (validResolution(main)) countTarget(main.node);
      else push({ severity: 'error', category: 'node', title: '系统主节点不可用', detail: main.reason });
    }

    for (const tree of referenceTrees(profiles, mainMode)) {
      if (!tree.active) continue;
      const { cardType } = tree;
      const blk = {
        name: tree.cardName, id: tree.cardId, isRemaining: cardType === 'xray', gate: tree.gate,
        rules: tree.card.rules, defaultTarget: tree.card.default_target,
      };
      const ingress = normalizeIngressMode(blk.gate.ingress_mode);
      const gateActive = !blk.isRemaining || defaultGateActive;
      if (ingress === 'on_demand' && gateActive) onDemandCards.push(blk);

      // Global ingress risk check (must verify genuine CN direct protection!)
      const defKind = normalizeTarget(blk.defaultTarget).kind;
      if (gateActive && ingress === 'all' && defKind !== 'direct' &&
          !hasCnDirectProtection(blk.rules, presets, customPresets) &&
          !globalAcknowledged(profiles, tree.card, blk.gate, ctx)) {
        push({
          severity: 'error',
          category: 'global_risk',
          cardType,
          cardId: blk.id,
          title: `【${blk.name}】全局引流缺少国内直连保护`,
          detail: '国内流量可能走代理或被拦截。请补充完整的国内直连规则，或在设备卡确认采用纯全局后再应用。',
        });
      }

      let seenCatchAllRule = null;
      for (const r of blk.rules) {
        if (r.enabled === false) continue;
        activeRuleCount++;
        const phys = buildXrayPhysicalRules(r, {
          inboundTag: blk.isRemaining ? 'tproxy-in' : `in_${blk.id}`,
          catalog, nodes: live, currentNode, sourceNodes: source, nodeGroups, mainTarget: profiles.main_target || null,
        });
        physicalRuleCount += phys.length;

        // Unreachable rule check (shadowed by an earlier broad `any` rule)
        if (seenCatchAllRule) {
          push({
            severity: 'warn',
            category: 'unreachable',
            cardType,
            cardId: blk.id,
            ruleId: r.id,
            title: `【${blk.name}】规则「${r.name || '未命名'}」无法命中`,
            detail: `上方全匹配规则「${seenCatchAllRule.name || '任意目标'}」会提前拦截所有流量，请调整规则顺序。`,
          });
        }
        if (r.match_type === 'any' && (!r.network || r.network === 'tcp,udp') && !r.port) {
          seenCatchAllRule = r;
        }

        // Gate vs Rule contradictions: UDP off / QUIC blocked / On-demand unprojectable
        if (!gateActive) continue;
        if (blk.gate?.udp === false && (r.network === 'udp' || (r.match_type === 'protocol' && r.protocol?.includes('bittorrent')))) {
          push({
            severity: 'warn',
            category: 'gate_conflict',
            cardType,
            cardId: blk.id,
            ruleId: r.id,
            title: `【${blk.name}】规则「${r.name}」所需 UDP 未进入 Xray`,
            detail: '入口闸门已关闭 UDP 代理，该规则匹配的 UDP 流量将在内核直接放行。',
          });
        }
        if (blk.gate?.quic_block && r.match_type === 'protocol' && r.protocol?.includes('quic')) {
          push({
            severity: 'warn',
            category: 'gate_conflict',
            cardType,
            cardId: blk.id,
            ruleId: r.id,
            title: `【${blk.name}】QUIC 规则将被内核提前拦截`,
            detail: '入口闸门已开启「拦截 UDP 443」，海外 QUIC 流量在进入 Xray 前已被内核 REJECT。',
          });
        }
        if (ingress === 'on_demand' && isOnDemandProtocolUnsupported(r)) {
          push({
            severity: 'warn',
            category: 'ondemand_limit',
            cardType,
            cardId: blk.id,
            ruleId: r.id,
            title: `【${blk.name}】按需模式下「${r.name}」无法独立触发引流`,
            detail: '纯协议、任意目标或正则规则无法投射到内核候选集合，仅对因其他规则或共享候选集已进入 Xray 的连接生效。',
          });
        }
      }
    }

    // Multi-on_demand shared candidate pool honest disclosure
    if (onDemandCards.length >= 2) {
      const anyQuic = onDemandCards.some((b) => b.gate?.quic_block);
      push({
        severity: 'info',
        category: 'ondemand_shared',
        title: `${onDemandCards.length} 张按需卡片共用全局候选集 (shunt_od)`,
        detail: anyQuic
          ? '多台按需设备共享候选 IP 集合；若共享 CDN IP 被另一设备写入集合，开启「拦截 UDP 443」的按需设备访问该 IP 时可能提前触发内核 REJECT。追求彻底隔离建议切为「大陆白名单」。'
          : '多台按需设备共享候选 IP 集合，未命中本卡规则的共享 CDN IP 会经 Xray 尾部隐式直连转发（略有额外 CPU 开销）。',
      });
    }

    // Quota checks: rules, targets, sidecars
    if (activeRuleCount > lim.maxRules) {
      push({
        severity: 'error',
        category: 'quota',
        title: `启用规则总数超限（${activeRuleCount} / ${lim.maxRules}）`,
        detail: `当前全屋共启用 ${activeRuleCount} 条规则（编译为 ${physicalRuleCount} 条物理 Xray 规则），请暂停或合并部分规则。`,
      });
    }
    if (activeProxyTargets.size > lim.maxTargets) {
      push({
        severity: 'error',
        category: 'quota',
        title: `并发引用出站节点超限（${activeProxyTargets.size} / ${lim.maxTargets}）`,
        detail: `已引用 ${activeProxyTargets.size} 个不同代理节点，超出上限 ${lim.maxTargets}。`,
      });
    }
    if (activeSidecars.size > lim.maxSidecars) {
      push({
        severity: 'error',
        category: 'quota',
        title: `外挂旁路协议节点超限（${activeSidecars.size} / ${lim.maxSidecars}）`,
        detail: `同时引用了 ${activeSidecars.size} 个旁路节点（AnyTLS/TUIC/SSR），超出上限 ${lim.maxSidecars}。`,
      });
    }
    const arch = capabilities?.arch || '';
    const is64 = /aarch64|arm64|hnd_v8|ipq64|mtk|x86_64/i.test(arch);
    const is32 = /armv[57]|^arm$|^hnd$|ipq32|qca/i.test(arch);
    for (const [type, name, max] of [
      [7, 'TUIC', lim.maxTuic ?? (is64 ? 2 : is32 ? 1 : Infinity)],
      [1, 'SSR', lim.maxSsr ?? (is64 ? 3 : is32 ? 2 : Infinity)],
      [9, 'AnyTLS', lim.maxAnytls ?? Infinity],
    ]) {
      const used = [...activeSidecars.values()].filter(t => t === type).length;
      const supported = capabilities?.supportedSidecars?.some(s => s.toLowerCase() === name.toLowerCase());
      if (used > max || (used && supported === false)) {
        push({ severity: 'error', category: 'quota', title: name + ' 旁路超出设备能力',
          detail: '需要 ' + used + ' 个节点，上限为 ' + (supported === false ? 0 : max) + '。' });
      }
    }
    if (physicalRuleCount > lim.maxPhysicalRules) {
      push({ severity: 'error', category: 'quota', title: '展开后的物理规则超限',
        detail: '需要 ' + physicalRuleCount + ' 条，上限为 ' + lim.maxPhysicalRules + ' 条。' });
    }
    if (capabilities && capabilities.dnsPlan === 'chinadns-ng' && onDemandCards.length > 0 && capabilities.dnsGroupsUsed + 1 > capabilities.dnsGroupsMax) {
      push({
        severity: 'error',
        category: 'dns_quota',
        title: `ChinaDNS-NG 自定义组配额不足（${capabilities.dnsGroupsUsed + 1} / ${capabilities.dnsGroupsMax}）`,
        detail: '启用按需引流需要 1 个自定义 DNS 组（group ondemand），请精简机场专属 DNS 组或改用大陆白名单引流。',
      });
    }
  }

  return {
    issues,
    errors: issues.filter((i) => i.severity === 'error'),
    warnings: issues.filter((i) => i.severity === 'warn'),
    infos: issues.filter((i) => i.severity === 'info'),
    conflicts,
    quota: {
      devices: profiles.devices.length,
      kernelCards: kCards.length,
      xrayCards: xCards.length,
      activeRules: activeRuleCount,
      physicalRules: physicalRuleCount,
      targets: activeProxyTargets.size,
      sidecars: activeSidecars.size,
      sidecarProcesses: new Set([...activeSidecars].map(([id, type]) => type === 9 ? 'anytls' : id)).size,
      limits: lim,
    },
  };
}

// ==================== Tier 0-4 Artifact-Diff Pre-Apply Planner ====================

function targetLabelShort(target, { nodes, currentNode, sourceNodes, nodeGroups = [] }) {
  const r = resolveNodeTarget(target, nodes, currentNode, sourceNodes, nodeGroups);
  if (r.kind === 'main') return `主节点 (${r.label})`;
  if (r.kind === 'group') return `分组 (${r.label})`;
  return r.label;
}

// Match B06 trial allocation: retain old owners (including sleeping cards),
// reserve busy ports and place new or displaced listeners in bytewise ID order.
// Never write a trial choice back to the profile.
function listenerSlots(profiles, cards, slots, occupied) {
  const requested = new Map(Object.entries(slots || {}));
  const local = new Set(requested.values());
  for (const card of profiles.devices) {
    if (card.port_slot != null && !requested.has(card.id) && !local.has(card.port_slot)) requested.set(card.id, card.port_slot);
  }
  const busy = new Set(occupied || []);
  const reserved = new Set([...requested.values(), ...busy]);
  const assigned = new Map();
  let next = 3341;
  for (const id of cards.map(c => c.id).sort()) {
    let port = requested.get(id);
    if (!port || busy.has(port)) {
      while (next <= 3399 && reserved.has(next)) next++;
      port = next <= 3399 ? next++ : null;
    }
    assigned.set(id, port);
  }
  return assigned;
}

// The host numbers private ipsets in first-use order, then reserves DNS
// dependencies. Mirror shunt_dual.managedLayout for each effective family.
function managedSetLayout(cards, remainingMode, defaultGate) {
  const names = new Set();
  function include(mode, gate) {
    if (mode === 0) return;
    names.add('white_list');
    if (mode === 5 || (mode === 7 && gate.ingress_mode === 'all')) return;
    if (mode === 6) names.add('gfwlist');
    names.add('black_list');
    if (mode === 1) {
      names.add('gfwlist');
    } else if (mode === 7 && gate.ingress_mode === 'on_demand') {
      names.add('shunt_od_static');
      names.add('shunt_od_dyn');
    } else if (mode !== 6) {
      names.add('chnroute');
    }
  }
  for (const card of cards) include(card.mode, card.gate);
  include(remainingMode, defaultGate);
  for (const key of ['gfwlist', 'white_list', 'black_list']) names.add(key);
  return [...names];
}

// Preview only. Compare separate running and candidate snapshots, ignoring
// telemetry and UI metadata. The router owns the final compiled plan.
function effectivePlan(profiles, { mainMode, proxyIpv6, capabilities, nodes, currentNode, catalog, rulesetRev, sourceNodes, slots, occupiedPorts, limits = DEFAULT_LIMITS }) {
  const shunt = mainMode === 7;
  const active = profiles.devices.filter(c => isDeviceActive(c, mainMode));
  const cards = active.filter(c => c.mode === 7);
  const nodeGroups = getNodeGroups(profiles);
  const allLiveNodes = Array.isArray(nodes) ? nodes : [...(nodes?.byId?.values?.() || [])];
  const referencedGroupIds = new Set();
  if (profiles.main_target?.kind === 'group' && profiles.main_target.group_id) {
    referencedGroupIds.add(profiles.main_target.group_id);
  }
  const activeGroups = [];
  const obsSelectors = new Set();
  let obsUrl = DEFAULT_GROUP_PROBE.url;
  let obsUrlSet = false;
  let obsConn = '';
  let obsConnSet = false;
  let obsInterval = DEFAULT_GROUP_PROBE.interval_sec;
  let obsIntervalSet = false;
  let obsTimeout = DEFAULT_GROUP_PROBE.timeout_ms;
  let obsSampling = DEFAULT_GROUP_PROBE.sampling;

  const collectTreeGroups = (rules, def, ingress) => {
    for (const r of rules || []) if (r.enabled !== false && r.target?.kind === 'group' && r.target.group_id) referencedGroupIds.add(r.target.group_id);
    if (normalizeIngressMode(ingress) !== 'on_demand' && def?.kind === 'group' && def.group_id) referencedGroupIds.add(def.group_id);
  };
  for (const c of cards) collectTreeGroups(c.rules, c.default_target, c.gate?.ingress_mode);
  const remainingModePre = resolveDefaultKernelMode(profiles, mainMode);
  if (shunt && remainingModePre !== 0) {
    collectTreeGroups(profiles.remaining_xray.rules, profiles.remaining_xray.default_target, profiles.default_gate?.ingress_mode);
  }

  for (const g of nodeGroups) {
    if (!referencedGroupIds.has(g.id)) continue;
    const ev = evaluateGroupMembers(g, allLiveNodes, { capabilities, limits, sourceNodes });
    if (!ev.validMembers.length) continue;
    const tags = ev.validMembers.map(m => m.tag);
    const usesBal = groupUsesBalancer(g, ev, allLiveNodes, limits);
    const needsObs = usesBal && ev.validMembers.length > 1;
    if (needsObs) {
      for (const t of tags) obsSelectors.add('=' + t);
      const p = g.probe || DEFAULT_GROUP_PROBE;
      if (!obsUrlSet && p.url) { obsUrl = p.url; obsUrlSet = true; }
      if (!obsConnSet && p.connectivity) { obsConn = String(p.connectivity).trim(); obsConnSet = true; }
      const iv = Number(p.interval_sec || DEFAULT_GROUP_PROBE.interval_sec);
      if (!obsIntervalSet || iv < obsInterval) { obsInterval = iv; obsIntervalSet = true; }
      obsTimeout = Math.max(obsTimeout, Number(p.timeout_ms || DEFAULT_GROUP_PROBE.timeout_ms));
      obsSampling = Math.max(obsSampling, Number(p.sampling || DEFAULT_GROUP_PROBE.sampling));
    }
    activeGroups.push({
      group: g,
      ev,
      tags,
      usesBalancer: usesBal,
      balancerTag: usesBal ? ('bal_' + g.id) : (ev.selectedMember?.tag || ('bal_' + g.id)),
    });
  }

  const usesXray = shunt || cards.length > 0 || activeGroups.length > 0;
  const remainingMode = remainingModePre;
  const v6 = Boolean(proxyIpv6 && capabilities?.ipv6Ready !== false && !capabilities?.ipv6Deferred &&
    capabilities?.ipsetV6 !== false && capabilities?.ip6tables !== false &&
    capabilities?.redirectV6 !== false);
  const dual = c => v6 && capabilities?.xtMacV6 !== false &&
    (c.members || []).some(m => m.enabled !== false && m.ipv6_mode === 'mac' && isValidMac(m.mac));
  const v4Capable = c => (c.members || []).some(m => m.enabled !== false && (m.match_mode === 'ip' || capabilities?.xtMacV4 !== false));
  const pins = active.filter(c => c.mode !== 0 && c.mode !== 7);
  const shared6 = v6 && Boolean(remainingMode);
  const hasShared = shunt && Boolean(remainingMode);
  // B06 ordinary cores open UDP only when an effective forwarding gate
  // needs it. Shunt listeners already serve both protocols independently.
  const forwarded = active.filter(c => c.mode !== 0 && c.mode !== 7);
  const hasRedir = !shunt && Boolean(remainingMode || forwarded.length);
  const ordinaryListener = shunt ? null : [
    usesXray,
    hasRedir,
    usesXray ? hasRedir : Boolean((remainingMode && profiles.default_gate.udp) || forwarded.some(c => c.gate.udp)),
    v6 && Boolean(remainingMode || forwarded.some(dual)),
  ];
  const assigned = listenerSlots(profiles, cards, slots, occupiedPorts);
  const inbound = [mainMode, ordinaryListener, shunt && pins.length > 0, shunt && pins.some(dual),
    hasShared, hasShared && shared6,
    cards.map(c => [c.id, assigned.get(c.id), dual(c)]).sort(([a], [b]) => a.localeCompare(b))];
  const endpoints = new Map();
  const ordinary = new Set();
  const regular = new Set();
  const dynamic = new Set();
  const fixed = new Set();
  const route = [];
  let needsDat = false;
  const gate = g => [getGatePortsExpr(g), g.udp, g.quic_block];
  const match = c => [c.id, (c.members || []).filter(m => m.enabled !== false).map(m => [
    m.match_mode, m.match_mode === 'mac' ? '' : m.ip, m.match_mode === 'ip' ? '' : m.mac,
    Boolean(v6 && capabilities?.xtMacV6 !== false && m.ipv6_mode === 'mac' && isValidMac(m.mac)),
  ])];
  const firewall = [
    v6, v6 && capabilities?.xtMacV6 !== false, capabilities?.xtMacV4 === false,
    active.map(c => [
      match(c), c.mode, assigned.get(c.id), c.mode !== 0 && gate(c.gate),
      c.mode === 7 ? c.gate.ingress_mode : shunt && c.mode !== 0 && 'pin_main',
    ]),
    remainingMode, remainingMode && gate(profiles.default_gate), shunt && remainingMode && profiles.default_gate.ingress_mode,
  ];
  const registerNode = node => {
    if (!node || endpoints.has(String(node.id))) return;
    const links = Number(node.type) === 10 ? ['relay', 'landing'].map(part => {
      const dependency = resolveNodeTarget({ kind: 'node', node_id: node['chain_' + part + '_id'],
        identity: node['chain_' + part + '_identity'] }, nodes, currentNode, sourceNodes);
      return [dependency.status, nodeEvidence(dependency.node)];
    }) : [];
    endpoints.set(String(node.id), { type: Number(node.type), stamp: stable([nodeEvidence(node), links]) });
  };
  const register = target => {
    const resolved = resolveNodeTarget(target, nodes, currentNode, sourceNodes, nodeGroups);
    if (!validResolution(resolved)) return '';
    if (resolved.kind === 'group') {
      const ag = activeGroups.find(x => x.group.id === resolved.groupId);
      if (ag) {
        if (ag.group.strategy === 'manual' && !ag.usesBalancer) {
          if (ag.ev.selectedMember?.node) registerNode(ag.ev.selectedMember.node);
        } else {
          for (const m of ag.ev.validMembers) registerNode(m.node);
        }
        return ag.balancerTag;
      }
      return resolved.balancerTag;
    }
    const { node, outboundTag } = resolved;
    // Main is registered first. A fixed alias of the same endpoint must
    // not erase the detailed revision when the directory is compact.
    if (node) registerNode(node);
    return outboundTag;
  };
  // Even outside shunt mode a same-ID change can replace the active core.
  const mainTag = profiles.main_target?.kind === 'group'
    ? register(profiles.main_target)
    : register({ kind: 'main' });
  for (const ag of activeGroups) {
    if (ag.group.strategy === 'manual' && !ag.usesBalancer) {
      if (ag.ev.selectedMember?.node) registerNode(ag.ev.selectedMember.node);
    } else {
      for (const m of ag.ev.validMembers) registerNode(m.node);
    }
    if (ag.group.fallback_mode === 'node' && ag.group.fallback_target) register(ag.group.fallback_target);
  }
  const balancersSig = JSON.stringify(activeGroups.filter(ag => ag.usesBalancer).map(ag => {
    const p = ag.group.probe || {};
    const st = ag.group.strategy;
    const isLL = st === 'least_load';
    const isComp = isLL || st === 'least_ping';
    const isFast = GROUP_FAST_STRATEGIES.includes(st) && p.fast_enabled !== false;
    return [
      ag.balancerTag, st, ag.tags.map(t => '=' + t), ag.group.fallback_mode || 'first_member',
      ag.group.fallback_mode === 'node' ? targetToKey(ag.group.fallback_target) : '',
      isLL ? (p.max_rtt_ms ?? DEFAULT_GROUP_PROBE.max_rtt_ms) : 0,
      isLL ? (p.tolerance_pct ?? DEFAULT_GROUP_PROBE.tolerance_pct) : 0,
      isComp ? (p.compete_enabled !== false) : false,
      isComp ? (p.switch_tolerance_ms ?? (st === 'least_ping' ? 20 : 30)) : 0,
      isComp ? (p.switch_cooldown_sec ?? (st === 'least_ping' ? 60 : 180)) : 0,
      st === 'failover' ? (p.failback_enabled !== false) : false,
      isFast,
      isFast ? (p.fast_interval_level ?? 2) : 0,
      isFast ? (p.fast_c1_enabled !== false) : false,
      isFast && p.fast_c1_enabled !== false ? (p.fast_c1_count ?? 3) : 0,
      isFast ? Boolean(p.fast_c2_enabled) : false,
      isFast && p.fast_c2_enabled ? (p.fast_c2_window ?? 15) : 0,
      isFast && p.fast_c2_enabled ? (p.fast_c2_limit ?? 4) : 0,
      isFast ? Boolean(p.fast_c3_enabled) : false,
      isFast && p.fast_c3_enabled ? (p.fast_c3_window ?? 10) : 0,
      isFast && p.fast_c3_enabled ? (p.fast_c3_rtt_ms ?? 500) : 0,
    ];
  }));
  const manualOverridesSig = JSON.stringify(activeGroups.filter(ag => ag.usesBalancer && ag.group.strategy === 'manual').map(ag => [
    ag.balancerTag, ag.ev.selectedMember?.tag || '',
  ]));
  const observatorySig = JSON.stringify(obsSelectors.size > 0
    ? [[...obsSelectors].sort(), obsUrl, obsConn, obsInterval, obsTimeout, obsSampling]
    : null);
  const pool6 = (shunt && remainingMode && profiles.default_gate.ingress_mode === 'on_demand' && v6) ||
    cards.some(c => c.gate.ingress_mode === 'on_demand' && dual(c));
  if (usesXray) {
    route.push(mainTag);
    const compile = (id, rules, def, ingress, hasGate, tree6) => {
      const ondemand = ingress === 'on_demand';
      const physical = [];
      for (const r of rules) {
        if (!r.enabled) continue;
        register(r.target);
        const entries = buildXrayPhysicalRules(r, { inboundTag: id, nodes, currentNode, catalog, sourceNodes, nodeGroups, mainTarget: profiles.main_target || null });
        physical.push([r.id, entries]);
        if (entries.some(e => e.domain?.some(d => d.startsWith('geosite:')) || e.ip?.some(ip => ip.startsWith('geoip:')))) needsDat = true;
        if (r.target.kind === 'direct') continue;
        for (const entry of entries) {
          for (const d of entry.domain || []) {
            if (!isProjectableDomain(d)) continue;
            const token = (d.startsWith('geosite:') || d.startsWith('ext:')) ? d : d.toLowerCase();
            if (r.target.kind !== 'block') {
              ordinary.add(token);
              if (!ondemand || !hasGate) regular.add(token);
              if (tree6) ordinary.add('v6:' + token);
            }
            if (ondemand && hasGate) dynamic.add(token);
          }
          if (ondemand && hasGate) for (const ip of entry.ip || []) {
            if (!ip.includes(':') || ip.startsWith('geoip:') || ip.startsWith('ext:geoip_extra_') || pool6) fixed.add(ip);
          }
        }
      }
      route.push([id, physical, ondemand ? 'direct' : register(def)]);
    };
    // Each inbound is isolated. Reordering devices affects firewall priority
    // but cannot reorder the rules within an inbound.
    for (const c of [...cards].sort((a, b) => a.id.localeCompare(b.id))) {
      compile('in_' + c.id, c.rules, c.default_target, c.gate.ingress_mode, true, dual(c));
    }
    if (hasShared) {
      compile('tproxy-in', profiles.remaining_xray.rules, profiles.remaining_xray.default_target,
        profiles.default_gate.ingress_mode, remainingMode !== 0, shared6);
    }
    if (hasRedir) {
      route.push(['redir-in', [], mainTag]);
    }
  }
  const dat = values => Array.from(values).some(v => /^(geosite|geoip|ext):/.test(v)) ? rulesetRev : null;
  const resolver = capabilities?.dnsPlan === 'smartdns' ? 'SmartDNS' : 'ChinaDNS-NG';
  const dynamicSets = [[...dynamic].sort(), dat(dynamic), dynamic.size > 0 && Boolean(pool6)];
  const dns = [resolver, v6, [...ordinary].sort(), dat(ordinary), [...regular].sort(), dynamicSets];
  const staticSets = [[...fixed].sort(), dat(fixed), fixed.size > 0 && Boolean(pool6)];
  return {
    usesXray,
    setLayout: JSON.stringify([
      managedSetLayout(active.filter(v4Capable), remainingMode, profiles.default_gate),
      v6 && managedSetLayout(active.filter(dual), remainingMode, profiles.default_gate),
    ]),
    inbound: JSON.stringify(inbound), firewall: JSON.stringify(firewall),
    dns: JSON.stringify(dns), resolver, assigned, dynamicSets: JSON.stringify(dynamicSets),
    staticSets: JSON.stringify(staticSets), endpoints,
    routing: JSON.stringify([route, balancersSig, manualOverridesSig, needsDat ? rulesetRev : null]), mainTag,
    balancersSig, observatorySig,
  };
}

function profileData(profiles) {
  const { updated_at, rev, ...content } = profiles;
  return stable(content);
}


export function computeApplyPlan(runningProfiles, draftProfiles, ctx = {}) {
  const { mainMode = 7, proxyIpv6 = false, nodes, currentNode = null, presets = [], limits = DEFAULT_LIMITS, capabilities = null } = ctx;
  const diag = runRuleDiagnostics(draftProfiles, ctx);
  const baseline = validateProfileStructure(runningProfiles);
  const errors = [...diag.errors];
  if (!baseline.ok) errors.push({ severity: 'error', category: 'schema', title: '运行快照无效', detail: baseline.errors.join('；') });
  let running, draft;
  if (!errors.some(e => e.category === 'schema')) {
    // Only absent snapshots inherit the host context. Never substitute the
    // draft when the bridge actually supplied a malformed running catalog.
    const previous = (key, fallback) => ctx[key] === undefined ? fallback : ctx[key];
    draft = indexReferenceContext(ctx);
    try {
      running = indexReferenceContext({
        nodes: previous('runningNodes', nodes), currentNode: previous('runningCurrentNode', currentNode),
        presets: previous('runningPresets', presets), customPresets: previous('runningCustomPresets', ctx.customPresets),
        sourceNodes: previous('runningSourceNodes', ctx.sourceNodes),
      });
    } catch (err) {
      errors.push({ severity: 'error', category: 'schema', title: '运行版引用目录无效', detail: err.message });
    }
  }
  if (!running) {
    return { ...diag, errors, ok: false, planId: uid('plan'), tier: 0, tierLabel: '无法生成应用计划',
      needsRestart: false, mayInterruptConnections: false, affectedDevices: [], changedRuleCount: 0, hasAnyDiff: false };
  }
  const base = runningProfiles;
  const next = draftProfiles;

  const affectedDevices = [];
  let changedRuleCount = 0;

  const baseGroups = getNodeGroups(base);
  const nextGroups = getNodeGroups(next);
  draft.nodeGroups = nextGroups;
  running.nodeGroups = baseGroups;
  const oldGroupsMap = new Map(baseGroups.map(g => [g.id, g]));
  const newGroupIds = new Set(nextGroups.map(g => g.id));
  const groupChanges = [];
  if (targetToKey(getMainTarget(base)) !== targetToKey(getMainTarget(next))) {
    groupChanges.push('全局主出口改为 ' + targetLabelShort(getMainTarget(next), draft));
  }
  for (const g of nextGroups) {
    const prev = oldGroupsMap.get(g.id);
    if (!prev) groupChanges.push(`新增虚拟节点「${g.name || g.id}」`);
    else if (stable(prev) !== stable(g)) groupChanges.push(`修改虚拟节点「${g.name || g.id}」`);
  }
  for (const g of baseGroups) {
    if (!newGroupIds.has(g.id)) groupChanges.push(`删除虚拟节点「${g.name || g.id}」`);
  }
  if (groupChanges.length) {
    affectedDevices.push({ id: '__node_groups__', cardType: 'group', name: '虚拟节点', changes: groupChanges, ruleIds: [] });
  }

  const runningMode = ctx.runningMainMode ?? mainMode;
  const modeSummary = (card) => MODE_LABELS[card.mode];

  const activeTrees = (p, mode) => new Set(referenceTrees(p, mode).filter(t => t.active).map(t => t.cardId));
  const oldTrees = activeTrees(base, runningMode), newTrees = activeTrees(next, mainMode);
  const changedPresets = new Map();
  const presetChanged = id => {
    if (!changedPresets.has(id)) {
      const before = running.catalog.resolve(id), after = draft.catalog.resolve(id);
      const dat = after.domains.some(d => d.startsWith('geosite:')) || after.ips.some(ip => ip.startsWith('geoip:'));
      changedPresets.set(id, stable(before) !== stable(after) ||
        (dat && ctx.runningRulesetRev !== undefined && ctx.runningRulesetRev !== ctx.rulesetRev));
    }
    return changedPresets.get(id);
  };
  const diffRuleList = (cardId, oldRules = [], newRules = [], ruleIds) => {
    const ch = [];
    const oldMap = new Map(oldRules.map((r) => [r.id, r]));
    const newMap = new Map(newRules.map((r) => [r.id, r]));
    for (const r of newRules) {
      const pr = oldMap.get(r.id);
      const edited = !pr || stable(pr) !== stable(r);
      const expanded = pr?.enabled && r.enabled && oldTrees.has(cardId) && newTrees.has(cardId) &&
        pr.match_type === 'preset' && r.match_type === 'preset' && pr.preset_id === r.preset_id && presetChanged(r.preset_id);
      if (edited || expanded) ruleIds.push(r.id);
      if (expanded) {
        if (!edited) changedRuleCount++;
        ch.push(`规则「${r.name || r.id}」引用的规则集「${r.preset_id}」内容已变化`);
      }
      if (!pr) {
        changedRuleCount++;
        ch.push(`新增规则「${r.name}」→ ${targetLabelShort(r.target, draft)}`);
      } else if (edited) {
        changedRuleCount++;
        if (pr.enabled !== r.enabled) {
          ch.push(`${r.enabled === false ? '暂停' : '恢复'}规则「${r.name}」`);
        } else if (targetToKey(pr.target) !== targetToKey(r.target)) {
          ch.push(`「${r.name}」由 ${targetLabelShort(pr.target, running)} 切换为 ${targetLabelShort(r.target, draft)}`);
        } else if (r.name !== pr.name) {
          ch.push(`更新规则名称「${pr.name}」→「${r.name}」`);
        } else {
          ch.push(`修改规则「${r.name}」匹配条件`);
        }
      } else if (r.enabled && ['node', 'main'].includes(r.target.kind)) {
        const before = targetLabelShort(pr.target, running);
        const after = targetLabelShort(r.target, draft);
        if (before !== after) ch.push(`规则「${r.name}」有效出口由 ${before} 切换为 ${after}`);
      }
    }
    for (const pr of oldRules) {
      if (!newMap.has(pr.id)) {
        ruleIds.push(pr.id);
        changedRuleCount++;
        ch.push(`删除规则「${pr.name}」`);
      }
    }
    if (!ch.length) {
      const oldOrder = oldRules.map((r) => r.id).join(',');
      const newOrder = newRules.map((r) => r.id).join(',');
      if (oldOrder !== newOrder) {
        changedRuleCount++;
        ch.push('调整规则匹配优先级顺序');
      }
    }
    return ch;
  };

  // Device priority is global. Ignore index shifts caused solely by inserting
  // or removing unrelated devices, but show the original and new positions.
  const oldDevices = new Map(base.devices.map((d, i) => [d.id, { card: d, index: i }]));
  const newIds = new Set(next.devices.map(d => d.id));
  const oldOrder = base.devices.filter(d => newIds.has(d.id)).map(d => d.id);
  const newOrder = next.devices.filter(d => oldDevices.has(d.id)).map(d => d.id);
  for (const [index, card] of next.devices.entries()) {
    const old = oldDevices.get(card.id);
    const prev = old?.card;
    const changes = [], ruleIds = [];
    const name = cardDisplayName(card);
    if (!prev) {
      changedRuleCount += card.rules.length;
      const mCount = (card.members || []).filter(m => m.enabled !== false).length;
      changes.push(`新增策略（${modeSummary(card, mainMode)}${mCount ? ` · ${mCount} 台设备` : ' · 待命模板'}），顺位第 ${index + 1} 位`);
    } else {
      if (oldOrder.indexOf(card.id) !== newOrder.indexOf(card.id)) {
        changes.push('策略顺位由第 ' + (old.index + 1) + ' 位改为第 ' + (index + 1) + ' 位');
      }
      if (prev.enabled !== card.enabled) changes.push(card.enabled ? '启用策略卡' : '暂停策略卡');
      if (modeSummary(prev, runningMode) !== modeSummary(card, mainMode)) {
        changes.push('模式由「' + modeSummary(prev, runningMode) + '」改为「' + modeSummary(card, mainMode) + '」');
      }
      const active = isDeviceActive(card, mainMode);
      if (prev.port_slot !== card.port_slot) changes.push('更换监听端口槽位');
      if (JSON.stringify(prev.gate) !== JSON.stringify(card.gate)) {
        if (card.mode === 7 && prev.gate.ingress_mode !== card.gate.ingress_mode) {
          changes.push('引流模式改为' + getIngressModeInfo(card.gate.ingress_mode).shortLabel);
        } else {
          changes.push(active && card.mode !== 0 ? '更新端口 / UDP / QUIC 门闸' : '保留未启用的门闸设置');
        }
      }
      if (targetToKey(prev.default_target) !== targetToKey(card.default_target)) {
        changes.push('兜底出站改为 ' + targetLabelShort(card.default_target, draft));
      }
      changes.push(...diffRuleList(card.id, prev.rules, card.rules, ruleIds));
      if (JSON.stringify(prev.outbound_order) !== JSON.stringify(card.outbound_order)) changes.push('调整出口展示顺序');
      if (stable(prev.members || []) !== stable(card.members || [])) {
        const pCnt = (prev.members || []).filter(m => m.enabled !== false).length;
        const nCnt = (card.members || []).filter(m => m.enabled !== false).length;
        changes.push(pCnt !== nCnt ? `调整适用设备（${pCnt} 台 → ${nCnt} 台）` : '更新适用设备匹配条件');
      }
      if (!changes.length && JSON.stringify(prev) !== JSON.stringify(card)) changes.push('更新策略名称或确认设置');
    }
    if (changes.length) affectedDevices.push({ id: card.id, cardType: 'device', name, changes, ruleIds });
  }
  for (const card of base.devices) {
    if (newIds.has(card.id)) continue;
    changedRuleCount += card.rules.length;
    affectedDevices.push({ id: card.id, cardType: 'device', name: cardDisplayName(card), changes: ['删除策略卡'] });
  }

  // Diff Remaining / Default host
  const remChanges = [], remRuleIds = [];
  const activeDefault = resolveDefaultKernelMode(next, mainMode);
  if (normalizeDefaultAclMode(base.default_acl_mode) !== normalizeDefaultAclMode(next.default_acl_mode) ||
      resolveDefaultKernelMode(base, runningMode) !== activeDefault) {
    remChanges.push(activeDefault === 0 ? '未匹配设备不通过代理' : `未匹配设备跟随主模式（${MODE_LABELS[activeDefault]}）`);
  }
  if (JSON.stringify(base.default_gate) !== JSON.stringify(next.default_gate)) {
    const oldM = normalizeIngressMode(base.default_gate?.ingress_mode);
    const newM = normalizeIngressMode(next.default_gate?.ingress_mode);
    if (mainMode === 7 && oldM !== newM) {
      remChanges.push(`引流模式改为「${getIngressModeInfo(newM).shortLabel}」`);
    } else {
      remChanges.push(activeDefault === 0 ? '保留未启用的默认门闸设置' : '更新默认入口门闸（端口 / UDP / QUIC）');
    }
  }
  if (mainMode === 7) {
    if (targetToKey(base.remaining_xray?.default_target) !== targetToKey(next.remaining_xray?.default_target)) {
      remChanges.push(`兜底出站改为 ${targetLabelShort(next.remaining_xray?.default_target, draft)}`);
    }
    remChanges.push(...diffRuleList('remaining_xray', base.remaining_xray.rules, next.remaining_xray.rules, remRuleIds));
    if (!remChanges.length && JSON.stringify(base.remaining_xray?.outbound_order) !== JSON.stringify(next.remaining_xray?.outbound_order)) {
      remChanges.push('仅调整右侧出口展示顺序（不改匹配语义）');
    }
  }
  if (remChanges.length) {
    affectedDevices.push({
      id: mainMode === 7 ? 'remaining_xray' : 'default_kernel',
      cardType: mainMode === 7 ? 'xray' : 'kernel',
      name: next.devices.some(c => isDeviceActive(c, mainMode)) ? '剩余主机' : '全部主机',
      changes: remChanges, ruleIds: remRuleIds,
    });
  }

  // Compare the actual running context as well as the editable profile.
  const old = effectivePlan(base, {
    ...running, mainMode: runningMode, proxyIpv6: ctx.runningProxyIpv6 ?? proxyIpv6,
    capabilities: ctx.runningCapabilities ?? capabilities, rulesetRev: ctx.runningRulesetRev ?? ctx.rulesetRev,
    slots: ctx.runningSlots, occupiedPorts: ctx.runningOccupiedPorts,
  });
  const planned = effectivePlan(next, { ...draft, mainMode, proxyIpv6, capabilities, rulesetRev: ctx.rulesetRev,
    slots: ctx.slots, occupiedPorts: ctx.occupiedPorts });
  for (const [id, port] of planned.assigned) {
    const before = old.assigned.get(id);
    if (port == null) {
      errors.push({ severity: 'error', category: 'quota', title: '无可用监听槽位', cardId: id,
        detail: '3341–3399 已全部分配或占用，无法安排设备监听。' });
    } else if (before && before !== port) {
      const card = next.devices.find(c => c.id === id);
      let item = affectedDevices.find(d => d.id === id);
      if (!item) {
        item = { id, cardType: 'device', name: cardDisplayName(card), changes: [] };
        affectedDevices.push(item);
      }
      item.changes.push(`监听端口预计从 ${before} 调整到 ${port}`);
    }
  }
  const inboundChanged = old.inbound !== planned.inbound;
  const observatoryChanged = old.observatorySig !== planned.observatorySig;
  const layoutChanged = old.setLayout !== planned.setLayout;
  const dnsChanged = layoutChanged || old.dns !== planned.dns;
  const fwChanged = layoutChanged || old.firewall !== planned.firewall || old.staticSets !== planned.staticSets || old.dynamicSets !== planned.dynamicSets;
  const routeChanged = old.routing !== planned.routing;
  const added = [...planned.endpoints].filter(([id]) => !old.endpoints.has(id));
  const removed = [...old.endpoints].filter(([id]) => !planned.endpoints.has(id));
  const mainTagChanged = old.mainTag !== planned.mainTag;
  const replaced = [...planned.endpoints].some(([id, info]) =>
    old.endpoints.has(id) && info.stamp !== old.endpoints.get(id).stamp);
  const helpers = (plan) => new Map([...plan.endpoints].filter(([, info]) =>
    plan.usesXray && [1, 7, 9].includes(info.type)));
  const previousHelpers = helpers(old), nextHelpers = helpers(planned);
  const sidecarChanged = previousHelpers.size !== nextHelpers.size ||
    [...nextHelpers].some(([id, info]) => previousHelpers.get(id)?.stamp !== info.stamp);
  const chainChanged = [...added, ...removed].some(([, info]) => info.type === 10);
  const endpointsChanged = Boolean(added.length || removed.length);
  const mainNodeType = (plan) => {
    const id = String(plan.mainTag || '').replace(/^proxy/, '');
    return plan.endpoints.get(id)?.type;
  };
  const oldIsXray = old.usesXray || [0, 3, 4, 5, 8, 10].includes(mainNodeType(old));
  const plannedIsXray = planned.usesXray || [0, 3, 4, 5, 8, 10].includes(mainNodeType(planned));
  const coreKindChanged = oldIsXray !== plannedIsXray;
  const nonXrayMain = runningMode === mainMode && !oldIsXray && !plannedIsXray && (mainTagChanged || replaced);
  let sidecarCold = false;
  if (sidecarChanged) {
    const prevAny = [...previousHelpers].filter(([, info]) => info.type === 9);
    const nextAny = [...nextHelpers].filter(([, info]) => info.type === 9);
    let anyOverlap = 0;
    let anySameAll = true;
    for (const [id, info] of prevAny) {
      if (nextHelpers.has(id)) {
        anyOverlap += 1;
        if (nextHelpers.get(id).stamp !== info.stamp) anySameAll = false;
      }
    }
    const anyReused = prevAny.length > 0 && prevAny.length === nextAny.length && anyOverlap === prevAny.length && anySameAll;
    if (anyOverlap > 0 && !anyReused) sidecarCold = true;
    if (!sidecarCold) {
      let prevSsr = 0, prevTuic = 0, newSsr = 0, newTuic = 0;
      for (const [, info] of previousHelpers) {
        if (info.type === 1) prevSsr += 1;
        else if (info.type === 7) prevTuic += 1;
      }
      for (const [id, info] of nextHelpers) {
        const reused = previousHelpers.has(id) && previousHelpers.get(id).stamp === info.stamp;
        if (reused) continue;
        if (info.type === 1) newSsr += 1;
        else if (info.type === 7) newTuic += 1;
      }
      const prevProcs = prevSsr + prevTuic + (prevAny.length > 0 ? 1 : 0);
      const newAnyProc = nextAny.length > 0 && !anyReused ? 1 : 0;
      const peakSsr = prevSsr + newSsr;
      const peakTuic = prevTuic + newTuic;
      const peakProcs = prevProcs + newSsr + newTuic + newAnyProc;
      const arch = String(capabilities?.arch || '').toLowerCase();
      const is64 = ['aarch64', 'arm64', 'hnd_v8', 'ipq64', 'mtk', 'x86_64', 'amd64'].includes(arch);
      const maxSsr = limits?.maxSsr ?? (is64 ? 3 : 2);
      const maxTuic = limits?.maxTuic ?? (is64 ? 2 : 1);
      if (peakSsr > maxSsr || peakTuic > maxTuic || (limits?.maxSidecarProcesses != null && peakProcs > limits.maxSidecarProcesses)) {
        sidecarCold = true;
      }
    }
  }
  const hasAnyDiff = profileData(base) !== profileData(next) || inboundChanged || dnsChanged ||
    fwChanged || routeChanged || replaced || endpointsChanged || mainTagChanged;
  if (hasAnyDiff && !affectedDevices.length) {
    affectedDevices.push({
      id: mainMode === 7 ? 'remaining_xray' : 'default_kernel',
      cardType: mainMode === 7 ? 'xray' : 'kernel',
      name: '全局配置',
      changes: [inboundChanged ? '主模式或入口变化' : '节点、规则库、策略或展示信息变化'],
    });
  }

  const tier = inboundChanged || layoutChanged || coreKindChanged || nonXrayMain || sidecarCold ? 4 :
    dnsChanged ? 3 : fwChanged || endpointsChanged || replaced || mainTagChanged || sidecarChanged || chainChanged || observatoryChanged ? 2 : routeChanged ? 1 : 0;
  const tierLabel = [
    hasAnyDiff ? '仅保存档案或展示设置' : '配置无实质变更',
    '调整 Xray 路由 / 节点分组策略', '调整防火墙、集合、节点或探活池', '调整 DNS 与规则投射',
    layoutChanged ? '地址集合布局变化，需重启核心' : '监听或出站变化，预计重启核心',
  ][tier] + '（预计 Tier ' + tier + '）';
  const changedServices = [];
  if (dnsChanged) {
    if (old.resolver !== planned.resolver) changedServices.push(old.resolver);
    changedServices.push(planned.resolver);
  }
  if (fwChanged) changedServices.push('防火墙与地址集合');
  if (routeChanged || endpointsChanged || mainTagChanged || replaced || inboundChanged || layoutChanged || observatoryChanged) changedServices.push('代理核心');
  if (sidecarChanged) changedServices.push('旁路进程');

  return {
    ok: errors.length === 0,
    canSaveDraft: errors.every(e => e.category === 'global_risk'),
    planId: uid('plan'),
    tier, tierLabel, changedServices,
    needsRestart: tier === 4,
    mayInterruptConnections: tier > 0,
    affectedDevices,
    changedRuleCount,
    errors,
    warnings: diag.warnings,
    infos: diag.infos,
    quota: diag.quota,
    hasAnyDiff,
  };
}

// ==================== Reference Back-Query ====================

// The device tree and remaining_xray can both be dormant. When default_acl_mode is 0 (direct),
// remaining_xray is never active.
function referenceTrees(profiles, mainMode) {
  const remaining = mainMode === 7 && resolveDefaultKernelMode(profiles, mainMode) !== 0;
  return [
    ...profiles.devices.map(card => ({
      cardId: card.id, cardName: cardDisplayName(card), cardType: 'device', card,
      active: isDeviceActive(card, mainMode) && card.mode === 7, gate: card.gate,
    })),
    {
      cardId: 'remaining_xray', cardType: 'xray', card: profiles.remaining_xray,
      cardName: profiles.devices.some(c => isDeviceActive(c, mainMode)) ? '剩余主机' : '全部主机',
      active: remaining, gate: profiles.default_gate,
    },
  ];
}

function visitReferences(profiles, mainMode, visit, includeKernel = false) {
  for (const { card, cardId, cardName, cardType, active, gate } of referenceTrees(profiles, mainMode)) {
    const scope = { cardId, cardName, cardType };
    if (includeKernel && cardType === 'device' && isDeviceActive(card, mainMode) && card.mode !== 0 && card.mode !== 7) {
      visit({ kind: 'main' }, { ...scope, ruleId: '__main__', ruleName: '设备主节点', role: 'default', active: true });
    }
    for (const rule of card.rules) {
      visit(rule.target, {
        ...scope, ruleId: rule.id, ruleName: rule.name, role: 'rule', active: active && rule.enabled,
      }, rule.match_type === 'preset' ? rule.preset_id : '');
    }
    visit(card.default_target, {
      ...scope, ruleId: '__default__', ruleName: '卡片兜底', role: 'default',
      active: active && normalizeIngressMode(gate.ingress_mode) !== 'on_demand',
    });
  }
}

// B03 is a read-only projection. It never rewrites user data, identities,
// paused rules or ordering keys. Invalid inputs and broken references differ.
export function resolveProfileReferences(input) {
  const allowed = ['profiles', 'nodes', 'sourceNodes', 'mainMode', 'mainId', 'presets', 'customPresets', 'rulesetRev'];
  if (!record(input) || Object.keys(input).some(k => !allowed.includes(k))) throw new TypeError('引用上下文字段无效');
  const { profiles, nodes, sourceNodes = [], mainMode, mainId, presets, customPresets = [], rulesetRev } = input;
  if (profiles?.version !== SCHEMA_VERSION) throw new TypeError('请先将设备档案迁移到当前版本');
  requireProfile(profiles);
  if (!DEVICE_MODES.some(m => m.value === mainMode)) throw new TypeError('mainMode 无效');
  if (!isText(mainId) || (mainId !== '' && !positiveId.test(mainId))) throw new TypeError('mainId 无效');
  if (!isText(rulesetRev) || !nonEmpty(rulesetRev)) throw new TypeError('缺少有效的 rulesetRev');
  const live = indexNodeCatalog(nodes);
  const source = indexNodeCatalog(sourceNodes, true);
  const currentNode = live.byId.get(mainId);
  const catalog = createPresetCatalog(presets, customPresets);
  const main = resolveNodeTarget({ kind: 'main' }, live, currentNode);
  const usesXray = mainMode === 7 || profiles.devices.some(c => isDeviceActive(c, mainMode) && c.mode === 7);
  const mainStatus = usesXray ? main.status : 'inactive';
  const tags = new Set(), references = [], presetRefs = new Map();
  let ok = !usesXray || validResolution(main);
  if (usesXray && ok) tags.add(main.outboundTag);
  let candidateCount = 0, outputBytes = 0;
  const encoder = new TextEncoder();
  function account(value) {
    outputBytes += encoder.encode(JSON.stringify(value)).length;
    if (outputBytes > 16 * 1024 * 1024) throw new RangeError('引用结果超过容量限制');
  }

  visitReferences(profiles, mainMode, (target, { cardId, ruleId, active }, presetId = '') => {
    const resolved = resolveNodeTarget(target, live, currentNode, source);
    candidateCount += resolved.candidates?.length || 0;
    if (candidateCount > 65536) throw new RangeError('候选节点数量超过容量限制');
    if (presetId && !presetRefs.has(presetId)) {
      const { status, domains, ips } = catalog.resolve(presetId);
      const preset = { id: presetId, status, domains, ips };
      account(preset);
      presetRefs.set(presetId, preset);
    }
    const presetStatus = presetId ? presetRefs.get(presetId).status : '';
    if (active) {
      if (!validResolution(resolved) || (presetId && presetStatus !== 'exact')) ok = false;
      if (validResolution(resolved) && resolved.node) tags.add(resolved.outboundTag);
    }
    const ref = {
      cardId, ruleId, active, kind: resolved.kind, status: resolved.status,
      nodeId: resolved.node?.id || '',
      identity: resolved.kind === 'main' ? currentNode?.identity || '' : resolved.identity || '',
      outboundTag: resolved.outboundTag || '',
      candidates: (resolved.candidates || []).map(n => n.id), presetId, presetStatus,
    };
    account(ref);
    references.push(ref);
  });
  return { ok, rulesetRev, mainStatus, physicalTags: [...tags], references, presets: [...presetRefs.values()] };
}

// Include orphaned and dormant selections. Do not list unrelated catalog
// entries or merge an orphan with a new user of the same number.
export function referenceChoiceKey(target, node) {
  return node ? 'node:' + node.id + '@' + (node.identity || '') : 'unresolved:' + targetToKey(target);
}

export function referenceChoices(profiles, nodes, currentNode, presets, mainMode = 7) {
  const rows = new Map();
  const names = new Map(presets.map(p => [p.id, p.name || p.label || p.id]));
  visitReferences(profiles, mainMode, (target, scope, presetId) => {
    if (presetId) {
      const key = 'preset:' + presetId;
      rows.set(key, { key, kind: 'preset', id: presetId, label: names.get(presetId) || presetId + '（缺失）' });
    }
    if (!['node', 'main'].includes(target.kind)) return;
    const resolved = resolveNodeTarget(target, nodes, currentNode);
    const id = String(resolved.node?.id || target.node_id || '');
    const identity = resolved.node?.identity || target.identity || '';
    const key = referenceChoiceKey(target, resolved.node);
    const label = (id ? '#' + id + ' ' : '') + resolved.label;
    rows.set(key, { key, kind: 'node', id, identity, label, unresolved: !resolved.node, missingMain: target.kind === 'main' && !resolved.node });
  }, true);
  return [...rows.values()];
}

export function queryEntityReferences(profiles, { kind, id, identity = '', unresolved = false, missingMain = false }, nodes, currentNode = null, mainMode = 7, sourceNodes = []) {
  if (!profiles) return [];
  const hits = [];
  const p = profiles;
  const nodeGroups = getNodeGroups(p);
  const nodeMatches = (targetObj, resolvedObj) => {
    const node = resolvedObj.node;
    if (node) {
      return !missingMain && !unresolved && (id || identity) && (!id || String(node.id) === String(id)) && (!identity || node.identity === identity);
    }
    return !missingMain && unresolved && String(targetObj.node_id || '') === String(id || '') && (resolvedObj.identity || '') === identity;
  };
  visitReferences(p, mainMode, (target, scope, presetId) => {
    if (kind === 'preset' && presetId && presetId === id) {
      hits.push({ ...scope, bindingType: 'preset', note: scope.active ? '生效规则引用' : '已暂停或休眠规则引用' });
      return;
    }
    if (kind === 'group' && target.kind === 'group' && target.group_id === id) {
      hits.push({ ...scope, bindingType: 'group', note: scope.active ? '生效规则引用' : '已暂停或休眠规则引用' });
      return;
    }
    if (kind === 'node' && target.kind === 'group') {
      const grp = nodeGroups.find((g) => g.id === target.group_id);
      if (!grp) return;
      const ev = evaluateGroupMembers(grp, Array.isArray(nodes) ? nodes : [], { sourceNodes });
      for (const m of ev.members) {
        const res = m.node ? { node: m.node, status: m.status, identity: m.identity } : { node: null, status: m.status, identity: m.identity };
        if (nodeMatches({ node_id: m.nodeId, identity: m.identity }, res)) {
          hits.push({
            ...scope,
            bindingType: 'group_member',
            status: m.status,
            note: `经由节点分组【${grp.name || grp.id}】引用`,
          });
          break;
        }
      }
      return;
    }
    if (kind !== 'node' || !['node', 'main'].includes(target.kind)) return;
    const resolved = resolveNodeTarget(target, nodes, currentNode, sourceNodes);
    const node = resolved.node;
    const dynamic = target.kind === 'main';
    if (node && Number(node.type) === 10 && !missingMain) {
      for (const end of ['relay', 'landing']) {
        const endpoint = { kind: 'node', node_id: node['chain_' + end + '_id'], identity: node['chain_' + end + '_identity'] };
        if (!endpoint.node_id && !endpoint.identity) continue;
        const via = resolveNodeTarget(endpoint, nodes, currentNode, sourceNodes);
        if (via.node ? !unresolved && (id || identity) && (!id || String(via.node.id) === String(id)) && (!identity || via.node.identity === identity)
          : unresolved && String(endpoint.node_id || '') === String(id || '') && (via.identity || '') === identity) {
          hits.push({ ...scope, bindingType: 'chain_' + end, status: via.status, note: end === 'relay' ? '链式中转节点' : '链式落地节点' });
        }
      }
    }
    // Once a result has a current ID, match it and its identity together.
    // Unresolved intent is still discoverable for repair, never as a new
    // reference to the current owner of a recycled number.
    const found = node
      ? !missingMain && !unresolved && (id || identity) && (!id || String(node.id) === String(id)) && (!identity || node.identity === identity)
      : dynamic ? missingMain : !missingMain && unresolved && String(target.node_id || '') === String(id || '') &&
          (resolved.identity || '') === identity;
    if (!found) return;
    const note = dynamic ? '动态跟随主节点' : '固定节点引用';
    hits.push({ ...scope, bindingType: dynamic ? 'dynamic_main' : 'fixed_node', status: resolved.status,
      note: resolved.reason ? note + ' · ' + resolved.reason : note });
  }, true);
  return hits;
}

// ==================== Upgraded Accurate Traffic Tracer ====================

function domainMatchesExpr(domain, expr) {
  const d = String(domain || '').trim().toLowerCase();
  const e = String(expr || '').trim();
  if (!d || !e) return false;
  if (e.startsWith('full:')) return d === e.slice(5).toLowerCase();
  if (e.startsWith('keyword:')) return d.includes(e.slice(8).toLowerCase());
  if (e.startsWith('regexp:')) {
    try {
      return new RegExp(e.slice(7), 'i').test(d);
    } catch {
      return false;
    }
  }
  const clean = (e.startsWith('domain:') ? e.slice(7) : e).toLowerCase();
  return d === clean || d.endsWith('.' + clean);
}

export function isProjectableDomain(expr) {
  const e = String(expr || '').trim();
  if (!e || e.startsWith('keyword:') || e.startsWith('regexp:')) return false;
  if (/^ext:geosite_extra_[0-9a-f]{16}\.dat:FSS$/.test(e)) return true;
  return validateCustomDomainLine(e).ok;
}

// Mirror the static ignlist in ssconfig.sh. Dynamically exempted servers
// and the user's allow/deny sets are not available to a local simulation.
const STATIC_EXEMPT = [
  '0.0.0.0/8', '10.0.0.0/8', '100.64.0.0/10', '127.0.0.0/8', '169.254.0.0/16',
  '172.16.0.0/12', '192.168.0.0/16', '192.18.0.0/15', '224.0.0.0/4', '240.0.0.0/4',
  '223.5.5.5', '223.6.6.6', '114.114.114.114', '114.114.115.115', '1.2.4.8', '210.2.4.8',
  '117.50.11.11', '117.50.22.22', '180.76.76.76', '119.29.29.29', '::1/128', 'fe80::/10',
];

const CONNECTIVITY_HOSTS = new Set([
  'connectivitycheck.platform.hicloud.com', 'connectivitycheck.platform.hihonorcloud.com',
  'connectivitycheck.cbg-app.huawei.com', 'connect.rom.miui.com', 'wifi.vivo.com.cn',
  'conn1.oppomobile.com', 'conn2.oppomobile.com', 'connectivity.samsung.com.cn', 'www.qualcomm.cn',
]);

// DNS and static address projection happens before checking any rule's
// transport or port. A candidate may have come from a different device.
function sharedCandidate(profiles, domain, destIp, presets, mainMode = 7) {
  const sources = profiles.devices.filter(c => c.mode === 7 && isDeviceActive(c, mainMode));
  if (mainMode === 7 && resolveDefaultKernelMode(profiles, 7) !== 0) {
    sources.push({ ...profiles.remaining_xray, id: 'remaining_xray', gate: profiles.default_gate });
  }
  let possible = null;
  for (const card of sources) {
    if (card.enabled === false || normalizeIngressMode(card.gate?.ingress_mode) !== 'on_demand') continue;
    for (const r of card.rules || []) {
      if (r.enabled === false || normalizeTarget(r.target).kind === 'direct') continue;
      if (r.match_type !== 'custom' && r.match_type !== 'preset') continue;
      const preset = r.match_type === 'preset' ? presets.find((p) => p.id === r.preset_id) : null;
      if (r.match_type === 'preset' && !preset) continue;
      const ips = preset ? preset.ips || preset.sampleCidrs : r.custom_ips;
      const domains = preset ? preset.domains || preset.sampleDomains : r.custom_domains;
      if (destIp && ips?.some((ip) => ipMatchesCidr(destIp, ip))) {
        return { cardId: card.id, staticHit: !preset || preset.custom, kind: preset && !preset.custom ? '样例网段' : '静态网段' };
      }
      if (domain && domains?.some((d) => isProjectableDomain(d) && domainMatchesExpr(domain, d))) {
        possible = { cardId: card.id, kind: '域名候选，需 DNS 回填' };
      }
    }
  }
  return possible;
}

function evaluateTraceRule(rule, { domain, destIp, network, port, protocol }, presets) {
  if (rule.enabled === false) return { reason: '规则已暂停' };
  if (rule.network && !rule.network.split(',').includes(network)) return { reason: '传输协议不符' };
  if (rule.port && !portMatchesExpr(port, rule.port)) return { reason: '目标端口未纳入' };
  if (rule.match_type === 'any') return { hit: true };
  if (rule.match_type === 'protocol') {
    if (!protocol) return { unknown: true, reason: '尚无嗅探结果' };
    return rule.protocol?.includes(protocol) ? { hit: true, note: '此路径假设实际嗅探到所选协议。' } : { reason: '嗅探协议不符' };
  }
  const preset = rule.match_type === 'preset' ? presets.find((p) => p.id === rule.preset_id) : null;
  if (rule.match_type === 'preset' && !preset) return { unknown: true, reason: '缺少规则集' };
  const domains = (preset ? preset.domains || preset.sampleDomains : rule.custom_domains) || [];
  const ips = (preset ? preset.ips || preset.sampleCidrs : rule.custom_ips) || [];
  const sample = preset && !preset.custom;
  if (domains.some((d) => domainMatchesExpr(domain, d)) || (destIp && ips.some((ip) => ipMatchesCidr(destIp, ip)))) {
    return { hit: true, note: sample ? '仅匹配本地样例，仍需路由器核对完整 DAT。' : '' };
  }
  if (domains.some(d => d.startsWith('ext:')) || ips.some(ip => ip.startsWith('ext:'))) {
    return { unknown: true, reason: '定制规则内容由路由器加载，需核对实际匹配结果' };
  }
  if (sample || domains.some((d) => d.startsWith('geosite:')) || ips.some((ip) => ip.startsWith('geoip:'))) {
    return { unknown: true, reason: '样例未命中，须核对完整 DAT' };
  }
  if ((!destIp && ips.length) || (!domain && domains.length)) {
    return { unknown: true, reason: !destIp ? '缺少解析地址' : '缺少嗅探域名' };
  }
  return { reason: '域名与地址均未命中' };
}

// A shared DNS address only establishes kernel membership. User lists
// belong to the Xray stage and are checked against this request's name/IP.
function traceListEvidence(query, domain, destIp, family) {
  const sets = query.sets;
  const lists = own(query, 'xrayLists') ? query.xrayLists : {};
  const suffix = family === 'ipv6' ? '6' : '';
  const keys = ['whiteDomains', 'whiteCidrs', 'blackDomains', 'blackCidrs'];
  const kernel = ['ignlist', 'white_list', 'black_list', 'chnroute', 'gfwlist', 'router', 'shunt_od_dyn', 'shunt_od_static'];
  if (!lists || typeof lists !== 'object' || Array.isArray(lists) ||
      Object.keys(lists).some((key) => !keys.includes(key))) return null;
  if (own(query, 'sniffed') && typeof query.sniffed !== 'boolean') return null;
  const allowed = new Set(kernel.map((name) => name + suffix));
  if (domain) allowed.add('white_domain').add('black_domain');
  if (sets !== undefined && (!Array.isArray(sets) || sets.length > 65536 || sets.some((s) => !allowed.has(s)))) return null;
  for (const [key, entries] of Object.entries(lists)) {
    if (!Array.isArray(entries) || entries.length > 65536) return null;
    for (const entry of entries) {
      if (!isText(entry) || entry !== entry.trim()) return null;
      if (key.endsWith('Domains')) {
        if (entry.includes(':') && !/^(domain|full):/.test(entry)) return null;
        if (!['domain', 'full'].includes(validateCustomDomainLine(entry).kind)) return null;
      } else if (!isValidIpOrCidr(entry)) return null;
    }
  }
  const member = (name) => sets?.includes(name + suffix);
  const result = { member };
  for (const color of ['white', 'black']) {
    const names = lists[color + 'Domains'];
    const cidrs = lists[color + 'Cidrs']?.filter((entry) => entry.includes(':') === (family === 'ipv6'));
    const witness = sets?.includes(color + '_domain');
    const byName = names?.some((entry) => domainMatchesExpr(domain, entry));
    if (witness && names && !byName) return null;
    if (witness || byName) result[color] = '域名';
    else if (cidrs?.some((entry) => ipMatchesCidr(destIp, entry))) result[color] = '地址或网段';
    else if (!names || !cidrs || (!domain && !query.sniffed && names.length) || (!destIp && cidrs.length)) result[color] = null;
    else result[color] = false;
  }
  return result;
}

// The preview never invents DNS, DAT or ipset evidence. A hypothetical
// branch is labelled conditional even if its Xray decision is unambiguous.
export function traceTraffic(profiles, query, { mainMode = 7, proxyIpv6 = false, capabilities, presets = [], customPresets = [], sourceNodes = [], nodes, currentNode = null } = {}) {
  const family = query.family === 'ipv6' ? 'ipv6' : 'ipv4';
  const srcIp = String(query.ip || '').trim();
  const srcMac = String(query.mac || '').trim().toUpperCase();
  const domain = query.targetType === 'ip' ? '' : String(query.domain || '').trim().toLowerCase().replace(/\.$/, '');
  const destIp = String(query.destIp || (query.targetType === 'ip' ? query.domain : '') || '').trim();
  const protocol = String(query.protocol || '').trim().toLowerCase();
  const network = String(query.network || 'tcp').toLowerCase();
  const port = Number(query.port ?? 443);
  const steps = [], misses = [], notes = [];
  let certainty = 'certain';
  let cardType = 'system', cardId = '';
  const step = (label, ruleId = null) => steps.push({ label, cardType, cardId, ruleId });
  const finish = (outboundLabel, ruleId = null) => ({ cardId, cardType, ruleId, certainty, outboundLabel, steps, misses, notes });
  const unknown = (reason) => {
    certainty = 'insufficient';
    step(reason);
    return finish('信息不足，无法判断去向');
  };
  const direct = (reason) => {
    step(reason);
    return finish('内核直连（' + reason + '）');
  };
  const nodeGroups = getNodeGroups(profiles);
  const labelFor = (target) => {
    const effTarget = target?.kind === 'main' && profiles.main_target?.kind === 'group' ? profiles.main_target : target;
    const resolved = resolveNodeTarget(effTarget, nodes, currentNode, sourceNodes, nodeGroups);
    if (!validResolution(resolved)) {
      certainty = 'insufficient';
      notes.push(resolved.reason || '无法确定所选出站。');
      return '出站不可用';
    }
    if (resolved.kind === 'direct') return 'Xray直连 (direct)';
    if (resolved.kind === 'block') return 'Xray屏蔽 (reject)';
    if (resolved.kind === 'group') {
      const strat = getGroupStrategyInfo(resolved.strategy).shortLabel;
      const prefix = target?.kind === 'main' ? '主节点 · ' : '虚拟节点 · ';
      return `${prefix}${resolved.label}（${strat} · ${resolved.memberCount} 节点）`;
    }
    return resolved.kind === 'main' ? '主节点 · ' + resolved.label : resolved.label;
  };

  const validIp = family === 'ipv6' ? isValidIpv6 : isValidIpv4;
  if (!query.skipDeviceMatch && srcIp && !validIp(srcIp)) return unknown('来源 IP 与所选地址族不符');
  if (!query.skipDeviceMatch && srcMac && !isValidMac(srcMac)) return unknown('来源 MAC 无效');
  if (destIp && !validIp(destIp)) return unknown('目标 IP 与所选地址族不符');
  const evidence = traceListEvidence(query, domain, destIp, family);
  if (!evidence) return unknown('地址集合或 Xray 用户名单证据无效或相互矛盾');
  const { member } = evidence;
  if (!Number.isInteger(port) || port < 1 || port > 65535) return unknown('目标端口无效');
  if (family === 'ipv6') {
    if (capabilities?.ipv6Deferred || capabilities?.ipv6Ready === false) return direct('IPv6 代理尚未就绪');
    if (capabilities?.ipsetV6 === false) return direct('固件缺少 IPv6 地址集合支持');
    if (capabilities?.ip6tables === false || capabilities?.redirectV6 === false) return direct('固件不具备 IPv6 透明代理所需能力');
    if (!proxyIpv6) return direct('IPv6 未代理');
    if (capabilities?.xtMacV6 === false) notes.push('固件无法按 MAC 接管 IPv6，使用默认主机策略。');
  }
  if (destIp && STATIC_EXEMPT.some((range) => ipMatchesCidr(destIp, range))) return direct('命中系统保留地址');
  if (member('ignlist')) return direct('命中系统动态豁免集合');
  if (CONNECTIVITY_HOSTS.has(domain)) {
    certainty = 'conditional';
    step('系统连通性检测域名优先直连');
    return finish('系统直连（依赖域名识别）');
  }

  // A missing source field must not fall through to a lower priority card.
  // Layer-3 VPN/Tailscale packets (100.64.0.0/10) carry no Ethernet MAC header, so MAC-requiring rules never match them.
  const isL3TunnelIp = family === 'ipv4' && srcIp && !srcMac && ipMatchesCidr(srcIp, '100.64.0.0/10');
  function selectCard(cards) {
    for (const card of cards || []) {
      if (!isDeviceActive(card, mainMode)) continue;
      for (const member of card.members || []) {
        if (member.enabled === false) continue;
        const mode = member.match_mode || 'ip';
        const mac = String(member.mac || '').trim().toUpperCase();
        if (family === 'ipv6' && (mode === 'ip' || (mode === 'ip_mac' && member.ipv6_mode === 'skip'))) continue;
        const needIp = family === 'ipv4' && mode !== 'mac';
        const needMac = mode !== 'ip';
        if (needMac && isL3TunnelIp) continue;
        if (needMac && !isValidMac(mac)) continue;
        if (needIp && srcIp && !ipMatchesCidr(srcIp, member.ip)) continue;
        if (needMac && srcMac && mac !== srcMac) continue;
        if (needIp && !srcIp) return { missing: '来源 IPv4' };
        if (needMac && !srcMac) return { missing: '来源 MAC' };
        return { card, member };
      }
    }
    return null;
  }

  const skipDevices = query.skipDeviceMatch || (family === 'ipv6' && capabilities?.xtMacV6 === false);
  if (skipDevices) step('跳过设备匹配，仅查默认策略');
  const matchHit = !skipDevices && selectCard(profiles.devices);
  if (matchHit?.missing) return unknown('缺少' + matchHit.missing + '，无法确认优先策略卡');
  const selected = matchHit?.card || null;
  const selectedMember = matchHit?.member || null;
  const mode = selected ? selected.mode : resolveDefaultKernelMode(profiles, mainMode);
  const gate = selected?.gate || profiles.default_gate;
  cardType = selected ? 'device' : mainMode !== 7 ? 'kernel' : 'xray';
  cardId = selected?.id || (mainMode !== 7 ? 'default_kernel' : 'remaining_xray');
  if (selected) {
    const mHint = selectedMember ? (selectedMember.label || formatMemberTarget(selectedMember)) : '';
    step('命中策略卡【' + cardDisplayName(selected) + '】' + (mHint && mHint !== cardDisplayName(selected) ? `（${mHint}）` : ''));
  }
  if (mode === 0) return direct(selected ? 'Mode 0 不代理' : '默认主机不代理');

  const quic = network === 'udp' && port === 443 && gate.quic_block;
  if (network === 'udp' && !gate.udp && !quic) return direct('UDP 未代理');
  if (!quic && network === 'tcp' && !portMatchesExpr(port, getGatePortsExpr(gate))) {
    return direct(network.toUpperCase() + ' 端口未纳入');
  }
  if (!domain && !destIp && !protocol) return unknown('请提供目标域名、目标 IP 或嗅探协议');

  const ingress = mode === 7 ? normalizeIngressMode(gate.ingress_mode) : null;
  try {
    presets = tracePresets(presets, customPresets);
  } catch (err) {
    return unknown(err.message);
  }
  const candidate = ingress === 'on_demand' ? sharedCandidate(profiles, domain, destIp, presets, mainMode) : null;
  const candidateKnown = candidate?.staticHit || member('shunt_od_dyn') || member('shunt_od_static') || member('black_list');
  const assume = (note) => {
    if (certainty === 'certain') certainty = 'conditional';
    notes.push(note);
  };
  if (!query.sets || !destIp) assume('缺少内核地址集合或目标 IP，以下路径假设未被优先直连。');
  if (member('white_list')) return direct('命中内核白名单集合');
  if (mode === 6 && member('gfwlist')) return direct('回国模式命中 GFWList');
  if (!member('black_list')) {
    if ((mode === 2 || mode === 3 || ingress === 'chnroute') && member('chnroute')) return direct('命中大陆网段');
    if (query.sets && destIp && mode === 1 && !member('gfwlist')) return direct('未命中转发集合');
    if (query.sets && destIp && ingress === 'on_demand' && !candidateKnown) return direct('未命中按需引流集合');
  }
  if (ingress === 'on_demand') {
    if (candidate) {
      step((candidate.cardId === cardId ? '本卡' : '其他卡共享') + candidate.kind);
    } else {
      step('未找到可独立引流的已知候选');
    }
    if (!candidateKnown) notes.push('候选地址须由路由器 DNS 或静态网段提供。共享地址和黑名单也可能引流，未引流则内核直连。');
  } else if (ingress === 'chnroute') {
    step('大陆白名单入口');
    notes.push('大陆地址通常在内核直连，命中黑名单时可进入 Xray。');
  } else if (ingress === 'all') {
    step('全局引流入口');
  } else {
    step('按' + MODE_LABELS[mode] + '筛选目标');
  }

  if (quic) {
    step('UDP 443 按入口候选集合过滤，先于 Xray 规则');
    if (query.sets && destIp) return finish('内核屏蔽 QUIC (REJECT)');
    return finish('待代理目标屏蔽 QUIC (REJECT)，其余直连');
  }
  if (mainMode !== 7 && mode !== 7) {
    // Ordinary mode has no Xray rule tree to verify the main exit against.
    certainty = 'conditional';
    if (profiles.main_target?.kind === 'group') {
      const grp = nodeGroups.find((g) => g.id === profiles.main_target.group_id);
      return finish('若通过入口筛选，走主节点 · ' + (grp?.name || profiles.main_target.label_snapshot || '虚拟节点'));
    }
    return finish('若通过入口筛选，走' + ((nodes === undefined ? currentNode : catalogById(nodes, String(currentNode?.id)))?.name || '主节点'));
  }
  if (!query.sniffed) assume('以下按 Xray 能识别所填域名和协议推演。');
  if (evidence.white) {
    step('命中 Xray 用户白名单' + evidence.white + '，优先直连');
    return finish(labelFor({ kind: 'direct' }));
  }
  if (evidence.white === null) assume('Xray 用户白名单证据不完整，若命中则直连。');
  if (member('black_list')) step('内核黑名单集合可由 DNS 回填，Xray 仍需独立判断');
  if (mode !== 7) {
    step('固定主节点，经 direct-main-in 绕过设备规则树');
    return finish(labelFor({ kind: 'main' }));
  }

  const target = selected || profiles.remaining_xray;
  const implicitDirect = normalizeIngressMode(target.gate?.ingress_mode || profiles.default_gate.ingress_mode) === 'on_demand';
  const checkBlacklist = () => {
    if (evidence.black === null) assume('Xray 用户黑名单证据不完整，以下按未命中推演。若命中则走主节点。');
    if (!evidence.black) return null;
    step('命中 Xray 用户黑名单' + evidence.black + '，走主节点', '__blacklist__');
    return finish(labelFor({ kind: 'main' }), '__blacklist__');
  };

  // Candidate membership does not alter rule order. A protocol or port-only
  // rule can win even when a different card or later rule admitted the packet.
  for (const rule of target.rules || []) {
    const ev = evaluateTraceRule(rule, { domain, destIp, protocol, network, port }, presets);
    if (!ev.hit) {
      misses.push({ ruleId: rule.id, name: rule.name, reason: ev.reason });
      if (ev.unknown && certainty !== 'insufficient') {
        certainty = 'insufficient';
        notes.push('【' + rule.name + '】' + ev.reason + '。后续路径仅在该规则及其他待确认规则均未命中时成立。');
      }
      continue;
    }
    if (ev.note) assume(ev.note);
    const label = labelFor(rule.target);
    step('若已进入 Xray，按顺序匹配【' + rule.name + '】→ ' + label, rule.id);
    return finish(label, rule.id);
  }
  const forced = checkBlacklist();
  if (forced) return forced;
  if (implicitDirect) {
    step('剩余流量由 Xray 隐式直连', '__ondemand_direct__');
    return finish(ingress === 'on_demand' && !candidateKnown ? '未引流则内核直连，进入 Xray 后兜底直连' : 'Xray 兜底直连', '__ondemand_direct__');
  }
  const label = labelFor(target.default_target);
  step('进入 Xray 后的卡片兜底 → ' + label, '__default__');
  return finish(label, '__default__');
}

export function compareTraceResults(runningRes, draftRes) {
  if (!runningRes || !draftRes) return null;
  const changed =
    runningRes.outboundLabel !== draftRes.outboundLabel ||
    runningRes.cardId !== draftRes.cardId ||
    runningRes.ruleId !== draftRes.ruleId ||
    runningRes.certainty !== draftRes.certainty;
  let divergeIndex = -1;
  const maxLen = Math.max(runningRes.steps.length, draftRes.steps.length);
  for (let i = 0; i < maxLen; i++) {
    if ((runningRes.steps[i]?.label || '') !== (draftRes.steps[i]?.label || '')) {
      divergeIndex = i;
      break;
    }
  }
  return {
    changed: changed || divergeIndex >= 0,
    divergeIndex,
    runningOutbound: runningRes.outboundLabel,
    draftOutbound: draftRes.outboundLabel,
  };
}

// ==================== Privacy-Free Policy Template Export / Import ====================

export const TEMPLATE_FORMAT = 'fancyss-shunt-template';
export const TEMPLATE_VERSION = 1;

// Strips all device IPs/MACs and abstracts concrete node references into reusable named slots.
export function exportPolicyTemplate(card, nodes = [], presets = []) {
  const slotByNodeKey = new Map();
  const slots = [];
  const customPresetIds = new Set();
  const customSet = new Set(presets.filter(p => p.custom || p.customPreset).map(p => p.id));

  const abstractTarget = (rawTarget) => {
    const t = normalizeTarget(rawTarget);
    if (t.kind === 'direct' || t.kind === 'block' || t.kind === 'main') return { kind: t.kind };
    if (t.kind === 'node' || t.kind === 'group') {
      const key = targetToKey(t);
      if (!slotByNodeKey.has(key)) {
        const slotId = `slot_${slots.length + 1}`;
        const resolved = t.kind === 'node' ? resolveNodeTarget(t, nodes) : null;
        const hintName = t.kind === 'group' ? (t.label_snapshot || `节点分组 ${slots.length + 1}`) : (resolved.node?.name || t.label_snapshot || `节点槽位 ${slots.length + 1}`);
        const cleanLabel = String(hintName).replace(/^[\u{1F1E6}-\u{1F1FF}\u{1F6E1}\u{FE0F}\s]+/gu, '').trim() || `出口槽位 ${slots.length + 1}`;
        slotByNodeKey.set(key, slotId);
        slots.push({ id: slotId, label: cleanLabel, hint: hintName });
      }
      return { kind: 'slot', slot_id: slotByNodeKey.get(key) };
    }
    return { kind: 'main' };
  };

  const exportedRules = (card.rules || []).map((r) => {
    if (r.match_type === 'preset' && r.preset_id && customSet.has(r.preset_id)) {
      customPresetIds.add(r.preset_id);
    }
    return {
      name: String(r.name || ''),
      enabled: r.enabled !== false,
      match_type: r.match_type || 'preset',
      preset_id: r.preset_id || '',
      custom_domains: Array.isArray(r.custom_domains) ? [...r.custom_domains] : [],
      custom_ips: Array.isArray(r.custom_ips) ? [...r.custom_ips] : [],
      protocol: Array.isArray(r.protocol) ? [...r.protocol] : [],
      network: r.network || 'tcp,udp',
      port: String(r.port || ''),
      target: abstractTarget(r.target),
    };
  });

  const exportedDefault = abstractTarget(card.default_target || { kind: 'main' });

  return {
    format: TEMPLATE_FORMAT,
    version: TEMPLATE_VERSION,
    exported_at: Math.floor(Date.now() / 1000),
    strategy: {
      name: String(card.name || '共享分流策略').trim() || '共享分流策略',
      icon: String(card.icon || 'device'),
      mode: Number(card.mode ?? 7),
      gate: createDefaultGate(card.gate),
      rules: exportedRules,
      default_target: exportedDefault,
    },
    slots,
    required_custom_presets: [...customPresetIds],
  };
}

export function parsePolicyTemplate(rawText) {
  let obj;
  try {
    obj = typeof rawText === 'string' ? JSON.parse(rawText) : rawText;
  } catch {
    return { ok: false, error: '模板 JSON 语法错误，请检查是否粘贴完整。' };
  }
  if (!record(obj) || obj.format !== TEMPLATE_FORMAT || obj.version !== TEMPLATE_VERSION) {
    return { ok: false, error: '不是有效的 fancyss 策略模板（缺少 format 或版本不受支持）。' };
  }
  const s = obj.strategy;
  if (!record(s) || !DEVICE_MODES.some(m => m.value === Number(s.mode))) {
    return { ok: false, error: '模板缺少有效的策略模式定义。' };
  }
  const slots = Array.isArray(obj.slots) ? obj.slots.filter(sl => record(sl) && nonEmpty(sl.id)) : [];
  const rules = Array.isArray(s.rules) ? s.rules : [];
  return {
    ok: true,
    template: {
      ...obj,
      strategy: {
        name: String(s.name || '导入的分流策略').trim() || '导入的分流策略',
        icon: String(s.icon || 'device'),
        mode: Number(s.mode),
        gate: createDefaultGate(s.gate),
        rules,
        default_target: record(s.default_target) ? s.default_target : { kind: 'main' },
      },
      slots,
      required_custom_presets: Array.isArray(obj.required_custom_presets) ? obj.required_custom_presets : [],
    },
  };
}

export function instantiatePolicyTemplate(template, { slotBindings = {}, members = [], name = '', nodes = [], nodeGroups = [] } = {}) {
  const s = template.strategy;
  const resolveSlot = (t) => {
    if (!record(t)) return { kind: 'main' };
    if (t.kind === 'slot') {
      const bound = slotBindings[t.slot_id] || 'main';
      return keyToTarget(bound, nodes, null, nodeGroups);
    }
    return normalizeTarget(t);
  };
  const rules = (s.rules || []).map((r) => createRule({
    ...r,
    id: uid('r'),
    target: resolveSlot(r.target),
  }));
  const default_target = resolveSlot(s.default_target);
  return createDevice({
    id: uid('device'),
    name: String(name || s.name || '导入的分流策略').trim(),
    icon: s.icon || 'device',
    mode: Number(s.mode ?? 7),
    members: (members || []).map(createMember),
    gate: createDefaultGate(s.gate),
    rules,
    default_target,
    outbound_order: ['direct', 'block', 'main'],
  });
}
