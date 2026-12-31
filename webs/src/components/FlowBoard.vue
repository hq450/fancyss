<script setup>
import { vReorder } from '../shunt/reorder.js';
import { ref, computed, watch, nextTick, onMounted, onBeforeUnmount } from 'vue';
import HintLabel from './HintLabel.vue';
import {
  buildOrderedOutbounds,
  describeRuleCondition,
  formatBytes,
  formatLatency,
  getGatePortsExpr,
  getProxyCoreLabel,
  isOnDemandProtocolUnsupported,
  MODE_LABELS,
  normalizeIngressMode,
  normalizeTarget,
  normalizeTrafficStats,
  resolveMainTargetInfo,
  resolveNodeTarget,
  resolveOutboundKey,
} from '../shunt/schema.js';

const props = defineProps({
  mode: { type: Number, default: 7 },
  mainMode: { type: Number, default: 7 },
  rules: { type: Array, default: () => [] },
  defaultTarget: { type: Object, default: () => ({ kind: 'main' }) },
  outboundOrder: { type: Array, default: () => [] },
  nodes: { type: Array, default: () => [] },
  nodeGroups: { type: Array, default: () => [] },
  mainTarget: { type: Object, default: null },
  observatory: { type: Object, default: null },
  probing: { type: Boolean, default: false },
  currentNode: { type: Object, default: null },
  presets: { type: Array, default: () => [] },
  trafficStats: { type: Object, default: () => ({}) },
  ingressMode: { type: String, default: '' },
  gate: {
    type: Object,
    default: () => ({ ports: 'all', custom_ports: '', udp: true, quic_block: true }),
  },
  ipStackLabel: { type: String, default: 'IPv4' },
  inboundTag: { type: String, default: 'tproxy-in' },
  gateEl: { type: Object, default: null },
  highlightedRuleId: { type: String, default: '' },
  wblistCounts: { type: Object, default: null },
});

const emit = defineEmits([
  'add-rule',
  'edit-rule',
  'duplicate-rule',
  'delete-rule',
  'toggle-rule',
  'move-rule',
  'edit-default',
  'move-outbound',
  'replace-outbound',
  'open-node-editor',
  'inspect-wblist',
]);

const outboundKey = target => resolveOutboundKey(target, props.nodes, props.currentNode, props.nodeGroups);
const boardRef = ref(null);
const effectiveMode = computed(() => props.mode);
const hasXray = computed(() => effectiveMode.value === 7);
const hasKernel = computed(() => true);
const quicEnabled = computed(() => hasKernel.value && effectiveMode.value !== 0 && Boolean(props.gate?.quic_block));
// A firmware column may be narrow inside a wide window. Follow its width
// until the user explicitly selects a view or expands the kernel pane.
const narrow = ref(false);
const chosenView = ref(null);
const kernelOpen = ref(null);
const compactViewMode = computed({
  get: () => chosenView.value ?? (narrow.value ? 'list' : 'flow'),
  set: value => { chosenView.value = value; },
});
const showKernelZone = computed({
  get: () => hasKernel.value && (!hasXray.value || (kernelOpen.value ?? false)),
  set: value => { kernelOpen.value = value; },
});
const showBlackHint = ref(false);
const focusedRuleId = ref('');

// Element refs
const kZoneRef = ref(null);
const kRuleEls = new Map();
const kTargetEls = new Map();
const kBusRef = ref(null);
const kSvgRef = ref(null);
const bridgeRef = ref(null);
const xRuleEls = new Map();
const xOutEls = new Map();
const xBusRef = ref(null);
const xSvgRef = ref(null);

// Computed geometry states
const gateEntryGeom = ref(null);
const kSvgSize = ref({ w: 180, h: 160 });
const kLines = ref([]);
const kQuicGeom = ref(null);
const kBusSize = ref({ w: 44, h: 160 });
const kCascade = ref({ entry: null, hops: [] });

const bridgeSize = ref({ w: 680, h: 40 });
const bridgeGeom = ref({ path: '', startX: 560, endX: 16, midY: 20 });

const xSvgSize = ref({ w: 180, h: 160 });
const xLines = ref([]);
const xBusSize = ref({ w: 44, h: 160 });
const xCascade = ref({ entry: null, hops: [] });

// Hover states
const hoverKernelRuleId = ref('');
const hoverKernelTargetKey = ref('');
const hoverQuicFilter = ref(false);
const hoverXrayRuleId = ref('');
const hoverXrayOutKey = ref('');

const normIngress = computed(() => normalizeIngressMode(props.ingressMode || props.gate?.ingress_mode));
const isOnDemand = computed(() => hasXray.value && normIngress.value === 'on_demand');
const hasCustomWhite = computed(() => Boolean(props.wblistCounts && Number(props.wblistCounts.whiteTotal) > 0));
const hasCustomBlack = computed(() => Boolean(props.wblistCounts && Number(props.wblistCounts.blackTotal) > 0));
const normStats = computed(() => normalizeTrafficStats(props.trafficStats));
const mainInfo = computed(() =>
  resolveMainTargetInfo(props.mainTarget, props.nodes, props.currentNode, props.nodeGroups)
);
const mainNodeLabel = computed(() =>
  mainInfo.value.isVirtual ? mainInfo.value.label : (props.currentNode?.name || '主节点待选')
);
const emptyRulesText = computed(() => {
  if (isOnDemand.value && hasKernel.value) return '尚未添加按需规则 · 可添加需要代理或屏蔽的域名/IP';
  return '尚未添加精细规则 · 已进入 Xray 的流量按下面的默认路径处理';
});
const blackHint = computed(() => {
  if (!hasXray.value) {
    return props.mainMode === 7
      ? '黑名单目标通过设备入口筛选后，固定走当前主节点。'
      : '命中黑名单的流量交给当前代理核心。系统豁免、白名单和设备端口限制仍然有效。';
  }
  return '黑名单目标通过入口筛选后，先匹配本卡的自定义规则，未命中再走主节点。';
});

// All modes share one ordered list, used by the labels, hover paths and SVG.
// A card's mode selects the destination set. The main mode selects the core.
const kernelRules = computed(() => {
  const m = effectiveMode.value;
  if (m === 0) {
    return [{
      id: 'k_bypass', name: '该设备全部流量', chip: 'RETURN 放行', isRest: true,
      tip: '全部流量由内核直接放行，不再匹配后续设备规则。', targetKey: 'kernel_direct',
    }];
  }
  const g = props.gate || {};
  const list = [];
  const add = (id, name, chip, tip, targetKey, options = {}) => {
    list.push({ id, name, chip, tip, targetKey, ...options });
  };
  const direct = 'kernel_direct';
  const proxy = 'proxy_core';
  add('k_private', '私有 / 局域网 IP', 'ignlist', '局域网、保留地址及代理服务器 IP 直接放行，避免环路。', direct);

  if (g.ports && g.ports !== 'all') {
    const ports = getGatePortsExpr(g);
    add('k_ports', '非代理 TCP 端口', ports,
      '仅允许 TCP 端口 ' + ports + ' 进入代理链，其余 TCP 端口直接放行。',
      direct, { isGateRule: true });
  }
  if (g.udp === false) {
    add('k_udp_off', 'UDP 流量（未代理）', g.quic_block ? '非 443 直连' : 'UDP 关',
      g.quic_block ? '仅拒绝待代理目标的 UDP 443，其余 UDP 流量直接放行。' : '全部 UDP 流量直接放行。',
      direct, { isGateRule: true });
  }

  if (hasCustomWhite.value) {
    add('k_white', '全局白名单', 'white_list', '命中自定义白名单域名或 IP 的流量优先内核直连（点击查看列表）。', direct, { wblistKind: 'white' });
  }
  if (m === 6) {
    add('k_gfw', '海外 GFW 域名', 'gfwlist', '回国模式下，GFWList 目标在本地直连。', direct);
  }
  if (m !== 5 && hasCustomBlack.value) {
    add('k_black', '全局黑名单', 'black_list', blackHint.value, proxy, { hasBlackHint: true, wblistKind: 'black' });
  }

  const rest = (name, chip, tip, target) => add('k_rest', name, chip, tip, target, { isRest: true });
  if (m === 1) {
    add('k_gfw', 'GFWList 域名集合', 'gfwlist', '经 DNS 解析写入 GFWList 集合的目标交给代理核心。', proxy);
    rest('其余未命中流量', '内核放行', '未命中上述代理名单的流量直接放行。', direct);
  } else if (m === 6) {
    rest('其余回国目标流量', '剩余流量', '未被前述规则放行的流量交给代理核心。', proxy);
  } else if (isOnDemand.value) {
    add('k_ondemand', '共享按需候选集', 'shunt_od_dyn / static',
      '按需设备共享 DNS 回填地址和静态网段。进入 Xray 后按本卡规则顺序匹配。', proxy);
    rest('其余未命中流量', '按需直通', '未命中黑名单和共享候选集的流量直接放行。', direct);
  } else if (m === 5 || (m === 7 && normIngress.value === 'all')) {
    rest('其余全部流量', '含国内 IP', '系统豁免和白名单以外的流量全部交给代理核心。', proxy);
  } else {
    add('k_chnroute', '大陆 IP 段', 'chnroute', '命中 chnroute 或 chnroute6 的大陆 IP 直接放行。', direct);
    rest('其余海外流量', '剩余流量', '未命中直连集合的流量交给代理核心。', proxy);
  }
  return list;
});

const proxyDestination = computed(() => {
  if (hasXray.value) {
    return { label: 'Xray 入口', desc: '导入 Xray 核心，可在下方精细分流' };
  }
  const sub = mainInfo.value.isVirtual
    ? `主节点 · ${mainInfo.value.label}`
    : (props.currentNode?.name ? '主节点 · ' + props.currentNode.name : '主节点待选');
  if (props.mainMode === 7) {
    return { label: '固定主节点 (:3335)', sub, desc: '跳过设备分流规则' };
  }
  if (mainInfo.value.isVirtual) {
    return { label: 'Xray 代理（虚拟节点）', sub, desc: '由 Xray 核心经虚拟节点转发' };
  }
  return { label: getProxyCoreLabel(props.currentNode, props.mainMode), sub, desc: '由当前代理核心转发' };
});

const kernelTargets = computed(() => {
  const list = [{
    key: 'kernel_direct',
    label: '内核直连',
    desc: '内核直接放行，不进入代理核心',
    stroke: '#34d399',
    soft: 'rgba(52, 211, 153, 0.14)',
    border: 'rgba(52, 211, 153, 0.42)',
    kind: 'kdirect',
  }];
  if (effectiveMode.value === 0) return list;
  if (quicEnabled.value) {
    list.push({
      key: 'kernel_block',
      label: '内核屏蔽',
      desc: '拒绝 UDP 443，应用可能回退 TCP',
      stroke: '#fb7185',
      soft: 'rgba(251, 113, 133, 0.14)',
      border: 'rgba(251, 113, 133, 0.44)',
      kind: 'kblock',
    });
  }
  list.push({
    key: 'proxy_core',
    ...proxyDestination.value,
    stroke: '#38bdf8',
    soft: 'rgba(56, 189, 248, 0.15)',
    border: 'rgba(56, 189, 248, 0.46)',
    kind: 'proxy_core',
  });
  return list;
});

const kernelTargetMap = computed(() => {
  const m = new Map();
  for (const t of kernelTargets.value) m.set(t.key, t);
  return m;
});

const xrayOutbounds = computed(() => {
  if (!hasXray.value) return [];
  return buildOrderedOutbounds(
    props.rules,
    props.defaultTarget,
    props.outboundOrder,
    props.nodes,
    props.currentNode,
    {
      includeDefault: !isOnDemand.value,
      includeSystemWhite: hasCustomWhite.value,
      includeSystemBlack: hasCustomBlack.value,
      includeImplicitDirect: isOnDemand.value,
      nodeGroups: props.nodeGroups,
      mainTarget: props.mainTarget,
    }
  );
});

const xrayOutboundByKey = computed(() => {
  const m = new Map();
  for (const ob of xrayOutbounds.value) m.set(ob.key, ob);
  return m;
});

const defaultOutboundLabel = computed(() => {
  const r = resolveNodeTarget(props.defaultTarget, props.nodes, props.currentNode, [], props.nodeGroups, props.mainTarget);
  if (r.kind === 'main') {
    if (r.isVirtualMain) return `主节点 · ${r.label}`;
    return props.currentNode?.id ? `主节点 · ${r.label}` : '主节点待选';
  }
  if (r.kind === 'group') return r.label;
  return r.label;
});

function isAwaitingMainOutbound(ob) {
  return Boolean(ob && ob.kind === 'main' && !ob.isVirtualMain && !props.currentNode?.id);
}

function getGroupLiveSummary(ob) {
  if (ob.kind !== 'group' && !ob.isVirtualMain) return null;
  const tags = ob.groupMemberTags || [];
  if (ob.groupStrategy === 'manual') {
    const sel = ob.selectedMember;
    const selNode = sel?.nodeId ? props.nodes.find((n) => String(n.id) === String(sel.nodeId)) : null;
    const lat = formatLatency(selNode?.latency ?? sel?.node?.latency ?? '');
    return {
      activeName: selNode?.name || sel?.label || '',
      locked: false,
      rtt: lat.text && lat.level !== 'na' ? lat.text : '',
      rttTitle: '手动指定成员的最近测速延迟',
      alive: sel ? 1 : 0,
      probed: sel ? 1 : 0,
      total: tags.length,
    };
  }
  const bal = props.observatory?.balancers?.[ob.balancerTag];
  const obsByTag = props.observatory?.byTag;
  const activeTag = bal?.override_target || bal?.principle_targets?.[0] || '';
  const activeId = activeTag.startsWith('proxy') ? activeTag.slice(5) : '';
  const activeNode = activeId ? props.nodes.find((n) => String(n.id) === activeId) : null;
  const activeObs = activeTag && obsByTag ? obsByTag.get(activeTag) : null;
  let alive = 0;
  let probed = 0;
  if (obsByTag) {
    for (const t of tags) {
      const s = obsByTag.get(t);
      if (s) { probed++; if (s.alive) alive++; }
    }
  }
  const rtt = activeObs ? (activeObs.alive ? `${activeObs.delay_ms}ms` : '离线') : '';
  const rttTitle = activeObs
    ? (activeObs.alive
        ? `Xray 热连接观测（1次预热 + 2次热测取最低）\n均值 ${activeObs.avg_ms ?? activeObs.delay_ms}ms · 最低 ${activeObs.min_ms ?? activeObs.delay_ms}ms · 最高 ${activeObs.max_ms ?? activeObs.delay_ms}ms · 抖动 ±${activeObs.dev_ms ?? 0}ms`
        : `离线 · ${activeObs.last_error || '探测失败'}`)
    : '';
  return {
    activeName: activeNode?.name || (activeTag ? activeTag : ''),
    locked: Boolean(bal?.override_target),
    rtt,
    rttTitle,
    alive,
    probed,
    total: tags.length,
  };
}

function getOutboundStat(ob) {
  if (!ob || ob.cfgErr) return { ready: false, status: 'unavailable' };
  if (ob.kind === 'block') return { ready: false, status: 'block', uplink: 0, downlink: 0 };
  const ns = normStats.value;
  if (ob.kind === 'group' || ob.isVirtualMain) {
    const memberTags = Array.isArray(ob.groupMemberTags) && ob.groupMemberTags.length
      ? [...new Set(ob.groupMemberTags.filter(Boolean))]
      : (ob.statsTag ? [ob.statsTag] : []);
    if (!memberTags.length) return { ready: false, status: 'unavailable' };
    if (!ns.ready) return { ready: false, status: ns.status, uplink: 0, downlink: 0 };
    let uplink = 0;
    let downlink = 0;
    let matched = 0;
    for (const tag of memberTags) {
      const entry = ns.stats?.[tag];
      if (entry) {
        uplink += Number(entry.uplink || 0);
        downlink += Number(entry.downlink || 0);
        matched++;
      }
    }
    if (!matched) return { ready: false, status: 'missing' };
    return {
      ready: true,
      status: 'ready',
      uplink,
      downlink,
      isGroupAggregate: true,
      matchedTags: matched,
    };
  }
  if (!ob.statsTag) return { ready: false, status: 'unavailable' };
  if (!ns.ready) return { ready: false, status: ns.status, uplink: 0, downlink: 0 };
  const entry = ns.stats?.[ob.statsTag];
  if (!entry) return { ready: false, status: 'missing' };
  return {
    ready: true,
    status: 'ready',
    uplink: Number(entry.uplink || 0),
    downlink: Number(entry.downlink || 0),
  };
}

function getRuleOutboundLabel(rule) {
  const r = resolveNodeTarget(rule.target, props.nodes, props.currentNode, [], props.nodeGroups, props.mainTarget);
  if (r.kind === 'main') {
    if (r.isVirtualMain) return `主 · ${r.label}`;
    return props.currentNode?.id ? `主 · ${r.label}` : '主节点待选';
  }
  if (r.kind === 'group') return r.label;
  return r.label;
}

function setKRuleRef(id, el) {
  if (el) kRuleEls.set(id, el);
  else kRuleEls.delete(id);
}
function setKTargetRef(key, el) {
  if (el) kTargetEls.set(key, el);
  else kTargetEls.delete(key);
}
function setXRuleRef(id, el) {
  if (el) xRuleEls.set(id, el);
  else xRuleEls.delete(id);
}
function setXOutRef(key, el) {
  if (el) xOutEls.set(key, el);
  else xOutEls.delete(key);
}

function isUdpWarning(rule) {
  const udpOn = !hasKernel.value || props.gate?.udp !== false;
  return !udpOn && (rule.network === 'udp' || (rule.match_type === 'protocol' && rule.protocol?.includes('bittorrent')));
}

function isQuicConflictWarning(rule) {
  return Boolean(quicEnabled.value && rule.match_type === 'protocol' && rule.protocol?.includes('quic'));
}

function isOnDemandProtoWarning(rule) {
  return hasKernel.value && isOnDemand.value && isOnDemandProtocolUnsupported(rule);
}

// --- Focus & Cascade Highlighting Helpers (only animate active highlighted path!) ---
const activeXrayRuleFocus = computed(() => props.highlightedRuleId || hoverXrayRuleId.value || focusedRuleId.value);
const anyKernelFocus = computed(() => showKernelZone.value && Boolean(hoverKernelRuleId.value || hoverKernelTargetKey.value || hoverQuicFilter.value));
const anyXrayFocus = computed(() => hasXray.value && Boolean(activeXrayRuleFocus.value || hoverXrayOutKey.value));

const focusedKernelIndex = computed(() => {
  if (!hoverKernelRuleId.value) return -1;
  return kernelRules.value.findIndex((r) => r.id === hoverKernelRuleId.value);
});

const focusedKernelMaxIndex = computed(() => {
  if (hoverKernelRuleId.value) return focusedKernelIndex.value;
  const targetFilter =
    hoverQuicFilter.value || hoverKernelTargetKey.value === 'kernel_block'
      ? 'proxy_core'
      : hoverKernelTargetKey.value;
  if (targetFilter) {
    let max = -1;
    kernelRules.value.forEach((r, i) => {
      if (r.targetKey === targetFilter) max = i;
    });
    return max;
  }
  return -1;
});

function isKernelRuleHit(rule) {
  if (hoverKernelRuleId.value) return hoverKernelRuleId.value === rule.id;
  if (hoverQuicFilter.value || hoverKernelTargetKey.value === 'kernel_block') {
    return rule.targetKey === 'proxy_core';
  }
  if (hoverKernelTargetKey.value) return rule.targetKey === hoverKernelTargetKey.value;
  return false;
}
function isKernelRuleOnPath(idx) {
  return anyKernelFocus.value && focusedKernelMaxIndex.value >= 0 && idx < focusedKernelMaxIndex.value;
}
function isKernelRuleDimmed(rule, idx) {
  if (!anyKernelFocus.value) return false;
  return !isKernelRuleHit(rule) && !isKernelRuleOnPath(idx);
}
function isKernelTargetHighlighted(key) {
  if (hoverQuicFilter.value) return key === 'proxy_core' || key === 'kernel_block';
  if (hoverKernelTargetKey.value) return hoverKernelTargetKey.value === key;
  if (hoverKernelRuleId.value) {
    const r = kernelRules.value.find((x) => x.id === hoverKernelRuleId.value);
    if (!r) return false;
    if (r.targetKey === 'proxy_core' && quicEnabled.value) return key === 'proxy_core' || key === 'kernel_block';
    return r.targetKey === key;
  }
  if (anyXrayFocus.value && key === 'proxy_core') return true;
  return false;
}
function isKernelTargetDimmed(key) {
  if (!anyKernelFocus.value) return false;
  return !isKernelTargetHighlighted(key);
}

const isQuicFilterHighlighted = computed(() => {
  if (hoverQuicFilter.value || anyXrayFocus.value) return true;
  if (hoverKernelTargetKey.value === 'proxy_core' || hoverKernelTargetKey.value === 'kernel_block') return true;
  if (hoverKernelRuleId.value) {
    const r = kernelRules.value.find((x) => x.id === hoverKernelRuleId.value);
    return r?.targetKey === 'proxy_core';
  }
  return false;
});
const isQuicFilterDimmed = computed(() => anyKernelFocus.value && !isQuicFilterHighlighted.value);

const isQuicOutHighlighted = computed(() => {
  if (hoverQuicFilter.value || anyXrayFocus.value || hoverKernelTargetKey.value === 'proxy_core') return true;
  if (hoverKernelRuleId.value) {
    const r = kernelRules.value.find((x) => x.id === hoverKernelRuleId.value);
    return r?.targetKey === 'proxy_core';
  }
  return false;
});
const isQuicOutDimmed = computed(() => anyKernelFocus.value && !isQuicOutHighlighted.value);

const isQuicBlockHighlighted = computed(() => {
  if (hoverQuicFilter.value || hoverKernelTargetKey.value === 'kernel_block') return true;
  if (hoverKernelRuleId.value) {
    const r = kernelRules.value.find((x) => x.id === hoverKernelRuleId.value);
    return r?.targetKey === 'proxy_core';
  }
  return false;
});
const isQuicBlockDimmed = computed(() => anyKernelFocus.value && !isQuicBlockHighlighted.value);

function xrayRuleTargetKey(ruleId) {
  if (ruleId === '__sys_white__' || ruleId === '__ondemand_direct__') return 'direct';
  if (ruleId === '__sys_black__') return 'main';
  if (ruleId === '__default__') return outboundKey(props.defaultTarget);
  const r = props.rules.find((x) => x.id === ruleId);
  return r ? outboundKey(r.target) : '';
}

const activeXrayIds = computed(() => {
  const ids = [];
  if (hasCustomWhite.value) ids.push('__sys_white__');
  for (const r of props.rules) if (r.enabled !== false) ids.push(r.id);
  if (hasCustomBlack.value) ids.push('__sys_black__');
  if (isOnDemand.value) ids.push('__ondemand_direct__');
  else ids.push('__default__');
  return ids;
});

function isXrayRuleHit(ruleId, targetKey) {
  if (activeXrayRuleFocus.value) return activeXrayRuleFocus.value === ruleId;
  if (hoverXrayOutKey.value) return hoverXrayOutKey.value === targetKey;
  return false;
}

const focusedXrayActiveMaxPos = computed(() => {
  if (!anyXrayFocus.value) return -1;
  let max = -1;
  activeXrayIds.value.forEach((id, pos) => {
    const key = xrayRuleTargetKey(id);
    if (isXrayRuleHit(id, key)) max = pos;
  });
  return max;
});

function isXrayRuleOnPath(ruleId) {
  if (!anyXrayFocus.value || focusedXrayActiveMaxPos.value < 0) return false;
  const pos = activeXrayIds.value.indexOf(ruleId);
  return pos >= 0 && pos < focusedXrayActiveMaxPos.value;
}
function isXrayRuleDimmed(ruleId, targetKey) {
  if (!anyXrayFocus.value) return false;
  return !isXrayRuleHit(ruleId, targetKey) && !isXrayRuleOnPath(ruleId);
}
function isXrayOutHighlighted(key) {
  if (activeXrayRuleFocus.value) {
    return xrayRuleTargetKey(activeXrayRuleFocus.value) === key;
  }
  if (hoverXrayOutKey.value) return hoverXrayOutKey.value === key;
  return false;
}
function isXrayOutDimmed(key) {
  return anyXrayFocus.value && !isXrayOutHighlighted(key);
}

const isBridgeHighlighted = computed(() => {
  if (anyXrayFocus.value || hoverQuicFilter.value || hoverKernelTargetKey.value === 'proxy_core') return true;
  if (hoverKernelRuleId.value) {
    const r = kernelRules.value.find((x) => x.id === hoverKernelRuleId.value);
    return r?.targetKey === 'proxy_core';
  }
  return false;
});

const bridgeHighlightStroke = computed(() => {
  if (hoverXrayOutKey.value) return xrayOutboundByKey.value.get(hoverXrayOutKey.value)?.color?.stroke || '#38bdf8';
  if (activeXrayRuleFocus.value) {
    const key = xrayRuleTargetKey(activeXrayRuleFocus.value);
    return xrayOutboundByKey.value.get(key)?.color?.stroke || '#38bdf8';
  }
  return '#38bdf8';
});

// --- Geometry Computation (strictly separated from trafficStats polling!) ---
function buildCascadeSegments(busEl, orderedIds, elMap, startYOverride = 0) {
  if (!busEl) return { size: { w: 44, h: 120 }, entry: null, hops: [] };
  const bRect = busEl.getBoundingClientRect();
  if (bRect.width <= 0 || bRect.height <= 0) {
    return { size: { w: 44, h: 120 }, entry: null, hops: [] };
  }
  const size = { w: Math.max(22, Number(bRect.width.toFixed(2))), h: Math.max(40, Number(bRect.height.toFixed(2))) };
  const laneX = Math.max(8, Math.min(16, bRect.width * 0.32));
  const xEdge = bRect.width + 0.5;

  const rects = [];
  for (const id of orderedIds) {
    const el = elMap.get(id);
    if (!el) continue;
    const r = el.getBoundingClientRect();
    const top = r.top - bRect.top;
    const h = r.height;
    rects.push({ id, yIn: top + h * 0.34, yOut: top + h * 0.68 });
  }
  if (!rects.length) return { size, entry: null, hops: [] };

  const first = rects[0];
  const startY = startYOverride;
  const rEntry = Math.min(8, Math.max(3, (xEdge - laneX) * 0.35, Math.abs(first.yIn - startY) * 0.35));
  const effREntry = Math.min(rEntry, Math.max(2, first.yIn - startY - 1));
  const entryPath =
    first.yIn > startY + 4
      ? `M ${laneX.toFixed(1)} ${startY.toFixed(1)} L ${laneX.toFixed(1)} ${(first.yIn - effREntry).toFixed(1)} Q ${laneX.toFixed(1)} ${first.yIn.toFixed(1)}, ${(laneX + effREntry).toFixed(1)} ${first.yIn.toFixed(1)} L ${xEdge.toFixed(1)} ${first.yIn.toFixed(1)}`
      : `M ${laneX.toFixed(1)} ${first.yIn.toFixed(1)} L ${xEdge.toFixed(1)} ${first.yIn.toFixed(1)}`;

  const entry = { toId: first.id, toIdx: 0, startX: laneX, startY, inX: xEdge, inY: first.yIn, d: entryPath };
  const hops = [];
  for (let i = 0; i < rects.length - 1; i++) {
    const cur = rects[i];
    const nxt = rects[i + 1];
    const dy = Math.max(4, nxt.yIn - cur.yOut);
    const r = Math.min(7.5, Math.max(2.5, dy / 2.4), Math.max(2.5, (xEdge - laneX) * 0.32));
    hops.push({
      id: `${cur.id}->${nxt.id}`,
      fromId: cur.id,
      toId: nxt.id,
      fromIdx: i,
      toIdx: i + 1,
      outX: xEdge,
      outY: cur.yOut,
      inX: xEdge,
      inY: nxt.yIn,
      d: [
        `M ${xEdge.toFixed(1)} ${cur.yOut.toFixed(1)}`,
        `L ${(laneX + r).toFixed(1)} ${cur.yOut.toFixed(1)}`,
        `Q ${laneX.toFixed(1)} ${cur.yOut.toFixed(1)}, ${laneX.toFixed(1)} ${(cur.yOut + r).toFixed(1)}`,
        `L ${laneX.toFixed(1)} ${(nxt.yIn - r).toFixed(1)}`,
        `Q ${laneX.toFixed(1)} ${nxt.yIn.toFixed(1)}, ${(laneX + r).toFixed(1)} ${nxt.yIn.toFixed(1)}`,
        `L ${xEdge.toFixed(1)} ${nxt.yIn.toFixed(1)}`,
      ].join(' '),
    });
  }
  return { size, entry, hops };
}

let rafId = 0;
function scheduleRedraw() {
  if (rafId) cancelAnimationFrame(rafId);
  rafId = requestAnimationFrame(() => {
    rafId = 0;
    computeAll();
  });
}

function computeAll() {
  if (!boardRef.value) return;

  // 1. Kernel Zone
  if (showKernelZone.value && kSvgRef.value && kBusRef.value) {
    const sRect = kSvgRef.value.getBoundingClientRect();
    if (sRect.width > 0 && sRect.height > 0) {
      kSvgSize.value = { w: Math.max(40, Number(sRect.width.toFixed(2))), h: Math.max(60, Number(sRect.height.toFixed(2))) };

      const coreEl = kTargetEls.get('proxy_core');
      const kBlkEl = kTargetEls.get('kernel_block');
      const useInlineQuic = Boolean(quicEnabled.value && coreEl && sRect.width >= 112);
      let qGeom = null;
      if (useInlineQuic) {
        const coreRect = coreEl.getBoundingClientRect();
        const boxH = Math.max(40, Math.round(coreRect.height));
        const cy = coreRect.top + coreRect.height / 2 - sRect.top;
        const topY = cy - boxH / 2;
        const boxW = Math.min(88, Math.max(70, Math.round(sRect.width * 0.36)));
        const rightGap = Math.max(22, Math.min(34, Math.round(sRect.width * 0.15)));
        const rightX = sRect.width - rightGap;
        const leftX = Math.max(24, rightX - boxW);
        const cx = (leftX + rightX) / 2;
        const x2 = sRect.width + 0.5;

        let blockPath = '';
        let blockCy = 0;
        if (kBlkEl) {
          const bRect = kBlkEl.getBoundingClientRect();
          if (bRect.height > 0) {
            blockCy = bRect.top + bRect.height / 2 - sRect.top;
            const startY = topY + 0.5;
            const dy = Math.max(12, startY - blockCy);
            const dx = Math.max(20, x2 - cx);
            blockPath = `M ${cx.toFixed(1)} ${startY.toFixed(1)} C ${cx.toFixed(1)} ${(blockCy + dy * 0.16).toFixed(1)}, ${(cx + dx * 0.24).toFixed(1)} ${blockCy.toFixed(1)}, ${x2.toFixed(1)} ${blockCy.toFixed(1)}`;
          }
        }
        qGeom = {
          cx,
          cy,
          boxW,
          boxH,
          leftX,
          rightX,
          topY,
          x2,
          outPath: `M ${(rightX - 0.5).toFixed(1)} ${cy.toFixed(1)} L ${x2.toFixed(1)} ${cy.toFixed(1)}`,
          blockPath,
          blockCy,
        };
      }
      kQuicGeom.value = qGeom;

      const nextKLines = [];
      for (const kr of kernelRules.value) {
        const rEl = kRuleEls.get(kr.id);
        const tEl = kTargetEls.get(kr.targetKey);
        if (!rEl || !tEl) continue;
        const rRect = rEl.getBoundingClientRect();
        const tRect = tEl.getBoundingClientRect();
        const y1 = rRect.top + rRect.height / 2 - sRect.top;
        const y2 = tRect.top + tRect.height / 2 - sRect.top;
        const x1 = -0.5;
        const routeViaQuic = Boolean(qGeom && kr.targetKey === 'proxy_core');
        const x2 = routeViaQuic ? qGeom.leftX + 0.5 : sRect.width + 0.5;
        const endY = routeViaQuic ? qGeom.cy : y2;
        const dx = Math.max(16, x2 - x1);
        const cx1 = x1 + dx * 0.48;
        const cx2 = x2 - dx * 0.48;
        const tMeta = kernelTargetMap.value.get(kr.targetKey);
        nextKLines.push({
          id: `${kr.id}->${kr.targetKey}`,
          ruleId: kr.id,
          targetKey: kr.targetKey,
          kind: tMeta?.kind || 'kdirect',
          viaQuic: routeViaQuic,
          d: `M ${x1.toFixed(1)} ${y1.toFixed(1)} C ${cx1.toFixed(1)} ${y1.toFixed(1)}, ${cx2.toFixed(1)} ${endY.toFixed(1)}, ${x2.toFixed(1)} ${endY.toFixed(1)}`,
          stroke: tMeta?.stroke || '#34d399',
        });
      }
      kLines.value = nextKLines;
    }

    const bRect = kBusRef.value.getBoundingClientRect();
    let kStartY = 0;
    if (!narrow.value && props.gateEl && typeof props.gateEl.getBoundingClientRect === 'function') {
      const gRect = props.gateEl.getBoundingClientRect();
      const laneX = Math.max(8, Math.min(16, bRect.width * 0.32));
      const laneAbsX = bRect.left + laneX;
      if (
        gRect.height > 0 &&
        bRect.top - gRect.bottom >= 0 &&
        bRect.top - gRect.bottom <= 360 &&
        laneAbsX >= gRect.left &&
        laneAbsX <= gRect.right
      ) {
        kStartY = gRect.bottom - bRect.top;
      }
    }
    const kc = buildCascadeSegments(kBusRef.value, kernelRules.value.map((r) => r.id), kRuleEls, kStartY);
    kBusSize.value = kc.size;
    kCascade.value = { entry: kc.entry, hops: kc.hops };
    gateEntryGeom.value = null;
  } else {
    kLines.value = [];
    kQuicGeom.value = null;
    kCascade.value = { entry: null, hops: [] };
    if (hasKernel.value && !narrow.value && kZoneRef.value && props.gateEl && typeof props.gateEl.getBoundingClientRect === 'function') {
      const kzRect = kZoneRef.value.getBoundingClientRect();
      const gRect = props.gateEl.getBoundingClientRect();
      const xbRect = xBusRef.value?.getBoundingClientRect();
      const laneX = xbRect && xbRect.width > 0 ? Math.max(8, Math.min(16, xbRect.width * 0.32)) : 14;
      const x = xbRect && xbRect.width > 0 ? Math.max(8, xbRect.left - kzRect.left + laneX) : 24;
      const laneAbsX = kzRect.left + x;
      if (
        kzRect.width > 0 &&
        gRect.height > 0 &&
        kzRect.top - gRect.bottom >= 0 &&
        kzRect.top - gRect.bottom <= 360 &&
        laneAbsX >= gRect.left &&
        laneAbsX <= gRect.right
      ) {
        const startY = Number((gRect.bottom - kzRect.top).toFixed(1));
        gateEntryGeom.value = {
          w: Math.max(40, Number(kzRect.width.toFixed(2))),
          x: Number(x.toFixed(1)),
          startY,
          d: `M ${x.toFixed(1)} ${startY.toFixed(1)} L ${x.toFixed(1)} 0.5`,
        };
      } else {
        gateEntryGeom.value = null;
      }
    } else {
      gateEntryGeom.value = null;
    }
  }

  // 2. Inter-Zone Bridge
  if (hasKernel.value && hasXray.value && bridgeRef.value) {
    const brRect = bridgeRef.value.getBoundingClientRect();
    const xbRect = xBusRef.value?.getBoundingClientRect();
    if (brRect.width > 0 && brRect.height > 0) {
      const w = Math.max(120, Number(brRect.width.toFixed(2)));
      const h = Math.max(8, Number(brRect.height.toFixed(2)));
      bridgeSize.value = { w, h };

      const laneX = xbRect && xbRect.width > 0 ? Math.max(8, Math.min(16, xbRect.width * 0.32)) : 14;
      const endX = xbRect && xbRect.width > 0 ? Math.max(8, xbRect.left - brRect.left + laneX) : 22;
      const midY = h / 2;

      if (showKernelZone.value && kTargetEls.get('proxy_core')) {
        const coreRect = kTargetEls.get('proxy_core').getBoundingClientRect();
        const startX = Math.min(w - 16, Math.max(endX + 40, coreRect.left + coreRect.width / 2 - brRect.left));
        const startY = Math.min(0, coreRect.bottom - 0.5 - brRect.top);
        const r = Math.min(11, Math.max(4, midY - 3));
        const path = [
          `M ${startX.toFixed(1)} ${startY.toFixed(1)}`,
          `L ${startX.toFixed(1)} ${(midY - r).toFixed(1)}`,
          `Q ${startX.toFixed(1)} ${midY.toFixed(1)}, ${(startX - r).toFixed(1)} ${midY.toFixed(1)}`,
          `L ${(endX + r).toFixed(1)} ${midY.toFixed(1)}`,
          `Q ${endX.toFixed(1)} ${midY.toFixed(1)}, ${endX.toFixed(1)} ${(midY + r).toFixed(1)}`,
          `L ${endX.toFixed(1)} ${h.toFixed(1)}`,
        ].join(' ');
        bridgeGeom.value = { path, startX, endX, midY };
      } else {
        bridgeGeom.value = { path: `M ${endX.toFixed(1)} 0 L ${endX.toFixed(1)} ${h.toFixed(1)}`, startX: endX, endX, midY };
      }
    }
  }

  // 3. Lower Xray Zone
  if (hasXray.value && compactViewMode.value === 'flow' && xSvgRef.value && xBusRef.value) {
    const sRect = xSvgRef.value.getBoundingClientRect();
    if (sRect.width > 0 && sRect.height > 0) {
      xSvgSize.value = { w: Math.max(40, Number(sRect.width.toFixed(2))), h: Math.max(60, Number(sRect.height.toFixed(2))) };
      const entries = [];
      if (hasCustomWhite.value) {
        entries.push({ ruleId: '__sys_white__', target: { kind: 'direct' }, enabled: true, isSystem: true });
      }
      for (const r of props.rules) {
        entries.push({
          ruleId: r.id,
          target: r.target,
          enabled: r.enabled !== false,
          isDefault: false,
        });
      }
      if (hasCustomBlack.value) {
        entries.push({ ruleId: '__sys_black__', target: { kind: 'main' }, enabled: true, isSystem: true });
      }
      if (isOnDemand.value) {
        entries.push({ ruleId: '__ondemand_direct__', target: { kind: 'direct' }, enabled: true, isDefault: true });
      } else {
        entries.push({ ruleId: '__default__', target: props.defaultTarget, enabled: true, isDefault: true });
      }
      const nextXLines = [];
      for (const item of entries) {
        const rEl = xRuleEls.get(item.ruleId);
        const key = outboundKey(item.target);
        const oEl = xOutEls.get(key);
        if (!rEl || !oEl) continue;
        const rRect = rEl.getBoundingClientRect();
        const oRect = oEl.getBoundingClientRect();
        const y1 = rRect.top + rRect.height / 2 - sRect.top;
        const y2 = oRect.top + oRect.height / 2 - sRect.top;
        const x1 = -0.5;
        const x2 = sRect.width + 0.5;
        const dx = Math.max(20, x2 - x1);
        const cx1 = x1 + dx * 0.46;
        const cx2 = x2 - dx * 0.46;
        const ob = xrayOutboundByKey.value.get(key);
        nextXLines.push({
          id: `${item.ruleId}->${key}`,
          ruleId: item.ruleId,
          targetKey: key,
          kind: ob?.kind || 'node',
          enabled: item.enabled,
          d: `M ${x1.toFixed(1)} ${y1.toFixed(1)} C ${cx1.toFixed(1)} ${y1.toFixed(1)}, ${cx2.toFixed(1)} ${y2.toFixed(1)}, ${x2.toFixed(1)} ${y2.toFixed(1)}`,
          stroke: ob?.color?.stroke || '#38bdf8',
        });
      }
      xLines.value = nextXLines;
    }

    let xStartY = 0;
    if (hasKernel.value && hasXray.value && bridgeRef.value) {
      const brRect = bridgeRef.value.getBoundingClientRect();
      const xbRect = xBusRef.value.getBoundingClientRect();
      xStartY = Math.min(0, brRect.bottom - xbRect.top);
    }
    const xc = buildCascadeSegments(xBusRef.value, activeXrayIds.value, xRuleEls, xStartY);
    xBusSize.value = xc.size;
    xCascade.value = { entry: xc.entry, hops: xc.hops };
  }
}

function moveRule(change) {
  emit('move-rule', change);
}

function moveOutbound({ from, to }) {
  const keys = xrayOutbounds.value.map(ob => ob.orderKey || ob.key);
  const [key] = keys.splice(from, 1);
  keys.splice(to, 0, key);
  emit('move-outbound', keys);
}

let ro = null;
function syncWidth() {
  const host = boardRef.value?.closest('.fss-adv-shunt') || boardRef.value;
  if (host?.clientWidth) narrow.value = host.clientWidth < 520;
  scheduleRedraw();
}

onMounted(() => {
  syncWidth();
  if (typeof ResizeObserver !== 'undefined' && boardRef.value) {
    ro = new ResizeObserver(syncWidth);
    ro.observe(boardRef.value);
    if (boardRef.value.parentElement) ro.observe(boardRef.value.parentElement);
    const host = boardRef.value.closest('.fss-adv-shunt');
    if (host) ro.observe(host);
  }
  window.addEventListener('resize', syncWidth);
});

onBeforeUnmount(() => {
  if (rafId) cancelAnimationFrame(rafId);
  if (ro) ro.disconnect();
  window.removeEventListener('resize', syncWidth);
});

// A mode switch can remove the hovered DOM node without a mouseleave event.
watch([effectiveMode, hasKernel, hasXray, quicEnabled, showKernelZone], () => {
  hoverKernelRuleId.value = '';
  hoverKernelTargetKey.value = '';
  hoverQuicFilter.value = false;
  hoverXrayRuleId.value = '';
  hoverXrayOutKey.value = '';
  focusedRuleId.value = '';
  showBlackHint.value = false;
});

// Watch geometry inputs only. Traffic counters must not trigger layout.
watch(
  [
    () => props.rules,
    () => props.defaultTarget,
    () => props.outboundOrder,
    () => xrayOutbounds.value.map(ob => ob.key).join(','),
    effectiveMode,
    hasKernel,
    hasXray,
    normIngress,
    proxyDestination,
    () => props.inboundTag,
    () => props.ipStackLabel,
    () => props.gate,
    () => props.gateEl,
    showKernelZone,
    showBlackHint,
    compactViewMode,
    hasCustomWhite,
    hasCustomBlack,
  ],
  () => nextTick(scheduleRedraw),
  { deep: true }
);
</script>

<template>
  <div ref="boardRef" class="fss-flow-wrap">
    <!-- ================================================================ -->
    <!-- 01 UPPER ZONE: KERNEL SCREENING (iptables · Real Order)          -->
    <!-- ================================================================ -->
    <div v-if="hasKernel" ref="kZoneRef" class="fss-zone fss-zone--kernel" :class="{ 'is-collapsed': !showKernelZone }">
      <svg
        v-if="!showKernelZone && gateEntryGeom"
        class="fss-gate-entry-svg"
        :style="{ width: `${gateEntryGeom.w}px` }"
        :viewBox="`0 0 ${gateEntryGeom.w} 1`"
        preserveAspectRatio="none"
        aria-hidden="true"
      >
        <circle :cx="gateEntryGeom.x" :cy="gateEntryGeom.startY" r="2.6" fill="var(--fss-kernel-accent)" />
        <path
          :d="gateEntryGeom.d"
          fill="none"
          stroke="var(--fss-kernel-accent)"
          :stroke-width="isBridgeHighlighted ? 2.1 : 1.55"
          :stroke-opacity="isBridgeHighlighted ? 0.96 : 0.8"
          stroke-linecap="round"
          class="fss-cascade-path"
        />
        <circle :cx="gateEntryGeom.x" :cy="0.5" r="2.8" fill="var(--fss-kernel-accent)" />
      </svg>
      <div class="fss-zone-head">
        <div class="fss-zone-title">
          <span class="fss-zone-dot is-kernel" />
          <span v-if="hasXray" class="fss-zone-step fss-mono">01</span>
          <span>内核分流{{ hasXray ? '' : ' · ' + MODE_LABELS[effectiveMode] }}</span>
          <HintLabel text="" hint-key="shunt_kernel_flow" title="查看内核分流性能原理与匹配顺序" />
          <span v-if="!hasXray" class="fss-bridge-stack fss-mono">{{ ipStackLabel }}</span>
        </div>
        <button
          v-if="hasXray"
          type="button"
          class="fss-zone-toggle"
          :aria-expanded="showKernelZone"
          @click="showKernelZone = !showKernelZone"
        >
          {{ showKernelZone ? '收起内核区 ▴' : '展开内核区 ▾' }}
        </button>
      </div>

      <div v-if="showKernelZone" class="fss-flow-grid">
        <!-- Track 0: Kernel Cascade -->
        <div ref="kBusRef" class="fss-bus-col" aria-hidden="true">
          <svg class="fss-bus-svg" :viewBox="`0 0 ${kBusSize.w} ${kBusSize.h}`" preserveAspectRatio="none">
            <g v-if="kCascade.entry">
              <circle :cx="kCascade.entry.startX" :cy="kCascade.entry.startY" r="2.6" fill="var(--fss-kernel-accent)" />
              <path
                :d="kCascade.entry.d"
                fill="none"
                stroke="var(--fss-kernel-accent)"
                :stroke-width="anyKernelFocus && focusedKernelMaxIndex >= 0 ? 2.1 : 1.5"
                :stroke-opacity="anyKernelFocus && focusedKernelMaxIndex < 0 ? 0.2 : 0.78"
                stroke-linecap="round"
                class="fss-cascade-path"
              />
              <circle
                :cx="kCascade.entry.inX"
                :cy="kCascade.entry.inY"
                r="2.8"
                fill="var(--fss-kernel-accent)"
                :fill-opacity="anyKernelFocus && focusedKernelMaxIndex < 0 ? 0.2 : 0.94"
              />
            </g>

            <g v-for="h in kCascade.hops" :key="h.id">
              <path
                :d="h.d"
                fill="none"
                :stroke="anyKernelFocus && h.toIdx <= focusedKernelMaxIndex ? 'var(--fss-kernel-accent)' : 'rgba(245, 158, 11, 0.65)'"
                :stroke-width="anyKernelFocus && h.toIdx <= focusedKernelMaxIndex ? 2.1 : 1.4"
                :stroke-opacity="anyKernelFocus ? (h.toIdx <= focusedKernelMaxIndex ? 0.96 : 0.14) : 0.68"
                stroke-linecap="round"
                class="fss-cascade-path"
              />
              <circle
                :cx="h.outX"
                :cy="h.outY"
                r="2.4"
                fill="var(--fss-surface-2)"
                :stroke="anyKernelFocus && h.toIdx <= focusedKernelMaxIndex ? 'var(--fss-kernel-accent)' : '#94a3b8'"
                stroke-width="1.4"
                :stroke-opacity="anyKernelFocus ? (h.toIdx <= focusedKernelMaxIndex ? 0.96 : 0.18) : 0.82"
              />
              <circle
                :cx="h.inX"
                :cy="h.inY"
                r="2.8"
                :fill="anyKernelFocus && h.toIdx <= focusedKernelMaxIndex ? 'var(--fss-kernel-accent)' : 'rgba(245, 158, 11, 0.88)'"
                :fill-opacity="anyKernelFocus ? (h.toIdx <= focusedKernelMaxIndex ? 0.98 : 0.18) : 0.88"
              />
            </g>
          </svg>
        </div>

        <!-- Track 1: Left Kernel Rules -->
        <div class="fss-flow-col fss-flow-col--kernel">
          <div class="fss-col-head">
            <span>iptables 匹配规则</span>
          </div>

          <div
            v-for="(kr, idx) in kernelRules"
            :key="kr.id"
            :ref="(el) => setKRuleRef(kr.id, el)"
            class="fss-rule-card fss-rule-card--kernel"
            :class="{
              'is-gate-rule': kr.isGateRule,
              'is-rest-rule': kr.isRest,
              'is-clickable': Boolean(kr.wblistKind),
              'is-highlighted': isKernelRuleHit(kr),
              'is-on-path': isKernelRuleOnPath(idx),
              'is-dimmed': isKernelRuleDimmed(kr, idx),
            }"
            @mouseenter="hoverKernelRuleId = kr.id"
            @mouseleave="hoverKernelRuleId = ''"
            @click="kr.wblistKind && emit('inspect-wblist', kr.wblistKind)"
          >
            <div class="fss-rule-main">
              <div class="fss-rule-top">
                <span class="fss-rule-idx fss-rule-idx--kern">{{ idx + 1 }}</span>
                <span class="fss-rule-name fss-rule-name--sys" :title="kr.name">{{ kr.name }}</span>
                <button
                  v-if="kr.hasBlackHint"
                  type="button"
                  class="fss-hint-q"
                  :class="{ 'is-active': showBlackHint }"
                  :title="blackHint"
                  @click.stop="showBlackHint = !showBlackHint"
                >?</button>
              </div>
              <div v-if="kr.hasBlackHint && showBlackHint" class="fss-black-hint-box">
                {{ blackHint }}
              </div>
            </div>
            <div v-if="!(kr.hasBlackHint && showBlackHint)" class="fss-rule-hover-tip" role="tooltip">
              <span class="fss-hover-tip-chip fss-mono">{{ kr.chip }}</span>
              <span>{{ kr.tip }}</span>
            </div>
            <span
              class="fss-anchor fss-anchor--right"
              :style="{ background: kernelTargetMap.get(kr.targetKey)?.stroke || '#34d399' }"
            />
          </div>
        </div>

        <!-- Track 2: Kernel Curves + Inline QUIC Filter -->
        <div ref="kSvgRef" class="fss-flow-svg-col">
          <svg class="fss-flow-svg" :viewBox="`0 0 ${kSvgSize.w} ${kSvgSize.h}`" preserveAspectRatio="none">
            <g v-for="ln in kLines" :key="ln.id">
              <path
                v-if="isKernelRuleHit({ id: ln.ruleId, targetKey: ln.targetKey })"
                :d="ln.d"
                fill="none"
                :stroke="ln.stroke"
                stroke-width="5.2"
                stroke-opacity="0.22"
                stroke-linecap="round"
              />
              <path
                :d="ln.d"
                fill="none"
                :stroke="ln.stroke"
                :stroke-width="isKernelRuleHit({ id: ln.ruleId, targetKey: ln.targetKey }) ? 2.3 : 1.65"
                :stroke-opacity="anyKernelFocus ? (isKernelRuleHit({ id: ln.ruleId, targetKey: ln.targetKey }) ? 0.98 : 0.14) : 0.7"
                stroke-linecap="round"
                class="fss-flow-path"
                :class="{
                  'is-direct': ln.kind === 'kdirect',
                }"
              />
            </g>

            <g v-if="quicEnabled && kQuicGeom">
              <path
                v-if="isQuicOutHighlighted"
                :d="kQuicGeom.outPath"
                fill="none"
                stroke="#38bdf8"
                stroke-width="5.2"
                stroke-opacity="0.22"
                stroke-linecap="round"
              />
              <path
                :d="kQuicGeom.outPath"
                fill="none"
                stroke="#38bdf8"
                :stroke-width="isQuicOutHighlighted ? 2.3 : 1.75"
                :stroke-opacity="isQuicOutDimmed ? 0.16 : 0.88"
                stroke-linecap="round"
                class="fss-flow-path"
              />

              <template v-if="kQuicGeom.blockPath">
                <path
                  v-if="isQuicBlockHighlighted"
                  :d="kQuicGeom.blockPath"
                  fill="none"
                  stroke="#fb7185"
                  stroke-width="5.2"
                  stroke-opacity="0.24"
                  stroke-linecap="round"
                />
                <path
                  :d="kQuicGeom.blockPath"
                  fill="none"
                  stroke="#fb7185"
                  :stroke-width="isQuicBlockHighlighted ? 2.3 : 1.7"
                  :stroke-opacity="isQuicBlockDimmed ? 0.16 : 0.84"
                  stroke-linecap="round"
                  class="fss-flow-path is-block"
                />
              </template>
            </g>
          </svg>

          <!-- Equal-height Solid QUIC Filter Node -->
          <div
            v-if="quicEnabled && kQuicGeom"
            class="fss-quic-node"
            :class="{
              'is-highlighted': isQuicFilterHighlighted,
              'is-dimmed': isQuicFilterDimmed,
            }"
            :style="{
              left: `${kQuicGeom.leftX}px`,
              top: `${kQuicGeom.cy}px`,
              width: `${kQuicGeom.boxW}px`,
              height: `${kQuicGeom.boxH}px`,
            }"
            @mouseenter="hoverQuicFilter = true"
            @mouseleave="hoverQuicFilter = false"
          >
            <span class="fss-quic-anchor fss-quic-anchor--l" />
            <span v-if="kQuicGeom.blockPath" class="fss-quic-anchor fss-quic-anchor--t" />
            <div class="fss-quic-node-top">
              <span>QUIC过滤</span>
            </div>
            <span class="fss-quic-anchor fss-quic-anchor--r" />
            <div class="fss-quic-tip" role="tooltip">
              <strong>UDP 443 (QUIC) 过滤</strong> 先在 mangle 表绕过 TPROXY，再由 filter 表拒绝待代理目标的 UDP 443 流量。应用可能回退到 TCP，直连目标不受影响。
            </div>
          </div>
        </div>

        <!-- Track 3: Fixed Kernel Destinations -->
        <div class="fss-flow-col fss-flow-col--outbounds">
          <div class="fss-col-head">
            <span>内核行为</span>
          </div>

          <div class="fss-out-list fss-out-list--kernel">
            <div
              v-for="kt in kernelTargets"
              :key="kt.key"
              :ref="(el) => setKTargetRef(kt.key, el)"
              class="fss-out-card fss-out-card--fixed"
              :class="{
                'is-kblock': kt.kind === 'kblock',
                'is-xray-in': hasXray && kt.kind === 'proxy_core',
                'is-highlighted': isKernelTargetHighlighted(kt.key),
                'is-dimmed': isKernelTargetDimmed(kt.key),
              }"
              :style="{ '--ob-stroke': kt.stroke, '--ob-soft': kt.soft, '--ob-border': kt.border }"
              @mouseenter="hoverKernelTargetKey = kt.key"
              @mouseleave="hoverKernelTargetKey = ''"
            >
              <span class="fss-anchor fss-anchor--left" :style="{ background: kt.stroke }" />
              <div class="fss-out-head">
                <span class="fss-out-dot" :style="{ background: kt.stroke }" />
                <span class="fss-out-name" :title="kt.label">{{ kt.label }}</span>
                <span v-if="kt.tag" class="fss-ktag fss-mono" :title="kt.tag">{{ kt.tag }}</span>
                <span class="fss-pin-lock" title="固定行为卡片，不可移动">
                  <svg viewBox="0 0 14 14" width="10" height="10" fill="none" stroke="currentColor" stroke-width="1.35" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
                    <rect x="2.5" y="6.2" width="9" height="6" rx="1.4" />
                    <path d="M4.5 6.2V4.5a2.5 2.5 0 0 1 5 0v1.7" />
                  </svg>
                </span>
              </div>
              <div v-if="kt.sub" class="fss-out-sub" :title="kt.sub">{{ kt.sub }}</div>
              <div class="fss-out-desc" :title="kt.desc">{{ kt.desc }}</div>
              <div
                v-if="kt.kind === 'proxy_core' && quicEnabled && !kQuicGeom"
                class="fss-quic-shield-mini"
              >QUIC过滤</div>
              <span
                v-if="hasXray && kt.kind === 'proxy_core'"
                class="fss-anchor-bottom"
                :style="{ background: kt.stroke }"
              />
            </div>
          </div>
        </div>
      </div>
    </div>

    <!-- ================================================================ -->
    <!-- INTER-ZONE BRIDGE                                                -->
    <!-- ================================================================ -->
    <div v-if="hasKernel && hasXray" ref="bridgeRef" class="fss-zone-bridge" :class="{ 'is-compact': !showKernelZone }">
      <svg
        class="fss-bridge-svg"
        :viewBox="`0 0 ${bridgeSize.w} ${bridgeSize.h}`"
        preserveAspectRatio="none"
        aria-hidden="true"
      >
        <path
          v-if="bridgeGeom.path && isBridgeHighlighted"
          :d="bridgeGeom.path"
          fill="none"
          :stroke="bridgeHighlightStroke"
          stroke-width="5.5"
          stroke-opacity="0.22"
          stroke-linecap="round"
        />
        <path
          v-if="bridgeGeom.path"
          :d="bridgeGeom.path"
          fill="none"
          :stroke="isBridgeHighlighted ? bridgeHighlightStroke : '#38bdf8'"
          :stroke-width="isBridgeHighlighted ? 2.3 : 1.75"
          :stroke-opacity="isBridgeHighlighted ? 0.98 : 0.78"
          stroke-linecap="round"
          class="fss-flow-path"
        />
        <circle
          v-if="!showKernelZone && bridgeGeom.path"
          :cx="bridgeGeom.startX"
          :cy="-0.5"
          r="2.6"
          fill="var(--fss-surface-2)"
          stroke="var(--fss-kernel-accent)"
          stroke-width="1.5"
        />
      </svg>
      <div v-if="showKernelZone" class="fss-bridge-pill" :class="{ 'is-active': isBridgeHighlighted }">
        <span>⚡ 导入 Xray 核心 · 域名 / 协议嗅探</span>
        <span class="fss-bridge-stack fss-mono">{{ ipStackLabel }}</span>
      </div>
    </div>

    <!-- ================================================================ -->
    <!-- 02 LOWER ZONE: XRAY OUTBOUND SELECTION                           -->
    <!-- ================================================================ -->
    <div v-if="hasXray" class="fss-zone fss-zone--xray">
      <div class="fss-zone-head">
        <div class="fss-zone-title">
          <span class="fss-zone-dot is-xray" />
          <span v-if="hasKernel" class="fss-zone-step fss-mono">02</span>
          <span>Xray 分流</span>
          <HintLabel text="" hint-key="shunt_xray_flow" title="查看 Xray 分流原理与分流图解读" />
        </div>
        <div class="fss-zone-actions">
          <div class="fss-view-switch" role="group" aria-label="视图模式">
            <button
              type="button"
              class="fss-vsw-btn"
              :class="{ 'is-active': compactViewMode === 'flow' }"
              @click="compactViewMode = 'flow'"
            >流向</button>
            <button
              type="button"
              class="fss-vsw-btn"
              :class="{ 'is-active': compactViewMode === 'list' }"
              @click="compactViewMode = 'list'"
            >列表</button>
          </div>
          <button type="button" class="fss-btn fss-btn--primary fss-btn--xs" @click="emit('add-rule')">
            + 添加规则
          </button>
        </div>
      </div>

      <!-- Compact List View (for phones / touch-first editing) -->
      <div v-if="compactViewMode === 'list'" class="fss-list-mode">
        <div
          v-if="hasCustomWhite"
          class="fss-list-row fss-list-row--sys is-clickable"
          role="button"
          tabindex="0"
          title="点击查看当前生效的全局白名单列表"
          @click="emit('inspect-wblist', 'white')"
          @keydown.enter.prevent="emit('inspect-wblist', 'white')"
          @keydown.space.prevent="emit('inspect-wblist', 'white')"
        >
          <div class="fss-list-main">
            <div class="fss-list-top">
              <span class="fss-rule-idx fss-rule-idx--white">白</span>
              <span class="fss-list-name">全局白名单</span>
              <span class="fss-list-arrow">→</span>
              <span class="fss-list-target">Xray直连</span>
            </div>
          </div>
        </div>

        <div
          v-for="(rule, idx) in rules"
          :key="rule.id"
          :data-rule-id="rule.id"
          class="fss-list-row"
          v-reorder="{ group: 'rule', index: idx, disabled: rules.length < 2, move: moveRule }"
          :class="{
            'is-paused': rule.enabled === false,
            'is-highlighted': activeXrayRuleFocus === rule.id,
          }"
        >
          <span v-if="rules.length > 1" class="fss-drag-grip" data-fss-grip title="按住拖动调整规则顺序" aria-hidden="true">⋮⋮</span>
          <div class="fss-list-main" role="button" tabindex="0" aria-keyshortcuts="Alt+ArrowUp Alt+ArrowDown"
            @click="emit('edit-rule', rule)" @keydown.enter.prevent="emit('edit-rule', rule)" @keydown.space.prevent="emit('edit-rule', rule)">
            <div class="fss-list-top">
              <span class="fss-rule-idx">{{ idx + 1 }}</span>
              <span class="fss-list-name">{{ rule.name || '未命名规则' }}</span>
              <span class="fss-list-arrow">→</span>
              <span class="fss-list-target">{{ getRuleOutboundLabel(rule) }}</span>
            </div>
            <div class="fss-list-chips">
              <span v-if="rule.enabled === false" class="fss-chip fss-chip--paused">已暂停</span>
              <span v-for="(c, ci) in describeRuleCondition(rule, presets)" :key="ci" class="fss-chip">{{ c }}</span>
              <span v-if="isUdpWarning(rule)" class="fss-chip fss-chip--warn">UDP未进</span>
              <span v-if="isQuicConflictWarning(rule)" class="fss-chip fss-chip--warn">QUIC已被内核拦截</span>
              <span v-if="isOnDemandProtoWarning(rule)" class="fss-chip fss-chip--warn">按需不独立触发</span>
            </div>
          </div>
          <div class="fss-list-ops">
            <button type="button" class="fss-mini-btn" :disabled="idx === 0" title="上移" @click="emit('move-rule', { from: idx, to: idx - 1 })">↑</button>
            <button type="button" class="fss-mini-btn" :disabled="idx === rules.length - 1" title="下移" @click="emit('move-rule', { from: idx, to: idx + 1 })">↓</button>
            <button type="button" class="fss-mini-btn" :title="rule.enabled === false ? '恢复' : '暂停'" @click="emit('toggle-rule', rule.id)">{{ rule.enabled === false ? '▶' : '⏸' }}</button>
            <button type="button" class="fss-mini-btn" title="复制规则" @click="emit('duplicate-rule', rule)">⧉</button>
            <button type="button" class="fss-mini-btn fss-mini-btn--del" title="删除规则" @click="emit('delete-rule', rule.id)">✕</button>
          </div>
        </div>

        <div v-if="!rules.length && !hasCustomWhite && !hasCustomBlack" class="fss-rule-empty-od">
          {{ emptyRulesText }}
        </div>

        <div
          v-if="hasCustomBlack"
          class="fss-list-row fss-list-row--sys is-clickable"
          role="button"
          tabindex="0"
          title="点击查看当前生效的全局黑名单列表"
          @click="emit('inspect-wblist', 'black')"
          @keydown.enter.prevent="emit('inspect-wblist', 'black')"
          @keydown.space.prevent="emit('inspect-wblist', 'black')"
        >
          <div class="fss-list-main">
            <div class="fss-list-top">
              <span class="fss-rule-idx fss-rule-idx--black">黑</span>
              <span class="fss-list-name">全局黑名单</span>
              <span class="fss-list-arrow">→</span>
              <span class="fss-list-target">{{ mainNodeLabel }}</span>
            </div>
          </div>
        </div>

        <div v-if="!isOnDemand" data-rule-id="__default__" class="fss-list-row fss-list-row--def" role="button" tabindex="0"
          @keydown.enter.prevent="emit('edit-default')" @keydown.space.prevent="emit('edit-default')" @click="emit('edit-default')">
          <div class="fss-list-main">
            <div class="fss-list-top">
              <span class="fss-rule-idx fss-rule-idx--def">兜</span>
              <span class="fss-list-name">剩余流量兜底</span>
              <span class="fss-list-arrow">→</span>
              <span class="fss-list-target">{{ defaultOutboundLabel }}</span>
            </div>
          </div>
        </div>
        <div v-else class="fss-list-row fss-list-row--sys">
          <div class="fss-list-main">
            <div class="fss-list-top">
              <span class="fss-rule-idx fss-rule-idx--def">兜</span>
              <span class="fss-list-name">其余流量</span>
              <span class="fss-list-arrow">→</span>
              <span class="fss-list-target">Xray直连（按需隐式直连）</span>
            </div>
          </div>
          <span class="fss-sys-badge">系统</span>
        </div>
      </div>

      <!-- Visual 4-Track Flow View -->
      <div v-else class="fss-flow-grid">
        <!-- Track 0: Xray Cascade -->
        <div ref="xBusRef" class="fss-bus-col" aria-hidden="true">
          <svg class="fss-bus-svg" :viewBox="`0 0 ${xBusSize.w} ${xBusSize.h}`" preserveAspectRatio="none">
            <g v-if="xCascade.entry">
              <path
                v-if="anyXrayFocus && focusedXrayActiveMaxPos >= 0"
                :d="xCascade.entry.d"
                fill="none"
                :stroke="bridgeHighlightStroke"
                stroke-width="4.8"
                stroke-opacity="0.2"
                stroke-linecap="round"
              />
              <path
                :d="xCascade.entry.d"
                fill="none"
                :stroke="anyXrayFocus && focusedXrayActiveMaxPos >= 0 ? bridgeHighlightStroke : '#38bdf8'"
                :stroke-width="anyXrayFocus && focusedXrayActiveMaxPos >= 0 ? 2.15 : 1.55"
                :stroke-opacity="anyXrayFocus && focusedXrayActiveMaxPos < 0 ? 0.2 : 0.82"
                stroke-linecap="round"
                class="fss-cascade-path"
              />
              <circle
                :cx="xCascade.entry.inX"
                :cy="xCascade.entry.inY"
                r="2.8"
                :fill="anyXrayFocus && focusedXrayActiveMaxPos >= 0 ? bridgeHighlightStroke : '#38bdf8'"
                :fill-opacity="anyXrayFocus && focusedXrayActiveMaxPos < 0 ? 0.2 : 0.94"
              />
            </g>

            <g v-for="h in xCascade.hops" :key="h.id">
              <path
                v-if="anyXrayFocus && h.toIdx <= focusedXrayActiveMaxPos"
                :d="h.d"
                fill="none"
                :stroke="bridgeHighlightStroke"
                stroke-width="4.4"
                stroke-opacity="0.2"
                stroke-linecap="round"
              />
              <path
                :d="h.d"
                fill="none"
                :stroke="anyXrayFocus && h.toIdx <= focusedXrayActiveMaxPos ? bridgeHighlightStroke : 'rgba(56, 189, 248, 0.65)'"
                :stroke-width="anyXrayFocus && h.toIdx <= focusedXrayActiveMaxPos ? 2.1 : 1.45"
                :stroke-opacity="anyXrayFocus ? (h.toIdx <= focusedXrayActiveMaxPos ? 0.98 : 0.14) : 0.7"
                stroke-linecap="round"
                class="fss-cascade-path"
              />
              <circle
                :cx="h.outX"
                :cy="h.outY"
                r="2.4"
                fill="var(--fss-surface-2)"
                :stroke="anyXrayFocus && h.toIdx <= focusedXrayActiveMaxPos ? bridgeHighlightStroke : '#7dd3fc'"
                stroke-width="1.4"
                :stroke-opacity="anyXrayFocus ? (h.toIdx <= focusedXrayActiveMaxPos ? 0.98 : 0.18) : 0.82"
              />
              <circle
                :cx="h.inX"
                :cy="h.inY"
                r="2.8"
                :fill="anyXrayFocus && h.toIdx <= focusedXrayActiveMaxPos ? bridgeHighlightStroke : '#38bdf8'"
                :fill-opacity="anyXrayFocus ? (h.toIdx <= focusedXrayActiveMaxPos ? 0.98 : 0.18) : 0.92"
              />
            </g>
          </svg>
        </div>

        <!-- Track 1: Xray Rules -->
        <div class="fss-flow-col">
          <div class="fss-col-head">
            <span>Xray 匹配规则</span>
          </div>

          <!-- System Whitelist Guard (only drawn when user configured custom whitelist) -->
          <div
            v-if="hasCustomWhite"
            :ref="(el) => setXRuleRef('__sys_white__', el)"
            class="fss-rule-card fss-rule-card--sys is-clickable"
            role="button"
            tabindex="0"
            :class="{
              'is-highlighted': isXrayRuleHit('__sys_white__', 'direct'),
              'is-on-path': isXrayRuleOnPath('__sys_white__'),
              'is-dimmed': isXrayRuleDimmed('__sys_white__', 'direct'),
            }"
            title="点击查看当前生效的全局白名单列表（优先于所有精细规则直接放行）"
            @mouseenter="hoverXrayRuleId = '__sys_white__'"
            @mouseleave="hoverXrayRuleId = ''"
            @click="emit('inspect-wblist', 'white')"
            @keydown.enter.prevent="emit('inspect-wblist', 'white')"
            @keydown.space.prevent="emit('inspect-wblist', 'white')"
          >
            <div class="fss-rule-main">
              <div class="fss-rule-top">
                <span class="fss-rule-idx fss-rule-idx--white">白</span>
                <span class="fss-rule-name fss-rule-name--sys">全局白名单</span>
              </div>
            </div>
            <span
              class="fss-anchor fss-anchor--right"
              :style="{ background: xrayOutboundByKey.get('direct')?.color?.stroke || '#34d399' }"
            />
          </div>

          <div
            v-for="(rule, idx) in rules"
            :key="rule.id"
            :data-rule-id="rule.id"
            :ref="(el) => setXRuleRef(rule.id, el)"
            class="fss-rule-card"
            v-reorder="{ group: 'rule', index: idx, disabled: rules.length < 2, move: moveRule }"
            :class="{
              'is-paused': rule.enabled === false,
              'is-highlighted': isXrayRuleHit(rule.id, outboundKey(rule.target)),
              'is-on-path': isXrayRuleOnPath(rule.id),
              'is-dimmed': isXrayRuleDimmed(rule.id, outboundKey(rule.target)),
            }"
            @mouseenter="hoverXrayRuleId = rule.id"
            @mouseleave="hoverXrayRuleId = ''"
          >
            <div class="fss-rule-main">
              <div class="fss-rule-top">
                <span
                  class="fss-drag-grip"
                  data-fss-grip
                  aria-hidden="true"
                  title="按住拖动，或聚焦规则名后按 Alt + ↑ / ↓ 排序"
                >⋮⋮</span>
                <span class="fss-rule-idx">{{ idx + 1 }}</span>
                <button
                  type="button"
                  class="fss-rule-name"
                  aria-keyshortcuts="Alt+ArrowUp Alt+ArrowDown"
                  :title="`${rule.name || '未命名规则'}（点击编辑，拖动排序）`"
                  @click="emit('edit-rule', rule)"
                  @focus="focusedRuleId = $event.target.matches(':focus-visible') ? rule.id : ''"
                  @blur="focusedRuleId = ''"
                >
                  {{ rule.name || '未命名规则' }}
                </button>
              </div>

              <div
                v-if="rule.enabled === false || describeRuleCondition(rule, presets).length || isUdpWarning(rule) || isQuicConflictWarning(rule) || isOnDemandProtoWarning(rule)"
                class="fss-rule-meta"
                @click="emit('edit-rule', rule)"
              >
                <span v-if="rule.enabled === false" class="fss-chip fss-chip--paused">已暂停 · 已旁路</span>
                <span
                  v-for="(chip, cidx) in describeRuleCondition(rule, presets)"
                  :key="cidx"
                  class="fss-chip"
                >{{ chip }}</span>
                <span v-if="isUdpWarning(rule)" class="fss-chip fss-chip--warn" title="入口闸门未开启 UDP 进入 Xray">UDP未进</span>
                <span v-if="isQuicConflictWarning(rule)" class="fss-chip fss-chip--warn" title="入口闸门已开启拦截 UDP 443，海外 QUIC 在内核即被拒绝">QUIC已拦</span>
                <span
                  v-if="isOnDemandProtoWarning(rule)"
                  class="fss-chip fss-chip--warn"
                  title="按需引流仅接收可展开的域名和 IP。纯协议、任意目标、关键词和正则规则无法独立触发引流。"
                >按需不独立触发</span>
              </div>
            </div>

            <div class="fss-rule-actions">
              <button
                type="button"
                class="fss-mini-btn"
                title="复制规则"
                @click.stop="emit('duplicate-rule', rule)"
              >
                <svg viewBox="0 0 16 16" width="12" height="12" fill="none" stroke="currentColor" stroke-width="1.35" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
                  <rect x="5.5" y="5.5" width="8" height="8" rx="1.4" />
                  <path d="M10.5 5.5V3.9A1.4 1.4 0 0 0 9.1 2.5H3.9A1.4 1.4 0 0 0 2.5 3.9v5.2a1.4 1.4 0 0 0 1.4 1.4h1.6" />
                </svg>
              </button>
              <button
                type="button"
                class="fss-mini-btn"
                :title="rule.enabled === false ? '恢复匹配' : '暂停此规则'"
                :class="{ 'is-paused-btn': rule.enabled === false }"
                @click.stop="emit('toggle-rule', rule.id)"
              >
                <svg v-if="rule.enabled === false" viewBox="0 0 16 16" width="12" height="12" aria-hidden="true">
                  <path d="M4.2 3.2l8.6 4.8-8.6 4.8V3.2z" fill="currentColor" />
                </svg>
                <svg v-else viewBox="0 0 16 16" width="12" height="12" aria-hidden="true">
                  <rect x="3.5" y="3" width="3.2" height="10" rx="0.8" fill="currentColor" />
                  <rect x="9.3" y="3" width="3.2" height="10" rx="0.8" fill="currentColor" />
                </svg>
              </button>
              <button
                type="button"
                class="fss-mini-btn fss-mini-btn--del"
                title="删除规则"
                @click.stop="emit('delete-rule', rule.id)"
              >
                <svg viewBox="0 0 16 16" width="13" height="13" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
                  <path d="M2.8 4.4h10.4" />
                  <path d="M6.2 4.4V3.1c0-.5.4-.9.9-.9h1.8c.5 0 .9.4.9.9v1.3" />
                  <path d="M4.2 4.4l.6 8.3c.04.6.54 1.1 1.15 1.1h4.1c.61 0 1.11-.5 1.15-1.1l.6-8.3" />
                  <path d="M6.7 7v4.2M9.3 7v4.2" />
                </svg>
              </button>
            </div>

            <span
              class="fss-anchor fss-anchor--right"
              :style="{
                background: rule.enabled === false ? 'var(--fss-text-3)' : (xrayOutboundByKey.get(outboundKey(rule.target))?.color?.stroke || '#38bdf8')
              }"
            />
          </div>

          <div v-if="isOnDemand && !rules.length && !hasCustomBlack" class="fss-rule-empty-od">
            {{ emptyRulesText }}
          </div>

          <!-- System Blacklist Rule (only drawn when user configured custom blacklist / proxy_newb) -->
          <div
            v-if="hasCustomBlack"
            :ref="(el) => setXRuleRef('__sys_black__', el)"
            class="fss-rule-card fss-rule-card--sys is-clickable"
            role="button"
            tabindex="0"
            :class="{
              'is-highlighted': isXrayRuleHit('__sys_black__', 'main'),
              'is-on-path': isXrayRuleOnPath('__sys_black__'),
              'is-dimmed': isXrayRuleDimmed('__sys_black__', 'main'),
            }"
            title="点击查看当前生效的全局黑名单列表（未命中上方规则时统一交由主节点代理）"
            @mouseenter="hoverXrayRuleId = '__sys_black__'"
            @mouseleave="hoverXrayRuleId = ''"
            @click="emit('inspect-wblist', 'black')"
            @keydown.enter.prevent="emit('inspect-wblist', 'black')"
            @keydown.space.prevent="emit('inspect-wblist', 'black')"
          >
            <div class="fss-rule-main">
              <div class="fss-rule-top">
                <span class="fss-rule-idx fss-rule-idx--black">黑</span>
                <span class="fss-rule-name fss-rule-name--sys">全局黑名单</span>
              </div>
            </div>
            <span
              class="fss-anchor fss-anchor--right"
              :style="{ background: xrayOutboundByKey.get('main')?.color?.stroke || '#38bdf8' }"
            />
          </div>

          <!-- Pinned Catch-all (chnroute / all: editable default; on_demand: implicit direct) -->
          <div
            v-if="!isOnDemand"
            data-rule-id="__default__"
            :ref="(el) => setXRuleRef('__default__', el)"
            class="fss-rule-card fss-rule-card--default"
            :class="{
              'is-highlighted': isXrayRuleHit('__default__', outboundKey(defaultTarget)),
              'is-dimmed': isXrayRuleDimmed('__default__', outboundKey(defaultTarget)),
            }"
            title="未命中上方任何规则的其余流量将由此兜底规则转发，点击可修改兜底出站"
            @mouseenter="hoverXrayRuleId = '__default__'"
            @mouseleave="hoverXrayRuleId = ''"
            @click="emit('edit-default')"
          >
            <div class="fss-rule-main">
              <div class="fss-rule-top">
                <span class="fss-rule-idx fss-rule-idx--def">兜</span>
                <span class="fss-rule-name fss-rule-name--default">剩余流量</span>
              </div>
            </div>
            <span
              class="fss-anchor fss-anchor--right"
              :style="{ background: xrayOutboundByKey.get(outboundKey(defaultTarget))?.color?.stroke || '#34d399' }"
            />
          </div>
          <div
            v-else
            :ref="(el) => setXRuleRef('__ondemand_direct__', el)"
            class="fss-rule-card fss-rule-card--sys"
            :class="{
              'is-highlighted': isXrayRuleHit('__ondemand_direct__', 'direct'),
              'is-dimmed': isXrayRuleDimmed('__ondemand_direct__', 'direct'),
            }"
            title="按需引流下，未命中上方规则的其余流量由 Xray 尾部隐式直连放行"
            @mouseenter="hoverXrayRuleId = '__ondemand_direct__'"
            @mouseleave="hoverXrayRuleId = ''"
          >
            <div class="fss-rule-main">
              <div class="fss-rule-top">
                <span class="fss-rule-idx fss-rule-idx--def">兜</span>
                <span class="fss-rule-name fss-rule-name--sys">其余流量</span>
                <span class="fss-sys-badge">按需直连</span>
              </div>
            </div>
            <span
              class="fss-anchor fss-anchor--right"
              :style="{ background: xrayOutboundByKey.get('direct')?.color?.stroke || '#34d399' }"
            />
          </div>
        </div>

        <!-- Track 2: Xray Bezier Curves -->
        <div ref="xSvgRef" class="fss-flow-svg-col">
          <svg class="fss-flow-svg" :viewBox="`0 0 ${xSvgSize.w} ${xSvgSize.h}`" preserveAspectRatio="none">
            <g v-for="ln in xLines" :key="ln.id">
              <path
                v-if="ln.enabled && isXrayRuleHit(ln.ruleId, ln.targetKey)"
                :d="ln.d"
                fill="none"
                :stroke="ln.stroke"
                stroke-width="5.5"
                stroke-opacity="0.22"
                stroke-linecap="round"
              />
              <path
                :d="ln.d"
                fill="none"
                :stroke="ln.enabled ? ln.stroke : '#64748b'"
                :stroke-width="isXrayRuleHit(ln.ruleId, ln.targetKey) ? 2.4 : (ln.enabled ? 1.75 : 1.25)"
                :stroke-opacity="!ln.enabled ? (isXrayRuleHit(ln.ruleId, ln.targetKey) ? 0.65 : 0.2) : (isXrayRuleDimmed(ln.ruleId, ln.targetKey) ? 0.14 : (isXrayRuleHit(ln.ruleId, ln.targetKey) ? 1 : 0.72))"
                stroke-linecap="round"
                class="fss-flow-path"
                :class="{
                  'is-direct': ln.enabled && ln.kind === 'direct',
                  'is-block': ln.enabled && ln.kind === 'block',
                  'is-paused': !ln.enabled,
                }"
              />
            </g>
          </svg>
        </div>

        <!-- Track 3: Xray Outbounds -->
        <div class="fss-flow-col fss-flow-col--outbounds">
          <div class="fss-col-head">
            <span>Xray 出站</span>
          </div>

          <div class="fss-out-list">
            <div
              v-for="(ob, idx) in xrayOutbounds"
              :key="ob.key"
              :ref="(el) => setXOutRef(ob.key, el)"
              class="fss-out-card"
              v-reorder="{ group: 'outbound', index: idx, disabled: xrayOutbounds.length < 2, move: moveOutbound }"
              role="button"
              tabindex="0"
              aria-keyshortcuts="Alt+ArrowUp Alt+ArrowDown"
              :class="{
                'is-direct': ob.kind === 'direct',
                'is-block': ob.kind === 'block',
                'is-group': ob.kind === 'group' || ob.isVirtualMain,
                'is-paused-only': ob.pausedOnly,
                'is-system-only': ob.systemOnly,
                'is-highlighted': isXrayOutHighlighted(ob.key),
                'is-dimmed': isXrayOutDimmed(ob.key),
                'has-err': Boolean(ob.cfgErr),
              }"
              :style="{ '--ob-stroke': ob.color.stroke, '--ob-soft': ob.color.soft, '--ob-border': ob.color.border, '--ob-text': ob.color.text }"
              :title="ob.systemOnly ? '由系统规则引用 · 拖动可调整展示顺序（不改变左侧匹配优先级）' : '点击更换/替换此出站节点 · 拖动可调整展示顺序（不改变左侧匹配优先级）'"
              @click="!ob.systemOnly && emit('replace-outbound', ob)"
              @keydown.enter.prevent="!ob.systemOnly && emit('replace-outbound', ob)"
              @keydown.space.prevent="!ob.systemOnly && emit('replace-outbound', ob)"
              @mouseenter="hoverXrayOutKey = ob.key"
              @mouseleave="hoverXrayOutKey = ''"
            >
              <span class="fss-anchor fss-anchor--left" :style="{ background: ob.color.stroke }" />

              <div class="fss-out-head" data-fss-grip>
                <span class="fss-out-dot" :style="{ background: isAwaitingMainOutbound(ob) ? '#f59e0b' : ob.color.stroke }" />
                <span v-if="ob.kind === 'main'" class="fss-out-main-tag" title="动态跟随当前主节点">主</span>
                <span v-if="ob.kind === 'group' || ob.isVirtualMain" class="fss-out-group-tag" :title="`虚拟节点 · ${ob.subLabel}`">虚</span>
                <span class="fss-out-name" :title="isAwaitingMainOutbound(ob) ? '主节点待选' : ob.label">{{ isAwaitingMainOutbound(ob) ? '主节点待选' : ob.label }}</span>
                <span v-if="ob.isDefault" class="fss-out-def-tag" title="未命中上方规则的其余流量由此出站兜底">兜底</span>
                <span v-else-if="ob.isImplicitDirect" class="fss-out-def-tag" title="按需引流下，未命中上方规则的其余流量默认经 Xray 直连放行">其余直连</span>
                <span v-if="ob.pausedOnly" class="fss-out-paused-tag" title="当前仅被已暂停规则引用">暂停引用</span>
                <span v-if="!ob.systemOnly && ob.cfgErr && !isAwaitingMainOutbound(ob)" class="fss-out-swap is-err" aria-hidden="true">更换</span>
              </div>

              <div v-if="isAwaitingMainOutbound(ob)" class="fss-out-desc">
                ⏳ 请在「帐号设置」或「节点管理」中选择主节点
              </div>
              <div v-else-if="ob.kind === 'block'" class="fss-out-desc">
                ⊘ 经 Xray 核心直接阻断并丢弃
              </div>
              <template v-else-if="ob.kind === 'group' || ob.isVirtualMain">
                <div class="fss-out-subrow fss-out-group-meta">
                  <span class="fss-group-chip">{{ ob.subLabel }}</span>
                  <template v-if="getGroupLiveSummary(ob)?.activeName">
                    <span class="fss-group-active" :title="`${getGroupLiveSummary(ob).locked ? '手动锁定' : '当前自动选择'}：${getGroupLiveSummary(ob).activeName}`">
                      {{ getGroupLiveSummary(ob).locked ? '📌' : '→' }} {{ getGroupLiveSummary(ob).activeName }}
                    </span>
                    <span
                      v-if="getGroupLiveSummary(ob).rtt"
                      class="fss-out-lat fss-mono"
                      :class="probing ? 'is-probing' : 'is-fast'"
                      :title="probing ? '正在并行复测最新延迟...' : getGroupLiveSummary(ob).rttTitle"
                    >{{ getGroupLiveSummary(ob).rtt }}</span>
                  </template>
                  <span v-else class="fss-traffic-muted">
                    {{ getGroupLiveSummary(ob)?.probed ? `${getGroupLiveSummary(ob).alive}/${getGroupLiveSummary(ob).total} 可用` : `${getGroupLiveSummary(ob)?.total || 0} 成员节点` }}
                  </span>
                </div>
                <div class="fss-out-subrow fss-out-group-traffic">
                  <div
                    class="fss-out-traffic"
                    title="虚拟节点内全部成员出站的累计流量汇总（切换成员后历史流量仍保留；若某成员被其他规则独立复用，统计会包含该成员全部流量）"
                  >
                    <template v-if="ob.sharedStats">
                      <span class="fss-traffic-muted">同一出口，流量已显示</span>
                    </template>
                    <template v-else-if="getOutboundStat(ob).ready">
                      <span class="fss-traffic-dir fss-mono"><em class="fss-up">↑</em>{{ formatBytes(getOutboundStat(ob).uplink) }}</span>
                      <span class="fss-traffic-dir fss-mono"><em class="fss-dn">↓</em>{{ formatBytes(getOutboundStat(ob).downlink) }}</span>
                    </template>
                    <template v-else-if="getOutboundStat(ob).status === 'disabled'">
                      <span class="fss-traffic-muted">统计已关闭</span>
                    </template>
                    <template v-else-if="['missing','paused','stale'].includes(getOutboundStat(ob).status)">
                      <span class="fss-traffic-muted">{{ ({missing:'尚无流量样本',paused:'统计已暂停',stale:'统计已过期'})[getOutboundStat(ob).status] }}</span>
                    </template>
                    <template v-else>
                      <span class="fss-traffic-muted">流量暂不可用</span>
                    </template>
                  </div>
                </div>
              </template>
              <div v-else class="fss-out-subrow">
                <div
                  class="fss-out-traffic"
                  :title="ob.kind === 'direct' ? 'Xray freedom 直出累计总计（全屋汇总）' : '该代理出站节点累计总计（全屋汇总，非单设备流量）'"
                >
                  <template v-if="ob.sharedStats">
                    <span class="fss-traffic-muted">同一出口，流量已显示</span>
                  </template>
                  <template v-else-if="getOutboundStat(ob).ready">
                    <span class="fss-traffic-dir fss-mono"><em class="fss-up">↑</em>{{ formatBytes(getOutboundStat(ob).uplink) }}</span>
                    <span class="fss-traffic-dir fss-mono"><em class="fss-dn">↓</em>{{ formatBytes(getOutboundStat(ob).downlink) }}</span>
                  </template>
                  <template v-else-if="getOutboundStat(ob).status === 'disabled'">
                    <span class="fss-traffic-muted">统计已关闭</span>
                  </template>
                  <template v-else-if="['missing','paused','stale'].includes(getOutboundStat(ob).status)">
                    <span class="fss-traffic-muted">{{ ({missing:'尚无节点样本',paused:'统计已暂停',stale:'统计已过期'})[getOutboundStat(ob).status] }}</span>
                  </template>
                  <template v-else-if="ob.kind === 'direct'">
                    <span class="fss-traffic-muted">经 Xray 核心直出，不走代理</span>
                  </template>
                  <template v-else>
                    <span class="fss-traffic-muted">流量暂不可用</span>
                  </template>
                </div>
                <span
                  v-if="(ob.kind === 'node' || ob.kind === 'main') && formatLatency(ob.latency).text"
                  class="fss-out-lat fss-mono"
                  :class="`is-${formatLatency(ob.latency).level}`"
                  title="最近测速延迟"
                >{{ formatLatency(ob.latency).text }}</span>
              </div>

              <div v-if="ob.cfgErr && !isAwaitingMainOutbound(ob)" class="fss-out-err">
                <span :title="ob.cfgErr">⚠️ {{ ob.cfgErr }}</span>
                <button v-if="ob.kind === 'node' && ob.resolvedNodeId" type="button" class="fss-link-btn" @click.stop="emit('open-node-editor', ob.resolvedNodeId)">去修复</button>
              </div>
            </div>

            <div v-if="!xrayOutbounds.length" class="fss-out-empty">
              暂无 Xray 出站 · 添加规则后自动呈现
            </div>
          </div>
        </div>
      </div>
    </div>
  </div>
</template>

<style scoped>
.fss-flow-wrap {
  display: flex;
  flex-direction: column;
  gap: 0;
  container-type: inline-size;
}

.fss-zone {
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  padding: 8px 9px 10px;
  display: flex;
  flex-direction: column;
  gap: 7px;
}

.fss-zone--kernel {
  position: relative;
  margin-top: 9px;
  background: rgba(245, 158, 11, 0.03);
  border-color: var(--fss-kernel-border);
}
.fss-zone--kernel.is-collapsed {
  padding: 4px 9px;
}
.fss-zone--kernel.is-collapsed .fss-zone-title {
  line-height: 1.25;
}
.fss-gate-entry-svg {
  position: absolute;
  top: -1px;
  left: -1px;
  height: 1px;
  overflow: visible;
  pointer-events: none;
  z-index: 3;
}

.fss-zone--xray {
  background: rgba(56, 189, 248, 0.025);
  border-color: rgba(56, 189, 248, 0.24);
}

.fss-zone-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding-left: 44px;
  flex-wrap: wrap;
}

.fss-zone-title {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 12px;
  font-weight: 600;
  color: var(--fss-text);
  flex-wrap: wrap;
}

.fss-zone-step {
  font-size: 11px;
  font-weight: 700;
  color: var(--fss-text-2);
  opacity: 0.9;
}

.fss-zone-dot {
  width: 7px;
  height: 7px;
  border-radius: 50%;
  flex: none;
}
.fss-zone-dot.is-kernel {
  background: var(--fss-kernel-accent);
}
.fss-zone-dot.is-xray {
  background: var(--fss-proxy);
}

.fss-zone-meta {
  font-size: 11px;
  font-weight: 400;
  color: var(--fss-text-3);
}

.fss-zone-actions {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}

.fss-view-switch {
  display: none;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  overflow: hidden;
}

.fss-vsw-btn {
  border: none;
  background: transparent;
  color: var(--fss-text-3);
  font-family: inherit;
  font-size: 10.5px;
  padding: 2px 7px;
  cursor: pointer;
}
.fss-vsw-btn.is-active {
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
}

.fss-zone-toggle {
  padding: 1px 4px;
  border-radius: var(--fss-radius-sm);
  border: none;
  background: transparent;
  color: var(--fss-text-3);
  font-family: inherit;
  font-size: 11px;
  line-height: 1.25;
  cursor: pointer;
  transition: color 0.14s ease;
}
.fss-zone-toggle:hover {
  color: var(--fss-text);
}

/* Inter-Zone Bridge */
.fss-zone-bridge {
  position: relative;
  height: 40px;
  width: 100%;
  display: flex;
  align-items: center;
  justify-content: center;
}
.fss-zone-bridge.is-compact {
  height: 18px;
}
.fss-bridge-svg {
  position: absolute;
  inset: 0;
  width: 100%;
  height: 100%;
  overflow: visible;
  pointer-events: none;
}
.fss-bridge-pill {
  position: relative;
  z-index: 2;
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 2px 10px;
  border-radius: var(--fss-radius-pill);
  border: 1px solid rgba(56, 189, 248, 0.4);
  background: var(--fss-modal-bg);
  color: var(--fss-proxy-text);
  font-size: 11px;
  transition: border-color 0.16s ease;
}
.fss-bridge-pill.is-active {
  border-color: var(--fss-proxy);
}
.fss-bridge-stack {
  padding: 0 5px;
  border-radius: 3px;
  background: var(--fss-proxy-soft);
  font-size: 10px;
  color: var(--fss-text);
}

/* 4-Track Grid */
.fss-flow-grid {
  display: grid;
  grid-template-columns: 44px minmax(146px, 0.94fr) minmax(124px, 1.08fr) minmax(154px, 0.94fr);
  align-items: stretch;
  gap: 0;
  min-width: 0;
}

.fss-bus-col {
  position: relative;
  width: 100%;
  min-height: 54px;
  overflow: visible;
}
.fss-bus-svg {
  position: absolute;
  inset: 0;
  z-index: 3;
  width: 100%;
  height: 100%;
  overflow: visible;
  pointer-events: none;
}

/* All active routes flow, including the entry and fallback paths. */
.fss-cascade-path {
  stroke-dasharray: 4 6;
  transition: stroke-opacity 0.16s ease, stroke-width 0.16s ease;
  animation: fss-flow 1.35s linear infinite;
  --dash-travel: -20;
}

.fss-flow-col {
  display: flex;
  flex-direction: column;
  gap: 6px;
  min-width: 0;
}
.fss-flow-col--kernel {
  gap: 5px;
}

.fss-out-list {
  display: flex;
  flex-direction: column;
  justify-content: center;
  gap: 7px;
  flex: 1;
}
.fss-out-list--kernel {
  justify-content: space-between;
}

.fss-col-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  padding: 0 2px 2px;
  font-size: 11px;
  font-weight: 600;
  color: var(--fss-text-3);
}
.fss-col-sub {
  font-weight: 400;
  font-size: 10px;
}

/* Rule Cards */
.fss-rule-card {
  position: relative;
  z-index: 2;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 5px;
  min-height: 44px;
  padding: 6px 8px 6px 8px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  transition: border-color 0.15s ease, background 0.15s ease, opacity 0.15s ease;
  user-select: none;
}
.fss-rule-card:hover {
  border-color: var(--fss-border-strong);
  background: var(--fss-surface-hover);
}
.fss-rule-card--kernel {
  min-height: 32px;
  padding: 4px 10px 4px 8px;
  cursor: help;
  background: rgba(255, 255, 255, 0.025);
  border-color: var(--fss-kernel-border);
}
.fss-rule-card--kernel:hover {
  z-index: 25;
  border-color: var(--fss-kernel-accent);
  background: rgba(245, 158, 11, 0.06);
}

.fss-rule-hover-tip {
  position: absolute;
  left: 4px;
  bottom: calc(100% + 6px);
  z-index: 60;
  display: flex;
  align-items: baseline;
  gap: 6px;
  min-width: 200px;
  max-width: 280px;
  padding: 6px 8px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border-strong);
  background: var(--fss-modal-bg);
  color: var(--fss-text-2);
  font-size: 11px;
  line-height: 1.45;
  box-shadow: 0 10px 26px rgba(0, 0, 0, 0.5);
  opacity: 0;
  transform: translateY(3px);
  pointer-events: none;
  transition: opacity 0.14s ease, transform 0.14s ease;
}
.fss-rule-card--kernel:hover .fss-rule-hover-tip {
  opacity: 1;
  transform: translateY(0);
}
.fss-hover-tip-chip {
  flex: none;
  padding: 0 5px;
  border-radius: 3px;
  background: var(--fss-kernel-soft);
  border: 1px solid var(--fss-kernel-border);
  color: var(--fss-warn-text);
  font-size: 10px;
}

.fss-rule-card--kernel.is-gate-rule {
  border-style: dashed;
}
.fss-rule-card--kernel.is-rest-rule {
  border-style: dashed;
  border-color: rgba(56, 189, 248, 0.34);
}
.fss-rule-card.is-on-path {
  border-color: rgba(56, 189, 248, 0.42);
  opacity: 0.9;
}
.fss-rule-card--kernel.is-on-path {
  border-color: rgba(245, 158, 11, 0.5);
  opacity: 0.9;
}
.fss-rule-card.is-highlighted {
  border-color: var(--fss-proxy);
  background: var(--fss-surface-hover);
}
.fss-rule-card--kernel.is-highlighted {
  border-color: var(--fss-kernel-accent);
}
.fss-rule-card.is-dimmed {
  opacity: 0.34;
}
.fss-rule-card[data-fss-sort] {
  cursor: grab;
  user-select: none;
}
.fss-rule-card.is-paused {
  opacity: 0.52;
  border-style: dashed;
}
.fss-rule-card--default {
  border-style: dashed;
  border-color: var(--fss-direct-border);
  background: rgba(52, 211, 153, 0.05);
  cursor: pointer;
}
.fss-rule-card--default:hover {
  background: rgba(52, 211, 153, 0.1);
}

.fss-rule-main {
  flex: 1;
  min-width: 0;
  display: flex;
  flex-direction: column;
  gap: 3px;
}
.fss-rule-top {
  display: flex;
  align-items: center;
  gap: 5px;
  min-width: 0;
}
.fss-drag-grip {
  color: var(--fss-text-3);
  font-size: 11px;
  letter-spacing: -1px;
  flex: none;
  opacity: 0.82;
  cursor: grab;
  padding: 2px 1px;
}
.fss-drag-grip:active {
  cursor: grabbing;
}
.fss-rule-idx {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 17px;
  height: 17px;
  border-radius: 4px;
  background: rgba(255, 255, 255, 0.08);
  color: var(--fss-text-2);
  font-size: 10px;
  font-weight: 600;
  flex: none;
}
.fss-rule-idx--kern {
  background: var(--fss-kernel-soft);
  color: var(--fss-warn-text);
}
.fss-rule-idx--def {
  background: var(--fss-direct-soft);
  color: var(--fss-direct-text);
}
.fss-rule-idx--white {
  background: var(--fss-direct-soft);
  color: var(--fss-direct-text);
}
.fss-rule-idx--black {
  background: var(--fss-warn-soft);
  color: var(--fss-warn-text);
}
.fss-rule-card--sys {
  border-style: dashed;
  background: rgba(255, 255, 255, 0.018);
  cursor: default;
}
.fss-rule-card--sys.is-clickable,
.fss-rule-card--kernel.is-clickable,
.fss-list-row--sys.is-clickable {
  cursor: pointer;
}
.fss-rule-card--sys.is-clickable .fss-rule-name--sys,
.fss-rule-card--kernel.is-clickable .fss-rule-name--sys,
.fss-rule-card--default .fss-rule-name--default {
  cursor: pointer;
}
.fss-sys-badge {
  margin-left: auto;
  flex: none;
  padding: 0 5px;
  border-radius: 3px;
  background: rgba(148, 163, 184, 0.12);
  color: var(--fss-text-3);
  font-size: 10px;
  line-height: 1.5;
}
.fss-rule-name {
  border: none;
  background: transparent;
  padding: 0;
  color: var(--fss-text);
  font-family: inherit;
  font-size: 12.5px;
  font-weight: 400;
  text-align: left;
  cursor: pointer;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  flex: 1;
  min-width: 0;
}
.fss-rule-name:hover {
  color: var(--fss-brand-text);
}
.fss-rule-name--sys,
.fss-rule-name--default {
  cursor: default;
  flex: 0 1 auto;
}
.fss-rule-name--sys:hover,
.fss-rule-name--default:hover {
  color: var(--fss-text);
}

.fss-hint-q {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 16px;
  height: 16px;
  flex: none;
  padding: 0;
  border-radius: 50%;
  border: 1px solid var(--fss-border-strong);
  background: var(--fss-proxy-soft);
  color: var(--fss-proxy-text);
  font-size: 10px;
  font-weight: 600;
  cursor: pointer;
}
.fss-hint-q:hover,
.fss-hint-q.is-active {
  background: var(--fss-proxy);
  color: #081822;
}
.fss-black-hint-box {
  margin-top: 3px;
  padding: 5px 7px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border-strong);
  background: var(--fss-modal-bg);
  color: var(--fss-text-2);
  font-size: 11px;
  line-height: 1.48;
}

.fss-rule-meta {
  display: flex;
  align-items: center;
  gap: 3px;
  flex-wrap: wrap;
  padding-left: 22px;
  cursor: pointer;
}
.fss-chip {
  padding: 0 5px;
  border-radius: 3px;
  font-size: 10px;
  background: rgba(255, 255, 255, 0.06);
  color: var(--fss-text-2);
  border: 1px solid rgba(255, 255, 255, 0.08);
  white-space: nowrap;
}
.fss-chip--paused {
  background: rgba(148, 163, 184, 0.14);
  color: var(--fss-text-3);
}
.fss-chip--warn {
  background: var(--fss-warn-soft);
  border-color: var(--fss-warn-border);
  color: var(--fss-warn-text);
}

.fss-rule-actions {
  display: inline-flex;
  align-items: center;
  gap: 2px;
  flex: none;
  align-self: center;
}
.fss-mini-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 22px;
  height: 22px;
  padding: 0;
  border: none;
  border-radius: 4px;
  background: transparent;
  color: var(--fss-text-3);
  cursor: pointer;
}
.fss-mini-btn:hover:not(:disabled) {
  background: rgba(255, 255, 255, 0.1);
  color: var(--fss-text);
}
.fss-mini-btn:disabled {
  opacity: 0.3;
  cursor: not-allowed;
}
.fss-mini-btn.is-paused-btn {
  color: var(--fss-direct);
}
.fss-mini-btn--del:hover {
  background: var(--fss-block-soft);
  color: var(--fss-block-text);
}

.fss-rule-empty-od {
  padding: 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px dashed var(--fss-border);
  background: rgba(255, 255, 255, 0.018);
  color: var(--fss-text-3);
  font-size: 11.5px;
  text-align: center;
  line-height: 1.45;
}

/* Anchors */
.fss-anchor {
  position: absolute;
  top: 50%;
  width: 6px;
  height: 6px;
  border-radius: 50%;
  transform: translateY(-50%);
  pointer-events: none;
}
.fss-anchor--right {
  right: -3.5px;
}
.fss-anchor--left {
  left: -3.5px;
}
.fss-anchor-bottom {
  position: absolute;
  left: 50%;
  bottom: -3.5px;
  width: 7px;
  height: 7px;
  border-radius: 50%;
  transform: translateX(-50%);
  pointer-events: none;
}

/* Middle SVG Flow Canvas */
.fss-flow-svg-col {
  position: relative;
  min-height: 60px;
  width: 100%;
  overflow: visible;
}
.fss-flow-svg {
  position: absolute;
  inset: 0;
  z-index: 1;
  width: 100%;
  height: 100%;
  overflow: visible;
  pointer-events: none;
}

.fss-flow-path {
  stroke-dasharray: 6 5;
  transition: stroke-opacity 0.16s ease, stroke-width 0.16s ease;
}
.fss-flow-path.is-block {
  --dash-travel: -20;
  stroke-dasharray: 4 6;
}
.fss-flow-path.is-paused {
  stroke-dasharray: 3 4;
}
.fss-flow-path:not(.is-paused) {
  animation: fss-flow 1.45s linear infinite;
}
.fss-flow-path.is-direct {
  animation-duration: 1.7s;
}

@keyframes fss-flow {
  from { stroke-dashoffset: 0; }
  to { stroke-dashoffset: var(--dash-travel, -22); }
}

/* Right Outbound Cards */
.fss-out-card {
  position: relative;
  z-index: 2;
  display: flex;
  flex-direction: column;
  justify-content: space-between;
  gap: 4px;
  min-height: 46px;
  padding: 6px 8px 6px 9px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--ob-border, rgba(74, 108, 138, 0.28));
  background: linear-gradient(180deg, var(--ob-soft, rgba(56, 189, 248, 0.08)), var(--fss-surface-2) 74%);
  transition: border-color 0.16s ease, opacity 0.15s ease;
  cursor: pointer;
  user-select: none;
  overflow: visible;
  min-width: 0;
}
.fss-out-card:focus-visible { outline: 2px solid var(--fss-brand); }
.fss-out-card:active {
  cursor: grabbing;
}
.fss-out-card--fixed,
.fss-out-card--fixed:active {
  cursor: default;
}
.fss-out-card.is-paused-only {
  opacity: 0.56;
  border-style: dashed;
}
.fss-out-card.is-system-only {
  cursor: grab;
}
.fss-out-def-tag {
  flex: none;
  padding: 0 5px;
  border-radius: 3px;
  border: 1px solid var(--fss-direct-border);
  background: var(--fss-direct-soft);
  color: var(--fss-direct-text);
  font-size: 9.5px;
  font-weight: 600;
  line-height: 1.5;
}
.fss-out-card:hover,
.fss-out-card.is-highlighted {
  border-color: var(--ob-stroke, var(--fss-proxy));
}
.fss-out-card.is-highlighted .fss-anchor--left {
  transform: translateY(-50%) scale(1.2);
}
.fss-out-card.is-dimmed {
  opacity: 0.32;
}
.fss-out-card.has-err {
  border-color: var(--fss-block);
}

.fss-out-head {
  display: flex;
  align-items: center;
  gap: 5px;
  min-width: 0;
}
.fss-out-dot {
  width: 6px;
  height: 6px;
  border-radius: 50%;
  flex: none;
}
.fss-out-main-tag,
.fss-out-group-tag {
  flex: none;
  padding: 0 4px;
  border-radius: 3px;
  font-size: 10px;
  font-weight: 700;
  line-height: 1.5;
}
.fss-out-group-tag {
  background: var(--fss-purple-soft);
  color: var(--fss-purple);
  border: 1px solid var(--fss-purple-border);
}
.fss-out-group-meta {
  gap: 5px;
  min-width: 0;
}
.fss-out-card.is-group {
  min-height: 62px;
  gap: 4px;
}
.fss-out-group-traffic {
  padding-top: 2px;
  border-top: 1px dashed rgba(255, 255, 255, 0.07);
}
.fss-group-chip {
  flex: none;
  padding: 0 4px;
  border-radius: 3px;
  background: var(--fss-purple-soft);
  color: var(--fss-purple);
  font-size: 10px;
}
.fss-group-active {
  flex: 1;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  font-size: 10.5px;
  color: var(--fss-text-2);
}
.fss-out-main-tag {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  padding: 0 4px;
  height: 15px;
  border-radius: 3px;
  border: 1px solid var(--ob-border);
  background: var(--ob-soft);
  color: var(--ob-text, var(--fss-proxy-text));
  font-size: 10px;
  flex: none;
}
.fss-out-paused-tag {
  flex: none;
  padding: 0 4px;
  border-radius: 3px;
  background: rgba(148, 163, 184, 0.14);
  color: var(--fss-text-3);
  font-size: 9.5px;
}
.fss-out-swap {
  flex: none;
  padding: 0 5px;
  border-radius: 3px;
  border: 1px solid transparent;
  background: rgba(148, 163, 184, 0.1);
  color: var(--fss-text-3);
  font-size: 9.5px;
  line-height: 1.5;
  opacity: 0.72;
  transition: opacity 0.14s ease, color 0.14s ease, border-color 0.14s ease, background 0.14s ease;
}
.fss-out-card:hover .fss-out-swap,
.fss-out-card:focus-visible .fss-out-swap {
  opacity: 1;
  border-color: var(--ob-border, var(--fss-brand-border));
  background: var(--ob-soft, var(--fss-brand-soft));
  color: var(--ob-text, var(--fss-brand-text));
}
.fss-out-swap.is-err {
  opacity: 1;
  border-color: var(--fss-block-border);
  background: var(--fss-block-soft);
  color: var(--fss-block-text);
  font-weight: 600;
}
.fss-ktag {
  margin-left: auto;
  padding: 0 4px;
  border-radius: 3px;
  background: rgba(0, 0, 0, 0.25);
  color: var(--fss-text-3);
  font-size: 10px;
  white-space: nowrap;
  min-width: 0;
  max-width: 54%;
  overflow: hidden;
  text-overflow: ellipsis;
}
.fss-pin-lock {
  margin-left: auto;
  display: inline-flex;
  align-items: center;
  color: var(--fss-text-3);
  opacity: 0.65;
  flex: none;
}
.fss-ktag + .fss-pin-lock {
  margin-left: 2px;
}
.fss-out-name {
  font-size: 12px;
  font-weight: 400;
  color: var(--fss-text);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  flex: 1;
  min-width: 0;
}
.fss-out-sub {
  color: var(--fss-text-2);
  font-size: 11px;
  overflow: hidden;
  white-space: nowrap;
  text-overflow: ellipsis;
}
.fss-out-desc {
  font-size: 10.5px;
  color: var(--fss-text-3);
  line-height: 1.35;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}
.fss-quic-shield-mini {
  margin-top: 2px;
  padding: 2px 5px;
  border-radius: 4px;
  border: 1px solid rgba(251, 146, 60, 0.45);
  background: rgba(251, 146, 60, 0.1);
  color: #fdba74;
  font-size: 10px;
}

/* Inline Equal-Height QUIC Filter Node */
.fss-quic-node {
  position: absolute;
  transform: translateY(-50%);
  z-index: 12;
  box-sizing: border-box;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 2px;
  padding: 5px 6px;
  border-radius: var(--fss-radius);
  border: 1px solid rgba(251, 146, 60, 0.54);
  background: linear-gradient(180deg, rgba(251, 146, 60, 0.14), var(--fss-surface-2) 76%);
  text-align: center;
  cursor: help;
  transition: border-color 0.16s ease, opacity 0.16s ease;
}
.fss-quic-node:hover,
.fss-quic-node.is-highlighted {
  z-index: 30;
  border-color: #fb923c;
}
.fss-quic-node.is-dimmed {
  opacity: 0.28;
}
.fss-quic-node-top {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 3px;
  font-size: 10.5px;
  font-weight: 500;
  color: #fdba74;
  line-height: 1.2;
  white-space: nowrap;
}
.fss-quic-node-sub {
  font-size: 9.5px;
  color: var(--fss-text-3);
  line-height: 1.2;
  white-space: nowrap;
}
.fss-quic-anchor {
  position: absolute;
  width: 6px;
  height: 6px;
  border-radius: 50%;
  background: #38bdf8;
  pointer-events: none;
}
.fss-quic-anchor--l {
  left: -3.5px;
  top: 50%;
  transform: translateY(-50%);
}
.fss-quic-anchor--r {
  right: -3.5px;
  top: 50%;
  transform: translateY(-50%);
}
.fss-quic-anchor--t {
  left: 50%;
  top: -3.5px;
  transform: translateX(-50%);
  background: #fb7185;
}
.fss-quic-tip {
  position: absolute;
  left: 50%;
  bottom: calc(100% + 8px);
  transform: translateX(-50%) translateY(3px);
  width: 248px;
  padding: 7px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid rgba(251, 146, 60, 0.55);
  background: var(--fss-modal-bg);
  color: var(--fss-text-2);
  font-size: 11px;
  line-height: 1.48;
  text-align: left;
  box-shadow: 0 10px 28px rgba(0, 0, 0, 0.52);
  opacity: 0;
  pointer-events: none;
  transition: opacity 0.14s ease, transform 0.14s ease;
}
.fss-quic-tip strong {
  color: #fdba74;
}
.fss-quic-node:hover .fss-quic-tip {
  opacity: 1;
  transform: translateX(-50%) translateY(0);
}

.fss-out-subrow {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  min-width: 0;
}
.fss-out-traffic {
  display: flex;
  align-items: center;
  gap: 5px;
  font-size: 10.5px;
  color: var(--fss-text-2);
  min-width: 0;
  overflow: hidden;
  white-space: nowrap;
}
.fss-traffic-dir {
  display: inline-flex;
  align-items: center;
  gap: 1px;
  font-size: 10px;
}
.fss-traffic-dir em {
  font-style: normal;
  font-weight: 600;
}
.fss-up { color: #38bdf8; }
.fss-dn { color: #34d399; }
.fss-traffic-muted {
  color: var(--fss-text-3);
  font-size: 10px;
  overflow: hidden;
  text-overflow: ellipsis;
}

.fss-out-lat {
  flex: none;
  padding: 0 5px;
  height: 17px;
  line-height: 17px;
  border-radius: var(--fss-radius-pill);
  font-size: 10px;
  border: 1px solid transparent;
  white-space: nowrap;
}
.fss-out-lat.is-fast { color: #34d399; background: rgba(52, 211, 153, 0.12); border-color: rgba(52, 211, 153, 0.28); }
.fss-out-lat.is-good { color: #38bdf8; background: rgba(56, 189, 248, 0.12); border-color: rgba(56, 189, 248, 0.28); }
.fss-out-lat.is-mid { color: #fbbf24; background: rgba(251, 191, 36, 0.12); border-color: rgba(251, 191, 36, 0.28); }
.fss-out-lat.is-bad { color: #fb7185; background: rgba(251, 113, 133, 0.12); border-color: rgba(251, 113, 133, 0.28); }
.fss-out-lat.is-na { color: var(--fss-text-3); background: rgba(255, 255, 255, 0.05); border-color: var(--fss-border); }
.fss-out-lat.is-probing { color: var(--fss-text-3); background: rgba(255, 255, 255, 0.04); border-color: var(--fss-border); opacity: 0.55; }

.fss-out-err {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  font-size: 10.5px;
  color: var(--fss-block-text);
}
.fss-link-btn {
  border: none;
  background: transparent;
  color: var(--fss-brand-text);
  font-size: 10.5px;
  text-decoration: underline;
  cursor: pointer;
  padding: 0;
  flex: none;
}

.fss-out-empty {
  padding: 14px 10px;
  border-radius: var(--fss-radius);
  border: 1px dashed var(--fss-border);
  color: var(--fss-text-3);
  font-size: 11.5px;
  text-align: center;
  line-height: 1.45;
}

/* Touch / Mobile List View */
.fss-list-mode {
  display: flex;
  flex-direction: column;
  gap: 6px;
}
.fss-list-row--sys {
  border-style: dashed;
  background: rgba(255, 255, 255, 0.018);
}
.fss-list-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 8px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}
.fss-list-row .fss-drag-grip {
  display: grid;
  align-self: stretch;
  place-items: center;
  min-width: 24px;
  margin-left: -6px;
}
.fss-list-row.is-paused {
  opacity: 0.55;
  border-style: dashed;
}
.fss-list-row.is-highlighted {
  border-color: var(--fss-proxy);
  background: var(--fss-surface-hover);
}
.fss-list-row--def {
  border-style: dashed;
  border-color: var(--fss-direct-border);
  cursor: pointer;
}
.fss-list-main {
  flex: 1;
  min-width: 0;
  cursor: pointer;
}
.fss-list-top {
  display: flex;
  align-items: center;
  gap: 6px;
  flex-wrap: wrap;
  font-size: 12.5px;
}
.fss-list-name {
  color: var(--fss-text);
  font-weight: 500;
}
.fss-list-arrow {
  color: var(--fss-text-3);
}
.fss-list-target {
  color: var(--fss-proxy-text);
}
.fss-list-chips {
  display: flex;
  gap: 4px;
  flex-wrap: wrap;
  margin-top: 4px;
  padding-left: 22px;
}
.fss-list-ops {
  display: inline-flex;
  align-items: center;
  gap: 2px;
  flex: none;
}

@container (max-width: 560px) {
  .fss-zone-head {
    padding-left: 0;
  }
  .fss-view-switch {
    display: inline-flex;
  }
  .fss-flow-grid {
    grid-template-columns: 24px minmax(112px, 1.15fr) minmax(26px, 0.48fr) minmax(108px, 1.04fr);
  }
  .fss-rule-card {
    padding: 5px 6px;
    min-height: 36px;
  }
  .fss-rule-name {
    font-size: 11.5px;
  }
  .fss-rule-actions {
    gap: 0;
  }
  .fss-out-card {
    padding: 5px 6px;
    min-height: 40px;
  }
  .fss-out-card.is-kblock {
    display: none;
  }
  .fss-out-name {
    font-size: 11px;
  }
  .fss-out-desc {
    white-space: normal;
  }
  .fss-zone--kernel .fss-out-head {
    flex-wrap: wrap;
  }
  .fss-zone--kernel .fss-ktag {
    order: 1;
    max-width: 100%;
    margin-left: 0;
  }
  .fss-zone--kernel .fss-out-name,
  .fss-rule-name--sys {
    white-space: normal;
    overflow-wrap: anywhere;
  }
  .fss-out-subrow {
    flex-wrap: wrap;
    gap: 3px;
  }
}
@container (max-width: 330px) {
  .fss-zone--kernel .fss-flow-grid {
    grid-template-columns: 18px minmax(0, 1.1fr) 32px minmax(0, 1fr);
  }
  .fss-zone--kernel .fss-pin-lock,
  .fss-zone--kernel .fss-col-sub {
    display: none;
  }
  .fss-rule-card--kernel, .fss-out-card--fixed {
    padding: 5px;
    gap: 3px;
  }
  .fss-zone--kernel .fss-rule-hover-tip {
    min-width: min(200px, 75cqi);
    flex-wrap: wrap;
  }
  .fss-zone--kernel .fss-bridge-stack {
    white-space: nowrap;
  }
}
</style>
