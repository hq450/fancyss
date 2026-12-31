import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import {
  isLocalNodeMeta,
  parseCnNodeEntries,
  resolveCnNodeIds,
  serializeCnNodeSelection,
} from '../src/runtime/cn-nodes.js';

const websDir = path.resolve(import.meta.dirname, '..');
const repoDir = path.resolve(websDir, '..');

test('parseCnNodeEntries parses valid id:primary_secondary entries and drops invalid tokens', () => {
  const parsed = parseCnNodeEntries(' 12:a1b2c3d4_11223344 , bad, 0:abcd_ef01, 5:deadbeef_cafebabe, 12:a1b2c3d4_11223344 ');
  assert.deepEqual(parsed, [
    { id: '12', primary: 'a1b2c3d4', secondary: '11223344', identity: 'a1b2c3d4_11223344' },
    { id: '5', primary: 'deadbeef', secondary: 'cafebabe', identity: 'deadbeef_cafebabe' },
  ]);
  assert.deepEqual(parseCnNodeEntries(''), []);
});

test('isLocalNodeMeta strictly rejects subscribe/airport nodes and accepts local nodes', () => {
  assert.equal(isLocalNodeMeta({ _source: 'manual', _airport_identity: 'local', _source_scope: 'local', group: '' }), true);
  assert.equal(isLocalNodeMeta({ _source: '', group: '本地节点' }), true);
  assert.equal(isLocalNodeMeta({ _source: 'subscribe', group: 'AirportA' }), false);
  assert.equal(isLocalNodeMeta({ _profile_id: 'prof_1', group: '' }), false);
  assert.equal(isLocalNodeMeta({ _airport_identity: 'myairport' }), false);
  assert.equal(isLocalNodeMeta({ _source_url_hash: 'abcd' }), false);
  assert.equal(isLocalNodeMeta({ isSubscribe: true }), false);
});

test('resolveCnNodeIds handles reorder, rename, param edit, compact-ids, deletion, duplicate names, and local-only boundary', () => {
  const local1 = { id: '12', identity: 'aaaa1111_bbbb2222', isSubscribe: false };
  const local2 = { id: '15', identity: 'cccc3333_dddd4444', isSubscribe: false };
  const airport = { id: '20', identity: 'eeee5555_ffff6666', isSubscribe: true };

  // 1. Exact identity match + reorder + airport node rejection
  const raw = '12:aaaa1111_bbbb2222,20:eeee5555_ffff6666';
  assert.deepEqual([...resolveCnNodeIds(raw, [local2, airport, local1])], ['12']);

  // 2. Rename only (primary changed, secondary unchanged)
  const renamed = { id: '12', identity: '99990000_bbbb2222', isSubscribe: false };
  assert.deepEqual([...resolveCnNodeIds('12:aaaa1111_bbbb2222', [renamed, local2])], ['12']);

  // 3. Parameter edit only (primary unchanged, secondary changed)
  const edited = { id: '12', identity: 'aaaa1111_88887777', isSubscribe: false };
  assert.deepEqual([...resolveCnNodeIds('12:aaaa1111_bbbb2222', [edited, local2])], ['12']);

  // 4. compact-ids renumbering (id changed 12 -> 3, full identity intact)
  const compacted = { id: '3', identity: 'aaaa1111_bbbb2222', isSubscribe: false };
  assert.deepEqual([...resolveCnNodeIds('12:aaaa1111_bbbb2222', [compacted, local2])], ['3']);

  // 5. Deleted node: NEVER falsely matches a brand-new node reusing the same ID
  const unrelatedSameId = { id: '12', identity: '12345678_87654321', isSubscribe: false };
  assert.deepEqual([...resolveCnNodeIds('12:aaaa1111_bbbb2222', [unrelatedSameId, local2])], []);

  // 6. Duplicate names (shared primary): same-ID tie-breaks cleanly; if ID shifted, ambiguous primary is NOT blindly matched
  const dupA = { id: '12', identity: 'aaaa1111_11111111', isSubscribe: false };
  const dupB = { id: '18', identity: 'aaaa1111_22222222', isSubscribe: false };
  assert.deepEqual([...resolveCnNodeIds('12:aaaa1111_bbbb2222', [dupA, dupB])], ['12']);
  assert.deepEqual([...resolveCnNodeIds('99:aaaa1111_bbbb2222', [dupA, dupB])], []);
});

test('serializeCnNodeSelection outputs only selected local nodes with valid identities', () => {
  const nodes = [
    { id: '2', identity: 'aaaa1111_bbbb2222', isSubscribe: false },
    { id: '3', identity: 'cccc3333_dddd4444', isSubscribe: true },
    { id: '4', identity: 'invalid_no_hex_!', isSubscribe: false },
    { id: '5', identity: 'eeee5555_ffff6666', isSubscribe: false },
  ];
  assert.equal(serializeCnNodeSelection(new Set(['2', '3', '4', '5']), nodes), '2:aaaa1111_bbbb2222,5:eeee5555_ffff6666');
  assert.equal(serializeCnNodeSelection(new Set(), nodes), '');
});

test('Domestic local-node tagging is wired across UI, policy, partial-apply, webtest, hot-reload, and failover', () => {
  const latModal = fs.readFileSync(path.join(websDir, 'src/components/LatencySettingsModal.vue'), 'utf8');
  assert(latModal.includes('标记国内节点') && latModal.includes('标记国内落地节点') && latModal.includes('不支持机场订阅节点'));
  assert(latModal.includes('useModalA11y(() => open.value && !cnPickerOpen.value'));
  assert(latModal.includes('save_cn_nodes('));

  const nodesApp = fs.readFileSync(path.join(websDir, 'src/components/NodesApp.vue'), 'utf8');
  assert(nodesApp.includes('if (n.isPureSocks && !n.isCnNode)'));
  assert(nodesApp.includes('class="fss-ref-pill is-cn"'));

  const fieldsSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_admin_fields.sh'), 'utf8');
  assert(fieldsSh.includes('"ss_basic_cn_nodes"'));

  const partialSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_partial_apply.sh'), 'utf8');
  assert(partialSh.includes('node_card_order|cn_nodes|'));

  const postsaveSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_node_postsave.sh'), 'utf8');
  assert(postsaveSh.includes('fss_cn_nodes_sync_identity_shadows'));
  assert(postsaveSh.includes('fss_cn_nodes_rebind_after_compact'));

  const webtestSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_webtest.sh'), 'utf8');
  assert(webtestSh.includes('fss_cn_nodes_resolve_ids_from_dir'));
  assert(webtestSh.includes('wt_is_cn_node'));

  const managedSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_shunt_managed.sh'), 'utf8');
  assert(managedSh.includes('fss_cn_node_is_marked'));

  const statusSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_status_main.sh'), 'utf8');
  assert(statusSh.includes('! fss_cn_node_is_marked'));
});
