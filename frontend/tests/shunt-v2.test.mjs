#!/usr/bin/env node
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  buildOrderedOutbounds,
  formatBytes,
  isValidIpv4OrCidr,
  isValidMac,
  isValidPortExpr,
  traceTraffic,
} from '../src/shunt/schema.js';
import { createMockBridge } from '../src/shunt/bridge.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '../..');

const bridge = createMockBridge();
const profiles = await bridge.loadProfiles();
const nodes = bridge.getNodes();
const cur = bridge.getCurrentNode();
const presets = bridge.getPresets();

// 1. Default outbound sort order: direct -> block -> main -> proxy nodes
const remOut = buildOrderedOutbounds(
  [
    { id: 'r1', enabled: true, target: { kind: 'node', node_id: '3' } },
    { id: 'r2', enabled: true, target: { kind: 'block' } },
    { id: 'r3', enabled: true, target: { kind: 'direct' } },
  ],
  { kind: 'main' },
  [],
  nodes,
  cur
);
assert.deepEqual(remOut.map((o) => o.key), ['direct', 'block', 'main', 'node:3']);

// 2. User custom outbound_order is preserved across renders
const customOut = buildOrderedOutbounds(
  [
    { id: 'r1', enabled: true, target: { kind: 'node', node_id: '3' } },
    { id: 'r2', enabled: true, target: { kind: 'block' } },
    { id: 'r3', enabled: true, target: { kind: 'direct' } },
  ],
  { kind: 'main' },
  ['node:3', 'direct', 'main', 'block'],
  nodes,
  cur
);
assert.deepEqual(customOut.map((o) => o.key), ['node:3', 'direct', 'main', 'block']);

// 3. Kernel-direct cards take priority above Xray cards
const tIoT = traceTraffic(
  profiles,
  { ip: '192.168.3.120', mac: '64:90:C1:DD:EE:FF', domain: 'chatgpt.com', network: 'tcp', port: 443 },
  { mainMode: 7, presets, nodes, currentNode: cur }
);
assert.equal(tIoT.cardId, 'kc_iot');
assert.equal(tIoT.cardType, 'kernel');

// 4. Active Xray rule hits target; paused rule is skipped and falls through to card catch-all
const tPcAi = traceTraffic(
  profiles,
  { ip: '192.168.3.10', domain: 'chatgpt.com', network: 'tcp', port: 443 },
  { mainMode: 7, presets, nodes, currentNode: cur }
);
assert.equal(tPcAi.cardId, 'xc_pc');
assert.equal(tPcAi.ruleId, 'r_pc_ai');

const tPcBt = traceTraffic(
  profiles,
  { ip: '192.168.3.10', protocol: 'bittorrent', network: 'tcp', port: 6881 },
  { mainMode: 7, presets, nodes, currentNode: cur }
);
assert.equal(tPcBt.cardId, 'xc_pc');
assert.equal(tPcBt.ruleId, '__default__');

const tNasBt = traceTraffic(
  profiles,
  { ip: '192.168.3.88', protocol: 'bittorrent', network: 'tcp', port: 6881 },
  { mainMode: 7, presets, nodes, currentNode: cur }
);
assert.equal(tNasBt.cardId, 'xc_nas');
assert.equal(tNasBt.ruleId, 'r_nas_bt');

// 5. Non-shunt modes skip Xray cards completely
const tMode2 = traceTraffic(
  profiles,
  { ip: '192.168.3.10', domain: 'chatgpt.com', network: 'tcp', port: 443 },
  { mainMode: 2, presets, nodes, currentNode: cur }
);
assert.equal(tMode2.cardId, 'default_kernel');
assert.equal(tMode2.cardType, 'kernel');

// 6. Strict validators & byte formatter
assert.equal(isValidIpv4OrCidr('192.168.3.22'), true);
assert.equal(isValidIpv4OrCidr('192.168.3.0/24'), true);
assert.equal(isValidIpv4OrCidr('192.168.3.0/0'), false);
assert.equal(isValidIpv4OrCidr('01.2.3.4'), false);
assert.equal(isValidMac('AA:BB:CC:DD:EE:FF'), true);
assert.equal(isValidMac('ZZ:BB:CC:DD:EE:FF'), false);
assert.equal(isValidPortExpr('80,443,50000-65535'), true);
assert.equal(isValidPortExpr('70000'), false);
assert.equal(formatBytes(0), '0 B');
assert.equal(formatBytes(1536), '1.50 KB');

// 7. Compiled production bundle integrity
const jsPath = path.join(repoRoot, 'fancyss/res/app/shunt-v2.js');
const cssPath = path.join(repoRoot, 'fancyss/res/app/shunt-v2.css');
const jsText = fs.readFileSync(jsPath, 'utf8');
const cssText = fs.readFileSync(cssPath, 'utf8');
assert.ok(jsText.includes('FssShuntV2'), 'Built IIFE must expose FssShuntV2');
assert.ok(cssText.includes('.fss-adv-shunt'), 'Built CSS must scope under .fss-adv-shunt');
assert.ok(cssText.includes('@container'), 'Built CSS must preserve narrow-container 3-column flow');

console.log('PASS: shunt-v2 frontend schema, tracer, and bundle checks passed');
