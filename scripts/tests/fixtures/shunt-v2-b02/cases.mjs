// The fixture builder is deliberately independent of both validators. Never
// normalize v2 inputs before testing them, or missing fields become invisible.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = name => JSON.parse(readFileSync(new URL('../shunt-v2/' + name + '.json', import.meta.url)));
const profiles = read('catalog/profiles');
const pairs = read('catalog/paired-profiles');

function materialize(input) {
  const raw = structuredClone(profiles[input.profile]);
  assert.ok(raw, input.profile);
  for (const [path, value] of Object.entries(input.set ?? {})) {
    const parts = path.split('.');
    const key = parts.pop();
    const obj = parts.reduce((obj, name) => obj[name], raw);
    assert.ok(Object.hasOwn(obj, key), path);
    obj[key] = structuredClone(value);
  }
  if (input.order) {
    const byId = new Map(raw.devices.map(device => [device.id, device]));
    assert.deepEqual([...input.order].sort(), [...byId.keys()].sort());
    raw.devices = input.order.map(id => byId.get(id));
  }
  return raw;
}

// These are B02 structural judgments. B01 expected routing decisions and
// reference diagnostics (including V21–24 and V37) are separate contracts.
const invalidV2 = {
  V26: 'devices[0].gate.custom_ports',
  V27: 'devices[0].gate.custom_ports',
  V28: 'devices[0].gate.custom_ports',
  V29: 'version',
  V31: 'devices[0].rules[0].protocol',
  V34: 'devices[0].rules[0].custom_ips[0]',
  V35: 'devices[0].rules[0].custom_ips[0]',
  V38: 'devices[0].mac',
};
const envelopeErrors = { V30: 'corrupted', V32: 'error' };
const missingSlot = new Set(['P03', 'P10', 'P11', 'P12', 'P13', 'P14', 'P17', 'P18']);

function* baselineCases() {
  for (const { id } of read('legacy-dbus/cases')) {
    yield { id, kind: 'legacy', status: 'pending_B04' };
  }
  for (const { id, input, expected } of read('demo-v1/cases')) {
    yield { id, kind: 'migration', raw: materialize(input), status: id === 'D08' ? 'corrupted' : 'ok',
      applied: input.applied && materialize(input.applied), expected };
  }
  for (const { id, input } of read('profiles-v2/cases')) {
    const path = invalidV2[id];
    yield { id, kind: 'profile', raw: materialize(input), path,
      status: id === 'V29' ? 'future_schema' : path ? 'corrupted' : 'ok',
      envelope: input.envelope, envelopeError: envelopeErrors[id] };
  }
  for (const { id, input } of read('pairs/cases')) {
    const raw = structuredClone(pairs[input.profile]);
    assert.ok(raw, id);
    if (missingSlot.has(id)) {
      assert.ok(!Object.hasOwn(raw.devices[0], 'port_slot'), id);
      yield { id, kind: 'profile', raw, status: 'corrupted', path: 'devices[0].port_slot' };
      const fixed = structuredClone(raw);
      fixed.devices[0].port_slot = null;
      yield { id: id + '-with-slot', kind: 'profile', raw: fixed, status: 'ok' };
    } else {
      yield { id, kind: 'profile', raw, status: 'ok' };
    }
  }
}

const d = 'devices[0]';
const r = d + '.rules[0]';
const g = d + '.gate';
const t = r + '.target';
const control = {
  version: 2, rev: 0, updated_at: 1730000000, blacklist_policy: 'after_user_rules',
  default_acl_mode: 'follow',
  default_gate: {
    ingress_mode: 'chnroute', ports: 'common', custom_ports: '',
    udp: true, quic_block: true, legacy_udp_port_coupling: false,
  },
  devices: [{
    id: 'dev_1', enabled: true, mode: 7, match_mode: 'ip_mac',
    ip: '192.0.2.19', mac: '02:00:00:00:00:AA', ipv6_mode: 'mac',
    outbound_policy: 'pin_main', port_slot: null,
    gate: {
      ingress_mode: 'on_demand', ports: 'custom', custom_ports: '80,443,3000-3010',
      udp: true, quic_block: false, legacy_udp_port_coupling: true,
    },
    rules: [{
      id: 'rule-1', enabled: true, match_type: 'custom', network: 'tcp,udp', port: '',
      custom_domains: ['domain:example.test', 'regexp:^cdn[0-9]{1,3}\\.example\\.test$'],
      custom_ips: ['2001:db8::1/128', '192.0.2.1/32'],
      target: { kind: 'node', node_id: '123', identity: 'a@b' },
    }],
    outbound_order: ['main', 'direct', 'block', 'node:123@a@b'],
    default_target: { kind: 'direct' }, global_ack: false, global_ack_digest: '',
  }],
  remaining_xray: { rules: [], default_target: { kind: 'main' }, outbound_order: [], global_ack: false, global_ack_digest: '' },
};

function mutate(changes) {
  const profile = structuredClone(control);
  for (const [path, value] of Object.entries(changes)) {
    const parts = path.replace(/\[(\d+)\]/g, '.$1').split('.');
    const key = parts.pop();
    const parent = parts.reduce((obj, name) => obj[name], profile);
    if (value === undefined) {
      assert.ok(Object.hasOwn(parent, key), path);
      delete parent[key];
    } else {
      parent[key] = structuredClone(value);
    }
  }
  return profile;
}

function* boundaryCases() {
  const valid = (id, changes) => ({ id, kind: 'profile', raw: mutate(changes), status: 'ok' });
  const invalid = (id, path, changes) => ({ id, kind: 'profile', raw: mutate(changes), status: 'corrupted', path });
  yield valid('positive-control', {});
  yield valid('legal-empty', { devices: [], default_acl_mode: 0 });
  yield valid('identity-only', { [t]: { kind: 'node', identity: 'stable' } });
  yield valid('id-only', { [t]: { kind: 'node', node_id: '7' } });
  yield valid('minimum-values', { updated_at: 0, [d + '.port_slot']: 3341, [d + '.id']: 'x', [d + '.ipv6_mode']: 'skip' });
  yield valid('maximum-values', {
    rev: Number.MAX_SAFE_INTEGER, updated_at: Number.MAX_SAFE_INTEGER, [d + '.id']: 'a_-1'.repeat(16),
    [d + '.port_slot']: 3399, [r + '.port']: '1,65535', migration_meta: { legacy_source_digest: 'digest' },
  });
  yield valid('lowercase-mac', { [d + '.mac']: '02:00:00:00:00:ab', [d + '.mac_hint']: '02:00:00:00:00:cd' });
  yield valid('ip-hint-only', {
    [d + '.match_mode']: 'ip', [d + '.ip']: '192.0.2.0/24', [d + '.ipv6_mode']: 'skip',
    [d + '.mac']: undefined, [d + '.mac_hint']: '02:00:00:00:00:CC',
  });
  yield valid('mac-only', { [d + '.match_mode']: 'mac', [d + '.ip']: undefined });
  yield valid('any-without-conditions', {
    [r + '.match_type']: 'any', [r + '.custom_domains']: undefined, [r + '.custom_ips']: undefined,
  });
  yield valid('protocol-pair', { [r + '.match_type']: 'protocol', [r + '.protocol']: ['http', 'tls'] });
  yield valid('custom-domain-only', { [r + '.custom_ips']: undefined });
  yield valid('custom-ip-only', { [r + '.custom_domains']: undefined });
  yield valid('gate-15-slots', { [g + '.custom_ports']: '1-2,3-4,5-6,7-8,9-10,11-12,13-14,65535' });
  yield valid('rule-port-not-multiport', { [r + '.port']: '1-2,3-4,5-6,7-8,9-10,11-12,13-14,15-16' });

  // Every required key is removed individually, even for the dormant tree.
  const required = [
    ['', Object.keys(control)],
    [d, Object.keys(control.devices[0])],
    [g, Object.keys(control.devices[0].gate)],
    ['remaining_xray', Object.keys(control.remaining_xray)],
    [r, ['id', 'enabled', 'match_type', 'network', 'port', 'target']],
    [t, ['kind']],
  ];
  for (const [prefix, keys] of required) {
    for (const key of keys) {
      const field = prefix ? prefix + '.' + key : key;
      yield invalid('missing-' + field, field, { [field]: undefined });
    }
  }

  for (const [path, values] of [
    ['version', ['2', 0, null]], ['rev', [-1, 1.5, '1', Number.MAX_SAFE_INTEGER + 1]],
    ['updated_at', [-1, '1']], ['default_acl_mode', ['0', 2, false]],
    ['blacklist_policy', ['unknown']], ['migration_meta', ['invalid']],
    ['devices', [null, {}]], ['remaining_xray', [false]], ['default_gate', [null]],
    [d + '.mode', [4, '7', -1]], [d + '.enabled', [0, '1']], [d + '.match_mode', ['unknown']],
    [d + '.ipv6_mode', ['off']], [d + '.outbound_policy', ['unknown']], [d + '.port_slot', [3340, 3400, '3341', 3341.5]],
    [d + '.global_ack', ['false']], [d + '.global_ack_digest', [123]], [d + '.icon', [false]],
    [d + '.name', [[]]], [d + '.mac_hint', [1]], [d + '.outbound_order', [null]],
    [d + '.mac', ['00:00:00:00:00:00', 'ff:ff:ff:ff:ff:ff', '01:02:03:04:05:06', 'aa:bb:cc']],
    [d + '.ip', ['192.0.2.1/32', '192.0.2.256', '0192.0.2.1']],
    [d + '.id', ['remaining', 'default_kernel', 'bad id', 'bad/tag', '节点', 'a'.repeat(65)]],
    [g + '.ports', ['missing']], [g + '.ingress_mode', ['unknown']],
    [g + '.udp', ['1']], [g + '.quic_block', [0]], [g + '.legacy_udp_port_coupling', ['false']],
    [g + '.custom_ports', ['', '0', '65536', '443,', '998-900', '1-2,3-4,5-6,7-8,9-10,11-12,13-14,15-16']],
    [r + '.id', ['device.0', '__default__', 'dev_1']], [r + '.enabled', [1]], [r + '.match_type', ['future']],
    [r + '.port', ['0', '65536', '4-3', ' ', false]], [r + '.network', ['all', 'icmp']],
    [r + '.custom_domains', ['invalid']], [r + '.custom_ips', [['::/0'], ['192.0.2.3/0'], ['2001:db8:::1'], ['192.0.2.1/33']]],
    [r + '.protocol', ['tcp']], [r + '.preset_id', [false]], [r + '.name', [3]],
    [t + '.kind', ['future']], [t + '.node_id', [0, 1, '', '0', '01', '-1']],
    [t + '.identity', [42]], [t + '.label_snapshot', [false]], [d + '.rules', [{}]],
  ]) {
    for (const [index, value] of values.entries()) {
      const expr = Array.isArray(value) && path.endsWith('.custom_ips') ? path + '[0]' : path;
      yield invalid('invalid-' + path + '-' + index, expr, { [path]: value });
    }
  }
  for (const path of ['kernel_cards', 'xray_cards', 'unexpected', 'default_gate.extra', 'remaining_xray.extra',
                      d + '.type', d + '.engine', d + '.ports', g + '.extra', r + '.extra', t + '.extra']) {
    yield invalid('unknown-' + path, path, { [path]: [] });
  }
  yield invalid('unknown-migration-key', 'migration_meta.extra', { migration_meta: { extra: 1 } });
  yield invalid('mac-hint-not-source', d + '.mac', { [d + '.mac']: undefined, [d + '.mac_hint']: '02:00:00:00:00:CC' });
  yield invalid('ipv6-mac-without-ip', d + '.ipv6_mode', { [d + '.match_mode']: 'ip' });
  yield invalid('ipv6-skip-mac', d + '.ipv6_mode', { [d + '.match_mode']: 'mac', [d + '.ipv6_mode']: 'skip' });
  yield invalid('bad-custom-domain', r + '.custom_domains[0]', { [r + '.custom_domains']: ['bad..example'] });
  yield invalid('empty-custom', r, { [r + '.custom_domains']: [], [r + '.custom_ips']: [] });
  yield invalid('missing-preset', r + '.preset_id', { [r + '.match_type']: 'preset' });
  yield invalid('bad-protocol', r + '.protocol[0]', { [r + '.match_type']: 'protocol', [r + '.protocol']: ['smtp'] });
  yield invalid('empty-node', t, { [t]: { kind: 'node' } });
  yield invalid('invalid-main-field', t + '.node_id', { [t]: { kind: 'main', node_id: '1' } });
  yield invalid('bad-order-key', d + '.outbound_order[0]', { [d + '.outbound_order']: ['node:0'] });
  yield invalid('duplicate-order-key', d + '.outbound_order[1]', { [d + '.outbound_order']: ['main', 'main'] });
  yield invalid('dormant-mode', r + '.port', { [d + '.mode']: 0, [r + '.port']: '65536' });
  yield invalid('disabled-device', r + '.network', { [d + '.enabled']: false, [r + '.network']: 'foo' });
  yield invalid('paused-rule', t + '.kind', { [r + '.enabled']: false, [t + '.kind']: 'future' });
  yield invalid('invalid-remaining-rule', 'remaining_xray.rules[0].port', {
    'remaining_xray.rules': [{ ...control.devices[0].rules[0], id: 'shared-1', port: '0' }],
  });
  yield valid('legacy-skip-preserved', { [d + '.ipv6_mode']: 'skip', [d + '.mac_hint']: '02:00:00:00:00:BE' });
  yield valid('ipv6-and-domain-tags', {
    [r + '.custom_domains']: ['full:domain.example', 'keyword:stream', 'geosite:region@cn', 'regexp:(foo;bar|baz){1,3}\\.example$'],
    [r + '.custom_ips']: ['geoip:private', '0.0.0.0/1', '::/1', '2001:db8::10/128'],
  });
  yield valid('unlimited-rule-port-slots', { [r + '.port']: '1-2,3-4,5-6,7-8,9-10,11-12,13-14,15-16' });
  yield invalid('paused-empty-mac-with-hint', d + '.mac', {
    [d + '.enabled']: false, [d + '.mac']: '', [d + '.mac_hint']: '02:00:00:00:00:CC',
  });
  yield invalid('hint-does-not-bind-mac-only', d + '.mac', {
    [d + '.match_mode']: 'mac', [d + '.mac']: '', [d + '.mac_hint']: '02:00:00:00:00:CC',
  });
  yield invalid('inactive-custom-ports-required', g + '.custom_ports', {
    [d + '.mode']: 0, [g + '.custom_ports']: '',
  });
  yield invalid('default-bypass-still-validated', 'default_gate.custom_ports', {
    default_acl_mode: 0, 'default_gate.ports': 'custom',
  });
  yield invalid('shared-rule-bad-domain', 'remaining_xray.rules[0].custom_domains[1]', {
    'remaining_xray.rules': [{ ...control.devices[0].rules[0], id: 'shared_2', custom_domains: ['ok.example', 'regexp:[unclosed'] }],
  });
  yield invalid('domain-embedded-newline', r + '.custom_domains[0]', { [r + '.custom_domains']: ['one.example\ntwo.example'] });
  yield invalid('device-name-nul', d + '.name', { [d + '.name']: 'one\0two' });
  yield invalid('device-id-remaining', d + '.id', { [d + '.id']: 'remaining_xray' });
  yield invalid('node-id-not-digits', t + '.node_id', { [t + '.node_id']: '1_0' });
  yield invalid('v4-octet-not-digits', d + '.ip', { [d + '.ip']: '1_2.0.2.1' });
  yield invalid('v6-invalid-zone', r + '.custom_ips[0]', { [r + '.custom_ips']: ['fe80::1%eth0'] });
  yield invalid('cidr-interior-space', r + '.custom_ips[0]', { [r + '.custom_ips']: ['192.0.2.1 /24'] });
  yield invalid('v6-cidr-interior-space', r + '.custom_ips[0]', { [r + '.custom_ips']: ['2001:db8::1 /128'] });
  yield valid('unicode-label-and-spaces', { [d + '.name']: '📺 客厅', [d + '.mac']: ' 02:00:00:00:00:ab ', [d + '.ip']: '\u3000192.0.2.19\u3000' });
  yield invalid('regexp-open-class', r + '.custom_domains[0]', { [r + '.custom_domains']: ['regexp:[abc'] });
  yield invalid('regexp-reversed-range', r + '.custom_domains[0]', { [r + '.custom_domains']: ['regexp:a{4,2}'] });
  yield invalid('regexp-dangling-escape', r + '.custom_domains[0]', { [r + '.custom_domains']: ['regexp:abc\\'] });
  yield invalid('protocol-empty', r + '.protocol', { [r + '.match_type']: 'protocol', [r + '.protocol']: [] });
  yield invalid('migration-digest-empty', 'migration_meta.legacy_source_digest', { migration_meta: { legacy_source_digest: '  ' } });
  yield invalid('duplicate-cross-tree-rule', 'remaining_xray.rules[0].id', { 'remaining_xray.rules': control.devices[0].rules });
  const duplicate = { ...control.devices[0], id: 'dev_2', rules: [], port_slot: 3341 };
  yield invalid('duplicate-slot', 'devices[1].port_slot', { [d + '.port_slot']: 3341, 'devices[1]': duplicate });
  yield invalid('duplicate-device', 'devices[1].id', { 'devices[1]': { ...duplicate, id: 'dev_1' } });
}

export function makeCases() {
  const cases = [...baselineCases(), ...boundaryCases()];
  assert.equal(cases.filter(c => /^[VDPL]\d\d$/.test(c.id)).length, 85);
  assert.equal(cases.length, new Set(cases.map(c => c.id)).size);
  return cases;
}
