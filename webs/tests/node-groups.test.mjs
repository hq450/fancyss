// Phase 2 Node Groups unit & cross-tab integration tests.
// Covers schema v2 node_groups/main_target validation, dynamic regex evaluation,
// naive exclusion, Tier 1 hot-reorder vs Tier 4 observatory change, traffic tracer,
// and shared reactive useShuntStore cross-tab sync + live override/probe RPCs.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { parse, compileScript, compileTemplate } from 'vue/compiler-sfc';
import {
  DEFAULT_GROUP_PROBE,
  buildOrderedOutbounds,
  buildXrayPhysicalRules,
  computeApplyPlan,
  createDefaultProfiles,
  createNodeGroup,
  createRule,
  evaluateGroupMembers,
  groupUsageReferences,
  keyToTarget,
  normalizeProfiles,
  resolveNodeTarget,
  runRuleDiagnostics,
  targetToKey,
  traceTraffic,
  validateProfileStructure,
} from '../src/shunt/schema.js';
import { createMockBridge } from '../src/shunt/bridge.js';
import { getHintContent } from '../src/shunt/hints.js';
import { useShuntStore } from '../src/shared/useShuntStore.js';

// 1. Verify NodeGroupsApp.vue and GroupEditorModal.vue SFC compile cleanly with 0 template errors
for (const name of ['NodeGroupsApp', 'GroupEditorModal', 'AdvancedShuntApp', 'FlowBoard', 'RuleEditorModal', 'DeviceEditorModal', 'DeviceCard']) {
  const filename = name + '.vue';
  const { descriptor } = parse(readFileSync(new URL('../src/components/' + filename, import.meta.url), 'utf8'), { filename });
  compileScript(descriptor, { id: name });
  const tpl = compileTemplate({ id: name, filename, source: descriptor.template.content });
  assert.deepEqual(tpl.errors, [], `${filename} template compile errors`);
}

const bridge = createMockBridge();
const loaded = await bridge.loadProfiles();
assert.equal(loaded.ok, true);
const nodes = bridge.getNodes();
const cur = bridge.getCurrentNode();
const presets = bridge.getPresets();
const profiles = loaded.profiles;

// 2. Demo fixture loads 3 node groups and passes strict Schema v2 validation
assert.equal(profiles.node_groups.length, 3);
assert.equal(validateProfileStructure(profiles).ok, true);
assert.equal(normalizeProfiles(profiles).node_groups.length, 3);

// 3. Dynamic regex evaluation: includes 香港|台湾, excludes naive/expired, respects pinned_members
const dynGrp = createNodeGroup({
  id: 'grp_dyn_test',
  name: '动态测试',
  strategy: 'least_load',
  source_mode: 'dynamic',
  pinned_members: [{ node_id: '5', identity: 'vps1', label_snapshot: 'VPS' }],
  selector: { groups: [], include_regex: '香港|台湾|Naïve', exclude_regex: '过期', protocols: [], max_members: 6 },
});
const ev = evaluateGroupMembers(dynGrp, nodes);
assert.equal(ev.regexError, '');
assert.deepEqual(ev.validMembers.map((m) => m.nodeId), ['5', '1', '6'], 'Pinned VPS first, then HK & TW; NaïveProxy #7 excluded!');
assert.equal(ev.validMembers[0].pinned, true);

// Invalid regex reports clear error without throwing
const badRegexGrp = createNodeGroup({
  id: 'grp_bad_rx',
  name: '坏正则',
  strategy: 'least_ping',
  source_mode: 'dynamic',
  selector: { include_regex: '[unclosed', exclude_regex: '', groups: [], protocols: [], max_members: 4 },
});
const badEv = evaluateGroupMembers(badRegexGrp, nodes);
assert.ok(badEv.regexError.length > 0);
assert.equal(badEv.validMembers.length, 0);

// 4. Target key/resolution & physical Xray balancerTag rule compilation
const grpTarget = keyToTarget('group:grp_us_ai', nodes, null, profiles.node_groups);
assert.deepEqual(grpTarget, { kind: 'group', group_id: 'grp_us_ai', label_snapshot: '🇺🇸 美国 AI 主备组' });
assert.equal(targetToKey(grpTarget), 'group:grp_us_ai');
const resolved = resolveNodeTarget(grpTarget, nodes, cur, [], profiles.node_groups);
assert.equal(resolved.status, 'exact');
assert.equal(resolved.balancerTag, 'bal_grp_us_ai');
assert.equal(resolved.memberCount, 2);

const grpRule = createRule({
  id: 'r_grp_test',
  name: 'AI 分组',
  match_type: 'preset',
  preset_id: 'ai',
  target: grpTarget,
});
const phys = buildXrayPhysicalRules(grpRule, { inboundTag: 'in_xc_pc', presets, nodes, currentNode: cur, nodeGroups: profiles.node_groups });
assert.equal(phys.length, 1);
assert.equal(phys[0].balancerTag, 'bal_grp_us_ai');
assert.equal(phys[0].outboundTag, undefined, 'Group rule must emit balancerTag, not outboundTag');

// Outbound ordering renders group card with purple stroke & balancerTag
const ordered = buildOrderedOutbounds([grpRule], { kind: 'main' }, [], nodes, cur, { nodeGroups: profiles.node_groups });
const grpOb = ordered.find((o) => o.kind === 'group');
assert.ok(grpOb);
assert.equal(grpOb.balancerTag, 'bal_grp_us_ai');
assert.equal(grpOb.color.stroke, '#a78bfa');

// 5. Tier 1 hot-reorder vs Tier 4 observatory selector change
const baseP = structuredClone(profiles);
// Reordering members inside grp_us_ai (same observed set {proxy3, proxy5}) -> Tier 1 hot reload!
const hotReorder = structuredClone(profiles);
hotReorder.node_groups[0].members.reverse();
const planHot = computeApplyPlan(baseP, hotReorder, { mainMode: 7, proxyIpv6: true, nodes, currentNode: cur, presets });
assert.equal(planHot.ok, true);
assert.equal(planHot.tier, 1, 'Reordering failover priority among already-observed members must be Tier 1 hot reload');
assert.equal(planHot.needsRestart, false);

// Switching strategy failover -> least_ping on active group -> Tier 1 hot reload!
const hotStrat = structuredClone(profiles);
hotStrat.node_groups[0].strategy = 'least_ping';
const planStrat = computeApplyPlan(baseP, hotStrat, { mainMode: 7, proxyIpv6: true, nodes, currentNode: cur, presets });
assert.equal(planStrat.ok, true);
assert.equal(planStrat.tier, 1);

// Adding a brand new un-observed node (proxy4) to active grp_us_ai -> Tier 4 (observatory subjectSelector changed)!
const coldAdd = structuredClone(profiles);
coldAdd.node_groups[0].members.push({ node_id: '4', identity: 'jp02', label_snapshot: '🇯🇵 日本 东京 02' });
const planCold = computeApplyPlan(baseP, coldAdd, { mainMode: 7, proxyIpv6: true, nodes, currentNode: cur, presets });
assert.equal(planCold.ok, true);
assert.equal(planCold.tier, 4, 'Expanding observatory subjectSelector must escalate to Tier 4');

// Binding global main_target to an active group in Mode 2 triggers Xray engine (usesXray) cleanly
const mode2Base = normalizeProfiles(createDefaultProfiles());
const mode2WithGrp = normalizeProfiles({
  ...createDefaultProfiles(),
  node_groups: [createNodeGroup({
    id: 'grp_m2',
    name: '主出口容灾',
    strategy: 'failover',
    source_mode: 'manual',
    members: [
      { node_id: '1', identity: 'hk01', label_snapshot: 'HK' },
      { node_id: '2', identity: 'sg01', label_snapshot: 'SG' },
    ],
  })],
  main_target: { kind: 'group', group_id: 'grp_m2', label_snapshot: '主出口容灾' },
});
const diagM2 = runRuleDiagnostics(mode2WithGrp, { mainMode: 2, proxyIpv6: false, nodes, currentNode: cur, presets });
assert.equal(diagM2.errors.length, 0);
const planM2 = computeApplyPlan(mode2Base, mode2WithGrp, { mainMode: 2, proxyIpv6: false, nodes, currentNode: cur, presets });
assert.equal(planM2.ok, true);
assert.equal(planM2.tier, 4);

// 6. Traffic Tracer displays Node Group label accurately
const traced = traceTraffic(
  profiles,
  { family: 'ipv4', ip: '192.168.3.10', mac: 'D8:BB:C1:44:55:66', targetType: 'domain', domain: 'chatgpt.com', network: 'tcp', port: 443 },
  { mainMode: 7, proxyIpv6: true, presets, nodes, currentNode: cur }
);
assert.equal(traced.ruleId, 'r_pc_ai');
assert.match(traced.outboundLabel, /节点分组 · .*美国 AI 主备组/);

// Usage back-query catches rules + main_target
const usages = groupUsageReferences(profiles, 'grp_us_ai', 7);
assert.ok(usages.length >= 2);

// 7. Shared reactive store cross-tab sync + live overrideGroup / probeGroups RPCs
const storeA = useShuntStore(bridge, false);
const storeB = useShuntStore(bridge, false);
assert.equal(storeA, storeB, 'AdvancedShuntApp and NodeGroupsApp must share the exact same reactive store instance');
const detachA = storeA.attach();
const detachB = storeB.attach();
await detachA.ready;
assert.equal(storeA.loadState.value, 'ok');
assert.equal(storeB.nodeGroups.value.length, 3);

// Live overrideGroup updates observatory reactively across both tabs
await storeA.overrideGroup('grp_us_ai', 'proxy5');
assert.equal(storeB.observatory.value.balancers.bal_grp_us_ai.override_target, 'proxy5');
await storeA.overrideGroup('grp_us_ai', '');
assert.equal(storeB.observatory.value.balancers.bal_grp_us_ai.override_target, '');

// Live probeGroups updates observatory reactively, sets probing=true while in-flight, and bumps lastProbedAt
const prevProbedAt = storeA.lastProbedAt.value;
await storeA.probeGroups();
assert.equal(storeA.probing.value, false);
assert.ok(storeA.lastProbedAt.value > prevProbedAt, 'lastProbedAt must bump after probeGroups completes');
assert.ok(storeB.observatory.value.byTag.get('proxy3')?.alive === true);

// 8. Default probe URL uses plaintext HTTP 204 (avoiding TLS handshake overhead) & observatory hint exists
assert.equal(DEFAULT_GROUP_PROBE.url, 'http://www.gstatic.com/generate_204');
const probeHint = getHintContent('node_group_probe');
assert.ok(probeHint && probeHint.title && probeHint.table?.rows?.length >= 3, 'node_group_probe hint must exist');

detachA();
detachB();
console.log('PASS: Phase 2 Node Groups schema, regex, balancer compilation, Tier 1/4 diff, tracer, SFCs and shared store verified');
