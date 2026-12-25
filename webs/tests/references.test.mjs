// B03. Standalone catalogs exercise both the projection and its Vue consumers.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import * as vue from 'vue';
import { parse } from 'vue/compiler-sfc';
import * as S from '../src/shunt/schema.js';
import { planContextKey } from '../src/shunt/transaction.js';

const node = (id, identity, type = 4) => ({ id, identity, name: identity, type });
const nodes = [node('1', 'one'), node('2', 'two'), node('3', 'new'), node('7', 'old')];
const fixed = (node_id, identity) => ({ kind: 'node', node_id, identity });
const rule = (id, target) => S.createRule({ id, name: id, preset_id: 'mix', target });
const profiles = S.createDefaultProfiles();
const device = S.createDevice({ id: 'tv', members: [{ ip: '192.0.2.11' }], mode: 7, port_slot: 3341 });
profiles.devices.push(device);
const presets = [{ id: 'mix', site: ['cn'], ip: ['cn', 'private'] }];
const input = { profiles, nodes, mainMode: 7, mainId: '1', rulesetRev: 'r1', presets };
const result = patch => S.resolveProfileReferences({ ...input, ...patch });
const ctx = { currentNode: nodes[0], nodes, presets };
const hits = (q, current = nodes[0], source) => S.queryEntityReferences(profiles, q, nodes, current, 7, source);
const main = { kind: 'main' };
device.rules = [rule('pin', fixed('1', 'one')), rule('dynamic', main)];
const unchanged = structuredClone(profiles);
const start = result();
assert.equal(start.ok, true);
assert.deepEqual(start.physicalTags, ['proxy1']);
assert.equal(start.presets.length, 1);
assert.deepEqual(result({ mainId: '2' }).physicalTags, ['proxy2', 'proxy1']);
assert.deepEqual(result(), start);
assert.deepEqual(profiles, unchanged);
const columns = S.buildOrderedOutbounds(device.rules, main, [], nodes, nodes[0]);
assert.deepEqual(columns.map(c => c.sharedStats), [false, true]);
assert.equal(columns[0].referenceKey, columns[1].referenceKey);
const pin = { kind: 'node', id: '1' };
assert.deepEqual(hits(pin, nodes[1]).map(r => r.ruleId), ['pin']);
assert.ok(hits(pin).some(r => r.bindingType === 'dynamic_main'));
const stale = node('1', 'obsolete', 6);
assert.equal(S.resolveNodeTarget(main, nodes, stale).node.identity, 'one');
assert.equal(S.resolveNodeTarget(main, [], stale).status, 'missing');
assert.equal(S.resolveNodeTarget(main, undefined, nodes[0]).status, 'exact');
assert.equal(S.computeApplyPlan(profiles, profiles, { ...ctx, currentNode: stale }).ok, true);
assert.equal(S.computeApplyPlan(profiles, profiles, { ...ctx, nodes: nodes.slice(1) }).ok, false);

// The old and new physical node can share an ID with several logical
// references. A fixed alias must not mask a change to the main revision.
const fixedLast = structuredClone(profiles);
fixedLast.devices[0].default_target = fixed('1', 'one');
assert.equal(S.computeApplyPlan(fixedLast, fixedLast, {
  ...ctx, runningCurrentNode: { ...nodes[0], rev: 3 }, currentNode: { ...nodes[0], rev: 4 },
}).tier, 2);
for (const invalid of [
  { runningNodes: [...nodes, nodes[0]] }, { runningNodes: null }, { runningSourceNodes: [{}] },
  { runningPresets: [{}] }, { runningCustomPresets: {} },
]) {
  const plan = S.computeApplyPlan(profiles, profiles, { ...ctx, ...invalid });
  assert.equal(plan.ok, false);
  assert.ok(plan.errors.some(e => e.category === 'schema'));
}

const old = fixed('3', 'old');
const idOnly = { kind: 'node', node_id: '3' };
const sourceNodes = [{ id: '3', identity: 'old' }];
device.rules = [rule('legacy', idOnly)];
assert.equal(result().ok, false);
assert.equal(result({ sourceNodes }).references[0].nodeId, '7');
assert.deepEqual(hits({ kind: 'node', id: '3' }), []);
assert.equal(hits({ kind: 'node', id: '7' }, nodes[0], sourceNodes)[0].status, 'rebound');
const duplicated = [...nodes, node('8', 'old')];
device.rules = [rule('move', old)];
assert.deepEqual(result({ nodes: duplicated }).references[0].candidates, ['7', '8']);
assert.equal(S.resolveNodeTarget(fixed('7', 'old'), duplicated).status, 'exact');
assert.deepEqual(S.buildXrayPhysicalRules(device.rules[0], ctx).map(r => r.outboundTag), ['proxy7', 'proxy7']);
for (const patch of [{ cfgErr: 'bad' }, { shuntSupported: false }, { type: 6 }, { type: 999 }]) {
  const changed = [...nodes.slice(0, 3), { ...nodes[3], ...patch }];
  assert.equal(result({ nodes: changed }).references[0].status, 'unsupported');
  assert.deepEqual(result({ nodes: changed }).physicalTags, ['proxy1']);
  assert.equal(S.computeApplyPlan(profiles, profiles, { ...ctx, nodes: changed }).ok, false);
}
device.rules = [rule('a', fixed('3', 'gone')), rule('b', fixed('8', 'gone')), rule('c', idOnly)];
const choices = S.referenceChoices(profiles, nodes, null, presets);
for (const [key, ids] of [
  ['unresolved:node:3@gone', ['a']], ['unresolved:node:8@gone', ['b']],
  ['unresolved:node:3', ['c']], ['unresolved:main', ['__default__', '__default__']],
]) {
  assert.deepEqual(hits(choices.find(c => c.key === key), null).map(h => h.ruleId), ids);
}

device.rules = [rule('reactivate', old)];
const check = () => S.computeApplyPlan(profiles, profiles, { ...ctx, presets: [] });
for (const [object, key, disabled] of [[device.rules[0], 'enabled', false], [device, 'enabled', false], [device, 'mode', 2]]) {
  const original = object[key];
  object[key] = disabled;
  assert.equal(check().ok, true);
  assert.ok(check().warnings.some(w => w.category === 'preset'));
  assert.equal(result({ presets: [] }).ok, true);
  object[key] = original;
  assert.equal(check().ok, false);
  assert.equal(result({ presets: [] }).ok, false);
}
// Mode-7 device card stays active under Mode 2; only pausing or switching mode disables its preset check.
assert.equal(result({ mainMode: 2, presets: [] }).ok, false);
device.enabled = false;
assert.equal(result({ mainMode: 2, presets: [] }).ok, true);
device.enabled = true;
assert.equal(result({ presets: [...presets, ...presets] }).presets[0].status, 'ambiguous');
const customPresets = [{ id: 'mix', domain_b64: btoa('DOMAIN-SUFFIX,Example.org') }];
assert.deepEqual(result({ presets: [], customPresets }).presets[0].domains, ['domain:example.org']);
const key = patch => planContextKey({ ...ctx, customPresets, sourceNodes, ...patch });
assert.notEqual(key(), key({ customPresets: [] }));
assert.notEqual(key(), key({ sourceNodes: [] }));
assert.equal(key(), key({ sourceNodes: [{ ...sourceNodes[0], name: 'renamed' }] }));
device.default_target = idOnly;
device.gate.ingress_mode = 'on_demand';
assert.equal(result().ok, true);
device.gate.ingress_mode = 'chnroute';
assert.equal(result().ok, false);

for (const patch of [{ nodes: [...nodes, nodes[0]] }, { sourceNodes: [{ id: '03' }] },
  { rulesetRev: ' ' }, { mainId: 1 }, { extra: true }]) assert.throws(() => result(patch), TypeError);
device.rules = Array.from({ length: 257 }, (_, i) => rule('r' + i, fixed('999', 'same')));
assert.throws(() => result({ nodes: Array.from({ length: 256 }, (_, i) => node(String(i + 1), 'same')) }), RangeError);

// A subscription can refresh while a fixed target is selected in the editor.
const source = parse(readFileSync(new URL('../src/components/RuleEditorModal.vue', import.meta.url), 'utf8')).descriptor.scriptSetup.content;
const events = [];
const props = vue.reactive({ open: true, mode: 'rule', rule: rule('edit', old), treeActive: true,
  ...ctx, nodes: [nodes[0], node('3', 'old')] });
const editor = vm.runInNewContext(source.slice(source.indexOf('const props = defineProps')) +
  '\n;({submit, form, physicalPreviewRules})', { ...vue, ...S, useModalA11y() {}, usePluginModalPosition: () => ({ modalStyle: vue.ref({}) }),
  defineProps: () => props, defineEmits: () => (...args) => events.push(args) });
props.nodes = nodes.slice(0, 3);
assert.equal(editor.physicalPreviewRules.value.length, 0);
editor.submit();
assert.equal(events.length, 0);
props.nodes = nodes;
assert.equal(editor.physicalPreviewRules.value[0].outboundTag, 'proxy7');
props.presets = [];
editor.submit();
assert.equal(events.length, 0);
editor.form.value.enabled = false;
editor.submit();
assert.equal(events[0][1].target.node_id, '7');
assert.equal(events[0][1].target.identity, 'old');
assert.equal(events[0][1].preset_id, 'mix');
console.log('PASS: identity, failover, preset validation, reverse references, editor refresh and transaction catalog binding');

// A sleeping chain is still a dependency of both its relay and landing.
{
  const chain = { ...node('5','chain',10), chain_relay_id:'3', chain_relay_identity:'old',
    chain_landing_id:'1', chain_landing_identity:'one' };
  const d = S.createDefaultProfiles();
  const c = S.createDevice({ id:'chain-card', members:[{ ip:'192.0.2.20' }], mode:0 });
  c.rules = [rule('asleep', fixed('5','chain'))];
  d.devices.push(c);
  const query = (id, identity) => S.queryEntityReferences(d, {kind:'node', id, identity}, [...nodes,chain],nodes[1]);
  assert.equal(query('7','old').filter(r=>r.bindingType==='chain_relay' && !r.active).length,1);
  assert(!query('3','new').some(r=>r.bindingType==='chain_relay'));
  assert.equal(query('1','one').filter(r=>r.bindingType==='chain_landing' && !r.active).length,1);
}
