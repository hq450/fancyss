// Domestic (CN) local-node external tagging helpers (ss_basic_cn_nodes).
// Format: comma-separated "<id>:<identity_primary>_<identity_secondary>".
// Only local (non-subscribe) nodes are eligible; resolution strictly verifies
// identity (never matching on bare node ID alone).

const CN_ENTRY_RE = /^([1-9][0-9]*):([0-9a-fA-F]{4,32})_([0-9a-fA-F]{4,32})$/;
const CN_IDENT_RE = /^([0-9a-fA-F]{4,32})_([0-9a-fA-F]{4,32})$/;

function splitIdentityParts(node) {
  const full = String(node?.identity || node?._identity || '').trim();
  let primary = String(node?.identityPrimary || node?._identity_primary || '').trim();
  let secondary = String(node?.identitySecondary || node?._identity_secondary || '').trim();
  if ((!primary || !secondary) && CN_IDENT_RE.test(full)) {
    const m = full.match(CN_IDENT_RE);
    if (m) {
      if (!primary) primary = m[1];
      if (!secondary) secondary = m[2];
    }
  }
  const normalizedFull = primary && secondary ? `${primary}_${secondary}` : (CN_IDENT_RE.test(full) ? full : '');
  return { full: normalizedFull, primary, secondary };
}

export function isNonEmptyAirportKey(v) {
  const s = String(v == null ? '' : v).trim().toLowerCase();
  return Boolean(s && s !== 'local' && s !== 'sub');
}

export function isLocalNodeMeta(raw) {
  if (!raw || typeof raw !== 'object') return false;
  if (raw.isSubscribe === true) return false;
  const src = String(raw._source || '').trim().toLowerCase();
  if (src === 'subscribe') return false;
  if (String(raw._profile_id || '').trim()) return false;
  if (isNonEmptyAirportKey(raw._airport_identity)) return false;
  if (isNonEmptyAirportKey(raw._source_scope)) return false;
  if (String(raw._source_url_hash || '').trim()) return false;
  const grp = String(raw.group || '').trim();
  if (grp && grp !== '本地节点' && grp !== '手动节点') return false;
  return true;
}

export function parseCnNodeEntries(raw) {
  const text = String(raw == null ? '' : raw).replace(/\s+/g, '');
  if (!text) return [];
  const out = [];
  const seen = new Set();
  for (const part of text.split(',')) {
    if (!part) continue;
    const m = part.match(CN_ENTRY_RE);
    if (!m) continue;
    const key = `${m[1]}:${m[2]}_${m[3]}`;
    if (seen.has(key)) continue;
    seen.add(key);
    out.push({
      id: m[1],
      primary: m[2],
      secondary: m[3],
      identity: `${m[2]}_${m[3]}`,
    });
  }
  return out;
}

export function resolveCnNodeIds(raw, localNodes) {
  const entries = parseCnNodeEntries(raw);
  const result = new Set();
  if (!entries.length || !Array.isArray(localNodes) || !localNodes.length) return result;

  const byId = new Map();
  const byIdent = new Map();
  const byPri = new Map();
  const bySec = new Map();

  for (const n of localNodes) {
    if (!n || n.isSubscribe === true) continue;
    const id = String(n.id || n._id || '').trim();
    if (!/^[1-9][0-9]*$/.test(id)) continue;
    const parts = splitIdentityParts(n);
    const rec = { id, ...parts };
    byId.set(id, rec);
    if (parts.full) {
      if (!byIdent.has(parts.full)) byIdent.set(parts.full, []);
      byIdent.get(parts.full).push(id);
    }
    if (parts.primary) {
      if (!byPri.has(parts.primary)) byPri.set(parts.primary, []);
      byPri.get(parts.primary).push(id);
    }
    if (parts.secondary) {
      if (!bySec.has(parts.secondary)) bySec.set(parts.secondary, []);
      bySec.get(parts.secondary).push(id);
    }
  }

  for (const e of entries) {
    const ihits = byIdent.get(e.identity) || [];
    if (ihits.length === 1) {
      result.add(ihits[0]);
      continue;
    }
    if (ihits.length > 1 && ihits.includes(e.id)) {
      result.add(e.id);
      continue;
    }
    const sameId = byId.get(e.id);
    if (sameId && ((sameId.primary && sameId.primary === e.primary) || (sameId.secondary && sameId.secondary === e.secondary))) {
      result.add(e.id);
      continue;
    }
    const phits = byPri.get(e.primary) || [];
    if (phits.length === 1) {
      result.add(phits[0]);
      continue;
    }
    const shits = bySec.get(e.secondary) || [];
    if (shits.length === 1) {
      result.add(shits[0]);
    }
  }

  return result;
}

export function serializeCnNodeSelection(selectedIds, localNodes) {
  const picked = new Set(Array.from(selectedIds || [], (x) => String(x || '').trim()).filter(Boolean));
  if (!picked.size || !Array.isArray(localNodes) || !localNodes.length) return '';
  const entries = [];
  const seen = new Set();
  for (const n of localNodes) {
    if (!n || n.isSubscribe === true) continue;
    const id = String(n.id || n._id || '').trim();
    if (!picked.has(id) || !/^[1-9][0-9]*$/.test(id)) continue;
    const parts = splitIdentityParts(n);
    if (!parts.full) continue;
    const entry = `${id}:${parts.full}`;
    if (seen.has(entry)) continue;
    seen.add(entry);
    entries.push(entry);
  }
  return entries.join(',');
}
