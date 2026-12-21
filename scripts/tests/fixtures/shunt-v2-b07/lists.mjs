// Use the frozen B08 topology and an identical packet stream in the Demo
// and in node-tool. The CLI suite separately asserts the expected verdicts.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { traceTraffic } from '../../../../webs/src/shunt/schema.js';

const fixture = JSON.parse(readFileSync(new URL('blacklist-probe.json', import.meta.url)));
const empty = { whiteDomains: [], whiteCidrs: [], blackDomains: [], blackCidrs: [] };
const nodes = fixture.snapshot.nodes.map(node => ({ ...node, name: 'proxy' + node.id }));
const ctx = { ...fixture.snapshot, nodes, currentNode: nodes[0] };
const queries = fixture.queries.slice();
for (const q of [fixture.queries[1], fixture.queries[5]]) {
  const ipv6 = q.family === 'ipv6';
  const prefix = ipv6 ? '2001:db8:2::/65' : '198.51.100.0/25';
  const outside = ipv6 ? '2001:db8:2:0:8000::' : '198.51.100.128';
  const lists = [
    empty,
    { ...empty, blackDomains: ['domain:other.test'] },
    { ...empty, whiteDomains: ['full:video.example.test'], blackCidrs: [prefix] },
    { ...empty, whiteCidrs: [q.destIp], blackDomains: ['domain:other.test'] },
    { ...empty, blackCidrs: [prefix] },
    { whiteDomains: [], whiteCidrs: [] },
    {},
  ];
  for (const domain of ['video.example.test', 'other.test', 'ok.test', 'x.other.test']) {
    for (const xrayLists of lists) {
      for (const destIp of [q.destIp, outside]) queries.push({ ...q, domain, destIp, xrayLists });
    }
  }
}
const report = {};
for (const policy of ['legacy_before_user_rules', 'after_user_rules']) {
  const snapshot = structuredClone(fixture.snapshot);
  snapshot.profiles.blacklist_policy = policy;
  const result = JSON.parse(execFileSync(process.argv[2], ['shunt-trace', '--stdin'], {
    input: JSON.stringify({ snapshot, queries }), timeout: 30000,
  }));
  assert.equal(result.ok, true);
  assert.equal(result.traces.length, queries.length);
  for (const [index, q] of queries.entries()) {
    const ui = traceTraffic(snapshot.profiles, q, ctx);
    const zig = result.traces[index];
    const tag = ui.outboundLabel.includes('直连') ? 'direct' : ui.outboundLabel.match(/proxy\d+/)?.[0];
    assert.deepEqual([tag, ui.ruleId || '', ui.certainty],
      [zig.outboundTag, zig.ruleId, zig.certainty], policy + ' #' + index);
  }
  report[policy] = queries.length;
}
process.stdout.write(JSON.stringify(report));
