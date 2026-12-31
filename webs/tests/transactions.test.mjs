// Run with node tests/transactions.test.mjs. Uses the actual setup code and Vue
// reactivity without a browser, a router, network requests or a generated bundle.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import * as vue from 'vue';
import { parse, compileScript, compileTemplate } from 'vue/compiler-sfc';
import * as schema from '../src/shunt/schema.js';
import * as transaction from '../src/shunt/transaction.js';
import { createMockBridge } from '../src/shunt/bridge.js';
import { useShuntStore } from '../src/shared/useShuntStore.js';

function readComponent(name) {
  const filename = name + '.vue';
  const { descriptor } = parse(readFileSync(new URL('../src/components/' + filename, import.meta.url), 'utf8'), { filename });
  compileScript(descriptor, { id: name });
  assert.deepEqual(compileTemplate({ id: name, filename, source: descriptor.template.content }).errors, []);
  return descriptor.scriptSetup.content;
}

const setup = readComponent('AdvancedShuntApp');
const noop = () => {};
async function mount(bridge = createMockBridge(), productionGuard = false) {
  let init;
  const env = {
    ...vue, ...schema, ...transaction, useShuntStore, useModalA11y: noop, usePluginModalPosition: () => ({ modalStyle: vue.ref({}) }), onMounted: fn => { init = fn; }, onBeforeUnmount: noop,
    document: { getElementById: () => null },
    defineProps: () => ({ bridge, productionGuard }), clearTimeout: noop, setTimeout: noop, window: { confirm: () => true },
  };
  const app = vm.runInNewContext(setup.slice(setup.indexOf('const props = defineProps')) + `
    ;({ store, profiles, savedProfiles, runningProfiles, savedRev, appliedRev, applyFeedback, headerStatusChip, dirty,
      loadState, isReadOnlyBlocked, statusBanner, runtimeState, unsaved, draftPending, livePlan, proxyIpv6, context,
      unresolved, updateDefaultKernel, handleSaveDraft, discardDraft, handleDirectApply, prepareTransaction,
      checkApplyStatus, syncAfterUnresolved, locateTarget,
      saveDevice, deleteDevice, toggleDevice, moveDevice, updateDeviceMode, handleUpdateGate,
      handleDeleteRule, performUndo, requestSwitchGlobal, confirmSwitchGlobal, handleAckGlobal,
      remainingDirect, remainingCard, usesRemainingTree,
      insertCnDirectRule, markDirty, syncFromBridge })`, env);
  await init();
  return app;
}
function change(app) {
  app.updateDefaultKernel({ udp: !app.profiles.value.default_gate.udp });
}

// Session-persisted v2 envelopes survive remount and reject corrupted/future snapshots.
{
  const key = 'fancyss:shunt-preview:v2';
  const runningV2 = schema.normalizeProfiles({
    ...schema.createDefaultProfiles(),
    rev: 4, updated_at: 123, default_acl_mode: 0,
    default_gate: schema.createDefaultGate({ ports: 'web' }),
    devices: [
      schema.createDevice({
        id: 'old-acl', name: 'Client', enabled: true, mode: 2,
        members: [{ id: 'm_1', label: 'Client', enabled: true, match_mode: 'ip_mac', ip: '192.0.2.9', mac: '02:00:00:00:00:09', ipv6_mode: 'skip' }],
        gate: schema.createDefaultGate({ ports: 'custom', custom_ports: '443,8080-8081', udp: true, quic_block: false }),
      }),
      schema.createDevice({
        id: 'old-pc', name: 'PC', enabled: true, mode: 7,
        members: [{ id: 'm_1', label: 'PC', enabled: true, match_mode: 'ip', ip: '192.0.2.7', ipv6_mode: 'skip' }],
        gate: schema.createDefaultGate({ ports: 'all' }), port_slot: 3343,
        rules: [schema.createRule({ id: 'old-ai', name: 'AI', preset_id: 'ai',
          target: { kind: 'node', node_id: '3', identity: 'us01' } })],
        default_target: { kind: 'direct' }, outbound_order: ['direct', 'node:3'],
      }),
    ],
  });
  const draft = structuredClone(runningV2);
  draft.rev = 5;
  draft.devices[1].enabled = false;
  const envelope = {
    ok: true, status: 'ok', schemaVersion: 2, savedRev: 5, appliedRev: 4,
    profiles: draft, appliedProfiles: runningV2, runtimeState: 'draft_pending',
    mainMode: 7, proxyIpv6: true, runningMainMode: 7, runningProxyIpv6: true,
  };
  const store = new Map([[key, JSON.stringify(envelope)]]);
  const session = { getItem: k => store.get(k), setItem: (k, v) => store.set(k, v) };
  const b = createMockBridge({ session });
  const loaded = await b.loadProfiles();
  assert.equal(loaded.schemaVersion, 2);
  assert.equal(loaded.profiles.version, 2);
  assert.equal(loaded.appliedProfiles.version, 2);
  assert.deepEqual(loaded.profiles.devices.map(c => [c.id, c.mode, c.enabled]), [['old-acl', 2, true], ['old-pc', 7, false]]);
  const [acl, pc] = loaded.profiles.devices;
  assert.equal(acl.members[0].ipv6_mode, 'skip');
  assert.equal(acl.gate.custom_ports, '443,8080-8081');
  assert.equal(pc.port_slot, 3343);
  assert.equal(pc.rules[0].target.identity, 'us01');
  assert.deepEqual(pc.outbound_order, ['direct', 'node:3']);
  assert.equal(loaded.appliedProfiles.devices[1].enabled, true);
  const candidate = structuredClone(loaded.profiles);
  candidate.devices.reverse();
  const plan = await b.planChanges({ baseRev: 5, profiles: candidate });
  assert.equal(plan.ok, true);
  const receipt = await b.saveProfiles({ baseRev: 5, profiles: candidate, planId: plan.planId, candidateDigest: plan.candidateDigest });
  assert.equal(receipt.ok, true);
  const again = await createMockBridge({ session }).loadProfiles();
  assert.equal(again.savedRev, 6);
  assert.equal(again.appliedRev, 4);
  assert.deepEqual(again.profiles.devices.map(c => c.id), ['old-pc', 'old-acl']);
  assert.deepEqual(again.appliedProfiles.devices.map(c => c.id), ['old-acl', 'old-pc']);
  assert.equal(again.profiles.devices[0].rules[0].target.identity, 'us01');
  assert.equal(JSON.parse(store.get(key)).schemaVersion, 2);
  for (const bad of [
    '{', JSON.stringify({ ...envelope, schemaVersion: 3 }),
    JSON.stringify({ ...envelope, schemaVersion: 1 }),
    JSON.stringify({ ...envelope, appliedProfiles: { ...runningV2, version: 3 } }),
  ]) {
    store.set(key, bad);
    const broken = createMockBridge({ session });
    assert.equal((await broken.loadProfiles()).ok, false);
    assert.equal((await broken.discardDraft({ baseRev: 1 })).ok, false);
    assert.equal((await broken.planChanges({ baseRev: 1, profiles: candidate })).ok, false);
    assert.equal(store.get(key), bad);
  }
}

// Three snapshots must survive draft save and remount, and direct apply routes
// Tier < 4 to hot toast and Tier 4 to the restart log window.
{
  const uiEvents = [];
  const baseBridge = createMockBridge();
  const b = {
    ...baseBridge,
    ui: {
      showHotToast: o => uiEvents.push(['toast', o.running, o.tier]),
      hideHotToast: () => uiEvents.push(['hide-toast']),
      openRestartLog: m => uiEvents.push(['open-log', m]),
      finishRestartLog: (ok, note) => uiEvents.push(['finish-log', ok, note]),
    },
  };
  const a = await mount(b);
  assert.equal(a.loadState.value, 'ok');
  change(a);
  change(a);
  assert.equal(a.dirty.value, false);
  a.toggleDevice('xc_pc');
  assert.equal((await a.prepareTransaction(true)).tier, 4);
  await a.handleSaveDraft();
  assert.equal(a.unsaved.value, false);
  assert.equal(a.draftPending.value, true);
  assert.equal((await a.prepareTransaction(false)).tier, 4);
  const remounted = await mount(b);
  assert.equal(remounted.dirty.value, true);
  await remounted.handleDirectApply();
  assert.equal(remounted.savedRev.value, remounted.appliedRev.value);
  assert.equal(remounted.dirty.value, false);
  assert.deepEqual(uiEvents.slice(0, 2), [['open-log', 7], ['finish-log', true, '']]);
  assert.equal((await remounted.prepareTransaction(false)).tier, 0);
  // Tier 2 hot-reloadable edit uses hot toast, not restart log window.
  uiEvents.length = 0;
  const before = remounted.profiles.value.default_gate.udp;
  change(remounted);
  await remounted.handleDirectApply();
  assert.equal(uiEvents[0][0], 'toast');
  assert.equal(uiEvents[0][1], true);
  assert.equal(uiEvents[1][0], 'toast');
  assert.equal(uiEvents[1][1], false);
  assert.equal(remounted.dirty.value, false);
  change(remounted);
  await remounted.handleSaveDraft();
  await remounted.discardDraft();
  assert.equal((await mount(b)).profiles.value.default_gate.udp, !before);
  assert.equal(remounted.dirty.value, false);
}

// Invalid hosts and partial load responses cannot start from the empty defaults.
{
  const b = createMockBridge();
  const data = await b.loadProfiles();
  for (const bridge of [null, { ...b, bridgeVersion: 1 }, { ...b, bridgeVersion: 3 }]) {
    assert.equal((await mount(bridge)).isReadOnlyBlocked.value, true);
  }
  assert.equal((await mount(b, true)).isReadOnlyBlocked.value, true);
  for (const version of [undefined, 1, 3]) {
    const legacy = await mount({ ...b, isMock: false, profileSchemaVersion: version }, true);
    assert.equal(legacy.isReadOnlyBlocked.value, true);
  }
  assert.equal((await mount({ ...b, isMock: false }, true)).isReadOnlyBlocked.value, false);
  for (const payload of [
    {}, { ...data, runningContext: null }, { ...data, runningContext: { ...data.runningContext, routingCompiled: false } },
    { ...data, status: 'not_initialized' }, { ...data, profiles: null }, { ...data, schemaVersion: 3 },
    { ...data, profiles: { ...data.profiles, version: 3 } },
    { ...data, profiles: { ...data.profiles, kernel_cards: [] } },
    { ...data, profiles: { version: 1 } }, { ...data, appliedRev: 0, appliedProfiles: null, runtimeState: 'draft_pending' },
    { ...data, profiles: { ...data.profiles, remaining_xray: null } },
  ]) {
    const a = await mount({ ...b, loadProfiles: async () => payload });
    assert.equal(a.isReadOnlyBlocked.value, true);
    assert.equal(await a.prepareTransaction(false), null);
  }
  const delayed = await mount({ ...b, getCapabilities: () => ({ ...b.getCapabilities(), ipv6Deferred: true }) });
  assert.equal(delayed.proxyIpv6.value, false);
}

// A direct apply cannot authorize a different candidate, catalog or revision.
{
  const b = createMockBridge();
  let ready;
  const a = await mount({ ...b, planChanges: req => new Promise(resolve => {
    assert.equal(req.baseRev, 1);
    ready = () => resolve(b.planChanges(req));
  }) });
  change(a);
  const pending = a.handleDirectApply();
  a.updateDefaultKernel({ quic_block: false });
  ready();
  await pending;
  assert.equal((await b.loadProfiles()).savedRev, 1);
  const c = await mount(b);
  change(c);
  const tx = await c.prepareTransaction(false);
  assert.ok(tx);
  const req = { baseRev: 1, planId: tx.planId, candidateDigest: tx.candidateDigest, profiles: transaction.snapshot(c.profiles.value) };
  const wrong = await b.applyChanges({ ...req, profiles: { ...req.profiles, default_acl_mode: 0 }, requestId: 'stale' });
  assert.equal(wrong.status, 'conflict');
  b.setMainMode(2);
  assert.equal((await b.applyChanges({ ...req, requestId: 'mode' })).status, 'conflict');
}

for (const fail of ['timeout', 'wrong-request', 'wrong-digest', 'wrong-rev']) {
  const b = createMockBridge();
  let id, queries = 0;
  const a = await mount({ ...b,
    applyChanges: async req => {
      id = req.requestId;
      if (fail === 'timeout') throw new Error('timeout');
      return { ...req, ok: true, status: 'applied', requestId: fail === 'wrong-request' ? 'other' : id,
        candidateDigest: fail === 'wrong-digest' ? 'other' : req.candidateDigest, savedRev: 2, appliedRev: fail === 'wrong-rev' ? 1 : 2 };
    },
    getApplyStatus: async requestId => { assert.equal(requestId, id); queries++; return { done: false }; },
  });
  change(a);
  await a.handleDirectApply();
  assert.equal(queries, 1);
  assert.equal(a.runtimeState.value, 'unknown');
  assert.equal(a.dirty.value, true);
  assert.equal(a.appliedRev.value, 1);
  assert.doesNotMatch(a.headerStatusChip.value.text, /已回滚/);
}
{
  const b = createMockBridge();
  let req;
  const a = await mount({ ...b, applyChanges: async r => {
    req = r; await b.applyChanges(r); throw new Error('connection lost');
  } });
  change(a);
  await a.handleDirectApply();
  assert.equal(a.runtimeState.value, 'applied');
  assert.equal(a.appliedRev.value, 2);
  assert.equal((await b.applyChanges(req)).appliedRev, 2);
}
for (const [behavior, expected] of [['fail_rollback', 'rolled_back'], ['fail_rollback_error', 'rollback_failed'], ['conflict', 'conflict'], ['ok', 'applied']]) {
  const b = createMockBridge();
  let a;
  let editedDuringApply = false;
  a = await mount({
    ...b,
    applyChanges: async req => {
      if (!editedDuringApply) {
        editedDuringApply = true;
        a.updateDefaultKernel({ quic_block: !a.profiles.value.default_gate.quic_block });
      }
      return b.applyChanges(req);
    },
  });
  b.sim.applyBehavior = behavior;
  b.sim.applyDelayMs = 5;
  change(a);
  await a.handleDirectApply();
  assert.equal(editedDuringApply, true);
  assert.equal(a.dirty.value, true);
  assert.equal(a.runtimeState.value, expected);
}

// Reordering and changing device mode must preserve the dormant rule tree,
// identity anchors and the common gate through save, remount and apply.
{
  const b = createMockBridge();
  const a = await mount(b);
  const pc = p => p.devices.find(c => c.id === 'xc_pc');
  const pcIdx = a.profiles.value.devices.findIndex(c => c.id === 'xc_pc');
  const original = transaction.snapshot(pc(a.runningProfiles.value));
  a.moveDevice({ from: pcIdx, to: 0 });
  assert.equal(a.profiles.value.devices[0].id, original.id);
  a.updateDeviceMode(original.id, 2);
  a.handleUpdateGate(original.id, { ...original.gate, ports: 'web', udp: false });
  assert.equal(pc(a.profiles.value).mode, 2);
  assert.equal((await a.prepareTransaction(true)).tier, 4);
  await a.handleSaveDraft();
  const resumed = await mount(b);
  const current = pc(resumed.profiles.value);
  assert.equal(current.mode, 2);
  assert.equal(current.gate.ports, 'web');
  assert.equal(current.gate.udp, false);
  assert.deepEqual(transaction.snapshot(current.rules), original.rules);
  assert.deepEqual(transaction.snapshot(current.default_target), original.default_target);
  assert.deepEqual(transaction.snapshot(current.outbound_order), original.outbound_order);
  assert.equal(pc(resumed.runningProfiles.value).mode, 7);
  assert.equal(resumed.runningProfiles.value.devices[pcIdx].id, original.id);
  await resumed.handleDirectApply();
  const ref = async () => (await b.queryReferences({ kind: 'node', id: '3', identity: 'us01' }))
    .find(h => h.ruleId === 'r_pc_ai');
  assert.equal((await ref()).active, false);
  resumed.updateDeviceMode(original.id, 7);
  await resumed.handleDirectApply();
  const final = await b.loadProfiles();
  assert.equal(final.appliedProfiles.devices[0].id, original.id);
  assert.equal(pc(final.appliedProfiles).gate.ports, 'web');
  assert.equal(pc(final.appliedProfiles).gate.udp, false);
  assert.deepEqual(pc(final.appliedProfiles).rules, original.rules);
  assert.equal((await ref()).active, true);
  b.setMainMode(2);
  // Mode-7 device cards remain active under Mode 2 (only remaining_xray sleeps).
  assert.equal((await ref()).active, true);
  b.setMainMode(7);
  assert.equal((await ref()).active, true);
}

// Restore only the deleted item, never the entire prior draft.
{
  const a = await mount();
  const udp = a.profiles.value.default_gate.udp;
  a.deleteDevice(a.profiles.value.devices[0].id);
  change(a);
  a.performUndo();
  assert.equal(a.profiles.value.default_gate.udp, !udp);
  const id = a.profiles.value.remaining_xray.rules[0].id;
  a.handleDeleteRule('remaining', id);
  change(a);
  a.performUndo();
  assert.equal(a.profiles.value.remaining_xray.rules[0].id, id);
  assert.equal(a.profiles.value.default_gate.udp, udp);
}
{
  const b = createMockBridge();
  const blocked = await mount({ ...b, getPresets: () => [] });
  const before = JSON.stringify(blocked.profiles.value);
  blocked.requestSwitchGlobal('remaining');
  blocked.confirmSwitchGlobal(true);
  assert.equal(JSON.stringify(blocked.profiles.value), before);
  const a = await mount(b);
  const rules = a.profiles.value.remaining_xray.rules;
  rules.unshift(schema.createRule({ name: '全部', match_type: 'any', target: { kind: 'main' } }));
  rules.push({ ...schema.createCnDirectRule(b.getPresets()), port: '443', network: 'tcp' });
  a.markDirty();
  assert.equal(a.insertCnDirectRule('remaining', true), true);
  assert.equal(schema.hasCnDirectProtection(rules, b.getPresets()), true);
  assert.equal(rules.at(-1).port, '443');
}
// The live Vue setup must invalidate a dialog and a saved consent without
// conflating a stats refresh with a configuration change.
{
  const b = createMockBridge();
  const a = await mount(b);
  a.requestSwitchGlobal('remaining');
  b.getNodes()[0].configDigest = 'first change';
  a.confirmSwitchGlobal(false);
  assert.equal(a.profiles.value.default_gate.ingress_mode, 'chnroute');
  a.requestSwitchGlobal('remaining');
  a.confirmSwitchGlobal(false);
  assert.equal(a.profiles.value.remaining_xray.global_ack, true);
  assert.ok(await a.prepareTransaction(false));
  b.getNodes()[0].latency = '90';
  b.getTrafficStats().summary.total_uplink++;
  b.setSkin('TUF');
  assert.equal(a.profiles.value.remaining_xray.global_ack, true);
  b.getNodes()[0].configDigest = 'second change';
  a.syncFromBridge();
  assert.equal(a.profiles.value.remaining_xray.global_ack, false);
  assert.equal(await a.prepareTransaction(false), null);
  assert.ok(await a.prepareTransaction(true));
  await a.handleDirectApply();
  assert.equal(a.appliedRev.value, 1);
  await a.handleSaveDraft();
  assert.equal(a.savedRev.value, 2);
  const resumed = await mount(b);
  assert.equal(await resumed.prepareTransaction(false), null);
  resumed.handleAckGlobal('remaining');
  assert.ok(await resumed.prepareTransaction(false));
  await resumed.handleDirectApply();
  assert.equal(resumed.draftPending.value, false);
  assert.ok((await b.loadProfiles()).appliedProfiles.remaining_xray.global_ack);
}
// Simulate an actual F5 by creating a fresh preview bridge over the same
// per-tab sessionStorage object. A stress preview is deliberately isolated.
{
  const map = new Map();
  const session = { getItem: k => map.get(k), setItem: (k, v) => map.set(k, v) };
  const a = await mount(createMockBridge({ session }));
  a.toggleDevice('xc_pc');
  await a.handleSaveDraft();
  const first = await mount(createMockBridge({ session }));
  assert.equal(first.draftPending.value, true);
  assert.equal((await first.prepareTransaction(false)).tier, 4);
  const stressBridge = createMockBridge({ session });
  stressBridge.loadStressDataset();
  const stress = await mount(stressBridge);
  change(stress);
  await stress.handleSaveDraft();
  assert.equal((await mount(createMockBridge({ session }))).profiles.value.devices.length, 6);
  await first.handleDirectApply();
  const refreshed = await mount(createMockBridge({ session }));
  assert.equal(refreshed.savedRev.value, 2);
  assert.equal(refreshed.appliedRev.value, 2);
  assert.equal(refreshed.dirty.value, false);
  const unavailable = { getItem() { throw new Error('unavailable'); } };
  const fallback = await mount(createMockBridge({ session: unavailable }));
  change(fallback);
  await fallback.handleSaveDraft();
  assert.equal(fallback.draftPending.value, true);
}
{
  const b = createMockBridge({ mainMode: 2 });
  const a = await mount(b);
  a.updateDefaultKernel({ mode: 0 });
  assert.equal(a.remainingCard.value.mode, 0);
  b.setMainMode(7);
  assert.equal(a.remainingDirect.value, true);
  for (const card of [...a.profiles.value.devices]) a.deleteDevice(card.id);
  assert.equal(a.remainingDirect.value, true);
  assert.equal(a.usesRemainingTree.value, false);
  a.saveDevice(schema.createDevice({ members: [{ match_mode: 'ip', ip: '192.0.2.5' }], mode: 0 }));
  assert.equal(a.remainingDirect.value, true);
  assert.equal(a.usesRemainingTree.value, false);
  a.saveDevice(schema.createDevice({ members: [{ match_mode: 'ip', ip: '192.0.2.6' }], mode: 2 }));
  assert.equal(a.usesRemainingTree.value, false, 'direct default must keep remaining_xray dormant');
  b.setMainMode(5);
  assert.equal(a.remainingCard.value.mode, 0);
}

// Disabled plugin state must not display "已应用", and saving/discarding drafts keeps disabled.
{
  const b = createMockBridge();
  const base = await b.loadProfiles();
  const disabledBridge = {
    ...b,
    loadProfiles: async () => ({ ...base, runtimeState: 'disabled' }),
  };
  const a = await mount(disabledBridge);
  assert.equal(a.runtimeState.value, 'disabled');
  assert.equal(a.headerStatusChip.value.text, '插件已停用');
  assert.equal(a.headerStatusChip.value.tone, 'muted');
  change(a);
  assert.ok(a.headerStatusChip.value.text.startsWith('插件已停用 · '));
  await a.handleSaveDraft();
  assert.equal(a.runtimeState.value, 'disabled');
  assert.equal(a.draftPending.value, true);
  assert.equal(a.headerStatusChip.value.text, '插件已停用 · 有暂存草稿');
  await a.discardDraft();
  assert.equal(a.runtimeState.value, 'disabled');
  assert.equal(a.draftPending.value, false);
  assert.equal(a.headerStatusChip.value.text, '插件已停用');
}

// Real router (node-tool shunt-preview) requires a server-issued SHA-256 global_ack_digest.
// Frontend must: (1) keep unacknowledged pure-global blocked, (2) upgrade locally confirmed
// cards to the server's authoritative SHA-256 digest and re-plan cleanly, (3) preserve
// server-issued SHA-256 ack across reload and background catalog hydration, and
// (4) invalidate immediately when the card's rules/gate change.
{
  const SRV_DIGEST_1 = 'sha256:' + 'a'.repeat(64);
  const SRV_DIGEST_2 = 'sha256:' + 'b'.repeat(64);
  const baseBridge = createMockBridge();
  let planCalls = 0;
  let storedDigestMode = 1;
  const serverDigestFor = () => (storedDigestMode === 1 ? SRV_DIGEST_1 : SRV_DIGEST_2);

  const hostSimBridge = {
    ...baseBridge,
    async planChanges(req) {
      planCalls += 1;
      const cand = JSON.parse(JSON.stringify(req.profiles));
      const dev = (cand.devices || []).find((d) => d.id === 'dev_pure_global');
      const expected = serverDigestFor();
      if (dev && dev.enabled !== false && dev.mode === 7 && dev.gate?.ingress_mode === 'all' &&
          !schema.hasCnDirectProtection(dev.rules, baseBridge.getPresets())) {
        if (!(dev.global_ack === true && dev.global_ack_digest === expected)) {
          return {
            ok: false,
            status: 'blocked',
            baseRev: req.baseRev,
            appliedRev: (await baseBridge.loadProfiles()).appliedRev,
            planId: null,
            candidateDigest: 'sha256:' + 'c'.repeat(64),
            catalogRev: baseBridge.getCatalogRev?.(),
            rulesetRev: baseBridge.getRulesetRev?.(),
            tier: null,
            affectedDevices: [dev.id],
            warnings: [],
            errors: [{
              code: 'global_risk',
              deviceId: dev.id,
              field: 'no_full_chnlist',
              message: '未确认全局引流风险，请把覆盖 TCP、UDP 全部端口的 chnlist 直连置于可能遮蔽它的规则之前，或确认本次风险摘要。',
            }],
            risks: [{
              deviceId: dev.id,
              cnAvailable: true,
              protected: false,
              acknowledged: false,
              digest: expected,
              reason: 'no_full_chnlist',
            }],
          };
        }
        // Server verified SHA-256; delegate to mock bridge with matching JS key for plan generation
        const cloned = JSON.parse(JSON.stringify(req.profiles));
        const cdev = cloned.devices.find((d) => d.id === 'dev_pure_global');
        const loaded = await baseBridge.loadProfiles();
        const mockCtx = {
          mainMode: baseBridge.getMainMode(),
          proxyIpv6: baseBridge.getProxyIpv6(),
          currentNode: baseBridge.getCurrentNode(),
          nodes: baseBridge.getNodes(),
          presets: baseBridge.getPresets(),
          limits: baseBridge.getLimits(),
          capabilities: baseBridge.getCapabilities(),
          catalogRev: baseBridge.getCatalogRev?.(),
          rulesetRev: baseBridge.getRulesetRev?.(),
          slots: baseBridge.getSlots?.(),
          occupiedPorts: baseBridge.getOccupiedPorts?.(),
        };
        cdev.global_ack_digest = schema.globalRiskKey(cloned, cdev, cdev.gate, mockCtx);
        const inner = await baseBridge.planChanges({ ...req, profiles: cloned });
        // Store the exact candidate body in a wrapper map so applyChanges accepts the SHA-256 body
        hostSimBridge._last = { planId: inner.planId, reqProfiles: req.profiles, mockProfiles: cloned, inner };
        return inner;
      }
      return baseBridge.planChanges(req);
    },
    async applyChanges(req) {
      if (hostSimBridge._last && hostSimBridge._last.planId === req.planId) {
        const res = await baseBridge.applyChanges({ ...req, profiles: hostSimBridge._last.mockProfiles });
        if (res.ok) hostSimBridge._persistedSha = req.profiles.devices.find((d) => d.id === 'dev_pure_global')?.global_ack_digest || '';
        return res;
      }
      return baseBridge.applyChanges(req);
    },
    async loadProfiles(opts) {
      const res = await baseBridge.loadProfiles(opts);
      if (hostSimBridge._persistedSha) {
        const inject = (p) => {
          const d = (p?.devices || []).find((x) => x.id === 'dev_pure_global');
          if (d && d.global_ack) d.global_ack_digest = hostSimBridge._persistedSha;
        };
        inject(res.profiles);
        inject(res.appliedProfiles);
      }
      return res;
    },
  };

  const a = await mount(hostSimBridge);
  const pureDev = schema.createDevice({
    id: 'dev_pure_global',
    name: 'PureGlobalPC',
    members: [{ match_mode: 'ip', ip: '192.0.2.88' }],
    mode: 7,
    gate: { ingress_mode: 'all', ports: 'all', custom_ports: '', udp: false, quic_block: true },
    rules: [],
    default_target: { kind: 'main' },
  });
  a.saveDevice(pureDev);

  // (1) Unacknowledged pure-global MUST still be rejected and NOT auto-confirmed.
  assert.equal(await a.prepareTransaction(false), null);
  assert.equal(a.profiles.value.devices.find((d) => d.id === 'dev_pure_global').global_ack, false);

  // (2) After clicking "知晓，就是要纯全局", prepareTransaction upgrades to SHA-256 & succeeds.
  a.handleAckGlobal('dev_pure_global');
  assert.equal(a.profiles.value.devices.find((d) => d.id === 'dev_pure_global').global_ack, true);
  planCalls = 0;
  const tx = await a.prepareTransaction(false);
  assert.ok(tx, 'locally acknowledged pure-global device must pass real-router SHA-256 handshake');
  assert.equal(planCalls, 2, 'must re-plan once with authoritative server SHA-256 digest');
  assert.equal(tx.profiles.devices.find((d) => d.id === 'dev_pure_global').global_ack_digest, SRV_DIGEST_1);
  assert.equal(await a.handleDirectApply(tx), true);
  assert.equal(hostSimBridge._persistedSha, SRV_DIGEST_1);

  // (3) Reloading from router with persisted SHA-256 global_ack_digest must stay acknowledged and clean.
  const reloaded = await mount(hostSimBridge);
  const loadedCard = reloaded.profiles.value.devices.find((d) => d.id === 'dev_pure_global');
  assert.equal(loadedCard.global_ack, true);
  assert.equal(loadedCard.global_ack_digest, SRV_DIGEST_1);
  assert.equal(reloaded.dirty.value, false, 'reloaded SHA-256 global_ack must not mark page dirty');
  assert.equal(schema.globalAcknowledged(reloaded.profiles.value, loadedCard, loadedCard.gate, reloaded.context.value), true);
  assert.equal(reloaded.livePlan.value.errors.some((e) => e.category === 'global_risk'), false);
  reloaded.syncFromBridge();
  assert.equal(loadedCard.global_ack, true, 'syncFromBridge must not wipe valid reloaded SHA-256 global_ack');

  // (4) Editing the pure-global card must invalidate the SHA-256 acknowledgement immediately.
  loadedCard.gate.udp = true;
  reloaded.markDirty();
  assert.equal(loadedCard.global_ack, false);
  assert.equal(loadedCard.global_ack_digest, '');
  storedDigestMode = 2;
  assert.equal(await reloaded.prepareTransaction(false), null, 'edited card must require fresh user confirmation');
  reloaded.handleAckGlobal('dev_pure_global');
  const tx2 = await reloaded.prepareTransaction(false);
  assert.ok(tx2);
  assert.equal(tx2.profiles.devices.find((d) => d.id === 'dev_pure_global').global_ack_digest, SRV_DIGEST_2);
}

// Pre-admission errors must NOT trap user in unresolved; checkApplyStatus reports live stages;
// syncAfterUnresolved unlocks and preserves local edits or reconciles applied rev.
{
  const b = createMockBridge();
  const a = await mount({
    ...b,
    applyChanges: async () => {
      const e = new Error('登录已失效，请重新登录。');
      e._preAdmission = true;
      throw e;
    },
  });
  change(a);
  const ok = await a.handleDirectApply();
  assert.equal(ok, false);
  assert.equal(a.unresolved.value, null, 'pre-admission failure must not enter unresolved');
  assert.equal(a.runtimeState.value, 'applied');
  assert.equal(a.statusBanner.value?.retryable, true);
  assert.match(a.statusBanner.value?.text || '', /应用未提交.*登录已失效/);
}
{
  const b = createMockBridge();
  let statusReply = { ok: true, done: false, stage: 'applying', stageDetail: '热重载防火墙' };
  const a = await mount({
    ...b,
    applyChanges: async () => { throw new Error('连接已断开'); },
    getApplyStatus: async () => statusReply,
  });
  change(a);
  await a.handleDirectApply();
  assert.ok(a.unresolved.value, 'mid-flight disconnect enters unresolved');
  assert.match(a.statusBanner.value?.text || '', /热重载防火墙/);
  assert.match(a.statusBanner.value?.detail || '', /查询于 \d\d:\d\d:\d\d/);

  statusReply = { ok: true, done: false, stage: 'not_found', message: '路由器未找到该应用请求记录。' };
  await a.checkApplyStatus();
  assert.match(a.statusBanner.value?.text || '', /未找到该应用请求记录/);
  assert.match(a.statusBanner.value?.text || '', /刷新状态/);

  // syncAfterUnresolved when router did NOT apply preserves local draft and unlocks apply button.
  const localBeforeSync = transaction.profileContent(a.profiles.value);
  await a.syncAfterUnresolved();
  assert.equal(a.unresolved.value, null, 'syncAfterUnresolved must clear unresolved');
  assert.equal(transaction.profileContent(a.profiles.value), localBeforeSync, 'local draft must be preserved');
  assert.equal(a.dirty.value, true);
  assert.match(a.statusBanner.value?.text || '', /上次提交未生效.*本地修改已保留/);
}
{
  // syncAfterUnresolved when router DID actually apply reconciles appliedRev and clears dirty.
  const b = createMockBridge();
  const a = await mount({
    ...b,
    applyChanges: async (req) => {
      await b.applyChanges(req);
      throw new Error('drop after commit');
    },
    getApplyStatus: async () => ({ ok: false, done: false, stage: 'denied', message: '会话已变更' }),
  });
  change(a);
  await a.handleDirectApply();
  assert.ok(a.unresolved.value);
  assert.match(a.statusBanner.value?.text || '', /会话已变更/);

  await a.syncAfterUnresolved();
  assert.equal(a.unresolved.value, null);
  assert.equal(a.appliedRev.value, 2);
  assert.equal(a.dirty.value, false);
  assert.match(a.statusBanner.value?.text || '', /上次提交已生效.*#2/);
}
{
  // Pinpointed error formatting: 1-based rule index, preset ID, multi-error detail,
  // virtual-node errors never overwrite banner with "仅存在于运行版", and remaining_xray locate works.
  const b = createMockBridge();
  const a = await mount(b);
  const firstRemRule = a.profiles.value.remaining_xray.rules[0];
  const res = a.store.formatPlanErrors([
    { code: 'routing_unresolved', message: '活动引用无效，未生成可误用的部分路由或 DNS 候选。' },
    { code: 'unresolved_preset', deviceId: 'remaining_xray', ruleId: firstRemRule.id, field: 'my_deleted_set', message: '规则集缺失' },
    { code: 'missing', deviceId: 'xc_pc', ruleId: 'r_pc_ai', nodeId: '999', message: '节点失效' },
    { code: 'group_empty', deviceId: 'grp_test', message: '空分组' },
  ]);
  assert.match(res.text, /规则 #1/);
  assert.match(res.text, /my_deleted_set/);
  assert.equal(res.locate?.cardId, 'remaining_xray');
  assert.equal(res.locate?.ruleId, firstRemRule.id);
  assert.match(res.detail, /2\..*节点 #999/);
  assert.match(res.detail, /3\..*虚拟节点「grp_test」/);
  assert.doesNotMatch(res.text + res.detail, /活动引用无效，未生成可误用的部分路由/, 'summary routing_unresolved must be suppressed when concrete errors exist');

  // Auto-locate with silent:true on unknown/virtual card must NEVER overwrite the error banner.
  a.store.showBanner('error', res.text, { sticky: true });
  await a.locateTarget({ cardId: 'grp_test', silent: true });
  assert.equal(a.statusBanner.value?.text, res.text);

  // Structure error pinpointing for remaining_xray rule.
  const sErr = a.store.formatStructureErrors([
    { path: 'remaining_xray.rules[0].port', rule_id: firstRemRule.id, message: '端口格式无效' },
  ]);
  assert.match(sErr.text, /规则 #1.*「目标端口」.*端口格式无效/);
  assert.equal(sErr.locate?.cardId, 'remaining_xray');
  assert.equal(sErr.locate?.ruleId, firstRemRule.id);
}

console.log('PASS: schema migration, device order, dormant rules, snapshots, draft, preview, recovery, rollback, undo, CN protection, unresolved reconciliation and pinpointed error diagnostics');
