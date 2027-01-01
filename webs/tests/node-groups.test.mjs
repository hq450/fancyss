// Phase 2 Node Groups unit & cross-tab integration tests.
// Covers schema v2 node_groups/main_target validation, dynamic regex evaluation,
// naive exclusion, Tier 1 hot-reorder vs Tier 4 observatory change, traffic tracer,
// and shared reactive useShuntStore cross-tab sync + live override/probe RPCs.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { parse, compileScript, compileTemplate } from 'vue/compiler-sfc';
import {
  DEFAULT_GROUP_PROBE,
  GROUP_CONNECTIVITY_URL_OPTIONS,
  GROUP_PROBE_URL_OPTIONS,
  GROUP_STRATEGIES,
  buildOrderedOutbounds,
  buildXrayPhysicalRules,
  computeApplyPlan,
  createDefaultProfiles,
  createNodeGroup,
  createRule,
  evaluateGroupMembers,
  formatPhysicalNodeOptionLabel,
  formatVirtualNodeOptionLabel,
  groupUsageReferences,
  isValidSingleLineText,
  keyToTarget,
  normalizeProfiles,
  resolveMainTargetInfo,
  resolveNodeTarget,
  runRuleDiagnostics,
  sanitizeSingleLineText,
  targetToKey,
  traceTraffic,
  truncateSingleLineText,
  validateProfileStructure,
} from '../src/shunt/schema.js';
import { parseClashProxyGroups } from '../src/shunt/clash-import.js';
import { parseShareUriToNodeForm } from '../src/shunt/node-form-schema.js';
import { createMockBridge } from '../src/shunt/bridge.js';
import { getHintContent } from '../src/shunt/hints.js';
import { extractHintPlainText, normalizeHintContent } from '../src/shunt/hintRichText.js';
import { useShuntStore } from '../src/shared/useShuntStore.js';

// 1. Verify NodesApp.vue, AccountSettingsApp.vue, GroupEditorModal.vue and shunt SFCs compile cleanly with 0 template errors
for (const name of ['NodesApp', 'AccountSettingsApp', 'GroupEditorModal', 'AdvancedShuntApp', 'FlowBoard', 'RuleEditorModal', 'DeviceEditorModal', 'DeviceCard']) {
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

// 3. Explicit ordered member evaluation: skips NaïveProxy, preserves order, and strictly rejects removed dynamic/selector fields
const explicitGrp = createNodeGroup({
  id: 'grp_explicit_test',
  name: '显式成员测试',
  strategy: 'least_load',
  members: [
    { node_id: '5', identity: 'vps1', label_snapshot: 'VPS' },
    { node_id: '1', identity: 'hk01', label_snapshot: 'HK' },
    { node_id: '6', identity: 'tw01', label_snapshot: 'TW' },
    { node_id: '7', identity: 'nv01', label_snapshot: 'Naïve' },
  ],
});
const ev = evaluateGroupMembers(explicitGrp, nodes);
assert.deepEqual(ev.validMembers.map((m) => m.nodeId), ['5', '1', '6'], 'Preserves explicit order and skips unsupported NaïveProxy #7');
assert.equal(ev.unresolvedCount, 1);
assert.equal('source_mode' in explicitGrp, false, 'Cleaned schema must not emit source_mode');
assert.equal('pinned_members' in explicitGrp, false, 'Cleaned schema must not emit pinned_members');
assert.equal('selector' in explicitGrp, false, 'Cleaned schema must not emit selector');

// 3b. Manual strategy validates selected_member and falls back to first member
const manualGrp = createNodeGroup({
  id: 'grp_manual_sel',
  name: '手动选择测试',
  strategy: 'manual',
  members: [
    { node_id: '1', identity: 'hk01', label_snapshot: 'HK' },
    { node_id: '2', identity: 'sg01', label_snapshot: 'SG' },
  ],
  selected_member: { node_id: '2', identity: 'sg01', label_snapshot: 'SG' },
});
const evManual = evaluateGroupMembers(manualGrp, nodes);
assert.equal(evManual.selectedMember?.nodeId, '2');
assert.equal(evManual.selectedMember?.tag, 'proxy2');
const manualDoc = normalizeProfiles({
  ...createDefaultProfiles(),
  node_groups: [manualGrp],
  main_target: { kind: 'group', group_id: 'grp_manual_sel', label_snapshot: '手动选择测试' },
});
assert.equal(validateProfileStructure(manualDoc).ok, true);

// Legacy source_mode / selector / pinned_members fields are strictly rejected (A->B clean cut)
const legacyDoc = structuredClone(manualDoc);
legacyDoc.node_groups[0].source_mode = 'dynamic';
assert.equal(validateProfileStructure(legacyDoc).ok, false, 'Legacy source_mode must be rejected');

// Built-in foreign 204 probe URL options cover all 12 3.5.11 generate_204 endpoints, plus China connectivity 204 options
assert.equal(GROUP_PROBE_URL_OPTIONS.length, 12);
assert.ok(GROUP_PROBE_URL_OPTIONS.every((o) => o.value.includes('generate_204')));
assert.equal(GROUP_PROBE_URL_OPTIONS[0].value, DEFAULT_GROUP_PROBE.url);
assert.equal(GROUP_CONNECTIVITY_URL_OPTIONS.length, 14);
assert.equal(GROUP_CONNECTIVITY_URL_OPTIONS[0].value, '');
assert.ok(GROUP_CONNECTIVITY_URL_OPTIONS.slice(1).every((o) => o.value.includes('generate_204')));

// Per-strategy optimal Xray dual-track probe defaults
const llDefault = createNodeGroup({ strategy: 'least_load', name: 'LL' });
assert.equal(llDefault.probe.interval_sec, 60);
assert.equal(llDefault.probe.sampling, 6);
assert.equal(llDefault.probe.max_rtt_ms, 1000);
assert.equal(llDefault.probe.tolerance_pct, 1);
assert.equal(llDefault.probe.fast_enabled, true);
assert.equal(llDefault.probe.fast_interval_level, 2);
assert.equal(llDefault.probe.fast_c1_enabled, true);
assert.equal(llDefault.probe.fast_c1_count, 3);
assert.equal(llDefault.probe.compete_enabled, true);
assert.equal(llDefault.probe.switch_tolerance_ms, 30);
assert.equal(llDefault.probe.switch_cooldown_sec, 180);
const foDefault = createNodeGroup({ strategy: 'failover', name: 'FO' });
assert.equal(foDefault.probe.interval_sec, 45);
assert.equal(foDefault.probe.timeout_ms, 2500);
assert.equal(foDefault.probe.sampling, 2);
assert.equal(foDefault.probe.fast_enabled, true);
assert.equal(foDefault.probe.failback_enabled, true);
const lpDefault = createNodeGroup({ strategy: 'least_ping', name: 'LP' });
assert.equal(lpDefault.probe.interval_sec, 60);
assert.equal(lpDefault.probe.sampling, 3);
assert.equal(lpDefault.probe.fast_enabled, true);
assert.equal(lpDefault.probe.compete_enabled, true);
assert.equal(lpDefault.probe.switch_tolerance_ms, 20);
assert.equal(lpDefault.probe.switch_cooldown_sec, 60);
const rrDefault = createNodeGroup({ strategy: 'round_robin', name: 'RR', probe: { fast_enabled: true } });
assert.equal(rrDefault.probe.interval_sec, 45);
assert.equal(rrDefault.probe.sampling, 2);
assert.equal(rrDefault.probe.fast_enabled, false, 'round_robin must keep fast_enabled disabled');
const manDefault = createNodeGroup({ strategy: 'manual', name: 'MAN', probe: { fast_enabled: true } });
assert.equal(manDefault.probe.interval_sec, 180);
assert.equal(manDefault.probe.sampling, 2);
assert.equal(manDefault.probe.fast_enabled, false, 'manual must keep fast_enabled disabled');

// Verify all dual-track Step 3 hint keys resolve cleanly
for (const hk of [
  'node_group_fast_yield', 'node_group_fast_enabled', 'node_group_fast_interval', 'node_group_fast_conditions',
  'node_group_slow_goal_least_load', 'node_group_slow_goal_least_ping', 'node_group_slow_goal_failover',
  'node_group_slow_goal_round_robin', 'node_group_slow_goal_manual',
  'node_group_compete_section', 'node_group_compete_enabled', 'node_group_switch_tolerance', 'node_group_switch_cooldown',
  'node_group_failback',
]) {
  assert.ok(getHintContent(hk)?.title, `Hint ${hk} must exist`);
}

// Custom connectivity, dual-track toggles, max_rtt_ms (including 0 = unlimited), and tolerance_pct validate cleanly
const tunedDoc = normalizeProfiles({
  ...createDefaultProfiles(),
  node_groups: [createNodeGroup({
    id: 'grp_tuned_ll',
    name: '精细调优组',
    strategy: 'least_load',
    members: [{ node_id: '1', identity: 'hk01', label_snapshot: 'HK' }],
    probe: {
      url: 'http://cp.cloudflare.com/generate_204',
      connectivity: 'http://connectivitycheck.platform.hicloud.com/generate_204',
      interval_sec: 45,
      timeout_ms: 2000,
      sampling: 4,
      max_rtt_ms: 0,
      tolerance_pct: 10,
      compete_enabled: false,
      switch_tolerance_ms: 5,
      switch_cooldown_sec: 0,
      fast_enabled: true,
      fast_interval_level: 1,
      fast_c1_enabled: true,
      fast_c1_count: 2,
      fast_c2_enabled: true,
      fast_c2_window: 10,
      fast_c2_limit: 3,
      fast_c3_enabled: true,
      fast_c3_window: 5,
      fast_c3_rtt_ms: 300,
    },
  })],
});
assert.equal(validateProfileStructure(tunedDoc).ok, true);
assert.equal(tunedDoc.node_groups[0].probe.max_rtt_ms, 0);
assert.equal(tunedDoc.node_groups[0].probe.tolerance_pct, 10);
assert.equal(tunedDoc.node_groups[0].probe.compete_enabled, false);
assert.equal(tunedDoc.node_groups[0].probe.switch_tolerance_ms, 5);
assert.equal(tunedDoc.node_groups[0].probe.switch_cooldown_sec, 0);
assert.equal(tunedDoc.node_groups[0].probe.fast_c1_count, 2);
assert.equal(tunedDoc.node_groups[0].probe.fast_c3_rtt_ms, 300);
assert.equal(tunedDoc.node_groups[0].probe.connectivity, 'http://connectivitycheck.platform.hicloud.com/generate_204');
const badTolDoc = structuredClone(tunedDoc);
badTolDoc.node_groups[0].probe.tolerance_pct = 120;
assert.equal(validateProfileStructure(badTolDoc).ok, false);
const badRttDoc = structuredClone(tunedDoc);
badRttDoc.node_groups[0].probe.max_rtt_ms = 50;
assert.equal(validateProfileStructure(badRttDoc).ok, false);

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

// Adding a brand new un-observed node (proxy4) to active grp_us_ai -> Tier 2 (hot ObservatoryService.UpdateConfig + AddOutboundJSON)!
const hotAdd = structuredClone(profiles);
hotAdd.node_groups[0].members.push({ node_id: '4', identity: 'jp02', label_snapshot: '🇯🇵 日本 东京 02' });
const planHotAdd = computeApplyPlan(baseP, hotAdd, { mainMode: 7, proxyIpv6: true, nodes, currentNode: cur, presets });
assert.equal(planHotAdd.ok, true);
assert.equal(planHotAdd.tier, 2, 'Expanding observatory subjectSelector is Tier 2 hot-reload');
assert.equal(planHotAdd.needsRestart, false);

// Binding global main_target to an active group in Mode 2 promotes redir-in listener to Xray engine (usesXray) cleanly
const mode2Base = normalizeProfiles(createDefaultProfiles());
const mode2WithGrp = normalizeProfiles({
  ...createDefaultProfiles(),
  node_groups: [createNodeGroup({
    id: 'grp_m2',
    name: '主出口容灾',
    strategy: 'failover',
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
assert.match(traced.outboundLabel, /虚拟节点 · .*美国 AI 主备组/);
assert.ok(!traced.outboundLabel.includes('⚡'));

// 6b. Virtual Node bound as main_target resolves cleanly across AdvancedShunt helpers (auto & manual)
{
  const mtAuto = { kind: 'group', group_id: 'grp_us_ai', label_snapshot: '🇺🇸 美国 AI 主备组' };
  const infoAuto = resolveMainTargetInfo(mtAuto, nodes, cur, profiles.node_groups);
  assert.equal(infoAuto.isVirtual, true);
  assert.equal(infoAuto.problem, '');
  assert.match(infoAuto.optionLabel, /美国 AI 主备组 \[主备容灾\]/);
  assert.ok(!infoAuto.optionLabel.includes('⚡'));
  assert.equal(
    formatVirtualNodeOptionLabel(profiles.node_groups[0], 1, 2),
    'V1. 【虚拟节点】🇺🇸 美国 AI 主备组 · 自动容灾 (2节点)'
  );
  assert.equal(
    formatPhysicalNodeOptionLabel({ id: '1', name: '🇭🇰 香港 01', typeName: 'SS', latency: '42' }, 1),
    '1. 【SS】🇭🇰 香港 01 · 42ms'
  );

  const resMain = resolveNodeTarget({ kind: 'main' }, nodes, cur, [], profiles.node_groups, mtAuto);
  assert.equal(resMain.kind, 'main');
  assert.equal(resMain.isVirtualMain, true);
  assert.equal(resMain.balancerTag, 'bal_grp_us_ai');
  assert.match(resMain.label, /美国 AI 主备组/);

  const obsList = buildOrderedOutbounds([], { kind: 'main' }, [], nodes, cur, {
    includeDefault: true,
    nodeGroups: profiles.node_groups,
    mainTarget: mtAuto,
  });
  assert.equal(obsList.length, 1);
  assert.equal(obsList[0].kind, 'main');
  assert.equal(obsList[0].isVirtualMain, true);
  assert.equal(obsList[0].balancerTag, 'bal_grp_us_ai');
  assert.equal(obsList[0].subLabel, '主备容灾');

  const physAuto = buildXrayPhysicalRules(
    createRule({ name: 'TestMain', preset_id: 'openai', target: { kind: 'main' } }),
    { inboundTag: 'tproxy-in', presets, nodes, currentNode: cur, nodeGroups: profiles.node_groups, mainTarget: mtAuto }
  );
  assert.equal(physAuto.length, 1);
  assert.equal(physAuto[0].balancerTag, 'bal_grp_us_ai');
  assert.equal(physAuto[0].outboundTag, undefined);

  // Pure Xray-native manual virtual node compiles as balancer (Scheme A: instant gRPC switch + observatory)
  const manualGrp = createNodeGroup({
    id: 'grp_manual_main',
    name: '手动主出口',
    strategy: 'manual',
    members: [
      { node_id: '1', identity: 'hk01', label_snapshot: '🇭🇰 香港 01' },
      { node_id: '2', identity: 'sg01', label_snapshot: '🇸🇬 新加坡 流媒体' },
    ],
    selected_member: { node_id: '2', identity: 'sg01', label_snapshot: '🇸🇬 新加坡 流媒体' },
  });
  const mtManual = { kind: 'group', group_id: 'grp_manual_main', label_snapshot: '手动主出口' };
  const physManual = buildXrayPhysicalRules(
    createRule({ name: 'TestManualMain', preset_id: 'openai', target: { kind: 'main' } }),
    { inboundTag: 'tproxy-in', presets, nodes, currentNode: cur, nodeGroups: [...profiles.node_groups, manualGrp], mainTarget: mtManual }
  );
  assert.equal(physManual.length, 1);
  assert.equal(physManual[0].balancerTag, 'bal_grp_manual_main');
  assert.equal(physManual[0].outboundTag, undefined);

  // Manual virtual node with sidecar count exceeding maxTuic quota falls back to single-outbound
  const sidecarNodes = [
    ...nodes,
    { id: '97', type: 7, name: '🇯🇵 TUIC 01', identity: 'tuic97', shuntSupported: true },
    { id: '98', type: 7, name: '🇯🇵 TUIC 02', identity: 'tuic98', shuntSupported: true },
    { id: '99', type: 7, name: '🇯🇵 TUIC 03', identity: 'tuic99', shuntSupported: true },
  ];
  const manualSidecarGrp = createNodeGroup({
    id: 'grp_manual_sc',
    name: '旁路超限手动组',
    strategy: 'manual',
    members: [
      { node_id: '97', identity: 'tuic97', label_snapshot: '🇯🇵 TUIC 01' },
      { node_id: '98', identity: 'tuic98', label_snapshot: '🇯🇵 TUIC 02' },
      { node_id: '99', identity: 'tuic99', label_snapshot: '🇯🇵 TUIC 03' },
    ],
    selected_member: { node_id: '99', identity: 'tuic99', label_snapshot: '🇯🇵 TUIC 03' },
  });
  const physManualSc = buildXrayPhysicalRules(
    createRule({ name: 'TestManualSc', preset_id: 'openai', target: { kind: 'group', group_id: 'grp_manual_sc' } }),
    { inboundTag: 'tproxy-in', presets, nodes: sidecarNodes, currentNode: cur, nodeGroups: [...profiles.node_groups, manualSidecarGrp], mainTarget: null }
  );
  assert.equal(physManualSc.length, 1);
  assert.equal(physManualSc[0].outboundTag, 'proxy99');
  assert.equal(physManualSc[0].balancerTag, undefined);
}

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

// 8. Default probe URL uses plaintext HTTP 204 (avoiding TLS handshake overhead) & observatory + per-strategy hints exist
assert.equal(DEFAULT_GROUP_PROBE.url, 'http://www.gstatic.com/generate_204');
const probeHint = normalizeHintContent(getHintContent('node_group_probe'));
assert.ok(probeHint && probeHint.title && probeHint.blocks.some((b) => b.type === 'table' && b.rows.length >= 3), 'node_group_probe hint must exist');

const stratOverview = normalizeHintContent(getHintContent('node_group_strategy'));
assert.ok(stratOverview?.tabs?.length === 2, 'node_group_strategy must use 2 tabs');
assert.ok(stratOverview.tabs[0].blocks.some((b) => b.type === 'table' && b.rows.length === 5), 'node_group_strategy must cover all 5 strategies');
const stratOverviewTxt = extractHintPlainText(getHintContent('node_group_strategy'));
assert.ok(stratOverviewTxt.includes('绿色') && stratOverviewTxt.includes('负载均衡'), 'node_group_strategy must explain green vs gray & round-robin');

for (const st of GROUP_STRATEGIES) {
  const raw = getHintContent(`vnode_strategy_${st.value}`);
  const h = normalizeHintContent(raw);
  assert.ok(h, `missing detailed hint for strategy ${st.value}`);
  assert.ok(h.title.includes(st.label), `hint title for ${st.value} must include ${st.label}`);
  assert.ok(h.badge && h.size === 'lg', `hint for ${st.value} must have badge and lg size`);
  assert.ok(h.tabs.length === 2, `hint for ${st.value} must organize spec and advice in 2 tabs`);
  assert.ok(h.tabs[0].blocks.some((b) => b.type === 'kv' && b.items.length >= 4), `hint for ${st.value} must include structured kv summary`);
  assert.ok(h.tabs[1].blocks.some((b) => b.type === 'list' && b.items.length >= 2), `hint for ${st.value} must include detailed advice list`);
}
const llStrat = GROUP_STRATEGIES.find((s) => s.value === 'least_load');
assert.ok(llStrat?.desc.includes('1 个'), 'least_load description must reflect single-node selection');
const llHintTxt = extractHintPlainText(getHintContent('vnode_strategy_least_load'));
assert.ok(llHintTxt.includes('始终 1 个'), 'least_load hint must confirm single-winner mode');

detachA();
detachB();

// 9. Stopped-state main_target & node_groups immediate sync (prevents dead grp_failover_legacy deadlock)
{
  const stoppedBridge = createMockBridge({
    initialMainMode: 7,
    initialRuntimeState: 'disabled',
    includeDemoGroups: true,
    sim: { applyDelayMs: 0 },
  });
  const sStore = useShuntStore(stoppedBridge, false);
  const detachS = sStore.attach();
  await detachS.ready;
  assert.equal(sStore.runtimeState.value, 'disabled');

  // Bind grp_us_ai as main_target while stopped -> syncs runningProfiles.main_target & aligns rev!
  sStore.profiles.value.main_target = { kind: 'group', group_id: 'grp_us_ai', label_snapshot: '🇺🇸 美国 AI 主备组' };
  const okBind = await sStore.commitProfilesImmediate();
  assert.equal(okBind, true);
  assert.equal(sStore.runningProfiles.value.main_target?.group_id, 'grp_us_ai', 'stopped-state bind must sync runningProfiles.main_target');
  assert.equal(sStore.savedRev.value, sStore.appliedRev.value, 'aligned rev when no pending Advanced Shunt draft');

  // Unbind main_target back to single node while stopped -> clears runningProfiles.main_target & aligns rev!
  delete sStore.profiles.value.main_target;
  const okClear = await sStore.commitProfilesImmediate();
  assert.equal(okClear, true);
  assert.equal(sStore.runningProfiles.value.main_target, undefined, 'stopped-state unbind must clear runningProfiles.main_target');
  assert.equal(sStore.savedRev.value, sStore.appliedRev.value, 'aligned rev after unbind when no pending draft');

  // Pure Advanced Shunt remaining_xray edit while stopped -> remains draft only (does NOT touch runningProfiles!)
  const prevAppliedRev = sStore.appliedRev.value;
  const prevAppliedDefault = JSON.stringify(sStore.runningProfiles.value.remaining_xray.default_target);
  sStore.profiles.value.remaining_xray.default_target = { kind: 'direct' };
  sStore.markDirty();
  const okDraft = await sStore.handleSaveDraft();
  assert.equal(okDraft, true);
  assert.equal(sStore.appliedRev.value, prevAppliedRev, 'pure Advanced Shunt draft while stopped must not bump appliedRev');
  assert.equal(JSON.stringify(sStore.runningProfiles.value.remaining_xray.default_target), prevAppliedDefault, 'draft rule must not leak into runningProfiles');

  // Switching main_target while stopped WITH a pending draft -> syncs main_target, preserves pending draft!
  sStore.profiles.value.main_target = { kind: 'group', group_id: 'grp_us_ai', label_snapshot: '🇺🇸 美国 AI 主备组' };
  const okRebind = await sStore.commitProfilesImmediate();
  assert.equal(okRebind, true);
  assert.equal(sStore.runningProfiles.value.main_target?.group_id, 'grp_us_ai', 'main_target must sync even with pending draft');
  assert.equal(JSON.stringify(sStore.runningProfiles.value.remaining_xray.default_target), prevAppliedDefault, 'unrelated pending draft must stay isolated from runningProfiles');
  assert.ok(sStore.savedRev.value > sStore.appliedRev.value, 'savedRev must remain > appliedRev when pending draft exists');

  detachS();
}

// 9. Stopped-state awaitingNode + missing-reference diagnostics + appliedFullSynced repair
{
  const { runningContextReady } = await import('../src/shunt/transaction.js');
  const baseCtx = {
    ok: true,
    routingCompiled: true,
    mainMode: 7,
    proxyIpv6: false,
    nodes: [{ id: '1', name: 'HK 01' }],
    currentNode: null,
    awaitingNode: true,
    presets: [],
    capabilities: { ipv6Ready: false },
  };
  assert.equal(runningContextReady(baseCtx), true, 'awaitingNode with non-empty node catalog must pass runningContextReady');
  assert.equal(runningContextReady({ ...baseCtx, routingCompiled: false }), false, 'uncompiled runningContext must still fail');

  const baseBridge = createMockBridge({ initialRuntimeState: 'disabled' });
  const diagBridge = {
    ...baseBridge,
    async planChanges(req) {
      return {
        ok: false,
        status: 'blocked',
        baseRev: req.baseRev,
        appliedRev: 1,
        planId: null,
        candidateDigest: 'sha256:' + 'a'.repeat(64),
        catalogRev: baseBridge.getCatalogRev(),
        rulesetRev: baseBridge.getRulesetRev(),
        errors: [{ code: 'missing', deviceId: 'remaining_xray', ruleId: 'r_rem_ai', nodeId: '59', message: '活动引用不可用，不能改投主节点或直连。' }],
        warnings: [],
        affectedDevices: [],
      };
    },
  };
  const dStore = useShuntStore(diagBridge);
  const detachD = dStore.attach();
  await dStore.reloadFromBridge();
  const okBlocked = await dStore.handleSaveDraft();
  assert.equal(okBlocked, false);
  assert.match(dStore.statusBanner.value?.text || '', /剩余主机 · 规则 #1「AI 服务」/, 'missing error banner must pinpoint exact card and rule');
  assert.match(dStore.statusBanner.value?.text || '', /#59/, 'missing error banner must mention deleted node id');
  detachD();

  const repairBridge = createMockBridge({ initialRuntimeState: 'disabled' });
  const origSave = repairBridge.saveProfiles.bind(repairBridge);
  repairBridge.saveProfiles = async (req) => {
    const res = await origSave(req);
    return { ...res, appliedRev: res.savedRev, appliedMainSynced: true, appliedFullSynced: true };
  };
  const rStore = useShuntStore(repairBridge);
  const detachR = rStore.attach();
  await rStore.reloadFromBridge();
  rStore.profiles.value.remaining_xray.default_target = { kind: 'direct' };
  rStore.markDirty();
  const okRepair = await rStore.handleSaveDraft();
  assert.equal(okRepair, true);
  assert.equal(rStore.appliedRev.value, rStore.savedRev.value, 'appliedFullSynced must align appliedRev with savedRev');
  assert.equal(rStore.runningProfiles.value.remaining_xray.default_target.kind, 'direct', 'appliedFullSynced must sync full runningProfiles');
  detachR();

  // Virtual Node isolated draft save while running with unrelated missing Advanced Shunt rule
  const baseRun = createMockBridge({ initialRuntimeState: 'applied' });
  let savedDraftCalled = false;
  let applyCalled = false;
  const vdoBridge = {
    ...baseRun,
    async planChanges(req) {
      return {
        ok: false,
        status: 'draft_only',
        canSaveDraft: true,
        vnodeDraftOnly: true,
        baseRev: req.baseRev,
        appliedRev: 1,
        planId: 'sha256:' + 'b'.repeat(64),
        candidateDigest: 'sha256:' + 'c'.repeat(64),
        catalogRev: baseRun.getCatalogRev(),
        rulesetRev: baseRun.getRulesetRev(),
        tier: 4,
        needsRestart: true,
        errors: [{ code: 'missing', deviceId: 'remaining_xray', ruleId: 'r_rem_ai', nodeId: '59', message: '活动引用不可用，不能改投主节点或直连。' }],
        warnings: [],
        affectedDevices: [],
      };
    },
    async saveProfiles(req) {
      savedDraftCalled = true;
      return {
        ok: true,
        status: 'saved',
        requestId: req.requestId,
        baseRev: req.baseRev,
        planId: req.planId,
        candidateDigest: req.candidateDigest,
        savedRev: req.baseRev + 1,
        appliedRev: 1,
        vnodeDraftOnly: true,
      };
    },
    async applyChanges() {
      applyCalled = true;
      return { ok: false, status: 'failed' };
    },
  };
  const vStore = useShuntStore(vdoBridge);
  const detachV = vStore.attach();
  await vStore.reloadFromBridge();
  // Direct apply must still refuse vnodeDraftOnly
  const directOk = await vStore.handleDirectApply();
  assert.equal(directOk, false, 'direct apply must reject vnodeDraftOnly');
  assert.equal(applyCalled, false, 'applyChanges must never be invoked for vnodeDraftOnly');
  // Virtual Node commitProfilesImmediate must fall back to draft save and surface clear warning
  const commitOk = await vStore.commitProfilesImmediate();
  assert.equal(commitOk, true, 'commitProfilesImmediate must save vnodeDraftOnly as draft');
  assert.equal(savedDraftCalled, true, 'saveProfiles must be invoked for vnodeDraftOnly');
  assert.equal(applyCalled, false, 'applyChanges must remain uncalled');
  assert.equal(vStore.statusBanner.value?.tone, 'warn');
  assert.match(vStore.statusBanner.value?.text || '', /虚拟节点已保存/);
  assert.match(vStore.statusBanner.value?.text || '', /剩余主机 · 规则 #1「AI 服务」/);
  detachV();

  // General partialDraftOnly: fixing Advanced Shunt rules (or one of two broken VNodes)
  // while another Virtual Node is still group_empty must allow draft save (breaking cross-tab
  // "未保存" deadlock) while strictly refusing direct applyChanges.
  const basePartial = createMockBridge({ initialRuntimeState: 'applied' });
  let partialSaveCount = 0;
  let partialApplyCount = 0;
  const partialBridge = {
    ...basePartial,
    async planChanges(req) {
      return {
        ok: false,
        status: 'draft_only',
        canSaveDraft: true,
        vnodeDraftOnly: false,
        partialDraftOnly: true,
        baseRev: req.baseRev,
        appliedRev: 1,
        planId: 'sha256:' + 'd'.repeat(64),
        candidateDigest: 'sha256:' + 'e'.repeat(64),
        catalogRev: basePartial.getCatalogRev(),
        rulesetRev: basePartial.getRulesetRev(),
        tier: 4,
        needsRestart: true,
        errors: [
          { code: 'group_empty', deviceId: 'grp_us_ai', message: '活动节点分组没有可用的成员节点，无法生成出站。' },
        ],
        warnings: [],
        affectedDevices: [],
      };
    },
    async saveProfiles(req) {
      partialSaveCount += 1;
      return {
        ok: true,
        status: 'saved',
        requestId: req.requestId,
        baseRev: req.baseRev,
        planId: req.planId,
        candidateDigest: req.candidateDigest,
        savedRev: req.baseRev + 1,
        appliedRev: 1,
        partialDraftOnly: true,
      };
    },
    async applyChanges() {
      partialApplyCount += 1;
      return { ok: false, status: 'failed' };
    },
  };
  const pStore = useShuntStore(partialBridge);
  const detachP = pStore.attach();
  await pStore.reloadFromBridge();
  // Direct apply must refuse partialDraftOnly
  const directPartialOk = await pStore.handleDirectApply();
  assert.equal(directPartialOk, false, 'direct apply must reject partialDraftOnly');
  assert.equal(partialApplyCount, 0, 'applyChanges must never run for partialDraftOnly');
  // Draft save in Advanced Shunt must succeed and clear unsaved state
  pStore.profiles.value.remaining_xray.default_target = { kind: 'direct' };
  pStore.markDirty();
  const draftPartialOk = await pStore.handleSaveDraft();
  assert.equal(draftPartialOk, true, 'handleSaveDraft must accept partialDraftOnly so user can switch tabs without unsaved deadlock');
  assert.equal(pStore.unsaved.value, false, 'partialDraftOnly draft save must clear unsaved flag');
  assert.equal(pStore.statusBanner.value?.tone, 'warn');
  assert.match(pStore.statusBanner.value?.text || '', /修改已暂存为草稿/);
  // Virtual Node commitProfilesImmediate with concurrent shunt edits must also fall back to draft save
  const vnodePartialOk = await pStore.commitProfilesImmediate();
  assert.equal(vnodePartialOk, true, 'commitProfilesImmediate must fall back to draft save for partialDraftOnly');
  assert.equal(partialSaveCount, 2, 'both handleSaveDraft and commitProfilesImmediate must invoke saveProfiles');
  assert.equal(partialApplyCount, 0, 'applyChanges must still remain uncalled');
  detachP();

  // GroupEditorModal Step 1 must not show the legacy 启用状态 checkbox
  const groupModalSrc = readFileSync(new URL('../src/components/GroupEditorModal.vue', import.meta.url), 'utf8');
  assert.doesNotMatch(groupModalSrc, /启用此虚拟节点/, 'GroupEditorModal Step 1 must not expose enable/disable toggle');

  // Regression: passing a DOM PointerEvent/MouseEvent from @click into handleSaveDraft/handleDirectApply
  // must never be mistaken for a prepared transaction (prevents `"undefined" is not valid JSON`).
  const evDraftBridge = createMockBridge({ initialRuntimeState: 'disabled' });
  const evDraftStore = useShuntStore(evDraftBridge);
  const detachEv1 = evDraftStore.attach();
  await evDraftStore.reloadFromBridge();
  evDraftStore.profiles.value.remaining_xray.default_target = { kind: 'direct' };
  evDraftStore.markDirty();
  const fakePointerEvent = { isTrusted: true, type: 'click', target: {}, currentTarget: {} };
  const evDraftOk = await evDraftStore.handleSaveDraft(fakePointerEvent);
  assert.equal(evDraftOk, true, 'handleSaveDraft(PointerEvent) must ignore DOM event and succeed');
  assert.doesNotMatch(evDraftStore.statusBanner.value?.text || '', /not valid JSON/i);
  detachEv1();

  const evApplyBridge = createMockBridge({ initialRuntimeState: 'applied' });
  const evApplyStore = useShuntStore(evApplyBridge);
  const detachEv2 = evApplyStore.attach();
  await evApplyStore.reloadFromBridge();
  evApplyStore.profiles.value.remaining_xray.default_target = { kind: 'direct' };
  evApplyStore.markDirty();
  const evApplyOk = await evApplyStore.handleDirectApply(fakePointerEvent);
  assert.equal(evApplyOk, true, 'handleDirectApply(PointerEvent) must ignore DOM event and succeed');
  assert.doesNotMatch(evApplyStore.statusBanner.value?.text || '', /not valid JSON/i);
  detachEv2();

  // Regression: FlowBoard right-side outbound cards must support batch target replacement,
  // and AdvancedShuntApp buttons must invoke handleSaveDraft()/handleDirectApply() without forwarding DOM events.
  const advSrc = readFileSync(new URL('../src/components/AdvancedShuntApp.vue', import.meta.url), 'utf8');
  assert.match(advSrc, /@click="handleSaveDraft\(\)"/, 'AdvancedShuntApp must invoke handleSaveDraft() with explicit parens');
  assert.match(advSrc, /@click="handleDirectApply\(\)"/, 'AdvancedShuntApp must invoke handleDirectApply() with explicit parens');
  assert.match(advSrc, /@replace-outbound="openReplaceOutbound/, 'AdvancedShuntApp must wire @replace-outbound');
  assert.match(advSrc, /@save-outbound="handleSaveOutbound"/, 'AdvancedShuntApp must wire @save-outbound');
  const flowSrc = readFileSync(new URL('../src/components/FlowBoard.vue', import.meta.url), 'utf8');
  assert.match(flowSrc, /'replace-outbound'/, 'FlowBoard must declare replace-outbound emit');
  assert.match(flowSrc, /@click="(?:!ob\.systemOnly && )?emit\('replace-outbound', ob\)"/, 'FlowBoard outbound card must emit replace-outbound on click');
  const ruleModalSrc = readFileSync(new URL('../src/components/RuleEditorModal.vue', import.meta.url), 'utf8');
  assert.match(ruleModalSrc, /'save-outbound'/, 'RuleEditorModal must declare save-outbound emit');
  assert.match(ruleModalSrc, /mode === 'outbound'/, 'RuleEditorModal must support outbound batch replacement mode');

  // Regression: ss-shunt-page.js save() & showReferences() must gate on currentTab !== 6 (not !visible)
  // so Tab 0/1 node switch saves are never hijacked by Advanced Shunt apply.
  const pageJsSrc = readFileSync(new URL('../../fancyss/res/ss-shunt-page.js', import.meta.url), 'utf8');
  assert.match(pageJsSrc, /function save\(\) \{\s*if\s*\(!ready\(\)\) return refuse\(\);\s*if \(currentTab !== 6\)/, 'ss-shunt-page.js save() must gate on currentTab !== 6');

  // Regression (3.7.4): single-line text sanitization, emoji-safe truncation, float probe rounding,
  // invalid fallback_target recovery, descriptive structural error reporting + locate, and NodesApp rollback.
  assert.equal(sanitizeSingleLineText('🇭🇰 香港S01'), '🇭🇰 香港S01');
  assert.equal(sanitizeSingleLineText('🇯🇵 日本\r\nS01\0\uD83C\uDDED').trim(), '🇯🇵 日本  S01🇭');
  assert.equal(sanitizeSingleLineText('坏代理\uD83C节点\uDDED'), '坏代理节点');
  const emojiLong = '🇭🇰'.repeat(30);
  const truncEmoji = truncateSingleLineText(emojiLong, 25);
  assert.equal(Array.from(truncEmoji).length, 25);
  assert.equal(isValidSingleLineText(truncEmoji), true, 'Emoji truncation must never produce lone surrogates');

  // Regression (3.7.6): Safari/WebKit Yarr `/u` surrogate-class bug guard.
  // schema.js must validate UTF-16 surrogate pairs explicitly (never `/[\0\r\n\uD800-\uDFFF]/u`).
  const schemaSrc = readFileSync(new URL('../src/shunt/schema.js', import.meta.url), 'utf8');
  assert.doesNotMatch(schemaSrc, /\/\[[^\n]*\\uD800-\\uDFFF[^\n]*\]\/u/i, 'schema.js must not rely on /[\\uD800-\\uDFFF]/u regex');
  for (const okText of [
    '',
    '🇭🇰 香港 01',
    '🇺🇸 美国 AI 专线 ⚡️🛡️',
    '🇯🇵 东京 🚀🔥✨💎 1️⃣ 👨‍💻',
    '🇹🇼 台湾 · 🇸🇬 新加坡 · 🇬🇧 伦敦',
  ]) {
    assert.equal(isValidSingleLineText(okText), true, `valid emoji/flag text must pass: ${okText}`);
  }
  for (const badText of [
    null,
    123,
    'abc\0def',
    'abc\rdef',
    'abc\ndef',
    '\uD83C',
    'abc\uD83C',
    '\uD83Cabc',
    '\uDDED',
    'abc\uDDED',
    '\uDDED\uD83C',
    '\uD83C\uD83C\uDDED',
  ]) {
    assert.equal(isValidSingleLineText(badText), false, `malformed text must fail: ${JSON.stringify(badText)}`);
  }
  const emojiGrp = createNodeGroup({
    id: 'grp_emoji_376',
    name: '🇭🇰 港日优选 ⚡️🚀',
    strategy: 'manual',
    members: [
      { node_id: '1', identity: 'hk01', label_snapshot: '🇭🇰 香港 BGP 01 ⚡️' },
      { node_id: '2', identity: 'jp01', label_snapshot: '🇯🇵 日本 东京 🚀👨‍💻1️⃣' },
    ],
    selected_member: { node_id: '1', identity: 'hk01', label_snapshot: '🇭🇰 香港 BGP 01 ⚡️' },
  });
  const emojiDoc = {
    ...createDefaultProfiles(),
    node_groups: [emojiGrp],
    main_target: { kind: 'group', group_id: emojiGrp.id, label_snapshot: emojiGrp.name },
  };
  assert.equal(validateProfileStructure(emojiDoc).ok, true, 'Emoji/flag virtual node & members must pass validateProfileStructure');
  // Share-URI import with emoji crossing UTF-16 index 63-64 must not split surrogate pair
  const boundaryName = encodeURIComponent('A'.repeat(63) + '🇭🇰香港专线');
  const parsedBoundary = parseShareUriToNodeForm(`vless://11111111-1111-1111-1111-111111111111@1.2.3.4:443?security=tls#${boundaryName}`);
  assert.equal(parsedBoundary.ok, true);
  assert.equal(isValidSingleLineText(parsedBoundary.form.name), true, 'URI import truncation at 64 must not split surrogate pair');
  assert.equal(Array.from(parsedBoundary.form.name).length, 64);

  const dirtyGrp = createNodeGroup({
    id: 'grp_dirty_374',
    name: '综合优选\r\n\uD83C',
    strategy: 'least_load',
    members: [
      { node_id: '1', identity: 'hk01', label_snapshot: '🇭🇰 香港S01\r\n' },
      { node_id: '2', identity: 'sg01', label_snapshot: '🇸🇬 新加坡\0\uD83C' },
    ],
    probe: {
      interval_sec: 45.6,
      timeout_ms: 2500.4,
      sampling: 3.2,
    },
    fallback_mode: 'node',
    fallback_target: { kind: 'unknown', raw: null },
  });
  assert.equal(dirtyGrp.name, '综合优选');
  assert.equal(dirtyGrp.members[0].label_snapshot, '🇭🇰 香港S01');
  assert.equal(dirtyGrp.members[1].label_snapshot, '🇸🇬 新加坡');
  assert.equal(dirtyGrp.probe.interval_sec, 46);
  assert.equal(dirtyGrp.probe.timeout_ms, 2500);
  assert.equal(dirtyGrp.probe.sampling, 3);
  assert.equal(dirtyGrp.fallback_mode, 'first_member');
  assert.equal(dirtyGrp.fallback_target, null);
  const dirtyDoc = { ...createDefaultProfiles(), node_groups: [dirtyGrp], main_target: { kind: 'group', group_id: dirtyGrp.id, label_snapshot: dirtyGrp.name } };
  assert.equal(validateProfileStructure(dirtyDoc).ok, true, 'Sanitized group must pass strict validateProfileStructure');

  // Clash import with emoji-heavy 50+ char group name must not split surrogate pairs
  const clashRes = parseClashProxyGroups(
    `proxy-groups:\n  - name: "${'🇭🇰'.repeat(30)}"\n    type: url-test\n    proxies:\n      - "🇭🇰 香港 BGP 01"\n`,
    nodes
  );
  assert.equal(clashRes.groups.length, 1);
  assert.equal(validateProfileStructure({ ...createDefaultProfiles(), node_groups: [clashRes.groups[0].group] }).ok, true);

  // Store structural validation error reporting must surface real field & location (not swallow into generic text)
  const errBridge = createMockBridge({ initialRuntimeState: 'applied' });
  const errStore = useShuntStore(errBridge);
  const located = [];
  const detachErr = errStore.attach((t) => located.push(t));
  await errStore.reloadFromBridge();
  // Case A: default_gate custom_ports empty (simulates unsaved Advanced Shunt edit blocking Account Settings apply)
  errStore.profiles.value.default_gate.ports = 'custom';
  errStore.profiles.value.default_gate.custom_ports = '';
  const txA = await errStore.prepareTransaction(false);
  assert.equal(txA, null);
  assert.notEqual(errStore.statusBanner.value?.text, '配置存在无效字段，请检查后重试。');
  assert.match(errStore.statusBanner.value?.text || '', /高级分流.*剩余主机.*自定义端口/);
  assert.equal(located[located.length - 1]?.cardId, 'remaining_xray');
  // Case B: device card custom_ports invalid
  errStore.profiles.value.default_gate.ports = 'common';
  errStore.profiles.value.devices[0].gate.ports = 'custom';
  errStore.profiles.value.devices[0].gate.custom_ports = 'bad';
  const txB = await errStore.prepareTransaction(false);
  assert.equal(txB, null);
  assert.match(errStore.statusBanner.value?.text || '', /高级分流.*IoT 零代理直连.*自定义端口/);
  assert.equal(located[located.length - 1]?.cardId, errStore.profiles.value.devices[0].id);
  // Case C: virtual node probe field invalid
  errStore.profiles.value.devices[0].gate.ports = 'common';
  errStore.profiles.value.devices[0].gate.custom_ports = '';
  errStore.profiles.value.node_groups[0].probe.interval_sec = 30.5;
  const txC = await errStore.prepareTransaction(false);
  assert.equal(txC, null);
  assert.match(errStore.statusBanner.value?.text || '', /虚拟节点.*美国 AI 主备组.*探测间隔/);
  detachErr();

  // NodesApp virtual node mutations must roll back on failed commitProfilesImmediate
  const nodesAppSrc = readFileSync(new URL('../src/components/NodesApp.vue', import.meta.url), 'utf8');
  assert.match(nodesAppSrc, /async function handleSaveGroup[\s\S]*?if \(ok === false\)[\s\S]*?profiles\.value\.node_groups = prevGroups/);
  assert.match(nodesAppSrc, /async function duplicateVNode[\s\S]*?if \(ok === false\)[\s\S]*?profiles\.value\.node_groups = prevGroups/);
  assert.match(nodesAppSrc, /async function confirmClashImport[\s\S]*?if \(ok === false\)[\s\S]*?profiles\.value\.node_groups = prevGroups/);
}

console.log('PASS: Phase 2 Node Groups schema, regex, balancer compilation, Tier 1/4 diff, tracer, SFCs and shared store verified');
