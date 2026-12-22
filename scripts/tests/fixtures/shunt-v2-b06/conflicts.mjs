#!/usr/bin/env node
// Offline B06. Compare the plan against explicit overlap witnesses and the
// live JS analyzer. B01 inputs stay frozen; never call the router or DBus.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { isAbsolute } from 'node:path';
import { pathToFileURL } from 'node:url';
import { analyzeCardConflicts, createDevice, validateProfileStructure } from '../../../../webs/src/shunt/schema.js';

const read = key => JSON.parse(readFileSync(new URL('../shunt-v2/' + key + '.json', import.meta.url), 'utf8'));
const nodes = read('catalog/nodes'), presets = read('catalog/presets');
const { dual, pending, noMac6 } = read('catalog/capabilities');
const { mixed } = read('catalog/profiles');
const frozen = read('profiles-v2/cases');
const A = '02:00:00:00:00:AB', B = '02:00:00:00:00:CD';
const ip = (id, address, extra = {}) => createDevice({ id, match_mode: 'ip', ip: address, ...extra });
const mac = (id, address, extra = {}) => createDevice({ id, match_mode: 'mac', mac: address, ...extra });
const joint = (id, address, binding = A, extra = {}) =>
  createDevice({ id, match_mode: 'ip_mac', ip: address, mac: binding, ...extra });
const hit = (deviceId, ipv4, ipv6 = 'none') => ({ deviceId, ipv4, ipv6 });
const conflict = (deviceId, kind, ipv4, ipv6, blockers, canSafePauseUpstream = false) =>
  ({ deviceId, kind, ipv4, ipv6, blockers, canSafePauseUpstream });

// Independent finite model: enumerate every address in a /27 and all MAC
// choices, including one never used by a joint rule. No interval or prefix
// union code from either implementation participates in this expectation.
const seed = 0x03612006;
function enumerate(rows) {
  const result = [], past4 = new Set(), past6 = new Set(), prior = [];
  function coverage(upper, lower) {
    if (!lower.size) return 'inactive';
    let matches = 0;
    for (const token of lower) if (upper.has(token)) matches++;
    return matches === lower.size ? 'full' : matches ? 'partial' : 'none';
  }
  for (const row of rows) {
    if (!row.card.enabled) continue;
    const v4 = coverage(past4, row.v4), v6 = coverage(past6, row.v6);
    const blockers = [];
    for (const above of prior) {
      const a = coverage(above.v4, row.v4);
      const b = row.v6.size ? coverage(above.v6, row.v6) : 'none';
      if (a !== 'none' || b !== 'none') blockers.push(hit(above.card.id, a, b));
    }
    if (blockers.length) {
      const full = v4 === 'full' && (v6 === 'full' || v6 === 'inactive');
      const kind = full ? 'full_shadow' : v4 === 'full' ? 'v4_only_shadow' :
        v6 === 'full' ? 'v6_only_shadow' : 'partial_overlap';
      const safe = full && blockers.length === 1 && prior.find(p => p.card.id === blockers[0].deviceId).single;
      result.push(conflict(row.card.id, kind, v4, v6, blockers, safe));
    }
    prior.push(row);
    for (const token of row.v4) past4.add(token);
    for (const token of row.v6) past6.add(token);
  }
  return result;
}

function seeded(add) {
  let state = seed;
  function draw(limit) {
    state = (Math.imul(state, 1664525) + 1013904223) >>> 0;
    return Math.floor(state * limit / 0x100000000);
  }
  const bindings = [A, B, '02:00:00:00:00:EF'];
  for (let group = 0; group < 6; group++) {
    const rows = Array.from({ length: 12 }, (_, i) => {
      const id = 'device_' + i;
      const binding = draw(2) ? bindings[draw(bindings.length)] : null;
      const host = draw(32), power = binding ? 0 : draw(6), width = 2 ** power;
      const address = '198.51.100.' + host;
      const flags = { mode: draw(2) ? 0 : 2, enabled: draw(6) !== 0 };
      const v6 = new Set();
      if (binding && draw(2)) v6.add(binding);
      const card = binding ?
        joint(id, address, binding, { ...flags, ipv6_mode: v6.size ? 'mac' : 'skip' }) :
        ip(id, address + '/' + (32 - power), flags);
      const v4 = new Set();
      for (let h = 0; h < 32; h++) {
        if (Math.floor(h / width) !== Math.floor(host / width)) continue;
        for (const mac of binding ? [binding] : [...bindings, 'other']) v4.add(h + '@' + mac);
      }
      return { card, v4, v6, single: width === 1 };
    });
    add('seeded-' + group, rows.map(r => r.card), enumerate(rows));
    rows.reverse();
    add('seeded-' + group + '-reverse', rows.map(r => r.card), enumerate(rows));
  }
}

export function makeCases() {
  const tests = [];
  function add(id, devices, expected, options = {}) {
    const input = { profiles: { ...mixed, devices }, nodes, mainId: '1', mainMode: 7, presets,
      proxyIpv6: true, capabilities: dual, rulesetRev: 'b06-offline', ...options };
    assert.equal(validateProfileStructure(input.profiles).ok, true, id + ' fixture shape');
    tests.push({ id, input, expected });
  }
  const original = [conflict('lan', 'partial_overlap', 'partial', 'inactive', [hit('tv','partial')])];
  const reversed = [conflict('tv', 'v4_only_shadow', 'full', 'none', [hit('lan','full')])];
  const v4Only = [conflict('tv', 'full_shadow', 'full', 'inactive', [hit('lan','full')])];
  for (const id of ['V01','V02','V03']) {
    const { input } = frozen.find(row => row.id === id);
    assert.equal(input.profile, 'mixed');
    const cards = input.order ? input.order.map(key => mixed.devices.find(c => c.id === key)) : mixed.devices;
    add(id, cards, id === 'V01' ? original : reversed);
  }
  const swapped = tests[1].input.profiles.devices;
  // Mode-7 device cards are active in Mode 2 as well, so conflict detection matches Mode 7.
  add('main-2', swapped, reversed, { mainMode: 2 });
  add('main-7-restored', swapped, reversed);
  add('ipv6-disabled', swapped, v4Only, { proxyIpv6: false });
  add('ipv6-pending', swapped, v4Only, { capabilities: pending });
  add('ipv6-no-mac', swapped, v4Only, { capabilities: noMac6 });
  add('ipv4-no-mac', swapped, [], { capabilities: { ...dual, xtMacV4: false } });

  const high = ip('high', '255.255.255.255/25', { mode: 0 });
  const low = ip('low', '255.255.255.0/25');
  const end = ip('end', '255.255.255.0/24');
  const halves = [hit('high','partial'), hit('low','partial')];
  add('unsigned-union', [high, low, end], [conflict('end', 'full_shadow', 'full', 'inactive', halves)]);
  add('union-gap', [high, ip('low','255.255.255.0/26'), end],
    [conflict('end','partial_overlap','partial','inactive', halves)]);
  add('joint-cannot-fill-gap', [joint('a','192.0.2.0'), joint('b','192.0.2.1', B), ip('subnet','192.0.2.0/31')],
    [conflict('subnet','partial_overlap','partial','inactive',[hit('a','partial'), hit('b','partial')])]);
  const quarter = ip('quarter','255.255.255.0/26');
  const next = ip('next','255.255.255.64/26');
  add('three-prefix-union', [next, high, quarter, end], [conflict('end','full_shadow','full','inactive',
    [hit('next','partial'), hit('high','partial'), hit('quarter','partial')])]);
  add('paused-prefix', [next, high, { ...quarter, enabled: false }, end],
    [conflict('end','partial_overlap','partial','inactive',[hit('next','partial'), hit('high','partial')])]);
  add('duplicate-prefix-gap', [low, { ...low, id: 'again' }, end], [
    conflict('again','full_shadow','full','inactive',[hit('low','full')]),
    conflict('end','partial_overlap','partial','inactive',[hit('low','partial'),hit('again','partial')]),
  ]);
  add('single-ip', [ip('single','0.0.0.0/32'), ip('client','0.0.0.0')],
    [conflict('client','full_shadow','full','inactive',[hit('single','full')],true)]);

  const first = joint('first','192.0.2.9');
  const second = { ...joint('second','192.0.2.10'), mac: A.toLowerCase() };
  const client = ip('client','192.0.2.10');
  add('same-mac', [first, second],
    [conflict('second','v6_only_shadow','none','full',[hit('first','none','full')])]);
  add('legacy-skip', [{ ...first, ipv6_mode: 'skip' }, second], []);
  add('same-ip-other-mac', [first, joint('distinct', first.ip, B)], []);
  add('families-combine', [client, first, second],
    [conflict('second','full_shadow','full','full',[hit('client','full'), hit('first','none','full')])]);
  add('v6-only-projection', [client, first, second],
    [conflict('second','full_shadow','inactive','full',[hit('first','none','full')],true)],
    { capabilities: { ...dual, xtMacV4: false } });
  add('neither-mac-family', [client, first, second], [],
    { capabilities: { ...noMac6, xtMacV4: false } });
  add('hint-and-stale-fields', [{ ...client, mac_hint: A, mac: A }, mac('m', A)], []);
  add('joint-before-mac', [first, mac('m', A)],
    [conflict('m','v6_only_shadow','partial','full',[hit('first','partial','full')])]);
  add('mac-before-joint', [mac('m', A), first],
    [conflict('first','full_shadow','full','full',[hit('m','full','full')],true)]);
  const lease = mac('lease', A, { name: 'kitchen' });
  const host = { ...client, name: 'kitchen', mac_hint: B };
  add('neighbor-ip-first', [host, lease],
    [conflict('lease','neighbor_dependent','neighbor','none',[hit('client','neighbor')])]);
  add('neighbor-mac-first', [lease, host],
    [conflict('client','neighbor_dependent','neighbor','inactive',[hit('lease','neighbor')])]);
  seeded(add);
  return tests;
}

function summary(row) {
  const { deviceId, kind, blockers, canSafePauseUpstream } = row;
  return { deviceId, kind, blockers, canSafePauseUpstream };
}

export function checkJS(tests) {
  let compared = 0;
  for (const { id, input, expected } of tests) {
    const { capabilities: caps, mainMode, profiles } = input;
    // The current UI analyzer has only proxyIpv6, no per-family xtMacV4
    // argument. Those three cases use independent explicit expectations.
    if (!caps.xtMacV4) continue;
    const proxyIpv6 = input.proxyIpv6 && caps.ipv6Ready && !caps.ipv6Deferred && caps.ipsetV6 && caps.xtMacV6;
    const conflicts = analyzeCardConflicts(profiles, { proxyIpv6, mainMode });
    const found = [...conflicts.values()].map(c => ({
      deviceId: c.cardId, kind: c.level, blockers: c.upstreams.map(b => hit(b.id, b.v4, b.v6)),
      canSafePauseUpstream: c.canSafePauseUpstream,
    }));
    assert.deepEqual(found, expected.map(summary), id + ' JS');
    compared++;
  }
  return compared;
}

function run(binary) {
  const tests = makeCases(), jsCompared = checkJS(tests);
  const scratch = mkdtempSync('/tmp/fancyss-b06-conflicts-');
  const cases = [], generated = [];
  try {
    for (const { id, input, expected } of tests) {
      const child = spawnSync(binary, ['shunt-plan', '--stdin'], {
        cwd: scratch, input: JSON.stringify(input), encoding: 'utf8', timeout: 15000,
        maxBuffer: 8 * 1024 * 1024, env: { HOME: scratch, TMPDIR: scratch, LC_ALL: 'C', TZ: 'UTC' },
      });
      assert.ifError(child.error);
      assert.equal(child.signal, null, id);
      const report = JSON.parse(child.stdout);
      assert.equal(typeof report.ok, 'boolean', id);
      assert.equal(child.status, report.ok ? 0 : 1, id);
      if (input.capabilities.xtMacV4 && input.capabilities.xtMacV6) assert.equal(report.ok, true, id);
      assert.deepEqual(report.conflicts, expected, id + ' ordered conflicts');
      for (const c of expected) {
        assert.ok(report.warnings.some(w => w.code === c.kind && w.deviceId === c.deviceId),
          id + ' missing warning for ' + c.deviceId);
      }
      if (id.startsWith('seeded-')) generated.push({ id, conflicts: report.conflicts.length });
      else cases.push({ id, conflicts: report.conflicts });
    }
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
  console.log(JSON.stringify({ ok: true, total: tests.length, jsCompared, seed, generated, cases }));
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [binary, ...rest] = process.argv.slice(2);
  if (!binary || !isAbsolute(binary) || rest.length) {
    console.error('usage: node conflicts.mjs /absolute/path/to/node-tool');
    process.exit(2);
  }
  run(binary);
}
