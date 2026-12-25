// B07: compare running and candidate snapshots without a browser or router.
import assert from 'node:assert/strict';
import * as S from '../src/shunt/schema.js';
import { createMockBridge } from '../src/shunt/bridge.js';
import { planContextKey, planMatches } from '../src/shunt/transaction.js';

const cn = { id: 'chnlist', site: ['cn'], ip: ['cn', 'private'] };
const presets = [cn, { id: 'media', site: ['media'] }];
const protect = S.createCnDirectRule(presets);
assert.ok(S.hasCnDirectProtection([protect], presets));
for (const catalog of [[], [cn, cn], [{ ...cn, ip: ['cn'] }], [{ ...cn, site: [] }],
  [{ id: 'chnlist', custom: true, domains: ['example.org'] }]]) {
  assert.equal(S.hasCnDirectProtection([protect], catalog), false);
  assert.equal(S.createCnDirectRule(catalog), null);
}
for (const patch of [{ network: 'udp', port: '53' }, { network: 'tcp', port: '443' }, { enabled: false },
  { match_type: 'protocol', protocol: ['bittorrent'] }, { match_type: 'any' }, { preset_id: 'media' },
  { match_type: 'custom', custom_domains: ['geosite:cn'], custom_ips: ['geoip:cn','geoip:private'] }]) {
  assert.equal(S.hasCnDirectProtection([{ ...protect, ...patch }], presets), false);
}
for (const upper of [
  { match_type: 'any', network: 'udp', port: '443' }, { match_type: 'protocol', protocol: ['tls'] },
  { match_type: 'custom', custom_domains: ['domain:example.org'] }, { preset_id: 'media' },
]) {
  const r = S.createRule({ id: 'prior', ...upper, target: { kind: 'block' } });
  assert.equal(S.hasCnDirectProtection([r, protect], presets), false);
  assert.equal(S.hasCnDirectProtection([{ ...r, enabled: false }, protect], presets), true);
  assert.equal(S.hasCnDirectProtection([protect, r], presets), true);
}

const nodes = [{ id: '1', type: 4, identity: 'a', configDigest: 'old' },
  { id: '2', type: 4, identity: 'b', server: 'before.example.org' }];
const ctx = { nodes, currentNode: nodes[0], presets, catalogRev: 'A', rulesetRev: 'B', mainMode: 7,
  proxyIpv6: true, capabilities: { ipv6Ready: true, dnsPlan: 'smartdns' } };
const fixed = { kind: 'node', node_id: '2', identity: 'b' };
const base = S.createDefaultProfiles();
base.default_gate.ingress_mode = 'all';
base.remaining_xray.rules = [S.createRule({ id: 'one', preset_id: 'media', target: fixed }),
  S.createRule({ id: 'two', match_type: 'any', network: 'tcp', port: '443' })];
const acknowledge = (p, context) => {
  p.remaining_xray.global_ack = true;
  p.remaining_xray.global_ack_digest = S.globalRiskKey(p, p.remaining_xray, p.default_gate, context);
};
const risk = (p, context) => S.runRuleDiagnostics(p, context).errors.some(e => e.category === 'global_risk');
assert.equal(risk(base, ctx), true);
base.remaining_xray.global_ack = true;
assert.equal(risk(base, ctx), true);
acknowledge(base, ctx);
assert.equal(risk(base, ctx), false);
const edit = (p, change) => { const copy = structuredClone(p); change(copy); return copy; };
for (const change of [
  p => p.remaining_xray.rules.reverse(), p => { p.remaining_xray.rules[0].enabled = false; },
  p => { p.remaining_xray.rules[0].target.identity = 'different'; },
  p => { p.default_gate.udp = false; }, p => { p.remaining_xray.default_target = fixed; },
]) assert.equal(risk(edit(base, change), ctx), true);
for (const changed of [
  { ...ctx, currentNode: nodes[1] }, { ...ctx, rulesetRev: 'B2' },
  edit(ctx, c => { c.nodes[0].configDigest = 'same-id-new-config'; }),
  edit(ctx, c => { c.nodes[1].server = 'after.example.org'; }),
  edit(ctx, c => { c.presets[1].site = ['changed']; }),
  edit(ctx, c => { c.nodes[1].identity = 'new-owner'; }),
]) assert.equal(risk(base, changed), true);
const stats = edit(ctx, c => { c.nodes[1].latency = 50; c.currentNode.traffic = { uplink: 4 };
  c.nodes[1].stats = { age: 12 }; c.nodes[0].rxBytes = 2345; c.nodes[0].statsRev = 21; c.skin = 'TUF'; });
assert.equal(planContextKey(stats), planContextKey(ctx));
const cosmetic = edit(base, p => {
  p.remaining_xray.rules[0].name = 'display only';
  p.remaining_xray.outbound_order.reverse();
});
assert.equal(risk(cosmetic, stats), false);
assert.equal(S.computeApplyPlan(base, cosmetic, ctx).tier, 0);
const direct = edit(base, p => {
  p.default_acl_mode = 0;
  p.devices = [S.createDevice({ id: 'follow', members: [{ ip: '192.0.2.3' }], mode: 5 })];
  p.remaining_xray.global_ack = false;
});
assert.equal(risk(direct, ctx), false);

const live = S.createDefaultProfiles();
live.remaining_xray.rules = [S.createRule({ id: 'media', preset_id: 'media', target: fixed })];
const compare = (next, extra = {}) => S.computeApplyPlan(live, next, { ...ctx, ...extra });
assert.equal(compare(live, { runningNodes: [{ ...nodes[0], configDigest: 'last' }, nodes[1]] }).tier, 2);
assert.equal(compare(live, { runningNodes: [nodes[0], { ...nodes[1], server: 'last.example' }] }).tier, 2);
assert.equal(compare(live, { mainMode: 2, runningNodes: [{ ...nodes[0], configDigest: 'last' }, nodes[1]] }).tier, 2);
assert.equal(compare(live, { runningMainMode: 2 }).tier, 4);
assert.equal(compare(live, { runningPresets: [cn, { id: 'media', site: ['before'] }] }).tier, 3);
assert.equal(compare(live, { runningRulesetRev: 'A' }).tier, 3);
assert.equal(compare(live, { runningPresets: null }).ok, false);
const both = edit(live, p => { p.remaining_xray.rules[0].target = { kind: 'block' }; p.default_gate.udp = false; });
const multi = compare(both);
assert.equal(multi.tier, 3);
assert.deepEqual(multi.changedServices, ['SmartDNS', '防火墙与地址集合', '代理核心']);
assert.ok(multi.mayInterruptConnections);
assert.doesNotMatch(multi.tierLabel, /不重启|不中断/);
const withDevice = edit(live, p => p.devices.push(S.createDevice({ id: 'slot', mode: 7, members: [{ ip: '192.0.2.4' }] })));
assert.equal(S.computeApplyPlan(withDevice, withDevice, { ...ctx, slots: { slot: 3341 }, runningSlots: { slot: 3342 } }).tier, 4);
const onlyDirect = edit(live, p => { p.remaining_xray.rules[0].target = { kind: 'direct' }; });
assert.equal(S.computeApplyPlan(onlyDirect, onlyDirect, {
  ...ctx, runningPresets: [cn, { id: 'media', site: ['before'] }],
}).tier, 1);
// An earlier direct selector is part of the risk scope. Its real IPv4
// subnet and projected IPv6 MAC matter, an icon or MAC hint does not.
const protectedScope = edit(base, p => p.devices.unshift(
  S.createDevice({ id: 'bypass', mode: 0, members: [{ ip: '192.0.2.0/24' }] }),
  S.createDevice({ id: 'bypass6', mode: 0, members: [{ match_mode: 'mac', mac: '02:00:00:00:00:01' }] }),
  S.createDevice({ id: 'global', mode: 7, members: [{ ip: '192.0.2.9' }], gate: { ingress_mode: 'all' } }),
));
acknowledge(protectedScope, ctx);
const last = protectedScope.devices.at(-1);
last.global_ack = true;
last.global_ack_digest = S.globalRiskKey(protectedScope, last, last.gate, ctx);
const globalIds = p => S.runRuleDiagnostics(p, ctx).errors.filter(e => e.category === 'global_risk').map(e => e.cardId);
assert.deepEqual(globalIds(protectedScope), []);
for (const change of [
  p => { p.devices[0].members[0].ip = '192.0.3.0/24'; },
  p => { p.devices[1].members[0].mac = '02:00:00:00:00:02'; },
  p => { p.devices[0].enabled = false; },
  p => { p.devices.reverse(); },
]) assert.deepEqual(globalIds(edit(protectedScope, change)), ['global', 'remaining_xray']);
assert.deepEqual(globalIds(edit(protectedScope, p => { p.devices[0].members[0].mac_hint = 'updated'; })), []);

const tcpOnly = S.createDefaultProfiles();
tcpOnly.default_gate.udp = false;
const withUdp = edit(tcpOnly, p => { p.default_gate.udp = true; });
for (const [a,b] of [[tcpOnly, withUdp],[withUdp, tcpOnly]]) {
  const ordinary = S.computeApplyPlan(a,b,{ ...ctx, mainMode: 2 });
  assert.equal(ordinary.tier, 4);
  assert.deepEqual(ordinary.changedServices, ['防火墙与地址集合','代理核心']);
  const shunt = S.computeApplyPlan(a,b,ctx);
  assert.equal(shunt.tier, 2);
  assert.deepEqual(shunt.changedServices, ['防火墙与地址集合']);
}
const another = edit(tcpOnly, p => p.devices.push(S.createDevice({ id: 'udp', members: [{ ip: '192.0.2.12' }], mode: 2 })));
const toggle = edit(another, p => { p.default_gate.udp = true; });
assert.equal(S.computeApplyPlan(another, toggle, { ...ctx, mainMode: 2 }).tier, 2);
const byPreset = edit(live, p => {
  p.devices.push(S.createDevice({ id: 'display', members: [{ ip: '192.0.2.13' }], mode: 7, rules: [
    S.createRule({ id: 'video', name: '视频', preset_id: 'media' }),
    S.createRule({ id: 'sleeping', enabled: false, preset_id: 'media' }),
  ] }));
  p.devices.push(S.createDevice({ id: 'kernel', members: [{ ip: '192.0.2.14' }], mode: 2, rules: [
    S.createRule({ id: 'stored', preset_id: 'media' }),
  ] }));
});
const catalogDiff = S.computeApplyPlan(byPreset, byPreset, { ...ctx, runningPresets: [cn, { id: 'media', site: ['before'] }] });
assert.equal(catalogDiff.tier, 3);
assert.equal(catalogDiff.changedRuleCount, 2);
assert.deepEqual(catalogDiff.affectedDevices.map(d => [d.id, d.ruleIds]),
  [['display', ['video']], ['remaining_xray', ['media']]]);
assert.match(catalogDiff.affectedDevices[0].changes.join(' '), /视频.*media/);

// B06 allocates the same trial port for both interception and listening.
const allocated = edit(withDevice, p => { p.devices[0].port_slot = 3341; });
const shifted = edit(allocated, p => { p.devices[0].port_slot = 3348; });
// A previously committed reassignment survives a stale port_slot hint.
assert.equal(S.computeApplyPlan(allocated, allocated, {
  ...ctx, slots: { slot: 3348 }, runningSlots: { slot: 3348 },
}).tier, 0);
for (const [candidate, extra, port] of [
  [allocated, { slots: { slot: 3348 } }, '3348'],
  [allocated, { slots: { other: 3341 } }, '3342'],
  [shifted, {}, '3348'], [allocated, { occupiedPorts: [3341] }, '3342'],
  [allocated, { occupiedPorts: [3341], slots: { retired: 3342 } }, '3343'],
]) {
  const result = S.computeApplyPlan(allocated, candidate, { ...ctx, ...extra });
  assert.equal(result.tier, 4);
  assert.deepEqual(result.changedServices, ['防火墙与地址集合', '代理核心']);
  const item = result.affectedDevices.find(d => d.id === 'slot');
  assert.ok(item.changes.some(c => c.includes('3341') && c.includes(port)));
  assert.equal(allocated.devices[0].port_slot, 3341);
}
const exhausted = S.computeApplyPlan(allocated, allocated, {
  ...ctx, occupiedPorts: Array.from({ length: 59 }, (_, i) => i + 3341),
});
assert.equal(exhausted.ok, false);
assert.ok(exhausted.errors.some(e => e.cardId === 'slot' && e.category === 'quota'));
const od = edit(live, p => { p.default_gate.ingress_mode = 'on_demand'; });
const empty = edit(od, p => { p.remaining_xray.rules = []; });
for (const [running, next] of [[od, empty], [empty, od]]) {
  const result = S.computeApplyPlan(running, next, ctx);
  assert.equal(result.tier, 3);
  assert.deepEqual(result.changedServices, ['SmartDNS', '防火墙与地址集合', '代理核心']);
}
const resolver = compare(live, { runningCapabilities: { ...ctx.capabilities, dnsPlan: 'chinadns-ng' } });
assert.deepEqual(resolver.changedServices, ['ChinaDNS-NG','SmartDNS']);
const replace = compare(both, {
  runningNodes: [nodes[0], { ...nodes[1], type: 9 }],
});
assert.equal(replace.tier, 3);
assert.deepEqual(replace.changedServices, ['SmartDNS', '防火墙与地址集合', '代理核心', '旁路进程']);
const helper = compare(live, { runningNodes: nodes, nodes: [nodes[0], { ...nodes[1], type: 9 }] });
assert.equal(helper.tier, 2);
assert.deepEqual(helper.changedServices, ['代理核心', '旁路进程']);
const sharedAnyOverlap = compare(live, {
  runningNodes: [{ ...nodes[0], type: 9 }, { ...nodes[1], type: 9 }],
  nodes: [{ ...nodes[0], type: 9 }, { ...nodes[1], type: 9, server: 'any2.example' }],
});
assert.equal(sharedAnyOverlap.tier, 4);

const request = (p, plan, id = 'test') => ({ requestId: id, profiles: p, baseRev: plan.baseRev,
  planId: plan.planId, candidateDigest: plan.candidateDigest });

for (const mutate of [
  b => { b.getNodes()[0].server = 'new.example'; },
  b => { b.getNodes()[1].identity = 'new-owner'; },
  b => { b.getPresets()[0].site = ['changed']; },
  b => { b.setMainMode(2); },
]) {
  const b = createMockBridge();
  const { profiles, savedRev: baseRev } = await b.loadProfiles();
  const first = await b.planChanges({ baseRev, profiles });
  assert.equal(first.ok, true);
  assert.equal(planMatches(first, { baseRev, appliedRev: 1, context: first }), true);
  assert.equal(planMatches({ ...first, rulesetRev: 'wrong' }, { baseRev, appliedRev: 1, context: first }), false);
  // Blocked plan from shunt-preview has ok:false, planId:null, appliedRev:null — must still match so errors[] surfaces!
  assert.equal(planMatches({
    ...first,
    ok: false,
    status: 'blocked',
    planId: null,
    appliedRev: null,
    canSaveDraft: false,
    errors: [{ code: 'quota_exceeded', field: 'maxSidecars', used: 17, limit: 16, message: '超限' }],
  }, { baseRev, appliedRev: 1, context: first }), true);
  // An ok:true plan without planId must still be rejected.
  assert.equal(planMatches({ ...first, planId: null }, { baseRev, appliedRev: 1, context: first }), false);
  b.getNodes()[0].traffic = 50;
  b.getTrafficStats().summary.total_uplink++;
  b.setSkin('ROG');
  const again = await b.planChanges({ baseRev, profiles });
  assert.equal(first.candidateDigest, again.candidateDigest);
  mutate(b);
  const latest = await b.planChanges({ baseRev, profiles });
  assert.notEqual(first.candidateDigest, latest.candidateDigest);
  assert.equal((await b.saveProfiles(request(profiles, first, 's'))).status, 'conflict');
  assert.equal((await b.applyChanges(request(profiles, again, 'a'))).status, 'conflict');
}
{
  const b = createMockBridge();
  const { profiles, savedRev: baseRev } = await b.loadProfiles();
  profiles.default_gate.ingress_mode = 'all';
  profiles.remaining_xray.global_ack = true;
  const unsigned = await b.planChanges({ baseRev, profiles });
  assert.equal(unsigned.ok, false);
  assert.equal(unsigned.canSaveDraft, true);
  assert.equal((await b.applyChanges(request(profiles, unsigned, 'a'))).ok, false);
  const saved = await b.saveProfiles(request(profiles, unsigned, 's'));
  assert.equal(saved.ok, true);
  const draft = await b.loadProfiles();
  assert.equal(draft.appliedRev, baseRev);
  assert.equal((await b.planChanges({ profiles: draft.profiles, baseRev: saved.savedRev })).ok, false);
  const context = draft.runningContext;
  acknowledge(draft.profiles, context);
  const approved = await b.planChanges({ profiles: draft.profiles, baseRev: saved.savedRev });
  assert.equal(approved.ok, true);
  b.getNodes()[1].latency = '47';
  assert.equal((await b.applyChanges(request(draft.profiles, approved, 'approved'))).ok, true);
}
console.log('PASS: B07 CN protection, scoped consent, independent baselines, service tiers, preview and apply guards');
