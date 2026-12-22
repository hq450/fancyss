import assert from 'node:assert/strict';
import {
  analyzeCardConflicts, buildOrderedOutbounds, buildXrayPhysicalRules,
  computeApplyPlan, createDefaultProfiles, createDevice, cloneDevice, createRule,
  keyToTarget, resolveDefaultKernelMode, normalizeProfiles, queryEntityReferences, isDeviceActive, kernelModeOptions, resolveNodeTarget,
  resolveOutboundKey, runRuleDiagnostics, validateProfileStructure,
} from '../src/shunt/schema.js';

const node = (id, identity, type = 4) => ({ id, identity, name: identity, type, shuntSupported: true });
const fixed = (id, identity) => ({ kind: 'node', node_id: id, identity });
const nodes = [node('1', 'main'), node('3', 'new'), node('7', 'old')];
const ctx = { mainMode: 7, nodes, currentNode: nodes[0], presets: [] };
const plan = (before, mutate, options = {}) => {
  const after = structuredClone(before);
  mutate(after);
  const result = computeApplyPlan(before, after, { ...ctx, ...options });
  assert.equal(result.ok, true, JSON.stringify(result.errors));
  return result;
};
const kernel = (id, ip) => createDevice({ id, ip, gate: { ports: '443', udp: true } });
const base = createDefaultProfiles();
base.devices = [kernel('k1', '192.0.2.0/25'), kernel('k2', '192.0.2.128/25'),
  createDevice({ mode: 7, id: 'a', ip: '192.0.2.0/24', port_slot: 3341 }),
  createDevice({ mode: 7, id: 'b', ip: '203.0.113.7', port_slot: 3342 }),
];
assert.equal(validateProfileStructure(base).ok, true);
assert.equal(runRuleDiagnostics(base).errors.some(e => e.category === 'node'), true);
for (const raw of [null, {}, { ...base, xray_cards: null }, { ...base, version: 3 }, { ...base, devices: null },
  { ...base, devices: [base.devices[0], base.devices[0]] }, { ...base, devices: [{ ...base.devices[0], type: 'kernel' }] }]) {
  assert.equal(validateProfileStructure(raw).ok, false);
  assert.equal(computeApplyPlan(base, raw, ctx).ok, false);
}
for (const bad of [
  { match_type: 'protocol', protocol: [] }, { match_type: 'protocol', protocol: ['bogus'] },
  { match_type: 'bogus' }, { match_type: 'custom' }, { match_type: 'preset', preset_id: '' },
  { match_type: 'any', target: null }, { match_type: 'any', network: 'bogus' },
]) {
  const rule = createRule({ id: 'bad', target: { kind: 'block' }, ...bad });
  assert.deepEqual(buildXrayPhysicalRules(rule, ctx), []);
  const candidate = structuredClone(base);
  candidate.remaining_xray.rules.push(rule);
  assert.equal(computeApplyPlan(base, candidate, ctx).ok, false);
}
assert.equal(buildXrayPhysicalRules(createRule({ match_type: 'any', target: { kind: 'block' } }), ctx)[0].outboundTag, 'reject');

// The selection is a snapshot. The old ID can be recycled before confirmation.
const old = fixed('3', 'old');
for (const [catalog, status] of [
  [nodes.slice(0, 2), 'missing'], [[...nodes, node('8', 'old')], 'ambiguous'],
]) {
  const saved = keyToTarget('node:3@old', catalog);
  assert.equal(saved.identity, 'old');
  assert.equal(saved.node_id, '3');
  assert.equal(resolveNodeTarget(saved, catalog).status, status);
}
assert.equal(keyToTarget('node:3@old', nodes).node_id, '7');
assert.equal(resolveNodeTarget({ kind: 'node', node_id: '3' }, nodes).status, 'missing');
const rules = [old, fixed('3', 'new'), fixed('1', 'main')].map((target, i) =>
  createRule({ id: 'r' + i, match_type: 'any', target }));
const graph = buildOrderedOutbounds(rules, { kind: 'main' }, ['node:3@old', 'node:3@new'], nodes, nodes[0]);
assert.deepEqual(graph.map(o => o.statsTag), ['proxy7', 'proxy3', 'proxy1', 'proxy1']);
assert.equal(graph[0].resolvedNodeId, '7');
assert.deepEqual(graph[0].activeRuleIds, ['r0']);
assert.deepEqual(graph[1].activeRuleIds, ['r1']);
assert.equal(new Set(graph.map(o => o.key)).size, 4);
assert.equal(resolveOutboundKey(old, nodes), graph[0].key);

const shadow = analyzeCardConflicts(base).get('a');
assert.equal(shadow.level, 'full_shadow');
assert.equal(shadow.canSafePauseUpstream, false);
assert.deepEqual(shadow.upstreams.map(u => u.id), ['k1', 'k2']);
const gap = structuredClone(base);
gap.devices[1].members[0].ip = '192.0.2.128/26';
assert.equal(analyzeCardConflicts(gap).get('a').level, 'partial_overlap');

// v1 migration preserves the original order and resolves the old dormant 0
// before removing the two lists. A v2 direct default never depends on devices.
const legacy = { ...base, version: 1, default_acl_mode: 0,
  kernel_cards: [{ id: 'k7', enabled: true, ip: '192.0.2.7', match_mode: 'ip', ipv6_mode: 'skip',
    mode: 7, ports: '443', udp: true, quic_block: false, outbound_policy: 'follow_shunt', legacy_udp_port_coupling: true }],
  xray_cards: [{ id: 'x', enabled: true, ip: '192.0.2.3', match_mode: 'ip', ipv6_mode: 'skip',
    port_slot: 3344, rules, gate: { ...base.default_gate }, default_target: { kind: 'main' } }] };
delete legacy.devices;
assert.equal(validateProfileStructure(legacy).ok, true);
assert.equal(validateProfileStructure({ ...legacy, devices: [] }).ok, false);
const migrated = normalizeProfiles(legacy);
assert.equal(migrated.version, 2);
assert.deepEqual(migrated.devices.map(c => [c.id, c.mode]), [['k7', 2], ['x', 7]]);
assert.equal(migrated.devices[0].gate.legacy_udp_port_coupling, true);
assert.equal(migrated.devices[0].outbound_policy, 'follow_shunt');
assert.equal(migrated.devices[1].port_slot, 3344);
assert.equal('kernel_cards' in migrated || 'xray_cards' in migrated, false);
assert.deepEqual(normalizeProfiles(migrated), migrated);
assert.equal(validateProfileStructure(migrated).ok, true);
assert.equal(migrated.default_acl_mode, 0);
assert.equal(normalizeProfiles({ ...legacy, kernel_cards: [] }).default_acl_mode, 'follow');
assert.equal(normalizeProfiles({ ...legacy, kernel_cards: [{ ...legacy.kernel_cards[0], enabled: false }] }).default_acl_mode, 'follow');
const future = normalizeProfiles({ version: 3, unknown: [1, 2] });
assert.equal(future.__futureSchema, true);
assert.equal(future.version, 3);
assert.deepEqual(future.unknown, [1, 2]);
const copy = cloneDevice({ ...migrated.devices[1], global_ack: true, global_ack_digest: 'x' });
assert.notEqual(copy.id, migrated.devices[1].id);
assert.notEqual(copy.rules[0].id, rules[0].id);
assert.deepEqual(copy.rules[0].target, migrated.devices[1].rules[0].target);
assert.equal(copy.port_slot, null);
assert.equal(copy.global_ack, false);
assert.equal(copy.global_ack_digest, '');
assert.deepEqual(copy.members, []);
assert.equal(createDevice().mode, 2);
assert.equal(createDevice().outbound_policy, 'pin_main');
assert.equal(kernelModeOptions(2, { remaining: true }).find(m => m.value === 0).disabled, false);

const direct = createDefaultProfiles();
direct.default_acl_mode = 0;
direct.default_gate.ports = 'custom';
direct.default_gate.custom_ports = '80';
for (const mainMode of [2, 7]) {
  const state = { ...ctx, mainMode };
  assert.equal(resolveDefaultKernelMode(direct, mainMode), 0);
  assert.equal(runRuleDiagnostics(direct, state).errors.length, 0);
  assert.equal(plan(direct, p => { p.default_gate.custom_ports = '443'; }, state).tier, 0);
  const restored = structuredClone(direct);
  restored.default_gate.custom_ports = '';
  // A dormant gate does not participate in routing but is persisted for later.
  assert.equal(computeApplyPlan(direct, restored, state).ok, false);
  restored.default_acl_mode = 'follow';
  assert.equal(computeApplyPlan(direct, restored, state).ok, false);
  restored.default_gate.custom_ports = '443';
  assert.equal(computeApplyPlan(direct, restored, state).ok, true);
}
assert.equal(plan(base, p => { p.updated_at++; p.rev++; }).hasAnyDiff, false);
assert.equal(plan(base, p => { p.devices[0].name = 'TV'; }).tier, 0);
assert.equal(plan(base, p => { p.remaining_xray.default_target = fixed('1', 'main'); }).tier, 0);
assert.equal(plan(base, p => { p.devices[0].gate.legacy_udp_port_coupling = true; }).tier, 2);
assert.equal(plan(migrated, p => { p.devices[0].outbound_policy = 'pin_main'; }).tier, 4);
assert.equal(plan(base, p => { p.devices[2].port_slot = 3350; }).tier, 4);
assert.equal(plan(base, p => p.devices.pop()).tier, 4);
assert.equal(plan(base, () => {}, { runningMainMode: 2 }).tier, 4);
assert.equal(plan(base, () => {}, { runningCurrentNode: { ...nodes[0], rev: 3 }, currentNode: { ...nodes[0], rev: 4 } }).tier, 2);
assert.equal(plan(base, () => {}, {
  runningNodes: [{ ...nodes[0], rev: 3 }, ...nodes.slice(1)], nodes: [{ ...nodes[0], rev: 4 }, ...nodes.slice(1)],
}).tier, 2);
assert.equal(plan(base, () => {}, { runningCurrentNode: { ...nodes[0], latency: '3' } }).hasAnyDiff, false);
const mixed = structuredClone(base);
mixed.devices.unshift(mixed.devices.splice(2, 1)[0]);
const reorder = computeApplyPlan(base, mixed, ctx);
assert.equal(reorder.tier, 2);
assert.equal(reorder.affectedDevices.length, 3);
assert.ok(reorder.affectedDevices.every(d => d.cardType === 'device'));
assert.equal(analyzeCardConflicts(mixed).get('k1').primaryUpstream.id, 'a');
// Mode-7 device cards are active under all main modes now, so conflict and
// priority reordering take effect in Mode 2 too.
assert.equal(analyzeCardConflicts(mixed, { mainMode: 2 }).get('k1').primaryUpstream.id, 'a');
assert.equal(computeApplyPlan(base, mixed, { ...ctx, mainMode: 2 }).tier, 2);
const paused = structuredClone(base);
paused.devices[0].enabled = false;
assert.equal(plan(paused, p => { p.devices[0].members[0].ip = '192.0.2.1'; }).tier, 0);
for (const mainMode of [1, 2, 3, 5, 6]) {
  assert.equal(isDeviceActive(migrated.devices[1], mainMode), true);
  // Editing a rule on an active Mode-7 device card under non-7 mainMode triggers Tier 1 hot reload.
  assert.equal(plan(migrated, p => p.devices[1].rules.pop(), { mainMode }).tier, 1);
}
const refs = p => queryEntityReferences(p, { kind: 'node', id: '7', identity: 'old' }, nodes, nodes[0]);
assert.equal(refs(migrated)[0].active, true);
const sleeping = structuredClone(migrated);
sleeping.devices[1].mode = 2;
assert.equal(refs(sleeping)[0].active, false);
assert.equal(refs(sleeping)[0].cardType, 'device');
assert.equal(runRuleDiagnostics(sleeping, ctx).quota.activeRules, 0);
assert.equal(runRuleDiagnostics(sleeping, ctx).quota.xrayCards, 0);
assert.equal(computeApplyPlan(migrated, sleeping, ctx).tier, 4);
assert.equal(plan(sleeping, p => p.devices[1].rules.pop()).tier, 0);
sleeping.devices[1].mode = 7;
assert.deepEqual(normalizeProfiles(sleeping), migrated);
const invalidGate = structuredClone(migrated);
invalidGate.devices[1].gate.ports = 'custom';
invalidGate.devices[1].gate.custom_ports = '';
assert.equal(computeApplyPlan(migrated, invalidGate, { ...ctx, mainMode: 2 }).ok, false);
assert.equal(validateProfileStructure(invalidGate).issues[0].path, 'devices[1].gate.custom_ports');
assert.equal(computeApplyPlan(migrated, invalidGate, ctx).ok, false);
assert.equal(runRuleDiagnostics(base, { ...ctx, limits: { maxDevices: 3 } }).errors[0].category, 'quota');
const outsideShunt = runRuleDiagnostics(base, { ...ctx, mainMode: 2, limits: { maxXrayCards: 0 } });
assert.equal(outsideShunt.quota.devices, 4);
assert.equal(outsideShunt.quota.kernelCards, 2);
assert.equal(outsideShunt.quota.xrayCards, 2);
assert.equal(outsideShunt.errors[0].category, 'quota');

// Pure kernel TUIC <-> adding/removing 1st Xray card under Mode 2 must be Tier 4.
{
  const tuicNodes = [node('1', 'tuic1', 7), node('2', 'vl2', 4)];
  const tctx = { ...ctx, mainMode: 2, nodes: tuicNodes, currentNode: tuicNodes[0] };
  const pure = createDefaultProfiles();
  const withXray = createDefaultProfiles();
  withXray.devices = [createDevice({ id: 'pc', mode: 7, ip: '192.168.7.10', match_mode: 'ip' })];
  assert.equal(computeApplyPlan(pure, withXray, tctx).tier, 4);
  assert.equal(computeApplyPlan(withXray, pure, tctx).tier, 4);
}

const od = structuredClone(base);
od.default_gate.ingress_mode = 'on_demand';
od.remaining_xray.rules = [createRule({ match_type: 'custom', custom_ips: ['192.0.2.1'], target: { kind: 'block' } })];
assert.equal(plan(od, p => p.remaining_xray.rules[0].custom_ips.push('192.0.2.2')).tier, 2);
assert.equal(plan(od, p => p.remaining_xray.rules[0].custom_domains.push('domain:example.com')).tier, 3);
assert.equal(plan(od, p => p.remaining_xray.rules[0].custom_domains.push('keyword:example')).tier, 1);
od.remaining_xray.rules[0].custom_domains.push('domain:example.com');
assert.equal(plan(od, p => p.remaining_xray.rules.pop()).tier, 3);
assert.equal(plan(od, p => { p.remaining_xray.rules[0].enabled = false; }).tier, 3);
const dat = structuredClone(od);
dat.remaining_xray.rules = [createRule({ preset_id: 'site', target: { kind: 'block' } })];
assert.equal(plan(dat, () => {}, {
  runningPresets: [{ id: 'site', site: ['one'] }], presets: [{ id: 'site', site: ['two'] }],
}).tier, 3);
assert.equal(plan(dat, () => {}, {
  presets: [{ id: 'site', site: ['one'] }], runningRulesetRev: '1', rulesetRev: '2',
}).tier, 3);

const anyNodes = [node('1', 'a', 9), node('2', 'b', 9)];
const quotas = id => {
  const p = createDefaultProfiles();
  p.remaining_xray.rules = [createRule({ match_type: 'any', target: fixed(id, id === '1' ? 'a' : 'b') })];
  return runRuleDiagnostics(p, { nodes: anyNodes, currentNode: anyNodes[0], limits: { maxTargets: 1, maxSidecars: 1 } });
};
assert.equal(quotas('1').quota.targets, 1);
const both = quotas('2');
assert.equal(both.quota.targets, 2);
assert.equal(both.quota.sidecars, 2);
assert.equal(both.quota.sidecarProcesses, 1);
assert.equal(both.errors.filter(e => e.category === 'quota').length, 2);
console.log('PASS: profile structure, identity, coverage, effective tiers and physical targets');
