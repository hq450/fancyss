// Shared preview inputs. Keep the exact values for transaction comparisons.
// Presentation metadata and sampling updates never alter a forwarding decision.
const display = new Set([
  'name', 'label', 'icon', 'label_snapshot', 'typeName', 'color', 'selected', 'expanded',
  'latency', 'delay', 'ping', 'speed', 'stats', 'traffic', 'uplink', 'downlink', 'total',
  'webtest', 'trafficStats', 'statsRev', 'telemetry', 'rx', 'tx', 'rxBytes', 'txBytes', 'lastChecked',
  'upload', 'download', 'bytesUp', 'bytesDown', 'cpu', 'connections',
  'uptime', 'memory', 'lastTest', 'lastSeen', 'lastUpdated', 'updated_at', '_updated_at',
]);

export function stable(value) {
  return JSON.stringify(value, (_, v) => v && typeof v === 'object' && !Array.isArray(v)
    ? Object.fromEntries(Object.keys(v).sort().map(k => [k, v[k]])) : v);
}

function operational(row) {
  if (!row) return row;
  return Object.fromEntries(Object.entries(row).filter(([key]) => !display.has(key)));
}

export function nodeEvidence(row) {
  return operational(row);
}

export function planContextKey(ctx) {
  return stable({
    mainMode: ctx.mainMode ?? 7, proxyIpv6: Boolean(ctx.proxyIpv6),
    currentNode: nodeEvidence(ctx.currentNode), nodes: ctx.nodes?.map(nodeEvidence),
    sourceNodes: ctx.sourceNodes?.map(n => [n.id, n.identity]),
    presets: ctx.presets?.map(operational), customPresets: ctx.customPresets?.map(operational),
    limits: ctx.limits, capabilities: operational(ctx.capabilities),
    slots: ctx.slots, occupiedPorts: ctx.occupiedPorts,
    catalogRev: ctx.catalogRev, rulesetRev: ctx.rulesetRev,
  });
}

// Compact, non-authoritative display token for the offline demo. The mock
// still compares the entire submitted body and both contexts at commit.
// A production bridge issues and verifies its own credentials.
export function previewToken(kind, value) {
  const body = stable(value);
  let a = 0x811c9dc5, b = 0x9e3779b9;
  for (let i = 0; i < body.length; i++) {
    const ch = body.charCodeAt(i);
    a = Math.imul(a ^ ch, 0x01000193);
    b = Math.imul(b ^ ch, 0x85ebca6b);
    b ^= b >>> 13;
  }
  return 'mock-' + kind + '-' + (a >>> 0).toString(16).padStart(8, '0') + (b >>> 0).toString(16).padStart(8, '0');
}
