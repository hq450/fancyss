#!/usr/bin/env node
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  SCHEMA_VERSION,
  analyzeCardConflicts,
  buildOrderedOutbounds,
  buildXrayPhysicalRules,
  compareTraceResults,
  computeApplyPlan,
  createCnDirectRule,
  createDefaultProfiles,
  createDevice,
  createMember,
  cloneDevice,
  createRule,
  exportPolicyTemplate,
  formatBytes,
  formatCardMembersSummary,
  formatLatency,
  getProxyCoreLabel,
  getDeviceIpStackStatus,
  hasCnDirectProtection,
  instantiatePolicyTemplate,
  ipMatchesCidr,
  isCardStandby,
  isDeviceActive,
  isOnDemandProtocolUnsupported,
  isValidIpv4,
  isValidIpv4OrCidr,
  isValidIpv6,
  isValidIpv6OrCidr,
  isValidMac,
  isValidPortExpr,
  keyToTarget,
  normalizeProfiles,
  normalizeTrafficStats,
  parseCustomDomainsLines,
  parsePolicyTemplate,
  queryEntityReferences,
  resolveDefaultKernelMode,
  resolveNodeTarget,
  runRuleDiagnostics,
  traceTraffic,
  validateCustomDomainLines,
  validateCustomIpLines,
  validateMac,
  validateProfileStructure,
  validatePortExpr,
} from '../src/shunt/schema.js';
import { createMockBridge } from '../src/shunt/bridge.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '../..');

const bridge = createMockBridge();
const loadRes = await bridge.loadProfiles();
assert.equal(loadRes.ok, true);
assert.equal(loadRes.status, 'ok');
assert.equal(loadRes.schemaVersion, SCHEMA_VERSION);
const profiles = loadRes.profiles;
const nodes = bridge.getNodes();
const cur = bridge.getCurrentNode();
const presets = bridge.getPresets();
const device = (p, id) => p.devices.find(d => d.id === id);
assert.equal(SCHEMA_VERSION, 2);
assert.equal(bridge.profileSchemaVersion, SCHEMA_VERSION);
assert.deepEqual(profiles.devices.map(d => [d.id, d.mode]), [
  ['kc_iot', 0], ['kc_switch', 3], ['xc_phone', 7], ['xc_pc', 7], ['xc_tv', 7], ['xc_nas', 7],
]);
const stress = createMockBridge().loadStressDataset();
assert.deepEqual(stress.devices.map(d => d.id), [
  ...Array.from({ length: 12 }, (_, i) => 'kc_s_' + (i + 1)),
  ...Array.from({ length: 8 }, (_, i) => 'xc_s_' + (i + 1)),
]);
for (const dataset of [profiles, stress]) {
  assert.equal(dataset.version, SCHEMA_VERSION);
  assert.equal(validateProfileStructure(dataset).ok, true);
  assert(!('kernel_cards' in dataset || 'xray_cards' in dataset));
  for (const d of dataset.devices) {
    assert.equal(typeof d.mode, 'number');
    assert.equal(typeof d.gate.udp, 'boolean');
    assert(Array.isArray(d.rules));
    assert(!['type', 'engine', 'ports', 'custom_ports', 'udp', 'quic_block'].some(k => k in d));
  }
}
const duplicate = cloneDevice(device(profiles, 'xc_pc'));
assert.notEqual(duplicate.id, 'xc_pc');
assert.equal(duplicate.mode, 7);
assert.equal(duplicate.port_slot, null);
assert.notEqual(duplicate.rules[0].id, 'r_pc_ads');
assert.deepEqual(duplicate.default_target, device(profiles, 'xc_pc').default_target);

// 1. Default & custom outbound sort order
const remOut = buildOrderedOutbounds(
  [
    { id: 'r1', enabled: true, target: { kind: 'node', node_id: '3', identity: 'us01' } },
    { id: 'r2', enabled: true, target: { kind: 'block' } },
    { id: 'r3', enabled: true, target: { kind: 'direct' } },
  ],
  { kind: 'main' },
  [],
  nodes,
  cur
);
assert.deepEqual(remOut.map((o) => o.key), ['direct', 'block', 'main', 'node:3']);

const customOut = buildOrderedOutbounds(
  [
    { id: 'r1', enabled: true, target: { kind: 'node', node_id: '3', identity: 'us01' } },
    { id: 'r2', enabled: true, target: { kind: 'block' } },
    { id: 'r3', enabled: true, target: { kind: 'direct' } },
  ],
  { kind: 'main' },
  ['node:3', 'direct', 'main', 'block'],
  nodes,
  cur
);
assert.deepEqual(customOut.map((o) => o.key), ['node:3', 'direct', 'main', 'block']);

// 2. Bug #1: Mode 2 default host consistency (display, save & trace)
const mode2Profiles = normalizeProfiles({
  ...createDefaultProfiles(),
  default_acl_mode: 0,
  devices: [createDevice({ id: 'k1', enabled: true, members: [{ match_mode: 'ip', ip: '192.168.3.50' }], mode: 2 })],
});
assert.equal(resolveDefaultKernelMode(mode2Profiles, 2), 0, 'With active kernel card, default_acl_mode=0 stays 0');
const tMode2Direct = traceTraffic(
  mode2Profiles,
  { ip: '192.168.3.99', domain: 'chatgpt.com', network: 'tcp', port: 443 },
  { mainMode: 2, presets, nodes, currentNode: cur }
);
assert.equal(tMode2Direct.cardId, 'default_kernel');
assert.ok(tMode2Direct.outboundLabel.includes('不代理'), 'Tracer must follow default_acl_mode=0');

// In v2 an explicitly direct fallback survives pausing or deleting every device.
mode2Profiles.devices[0].enabled = false;
assert.equal(resolveDefaultKernelMode(mode2Profiles, 2), 0);
mode2Profiles.devices = [];
assert.equal(resolveDefaultKernelMode(mode2Profiles, 7), 0);
mode2Profiles.default_acl_mode = 'follow';
assert.equal(resolveDefaultKernelMode(mode2Profiles, 2), 2);

// 3. Bug #2: Strict port validation (rejects empty/inverted/non-numeric/16-slot multiport)
assert.equal(isValidPortExpr('80,443,50000-65535'), true);
assert.equal(isValidPortExpr('70000'), false);
assert.equal(isValidPortExpr('0'), false);
assert.equal(isValidPortExpr('443-80'), false);
assert.equal(isValidPortExpr('abc'), false);
assert.equal(validatePortExpr('', { required: true }).ok, false);
assert.equal(validatePortExpr('1,2,3,4,5,6,7,8,9,10,11,12,13,14,15', { maxSlots: 15 }).ok, true);
assert.equal(validatePortExpr('1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16', { maxSlots: 15 }).ok, false);
assert.equal(validatePortExpr('1-2,3-4,5-6,7-8,9-10,11-12,13-14,15-16', { maxSlots: 15 }).ok, false, 'Port range counts as 2 slots');

// 4. Bug #3: Custom regex commas & semicolons are preserved strictly line-by-line!
const regexText = 'regexp:^[a-z]{2,4}\\.example\\.com$\n# comment\nfull:api.openai.com\nregexp:(foo;bar|baz){1,3}\\.test$';
const parsedDoms = parseCustomDomainsLines(regexText);
assert.deepEqual(parsedDoms, [
  'regexp:^[a-z]{2,4}\\.example\\.com$',
  'full:api.openai.com',
  'regexp:(foo;bar|baz){1,3}\\.test$',
]);
assert.equal(validateCustomDomainLines(regexText).ok, true);
assert.equal(validateCustomDomainLines('regexp:[unclosed').ok, false);
assert.equal(validateCustomDomainLines('https://bad.com/path').ok, false);

// 5. Bug #4: Strict IPv4, IPv6, CIDR & MAC validation (rejects 00:00..., FF:FF..., multicast MAC, invalid IPv6)
assert.equal(isValidIpv4('192.168.3.22'), true);
assert.equal(isValidIpv4('192.168.3.0/24'), false, 'Single IPv4 check rejects CIDR for ip_mac');
assert.equal(isValidIpv4OrCidr('192.168.3.0/24'), true);
assert.equal(isValidIpv4OrCidr('192.168.3.0/0'), false);
assert.equal(isValidIpv4OrCidr('01.2.3.4'), false);
assert.equal(isValidIpv6('2001:db8::1'), true);
assert.equal(isValidIpv6('2001:db8:::1'), false);
assert.equal(isValidIpv6('gggg::1'), false);
assert.equal(isValidIpv6OrCidr('2001:db8::/32'), true);
assert.equal(isValidIpv6OrCidr('2001:db8::/129'), false);
assert.equal(validateCustomIpLines('1.1.1.1\n2001:db8::/32\ngeoip:cn').ok, true);
assert.equal(validateCustomIpLines('999.999.999.999').ok, false);
assert.equal(validateMac('AA:BB:CC:DD:EE:FF').ok, true);
assert.equal(validateMac('00:00:00:00:00:00').ok, false);
assert.equal(validateMac('FF:FF:FF:FF:FF:FF').ok, false);
assert.equal(validateMac('01:00:5E:00:00:01').ok, false, 'Multicast MAC rejected');
assert.equal(isValidMac('ZZ:BB:CC:DD:EE:FF'), false);

// 6. Bug #6: 4D conflict detection (CIDR partial overlap, same IP diff MAC = disjoint, v4-only / v6-only shadow)
const conflictProfiles = normalizeProfiles({
  ...createDefaultProfiles(),
  devices: [
    createDevice({ id: 'k_cidr', members: [{ match_mode: 'ip', ip: '192.168.3.0/28' }], mode: 0 }),
    createDevice({ id: 'k_ipmac_a', members: [{ match_mode: 'ip_mac', ip: '192.168.3.50', mac: 'AA:BB:CC:DD:EE:01' }], mode: 0 }),
    // Inside k_cidr (IPv4 covered, IPv6 NOT covered because k_cidr is ip-only!) -> v4_only_shadow
    createDevice({ mode: 7, id: 'x_dual_in_cidr', members: [{ match_mode: 'ip_mac', ip: '192.168.3.10', mac: 'AA:BB:CC:DD:EE:10', ipv6_mode: 'mac' }] }),
    // Same IP as k_ipmac_a but DIFFERENT MAC -> MUST NOT report shadow!
    createDevice({ mode: 7, id: 'x_diff_mac', members: [{ match_mode: 'ip_mac', ip: '192.168.3.50', mac: 'AA:BB:CC:DD:EE:02', ipv6_mode: 'mac' }] }),
    // Duplicate Xray card under x_diff_mac -> full_shadow!
    createDevice({ mode: 7, id: 'x_dup_under', members: [{ match_mode: 'ip_mac', ip: '192.168.3.50', mac: 'AA:BB:CC:DD:EE:02', ipv6_mode: 'mac' }] }),
  ],
});
const cMap = analyzeCardConflicts(conflictProfiles, { proxyIpv6: true, mainMode: 7 });
assert.equal(cMap.get('x_dual_in_cidr')?.level, 'v4_only_shadow');
assert.equal(cMap.get('x_dual_in_cidr')?.canSafePauseUpstream, false, 'Must not 1-click pause a /28 CIDR');
assert.equal(cMap.get('x_diff_mac'), undefined, 'Same IP + different MAC are disjoint');
assert.equal(cMap.get('x_dup_under')?.level, 'full_shadow', 'Same-layer duplicate Xray card detected');
assert.equal(cMap.get('x_dup_under')?.canSafePauseUpstream, true);

// 7. Bug #7 & #17: Load failure / future schema protection & Production NO-Mock guard
const errBridge = createMockBridge();
errBridge.sim.loadBehavior = 'error';
const errLoad = await errBridge.loadProfiles();
assert.equal(errLoad.ok, false);

const futureNorm = normalizeProfiles({ version: SCHEMA_VERSION + 1, devices: [] });
assert.equal(futureNorm.__futureSchema, true, 'Future schema version must not be silently downgraded');

// 8. Bug #10: Node ID reuse MUST NEVER silently rebind when identity mismatches!
const reusedNodes = [
  { id: '3', name: '🇩🇪 德国新节点(复用ID)', identity: 'de99', type: 4, typeName: 'VLESS', shuntSupported: true },
  { id: '9', name: '🇺🇸 美国原节点(改号)', identity: 'us01', type: 4, typeName: 'VLESS', shuntSupported: true },
];
const staleTarget = { kind: 'node', node_id: '3', identity: 'old_deleted', label_snapshot: '旧节点' };
const staleResolved = resolveNodeTarget(staleTarget, reusedNodes, cur);
assert.equal(staleResolved.status, 'missing', 'Must reject reused node_id when identity does not exist');
assert.ok(staleResolved.reason.includes('复用'));
const preserved = keyToTarget('node:3@old_deleted', reusedNodes, staleTarget);
assert.equal(preserved.identity, 'old_deleted', 'Editing rule must preserve broken identity rather than rebinding to de99');

const movedTarget = { kind: 'node', node_id: '3', identity: 'us01', label_snapshot: '美国 AI' };
const movedResolved = resolveNodeTarget(movedTarget, reusedNodes, cur);
assert.equal(movedResolved.status, 'rebound', 'Unique matching identity safely follows moved node_id');
assert.equal(movedResolved.node.id, '9');

// Unsupported protocol (NaïveProxy)
const naiveResolved = resolveNodeTarget({ kind: 'node', node_id: '7', identity: 'nv01' }, nodes, cur);
assert.equal(naiveResolved.status, 'unsupported');

// 9. Bug #11: Rule/card/target/sidecar quota enforcement blocks apply
const overQuotaProfiles = normalizeProfiles({
  ...createDefaultProfiles(),
  devices: [
    createDevice({
      mode: 7,
      id: 'xc_over',
      members: [{ match_mode: 'ip', ip: '192.168.3.90' }],
      rules: Array.from({ length: 5 }, (_, i) => createRule({ id: `rq_${i}`, name: `R${i}`, preset_id: 'ai', target: { kind: 'main' } })),
    }),
  ],
});
const qDiag = runRuleDiagnostics(overQuotaProfiles, { mainMode: 7, nodes, currentNode: cur, presets, limits: { maxRules: 3 } });
assert.ok(qDiag.errors.some((e) => e.category === 'quota'), 'Exceeding maxRules must produce blocking error');

// 10. Bug #13 & #14: Real `chnlist` preset for CN direct + unrelated direct rule does NOT suppress global warning!
const cnRule = createCnDirectRule(presets);
assert.equal(cnRule?.preset_id, 'chnlist', 'CN direct rule must use real preset_id chnlist');
assert.equal(createCnDirectRule([{ id: 'ai', name: 'AI' }]), null, 'Missing chnlist must return null instead of faking');

const btDirectOnly = [createRule({ name: 'BT', match_type: 'protocol', protocol: ['bittorrent'], target: { kind: 'direct' } })];
assert.equal(hasCnDirectProtection(btDirectOnly, presets), false, 'BT direct must NOT satisfy CN direct protection');
assert.equal(hasCnDirectProtection([cnRule], presets), true, 'chnlist direct satisfies CN direct protection');
const shadowedCn = [
  createRule({ name: 'AllProxy', match_type: 'any', network: 'tcp,udp', port: '', target: { kind: 'main' } }),
  cnRule,
];
assert.equal(hasCnDirectProtection(shadowedCn, presets), false, 'CN direct shadowed by earlier catch-all must NOT satisfy protection');

// 11. Bug #15: Accurate Xray physical rule preview (domain+IP split into 2 rules, block -> reject, real presets)
const mixedCustomRule = createRule({
  name: 'Mixed',
  match_type: 'custom',
  custom_domains: ['domain:example.com'],
  custom_ips: ['1.1.1.1/32'],
  target: { kind: 'block' },
});
const physMixed = buildXrayPhysicalRules(mixedCustomRule, { inboundTag: 'in_xc_pc', presets, nodes, currentNode: cur });
assert.equal(physMixed.length, 2, 'Custom rule with BOTH domain and IP must split into 2 physical Xray rules');
assert.equal(physMixed[0].outboundTag, 'reject', 'block target must map to reject outboundTag');
assert.ok(physMixed[0].domain && !physMixed[0].ip);
assert.ok(physMixed[1].ip && !physMixed[1].domain);

const physChn = buildXrayPhysicalRules(cnRule, { inboundTag: 'tproxy-in', presets, nodes, currentNode: cur });
assert.equal(physChn.length, 2, 'chnlist has both site:[cn] and ip:[cn,private], producing 2 physical rules');
assert.deepEqual(physChn[0].domain, ['geosite:cn']);
assert.deepEqual(physChn[1].ip, ['geoip:cn', 'geoip:private']);

// 12. Tier 0-4 Artifact-Diff Pre-Apply Planner
const baseP = JSON.parse(JSON.stringify(profiles));
// Tier 0: outbound_order only
const tier0P = JSON.parse(JSON.stringify(profiles));
device(tier0P, 'xc_pc').outbound_order = ['node:5', 'direct', 'block'];
const plan0 = computeApplyPlan(baseP, tier0P, { mainMode: 7, proxyIpv6: true, nodes, currentNode: cur, presets });
assert.equal(plan0.tier, 0);
assert.equal(plan0.needsRestart, false);

// Tier 1: rule target swap between already-loaded nodes
const tier1P = JSON.parse(JSON.stringify(profiles));
device(tier1P, 'xc_pc').rules[1].target = { kind: 'node', node_id: '1', identity: 'hk01' };
const plan1 = computeApplyPlan(baseP, tier1P, { mainMode: 7, proxyIpv6: true, nodes, currentNode: cur, presets });
assert.equal(plan1.tier, 1);
assert.equal(plan1.changedRuleCount, 1);

// Tier 3: on_demand rule domain change
const tier3P = JSON.parse(JSON.stringify(profiles));
device(tier3P, 'xc_tv').rules.push(createRule({ name: 'GitHub', preset_id: 'github', target: { kind: 'node', node_id: '2', identity: 'sg01' } }));
const plan3 = computeApplyPlan(baseP, tier3P, { mainMode: 7, proxyIpv6: true, nodes, currentNode: cur, presets });
assert.equal(plan3.tier, 3);

// Tier 4: adding new Xray device card (new inbound port topology)
const tier4P = JSON.parse(JSON.stringify(profiles));
tier4P.devices.push(createDevice({ mode: 7, id: 'xc_new', name: 'NewDev', members: [{ match_mode: 'ip', ip: '192.168.3.200' }] }));
const plan4 = computeApplyPlan(baseP, tier4P, { mainMode: 7, proxyIpv6: true, nodes, currentNode: cur, presets });
assert.equal(plan4.tier, 4);
assert.equal(plan4.needsRestart, true);

// 13. Upgraded Traffic Tracer: NO fake `domain.includes(preset_id)`, CIDR/IPv6/MAC strictness, Running vs Draft diff
// "my-ai-blog.com" contains "ai" substring, MUST NOT falsely match `ai` preset!
const tFakeAi = traceTraffic(
  profiles,
  { family: 'ipv4', ip: '192.168.3.10', mac: 'D8:BB:C1:44:55:66', targetType: 'domain', domain: 'my-ai-blog.com', network: 'tcp', port: 443 },
  { mainMode: 7, proxyIpv6: true, presets, nodes, currentNode: cur }
);
assert.equal(tFakeAi.cardId, 'xc_pc');
assert.equal(tFakeAi.ruleId, '__default__', 'Must NOT falsely match preset_id substring "ai" in my-ai-blog.com');

// Real sample domain `chatgpt.com` matches `ai` preset
const tRealAi = traceTraffic(
  profiles,
  { family: 'ipv4', ip: '192.168.3.10', mac: 'D8:BB:C1:44:55:66', targetType: 'domain', domain: 'chatgpt.com', network: 'tcp', port: 443 },
  { mainMode: 7, proxyIpv6: true, presets, nodes, currentNode: cur }
);
assert.equal(tRealAi.cardId, 'xc_pc');
assert.equal(tRealAi.ruleId, 'r_pc_ai');

// One priority list: the same source hits a dedicated device or a wider
// bypass depending on order. Switching the main mode only sleeps the former.
{
  const dedicated = structuredClone(device(profiles, 'xc_pc'));
  const bypass = createDevice({ id: 'lan', mode: 0, members: [{ ip: '192.168.3.0/24', match_mode: 'ip' }] });
  const data = { ...profiles, devices: [dedicated, bypass] };
  const query = { family: 'ipv4', ip: dedicated.members[0].ip, mac: dedicated.members[0].mac, targetType: 'domain', domain: 'chatgpt.com', network: 'tcp', port: 443 };
  const trace = mainMode => traceTraffic(data, query, { mainMode, proxyIpv6: true, presets, nodes, currentNode: cur });
  const hit = mainMode => queryEntityReferences(data, { kind: 'node', id: '3', identity: 'us01' }, nodes, cur, mainMode)
    .find(h => h.ruleId === 'r_pc_ai');
  assert.equal(trace(7).cardType, 'device');
  assert.equal(trace(7).ruleId, 'r_pc_ai');
  assert.equal(hit(7).active, true);
  // Mode-7 device card remains active under Mode 2 as well.
  assert.equal(trace(2).cardId, 'xc_pc');
  assert.equal(trace(2).ruleId, 'r_pc_ai');
  assert.equal(hit(2).active, true);
  assert.equal(trace(7).cardId, 'xc_pc');
  data.devices.reverse();
  assert.equal(trace(7).cardId, 'lan');
  data.devices.reverse();
  dedicated.mode = 0;
  assert.equal(hit(7).active, false);
  assert.match(trace(7).outboundLabel, /直连/);
  dedicated.mode = 7;
  assert.equal(trace(7).ruleId, 'r_pc_ai');
}

// Missing MAC for ip_mac card produces insufficient certainty instead of silent false hit
const tNoMac = traceTraffic(
  profiles,
  { family: 'ipv4', ip: '192.168.3.10', mac: '', targetType: 'domain', domain: 'chatgpt.com', network: 'tcp', port: 443 },
  { mainMode: 7, proxyIpv6: true, presets, nodes, currentNode: cur }
);
assert.equal(tNoMac.certainty, 'insufficient');

// Running vs Draft comparison detects outbound change
const tRealAiDraft = traceTraffic(
  tier1P,
  { family: 'ipv4', ip: '192.168.3.10', mac: 'D8:BB:C1:44:55:66', targetType: 'domain', domain: 'chatgpt.com', network: 'tcp', port: 443 },
  { mainMode: 7, proxyIpv6: true, presets, nodes, currentNode: cur }
);
const cmp = compareTraceResults(tRealAi, tRealAiDraft);
assert.equal(cmp.changed, true);

// 14. Reference back-query distinguishes dynamic_main vs fixed_node
const hkRefs = queryEntityReferences(profiles, { kind: 'node', id: '1', identity: 'hk01' }, nodes, cur);
assert.ok(hkRefs.some((h) => h.bindingType === 'fixed_node'), 'PC YouTube fixed to hk01');
assert.ok(hkRefs.some((h) => h.bindingType === 'dynamic_main'), 'Remaining default follows main (currently hk01)');

// 15. Stats normalizer aligns with real ss_shunt_stats.sh (summary.traffic_ready)
const normStats = normalizeTrafficStats(bridge.getTrafficStats());
assert.equal(normStats.ready, true);
assert.equal(normalizeTrafficStats({ summary: { traffic_ready: 0 } }).ready, false);

// 16. Existing core behaviors & formatters
assert.equal(ipMatchesCidr('192.168.3.10', '192.168.3.0/24'), true);
assert.equal(ipMatchesCidr('2001:db8::abcd', '2001:db8::/32'), true);
assert.equal(getDeviceIpStackStatus(device(profiles, 'xc_pc'), { proxyIpv6: true }).label, 'IPv4 + IPv6');
// The NAS is the same device for both families, including temporary IPv6 addresses.
{
  const nas = device(profiles, 'xc_nas');
  const lan = bridge.getLanDevices().find(d => d.ip === nas.members[0].ip);
  assert.equal(nas.members[0].mac, lan.mac);
  assert.equal(getDeviceIpStackStatus(nas, { proxyIpv6: true }).dualStack, true);
  const query = (ip, mac = lan.mac, options = {}) => traceTraffic(profiles, {
    family: ip.includes(':') ? 'ipv6' : 'ipv4', ip, mac, targetType: 'domain', domain: 'github.com',
    network: 'tcp', protocol: 'tls', port: 443,
  }, { mainMode: 7, proxyIpv6: true, nodes, presets, currentNode: cur, ...options });
  for (const ip of [lan.ip, '2001:db8::88', '2001:db8::7:92ad']) {
    const path = query(ip);
    assert.equal(path.cardId, nas.id);
    assert.equal(path.ruleId, 'r_nas_gh');
    assert.equal(path.outboundLabel, nodes.find(n => n.identity === 'sg01').name);
  }
  for (const ip of [lan.ip, '2001:db8::88']) {
    assert.notEqual(query(ip, '02:11:22:33:44:55').cardId, nas.id);
  }
  assert.notEqual(query('192.168.3.89').cardId, nas.id);
  assert.equal(query('2001:db8::88', lan.mac, { proxyIpv6: false }).cardType, 'system');
  assert.equal(query('2001:db8::88', lan.mac, { capabilities: { xtMacV6: false } }).cardId, 'remaining_xray');
  for (const match_mode of ['ip', 'ip_mac']) {
    const old = structuredClone(nas);
    old.members[0].match_mode = match_mode;
    old.members[0].ipv6_mode = 'skip';
    assert.equal(getDeviceIpStackStatus(old, { proxyIpv6: true }).shortLabel, '仅匹配 IPv4');
  }
}

// 16b. Multi-member policy cards (LAN + Tailscale), standby 0-member templates, Tier 2 member hot-reload, & privacy-free template sharing
{
  const phoneCard = device(profiles, 'xc_phone');
  assert.equal(phoneCard.members.length, 2);
  assert.equal(formatCardMembersSummary(phoneCard), '2 台设备');
  // Both home LAN IP+MAC and remote Tailscale 100.70.172.84 hit xc_phone -> r_ph_ai
  const tHome = traceTraffic(profiles, { family: 'ipv4', ip: '192.168.3.131', mac: 'A4:C3:F0:77:11:22', targetType: 'domain', domain: 'chatgpt.com', network: 'tcp', port: 443 }, { mainMode: 7, proxyIpv6: true, nodes, presets, currentNode: cur });
  const tTs = traceTraffic(profiles, { family: 'ipv4', ip: '100.70.172.84', mac: '', targetType: 'domain', domain: 'chatgpt.com', network: 'tcp', port: 443 }, { mainMode: 7, proxyIpv6: true, nodes, presets, currentNode: cur });
  assert.equal(tHome.cardId, 'xc_phone');
  assert.equal(tHome.ruleId, 'r_ph_ai');
  assert.equal(tTs.cardId, 'xc_phone');
  assert.equal(tTs.ruleId, 'r_ph_ai');
  // Adding a 3rd member to an already-active card triggers Tier 2 firewall-only hot reload (NO Xray restart!)
  const addedMember = structuredClone(profiles);
  device(addedMember, 'xc_phone').members.push(createMember({ id: 'm_ph_ipad', label: 'iPad Tailscale', match_mode: 'ip', ip: '100.70.172.105' }));
  const memberPlan = computeApplyPlan(profiles, addedMember, { mainMode: 7, proxyIpv6: true, nodes, presets, currentNode: cur });
  assert.equal(memberPlan.tier, 2);
  assert.equal(memberPlan.needsRestart, false);
  // Siblings in same card NEVER self-conflict; cross-card member shadow reports exact memberId!
  const multiConflicts = analyzeCardConflicts({
    ...createDefaultProfiles(),
    devices: [
      createDevice({ id: 'top_grp', mode: 7, members: [
        createMember({ id: 'm_a', match_mode: 'ip', ip: '192.168.3.0/24' }),
        createMember({ id: 'm_b', match_mode: 'ip', ip: '192.168.3.10' }),
      ] }),
      createDevice({ id: 'bot_grp', mode: 7, members: [
        createMember({ id: 'm_c', match_mode: 'ip', ip: '192.168.3.20' }),
        createMember({ id: 'm_d', match_mode: 'ip', ip: '100.70.172.84' }),
      ] }),
    ],
  }, { proxyIpv6: false });
  assert.equal(multiConflicts.has('top_grp'), false, 'Siblings inside same policy card must not self-conflict');
  assert.equal(multiConflicts.get('bot_grp')?.level, 'partial_overlap');
  assert.equal(multiConflicts.get('bot_grp')?.memberConflicts?.m_c?.level, 'full_shadow');
  assert.equal(multiConflicts.get('bot_grp')?.memberConflicts?.m_d, undefined);
  // 0-member standby template is valid, dormant, and does not consume Xray quota
  const standby = createDevice({ id: 'tpl_only', name: '待命流媒体策略', mode: 7, members: [] });
  assert.equal(isCardStandby(standby), true);
  assert.equal(isDeviceActive(standby, 7), false);
  assert.equal(formatCardMembersSummary(standby), '待命模板');
  assert.equal(validateProfileStructure({ ...createDefaultProfiles(), devices: [standby] }).ok, true);
  // Privacy-free template export strips all device IPs/MACs and concrete node IDs/identities
  const exported = exportPolicyTemplate(phoneCard, nodes, presets);
  const jsonText = JSON.stringify(exported);
  assert.ok(!jsonText.includes('192.168.3.131'), 'Template must strip LAN IPs');
  assert.ok(!jsonText.includes('100.70.172.84'), 'Template must strip Tailscale IPs');
  assert.ok(!jsonText.includes('A4:C3:F0:77:11:22'), 'Template must strip MACs');
  assert.ok(!jsonText.includes('us01'), 'Template must strip node identities');
  assert.equal(exported.slots.length, 2);
  const parsed = parsePolicyTemplate(jsonText);
  assert.equal(parsed.ok, true);
  const imported = instantiatePolicyTemplate(parsed.template, {
    slotBindings: { slot_1: 'node:4@jp02', slot_2: 'direct' },
    members: [createMember({ label: '测试机', match_mode: 'ip', ip: '192.168.9.9' })],
    name: '导入后的手机策略',
    nodes,
  });
  assert.equal(validateProfileStructure({ ...createDefaultProfiles(), devices: [imported] }).ok, true);
  assert.equal(imported.rules[0].target.identity, 'jp02');
  assert.equal(imported.rules[1].target.kind, 'direct');
  assert.equal(imported.members.length, 1);
}
assert.equal(getDeviceIpStackStatus(device(profiles, 'kc_switch'), { proxyIpv6: true }).label, 'IPv4 + IPv6');
assert.equal(getProxyCoreLabel({ type: 9, typeName: 'AnyTLS' }, 2), 'AnyTLS 代理');
assert.equal(analyzeCardConflicts(profiles).has('xc_pc'), false);
assert.equal(isOnDemandProtocolUnsupported({ match_type: 'protocol', protocol: ['bittorrent'], target: { kind: 'block' } }), true);
assert.equal(isOnDemandProtocolUnsupported({ match_type: 'custom', custom_domains: ['regexp:^foo$'], custom_ips: [], target: { kind: 'main' } }), true);
assert.equal(formatBytes(1536), '1.50 KB');
assert.deepEqual(formatLatency('42'), { text: '42ms', level: 'fast' });
assert.deepEqual(formatLatency('timeout'), { text: '超时', level: 'bad' });

// 17. Compiled production bundle integrity & NO-Mock guard
const jsPath = path.join(repoRoot, 'webs/dist/shunt-v2.js');
const cssPath = path.join(repoRoot, 'webs/dist/shunt-v2.css');
const jsText = fs.readFileSync(jsPath, 'utf8');
const cssText = fs.readFileSync(cssPath, 'utf8');
assert.ok(jsText.includes('FssShuntV2'), 'Built IIFE must expose FssShuntV2');
assert.ok(!jsText.includes('createMockBridge'), 'Production IIFE MUST NOT bundle createMockBridge');
assert.ok(!jsText.includes('模拟读取超时'), 'Production IIFE MUST NOT contain mock bridge strings');
assert.ok(cssText.includes('.fss-adv-shunt'), 'Built CSS must scope under .fss-adv-shunt');
assert.ok(!cssText.includes(':root{') && !cssText.includes(':root {'), 'Built CSS MUST NOT pollute global :root');
assert.ok(cssText.includes('@container'), 'Built CSS must use container queries');
assert.ok(cssText.includes('prefers-reduced-motion'), 'Built CSS must honor prefers-reduced-motion');

console.log('PASS: all 17 regression & feature suites passed (schema, diagnostics, planner, tracer, references, bundle)');
