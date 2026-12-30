import {
  DEFAULT_GROUP_PROBE,
  createNodeGroup,
  evaluateGroupMembers,
  getGroupMemberCap,
  isNodeEligibleForGroup,
  sanitizeSingleLineText,
  truncateSingleLineText,
  uid,
  validateCustomDomainLines,
  validateCustomIpLines,
} from './schema.js';

function stripQuotes(raw) {
  const s = String(raw || '').trim();
  if ((s.startsWith('"') && s.endsWith('"')) || (s.startsWith("'") && s.endsWith("'"))) {
    return s.slice(1, -1).trim();
  }
  return s;
}

function stripInlineComment(line) {
  let quote = '';
  for (let i = 0; i < line.length; i++) {
    const ch = line[i];
    if (quote) {
      if (ch === '\\' && quote === '"') { i++; continue; }
      if (ch === quote) quote = '';
    } else if (ch === '"' || ch === "'") {
      quote = ch;
    } else if (ch === '#' && (i === 0 || /\s/.test(line[i - 1]))) {
      return line.slice(0, i).trimEnd();
    }
  }
  return line;
}

function normalizeClashRegex(raw) {
  let s = stripQuotes(raw);
  // fancyss POSIX ERE matcher is always case-insensitive (REG_ICASE); strip leading (?i)
  s = s.replace(/^\(\?i\)/, '');
  // Convert simple non-capturing groups (?:...) to (...) for POSIX ERE compatibility
  s = s.replace(/\(\?:/g, '(');
  return s.trim();
}

function isLikelyCidrOrIp(s) {
  return /^(?:\d{1,3}\.){3}\d{1,3}(?:\/\d{1,2})?$/.test(s) || /^[0-9a-fA-F:]+:[0-9a-fA-F:]*(?:\/\d{1,3})?$/.test(s);
}

/**
 * Parse Clash rule-provider YAML (`payload:`), Clash `rules:` section, or plain rule lines
 * into fancyss custom preset domains + IP/CIDRs.
 */
export function parseClashRuleSnippet(rawText) {
  const lines = String(rawText || '').split(/\r?\n/);
  const domainSet = new Set();
  const ipSet = new Set();
  const skipped = [];
  let inRulesSection = false;
  let sawSectionHeader = false;

  for (let idx = 0; idx < lines.length; idx++) {
    const lineNo = idx + 1;
    const cleaned = stripInlineComment(lines[idx]).trim();
    if (!cleaned) continue;

    // Handle YAML top-level section headers
    const rawLine = stripInlineComment(lines[idx]);
    const indent = rawLine.search(/\S/);
    if (indent === 0 && /^(payload|rules)\s*:\s*$/i.test(cleaned)) {
      inRulesSection = true;
      sawSectionHeader = true;
      continue;
    }
    if (indent === 0 && /^[a-zA-Z0-9_-]+\s*:\s*/.test(cleaned) && !cleaned.startsWith('-') && !/^(domain|full|keyword|regexp):/i.test(cleaned)) {
      // Another YAML top-level key like `proxy-groups:` or `proxies:` ends payload/rules
      if (sawSectionHeader) inRulesSection = false;
      continue;
    }
    if (sawSectionHeader && !inRulesSection) continue;

    let item = cleaned;
    if (item.startsWith('-')) {
      item = item.slice(1).trim();
    }
    item = stripQuotes(item);
    if (!item) continue;

    // 1. Already in fancyss syntax (domain:/full:/keyword:/regexp:)
    if (/^(domain|full|keyword|regexp):/i.test(item)) {
      const check = validateCustomDomainLines(item);
      if (check.ok && check.items.length) domainSet.add(check.items[0]);
      else skipped.push({ line: lineNo, raw: item, reason: check.errors?.[0]?.reason || '无效域名规则' });
      continue;
    }

    // 2. Clash structured directive: TYPE,VALUE[,POLICY][,no-resolve]
    const commaIdx = item.indexOf(',');
    if (commaIdx > 0) {
      const kind = item.slice(0, commaIdx).trim().toUpperCase();
      const rest = item.slice(commaIdx + 1);
      // For DOMAIN-REGEX the regex itself may contain commas; take everything before known trailing policy if present
      if (kind === 'DOMAIN-REGEX') {
        const val = rest.replace(/,(?:DIRECT|REJECT|PROXY|PASS|MATCH|no-resolve)$/i, '').trim();
        const norm = normalizeClashRegex(val);
        if (norm) {
          const entry = `regexp:${norm}`;
          const check = validateCustomDomainLines(entry);
          if (check.ok && check.items.length) domainSet.add(check.items[0]);
          else skipped.push({ line: lineNo, raw: item, reason: check.errors?.[0]?.reason || '无效正则' });
        } else {
          skipped.push({ line: lineNo, raw: item, reason: '空的正则表达式' });
        }
        continue;
      }

      const parts = rest.split(',').map((s) => s.trim());
      const val = stripQuotes(parts[0] || '');
      if (kind === 'DOMAIN') {
        const entry = `full:${val}`;
        const check = validateCustomDomainLines(entry);
        if (check.ok && check.items.length) domainSet.add(check.items[0]);
        else skipped.push({ line: lineNo, raw: item, reason: check.errors?.[0]?.reason || '无效精确域名' });
      } else if (kind === 'DOMAIN-SUFFIX') {
        const entry = `domain:${val.replace(/^\+\.?|^\./, '')}`;
        const check = validateCustomDomainLines(entry);
        if (check.ok && check.items.length) domainSet.add(check.items[0]);
        else skipped.push({ line: lineNo, raw: item, reason: check.errors?.[0]?.reason || '无效域名后缀' });
      } else if (kind === 'DOMAIN-KEYWORD') {
        const entry = `keyword:${val}`;
        const check = validateCustomDomainLines(entry);
        if (check.ok && check.items.length) domainSet.add(check.items[0]);
        else skipped.push({ line: lineNo, raw: item, reason: check.errors?.[0]?.reason || '无效关键词' });
      } else if (kind === 'IP-CIDR' || kind === 'IP-CIDR6') {
        const check = validateCustomIpLines(val);
        if (check.ok && check.items.length) ipSet.add(check.items[0]);
        else skipped.push({ line: lineNo, raw: item, reason: check.errors?.[0]?.reason || '无效 CIDR' });
      } else {
        skipped.push({ line: lineNo, raw: item, reason: `不支持的 Clash 指令 ${kind}` });
      }
      continue;
    }

    // 3. Clash rule-provider domain/ipcidr bare entries (`+.example.com`, `.example.com`, `example.com`, `1.2.3.0/24`)
    if (isLikelyCidrOrIp(item)) {
      const check = validateCustomIpLines(item);
      if (check.ok && check.items.length) ipSet.add(check.items[0]);
      else skipped.push({ line: lineNo, raw: item, reason: check.errors?.[0]?.reason || '无效 IP/CIDR' });
      continue;
    }

    if (item.startsWith('+.') || item.startsWith('.')) {
      const entry = `domain:${item.replace(/^\+\.?|^\./, '')}`;
      const check = validateCustomDomainLines(entry);
      if (check.ok && check.items.length) domainSet.add(check.items[0]);
      else skipped.push({ line: lineNo, raw: item, reason: check.errors?.[0]?.reason || '无效通配域名' });
      continue;
    }

    if (/^[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+$/.test(item)) {
      const entry = `full:${item}`;
      const check = validateCustomDomainLines(entry);
      if (check.ok && check.items.length) domainSet.add(check.items[0]);
      else skipped.push({ line: lineNo, raw: item, reason: check.errors?.[0]?.reason || '无效域名' });
      continue;
    }

    skipped.push({ line: lineNo, raw: item, reason: '无法识别的规则行' });
  }

  return {
    domains: [...domainSet],
    ips: [...ipSet],
    skipped,
  };
}

function parseFlowObject(text) {
  const inner = text.trim().replace(/^\{/, '').replace(/\}$/, '').trim();
  const obj = {};
  let i = 0;
  const len = inner.length;
  function skipWs() {
    while (i < len && /[\s,]/.test(inner[i])) i++;
  }
  while (i < len) {
    skipWs();
    if (i >= len) break;
    const keyStart = i;
    while (i < len && inner[i] !== ':' && inner[i] !== ',') i++;
    const key = stripQuotes(inner.slice(keyStart, i).trim());
    if (i >= len || inner[i] !== ':') break;
    i++; // skip ':'
    while (i < len && /\s/.test(inner[i])) i++;
    if (i >= len) break;
    let val;
    if (inner[i] === '[') {
      const arrStart = i + 1;
      let depth = 1;
      let q = '';
      i++;
      while (i < len && depth > 0) {
        const c = inner[i];
        if (q) { if (c === '\\' && q === '"') i++; else if (c === q) q = ''; }
        else if (c === '"' || c === "'") q = c;
        else if (c === '[') depth++;
        else if (c === ']') depth--;
        i++;
      }
      const rawArr = inner.slice(arrStart, i - 1);
      val = splitFlowList(rawArr).map(stripQuotes).filter(Boolean);
    } else if (inner[i] === '"' || inner[i] === "'") {
      const q = inner[i++];
      const sStart = i;
      while (i < len) {
        if (inner[i] === '\\' && q === '"') { i += 2; continue; }
        if (inner[i] === q) break;
        i++;
      }
      val = inner.slice(sStart, i);
      if (i < len) i++;
    } else {
      const vStart = i;
      while (i < len && inner[i] !== ',') i++;
      val = inner.slice(vStart, i).trim();
    }
    if (key) obj[key] = val;
  }
  return obj;
}

function splitFlowList(raw) {
  const out = [];
  let cur = '';
  let q = '';
  for (let i = 0; i < raw.length; i++) {
    const c = raw[i];
    if (q) {
      if (c === '\\' && q === '"') { cur += raw[++i] || ''; continue; }
      if (c === q) { q = ''; cur += c; }
      else cur += c;
    } else if (c === '"' || c === "'") {
      q = c;
      cur += c;
    } else if (c === ',') {
      if (cur.trim()) out.push(cur.trim());
      cur = '';
    } else {
      cur += c;
    }
  }
  if (cur.trim()) out.push(cur.trim());
  return out;
}

function parseRawYamlGroupObjects(rawText) {
  const lines = String(rawText || '').split(/\r?\n/);
  const items = [];
  let inSection = false;
  let sawTopHeader = false;
  let current = null;
  let listField = null;
  let baseIndent = -1;

  const pushCurrent = () => {
    if (current && (current.name || current.type)) items.push(current);
    current = null;
    listField = null;
  };

  for (let idx = 0; idx < lines.length; idx++) {
    const raw = stripInlineComment(lines[idx]);
    const trimmed = raw.trim();
    if (!trimmed) continue;
    const indent = raw.search(/\S/);

    if (indent === 0 && /^proxy-groups\s*:\s*$/i.test(trimmed)) {
      inSection = true;
      sawTopHeader = true;
      continue;
    }
    if (indent === 0 && /^[a-zA-Z0-9_-]+\s*:/.test(trimmed) && !trimmed.startsWith('-')) {
      if (sawTopHeader) {
        pushCurrent();
        inSection = false;
      }
      continue;
    }
    if (sawTopHeader && !inSection) continue;

    // New list item at group level
    if (trimmed.startsWith('-') && (baseIndent < 0 || indent <= baseIndent)) {
      pushCurrent();
      baseIndent = indent;
      const afterDash = trimmed.slice(1).trim();
      if (afterDash.startsWith('{') && afterDash.endsWith('}')) {
        items.push(parseFlowObject(afterDash));
        continue;
      }
      current = {};
      if (afterDash) {
        const kv = afterDash.match(/^([a-zA-Z0-9_-]+)\s*:\s*(.*)$/);
        if (kv) assignField(current, kv[1], kv[2]);
      }
      continue;
    }

    if (!current) continue;

    // Nested list item under current listField (e.g. proxies: \n - nodeA)
    if (trimmed.startsWith('-') && listField) {
      const val = stripQuotes(trimmed.slice(1).trim());
      if (val) {
        if (!Array.isArray(current[listField])) current[listField] = [];
        current[listField].push(val);
      }
      continue;
    }

    const kv = trimmed.match(/^([a-zA-Z0-9_-]+)\s*:\s*(.*)$/);
    if (kv) {
      const key = kv[1];
      const val = kv[2].trim();
      if (!val) {
        current[key] = [];
        listField = key;
      } else {
        listField = null;
        assignField(current, key, val);
      }
    }
  }
  pushCurrent();
  return items;
}

function assignField(obj, key, rawVal) {
  const v = String(rawVal || '').trim();
  if (v.startsWith('[') && v.endsWith(']')) {
    obj[key] = splitFlowList(v.slice(1, -1)).map(stripQuotes).filter(Boolean);
  } else {
    obj[key] = stripQuotes(v);
  }
}

const PSEUDO_PROXIES = new Set(['DIRECT', 'REJECT', 'REJECT-DROP', 'PASS', 'COMPATIBLE']);

/**
 * Parse Clash YAML `proxy-groups:` snippet into fancyss Node Groups ready for import.
 */
export function parseClashProxyGroups(rawText, existingNodes = [], options = {}) {
  const rawObjects = parseRawYamlGroupObjects(rawText);
  const nodeByName = new Map();
  for (const n of existingNodes || []) {
    if (n?.name) nodeByName.set(String(n.name).trim(), n);
  }
  const groupNames = new Set(rawObjects.map((o) => String(o.name || '').trim()).filter(Boolean));
  const groups = [];
  const skipped = [];

  for (const raw of rawObjects) {
    const name = String(raw.name || '').trim();
    const clashType = String(raw.type || '').trim().toLowerCase();
    if (!name) {
      skipped.push({ name: '(未命名)', reason: '缺少分组名称 name' });
      continue;
    }

    let strategy = '';
    const notes = [];
    if (clashType === 'url-test') {
      strategy = 'least_ping';
    } else if (clashType === 'fallback') {
      strategy = 'failover';
    } else if (clashType === 'load-balance') {
      strategy = 'round_robin';
    } else if (clashType === 'select') {
      strategy = 'manual';
      notes.push('Clash select 组已原生映射为「手动选择」虚拟节点（展开卡片即可一键热切成员）');
    } else {
      skipped.push({ name, reason: `暂不支持的 Clash 分组类型: ${clashType || '未知'}` });
      continue;
    }

    const includeRegex = normalizeClashRegex(raw.filter || '');
    const excludeRegex = normalizeClashRegex(raw['exclude-filter'] || '');
    const includeAll = String(raw['include-all'] || raw['include-all-proxies'] || '').toLowerCase() === 'true';
    const hasProvider = Array.isArray(raw.use) ? raw.use.length > 0 : Boolean(raw.use);

    const rawProxies = Array.isArray(raw.proxies) ? raw.proxies : [];
    const cap = getGroupMemberCap(strategy, options.limits);
    const matchedMembers = [];
    const seenIds = new Set();
    const unmatchedProxies = [];
    for (const pName of rawProxies) {
      const clean = String(pName || '').trim();
      if (!clean || PSEUDO_PROXIES.has(clean.toUpperCase()) || groupNames.has(clean)) continue;
      const found = nodeByName.get(clean);
      if (found) {
        const nid = String(found.id);
        if (!seenIds.has(nid) && matchedMembers.length < cap) {
          seenIds.add(nid);
          matchedMembers.push({
            node_id: nid,
            identity: sanitizeSingleLineText(found.identity || ''),
            label_snapshot: sanitizeSingleLineText(found.name || clean).trim(),
          });
        }
      } else {
        unmatchedProxies.push(clean);
      }
    }

    const useFilter = Boolean(includeRegex || excludeRegex || includeAll || hasProvider || (!matchedMembers.length && rawProxies.length === 0));
    let regexError = '';
    if (useFilter) {
      let incRe = null;
      let excRe = null;
      if (includeRegex) {
        try {
          incRe = new RegExp(includeRegex, 'i');
        } catch (e) {
          regexError = `包含正则语法错误：${e.message}`;
        }
      }
      if (!regexError && excludeRegex) {
        try {
          excRe = new RegExp(excludeRegex, 'i');
        } catch (e) {
          regexError = `排除正则语法错误：${e.message}`;
        }
      }
      if (!regexError) {
        for (const n of existingNodes || []) {
          if (matchedMembers.length >= cap) break;
          const nid = String(n?.id || '');
          if (!nid || seenIds.has(nid)) continue;
          if (!isNodeEligibleForGroup(n, options.capabilities)) continue;
          const nname = String(n.name || '');
          if (incRe && !incRe.test(nname)) continue;
          if (excRe && excRe.test(nname)) continue;
          seenIds.add(nid);
          matchedMembers.push({
            node_id: nid,
            identity: sanitizeSingleLineText(n.identity || ''),
            label_snapshot: sanitizeSingleLineText(nname).trim(),
          });
        }
      }
    }
    if (unmatchedProxies.length > 0 && !useFilter) {
      notes.push(`${unmatchedProxies.length} 个列表节点未在当前路由器目录中找到`);
    }

    const rawUrl = String(raw.url || '').trim();
    const probeUrl = /^https?:\/\//i.test(rawUrl) ? rawUrl : DEFAULT_GROUP_PROBE.url;
    const rawInterval = Number(raw.interval);
    const intervalSec = Number.isFinite(rawInterval) && rawInterval > 0
      ? Math.max(15, Math.min(600, Math.round(rawInterval)))
      : DEFAULT_GROUP_PROBE.interval_sec;
    const rawTimeout = Number(raw.timeout);
    const timeoutMs = Number.isFinite(rawTimeout) && rawTimeout > 0
      ? Math.max(500, Math.min(15000, Math.round(rawTimeout)))
      : DEFAULT_GROUP_PROBE.timeout_ms;

    const group = createNodeGroup({
      id: uid('grp'),
      name: truncateSingleLineText(name, 48).trim(),
      strategy,
      members: matchedMembers,
      selected_member: strategy === 'manual' && matchedMembers.length ? matchedMembers[0] : null,
      probe: {
        url: probeUrl,
        interval_sec: intervalSec,
        timeout_ms: timeoutMs,
        sampling: DEFAULT_GROUP_PROBE.sampling,
      },
      fallback_mode: 'first_member',
      fallback_target: null,
    });

    const evalRes = evaluateGroupMembers(group, existingNodes, options);
    groups.push({
      group,
      clashType,
      matchedCount: evalRes.validMembers.length,
      regexError,
      notes,
    });
  }

  return { groups, skipped };
}
