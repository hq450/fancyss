// Keep this boundary in sync with tool/node-tool/src/shunt_presets.zig.
// The caller decodes the outer DBus JSON. Only domain_b64/ip_b64 are encoded
// here. Sample domains and addresses are never routing inputs.
const empty = Object.freeze([]);
const result = (status, domains = empty, ips = empty) =>
  Object.freeze({ status, domains: Object.freeze(domains), ips: Object.freeze(ips) });
const missing = result('missing');
const ambiguous = result('ambiguous');
const unsupported = result('unsupported');
const validId = s => typeof s === 'string' && /^[a-zA-Z0-9_-]+$/.test(s);
const has = (item, key) => Object.prototype.hasOwnProperty.call(item, key);

function decodeLines(text) {
  if (typeof text !== 'string' || !/^[A-Za-z0-9+/]*={0,2}$/.test(text)) return null;
  try {
    const bytes = atob(text);
    const encoded = btoa(bytes);
    if (text !== encoded && text !== encoded.replace(/=+$/, '')) return null;
    const decoder = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true });
    return decoder.decode(Uint8Array.from(bytes, c => c.charCodeAt(0))).split('\n');
  } catch {
    return null;
  }
}

// These are the legacy preset manager's formats, not free-form Xray rules.
const prefixes = [
  ['domain,', 'full:'], ['domain-suffix,', 'domain:'], ['domain-keyword,', 'keyword:'],
  ['full:', 'full:'], ['domain:', 'domain:'], ['keyword:', 'keyword:'],
];
function customDomain(line) {
  const [from, to] = prefixes.find(([prefix]) => line.startsWith(prefix)) || ['', 'domain:'];
  const value = line.slice(from.length).replace(/^[*.]+/, '');
  if (to === 'keyword:') return /^[a-z0-9._-]+$/.test(value) ? to + value : null;
  const parts = value.split('.');
  return parts.length > 1 && parts.every(p => /^[a-z0-9_-]{1,63}$/.test(p) && !p.startsWith('-') && !p.endsWith('-'))
    ? to + value : null;
}

function customIp(line) {
  const address = line.replace(/^ip-cidr:/, '');
  const [host, mask, extra] = address.split('/');
  if (extra !== undefined || (mask !== undefined && !/^\d+$/.test(mask))) return null;
  const bits = Number(mask);
  if (host.includes(':')) {
    if (!(bits >= 1 && bits <= 128) || host.includes(':::')) return null;
    const halves = host.split('::');
    const groups = halves.flatMap(s => s ? s.split(':') : []);
    if (halves.length > 2 || (halves.length === 1 ? groups.length !== 8 : groups.length >= 8)) return null;
    if (!groups.every(p => /^[a-f0-9]{1,4}$/.test(p))) return null;
  } else {
    if (mask !== undefined && !(bits >= 1 && bits <= 32)) return null;
    const parts = host.split('.');
    if (parts.length !== 4 || !parts.every(p => /^(0|[1-9]\d{0,2})$/.test(p) && Number(p) <= 255)) return null;
  }
  return address;
}

function parseList(items, builtin, ip) {
  if (!Array.isArray(items)) return null;
  const values = new Set();
  for (const entry of items) {
    if (typeof entry !== 'string' || /[\0\n]/.test(entry)) return null;
    if (builtin) {
      if (!(ip ? validId(entry) : /^[a-zA-Z0-9._@-]+$/.test(entry))) return null;
      values.add((ip ? 'geoip:' : 'geosite:') + entry);
    } else {
      const raw = entry.split('#', 1)[0];
      if (/[^\x20-\x7e\t\v\f\r]/.test(raw)) return null;
      const line = raw.trim();
      if (!line) continue;
      if (/[^\x20-\x7e]/.test(line)) return null;
      const token = (ip ? customIp : customDomain)(line.toLowerCase());
      if (!token) return null;
      values.add(token);
    }
  }
  return [...values];
}

function parseItem(item, custom) {
  if (item.extra && item.custom === true) {
    const get = (kind, refs) => {
      const digest = item.extra[kind];
      const tags = item.extra[refs] || [];
      if (!Array.isArray(tags) || tags.some(t => typeof t !== 'string' || !/^[A-Za-z0-9_.@-]+$/.test(t)) ||
          (digest !== '' && !/^[0-9a-f]{32}$/.test(digest))) return null;
      const values = tags.map(t => 'geo' + kind + ':' + t);
      if (digest) values.unshift('ext:geo' + kind + '_extra_' + digest.slice(0, 16) + '.dat:FSS');
      return values;
    };
    const names = get('site', 'siteRefs'), nets = get('ip', 'ipRefs');
    return names && nets && (names.length || nets.length) ? result('exact', names, nets) : unsupported;
  }
  for (const key of ['custom', 'customPreset']) {
    if (has(item, key) && typeof item[key] !== 'boolean') return unsupported;
  }
  const encoded = has(item, 'domain_b64') || has(item, 'ip_b64');
  custom = custom || encoded || item.custom === true || item.customPreset === true;
  if (custom && (item.custom === false || item.customPreset === false)) return unsupported;
  if (custom && (has(item, 'site') || has(item, 'ip'))) return unsupported;
  if ((!custom || encoded) && (has(item, 'domains') || has(item, 'ips'))) return unsupported;
  const read = (key, fallback) => has(item, key) ? item[key] : fallback;
  const domains = parseList(encoded ? decodeLines(read('domain_b64', '')) : read(custom ? 'domains' : 'site', []), !custom, false);
  const ips = parseList(encoded ? decodeLines(read('ip_b64', '')) : read(custom ? 'ips' : 'ip', []), !custom, true);
  return domains && ips && (domains.length || ips.length) ? result('exact', domains, ips) : unsupported;
}

export function createPresetCatalog(presets, customPresets = []) {
  const catalog = new Map();
  function add(items, custom) {
    if (!Array.isArray(items)) throw new TypeError('规则集目录必须是数组');
    for (const item of items) {
      if (!item || !validId(item.id)) throw new TypeError('规则集缺少有效 ID');
      catalog.set(item.id, catalog.has(item.id) ? ambiguous : parseItem(item, custom));
    }
  }
  add(presets, false);
  add(customPresets, true);
  return { resolve: id => catalog.get(id) || missing };
}
