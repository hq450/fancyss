// B03/B07 offline revision for the actual runtime assets and the caller's
// custom set snapshot. Object key order is immaterial, array order is not.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';

const root = fileURLToPath(new URL('../../../../', import.meta.url));
const assets = ['dat/geoip.dat', 'dat/geosite.dat', 'meta/assets.json', 'meta/presets.json', 'meta/rule_counts.json'];

export function canonicalJson(value) {
  if (Array.isArray(value)) return '[' + value.map(canonicalJson).join(',') + ']';
  if (value && typeof value === 'object') {
    return '{' + Object.keys(value).sort().map(k => JSON.stringify(k) + ':' + canonicalJson(value[k])).join(',') + '}';
  }
  return JSON.stringify(value);
}

export function sha256(bytes) {
  return createHash('sha256').update(bytes).digest('hex');
}

export function readRuleset(source = join(root, 'rules_ng2'), mirror = join(root, 'fancyss/ss/rules_ng2')) {
  const files = {};
  let presets;
  for (const path of assets) {
    const data = readFileSync(join(source, path));
    assert.ok(data.length && data.equals(readFileSync(join(mirror, path))), path + ': missing or different package mirror');
    files[path] = sha256(data);
    if (path === 'meta/presets.json') presets = JSON.parse(data);
  }
  return { files, presets };
}

export function rulesetRevision(files, customPresets = []) {
  return 'sha256:' + sha256(canonicalJson({ files, customPresets }));
}
