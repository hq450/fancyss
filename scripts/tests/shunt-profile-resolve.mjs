#!/usr/bin/env node
// B03. No compilation, DBus reads or writes, firmware scripts, or network.
// The fixture module declares complete independent expected output objects.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { accessSync, constants, mkdtempSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { isDeepStrictEqual as equal } from 'node:util';
import { makeResolveCases } from './fixtures/shunt-v2-b03/cases.mjs';
import { canonicalJson, rulesetRevision, sha256 } from './fixtures/shunt-v2-b03/ruleset.mjs';
import { makeCases as makeB02 } from './fixtures/shunt-v2-b02/cases.mjs';
import {
  normalizeProfiles, queryEntityReferences, resolveNodeTarget, resolveProfileReferences, validateProfileStructure,
} from '../../webs/src/shunt/schema.js';

const [arg, flag, ...rest] = process.argv.slice(2);
if (!arg || arg.startsWith('--') || (flag && flag !== '--json') || rest.length) {
  console.error('usage: node scripts/tests/shunt-profile-resolve.mjs /path/to/node-tool [--json]');
  process.exit(2);
}
const binary = resolve(arg);
accessSync(binary, constants.X_OK);
const { files, realIds, baseline, cases } = makeResolveCases();
const inputs = new Map(cases.map(c => [c.id, c.input]));
const work = mkdtempSync(join(tmpdir(), 'fancyss-b03-'));
const file = join(work, 'read only input.json');
const results = [];
const checks = [];
let invocations = 0;
function execute(args, input = '') {
  invocations++;
  const child = spawnSync(binary, ['shunt-profile-resolve', ...args], {
    cwd: work, input, timeout: 15000, maxBuffer: 32 * 1024 * 1024,
    env: { HOME: work, TMPDIR: work, LC_ALL: 'C', TZ: 'UTC' },
  });
  assert.ifError(child.error);
  assert.equal(child.signal, null, 'validator terminated by ' + child.signal);
  const output = new TextDecoder('utf-8', { fatal: true }).decode(child.stdout);
  const result = JSON.parse(output);
  assert.equal(typeof result?.ok, 'boolean', 'missing ok');
  assert.equal(child.status, result.ok ? 0 : 1, 'exit code differs from ok');
  return result;
}

// Keep failures stable and actionable without including paths, process IDs,
// source records, or large arrays of unrelated matching results.
function difference(left, right, path = '$') {
  if (equal(left, right)) return null;
  if (left && right && typeof left === 'object' && typeof right === 'object' && Array.isArray(left) === Array.isArray(right)) {
    const keys = new Set([...Object.keys(left), ...Object.keys(right)]);
    for (const key of keys) {
      const result = difference(left[key], right[key], path + (Array.isArray(left) ? '[' + key + ']' : '.' + key));
      if (result) return result;
    }
  }
  const show = obj => String(JSON.stringify(obj)).slice(0, 120).replaceAll(work, '<tmp>');
  return path + ' expected ' + show(left) + ', got ' + show(right);
}

function run(row) {
  const { id, group, input, expected } = row;
  const data = JSON.stringify(input);
  const record = { id, group, expectedOk: expected.ok, inputSha256: sha256(canonicalJson(input)),
    expectedSha256: sha256(canonicalJson(expected)), ...(row.note && { note: row.note }) };
  try {
    assert.ok(validateProfileStructure(input.profiles).ok, 'B03 must use valid v2 documents');
    writeFileSync(file, data, { mode: 0o600 });
    const before = statSync(file, { bigint: true });
    const stdin = execute(['--stdin'], data);
    const fromFile = execute(['--file', file]);
    assert.equal(readFileSync(file, 'utf8'), data, 'CLI mutated the input');
    const after = statSync(file, { bigint: true });
    assert.ok(before.ino === after.ino && before.mtimeNs === after.mtimeNs, 'CLI rewrote the file');
    const js = resolveProfileReferences(input);
    assert.equal(JSON.stringify(input), data, 'JS mutated the input');
    const mismatch = {
      jsVsExpected: difference(expected, js),
      zigVsExpected: difference(expected, stdin),
      zigVsJs: difference(js, stdin),
      fileVsStdin: difference(stdin, fromFile),
    };
    const passed = Object.values(mismatch).every(v => !v);
    results.push({ ...record, passed, ...(passed ? { output: stdin } : { mismatch }) });
  } catch (error) {
    results.push({ ...record, passed: false, error: error.message.replaceAll(work, '<tmp>')
      .replaceAll(binary, '<node-tool>').split('\n')[0].slice(0, 240) });
  }
}

// Reverse lookup checks cover the UI's per-entity API separately. The CLI
// emits the complete tree inventory, without synthetic kernel __main__ rows.
function check(id, assertion) {
  try {
    assertion();
    checks.push({ id, passed: true });
  } catch (error) {
    checks.push({ id, passed: false, error: error.message.split('\n')[0].slice(0, 240) });
  }
}
function reverse(id, query, expected) {
  check(['reverse', id, query.kind, query.id].join('/'), () => {
    const { profiles, mainMode, nodes, mainId, sourceNodes } = inputs.get(id);
    const current = nodes.find(n => n.id === mainId);
    const found = queryEntityReferences(profiles, query, nodes, current, mainMode, sourceNodes)
      .map(r => [r.cardId, r.ruleId, r.active, r.bindingType, r.status || ''].join(':'));
    const mismatch = difference(expected, found);
    assert.ok(!mismatch, mismatch);
  });
}

function checkLookups() {
  const mainHits = ['d:live:true:dynamic_main:exact', 'd:__default__:true:dynamic_main:exact',
    'remaining_xray:__default__:false:dynamic_main:exact'];
  const pin = ['d:pin:true:fixed_node:exact', 'd:same:true:fixed_node:exact'];
  reverse('same-main', { kind: 'node', id: '1' }, [pin[0], mainHits[0], pin[1], ...mainHits.slice(1)]);
  reverse('after-failover', { kind: 'node', id: '1' }, pin);
  reverse('after-failover', { kind: 'node', id: '2' }, mainHits);
  reverse('first-use', { kind: 'node', id: '2' }, ['d:first:true:fixed_node:exact', 'd:again:false:fixed_node:exact']);
  reverse('P15', { kind: 'node', id: '3' }, []);
  reverse('P15', { kind: 'node', id: '7' }, ['remaining_xray:probe:true:fixed_node:rebound']);
  reverse('id-only-source-moved', { kind: 'node', id: '7' }, ['d:r:true:fixed_node:rebound']);
  reverse('V23', { kind: 'node', id: '3', identity: 'ambiguous', unresolved: true }, ['tv:tv_media:true:fixed_node:ambiguous']);
  reverse('V37', { kind: 'node', id: '3', identity: 'gone', unresolved: true }, ['tv:tv_media:false:fixed_node:missing']);
  reverse('V12', { kind: 'node', id: '2' }, ['remaining_xray:via:true:fixed_node:exact']);
  reverse('V13', { kind: 'node', id: '2' }, ['remaining_xray:via:false:fixed_node:exact']);
  reverse('default-ondemand', { kind: 'node', id: '2', identity: 'deleted', unresolved: true },
    ['remaining_xray:__default__:false:fixed_node:missing']);
  reverse('preset-removed-paused', { kind: 'preset', id: 'private_mix' }, ['d:r:false:preset:']);
  reverse('user-and-legacy', { kind: 'preset', id: 'private_mix' },
    ['d:u0:true:preset:', 'remaining_xray:same_preset:true:preset:']);
  reverse('ordinary-device', { kind: 'preset', id: 'deleted_preset' }, ['d:bad:false:preset:']);
}

try {
  for (const row of cases) run(row);
  checkLookups();
  check('JS-unknown-target', () => {
    // Unknown kinds are excluded by B02 and must not enter the CLI here.
    assert.equal(resolveNodeTarget({ kind: 'future' }).status, 'unknown');
  });
  check('V38-invalid-hint', () => {
    const raw = makeB02().find(c => c.id === 'V38').raw;
    const validation = validateProfileStructure(raw);
    assert.ok(!validation.ok && validation.issues.some(i => i.path === 'devices[0].mac'));
    assert.throws(() => normalizeProfiles(raw));
    assert.notEqual(inputs.get('V38-explicit-mac').profiles.devices[0].mac, raw.devices[0].mac_hint);
  });
  check('revision-binds-every-asset-and-custom-content', () => {
    const current = rulesetRevision(files);
    for (const key of Object.keys(files)) assert.notEqual(rulesetRevision({ ...files, [key]: 'changed' }), current);
    const a = inputs.get('preset-before-update');
    const b = inputs.get('preset-same-id-updated');
    assert.notEqual(a.rulesetRev, current);
    assert.notEqual(a.rulesetRev, b.rulesetRev);
    assert.equal(b.rulesetRev, rulesetRevision(files, b.customPresets.map(p => Object.fromEntries(Object.entries(p).reverse()))));
  });
  assert.deepEqual(readdirSync(work), ['read only input.json'], 'unexpected additional files');
} finally {
  rmSync(work, { recursive: true, force: true });
}

const counts = (rows, key) => {
  const out = {};
  for (const value of rows) out[value[key]] = (out[value[key]] || 0) + 1;
  return out;
};
const tested = results.filter(r => r.passed);
const failed = [...results, ...checks].filter(r => !r.passed);
const refs = tested.flatMap(r => r.output.references);
const passedChecks = checks.filter(c => c.passed).length;
const report = {
  suite: 'B03', passed: tested.length, failed: failed.length, invocations,
  crossChecks: { cases: results.length, passed: tested.length, failed: results.length - tested.length, groups: counts(results, 'group'),
    admissible: tested.filter(row => row.output.ok).length, blocked: tested.filter(row => !row.output.ok).length },
  extraChecks: { cases: checks.length, passed: passedChecks, failed: checks.length - passedChecks },
  ruleset: { files, rulesetRev: rulesetRevision(files), builtinCount: realIds.length, builtinIds: realIds },
  baseline: { total: baseline.length, represented: baseline.filter(r => inputs.has(r.via)).length,
    pendingB04: baseline.filter(r => r.via === 'pending_B04').length,
    rejectedB02: baseline.filter(r => r.via === 'B02-rejected').length,
    viaSlotControl: baseline.filter(r => r.via.endsWith('-with-slot')).length, rows: baseline },
  inventory: { statuses: counts(refs, 'status'), presetStatuses: counts(tested.flatMap(r => r.output.presets), 'status'),
    active: refs.filter(r => r.active).length, retained: refs.filter(r => !r.active).length },
  checks, results,
};
if (flag === '--json') console.log(JSON.stringify(report, null, 2));
else {
  for (const row of failed) console.error(row.id + ': ' + (row.error || JSON.stringify(row.mismatch)));
  console.log('B03: ' + tested.length + '/' + results.length + ' cross-engine, ' +
    passedChecks + '/' + checks.length + ' extra checks, ' + invocations + ' CLI invocations');
}
if (failed.length) process.exitCode = 1;
