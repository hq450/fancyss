import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  compareTraceResults, computeApplyPlan, createDefaultProfiles, createDevice, createRule, createCnDirectRule,
  hasCnDirectProtection, isOnDemandProtocolUnsupported, isProjectableDomain, traceTraffic,
} from '../src/shunt/schema.js';
import { REAL_PRESET_CATALOG as presets } from '../src/shunt/bridge.js';

const ctx = { mainMode: 7, proxyIpv6: true, presets, currentNode: { id: '1', name: 'Main', type: 4 } };
const host = '192.168.3.22';
const mac = 'A4:83:E7:11:22:33';
const ip = { targetType: 'ip', destIp: '8.8.8.8' };
const udp = { ...ip, network: 'udp', port: 3000 };
const trace = (profiles, q, cfg = {}) => traceTraffic(profiles, { ip: host, mac, ...q }, { ...ctx, ...cfg });
const block = { kind: 'block' };
const first = createRule({ id: 'first', name: 'UDP', match_type: 'any', network: 'udp', port: '3000', target: block });
const second = createRule({ id: 'second', name: 'CIDR', match_type: 'custom', custom_ips: ['8.8.8.8/32'], network: 'udp' });
const profiles = createDefaultProfiles();
profiles.default_gate.ingress_mode = 'on_demand';
profiles.remaining_xray.rules = [first, second];
const hit = trace(profiles, udp);
assert.equal(hit.ruleId, 'first');
assert.match(hit.outboundLabel, /reject/);
assert.ok(hit.steps.some((s) => s.label.includes('静态网段')));
profiles.remaining_xray.rules = [first];
profiles.devices = [createDevice({ mode: 7,
  id: 'other', ip: '192.168.3.88', rules: [{ ...second, network: 'tcp', port: '80' }],
  gate: { ingress_mode: 'on_demand', udp: true, ports: 'all' },
})];
const shared = trace(profiles, udp);
assert.equal(shared.ruleId, 'first');
assert.ok(shared.steps.some((s) => s.label.includes('其他卡共享')));
assert.match(trace(profiles, { ...udp, port: 443 }).outboundLabel, /REJECT/);
profiles.devices[0].enabled = false;
assert.ok(!trace(profiles, udp).steps.some((s) => s.label.includes('其他卡共享')));
for (const expr of ['keyword:hello', 'regexp:^hello']) {
  const rule = createRule({ match_type: 'custom', custom_domains: [expr], target: block });
  assert.equal(isProjectableDomain(expr), false);
  assert.equal(isOnDemandProtocolUnsupported(rule), true);
  profiles.remaining_xray.rules = [rule];
  const without = structuredClone(profiles);
  without.remaining_xray.rules = [];
  assert.equal(computeApplyPlan(without, profiles, ctx).tier, 1, 'No DNS changes for an unprojectable rule');
  const result = trace(profiles, { domain: 'hello.example.org' });
  assert.notEqual(result.certainty, 'certain');
  assert.ok(result.steps.some((s) => s.label.includes('未找到可独立引流')));
}
for (const expr of ['domain:example.org', 'full:example.org', 'example.org', 'geosite:cn']) {
  assert.equal(isProjectableDomain(expr), true);
}
profiles.remaining_xray.rules = [createRule({ match_type: 'custom', custom_domains: ['full:foo.example'], target: block })];
assert.equal(trace(profiles, { domain: 'foo.example' }).certainty, 'conditional');
assert.equal(trace(profiles, { domain: 'x.foo.example' }).ruleId, '__ondemand_direct__');
const afterUser = trace(profiles, { domain: 'foo.example' });
profiles.blacklist_policy = 'legacy_before_user_rules';
const legacy = trace(profiles, { domain: 'foo.example' });
assert.ok(legacy.steps.some((s) => s.label.includes('旧版黑名单优先')));
assert.ok(compareTraceResults(legacy, afterUser).divergeIndex >= 0);

// Same kernel address, independent Xray names, and real prefix boundaries.
const listed = createDefaultProfiles();
listed.remaining_xray.rules = [createRule({ id: 'video', match_type: 'custom',
  custom_domains: ['domain:video.example.test'], target: block })];
listed.remaining_xray.default_target = { kind: 'direct' };
const empty = { whiteDomains: [], whiteCidrs: [], blackDomains: [], blackCidrs: [] };
for (const [family, suffix, destIp, cidr, outside] of [
  ['ipv4', '', '198.51.100.18', '198.51.100.0/25', '198.51.100.128'],
  ['ipv6', '6', '2001:db8:2::8', '2001:db8:2::/65', '2001:db8:2:0:8000::'],
]) {
  listed.blacklist_policy = 'legacy_before_user_rules';
  const q = { family, ip: '', destIp, domain: 'video.example.test', sniffed: true,
    sets: ['gfwlist' + suffix, 'black_list' + suffix] };
  const check = (fields) => trace(listed, { ...q, ...fields });
  assert.equal(check({}).ruleId, 'video');
  assert.equal(check({}).certainty, 'conditional');
  assert.equal(check({ sets: [...q.sets, 'black_domain'] }).ruleId, '__blacklist__');
  const names = { ...empty, blackDomains: ['domain:other.test'], whiteDomains: ['full:direct.test'] };
  assert.equal(check({ xrayLists: names }).ruleId, 'video');
  assert.equal(check({ xrayLists: names }).certainty, 'certain');
  assert.equal(check({ xrayLists: names, domain: 'x.other.test' }).ruleId, '__blacklist__');
  assert.equal(check({ xrayLists: names, domain: 'notother.test' }).ruleId, '__default__');
  assert.match(check({ xrayLists: names, domain: 'direct.test' }).outboundLabel, /Xray直连/);
  const addresses = { ...empty, blackCidrs: [cidr] };
  assert.equal(check({ xrayLists: addresses }).ruleId, '__blacklist__');
  assert.equal(check({ xrayLists: addresses, destIp: outside }).ruleId, 'video');
  assert.match(check({ xrayLists: { ...addresses, whiteCidrs: [cidr] } }).outboundLabel, /Xray直连/);
  assert.match(check({ sets: [...q.sets, 'white_list' + suffix] }).outboundLabel, /内核直连/);
  assert.equal(check({ xrayLists: { blackCidrs: ['::/129'] } }).certainty, 'insufficient');
  assert.equal(check({ xrayLists: empty, sets: [...q.sets, 'black_domain'] }).certainty, 'insufficient');
  listed.blacklist_policy = 'after_user_rules';
  assert.equal(check({ xrayLists: addresses }).ruleId, 'video');
  assert.equal(check({ xrayLists: addresses, domain: 'other.test' }).ruleId, '__blacklist__');
  assert.equal(check({ xrayLists: { whiteDomains: [], whiteCidrs: [] } }).certainty, 'certain');
}

// One ordered pass, including overlaps between ordinary and Xray modes.
const xray = createDevice({ id: 'device', mode: 7, ip: host, default_target: block,
  gate: { ports: '443', udp: true, quic_block: false } });
const bypass = createDevice({ id: 'ordinary', ip: host, mode: 0 });
const mixed = createDefaultProfiles();
mixed.devices = [xray, bypass];
assert.equal(trace(mixed, ip).cardId, 'device');
assert.equal(trace(mixed, ip).cardType, 'device');
assert.match(trace(mixed, ip).outboundLabel, /reject/);
assert.match(trace(mixed, { ...ip, port: 22 }).outboundLabel, /端口未纳入/);
// Under Mode 2, an active Mode-7 device card still matches ahead of lower cards.
assert.equal(trace(mixed, ip, { mainMode: 2 }).cardId, 'device');
assert.match(trace(mixed, ip, { mainMode: 2 }).outboundLabel, /reject/);
assert.equal(trace(mixed, ip).cardId, 'device');
mixed.devices.reverse();
assert.equal(trace(mixed, ip).cardId, 'ordinary');
assert.match(trace(mixed, ip).outboundLabel, /不代理/);
mixed.devices[0].mode = 2;
assert.equal(trace(mixed, ip).cardId, 'ordinary');
assert.ok(trace(mixed, ip).steps.some(s => s.label.includes('direct-main-in')));
mixed.devices[0].enabled = false;
assert.equal(trace(mixed, ip).cardId, 'device');
mixed.devices[1].mode = 5;
assert.ok(trace(mixed, ip).steps.some(s => s.label.includes('direct-main-in')));
mixed.devices[1].mode = 7;
assert.match(trace(mixed, ip).outboundLabel, /reject/);

// A v4-only device above a MAC match wins only for the address family it
// owns. The same MAC-only bypass takes IPv4 too when moved to the top.
const dual = createDefaultProfiles();
dual.devices = [createDevice({ mode: 7, id: 'ipv4', ip: host, match_mode: 'ip', default_target: block }),
  createDevice({ mode: 0, id: 'mac', match_mode: 'mac', mac })];
const external6 = { family: 'ipv6', ip: '2001:db8::9', targetType: 'ip', destIp: '2606:4700:4700::1111' };
assert.equal(trace(dual, ip).cardId, 'ipv4');
assert.equal(trace(dual, external6).cardId, 'mac');
dual.devices.reverse();
assert.equal(trace(dual, ip).cardId, 'mac');
assert.equal(trace(dual, external6).cardId, 'mac');

// Legacy follow_shunt enters the remaining tree without testing another gate.
profiles.devices = [createDevice({ id: 'kernel', match_mode: 'ip', ip: '192.168.3.0/24', mode: 5,
  gate: { ports: '443', udp: true, quic_block: false }, outbound_policy: 'follow_shunt' }), xray];
profiles.default_gate.udp = false;
profiles.remaining_xray.rules = [first];
assert.equal(trace(profiles, udp).ruleId, 'first');
assert.equal(trace(profiles, udp).cardId, 'remaining_xray');
const uncoupled = structuredClone(profiles);
profiles.devices[0].gate.legacy_udp_port_coupling = true;
assert.equal(computeApplyPlan(uncoupled, profiles, ctx).tier, 2);
assert.match(trace(profiles, udp).outboundLabel, /UDP 端口未纳入/);
assert.match(trace(profiles, { ...ip, port: 22 }).outboundLabel, /TCP 端口未纳入/);
profiles.default_acl_mode = 0;
for (const mainMode of [2, 7]) {
  assert.match(trace(profiles, { ...ip, skipDeviceMatch: true }, { mainMode }).outboundLabel, /默认主机不代理/);
}
profiles.devices[0].mode = 0;
assert.equal(trace(profiles, udp).cardId, 'kernel');
profiles.devices[0].members[0].match_mode = 'ip_mac';
profiles.devices[0].members[0].ip = host;
profiles.devices[0].members[0].mac = mac;
assert.equal(trace(profiles, { ...ip, mac: '' }).certainty, 'insufficient');
const v6 = { family: 'ipv6', ip: '2001:db8::2', targetType: 'ip', destIp: '2606:4700:4700::1111' };
profiles.devices[0].members[0].ipv6_mode = 'mac';
assert.equal(trace(profiles, v6).cardId, 'kernel');
assert.equal(trace(profiles, v6, { capabilities: { xtMacV6: false } }).cardId, 'remaining_xray');
assert.equal(trace(profiles, v6, { capabilities: { ipv6Deferred: true } }).cardType, 'system');
profiles.devices[0].members[0].ipv6_mode = 'skip';
assert.equal(trace(profiles, v6).cardId, 'remaining_xray');
assert.equal(trace(profiles, v6, { mainMode: 2 }).cardId, 'default_kernel');

const all = createDefaultProfiles();
all.default_gate.ingress_mode = 'all';
for (const q of [{ ...ip, destIp: '192.168.3.1' }, { ...ip, destIp: '127.0.0.1' }, { ...v6, destIp: 'fe80::1' }]) {
  assert.equal(trace(all, q).cardType, 'system');
  assert.match(trace(all, q).outboundLabel, /直连/);
}
assert.equal(createCnDirectRule([]), null);
const cn = createCnDirectRule(presets);
assert.equal(hasCnDirectProtection([cn], presets), true);
assert.equal(hasCnDirectProtection([cn], []), false);
for (const patch of [{ network: 'udp', port: '53' }, { network: 'tcp', port: '443' }, { enabled: false }]) {
  assert.equal(hasCnDirectProtection([{ ...cn, ...patch }], presets), false);
}
assert.equal(hasCnDirectProtection([first, cn], presets), false);
all.remaining_xray.rules = [cn];
assert.equal(trace(all, { ...ip, destIp: '119.29.30.11' }).certainty, 'insufficient');

// Exercise the component's actual setup/watchers with Vue reactivity, without a DOM or bundle.
const vue = await import('vue');
const schema = await import('../src/shunt/schema.js');
const sfc = readFileSync(new URL('../src/components/TrafficTracer.vue', import.meta.url), 'utf8');
const setup = sfc.split('<script setup>')[1].split('</script>')[0].replace(/^import .*;$/gm, '');
const props = vue.reactive({ profiles: all, ...ctx, nodes: [], lanDevices: [{ name: 'TV', ip: host, mac }] });
const events = [];
const bindings = {
  ...schema, ref: vue.ref, computed: vue.computed, watch: vue.watch,
  defineProps: () => props, defineEmits: () => (event) => events.push(event),
};
const ui = Function(...Object.keys(bindings), setup +
  '\nreturn {runTrace, draftResult, isStale, targetValue, family, port, srcMac, srcIp, network, protocol};'
)(...Object.values(bindings));
for (const [key, value] of [['targetValue', 'unrelated.invalid'], ['port', '22'], ['network', 'udp'],
  ['protocol', 'quic'], ['srcMac', mac], ['srcIp', host], ['family', 'ipv6']]) {
  ui.runTrace();
  assert.ok(ui.draftResult.value);
  ui[key].value = value;
  await vue.nextTick();
  assert.equal(events.at(-1), 'clear', key);
  assert.equal(ui.draftResult.value, null, key);
  assert.equal(ui.isStale.value, true, key);
}
props.nodes = [{ id: '1', name: 'Main', type: 4, configDigest: 'a' }];
await vue.nextTick();
ui.runTrace();
const firstTrace = ui.draftResult.value;
assert.ok(firstTrace);
props.nodes[0].latency = 31;
props.nodes[0].traffic = { total: 123 };
await vue.nextTick();
assert.equal(ui.draftResult.value, firstTrace);
props.nodes[0].configDigest = 'b';
await vue.nextTick();
assert.equal(ui.draftResult.value, null);
ui.runTrace();
props.rulesetRev = 'new';
await vue.nextTick();
assert.equal(ui.draftResult.value, null);
console.log('PASS: candidate projection, rule order, gate isolation, CN protection, trace invalidation');
