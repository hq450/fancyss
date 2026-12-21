#!/usr/bin/env node
// B03 catalog and transport boundaries, plus an independent check against
// both real DATs. Run on the build host with the packaged x86_64 geotool.
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join, resolve } from 'node:path';
import { makeResolveCases } from './cases.mjs';
import { sha256 } from './ruleset.mjs';
import { resolveProfileReferences } from '../../../../webs/src/shunt/schema.js';

assert.equal(process.argv.length, 3, 'usage: node guards.mjs /path/to/node-tool');
const binary = resolve(process.argv[2]);
const root = fileURLToPath(new URL('../../../../', import.meta.url));
const { cases } = makeResolveCases();
const base = cases.find(c => c.id === 'same-main').input;
const results = [];
function run(name, raw, code, path) {
  const child = spawnSync(binary, ['shunt-profile-resolve'], {
    input: raw, timeout: 15000, maxBuffer: 32 * 1024 * 1024,
  });
  assert.ifError(child.error);
  const out = JSON.parse(child.stdout);
  assert.equal(child.status, 1, name);
  assert.equal(out.ok, false, name);
  assert.ok(!('references' in out || 'physicalTags' in out || 'profiles' in out), name);
  assert.equal(out.errors[0].code, code, name);
  if (path) assert.equal(out.errors[0].path, path, name);
  results.push({ name, code, path: out.errors[0].path });
}

function reject(name, mutate, code = 'invalid_catalog', path) {
  const doc = structuredClone(base);
  mutate(doc);
  const raw = JSON.stringify(doc);
  assert.throws(() => resolveProfileReferences(doc), undefined, name);
  assert.equal(JSON.stringify(doc), raw, name);
  run(name, raw, code, path);
}

for (const field of ['profiles', 'nodes', 'presets', 'mainId', 'mainMode', 'rulesetRev']) {
  reject('missing-' + field, d => { delete d[field]; });
}
for (const [key, value] of Object.entries({
  extra: true, nodes: {}, mainId: '01', mainMode: '7', sourceNodes: null,
  presets: {}, customPresets: {}, rulesetRev: ' \t',
})) reject('invalid-' + key, d => { d[key] = value; });
for (const [key, value] of Object.entries({
  id: 1, type: '4', identity: ' ', shuntSupported: 1, cfgErr: true,
})) reject('invalid-node-' + key, d => { d.nodes[0][key] = value; });
reject('duplicate-current', d => d.nodes.push({ ...d.nodes[0], identity: 'other' }));
reject('duplicate-source', d => { d.sourceNodes = [d.nodes[0], d.nodes[0]]; });
reject('source-without-id', d => { d.sourceNodes = [{ identity: 'no-id' }]; });
reject('invalid-preset-id', d => d.presets.push({ id: 'bad/id' }));
reject('future-version', d => { d.profiles.version = 3; }, 'unsupported_version', 'version');
reject('unknown-target', d => { d.profiles.devices[0].rules[0].target = { kind: 'future' }; },
  'invalid_enum', 'devices[0].rules[0].target.kind');
reject('candidate-amplification', d => {
  const rule = d.profiles.devices[0].rules[0];
  d.nodes = Array.from({ length: 257 }, (_, i) => ({ id: String(i + 1), identity: 'collision', type: 4 }));
  d.profiles.devices[0].rules = Array.from({ length: 256 }, (_, i) => ({
    ...rule, id: 'r' + i, target: { kind: 'node', identity: 'collision' },
  }));
}, 'too_large');
reject('text-amplification', d => {
  d.nodes[0].identity = 'x'.repeat(131072);
  d.profiles.devices[0].rules = Array.from({ length: 128 }, (_, i) => ({
    ...d.profiles.devices[0].rules[0], id: 'r' + i, target: { kind: 'main' },
  }));
}, 'too_large');
const compared = results.length;
run('empty', '', 'empty');
run('utf8', Buffer.from([0xff]), 'invalid_utf8');
run('duplicate-field', '{"mainId":"2",' + JSON.stringify(base).slice(1), 'duplicate_key');
run('trailing-document', JSON.stringify(base) + '{}', 'invalid_json');
run('depth-limit', '['.repeat(33) + ']'.repeat(33), 'too_deep');

const geotool = 'geotool-v1.3-linux-x86_64';
const dir = join(root, 'binaries', 'geotool');
const digest = sha256(readFileSync(join(dir, geotool)));
assert.ok(readFileSync(join(dir, 'SHA256SUMS-v1.3'), 'utf8').split('\n').includes(digest + '  ' + geotool));
function verifyDat(location) {
  const folder = join(root, location);
  const counts = JSON.parse(readFileSync(join(folder, 'meta/rule_counts.json')));
  const result = {};
  for (const family of ['site', 'ip']) {
    const command = family === 'site' ? 'stat' : 'geoip-stat';
    const dat = join(folder, 'dat/geo' + family + '.dat');
    const text = execFileSync(join(dir, geotool), [command, '-i', dat], { encoding: 'utf8' });
    const actual = new Map();
    for (const line of text.trim().split('\n')) {
      const [tag, total] = line.split('\t');
      const key = tag.toLowerCase();
      assert.ok(!actual.has(key), line);
      assert.equal(counts[family][key].total, Number(total), line);
      actual.set(key, Number(total));
    }
    assert.equal(actual.size, Object.keys(counts[family]).length);
    const used = new Set(base.presets.flatMap(p => p[family]));
    for (const tag of used) assert.ok(actual.get(tag) > 0, 'missing or empty ' + family + '/' + tag);
    result[family] = {
      available: actual.size, referenced: used.size,
      other: [...actual.keys()].filter(k => !used.has(k)).sort(), counts: Object.fromEntries(actual),
    };
  }
  return result;
}
const assets = verifyDat('rules_ng2');
assert.deepEqual(verifyDat('fancyss/ss/rules_ng2'), assets);
console.log(JSON.stringify({ compared, cliOnly: results.length - compared, results, geotool, digest, assets }, null, 2));
