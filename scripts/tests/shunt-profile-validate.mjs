#!/usr/bin/env node
// B02 offline differential contract. Only the read-only profile validator
// is invoked. No DBus, firmware startup, catalog resolution or network.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { accessSync, constants, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { normalizeProfiles, validateProfileStructure } from '../../webs/src/shunt/schema.js';
import { readLoadedProfiles } from '../../webs/src/shunt/transaction.js';
import { makeCases } from './fixtures/shunt-v2-b02/cases.mjs';

const [binary, option, ...rest] = process.argv.slice(2);
if (!binary || binary.startsWith('--') || (option && option !== '--json') || rest.length) {
  console.error('usage: node scripts/tests/shunt-profile-validate.mjs /path/to/node-tool [--json]');
  process.exit(2);
}
const executable = resolve(binary);
accessSync(executable, constants.X_OK);
const fixtures = makeCases();
const scratch = mkdtempSync(join(tmpdir(), 'fancyss-b02-'));
const file = join(scratch, 'input.json');
const results = [];
let invocations = 0;

function invoke(args, input = '') {
  invocations++;
  const child = spawnSync(executable, ['shunt-profile-validate', ...args], {
    cwd: scratch, input, timeout: 15000, maxBuffer: 32 * 1024 * 1024,
    env: { HOME: scratch, TMPDIR: scratch, LC_ALL: 'C', TZ: 'UTC' },
  });
  assert.ifError(child.error);
  assert.equal(child.signal, null, 'validator terminated by ' + child.signal);
  const output = new TextDecoder('utf-8', { fatal: true }).decode(child.stdout);
  let response;
  try {
    response = JSON.parse(output);
  } catch {
    throw new Error('stdout is not one JSON document (exit ' + child.status + ')');
  }
  assert.equal(typeof response?.ok, 'boolean', 'missing ok');
  assert.ok(Array.isArray(response.errors), 'missing errors array');
  assert.equal(child.status === 0, response.ok, 'exit code and ok disagree');
  if (response.ok) {
    assert.equal(response.status, 'ok');
    assert.equal(response.errors.length, 0);
    assert.ok(response.profiles && response.profiles.version === 2, 'missing normalized profiles');
  } else {
    assert.notEqual(response.status, 'ok');
    assert.ok(!Object.hasOwn(response, 'profiles'), 'invalid input returned a usable profile');
  }
  return response;
}

function checkInput(data, status, version) {
  const bytes = Buffer.isBuffer(data) ? data : Buffer.from(data);
  writeFileSync(file, bytes, { mode: 0o600 });
  const fromFile = invoke(['--file', file]);
  assert.ok(readFileSync(file).equals(bytes), 'source was rewritten');
  const fromPipe = invoke(['--stdin'], bytes);
  assert.equal(fromFile.status, status, 'unexpected --file status: ' + fromFile.status);
  assert.equal(fromFile.schemaVersion, version, 'unexpected --file schemaVersion: ' + fromFile.schemaVersion);
  assert.equal(fromPipe.status, status, 'unexpected --stdin status: ' + fromPipe.status);
  assert.equal(fromPipe.schemaVersion, version, 'unexpected --stdin schemaVersion: ' + fromPipe.schemaVersion);
  if (status === 'ok') {
    assert.deepEqual(fromFile.profiles, fromPipe.profiles, 'file and stdin normalization differ');
  } else {
    assert.deepEqual(fromFile.errors.map(({ path, code }) => [path, code]),
      fromPipe.errors.map(({ path, code }) => [path, code]), 'file and stdin diagnostics differ');
  }
  return fromFile;
}

function checkDiagnostic(issues, expected, who, raw) {
  assert.ok(Array.isArray(issues) && issues.length, who + ' omitted structured diagnostics');
  for (const issue of issues) {
    for (const key of ['path', 'code', 'message']) {
      assert.ok(typeof issue[key] === 'string' && issue[key].trim(), who + ' missing diagnostic ' + key);
    }
  }
  const hit = issues.find(issue => issue.path === expected);
  assert.ok(hit, who + ' expected ' + expected + ', got ' + issues.map(i => i.path).join(', '));
  const [, di, ri] = /^devices\[(\d+)\](?:\.rules\[(\d+)\])?/.exec(expected) || [];
  const [, shared] = /^remaining_xray\.rules\[(\d+)\]/.exec(expected) || [];
  // A missing, duplicate or malformed ID may itself be the failed field.
  if (di != null && expected !== 'devices[' + di + '].id') {
    assert.equal(hit.device_id, raw.devices[di].id, who + ' wrong device ID');
  }
  if (ri != null && expected !== 'devices[' + di + '].rules[' + ri + '].id') {
    assert.equal(hit.rule_id, raw.devices[di].rules[ri].id, who + ' wrong rule ID');
  }
  if (shared != null && expected !== 'remaining_xray.rules[' + shared + '].id') {
    assert.equal(hit.rule_id, raw.remaining_xray.rules[shared].id, who + ' wrong shared rule ID');
  }
  return hit;
}

// Structural validation is independent from whether a target can currently
// be resolved. Test file/pipe identity, normalized parity and a second pass.
function checkProfile(row) {
  const { raw, status, path } = row;
  const original = JSON.stringify(raw);
  const js = validateProfileStructure(raw);
  const schemaVersion = Number.isSafeInteger(raw.version) ? raw.version : null;
  const cli = checkInput(original, status, schemaVersion);
  assert.equal(js.ok, status === 'ok', 'JS unexpected validity: ' + js.ok);
  assert.equal(JSON.stringify(raw), original, 'JS changed the input during validation');
  if (js.ok) {
    assert.deepEqual(js.errors, []);
    assert.deepEqual(js.issues, []);
    const normalized = normalizeProfiles(raw);
    assert.deepEqual(normalizeProfiles(normalized), normalized, 'JS normalization not idempotent');
    assert.ok(validateProfileStructure(normalized).ok, 'JS produced a malformed profile');
    assert.deepEqual(cli.profiles, normalized, 'CLI normalization differs from JS');
    const repeated = invoke([], JSON.stringify(cli.profiles));
    assert.deepEqual(repeated, cli, 'default stdin or CLI normalization not idempotent');
    if (row.id === 'ip-hint-only') assert.ok(!normalized.devices[0].mac, 'mac_hint became a binding');
    if (row.id === 'lowercase-mac') assert.equal(normalized.devices[0].mac, '02:00:00:00:00:AB');
    if (row.id === 'V33') assert.deepEqual(normalized.devices[0].rules[0].custom_domains, raw.devices[0].rules[0].custom_domains);
    return { status };
  }
  assert.ok(js.errors.length && js.errors.every(s => typeof s === 'string' && s.trim()));
  if (row.id === 'V38' || row.id === 'mac-hint-not-source') {
    assert.equal(loaded(row).error, 'corrupted', 'mac_hint cannot supply a matching MAC');
    assert.throws(() => normalizeProfiles(raw), 'normalization must not repair missing MAC from its hint');
  }
  const frontend = checkDiagnostic(js.issues, path, 'JS', raw);
  const backend = checkDiagnostic(cli.errors, path, 'Zig', raw);
  assert.equal(backend.code, frontend.code, 'diagnostic code differs at ' + path);
  return { status, path, jsCode: frontend.code, zigCode: backend.code };
}

function loaded(row) {
  const { raw, applied = raw } = row;
  return readLoadedProfiles({
    ok: true, status: 'ok', schemaVersion: raw.version, profiles: raw, appliedProfiles: applied,
    savedRev: raw.rev, appliedRev: applied.rev, runtimeState: row.applied ? 'draft_pending' : 'applied',
    ...row.envelope,
  });
}

function runCase(row) {
  if (row.kind === 'migration') {
    // The Zig v2 reader must not auto-migrate v1. Only an accepted legacy JS
    // transaction may supply a v2 snapshot to it (D05 has two revisions).
    checkInput(JSON.stringify(row.raw), 'corrupted', 1);
    const old = loaded(row);
    if (row.status === 'corrupted') {
      assert.equal(old.error, 'corrupted', 'D08 must fail before migration');
      return { status: 'corrupted', migrated: false };
    }
    assert.ok(!old.error, 'v1 migration failed: ' + old.error);
    const keys = row.applied ? ['saved', 'running'] : ['saved'];
    for (const key of keys) {
      const p = old[key];
      const order = p.devices.map(d => [d.id, d.mode, d.enabled, d.ipv6_mode, d.outbound_policy].join(':')).join('|');
      assert.equal(order, row.expected[key], key + ' migration order/semantics');
      assert.equal(p.rev, row.expected[key === 'saved' ? 'savedRev' : 'appliedRev']);
      assert.equal(p.devices[0].ipv6_mode, 'skip');
      checkProfile({ raw: p, status: 'ok' });
    }
    assert.equal(old.saved.default_acl_mode, row.expected.fallback);
    assert.equal(old.saved.devices[0].gate.legacy_udp_port_coupling, row.expected.linkedUdp);
    return { status: 'ok', migrated: true, checkedSnapshots: keys };
  }
  const actual = checkProfile(row);
  if (row.envelopeError) {
    // V30, V32 both start with a valid raw profile. Only the wrapper is bad.
    assert.equal(loaded(row).error, row.envelopeError);
    actual.envelopeStatus = row.envelopeError;
  }
  return actual;
}

function record(id, kind, expected, test) {
  try {
    results.push({ id, kind, expected, pass: true, ...test() });
  } catch (error) {
    const detail = error.message.replaceAll(scratch, '<tmp>').split('\n')[0].slice(0, 220);
    results.push({ id, kind, expected, pass: false, detail });
  }
}

function transportCases() {
  for (const [id, input, status] of [
    ['empty-file', '', 'empty'], ['whitespace', '\t\n \r', 'empty'],
    ['not-json', '{"version":2', 'corrupted'], ['not-object', '[]', 'corrupted'],
    ['json-null', 'null', 'corrupted'], ['extra-document', '{}{}', 'corrupted'],
    ['duplicate-field', '{"version":2,"version":2}', 'corrupted'],
    ['duplicate-nested', '{"version":2,"devices":[{"mode":2,"mode":3}]}', 'corrupted'],
    ['duplicate-escaped', '{"version":2,"vers\\u0069on":2}', 'corrupted'],
    ['unpaired-utf16', '{"version":2,"label":"\\ud800"}', 'corrupted'],
    ['bad-utf8', Buffer.from([123, 34, 255, 34, 58, 48, 125]), 'corrupted'],
    ['depth-33', '{"version":2,"devices":' + '['.repeat(32) + ']'.repeat(32) + '}', 'corrupted'],
    ['oversized', Buffer.alloc(16 * 1024 * 1024 + 1, 32), 'error'],
  ]) {
    record(id, 'transport', status, () => {
      checkInput(input, status, null);
      return { status };
    });
  }
  for (const [id, target, status] of [['not-initialized', join(scratch, 'absent'), 'not_initialized'], ['unreadable-directory', scratch, 'error']]) {
    record(id, 'transport', status, () => {
      const response = invoke(['--file', target]);
      assert.equal(response.status, status);
      assert.equal(response.schemaVersion, null);
      return { status };
    });
  }
}

try {
  for (const row of fixtures) {
    if (row.kind === 'legacy') {
      results.push({ id: row.id, kind: row.kind, status: row.status, reason: 'DBus→v2 migration is deferred to B04' });
    } else {
      record(row.id, row.kind, row.status, () => runCase(row));
    }
  }
  transportCases();
  assert.deepEqual(readdirSync(scratch), ['input.json'], 'unexpected files created by validator');
} finally {
  rmSync(scratch, { recursive: true, force: true });
}
const failed = results.filter(row => row.pass === false);
const report = {
  suite: 'B02', b01: results.filter(row => /^[VDPL]\d\d$/.test(row.id)).length,
  passed: results.filter(row => row.pass === true).length, failed: failed.length,
  pending_B04: results.filter(row => row.kind === 'legacy').length,
  invocations, results,
};
if (option === '--json') {
  console.log(JSON.stringify(report, null, 2));
} else {
  for (const row of failed) console.error(row.id + ': ' + row.detail);
  console.log('B02: ' + report.passed + ' passed, ' + report.failed + ' failed, ' + report.pending_B04 + ' pending B04');
}
if (failed.length) process.exitCode = 1;
