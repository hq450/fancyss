// Run with Node 22 and an absolute path to a frozen webs/ tree. No DOM, router
// access or generated bundle is needed. Only case IDs and inputs are consumed.
import { readFileSync } from 'node:fs';
import { isAbsolute, join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { isDeepStrictEqual } from 'node:util';

const webs = process.argv[2];
if (!webs || !isAbsolute(webs)) throw new Error('usage: node preview.mjs /absolute/path/to/webs');
const moduleUrl = name => pathToFileURL(join(webs, 'src', 'shunt', name)).href;
const schema = await import(moduleUrl('schema.js'));
const { readLoadedProfiles, profileContent } = await import(moduleUrl('transaction.js'));
const read = name => JSON.parse(readFileSync(new URL(name + '.json', import.meta.url), 'utf8'));
const profiles = read('catalog/profiles');
const nodes = read('catalog/nodes');
const presets = read('catalog/presets');
const capabilities = read('catalog/capabilities');

// A case names a complete stored document. set can replace existing fields
// only. This catches misspelled keys instead of silently testing a default.
function rawProfile(input) {
  const p = structuredClone(profiles[input.profile]);
  if (!p) throw new Error('Unknown profile: ' + input.profile);
  for (const [path, value] of Object.entries(input.set || {})) {
    const parts = path.split('.');
    let parent = p;
    const last = parts.pop();
    for (const key of parts) {
      if (!Object.hasOwn(parent, key)) throw new Error('Unknown field: ' + path);
      parent = parent[key];
    }
    if (!Object.hasOwn(parent, last)) throw new Error('Unknown field: ' + path);
    parent[last] = structuredClone(value);
  }
  if (input.order) {
    const byId = new Map(p.devices.map(d => [d.id, d]));
    if (input.order.length !== p.devices.length || new Set(input.order).size !== p.devices.length ||
        input.order.some(id => !byId.has(id))) throw new Error('Order must be a permutation');
    p.devices = input.order.map(id => byId.get(id));
  }
  return p;
}

function context(input) {
  const caps = capabilities[input.capabilities || 'dual'];
  if (!caps) throw new Error('Unknown capabilities');
  return { mainMode: input.mainMode ?? 7, proxyIpv6: true, capabilities: caps, nodes, presets, currentNode: nodes[0] };
}

function load(input) {
  const p = rawProfile(input);
  const applied = input.applied ? rawProfile(input.applied) : p;
  return readLoadedProfiles({
    ok: true, status: 'ok', schemaVersion: p.version, profiles: p, appliedProfiles: applied,
    savedRev: p.rev, appliedRev: applied.rev, runtimeState: input.applied ? 'draft_pending' : 'applied',
    ...input.envelope,
  });
}

function migration({ saved, running }) {
  const summary = p => p.devices.map(d => [d.id, d.mode, d.enabled, d.ipv6_mode, d.outbound_policy].join(':')).join('|');
  const stable = p => isDeepStrictEqual(schema.normalizeProfiles(p), p);
  return {
    version: saved.version, savedRev: saved.rev, appliedRev: running.rev,
    saved: summary(saved), running: summary(running), fallback: saved.default_acl_mode,
    oldArrays: [saved, running].some(p => 'kernel_cards' in p || 'xray_cards' in p),
    linkedUdp: saved.devices[0]?.gate.legacy_udp_port_coupling ?? null,
    preservedRules: saved.devices.flatMap(d => d.rules.map(r => r.id + ':' + r.enabled)).join('|'),
    idempotent: stable(saved) && stable(running),
  };
}

// traceTraffic exposes logical steps, not kernel counters. The inbound name
// below is a projection from the observed branch per spec 6.1; a candidate
// port is not evidence of a live listener. Preserve conditional/unknown paths.
function trace(p, query, ctx) {
  const hit = schema.traceTraffic(p, query, ctx);
  const first = hit.steps.find(s => s.cardType === 'device');
  const branch = hit.steps.find(s => s.label.includes('direct-main-in'));
  const card = p.devices.find(d => d.id === hit.cardId);
  let inbound = null;
  if (branch) inbound = 'direct-main-in';
  else if (hit.ruleId) inbound = card ? 'in_' + card.id : 'tproxy-in';
  const filter = hit.steps.find(s => !/^(命中设备卡|跳过设备匹配)/.test(s.label));
  return {
    device: first?.cardId ?? null, filter: filter?.label ?? null,
    inbound, slot: card && hit.ruleId ? card.port_slot : null, rule: hit.ruleId,
    outbound: hit.outboundLabel, certainty: hit.certainty, evidence: hit.notes.at(-1) ?? null,
  };
}

function sample(input) {
  const ctx = context(input);
  const loaded = load(input);
  if (loaded.error) return { error: loaded.error };
  const p = loaded.saved;
  switch (input.op) {
    case 'migrate':
      return { ...migration(loaded), ...trace(p, input.query, ctx) };
    case 'trace':
      return trace(p, input.query, ctx);
    case 'cycle': {
      const original = profileContent(p);
      const sequence = input.modes.map(mode => {
        if (input.deviceId) p.devices.find(d => d.id === input.deviceId).mode = mode;
        else ctx.mainMode = mode;
        const t = trace(p, input.query, ctx);
        return [t.device || '-', t.inbound || '-', t.rule || '-', t.outbound, t.certainty].join(':');
      });
      return { sequence: sequence.join('|'), unchanged: profileContent(p) === original };
    }
    case 'target': {
      const r = p.devices[0].rules[0];
      const result = schema.resolveNodeTarget(r.target, nodes, ctx.currentNode);
      const edited = schema.keyToTarget(schema.targetToKey(r.target), nodes, r.target);
      const diag = schema.runRuleDiagnostics(p, ctx);
      return {
        status: result.status, resolvedId: result.node?.id ?? null,
        candidateTag: result.outboundTag || null, candidates: result.candidates?.length ?? 0,
        editId: edited.node_id, editIdentity: edited.identity,
        blocking: diag.errors.some(e => e.ruleId === r.id && e.category === 'node'),
      };
    }
    case 'hint': {
      // Freeze the existing JS discrepancy separately from the v2 contract:
      // an informational hint must not promote a missing MAC to a binding.
      const raw = rawProfile(input);
      const check = doc => schema.runRuleDiagnostics(doc, ctx).errors.some(e => e.cardId === doc.devices[0].id);
      return {
        rawBlocked: check(raw), normalizedBlocked: check(p), normalizedMac: p.devices[0].mac,
        ...trace(p, input.query, ctx),
      };
    }
    case 'ports': {
      const gate = p.devices[0].gate;
      const result = schema.validatePortExpr(gate.custom_ports, { required: true, maxSlots: 15 });
      const diag = schema.runRuleDiagnostics(p, ctx);
      return { ok: result.ok, slots: result.slots, blocked: diag.errors.some(e => e.cardId === p.devices[0].id) };
    }
    case 'expand': {
      const rule = p.devices[0].rules[0];
      const rows = schema.buildXrayPhysicalRules(rule, { ...ctx, inboundTag: 'in_' + p.devices[0].id });
      return {
        id: rule.id, count: rows.length, combined: rows.some(r => r.ip && r.domain),
        domains: rows.flatMap(r => r.domain || []).join('|'), ips: rows.flatMap(r => r.ip || []).join('|'),
        targets: rows.map(r => r.outboundTag).join('|'),
      };
    }
    case 'load':
      return { error: null, version: p.version };
    default: throw new Error('Unknown operation: ' + input.op);
  }
}

// Paired cases feed exactly the old query to a separately authored v2
// candidate. No production DBus-to-v2 converter exists at B01. Project only
// observed logical decisions; no listener, DNS or real link is implied.
const legacy = new Map(read('legacy-dbus/cases').map(row => [row.id, row]));
const paired = read('catalog/paired-profiles');
const pairNodes = nodes.map(n => ({ ...n, identity: ({ 1: 'main', 3: 'new', 7: 'old' })[n.id] ?? n.identity }));
function compareInput({ legacy: key, profile }) {
  const prev = legacy.get(key);
  const raw = paired[profile];
  if (!prev || !raw || prev.query.sets.length) throw new Error('Invalid offline pair ' + key);
  const validate = schema.validateProfileStructure(raw);
  if (!validate.ok) throw new Error(profile + ': ' + validate.errors.join('; '));
  const p = schema.normalizeProfiles(raw);
  const mainMode = Number(prev.dbus.ss_basic_mode);
  const ctx = { ...context({ mainMode }), nodes: pairNodes, currentNode: pairNodes[0] };
  const query = { ...prev.query, family: 'ipv' + prev.query.family, targetType: 'domain' };
  const result = trace(p, query, ctx);
  const kernelDirect = result.outbound.startsWith('内核直连（');
  const single = mainMode !== 7 && !kernelDirect;
  const target = pairNodes.find(n => result.outbound === n.name);
  let outbound;
  if (kernelDirect || result.outbound === 'Xray直连 (direct)') outbound = 'direct';
  else if (result.outbound === 'Xray屏蔽 (reject)') outbound = 'reject';
  else if (target) outbound = 'proxy' + target.id;
  else if (['主节点 · ', '若通过入口筛选，走'].some(prefix => result.outbound === prefix + pairNodes[0].name)) {
    outbound = 'proxy' + pairNodes[0].id;
  } else throw new Error('Unclassified output ' + result.outbound);
  return {
    device: result.device ?? 'default',
    rule: single || result.rule === '__default__' ? 'fss_default' : result.rule,
    inbound: single ? 'redir-in' : result.inbound,
    outbound, certainty: result.certainty,
  };
}

const output = Object.create(null);
for (const group of ['demo-v1', 'profiles-v2', 'pairs']) {
  for (const { id, input } of read(group + '/cases')) {
    if (Object.hasOwn(output, id)) throw new Error('Duplicate case: ' + id);
    try {
      const result = group === 'pairs' ? compareInput(input) : sample(input);
      if (Object.values(result).some(v => v !== null && !['string', 'number', 'boolean'].includes(typeof v))) {
        throw new Error('Non-scalar or missing result field');
      }
      output[id] = result;
    } catch (cause) {
      throw new Error('Cannot evaluate ' + id, { cause });
    }
  }
}
process.stdout.write(JSON.stringify(output) + '\n');
