import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { parseClashRuleSnippet, parseClashProxyGroups } from '../src/shunt/clash-import.js';
import { createMockBridge } from '../src/shunt/bridge.js';
import { useShuntStore } from '../src/shared/useShuntStore.js';
import { createNodeGroup } from '../src/shunt/schema.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(__dirname, '..');

test('parseClashRuleSnippet handles payload:, rules:, bare domains, CIDRs, regex and skipped directives', () => {
  const sample = `
# Clash rule-provider sample
payload:
  - DOMAIN,api.openai.com
  - DOMAIN-SUFFIX,openai.com
  - DOMAIN-KEYWORD,anthropic
  - DOMAIN-REGEX,(?i)^(?:cdn|edge)\\.claude\\.ai$
  - '+.chatgpt.com'
  - '.perplexity.ai'
  - gemini.google.com
  - IP-CIDR,104.18.0.0/16,no-resolve
  - IP-CIDR6,2606:4700::/32,no-resolve
  - 1.1.1.0/24
  - domain:openai.com # duplicate after normalization
  - PROCESS-NAME,chrome.exe
  - GEOIP,US
`;
  const res = parseClashRuleSnippet(sample);
  assert.deepEqual(res.domains, [
    'full:api.openai.com',
    'domain:openai.com',
    'keyword:anthropic',
    'regexp:^(cdn|edge)\\.claude\\.ai$',
    'domain:chatgpt.com',
    'domain:perplexity.ai',
    'full:gemini.google.com',
  ]);
  assert.deepEqual(res.ips, [
    '104.18.0.0/16',
    '2606:4700::/32',
    '1.1.1.0/24',
  ]);
  assert.equal(res.skipped.length, 2);
  assert.match(res.skipped[0].reason, /PROCESS-NAME/);
  assert.match(res.skipped[1].reason, /GEOIP/);
});

test('parseClashRuleSnippet stops cleanly when another YAML top-level section begins', () => {
  const sample = `
rules:
  - DOMAIN-SUFFIX,github.com,PROXY
  - IP-CIDR,140.82.112.0/20,PROXY,no-resolve
proxy-groups:
  - name: Auto
    type: url-test
`;
  const res = parseClashRuleSnippet(sample);
  assert.deepEqual(res.domains, ['domain:github.com']);
  assert.deepEqual(res.ips, ['140.82.112.0/20']);
  assert.equal(res.skipped.length, 0);
});

test('parseClashProxyGroups parses block & flow YAML, normalizes regex, and evaluates local matches', () => {
  const mockNodes = [
    { id: '1', identity: 'id_hk1', name: '🇭🇰 香港 BGP 01', type: 4, group: 'SubA' },
    { id: '2', identity: 'id_hk2', name: '🇭🇰 香港 IEPL 02 (2x倍率)', type: 8, group: 'SubA' },
    { id: '3', identity: 'id_sg1', name: '🇸🇬 新加坡 流媒体 01', type: 4, group: 'SubA' },
    { id: '4', identity: 'id_jp1', name: '🇯🇵 日本 东京 01', type: 5, group: 'SubA' },
    { id: '5', identity: 'id_us1', name: '🇺🇸 美国 洛杉矶 01', type: 9, group: 'SubB' },
  ];
  const yaml = `
proxy-groups:
  - name: 香港自动
    type: url-test
    include-all: true
    filter: '(?i)(?:香港|HK)'
    exclude-filter: '倍率|到期'
    url: https://cp.cloudflare.com/generate_204
    interval: 120
    timeout: 4000
  - name: 影音容灾
    type: fallback
    proxies:
      - 🇸🇬 新加坡 流媒体 01
      - 🇯🇵 日本 东京 01
      - DIRECT
      - 香港自动
      - 不存在的节点
  - { name: 全球均衡, type: load-balance, include-all: true, filter: '新加坡|日本|美国' }
  - name: 手动选择
    type: select
    proxies: [🇺🇸 美国 洛杉矶 01]
  - name: 链路中继
    type: relay
    proxies: [🇭🇰 香港 BGP 01, 🇯🇵 日本 东京 01]
`;
  const res = parseClashProxyGroups(yaml, mockNodes);
  assert.equal(res.groups.length, 4);
  assert.equal(res.skipped.length, 1);
  assert.equal(res.skipped[0].name, '链路中继');

  // 1. url-test -> least_ping dynamic with (?i) & (?:...) normalized
  const g0 = res.groups[0];
  assert.equal(g0.group.strategy, 'least_ping');
  assert.equal(g0.group.source_mode, 'dynamic');
  assert.equal(g0.group.selector.include_regex, '(香港|HK)');
  assert.equal(g0.group.selector.exclude_regex, '倍率|到期');
  assert.equal(g0.group.probe.url, 'https://cp.cloudflare.com/generate_204');
  assert.equal(g0.group.probe.interval_sec, 120);
  assert.equal(g0.group.probe.timeout_ms, 4000);
  assert.equal(g0.matchedCount, 1); // excludes 2x 倍率

  // 2. fallback -> failover manual with concrete node match & pseudo/group skip
  const g1 = res.groups[1];
  assert.equal(g1.group.strategy, 'failover');
  assert.equal(g1.group.source_mode, 'manual');
  assert.deepEqual(g1.group.members.map((m) => m.node_id), ['3', '4']);
  assert.equal(g1.matchedCount, 2);
  assert.ok(g1.notes.some((n) => n.includes('1 个列表节点')));

  // 3. flow object load-balance -> round_robin dynamic
  const g2 = res.groups[2];
  assert.equal(g2.group.strategy, 'round_robin');
  assert.equal(g2.group.source_mode, 'dynamic');
  assert.equal(g2.matchedCount, 3);

  // 4. select -> failover with mapping note
  const g3 = res.groups[3];
  assert.equal(g3.group.strategy, 'failover');
  assert.equal(g3.group.source_mode, 'manual');
  assert.equal(g3.matchedCount, 1);
  assert.ok(g3.notes.some((n) => n.includes('select')));
});

test('useShuntStore syncs nodesHost snapshot, live latencies, reference badges, and cross-tab group drafts', async () => {
  const bridge = createMockBridge();
  const store = useShuntStore(bridge, false);
  const detach = store.attach();
  try {
    await new Promise((r) => setTimeout(r, 30));
    store.syncNodesHost();
    assert.ok(store.nodesHostSnapshot.value);
    assert.ok(store.nodesHostSnapshot.value.sections.length >= 1);

    // Reference map reflects current main node & shunt rules
    assert.ok(store.nodeReferenceMap.value.size >= 1);

    // Cross-tab draft handoff: NodesApp -> NodeGroupsApp
    const draft = createNodeGroup({ id: '', name: '跨页建组测试', strategy: 'least_load', source_mode: 'manual', members: [{ node_id: '1', identity: 'id_us_1', label_snapshot: 'US 01' }] });
    store.openGroupCreatorWithDraft(draft);
    assert.equal(store.pendingGroupDraft.value?.name, '跨页建组测试');
    const consumed = store.consumePendingGroupDraft();
    assert.equal(consumed?.name, '跨页建组测试');
    assert.equal(store.pendingGroupDraft.value, null);

    // Mock nodesHost actions mutate snapshot & propagate latencies
    bridge.nodesHost.selectNode('2');
    assert.equal(store.nodesHostSnapshot.value.selectedId, '2');
    bridge.nodesHost.cancelSelection();
    assert.equal(store.nodesHostSnapshot.value.selectedId, store.nodesHostSnapshot.value.runningId);
  } finally {
    detach();
  }
});

test('Phase 3 SFCs and entries preserve static structural & host invariants', () => {
  const nodesSfc = fs.readFileSync(path.join(root, 'src/components/NodesApp.vue'), 'utf8');
  const groupsSfc = fs.readFileSync(path.join(root, 'src/components/NodeGroupsApp.vue'), 'utf8');
  const presetSfc = fs.readFileSync(path.join(root, 'src/components/PresetManager.vue'), 'utf8');
  const entryJs = fs.readFileSync(path.join(root, 'src/entries/shunt-v2.js'), 'utf8');
  const tokensCss = fs.readFileSync(path.join(root, 'src/styles/tokens.css'), 'utf8');

  assert.match(nodesSfc, /openGroupCreatorWithDraft/);
  assert.match(nodesSfc, /isNodeEligibleForGroup\(n,\s*capabilities\.value\)/);
  assert.doesNotMatch(nodesSfc, /isNodeEligibleForGroup\([^)]+\)\.ok/);
  assert.match(nodesSfc, /fmt\.level/);
  assert.match(groupsSfc, /pendingGroupDraft/);
  assert.match(groupsSfc, /parseClashProxyGroups/);
  assert.match(presetSfc, /parseClashRuleSnippet/);
  assert.match(entryJs, /export function mountNodes/);
  assert.match(entryJs, /export const unmountNodes/);
  assert.match(tokensCss, /#fss_nodes_v2/);
});
