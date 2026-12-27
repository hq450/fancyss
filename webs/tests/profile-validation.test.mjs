// Offline checks for persisted documents. Demo constructors may represent an
// incomplete edit, but neither a loader nor a commit may normalize it away.
import assert from 'node:assert/strict';
import * as vue from 'vue';
import { parse } from 'vue/compiler-sfc';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import * as schema from '../src/shunt/schema.js';
import { createMockBridge } from '../src/shunt/bridge.js';
import { readLoadedProfiles } from '../src/shunt/transaction.js';

const hint = '02:00:00:00:03:22';
const mac = '02:00:00:00:03:23';
const tv = schema.createDevice({
  id: 'tv', mode: 7, port_slot: 3341,
  members: [{ ip: '192.168.3.22', match_mode: 'ip_mac', ipv6_mode: 'mac', mac, mac_hint: hint }],
  rules: [schema.createRule({
    id: 'tv_media', match_type: 'custom', target: { kind: 'node', identity: 'old' },
    custom_domains: ['regexp:^cdn[0-9]{1,3}\\.example\\.org$'], custom_ips: ['2001:db8::1/128'],
  })],
});
const profile = { ...schema.createDefaultProfiles(), rev: 0, updated_at: 0, devices: [tv], default_acl_mode: 0 };
const read = profiles => readLoadedProfiles({ ok: true, schemaVersion: 2, status: 'ok',
  profiles, appliedRev: 0, savedRev: 0, runtimeState: 'applied' });
const normalized = schema.normalizeProfiles(profile);
assert.equal(normalized.updated_at, 0);
assert.equal(normalized.devices[0].members[0].mac_hint, hint);
assert(!Object.hasOwn(normalized.devices[0].rules[0].target, 'node_id'));
assert.deepEqual(schema.normalizeProfiles(normalized), normalized);
assert.deepEqual(read(profile).saved, normalized);
assert.equal(schema.validateProfileStructure(schema.createDefaultProfiles()).ok, true);
const reserved = structuredClone(profile);
reserved.devices[0].rules[0].id = '__blacklist__';
assert.equal(schema.validateProfileStructure(reserved).issues[0].code, 'reserved_id');
for (const status of ['not_initialized', 'empty', 'corrupted', 'future_schema']) {
  const result = readLoadedProfiles({ ok: false, status });
  assert.equal(result.error, status);
  assert.equal(result.saved, undefined);
}

// Retired v1 shape and top-level ingress_mode are rejected in strict v2.
const legacy = { ...profile, version: 1, kernel_cards: [], xray_cards: [] };
delete legacy.devices;
assert.equal(schema.validateProfileStructure(legacy).ok, false);
assert.equal(schema.validateProfileStructure({ ...profile, ingress_mode: 'all' }).issues[0].code, 'unknown_field');

function reject(change, path) {
  const raw = structuredClone(profile);
  const device = raw.devices[0];
  change(device, device.rules[0], raw);
  const original = structuredClone(raw);
  const verdict = schema.validateProfileStructure(raw);
  assert.equal(verdict.ok, false, path);
  const issue = verdict.issues.find(i => i.path === path);
  assert(issue?.message && issue.code, path + ' ' + verdict.errors.join(' '));
  if (path.startsWith('devices[0].rules[0].')) {
    assert.equal(issue.rule_id, 'tv_media');
    assert.equal(issue.device_id, 'tv');
  }
  assert.equal(read(raw).error, 'corrupted', path);
  assert.throws(() => schema.normalizeProfiles(raw), e => e.issues.some(i => i.path === path));
  assert.deepEqual(raw, original);
}

reject(c => { c.members[0].mac = ''; }, 'devices[0].members[0].mac');
reject(c => { delete c.members[0].mac; }, 'devices[0].members[0].mac');
reject(c => { c.members[0].mac = '01:00:00:00:00:09'; }, 'devices[0].members[0].mac');
reject(c => { c.members[0].ip = '192.168.3.0/24'; }, 'devices[0].members[0].ip');
reject(c => { c.enabled = '0'; }, 'devices[0].enabled');
reject(c => { delete c.port_slot; }, 'devices[0].port_slot');
reject(c => { c.mode = 0; c.gate.ports = 'custom'; }, 'devices[0].gate.custom_ports');
reject(c => { c.gate.ports = 'custom'; c.gate.custom_ports = '1-2,3-4,5-6,7-8,9-10,11-12,13-14,15-16'; }, 'devices[0].gate.custom_ports');
reject(c => { c.type = 'xray'; }, 'devices[0].type');
reject(c => { c.id = 'unsafe tag'; }, 'devices[0].id');
reject(c => { c.outbound_order = ['node:1@ ']; }, 'devices[0].outbound_order[0]');
reject((c, r) => { c.mode = 2; r.port = '65536'; }, 'devices[0].rules[0].port');
reject((c, r) => { c.enabled = false; r.target.node_id = '03'; }, 'devices[0].rules[0].target.node_id');
reject((c, r) => { r.enabled = false; r.protocol = ['smtp']; }, 'devices[0].rules[0].protocol[0]');
reject((c, r) => { r.custom_ips = ['2001:db8::/129']; }, 'devices[0].rules[0].custom_ips[0]');
reject((c, r) => { r.custom_domains = ['example.org\nsecond.example']; }, 'devices[0].rules[0].custom_domains[0]');
reject((c, r, p) => { p.remaining_xray.rules.push(r); }, 'remaining_xray.rules[0].id');
reject((c, r, p) => { p.extra = true; }, 'extra');

// Reproduce V38 before normalization and in a temporarily invalid edit. A
// hint-only address must not become a source, dual-stack match or conflict.
const missing = structuredClone(tv);
missing.members[0].mac = '';
assert.equal(missing.members[0].mac, '');
assert.equal(missing.members[0].mac_hint, hint);
assert.equal(schema.getDeviceIpStackStatus(missing, { proxyIpv6: true }).dualStack, false);
const q = { family: 'ipv6', ip: '2001:db8:3::22', mac: hint, destIp: '2001:db8:4::2', network: 'tcp', port: 443 };
const trace = card => schema.traceTraffic({ ...profile, devices: [card] }, q, { mainMode: 7, proxyIpv6: true });
assert.notEqual(trace(missing).cardId, tv.id);
assert.notEqual(trace(tv).cardId, tv.id);
const withHintMac = structuredClone(tv);
withHintMac.members[0].mac = hint;
assert.equal(trace(withHintMac).cardId, tv.id);
const withHintSkip = structuredClone(withHintMac);
withHintSkip.members[0].ipv6_mode = 'skip';
assert.notEqual(trace(withHintSkip).cardId, tv.id);
const ipOnly = structuredClone(tv);
ipOnly.members[0] = { ...ipOnly.members[0], mac: '', match_mode: 'ip', ipv6_mode: 'skip' };
const ipDoc = schema.normalizeProfiles({ ...profile, devices: [ipOnly] });
assert.equal(ipDoc.devices[0].members[0].mac, '');
assert.equal(ipDoc.devices[0].members[0].mac_hint, hint);
const lower = schema.createDevice({ id: 'lower', members: [{ match_mode: 'mac', mac: hint }] });
const conflicts = schema.analyzeCardConflicts({ ...profile, devices: [missing, lower] }, { proxyIpv6: true });
assert.equal(conflicts.has('lower'), false);

// Exercise the real editor and trace picker without an HTTP server.
function component(name, props, expose, emit = () => {}) {
  const raw = readFileSync(new URL('../src/components/' + name + '.vue', import.meta.url), 'utf8');
  const source = parse(raw).descriptor.scriptSetup.content;
  return vm.runInNewContext(source.slice(source.indexOf('const props = defineProps')) + '\n;({' + expose + '})', {
    ...vue, ...schema, defineProps: () => props, defineEmits: () => emit,
    useModalA11y() {}, usePluginModalPosition: () => ({ modalStyle: vue.ref({}) }), onMounted() {}, onBeforeUnmount() {},
  });
}
const props = { open: true, mode: 'edit', mainMode: 7, editCard: missing, nodes: [], lanDevices: [], tailscalePeers: [], devices: [missing], presets: [], presetMeta: {} };
const events = [];
const editor = component('DeviceEditorModal', props, 'form,submit,errorMsg', (...args) => events.push(args));
assert.equal(editor.form.value.members[0].mac, '');
editor.submit();
assert.equal(events.length, 0);
assert.match(editor.errorMsg.value, /MAC/);
const skipCard = structuredClone(tv);
skipCard.mode = 2;
skipCard.members[0].ipv6_mode = 'skip';
const renamed = component('DeviceEditorModal', { ...props, editCard: skipCard },
  'form,submit', (...args) => events.push(args));
renamed.form.value.name = '新名称';
renamed.submit();
assert.equal(events[0][1].members[0].ipv6_mode, 'skip');
assert.equal(events[0][1].members[0].mac_hint, hint);

// New device routing wizard: requires >=1 selected client device before advancing, does not author Xray rules inline, and optionally protects global ingress with chnlist direct.
{
  const createEvents = [];
  const createProps = {
    open: true,
    mode: 'create',
    mainMode: 7,
    editCard: null,
    nodes: [{ id: '1', name: 'HK', identity: 'hk1', type: 3, typeName: 'VLESS', cfgErr: '', shuntSupported: true }],
    currentNode: { id: '1', name: 'HK', identity: 'hk1', type: 3, typeName: 'VLESS', cfgErr: '', shuntSupported: true },
    lanDevices: [],
    tailscalePeers: [],
    devices: [],
    presets: [
      { id: 'ai', name: 'AI', policy: 'proxy', site: ['ai'], ip: [] },
      { id: 'chnlist', name: '国内常见', policy: 'direct', site: ['cn'], ip: ['cn', 'private'] },
    ],
    presetMeta: { items: { ai: { label: 'AI', policy: 'proxy' }, chnlist: { label: '国内常见', policy: 'direct' } } },
  };
  const wiz = component(
    'DeviceEditorModal',
    createProps,
    'form,step,canProceedFromStep1,autoAddCnDirectOnGlobal,chooseIngress,goStep,submit,errorMsg',
    (...args) => createEvents.push(args)
  );
  assert.equal(wiz.canProceedFromStep1.value, false);
  wiz.goStep(2);
  assert.equal(wiz.step.value, 1);
  assert.match(wiz.errorMsg.value, /至少选择 1 台/);
  wiz.submit();
  assert.equal(createEvents.length, 0);

  // Adding a client device unblocks Step 2 -> Step 3 -> Create
  wiz.form.value.members.push({ id: 'm1', label: '主力手机', enabled: true, match_mode: 'ip', ip: '192.168.3.131', mac: '', ipv6_mode: 'skip' });
  assert.equal(wiz.canProceedFromStep1.value, true);
  wiz.goStep(2);
  assert.equal(wiz.step.value, 2);
  assert.equal(wiz.form.value.name, '主力手机');
  wiz.goStep(3);
  assert.equal(wiz.step.value, 3);
  wiz.submit();
  assert.equal(createEvents.length, 1);
  assert.equal(createEvents[0][1].rules.length, 0);

  // Global ingress with default protection adds chnlist -> direct
  wiz.goStep(2);
  wiz.chooseIngress('all');
  wiz.goStep(3);
  wiz.submit();
  assert.equal(createEvents.length, 2);
  assert.equal(createEvents[1][1].rules.length, 1);
  assert.equal(createEvents[1][1].rules[0].preset_id, 'chnlist');
  assert.equal(createEvents[1][1].rules[0].target.kind, 'direct');
}
const tracer = component('TrafficTracer', { profiles: ipDoc, nodes: [], lanDevices: [], tailscalePeers: [] }, 'deviceChoices');
assert.equal(tracer.deviceChoices.value[0].mac, '');

// The preview may show blocking errors but cannot mint a usable commit token.
const b = createMockBridge();
const initial = await b.loadProfiles();
const invalid = structuredClone(initial.profiles);
invalid.devices[1].gate.ports = 'custom';
invalid.devices[1].gate.custom_ports = '';
const plan = await b.planChanges({ baseRev: initial.savedRev, profiles: invalid });
assert.equal(plan.ok, false);
assert(plan.errors.some(issue => issue.path === 'devices[1].gate.custom_ports' && issue.cardId === invalid.devices[1].id));
const req = { requestId: 'reject', profiles: invalid, baseRev: initial.savedRev, planId: plan.planId, candidateDigest: plan.candidateDigest };
assert.equal((await b.saveProfiles(req)).ok, false);
assert.equal((await b.applyChanges(req)).ok, false);
assert.deepEqual(await b.loadProfiles(), initial);
console.log('PASS: strict field diagnostics, nested references, dormant gates, hint isolation, V38 and transaction guards');
