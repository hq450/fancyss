#!/usr/bin/env node
// Deterministic single-field variations of the valid B02 document.
// This checks parity, independently of the expected cases in cases.mjs.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { isDeepStrictEqual } from 'node:util';
import { resolve } from 'node:path';
import { makeCases } from './cases.mjs';
import { normalizeProfiles, validateProfileStructure } from '../../../../webs/src/shunt/schema.js';

assert.ok(process.argv[2], 'usage: node mutations.mjs /path/to/node-tool');
const binary = resolve(process.argv[2]);
const base = makeCases().find(c => c.id === 'positive-control').raw;
const variants = [null, true, {}, 1, -1, '', [], ' ', '\n', 'x y', 1.25, '01', 'a\tb', '"', 'a\0b', ' 1 ', undefined];
const issues = [];
let total = 0;
let accepted = 0;
function examine(value, path = []) {
  if (value && typeof value === 'object') {
    for (const [k, child] of Object.entries(value)) examine(child, [...path, k]);
  }
  if (!path.length) return;
  for (const [index, variant] of variants.entries()) {
    const raw = structuredClone(base);
    const parent = path.slice(0, -1).reduce((obj, key) => obj[key], raw);
    parent[path.at(-1)] = variant;
    const input = JSON.stringify(raw);
    const doc = JSON.parse(input);
    const js = validateProfileStructure(doc);
    const run = spawnSync(binary, ['shunt-profile-validate', '--stdin'], { input, timeout: 15000 });
    assert.ifError(run.error);
    assert.equal(run.signal, null);
    const zig = JSON.parse(run.stdout);
    assert.equal(run.status === 0, zig.ok);
    if (js.ok !== zig.ok || (zig.ok && !isDeepStrictEqual(normalizeProfiles(doc), zig.profiles))) {
      issues.push({ path, index, js: js.ok, zig: zig.ok });
    }
    total++;
    if (js.ok) accepted++;
  }
}
examine(base);
console.log(JSON.stringify({ total, accepted, rejected: total - accepted, issues }, null, 2));
if (issues.length) process.exitCode = 1;
