// Canonical data model, validators, outbound sorting, and traffic tracer for
// /koolshare/configs/fancyss/shunt_profiles.json (Schema v1).

export const SCHEMA_VERSION = 1;

export const MODE_LABELS = {
  0: '不通过代理',
  1: 'GFWList 模式',
  2: '大陆白名单',
  3: '游戏模式',
  5: '全局模式',
  6: '回国模式',
  7: 'Xray 分流',
};

export const PORT_PRESETS = [
  { value: 'common', label: '常用端口 (22,80,443,8080,8443)', ports: '22,80,443,8080,8443' },
  { value: 'all', label: '全部端口 (all)', ports: 'all' },
  { value: 'web', label: '网页端口 (80,443)', ports: '80,443' },
  { value: '443', label: '仅 HTTPS (443)', ports: '443' },
  { value: 'custom', label: '自定义端口', ports: '' },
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
  ip: '仅 IP',
  ip_mac: 'IP + MAC',
  mac: '仅 MAC',
};

export const OUTBOUND_PALETTE = [
  { stroke: '#38bdf8', soft: 'rgba(56, 189, 248, 0.15)', border: 'rgba(56, 189, 248, 0.45)', text: '#7dd3fc' },
  { stroke: '#a78bfa', soft: 'rgba(167, 139, 250, 0.15)', border: 'rgba(167, 139, 250, 0.45)', text: '#c4b5fd' },
  { stroke: '#fbbf24', soft: 'rgba(251, 191, 36, 0.15)', border: 'rgba(251, 191, 36, 0.45)', text: '#fde68a' },
  { stroke: '#2dd4bf', soft: 'rgba(45, 212, 191, 0.15)', border: 'rgba(45, 212, 191, 0.45)', text: '#5eead4' },
  { stroke: '#fb923c', soft: 'rgba(251, 146, 60, 0.15)', border: 'rgba(251, 146, 60, 0.45)', text: '#fdba74' },
  { stroke: '#f472b6', soft: 'rgba(244, 114, 182, 0.15)', border: 'rgba(244, 114, 182, 0.45)', text: '#f9a8d4' },
];

export function uid(prefix = 'id') {
  return `${prefix}_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 7)}`;
}

export function createDefaultGate(overrides = {}) {
  return {
    ports: 'common',
    custom_ports: '',
    udp: true,
    quic_block: true,
    ...overrides,
  };
}

export function createKernelCard(overrides = {}) {
  return {
    id: uid('kc'),
    enabled: true,
    name: '',
    match_mode: 'ip',
    ip: '',
    mac: '',
    mode: 0,
    ports: 'common',
    custom_ports: '',
    udp: false,
    quic_block: true,
    outbound_policy: 'follow_shunt',
    ...overrides,
  };
}

export function createXrayCard(overrides = {}) {
  return {
    id: uid('xc'),
    enabled: true,
    name: '',
    icon: 'device',
    ip: '',
    mac_hint: '',
    gate: createDefaultGate({ ports: 'all', udp: true, quic_block: true }),
    rules: [],
    default_target: { kind: 'direct' },
    outbound_order: ['direct', 'block'],
    ...overrides,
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
    target: { kind: 'direct' },
    ...overrides,
  };
}

export function createDefaultProfiles() {
  return {
    version: SCHEMA_VERSION,
    updated_at: Math.floor(Date.now() / 1000),
    ingress_mode: 'chnroute',
    default_gate: createDefaultGate({ ports: 'common', udp: true, quic_block: true }),
    default_acl_mode: 2,
    kernel_cards: [],
    xray_cards: [],
    remaining_xray: {
      rules: [],
      default_target: { kind: 'main' },
      outbound_order: ['direct', 'block', 'main'],
    },
  };
}

export function normalizeTarget(t) {
  if (!t || typeof t !== 'object') return { kind: 'direct' };
  if (t.kind === 'direct' || t.kind === 'block' || t.kind === 'main') {
    return { kind: t.kind };
  }
  if (t.kind === 'node' && t.node_id) {
    return {
      kind: 'node',
      node_id: String(t.node_id),
      identity: String(t.identity || ''),
    };
  }
  return { kind: 'direct' };
}

export function targetToKey(target) {
  const t = normalizeTarget(target);
  if (t.kind === 'node') return `node:${t.node_id}`;
  return t.kind;
}

export function keyToTarget(key, nodes = []) {
  if (key === 'direct' || key === 'block' || key === 'main') {
    return { kind: key };
  }
  if (key && key.startsWith('node:')) {
    const id = key.slice(5);
    const found = nodes.find((n) => String(n.id) === id);
    return {
      kind: 'node',
      node_id: id,
      identity: found ? String(found.identity || '') : '',
    };
  }
  return { kind: 'direct' };
}

export function normalizeProfiles(raw) {
  const base = createDefaultProfiles();
  if (!raw || typeof raw !== 'object') return base;
  return {
    version: SCHEMA_VERSION,
    updated_at: Number(raw.updated_at) || base.updated_at,
    ingress_mode: raw.ingress_mode === 'all' ? 'all' : 'chnroute',
    default_gate: createDefaultGate(raw.default_gate || {}),
    default_acl_mode: Number.isFinite(Number(raw.default_acl_mode)) ? Number(raw.default_acl_mode) : 2,
    kernel_cards: Array.isArray(raw.kernel_cards)
      ? raw.kernel_cards.map((c) => createKernelCard(c))
      : [],
    xray_cards: Array.isArray(raw.xray_cards)
      ? raw.xray_cards.map((c) => ({
          ...createXrayCard(c),
          gate: createDefaultGate(c.gate || {}),
          rules: Array.isArray(c.rules) ? c.rules.map((r) => ({ ...createRule(r), target: normalizeTarget(r.target) })) : [],
          default_target: normalizeTarget(c.default_target),
          outbound_order: Array.isArray(c.outbound_order) ? [...c.outbound_order] : ['direct', 'block'],
        }))
      : [],
    remaining_xray: {
      rules: Array.isArray(raw.remaining_xray?.rules)
        ? raw.remaining_xray.rules.map((r) => ({ ...createRule(r), target: normalizeTarget(r.target) }))
        : [],
      default_target: normalizeTarget(raw.remaining_xray?.default_target || { kind: 'main' }),
      outbound_order: Array.isArray(raw.remaining_xray?.outbound_order)
        ? [...raw.remaining_xray.outbound_order]
        : ['direct', 'block', 'main'],
    },
  };
}

/**
 * Default outbound display rank (per user A1 requirement):
 * 1. direct (直连)
 * 2. block (屏蔽)
 * 3. main (当前主节点)
 * 4. proxy nodes (in first-referenced order)
 * Respects user's saved outbound_order when present, inserting newly added
 * outbounds according to the default rank.
 */
export function buildOrderedOutbounds(rules, defaultTarget, savedOrder = [], nodes = [], currentNode = null) {
  const referenced = new Map(); // key -> { key, target, activeRuleIds[], pausedRuleIds[], isDefault }
  const ensure = (target) => {
    const t = normalizeTarget(target);
    const key = targetToKey(t);
    if (!referenced.has(key)) {
      referenced.set(key, {
        key,
        target: t,
        activeRuleIds: [],
        pausedRuleIds: [],
        isDefault: false,
      });
    }
    return referenced.get(key);
  };

  for (const r of rules) {
    const entry = ensure(r.target);
    if (r.enabled !== false) {
      entry.activeRuleIds.push(r.id);
    } else {
      entry.pausedRuleIds.push(r.id);
    }
  }
  const defEntry = ensure(defaultTarget);
  defEntry.isDefault = true;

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
      if (!savedIdx.has(k)) savedIdx.set(k, i);
    });
  }

  // Partition into saved keys (preserving user drag order) and newly discovered keys
  const ordered = [];
  const inSaved = keys.filter((k) => savedIdx.has(k)).sort((a, b) => savedIdx.get(a) - savedIdx.get(b));
  const notInSaved = keys.filter((k) => !savedIdx.has(k)).sort((a, b) => defaultRank(a) - defaultRank(b));

  // If savedOrder only has defaults or is empty, sort everything by defaultRank cleanly
  if (inSaved.length === 0) {
    ordered.push(...notInSaved);
  } else {
    // Insert direct/block at top if not yet in savedOrder, proxy nodes at end
    const headNew = notInSaved.filter((k) => defaultRank(k) <= 1);
    const tailNew = notInSaved.filter((k) => defaultRank(k) > 1);
    ordered.push(...headNew, ...inSaved, ...tailNew);
  }

  let proxyColorIdx = 0;
  return ordered.map((key) => {
    const info = referenced.get(key);
    let label = '未知节点';
    let subLabel = '';
    let kind = info.target.kind;
    let statsTag = '';
    let color = { stroke: '#38bdf8', soft: 'rgba(56,189,248,0.14)', border: 'rgba(56,189,248,0.42)', text: '#7dd3fc' };
    let cfgErr = '';

    if (kind === 'direct') {
      label = '直连';
      subLabel = 'DIRECT';
      statsTag = 'direct';
      color = { stroke: '#34d399', soft: 'rgba(52,211,153,0.14)', border: 'rgba(52,211,153,0.44)', text: '#6ee7b7' };
    } else if (kind === 'block') {
      label = '屏蔽';
      subLabel = 'BLOCK';
      statsTag = 'block';
      color = { stroke: '#fb7185', soft: 'rgba(251,113,133,0.14)', border: 'rgba(251,113,133,0.44)', text: '#fda4af' };
    } else if (kind === 'main') {
      label = currentNode?.name ? `${currentNode.name}` : '当前主节点';
      subLabel = '主节点';
      statsTag = currentNode?.id ? `proxy${currentNode.id}` : 'proxy';
      color = OUTBOUND_PALETTE[proxyColorIdx % OUTBOUND_PALETTE.length];
      proxyColorIdx++;
    } else if (kind === 'node') {
      const node = nodes.find((n) => String(n.id) === String(info.target.node_id)) ||
        (info.target.identity ? nodes.find((n) => n.identity && n.identity === info.target.identity) : null);
      if (node) {
        label = node.name;
        subLabel = node.group || node.typeName || `节点 #${node.id}`;
        statsTag = `proxy${node.id}`;
        cfgErr = node.cfgErr || '';
      } else {
        label = `节点 #${info.target.node_id} (已失效)`;
        subLabel = '请重新选择';
        statsTag = `proxy${info.target.node_id}`;
        cfgErr = '节点不存在';
      }
      color = OUTBOUND_PALETTE[proxyColorIdx % OUTBOUND_PALETTE.length];
      proxyColorIdx++;
    }

    return {
      ...info,
      kind,
      label,
      subLabel,
      statsTag,
      color,
      cfgErr,
    };
  });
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
    if (p && p.name !== rule.name) chips.push(p.name);
  } else if (rule.match_type === 'custom') {
    const dCount = rule.custom_domains?.length || 0;
    const iCount = rule.custom_ips?.length || 0;
    if (dCount && iCount) chips.push(`${dCount}域+${iCount}IP`);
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

export function buildXrayRulePreview(rule, sourceIp = '', currentNode = null) {
  const out = { type: 'field' };
  if (sourceIp) out.source = [sourceIp];
  if (rule.match_type === 'preset' && rule.preset_id) {
    out.domain = [`ext:geosite.dat:${rule.preset_id}`];
  } else if (rule.match_type === 'protocol' && rule.protocol?.length) {
    out.protocol = [...rule.protocol];
  } else if (rule.match_type === 'custom') {
    if (rule.custom_domains?.length) out.domain = [...rule.custom_domains];
    if (rule.custom_ips?.length) out.ip = [...rule.custom_ips];
  }
  if (rule.network) out.network = rule.network;
  if (rule.port) out.port = rule.port;

  const t = normalizeTarget(rule.target);
  if (t.kind === 'direct') out.outboundTag = 'direct';
  else if (t.kind === 'block') out.outboundTag = 'block';
  else if (t.kind === 'main') out.outboundTag = currentNode?.id ? `proxy${currentNode.id}` : 'proxy';
  else out.outboundTag = `proxy${t.node_id}`;
  return out;
}

export function isValidIpv4OrCidr(str) {
  const s = String(str || '').trim();
  const [ip, mask] = s.split('/');
  if (s.split('/').length > 2) return false;
  const parts = ip.split('.');
  if (parts.length !== 4) return false;
  for (const p of parts) {
    if (!/^(0|[1-9][0-9]{0,2})$/.test(p) || Number(p) > 255) return false;
  }
  if (mask !== undefined) {
    if (!/^[0-9]+$/.test(mask)) return false;
    const m = Number(mask);
    if (m < 1 || m > 32) return false;
  }
  return true;
}

export function isValidMac(str) {
  return /^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$/.test(String(str || '').trim());
}

export function isValidPortExpr(str) {
  const s = String(str || '').trim();
  if (!s) return true;
  const segs = s.split(',');
  for (const seg of segs) {
    const t = seg.trim();
    if (/^[0-9]+$/.test(t)) {
      const p = Number(t);
      if (p < 1 || p > 65535) return false;
    } else if (/^[0-9]+-[0-9]+$/.test(t)) {
      const [a, b] = t.split('-').map(Number);
      if (a < 1 || b > 65535 || a > b) return false;
    } else {
      return false;
    }
  }
  return true;
}

/**
 * Lightweight client-side Traffic Tracer to simulate how a packet/request flows through
 * kernel_cards -> gate -> xray_cards -> remaining_xray.
 */
export function traceTraffic(profiles, query, { mainMode, presets = [], nodes = [], currentNode = null }) {
  const srcIp = String(query.ip || '').trim();
  const srcMac = String(query.mac || '').trim().toUpperCase();
  const proto = String(query.protocol || '').trim().toLowerCase();
  const domain = String(query.domain || '').trim().toLowerCase();
  const network = String(query.network || 'tcp').toLowerCase();
  const port = Number(query.port || 443);

  const steps = [];
  const resolveTargetLabel = (t) => {
    const nt = normalizeTarget(t);
    if (nt.kind === 'direct') return '直连 (direct)';
    if (nt.kind === 'block') return '屏蔽 (block)';
    if (nt.kind === 'main') return `主节点 · ${currentNode?.name || '默认'}`;
    const n = nodes.find((x) => String(x.id) === String(nt.node_id));
    return n ? n.name : `节点 #${nt.node_id}`;
  };

  // 1. Check kernel cards first (always highest priority)
  for (const kc of profiles.kernel_cards) {
    if (kc.enabled === false) continue;
    const ipHit = kc.ip && srcIp && kc.ip === srcIp;
    const macHit = kc.mac && srcMac && kc.mac.toUpperCase() === srcMac;
    let matched = false;
    if (kc.match_mode === 'ip') matched = Boolean(ipHit);
    else if (kc.match_mode === 'mac') matched = Boolean(macHit);
    else if (kc.match_mode === 'ip_mac') matched = Boolean(ipHit && macHit);
    if (!matched) continue;

    steps.push(`命中内核直控卡【${kc.name || kc.ip || kc.mac}】（${MATCH_MODE_LABELS[kc.match_mode]}）`);
    if (kc.mode === 0) {
      steps.push('iptables 直接放行 → 不进入代理内核');
      return { cardId: kc.id, cardType: 'kernel', ruleId: null, outboundLabel: '直连（内核直通）', steps };
    }
    if (network === 'udp' && port === 443 && kc.quic_block) {
      steps.push('入口闸门拦截 UDP 443 (QUIC) → 浏览器自动回退 TCP');
      return { cardId: kc.id, cardType: 'kernel', ruleId: null, outboundLabel: '屏蔽 QUIC (REJECT)', steps };
    }
    if (network === 'udp' && !kc.udp) {
      steps.push('UDP 未进入代理 → iptables 直连放行');
      return { cardId: kc.id, cardType: 'kernel', ruleId: null, outboundLabel: '直连（UDP 未代理）', steps };
    }
    if (mainMode !== 7 || kc.mode !== 7) {
      steps.push(`按内核模式【${MODE_LABELS[kc.mode] || kc.mode}】处理`);
      return { cardId: kc.id, cardType: 'kernel', ruleId: null, outboundLabel: `${MODE_LABELS[kc.mode]} → ${currentNode?.name || '主节点'}`, steps };
    }
    if (kc.outbound_policy === 'pin_main' && kc.match_mode !== 'mac') {
      steps.push('已选「固定主节点」→ 直接路由至主节点');
      return { cardId: kc.id, cardType: 'kernel', ruleId: null, outboundLabel: resolveTargetLabel({ kind: 'main' }), steps };
    }
    steps.push('放行进入 Xray，跟随下方「剩余主机」分流规则');
    break;
  }

  if (mainMode !== 7) {
    steps.push(`当前主模式为【${MODE_LABELS[mainMode] || mainMode}】，按底部默认主机规则处理`);
    return { cardId: 'default_kernel', cardType: 'kernel', ruleId: null, outboundLabel: `${MODE_LABELS[mainMode]} → ${currentNode?.name || '主节点'}`, steps };
  }

  // 2. Match Xray device cards
  const matchRule = (r) => {
    if (r.enabled === false) return false;
    if (r.network === 'tcp' && network !== 'tcp') return false;
    if (r.network === 'udp' && network !== 'udp') return false;
    if (r.port) {
      const hitPort = r.port.split(',').some((seg) => {
        const s = seg.trim();
        if (s.includes('-')) {
          const [a, b] = s.split('-').map(Number);
          return port >= a && port <= b;
        }
        return Number(s) === port;
      });
      if (!hitPort) return false;
    }
    if (r.match_type === 'any') return true;
    if (r.match_type === 'protocol') {
      return proto && Array.isArray(r.protocol) && r.protocol.includes(proto);
    }
    if (r.match_type === 'custom') {
      return Boolean(domain && (r.custom_domains || []).some((d) => domain === d || domain.endsWith(`.${d}`)));
    }
    if (r.match_type === 'preset') {
      const p = presets.find((x) => x.id === r.preset_id);
      if (!p || !domain) return false;
      const sample = (p.sampleDomains || []).some((d) => domain === d || domain.endsWith(`.${d}`));
      return sample || domain.includes(String(r.preset_id).toLowerCase());
    }
    return false;
  };

  let matchedXray = null;
  for (const xc of profiles.xray_cards) {
    if (xc.enabled === false) continue;
    if (xc.ip && srcIp && xc.ip === srcIp) {
      matchedXray = xc;
      break;
    }
  }

  const targetBlock = matchedXray
    ? { id: matchedXray.id, name: matchedXray.name || matchedXray.ip, gate: matchedXray.gate, rules: matchedXray.rules, default_target: matchedXray.default_target }
    : { id: 'remaining_xray', name: profiles.xray_cards.length ? '剩余主机' : '全部主机', gate: profiles.default_gate, rules: profiles.remaining_xray.rules, default_target: profiles.remaining_xray.default_target };

  steps.push(`进入 Xray 卡片【${targetBlock.name}】`);
  if (network === 'udp' && port === 443 && targetBlock.gate.quic_block) {
    steps.push('入口闸门拦截 UDP 443 (QUIC)');
    return { cardId: targetBlock.id, cardType: 'xray', ruleId: null, outboundLabel: '屏蔽 QUIC (REJECT)', steps };
  }
  if (network === 'udp' && !targetBlock.gate.udp) {
    steps.push('入口闸门未放行 UDP → 直连放行');
    return { cardId: targetBlock.id, cardType: 'xray', ruleId: null, outboundLabel: '直连（UDP 未进 Xray）', steps };
  }

  for (const r of targetBlock.rules) {
    if (matchRule(r)) {
      steps.push(`命中规则【${r.name}】→ ${resolveTargetLabel(r.target)}`);
      return { cardId: targetBlock.id, cardType: 'xray', ruleId: r.id, outboundLabel: resolveTargetLabel(r.target), steps };
    }
  }

  steps.push(`未命中细化规则，走卡片兜底 → ${resolveTargetLabel(targetBlock.default_target)}`);
  return { cardId: targetBlock.id, cardType: 'xray', ruleId: '__default__', outboundLabel: resolveTargetLabel(targetBlock.default_target), steps };
}
