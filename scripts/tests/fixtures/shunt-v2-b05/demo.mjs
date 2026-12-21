#!/usr/bin/env node
// Standalone B05 differential test. Never invoke install, DBus or a running plugin.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { accessSync, constants, existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { isAbsolute, join } from 'node:path';
import { normalizeProfiles, traceTraffic, validateProfileStructure } from '../../../../webs/src/shunt/schema.js';
import { readLoadedProfiles } from '../../../../webs/src/shunt/transaction.js';

const [binary, ...extra] = process.argv.slice(2);
if (!binary || !isAbsolute(binary) || extra.length) {
  console.error('usage: node demo.mjs /absolute/path/to/node-tool');
  process.exit(2);
}
accessSync(binary, constants.X_OK);
const read = path => JSON.parse(readFileSync(path, 'utf8'));
const cases = read(new URL('../shunt-v2/demo-v1/cases.json', import.meta.url));
const fixture = key => read(new URL('../shunt-v2/catalog/' + key + '.json', import.meta.url));
const catalog = fixture('profiles');
const nodes = fixture('nodes'), presets = fixture('presets'), capabilities = fixture('capabilities');
assert.deepEqual(cases.map(c => c.id), ['D01','D02','D03','D04','D05','D06','D07','D08']);
const results = [];
const scratch = mkdtempSync('/tmp/fancyss-b05-demo-');
let calls = 0;

function raw(input) {
  const p = structuredClone(catalog[input.profile]);
  assert.ok(p, input.profile);
  for (const [key, value] of Object.entries(input.set || {})) {
    const path = key.split('.');
    const last = path.pop(), obj = path.reduce((v, k) => v[k], p);
    assert.ok(Object.hasOwn(obj, last), key);
    obj[last] = structuredClone(value);
  }
  return p;
}

function pending(profiles, appliedProfiles) {
  return { profiles, appliedProfiles, savedRev: profiles.rev, appliedRev: appliedProfiles.rev,
    runtimeState: 'draft_pending' };
}

function run(input, viaFile = false) {
  const output = join(scratch, 'candidate-' + ++calls);
  const source = JSON.stringify(input);
  const file = join(scratch, 'input.json');
  if (viaFile) writeFileSync(file, source, { mode: 0o600 });
  const cmd = ['shunt-profile-migrate', ...(viaFile ? ['--file', file] : ['--stdin']), '--output-dir', output];
  const child = spawnSync(binary, cmd, {
    cwd: scratch, input: viaFile ? '' : source, encoding: 'utf8', timeout: 15000, maxBuffer: 8 * 1024 * 1024,
    env: { HOME: scratch, TMPDIR: scratch, LC_ALL: 'C', TZ: 'UTC' },
  });
  assert.ifError(child.error);
  assert.equal(child.signal, null);
  if (viaFile) assert.equal(readFileSync(file, 'utf8'), source, 'input file modified');
  const report = JSON.parse(child.stdout);
  assert.equal(typeof report.ok, 'boolean');
  assert.equal(child.status, report.ok ? 0 : 1);
  if (!report.ok || report.status === 'existing') {
    assert.equal(existsSync(output), false, 'refusal or existing v2 created a directory');
    return { report };
  }
  assert.ok(['candidate','review'].includes(report.status));
  assert.equal(report.migrationVerified, false);
  assert.equal(report.source, 'demo');
  assert.ok(Array.isArray(report.issues));
  assert.deepEqual(read(join(output, 'report.json')), report);
  assert.equal(readFileSync(join(output, 'source.json'), 'utf8'), source, 'source was rewritten');
  assert.equal(report.sourceDigest, 'sha256:' + createHash('sha256').update(source).digest('hex'));
  const saved = read(join(output, 'profiles.json'));
  const running = input.appliedProfiles ? read(join(output, 'applied_profiles.json')) : saved;
  return { report, saved, running };
}

function check(id, snapshots, want = 'candidate') {
  const input = { source: 'demo', ...snapshots };
  const { profiles, appliedProfiles } = input;
  const savedRev = input.savedRev ?? profiles.rev ?? 1;
  const loaded = readLoadedProfiles({
    ...input, ok: true, status: 'ok', schemaVersion: profiles.version, savedRev,
    appliedRev: input.appliedRev ?? appliedProfiles?.rev ?? savedRev,
    runtimeState: input.runtimeState ?? 'applied',
  });
  assert.equal(Boolean(loaded.error), want === 'reject', id + ' unexpected JS result ' + loaded.message);
  const first = run(input);
  if (want === 'reject') {
    assert.equal(first.report.ok, false, id);
    results.push({ id, status: 'rejected', js: loaded.error });
    return;
  }
  assert.equal(first.report.ok, true, id);
  if (want === 'existing') {
    assert.equal(first.report.status, 'existing', id);
  } else {
    assert.deepEqual(first.saved, profiles.version === 2 ? profiles : loaded.saved, id + ' saved');
    // The UI can display a copy of saved when revisions match. The export
    // preserves each original timestamp, even in that case (§5.3).
    const applied = appliedProfiles || profiles;
    const running = normalizeProfiles({ ...applied, rev: loaded.running.rev });
    assert.deepEqual(first.running, applied.version === 2 ? applied : running, id + ' applied');
    for (const [p, js] of [[first.saved, loaded.saved], [first.running, running]]) {
      assert.equal(validateProfileStructure(p).ok, true, id);
      assert.deepEqual(normalizeProfiles(p), js, id + ' second normalization');
    }
    const again = run(input, true);
    assert.deepEqual(again.saved, first.saved, id + ' unstable saved result');
    assert.deepEqual(again.running, first.running, id + ' unstable applied result');
    assert.equal(again.report.status, first.report.status, id);
    assert.equal(again.report.sourceDigest, first.report.sourceDigest, id);
  }
  results.push({ id, status: first.report.status });
  return first;
}

// Mirror B01 preview.mjs using the actual CLI files, not the normalized JS
// reference. Inbound and slot are projections, not live listener evidence.
function checkTrace(id, profile, input, expected) {
  const caps = capabilities[input.capabilities || 'dual'];
  assert.ok(caps);
  const hit = traceTraffic(profile, input.query, {
    mainMode: input.mainMode ?? 7, proxyIpv6: true, capabilities: caps,
    nodes, presets, currentNode: nodes[0],
  });
  const card = profile.devices.find(d => d.id === hit.cardId);
  const main = hit.steps.some(s => s.label.includes('direct-main-in'));
  const actual = {
    device: hit.steps.find(s => s.cardType === 'device')?.cardId ?? null,
    filter: hit.steps.find(s => !/^(命中设备卡|跳过设备匹配)/.test(s.label))?.label ?? null,
    inbound: main ? 'direct-main-in' : !hit.ruleId ? null : card ? 'in_' + card.id : 'tproxy-in',
    slot: card && hit.ruleId ? card.port_slot : null, rule: hit.ruleId,
    outbound: hit.outboundLabel, certainty: hit.certainty, evidence: hit.notes.at(-1) ?? null,
  };
  const frozen = Object.fromEntries(Object.keys(actual).map(k => [k, expected[k]]));
  // B08 split the kernel and Xray diagnostics. Only the last displayed
  // explanation changes for these three B01 controls. Keep the archived
  // inputs and all route, ownership and certainty assertions intact.
  const listNotes = {
    D01: 'Xray 用户黑名单证据不完整，以下按未命中推演。若命中则走主节点。',
    D03: 'Xray 用户黑名单证据不完整，以下按未命中推演。若命中则走主节点。',
    D06: 'Xray 用户白名单证据不完整，若命中则直连。',
  };
  if (listNotes[id]) {
    assert.ok(hit.notes.some(note => note.includes('内核地址集合')), id + ' kernel evidence');
    assert.equal(actual.certainty, 'conditional');
  }
  assert.deepEqual(actual, { ...frozen, evidence: listNotes[id] ?? frozen.evidence }, id + ' B01 traffic trace');
  return actual;
}

// Individually remove fields, substitute null and a wrong type, and add
// unknown keys at every object level. Keep the report small, but identify
// the failing path immediately if the two implementations diverge.
function checkFieldMutations(source) {
  const counts = { accepted: 0, rejected: 0 };
  function change(path, key, value) {
    const profiles = structuredClone(source);
    const parent = path.reduce((obj, k) => obj[k], profiles);
    if (value === undefined) delete parent[key];
    else parent[key] = value;
    const label = [...path, key].join('.') + ' = ' + JSON.stringify(value);
    const valid = validateProfileStructure(profiles).ok;
    const observed = run({ source: 'demo', profiles });
    assert.equal(observed.report.ok, valid, label);
    if (valid) {
      assert.deepEqual(observed.saved, normalizeProfiles(profiles), label);
      counts.accepted++;
    } else counts.rejected++;
  }
  function visit(obj, path = []) {
    if (!obj || typeof obj !== 'object') return;
    if (!Array.isArray(obj)) change(path, 'unknown_field', true);
    for (const [key, v] of Object.entries(obj)) {
      if (!Array.isArray(obj)) change(path, key, undefined);
      change(path, key, null);
      const wrong = typeof v === 'boolean' ? Number(v) : typeof v === 'string' ? true :
        Array.isArray(v) ? {} : typeof v === 'object' ? [] : String(v);
      change(path, key, wrong);
      visit(v, [...path, key]);
    }
  }
  visit(source);
  assert.deepEqual(counts, { accepted: 45, rejected: 326 });
  return counts;
}

try {
  const traces = {};
  for (const { id, input, expected } of cases) {
    const saved = raw(input);
    const files = check(id, input.applied ? pending(saved, raw(input.applied)) : { profiles: saved },
      id === 'D08' ? 'reject' : 'candidate');
    if (id === 'D08') continue;
    assert.equal(files.saved.rev, expected.savedRev);
    assert.equal(files.running.rev, expected.appliedRev);
    traces[id] = checkTrace(id, files.saved, input, expected);
    if (id === 'D05') {
      // Its applied snapshot and query are exactly the frozen D04 case.
      const active = cases.find(row => row.id === 'D04');
      assert.deepEqual(raw(input.applied), raw(active.input));
      assert.deepEqual(input.query, active.input.query);
      traces.D05_applied = checkTrace('D05 applied', files.running, input, active.expected);
      assert.notEqual(traces.D05.outbound, traces.D05_applied.outbound);
    }
  }

  const before = raw({ profile: 'legacy' });
  const draft = raw(cases.find(c => c.id === 'D05').input);
  const v2 = normalizeProfiles(draft);
  check('mixed-v2-v1', pending(v2, before));
  const sparseV2 = structuredClone(v2);
  delete sparseV2.devices[0].name;
  delete sparseV2.devices[1].mac_hint;
  check('preserve-sparse-v2', pending(sparseV2, before));
  check('equal-revision-timestamps', {
    ...pending(before, { ...before, updated_at: before.updated_at - 60 }), runtimeState: 'applied',
  });
  check('existing-v2', { profiles: v2 }, 'existing');
  check('equal-revision-conflict', pending({ ...draft, rev: before.rev }, before), 'reject');
  check('reversed-revisions', pending(before, draft), 'reject');
  check('bad-applied', pending(draft, { ...before, kernel_cards: null }), 'reject');
  check('future-applied', pending(draft, { ...before, version: 3 }), 'reject');
  check('missing-applied', { profiles: draft, savedRev: 5, appliedRev: 4, runtimeState: 'draft_pending' }, 'reject');
  check('empty-kernel', { profiles: { ...before, kernel_cards: [], default_acl_mode: '0' } });

  const minimal = structuredClone(before);
  delete minimal.rev;
  delete minimal.updated_at;
  minimal.ingress_mode = 'global'; // Explicit nested choices take precedence.
  minimal.default_acl_mode = '0';
  const [tv] = minimal.xray_cards;
  delete tv.port_slot;
  for (const gate of [minimal.default_gate, tv.gate, minimal.kernel_cards[1]]) {
    delete gate.custom_ports;
    delete gate.legacy_udp_port_coupling;
  }
  for (const tree of [tv, minimal.remaining_xray]) {
    delete tree.global_ack;
    delete tree.global_ack_digest;
    delete tree.outbound_order;
    for (const rule of tree.rules) {
      for (const key of ['port','name','custom_ips','custom_domains','protocol']) delete rule[key];
    }
  }
  tv.rules[0].target = { kind: 'node', node_id: '', identity: 'media-b' };
  minimal.kernel_cards[0].mac = '02:00:00:00:03:ab';
  minimal.kernel_cards[0].mac_hint = '02:00:00:00:03:cd';
  check('v1-optional-fields', { profiles: minimal });
  check('external-revision', { profiles: minimal, savedRev: 8, appliedRev: 8, runtimeState: 'applied' });
  check('zero-revision', { profiles: { ...minimal, rev: 0, updated_at: 0 } });
  for (const [id, mutate] of [
    ['mixed-arrays', p => { p.devices = []; }],
    ['missing-id', p => { delete p.kernel_cards[0].id; }],
    ['duplicate-id', p => { p.xray_cards[0].id = 'old'; }],
    ['unknown-field', p => { p.default_gate.flag = false; }],
    ['invalid-slot', p => { p.xray_cards[0].port_slot = 3333; }],
    ['invalid-policy-on-direct', p => { p.kernel_cards[1].outbound_policy = 'invalid'; }],
    ['hint-only', p => { const k = p.kernel_cards[0]; k.mac_hint = k.mac; delete k.mac; }],
    ['disabled-bad-target', p => { p.xray_cards[0].rules[1].target = { kind: 'node', node_id: '' }; }],
    ['hidden-rule', p => { p.kernel_cards[1].rules = []; }],
    ['non-boolean', p => { p.xray_cards[0].rules[1].enabled = '0'; }],
  ]) {
    const profiles = structuredClone(before);
    mutate(profiles);
    check(id, { profiles }, 'reject');
  }
  // Only v1 accepts this retired top-level hint. An explicit nested gate
  // always wins, including when its mode differs from the legacy alias.
  const hints = { accepted: 0, rejected: 0 };
  const baseline = normalizeProfiles(before);
  for (const ingress_mode of ['chnroute', 'on_demand', 'ondemand', 'gfwlist', 'all', 'global', '1', '2', '5', 1, 2, 5]) {
    const profiles = { ...before, ingress_mode };
    const converted = run({ source: 'demo', profiles });
    assert.deepEqual(normalizeProfiles(profiles), baseline);
    assert.deepEqual(converted.saved, baseline);
    hints.accepted++;
  }
  for (const ingress_mode of [null, {}, [], ['all'], true, 6, '6', 'unknown', 'ALL', '']) {
    const profiles = { ...before, ingress_mode };
    assert.equal(validateProfileStructure(profiles).issues[0].path, 'ingress_mode');
    assert.equal(run({ source: 'demo', profiles }).report.ok, false);
    hints.rejected++;
  }
  const mutations = checkFieldMutations(before);
  const total = results.length + mutations.accepted + mutations.rejected + hints.accepted + hints.rejected;
  console.log(JSON.stringify({ ok: true, total, calls, mutations, hints, traces, cases: results }));
} finally {
  rmSync(scratch, { recursive: true, force: true });
}
