// Virtual node scheduling event log parser & human-readable formatter.
// Consumes bounded JSONL records emitted by Xray-core (/tmp/fancyss-vnode/events.jsonl).

export const VNODE_LOG_MODES = [
  {
    value: 0,
    label: '关闭',
    shortDesc: '停止写入，零 I/O',
    desc: '完全关闭虚拟节点调度日志，不写入任何事件（热生效，无需重启 Xray）。',
  },
  {
    value: 1,
    label: '标准',
    shortDesc: '仅切换与故障（默认）',
    desc: '记录出口初选、主动让位、竞争取代、慢轨故障转移、自动回切、断网预检、隔离解除与手动锁定；稳定时几乎零写入。',
  },
  {
    value: 2,
    label: '详细',
    shortDesc: '含冷却/容差未触发',
    desc: '在标准档基础上，额外记录冷却期拦截、容差保护未取代、高延迟保持及快轨休眠/唤醒（已自动节流防刷屏）。',
  },
];

export const VNODE_SWITCH_EVENTS = new Set([
  'init',
  'fast_yield',
  'compete',
  'failover',
  'failback',
  'fallback',
  'manual_lock',
  'manual_unlock',
]);

const EVENT_BADGE_MAP = {
  init: { label: '初始选定', tone: 'ok' },
  fast_yield: { label: '主动让位', tone: 'warn' },
  compete: { label: '竞争取代', tone: 'brand' },
  failover: { label: '故障转移', tone: 'warn' },
  failback: { label: '自动回切', tone: 'ok' },
  fallback: { label: '全挂兜底', tone: 'danger' },
  wan_down: { label: '断网保护', tone: 'danger' },
  wan_up: { label: '网络恢复', tone: 'ok' },
  quarantine_exit: { label: '解除隔离', tone: 'ok' },
  manual_lock: { label: '手动锁定', tone: 'purple' },
  manual_unlock: { label: '恢复自动', tone: 'brand' },
  probe_now: { label: '立即复测', tone: 'muted' },
  compete_cooldown: { label: '冷却拦截', tone: 'muted' },
  compete_tolerance: { label: '容差保护', tone: 'muted' },
  high_rtt_hold: { label: '高延迟保持', tone: 'muted' },
  fast_sleep: { label: '快轨休眠', tone: 'muted' },
  fast_wake: { label: '快轨唤醒', tone: 'muted' },
};

const SPECIAL_TAG_LABELS = {
  direct: 'Xray 直连 (DIRECT)',
  block: 'Xray 屏蔽 (BLOCK)',
  proxy_main: '系统主节点',
};

export function pad2(n) {
  return String(Math.max(0, Math.floor(Number(n) || 0))).padStart(2, '0');
}

export function formatVNodeTime(tsSec) {
  const sec = Number(tsSec) || 0;
  if (sec <= 0) return { full: '--', short: '--:--:--' };
  const d = new Date(sec * 1000);
  if (Number.isNaN(d.getTime())) return { full: '--', short: '--:--:--' };
  const y = d.getFullYear();
  const m = pad2(d.getMonth() + 1);
  const day = pad2(d.getDate());
  const hh = pad2(d.getHours());
  const mm = pad2(d.getMinutes());
  const ss = pad2(d.getSeconds());
  return {
    full: `${y}-${m}-${day} ${hh}:${mm}:${ss}`,
    short: `${hh}:${mm}:${ss}`,
  };
}

export function buildVNodeLogContext({ groups = [], nodes = [], nodesHost = null } = {}) {
  const balToGroup = new Map();
  const tagToNode = new Map();

  for (const [k, v] of Object.entries(SPECIAL_TAG_LABELS)) {
    tagToNode.set(k, v);
  }

  for (const n of Array.isArray(nodes) ? nodes : []) {
    if (!n || !n.id) continue;
    const tag = `proxy${String(n.id)}`;
    if (n.name) tagToNode.set(tag, String(n.name));
  }

  const hostSections = Array.isArray(nodesHost?.sections) ? nodesHost.sections : [];
  for (const sec of hostSections) {
    for (const hn of Array.isArray(sec?.nodes) ? sec.nodes : []) {
      if (!hn || !hn.id) continue;
      const tag = `proxy${String(hn.id)}`;
      if (!tagToNode.has(tag) && hn.name) {
        tagToNode.set(tag, String(hn.name));
      }
    }
  }

  for (const g of Array.isArray(groups) ? groups : []) {
    if (!g || !g.id) continue;
    const gid = String(g.id);
    const bal = gid.startsWith('bal_') ? gid : `bal_${gid}`;
    balToGroup.set(bal, {
      id: gid,
      bal,
      name: String(g.name || gid),
      strategy: String(g.strategy || ''),
    });
    for (const m of Array.isArray(g.members) ? g.members : []) {
      if (!m || !m.node_id) continue;
      const tag = `proxy${String(m.node_id)}`;
      if (!tagToNode.has(tag) && m.label_snapshot) {
        tagToNode.set(tag, String(m.label_snapshot));
      }
    }
  }

  return { balToGroup, tagToNode };
}

function resolveTagName(tag, ctx) {
  const raw = String(tag || '').trim();
  if (!raw) return '';
  if (ctx?.tagToNode?.has(raw)) return ctx.tagToNode.get(raw);
  if (/^proxy(\d+)$/.test(raw)) return `节点 #${raw.slice(5)}`;
  return raw;
}

function resolveGroupMeta(bal, ctx) {
  const raw = String(bal || '').trim();
  if (!raw || raw === '*') {
    return { id: '', bal: raw || '*', name: '全部虚拟节点', strategy: '' };
  }
  if (ctx?.balToGroup?.has(raw)) return ctx.balToGroup.get(raw);
  const stripped = raw.startsWith('bal_') ? raw.slice(4) : raw;
  return { id: stripped, bal: raw, name: stripped, strategy: '' };
}

function formatNodeMetricSummary(rtt, dev, fail, all, score, isLeastLoad) {
  const parts = [];
  if (Number(rtt) > 0) parts.push(`${Number(rtt)}ms`);
  if (isLeastLoad) {
    if (Number(dev) >= 0 && (Number(rtt) > 0 || Number(score) > 0)) {
      parts.push(`抖动 ${Number(dev)}ms`);
    }
    if (Number(all) > 0) {
      parts.push(`${Number(fail) || 0} 失败`);
    }
    if (Number(score) > 0) {
      parts.push(`得分 ${Number(score)}`);
    }
  }
  return parts.join('，');
}

export function formatVNodeEvent(raw, ctx, seq = 0) {
  if (!raw || typeof raw !== 'object' || !raw.ev) return null;
  const ev = String(raw.ev);
  const strat = String(raw.strat || '');
  const isLL = strat === 'leastload' || strat === 'least_load';
  const ts = Number(raw.ts) || 0;
  const { full: timeText, short: shortTime } = formatVNodeTime(ts);
  const grp = resolveGroupMeta(raw.bal, ctx);
  const badge = EVENT_BADGE_MAP[ev] || { label: ev, tone: 'muted' };

  const fromName = resolveTagName(raw.from, ctx);
  const toName = resolveTagName(raw.to, ctx);
  const candName = resolveTagName(raw.cand, ctx);

  const fromMeta = formatNodeMetricSummary(raw.fr, raw.fd, raw.ff, raw.fa, raw.fs, isLL);
  const toMeta = formatNodeMetricSummary(raw.tr, raw.td, raw.tf, raw.ta, raw.ts_s, isLL);

  let transitionText = '';
  let reasonText = '';

  switch (ev) {
    case 'init': {
      transitionText = toName ? `→ ${toName}` : '';
      reasonText = toMeta ? `初始选定主出口（${toMeta}）` : '初始选定主出口';
      break;
    }
    case 'fast_yield': {
      transitionText = fromName && toName ? `${fromName} → ${toName}` : (fromName || toName);
      const sub = String(raw.sub || 'c1');
      let trigger = '';
      if (sub === 'c1') {
        const cnt = Number(raw.cnt) || Number(raw.lim) || 3;
        trigger = `连续发生 ${cnt} 次故障`;
      } else if (sub === 'c2') {
        const win = Number(raw.win) || 15;
        const cnt = Number(raw.cnt) || 0;
        const lim = Number(raw.lim) || 4;
        trigger = `最近 ${win} 次中故障 ${cnt} 次，超阈值 ${lim} 次`;
      } else if (sub === 'c3') {
        const win = Number(raw.win) || 10;
        const avg = Number(raw.avg) || 0;
        const th = Number(raw.th) || 500;
        trigger = avg > 0 ? `最近 ${win} 次平均延迟 ${avg}ms，超阈值 ${th}ms` : '平均延迟持续偏高';
      } else {
        trigger = '主出口探测异常';
      }
      const nextPart = toName && toMeta ? `；接替出口 ${toName}（${toMeta}）` : '';
      reasonText = `主动让位（${trigger}${nextPart}）`;
      break;
    }
    case 'compete': {
      transitionText = fromName && toName ? `${fromName} → ${toName}` : (fromName || toName);
      const tol = Number(raw.tol) || 0;
      if (isLL && (Number(raw.ts_s) > 0 || Number(raw.fs) > 0)) {
        const diff = Math.max(0, (Number(raw.fs) || 0) - (Number(raw.ts_s) || 0));
        const tolTail = tol > 0 ? `，领先 ${diff} > 容差 ${tol}ms` : '';
        reasonText = `竞争取代（${toName} ${toMeta}；原 ${fromName} ${fromMeta}${tolTail}）`;
      } else if (Number(raw.tr) > 0 && Number(raw.fr) > 0) {
        const diff = Math.max(0, Number(raw.fr) - Number(raw.tr));
        const tolTail = tol > 0 ? `，快 ${diff}ms > 容差 ${tol}ms` : '';
        reasonText = `竞争取代（${toName} ${raw.tr}ms；原 ${fromName} ${raw.fr}ms${tolTail}）`;
      } else {
        reasonText = `竞争取代（${toName} 综合表现优于原出口 ${fromName}）`;
      }
      break;
    }
    case 'compete_cooldown': {
      transitionText = fromName ? `${fromName} → ${fromName}` : '';
      const rem = Number(raw.rem) || 0;
      const remPart = rem > 0 ? `剩余 ${rem}s` : '冷却期内';
      if (isLL && (Number(raw.ts_s) > 0 || Number(raw.fs) > 0)) {
        reasonText = `冷却期内，竞争取代未触发（${remPart}；候选 ${candName} ${toMeta} 优于当前 ${fromName} ${fromMeta}）`;
      } else if (Number(raw.tr) > 0 && Number(raw.fr) > 0) {
        reasonText = `冷却期内，竞争取代未触发（${remPart}；候选 ${candName} ${raw.tr}ms 快于当前 ${fromName} ${raw.fr}ms）`;
      } else {
        reasonText = `冷却期内，竞争取代未触发（${remPart}；候选 ${candName}）`;
      }
      break;
    }
    case 'compete_tolerance': {
      transitionText = fromName ? `${fromName} → ${fromName}` : '';
      const tol = Number(raw.tol) || 0;
      if (isLL && (Number(raw.ts_s) > 0 || Number(raw.fs) > 0)) {
        const diff = Math.max(0, (Number(raw.fs) || 0) - (Number(raw.ts_s) || 0));
        reasonText = `容差保护，竞争取代未触发（候选 ${candName} ${toMeta} 仅领先当前 ${fromName} ${fromMeta} 共 ${diff} ≤ 容差 ${tol}ms）`;
      } else if (Number(raw.tr) > 0 && Number(raw.fr) > 0) {
        const diff = Math.max(0, Number(raw.fr) - Number(raw.tr));
        reasonText = `容差保护，竞争取代未触发（候选 ${candName} ${raw.tr}ms 仅快于当前 ${fromName} ${raw.fr}ms 共 ${diff}ms ≤ 容差 ${tol}ms）`;
      } else {
        reasonText = `容差保护，竞争取代未触发（领先未超过容差 ${tol}ms）`;
      }
      break;
    }
    case 'failover': {
      transitionText = fromName && toName ? `${fromName} → ${toName}` : (toName || fromName);
      reasonText = `慢轨故障转移（原出口 ${fromName} 不可用，切至 ${toName}${toMeta ? ` · ${toMeta}` : ''}）`;
      break;
    }
    case 'failback': {
      transitionText = fromName && toName ? `${fromName} → ${toName}` : (toName || fromName);
      reasonText = `高顺位恢复自动回切（${toName} 通过慢轨健康复检${toMeta ? ` · ${toMeta}` : ''}）`;
      break;
    }
    case 'fallback': {
      transitionText = toName ? `→ ${toName}` : '';
      reasonText = `全组成员不可用，触发全挂兜底（回退至 ${toName || '兜底出口'}）`;
      break;
    }
    case 'wan_down': {
      transitionText = fromName || '';
      reasonText = `本地 WAN 断网预检失败，暂停主动让位保护当前出口${fromName ? ` ${fromName}` : ''}`;
      break;
    }
    case 'wan_up': {
      transitionText = fromName || '';
      reasonText = '本地 WAN 连通恢复，重新启用主动让位监测';
      break;
    }
    case 'quarantine_exit': {
      transitionText = fromName || '';
      const cnt = Number(raw.cnt) || 2;
      reasonText = `${fromName} 已通过慢轨健康复检（连续 ${cnt} 次连通），解除隔离重新参与竞争`;
      break;
    }
    case 'manual_lock': {
      const sub = String(raw.sub || '');
      const isSwitch = sub === 'switch' || (!sub && Boolean(fromName));
      transitionText = fromName && toName ? `${fromName} → ${toName}` : (toName ? `→ ${toName}` : '');
      if (isSwitch && fromName) {
        reasonText = `手动切换固定出口（${fromName} → ${toName}）`;
      } else if (fromName && fromName === toName) {
        reasonText = `手动锁定当前出口 ${toName}（暂停自动调度）`;
      } else if (fromName) {
        reasonText = `手动锁定出口至 ${toName}（原自动出口 ${fromName}，暂停自动调度）`;
      } else {
        reasonText = `手动锁定出口至 ${toName}（暂停自动调度）`;
      }
      break;
    }
    case 'manual_unlock': {
      const sub = String(raw.sub || '');
      if (toName) {
        transitionText = fromName ? `${fromName} → ${toName}` : `→ ${toName}`;
        const metricTail = toMeta ? `（${toMeta}）` : '';
        if (sub === 'fallback') {
          reasonText = `解除手动锁定${fromName ? `（原锁定 ${fromName}）` : ''}，恢复自动调度 → 全挂兜底 ${toName}`;
        } else {
          reasonText = `解除手动锁定${fromName ? `（原锁定 ${fromName}）` : ''}，恢复自动调度 → 自动选定 ${toName}${metricTail}`;
        }
      } else {
        transitionText = fromName ? `${fromName} → 自动调度` : '恢复自动调度';
        const multiTail = sub === 'multi' || strat === 'roundrobin' || strat === 'random' ? '（多出口均衡）' : '';
        reasonText = `解除手动锁定${fromName ? `（原锁定 ${fromName}）` : ''}，恢复自动调度${multiTail}`;
      }
      break;
    }
    case 'high_rtt_hold': {
      transitionText = fromName ? `${fromName} → ${fromName}` : '';
      const win = Number(raw.win) || 10;
      const avg = Number(raw.avg) || 0;
      const th = Number(raw.th) || 500;
      reasonText = avg > 0
        ? `高延迟未让位（最近 ${win} 次均延迟 ${avg}ms 超阈值 ${th}ms，但暂无更快的健康备用）`
        : `高延迟未让位（暂无更快的健康备用节点）`;
      break;
    }
    case 'fast_sleep': {
      transitionText = fromName || '';
      reasonText = `连续 10 分钟无代理流量，快轨进入节能休眠${fromName ? `（当前出口 ${fromName}）` : ''}`;
      break;
    }
    case 'fast_wake': {
      transitionText = fromName || '';
      reasonText = `检测到新代理流量，快轨已唤醒恢复监测${fromName ? `（当前出口 ${fromName}）` : ''}`;
      break;
    }
    case 'probe_now': {
      transitionText = '';
      reasonText = '手动触发「立即复测」，并行刷新全部成员最新延迟';
      break;
    }
    default: {
      transitionText = fromName && toName ? `${fromName} → ${toName}` : (toName || fromName);
      reasonText = ev;
      break;
    }
  }

  const transPrefix = transitionText ? ` ${transitionText}` : '';
  const plainLine = `【${timeText}】虚拟节点「${grp.name}」${transPrefix}，原因：${reasonText}`;

  return {
    id: `${ts}-${seq}-${ev}-${grp.bal}`,
    ts,
    timeText,
    shortTime,
    bal: grp.bal,
    groupId: grp.id,
    groupName: grp.name,
    strat,
    lvl: Number(raw.lvl) || 1,
    ev,
    badge,
    isSwitch: VNODE_SWITCH_EVENTS.has(ev),
    fromName,
    toName,
    candName,
    transitionText,
    reasonText,
    plainLine,
  };
}

export function parseVNodeLogText(rawText, ctx, { balancerTag = '', switchOnly = false, newestFirst = true } = {}) {
  const text = String(rawText || '').trim();
  if (!text) return [];
  const lines = text.split(/\r?\n/);
  const items = [];
  let seq = 0;
  for (const line of lines) {
    const trimmed = line.trim();
    if (!trimmed || trimmed[0] !== '{') continue;
    let obj;
    try {
      obj = JSON.parse(trimmed);
    } catch {
      continue;
    }
    if (balancerTag && obj.bal && obj.bal !== '*' && obj.bal !== balancerTag) {
      continue;
    }
    const item = formatVNodeEvent(obj, ctx, seq++);
    if (!item) continue;
    if (switchOnly && !item.isSwitch) continue;
    items.push(item);
  }
  if (newestFirst) items.reverse();
  return items;
}

export function vnodeEventsToPlainText(events = []) {
  return (Array.isArray(events) ? events : []).map((e) => e.plainLine).filter(Boolean).join('\n');
}
