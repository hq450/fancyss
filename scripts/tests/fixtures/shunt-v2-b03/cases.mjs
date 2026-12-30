// The expected bindings, activation states and tag orders below are fixtures,
// not calls to either implementation. B01 has no B03 expected results.
// Import B02's generator to consume the unchanged original documents and
// use its separate null-slot controls for eight incomplete P fixtures.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { makeCases as makeB02 } from '../shunt-v2-b02/cases.mjs';
import { normalizeProfiles } from '../../../../webs/src/shunt/schema.js';
import { canonicalJson, readRuleset, rulesetRevision, sha256 } from './ruleset.mjs';

const readB01 = name => JSON.parse(readFileSync(new URL('../shunt-v2/' + name + '.json', import.meta.url)));
const nodes = readB01('catalog/nodes');
const pairNodes = nodes.map(n => ({ ...n, identity: ({ 1: 'main', 3: 'new', 7: 'old' })[n.id] ?? n.identity }));
const legacyMode = new Map(readB01('legacy-dbus/cases').map(c => [c.id, Number(c.dbus.ss_basic_mode)]));
const pairedWith = new Map(readB01('pairs/cases').map(c => [c.id, c.input.legacy]));
const cycles = new Map(readB01('profiles-v2/cases').filter(c => c.input.op === 'cycle').map(c => [c.id, c.input]));
const { files, presets } = readRuleset();

// Supply actual metadata to both readers. The expected mapping lives here
// independently so a changed, missing or substituted asset requires review.
const realIds = (
  'ai openai claude gemini telegram twitter discord github google apple media youtube netflix disney max ' +
  'primevideo appletv spotify tiktok bilibili bahamut games pubg networktest connectivity-check cloudflare cloudflare-cdn ' +
  'social-media microsoft scholar trackerslist bybit cryptocurrency paypal google-cn apple-cn microsoft-cn ' +
  'games-cn chnlist proxy gfw'
).split(' ');
const pairedCategories = new Set(['telegram', 'twitter', 'discord', 'netflix']);
const builtin = id => ({
  id, status: 'exact',
  domains: ['geosite:' + (id === 'chnlist' ? 'cn' : id === 'cloudflare-cdn' ? 'cloudflare' : id)],
  ips: id === 'chnlist' ? ['geoip:cn', 'geoip:private']
    : id === 'cloudflare-cdn' ? ['geoip:cloudflare']
    : pairedCategories.has(id) ? ['geoip:' + id] : [],
});

const remaining = 'remaining_xray';
const def = '__default__';
const direct = { kind: 'direct', status: 'exact', nodeId: '', identity: '', outboundTag: 'direct' };
const block = { ...direct, kind: 'block', outboundTag: 'reject' };
const fixed = (nodeId, identity, status = 'exact', candidates = []) => ({
  kind: 'node', status, nodeId, identity, candidates,
  outboundTag: ['exact', 'rebound'].includes(status) ? 'proxy' + nodeId : '',
});
const main = (id = '1', identity = 'main-a', status = 'exact') => ({ ...fixed(id, identity, status), kind: 'main' });
const ref = (cardId, ruleId, active, target, presetId = '', presetStatus = presetId ? 'exact' : '') =>
  ({ cardId, ruleId, active, candidates: [], ...target, presetId, presetStatus });
const treeDefault = (active = false, binding = main()) => ref(remaining, def, active, binding);
const media = fixed('2', 'media-b');
const tvRefs = (active, binding = media, paused = false, preset = 'media') => [
  ref('tv', 'tv_media', active && !paused, binding, preset),
  ref('tv', 'tv_paused', false, direct),
  ref('tv', def, active, direct),
];

function sample(id, group, profiles, references, options = {}) {
  const { ok = true, tags = ['proxy1'], groups = [], context = {}, mainStatus = 'exact', note = '' } = options;
  // Three catalog-fault fixtures replace builtins in memory. Bind that
  // synthetic metadata to its own revision, never the real package digest.
  const assets = context.presets ? { ...files, 'meta/presets.json': sha256(canonicalJson(context.presets)) } : files;
  const rulesetRev = rulesetRevision(assets, context.customPresets);
  const input = { profiles, nodes, mainId: '1', mainMode: 7, presets, ...context, rulesetRev };
  const expected = { ok, mainStatus, rulesetRev, physicalTags: tags, references, presets: groups };
  return { id, group, input, expected, note };
}

function pairedCase(row) {
  const id = row.id.slice(0, 3);
  const mainMode = legacyMode.get(pairedWith.get(id));
  assert.ok(mainMode, id);
  const m = main('1', 'main');
  const refs = [];
  if (['P03', 'P10', 'P11', 'P12', 'P13', 'P14', 'P17', 'P18'].includes(id)) {
    refs.push(ref('acl_1', def, false, m));
  }
  if (id === 'P09') refs.push(ref(remaining, 'probe', true, m));
  if (id === 'P15') refs.push(ref(remaining, 'probe', true, fixed('7', 'old', 'rebound')));
  if (id === 'P16') refs.push(ref(remaining, 'probe', true, block));
  refs.push(treeDefault(!['P01', 'P12', 'P13', 'P17', 'P18'].includes(id),
    ['P07', 'P09'].includes(id) ? direct : m));
  return sample(row.id, 'paired', row.raw, refs, {
    context: { mainMode, nodes: pairNodes }, mainStatus: mainMode === 7 ? 'exact' : 'inactive',
    tags: id === 'P15' ? ['proxy1', 'proxy7'] : mainMode === 7 ? ['proxy1'] : [],
    note: row.id === id ? '' : 'Original lacks port_slot. B02 supplied null; never rewrite the original.',
  });
}

function migratedCase(id, raw) {
  // Only D03 loses all old active kernel cards, so v1's default becomes follow.
  // D06 instead pins the only active kernel device; no follower remains.
  const migrated = normalizeProfiles(raw);
  const refs = [
    ref('old', def, false, main()), ref('paused', def, false, main()),
    ...tvRefs(id !== 'D05'),
    ref(remaining, 'via', id !== 'D06', media), treeDefault(id !== 'D06'),
  ];
  return sample(id, 'demo-v1', migrated, refs, { tags: ['proxy1', 'proxy2'], groups: [builtin('media')] });
}

function mixedCase(id, raw, name = id, mainMode = 7, tvMode = 7) {
  const binding = ({
    V21: fixed('', 'gone', 'missing'), V22: fixed('7', 'moved', 'rebound'),
    V23: fixed('', 'ambiguous', 'ambiguous', ['6', '8']), V24: fixed('', 'gone', 'missing'),
    V37: fixed('', 'gone', 'missing'),
  })[id] || media;
  const tvActive = mainMode === 7 && tvMode === 7 && id !== 'V37';
  const enabledTarget = tvActive && !['V21', 'V23', 'V24'].includes(id);
  const tv = tvRefs(tvActive, binding, id === 'V24', id === 'V33' ? '' : 'media');
  const subnet = ref('lan', def, false, main());
  const refs = ['V02', 'V03'].includes(id) ? [subnet, ...tv] : [...tv, subnet];
  refs.push(ref('nas', 'nas_dev', false, media, 'github'), ref('nas', def, false, main()), treeDefault());
  return sample(name, name === id ? 'profiles-v2' : 'mode-cycle', raw, refs, {
    ok: !['V21', 'V23'].includes(id), context: { mainMode }, mainStatus: mainMode === 7 ? 'exact' : 'inactive',
    tags: mainMode !== 7 ? [] : enabledTarget ? ['proxy1', id === 'V22' ? 'proxy7' : 'proxy2'] : ['proxy1'],
    groups: (id === 'V33' ? ['github'] : ['media', 'github']).map(builtin),
    note: ['V30', 'V32'].includes(id) ? 'Only the valid raw profile; the invalid envelope belongs to B02.' : '',
  });
}

function* v2Cases({ id, raw }) {
  if (['V08', 'V09', 'V10', 'V11', 'V25'].includes(id)) {
    const refs = id === 'V11' ? [] : [ref('nas', 'nas_dev', id === 'V09', media, 'github'), ref('nas', def, id === 'V09', main())];
    yield sample(id, 'profiles-v2', raw, [...refs, treeDefault()], {
      tags: id === 'V09' ? ['proxy1', 'proxy2'] : ['proxy1'], groups: id === 'V11' ? [] : [builtin('github')],
    });
  } else if (id === 'V12' || id === 'V13') {
    yield sample(id, 'profiles-v2', raw, [
      ref('follow', def, false, main()), ref(remaining, 'via', id === 'V12', media), treeDefault(id === 'V12'),
    ], { tags: id === 'V12' ? ['proxy1', 'proxy2'] : ['proxy1'] });
  } else if (id === 'V19' || id === 'V20') {
    yield sample(id, 'profiles-v2', raw, [
      ref('ond', 'udp_block', true, block), ref('ond', 'static', id === 'V19', main()),
      ref('ond', def, false, main()), treeDefault(),
    ]);
  } else {
    yield mixedCase(id, raw);
    const cycle = cycles.get(id);
    if (cycle) {
      for (const [i, mode] of cycle.modes.entries()) {
        const p = structuredClone(raw);
        if (cycle.deviceId) p.devices.find(d => d.id === cycle.deviceId).mode = mode;
        yield mixedCase(id, p, id + '-step-' + (i + 1), cycle.deviceId ? 7 : mode, cycle.deviceId ? mode : 7);
      }
    }
  }
}

function* frozenCases(rows) {
  for (const row of rows) {
    const { id, raw, status } = row;
    if (id === 'V38') {
      // A user supplies the real MAC, distinct from the unusable hint.
      const corrected = structuredClone(raw);
      corrected.devices[0].mac = '02:00:00:00:03:AE';
      yield mixedCase(id, corrected, 'V38-explicit-mac');
    }
    if (status !== 'ok') continue;
    if (row.kind === 'migration') {
      yield migratedCase(id, raw);
      if (row.applied) yield migratedCase(id + '-applied', row.applied);
    } else if (/^P\d\d/.test(id)) {
      yield pairedCase(row);
    } else if (/^V\d\d$/.test(id)) {
      yield* v2Cases(row);
    } else {
      const refs = [];
      if (id !== 'legal-empty') {
        const identity = id === 'identity-only' ? 'stable' : id === 'id-only' ? '' : 'a@b';
        const owner = id === 'minimum-values' ? 'x' : id === 'maximum-values' ? 'a_-1'.repeat(16) : 'dev_1';
        refs.push(ref(owner, 'rule-1', true, fixed('', identity, 'missing')), ref(owner, def, false, direct));
      }
      yield sample('B02-' + id, 'schema-controls', raw,
        [...refs, treeDefault(id !== 'legal-empty')], { ok: id === 'legal-empty' });
    }
  }
}

const useMain = { kind: 'main' };
const binding = (node_id, identity) => ({ kind: 'node', node_id, identity });
const route = (id, target, enabled = true, preset = '') => ({
  id, enabled, network: 'tcp,udp', port: '', target, match_type: preset ? 'preset' : 'any',
  ...(preset && { preset_id: preset }),
});
const gate = { ingress_mode: 'chnroute', ports: 'all', custom_ports: '', udp: true, quic_block: false, legacy_udp_port_coupling: false };
const ruleTree = (rules, target = useMain) =>
  ({ rules, default_target: target, outbound_order: [], global_ack: false, global_ack_digest: '' });
function documentFor(rules, extra = {}) {
  // No production constructors: keep IDs, revisions and every default fixed.
  return {
    version: 2, rev: 7, updated_at: 1730000000, blacklist_policy: 'after_user_rules',
    default_acl_mode: 0, default_gate: { ...gate }, remaining_xray: ruleTree([]),
    devices: [{
      id: 'd', enabled: true, mode: 7, match_mode: 'ip_mac', ip: '192.0.2.14',
      mac: '02:00:00:00:00:14', ipv6_mode: 'mac', outbound_policy: 'pin_main',
      gate: { ...gate }, port_slot: 3347, ...ruleTree(rules), ...extra,
    }],
  };
}
const deviceDefault = (binding = main()) => ref('d', def, true, binding);

function* identityCases() {
  // The same two logical targets initially share proxy1. After a switchover
  // they must still occur separately, with the dynamic main emitted first.
  const pinned = binding('1', 'main-a');
  const both = documentFor([route('pin', pinned), route('live', useMain), route('same', pinned)]);
  for (const [id, mainId, dynamic, tags, mainStatus] of [
    ['same-main', '1', main(), ['proxy1'], 'exact'],
    ['after-failover', '2', main('2', 'media-b'), ['proxy2', 'proxy1'], 'exact'],
    ['lost-main', '', main('', '', 'missing'), ['proxy1'], 'missing'],
    ['unsupported-main', '9', main('9', 'unsupported', 'unsupported'), ['proxy1'], 'unsupported'],
  ]) {
    const one = fixed('1', 'main-a');
    yield sample(id, 'identity', both, [
      ref('d', 'pin', true, one), ref('d', 'live', true, dynamic), ref('d', 'same', true, one),
      deviceDefault(dynamic), treeDefault(false, dynamic),
    ], { ok: mainStatus === 'exact', mainStatus, tags, context: { mainId } });
  }

  const source = (id, identity) => [{ ...nodes[1], id, identity }];
  const bare = { kind: 'node', node_id: '3' };
  const unbound = fixed('', '', 'missing');
  const moved = fixed('7', 'moved', 'rebound');
  for (const [id, target, outcome, ok, context] of [
    ['same-id-wrong-identity', binding('3', 'gone'), fixed('', 'gone', 'missing'), false],
    ['missing-both', binding('404', 'deleted'), fixed('', 'deleted', 'missing'), false],
    ['identity-only-unique', { kind: 'node', identity: 'moved' }, moved, true],
    ['id-only-untrusted', bare, unbound, false],
    ['id-only-no-proof', bare, unbound, false, { sourceNodes: source('2', 'moved') }],
    ['id-only-empty-source', bare, unbound, false, { sourceNodes: source('3', '') }],
    ['id-only-source-exact', bare, fixed('3', 'reused'), true, { sourceNodes: source('3', 'reused') }],
    ['id-only-source-moved', bare, moved, true, { sourceNodes: source('3', 'moved') }],
    ['id-only-source-deleted', bare, fixed('', 'gone', 'missing'), false, { sourceNodes: source('3', 'gone') }],
    ['id-only-source-ambiguous', bare, fixed('', 'ambiguous', 'ambiguous', ['6', '8']), false,
      { sourceNodes: source('3', 'ambiguous') }],
    ['explicit-beats-source', binding('3', 'gone'), fixed('', 'gone', 'missing'), false,
      { sourceNodes: source('3', 'reused') }],
    ['collision-exact-wins', binding('8', 'ambiguous'), fixed('8', 'ambiguous'), true],
    ['collision-order', binding('3', 'ambiguous'), fixed('', 'ambiguous', 'ambiguous', ['8', '6']), false,
      { nodes: [...nodes].reverse() }],
    ['moved-unsupported', binding('3', 'unsupported'), fixed('9', 'unsupported', 'unsupported'), false],
    ['cfg-error', binding('2', 'media-b'), fixed('2', 'media-b', 'unsupported'), false,
      { nodes: nodes.map(n => n.id === '2' ? { ...n, cfgErr: 'offline fixture' } : n) }],
    ['support-flag-false', binding('2', 'media-b'), fixed('2', 'media-b', 'unsupported'), false,
      { nodes: nodes.map(n => n.id === '2' ? { ...n, shuntSupported: false } : n) }],
  ]) {
    yield sample(id, 'identity', documentFor([route('r', target)]), [
      ref('d', 'r', true, outcome), deviceDefault(), treeDefault(),
    ], { ok, context, tags: ok ? ['proxy1', outcome.outboundTag] : ['proxy1'] });
  }
  for (const type of [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 99]) {
    const ok = ![2, 6, 99].includes(type);
    const catalog = nodes.map(n => n.id === '2' ? { ...n, type } : n);
    yield sample('protocol-' + type, 'identity', documentFor([route('r', binding('2', 'media-b'))]), [
      ref('d', 'r', true, ok ? media : fixed('2', 'media-b', 'unsupported')), deviceDefault(), treeDefault(),
    ], { ok, context: { nodes: catalog }, tags: ok ? ['proxy1', 'proxy2'] : ['proxy1'] });
  }
}

function* scopeCases() {
  const gone = binding('2', 'deleted');
  const missing = fixed('', 'deleted', 'missing');
  const mediaNode = binding('2', 'media-b');
  // These modes retain stale rules and fallback without consuming a proxy.
  for (const [id, mainMode, mode, enabled, paused, ruleActive, defaultActive] of [
    ['live', 7, 7, true, false, true, true],
    ['paused-rule', 7, 7, true, true, false, true],
    ['paused-device', 7, 7, false, false, false, false],
    ['direct-device', 7, 0, true, false, false, false],
    ['ordinary-device', 7, 2, true, false, false, false],
    ...[1, 2, 3, 5, 6].map(m => ['inactive-main-' + m, m, 7, true, false, false, false]),
  ]) {
    const p = documentFor([route('bad', gone, !paused, 'deleted_preset'), route('off', mediaNode, false, 'github')],
      { mode, enabled, default_target: mediaNode });
    yield sample(id, 'scope', p, [
      ref('d', 'bad', ruleActive, missing, 'deleted_preset', 'missing'),
      ref('d', 'off', false, media, 'github'), ref('d', def, defaultActive, media), treeDefault(),
    ], {
      ok: !ruleActive, context: { mainMode }, mainStatus: mainMode === 7 ? 'exact' : 'inactive',
      groups: [failedPreset('deleted_preset', 'missing'), builtin('github')],
      tags: mainMode !== 7 ? [] : defaultActive ? ['proxy1', 'proxy2'] : ['proxy1'],
    });
  }

  // Active and dormant default references, including a dormant shared
  // rule tree kept alive by a legacy follower even when the default is 0.
  for (const [id, defaultMode, policy, enabled, ondemand, active, defaultActive] of [
    ['default-follow', 'follow', 'pin_main', true, false, true, true],
    ['default-zero', 0, 'pin_main', true, false, false, false],
    ['default-zero-follower', 0, 'follow_shunt', true, false, true, true],
    ['default-zero-paused-follower', 0, 'follow_shunt', false, false, false, false],
    ['default-ondemand', 'follow', 'pin_main', true, true, true, false],
    ['default-ondemand-follower', 0, 'follow_shunt', true, true, true, false],
  ]) {
    const p = documentFor([], { mode: 2, enabled, outbound_policy: policy });
    p.default_acl_mode = defaultMode;
    if (ondemand) p.default_gate.ingress_mode = 'on_demand';
    p.remaining_xray = ruleTree([route('remaining_rule', mediaNode)], gone);
    yield sample(id, 'scope', p, [
      ref('d', def, false, main()), ref(remaining, 'remaining_rule', active, media), treeDefault(defaultActive, missing),
    ], { ok: !defaultActive, tags: active ? ['proxy1', 'proxy2'] : ['proxy1'] });
  }

  for (const ingress_mode of ['chnroute', 'on_demand', 'all']) {
    const p = documentFor([], { gate: { ...gate, ingress_mode }, default_target: gone });
    const active = ingress_mode !== 'on_demand';
    yield sample('fallback-' + ingress_mode, 'scope', p, [
      ref('d', def, active, missing), treeDefault(),
    ], { ok: !active });
  }

  const first = documentFor([route('first', mediaNode), route('again', mediaNode, false)]);
  first.devices.push({ ...first.devices[0], id: 'd2', ip: '192.0.2.17', mac: '02:00:00:00:00:17',
    port_slot: 3348, rules: [route('second', binding('3', 'moved'))], default_target: { kind: 'direct' } });
  const owner1 = [ref('d', 'first', true, media), ref('d', 'again', false, media), deviceDefault()];
  const owner2 = [ref('d2', 'second', true, fixed('7', 'moved', 'rebound')), ref('d2', def, true, direct)];
  yield sample('first-use', 'scope', first, [...owner1, ...owner2, treeDefault()], { tags: ['proxy1', 'proxy2', 'proxy7'] });
  const swapped = structuredClone(first);
  swapped.devices.reverse();
  yield sample('reverse-devices', 'scope', swapped, [...owner2, ...owner1, treeDefault()], { tags: ['proxy1', 'proxy7', 'proxy2'] });
}

const failedPreset = (id, status) => ({ id, status, domains: [], ips: [] });
const base64 = text => Buffer.from(text).toString('base64');
const custom = {
  id: 'private_mix',
  domain_b64: base64('# 自定义域名\r\nDOMAIN,Api.Example.test\r\nDOMAIN-SUFFIX,Example.Test\n' +
    'example.test # duplicate\nDOMAIN-KEYWORD,CDN\n*.Static.Example.test\nfull:api.example.test'),
  ip_b64: base64('192.0.2.1\nIP-CIDR:198.51.100.0/24\n2001:DB8::/48 # v6\n192.0.2.1\n'),
};
const customExpected = {
  id: custom.id, status: 'exact',
  domains: ['full:api.example.test', 'domain:example.test', 'keyword:cdn', 'domain:static.example.test'],
  ips: ['192.0.2.1', '198.51.100.0/24', '2001:db8::/48'],
};

function* presetCases() {
  // Reverse the input order and repeat an ID in both an active and a paused
  // rule. Preset output must follow first reference, never catalog order.
  const ids = [...realIds].reverse();
  const rules = ids.map((id, i) => route('p' + i, useMain, true, id));
  rules.push(route('again', { kind: 'block' }, false, ids[0]));
  const refs = ids.map((id, i) => ref('d', 'p' + i, true, main(), id));
  refs.push(ref('d', 'again', false, block, ids[0]), deviceDefault(), treeDefault());
  yield sample('all-builtins', 'presets', documentFor(rules), refs, { groups: ids.map(builtin) });

  const encoded = [
    [custom, customExpected],
    [{ id: 'demo', custom: true, domains: ['full:demo.example', 'keyword:cdn'], ips: ['203.0.113.0/24'] },
     { id: 'demo', status: 'exact', domains: ['full:demo.example', 'keyword:cdn'], ips: ['203.0.113.0/24'] }],
    [{ id: 'domain_only', domain_b64: base64('one.test').replace(/=+$/, '') },
     { id: 'domain_only', status: 'exact', domains: ['domain:one.test'], ips: [] }],
    [{ id: 'ip_only', ip_b64: base64('2001:DB8::1/128') },
     { id: 'ip_only', status: 'exact', domains: [], ips: ['2001:db8::1/128'] }],
  ];
  const userIds = encoded.map(([item]) => item.id);
  const userRules = userIds.map((id, i) => route('u' + i, useMain, true, id));
  const customRefs = userIds.map((id, i) => ref('d', 'u' + i, true, main(), id));
  const p = documentFor(userRules);
  p.default_acl_mode = 'follow';
  p.remaining_xray.rules = [route('same_preset', { kind: 'direct' }, true, custom.id)];
  yield sample('user-and-legacy', 'presets', p,
    [...customRefs, deviceDefault(), ref(remaining, 'same_preset', true, direct, custom.id), treeDefault(true)],
    { groups: encoded.map(pair => pair[1]), context: { customPresets: encoded.map(pair => pair[0]) } });

  const changed = { ...custom, ip_b64: base64('198.51.100.7') };
  const corruptDns = { ...custom, domain_b64: base64('ok.test\nbad..name\n') };
  const corruptIp = { ...custom, ip_b64: base64('192.0.2.1\n2001:db8::1/129\n') };
  for (const [id, key, context, answer, enabled] of [
    ['before-update', custom.id, { customPresets: [custom] }, customExpected, true],
    ['same-id-updated', custom.id, { customPresets: [changed] }, { ...customExpected, ips: ['198.51.100.7'] }, true],
    ['removed', custom.id, {}, failedPreset(custom.id, 'missing'), true],
    ['removed-paused', custom.id, {}, failedPreset(custom.id, 'missing'), false],
    ['duplicate-user', custom.id, { customPresets: [custom, changed] }, failedPreset(custom.id, 'ambiguous'), true],
    ['duplicate-builtin', 'ai', { presets: [...presets, presets.find(p => p.id === 'ai')] }, failedPreset('ai', 'ambiguous'), true],
    ['collides-with-builtin', 'ai', { customPresets: [{ ...custom, id: 'ai' }] }, failedPreset('ai', 'ambiguous'), true],
    ['bad-encoded-domain', custom.id, { customPresets: [corruptDns] }, failedPreset(custom.id, 'unsupported'), true],
    ['bad-encoded-ip', custom.id, { customPresets: [corruptIp] }, failedPreset(custom.id, 'unsupported'), true],
    ['invalid-base64', custom.id, { customPresets: [{ ...custom, domain_b64: '$illegal' }] }, failedPreset(custom.id, 'unsupported'), true],
    ['unavailable-samples', 'example', { presets: [{ id: 'example', sampleDomains: ['test.example'] }] },
     failedPreset('example', 'unsupported'), true],
    ['missing-builtin', 'chnlist', { presets: presets.filter(item => item.id !== 'chnlist') },
     failedPreset('chnlist', 'missing'), true],
    ['unsupported-paused', custom.id, { customPresets: [corruptIp] }, failedPreset(custom.id, 'unsupported'), false],
  ]) {
    yield sample('preset-' + id, 'presets', documentFor([route('r', binding('2', 'media-b'), enabled, key)]), [
      ref('d', 'r', enabled, media, key, answer.status), deviceDefault(), treeDefault(),
    ], {
      context, groups: [answer], ok: !enabled || answer.status === 'exact',
      tags: enabled ? ['proxy1', 'proxy2'] : ['proxy1'],
    });
  }
}

export function makeResolveCases() {
  assert.deepEqual(presets.map(p => p.id).sort(), [...realIds].sort(), 'Review mapping when production preset IDs change');
  const rows = makeB02();
  const cases = [...frozenCases(rows), ...identityCases(), ...scopeCases(), ...presetCases()];
  assert.equal(new Set(cases.map(c => c.id)).size, cases.length);
  const baseline = rows.filter(r => /^[VDPL]\d\d$/.test(r.id)).map(({ id, status, path }) => {
    if (status === 'pending_B04') return { id, via: 'pending_B04' };
    const via = cases.find(c => c.id === id || c.id === id + '-with-slot');
    if (via) return { id, via: via.id };
    assert.notEqual(status, 'ok', id + ' has no resolver coverage');
    return { id, via: 'B02-rejected', status, path };
  });
  assert.equal(baseline.length, 85);
  assert.equal(baseline.filter(r => r.via.startsWith('pending') || r.via === 'B02-rejected').length, 30);
  return { files, realIds, baseline, cases };
}
