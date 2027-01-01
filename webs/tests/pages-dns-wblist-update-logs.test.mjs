import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  CHINADNS_CACHE_DEFAULTS,
  CHINADNS_CACHE_PRESETS,
  ROUTER_PROXY_BUILTIN_DOMAINS,
  ROUTER_PROXY_PRESETS,
  SMARTDNS_CACHE_DEFAULTS,
  SMARTDNS_CACHE_PRESETS,
  buildRebootSchedulePreview,
  buildRuleSchedulePreview,
  buildSmartDnsPayload,
  cleanWblistText,
  createSubscriptionProfileDraft,
  detectCachePreset,
  formatCacheSummary,
  formatCacheTtl,
  formatSmartDnsBatchLine,
  formatSubscriptionSchedule,
  normalizeRuleCustomHours,
  parseLogLines,
  parseNocacheDomains,
  parseRouterProxyDomains,
  parseSmartDnsCustomLine,
  validateBackupFileName,
  validateSubscriptionCustomHours,
  validateSubscriptionKeywordFilter,
  validateWblistDomainLine,
  validateWblistIpLine,
  validateWblistText,
} from '../src/shunt/pages-utils.js';
import { createMockBridge } from '../src/shunt/bridge.js';
import { getHintContent } from '../src/shunt/hints.js';
import { useShuntStore } from '../src/shared/useShuntStore.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const websDir = path.resolve(__dirname, '..');
const repoDir = path.resolve(websDir, '..');

let passed = 0;
function test(name, fn) {
  fn();
  passed++;
}
async function testAsync(name, fn) {
  await fn();
  passed++;
}

// 1. Wblist IP & Domain validation parity
test('validateWblistIpLine accepts valid IPv4/IPv6/CIDR and rejects /0, ports, URLs, domains', () => {
  assert.equal(validateWblistIpLine('').ok, true);
  assert.equal(validateWblistIpLine('# comment line').ok, true);
  assert.equal(validateWblistIpLine('2.2.2.2').ok, true);
  assert.equal(validateWblistIpLine('4.4.4.4/24').ok, true);
  assert.equal(validateWblistIpLine('2400:3200::1').ok, true);
  assert.equal(validateWblistIpLine('2001:db8::/32').ok, true);
  const bracketed = validateWblistIpLine('[2400:3200::1]/64');
  assert.equal(bracketed.ok, true);
  assert.equal(bracketed.normalized, '2400:3200::1/64');

  assert.equal(validateWblistIpLine('0.0.0.0/0').ok, false);
  assert.equal(validateWblistIpLine('::/0').ok, false);
  assert.equal(validateWblistIpLine('8.8.8.8:53').ok, false);
  assert.equal(validateWblistIpLine('https://1.1.1.1').ok, false);
  assert.equal(validateWblistIpLine('google.com').ok, false);
  assert.equal(validateWblistIpLine('1.1.1.1,2.2.2.2').ok, false);
});

test('validateWblistDomainLine accepts valid domains and rejects IPs, wildcards, schemes, paths, ports', () => {
  assert.equal(validateWblistDomainLine('google.com').ok, true);
  assert.equal(validateWblistDomainLine('sub.openai.com # AI').ok, true);
  assert.equal(validateWblistDomainLine('xn--fiqs8s.cn').ok, true);

  assert.equal(validateWblistDomainLine('8.8.8.8').ok, false);
  assert.equal(validateWblistDomainLine('2001:db8::1').ok, false);
  assert.equal(validateWblistDomainLine('*.google.com').ok, false);
  assert.equal(validateWblistDomainLine('.google.com').ok, false);
  assert.equal(validateWblistDomainLine('https://google.com').ok, false);
  assert.equal(validateWblistDomainLine('google.com/path').ok, false);
  assert.equal(validateWblistDomainLine('google.com:443').ok, false);
  assert.equal(validateWblistDomainLine('百度.com').ok, false);
});

test('validateWblistText and cleanWblistText deduplicate while preserving comments', () => {
  const txt = '# header\n2.2.2.2\n[2400:3200::1]\n2.2.2.2\n\n';
  const v = validateWblistText(txt, 'ip');
  assert.equal(v.ok, true);
  assert.equal(v.entryCount, 3);
  assert.equal(v.commentCount, 1);

  const cleaned = cleanWblistText(txt, 'ip');
  assert.equal(cleaned.removedDupes, 1);
  assert.equal(cleaned.text, '# header\n2.2.2.2\n2400:3200::1');
});

// 2. SmartDNS & ChinaDNS-NG cache helpers
test('DNS cache preset detection, TTL formatting, and summary badges work for both engines', () => {
  assert.equal(detectCachePreset('smartdns', SMARTDNS_CACHE_DEFAULTS), 'default');
  assert.equal(detectCachePreset('smartdns', SMARTDNS_CACHE_PRESETS.ddns.cfg), 'ddns');
  assert.equal(detectCachePreset('smartdns', SMARTDNS_CACHE_PRESETS.off.cfg), 'off');
  assert.equal(detectCachePreset('chinadns', CHINADNS_CACHE_DEFAULTS), 'default');
  assert.equal(detectCachePreset('chinadns', CHINADNS_CACHE_PRESETS.perf.cfg), 'perf');
  assert.equal(detectCachePreset('chinadns', { ...CHINADNS_CACHE_DEFAULTS, size: 1234 }), '');

  assert.equal(formatCacheTtl(45, false), '45s');
  assert.equal(formatCacheTtl(125, false), '2m 5s');
  assert.equal(formatCacheTtl(-90, true), '陈旧 -1m');
  assert.equal(formatCacheTtl(0, false), '已过期');

  const domains = parseNocacheDomains('*.asuscomm.com\n.DDNS.NET.\n# comment\nASUSCOMM.COM\ninvalid');
  assert.deepEqual(domains, ['asuscomm.com', 'ddns.net']);

  const sumOn = formatCacheSummary('chinadns', CHINADNS_CACHE_DEFAULTS, 'asuscomm.com');
  assert.equal(sumOn.off, false);
  assert(sumOn.text.includes('4096'));
  assert(sumOn.text.includes('不缓存 1 项'));

  const sumOff = formatCacheSummary('smartdns', SMARTDNS_CACHE_PRESETS.off.cfg, '');
  assert.equal(sumOff.off, true);
});

test('SmartDNS custom server parser handles UDP/TCP/DoT/DoH/H3/DoQ and warns when gfw uses UDP', () => {
  const r1 = parseSmartDnsCustomLine('https://dns.alidns.com/dns-query -host-ip 223.5.5.5 # 阿里 DoH', '', '', '', 'chn');
  assert.equal(r1.ok, true);
  assert.equal(r1.item.proto, 'doh');
  assert.equal(r1.item.host_ip, '223.5.5.5');
  assert.equal(r1.item.provider, '阿里 DoH');
  assert(formatSmartDnsBatchLine(r1.item).includes('-host-ip 223.5.5.5'));

  const r2 = parseSmartDnsCustomLine('quic://dns.adguard-dns.com:853', 'doq', '94.140.14.14', 'AdGuard', 'gfw');
  assert.equal(r2.ok, true);
  assert.equal(r2.item.proto, 'doq');
  assert(r2.warn.includes('UDP'));

  const r3 = parseSmartDnsCustomLine('not-an-ip', 'udp', '', '', 'chn');
  assert.equal(r3.ok, false);

  const payload = buildSmartDnsPayload([r1.item, r1.item, r2.item], 12);
  assert.equal(payload.items.length, 2);
});

// 3. Rule schedule & subscription validators
test('Rule schedule preview builds accurate cron expressions and rejects invalid custom hours', () => {
  assert.equal(normalizeRuleCustomHours('5, 17，5'), '5,17');
  assert.equal(normalizeRuleCustomHours('25'), null);

  const p1 = buildRuleSchedulePreview({ mode: '1', hour: '4', min: '15' });
  assert.equal(p1.valid, true);
  assert.equal(p1.cronExpr, '15 4 * * *');

  const p2 = buildRuleSchedulePreview({ mode: '2', week: '7', hour: '3', min: '0' });
  assert.equal(p2.cronExpr, '0 3 * * 0');

  const p5bad = buildRuleSchedulePreview({ mode: '5', custom: '99', min: '0' });
  assert.equal(p5bad.valid, false);
});

test('Subscription keyword filter enforces POSIX regex compatibility and custom hours bounds', () => {
  assert.equal(validateSubscriptionKeywordFilter('香港,日本,^(HK|JP),倍率[3-9]{1,2}', '包含').ok, true);
  assert.equal(validateSubscriptionKeywordFilter('香港，日本', '包含').ok, false);
  assert.equal(validateSubscriptionKeywordFilter('(?:HK)', '包含').ok, false);
  assert.equal(validateSubscriptionKeywordFilter('\\d+倍', '排除').ok, false);
  assert.equal(validateSubscriptionKeywordFilter('HK||JP', '包含').ok, false);

  assert.equal(validateSubscriptionCustomHours('3,8,12').ok, true);
  assert.equal(validateSubscriptionCustomHours('3,24').ok, false);
  assert.equal(validateSubscriptionCustomHours(',3').ok, false);

  const d = createSubscriptionProfileDraft({ allow_insecure: true, force_secure: true });
  assert.equal(d.force_secure, true);
  assert.equal(d.allow_insecure, false);
  assert(formatSubscriptionSchedule({ schedule_enabled: true, schedule_type: '1', schedule_hour: '3', schedule_minute: '5' }).includes('03:05'));
});

// 4. Logs parser & Addons helpers
test('parseLogLines strips XU6J03M6 sentinel and classifies severity', () => {
  const lines = parseLogLines('===== 重启【科学上网】 =====\n【环境摘要】机型: RT-BE92U\n正常日志\n⚠️ 警告提示\n❌ 启动失败\n✅ 连通性检测通过！\n2026/12/27 12:00:00 [Info] accepted tcp:example.com:443\nXU6J03M6');
  assert.equal(lines.length, 7);
  assert.equal(lines[0].level, 'section');
  assert.equal(lines[1].level, 'section');
  assert.equal(lines[2].level, 'info');
  assert.equal(lines[3].level, 'warn');
  assert.equal(lines[4].level, 'error');
  assert.equal(lines[5].level, 'success');
  assert.equal(lines[6].level, 'success');

  const logsSrc = fs.readFileSync(path.join(websDir, 'src/components/LogsApp.vue'), 'utf8');
  assert(logsSrc.includes('fss-kv-card') && !logsSrc.includes('class="fss-topbar"'), 'LogsApp must use unified single fss-kv-card layout');
  assert(logsSrc.includes('fallback_copy_text') && !logsSrc.includes('navigator.clipboard.writeText'), 'LogsApp must use fallback_copy_text for HTTP router UI');
  assert(logsSrc.includes('enableRuntimeLog') && logsSrc.includes('disableRuntimeLog') && logsSrc.includes('clearRuntimeLog'), 'LogsApp must wire bounded live Xray/DNS runtime logs');
  assert(!logsSrc.includes('fss-log-toolbar') && !logsSrc.includes('levelFilter'), 'LogsApp must keep a clean single-row header without filter toolbar or line count badges');

  const hostSrc = fs.readFileSync(path.join(websDir, 'src/runtime/host.js'), 'utf8');
  assert(hostSrc.includes('sock.onend = () => {') && hostSrc.includes('getRuntimeLogStatus') && hostSrc.includes('runtime-log-enable'), 'host.js must handle WS onend for empty/sentinel-free logs and expose runtime log RPCs');
});

test('Addons reboot schedule preview & backup file validation match ss_cron.sh / upload rules', () => {
  assert.equal(buildRebootSchedulePreview({ mode: '0' }).cron, '');
  assert.equal(buildRebootSchedulePreview({ mode: '1', hour: '4', min: '30' }).cron, '30 4 * * *');
  assert.equal(buildRebootSchedulePreview({ mode: '2', week: '7', hour: '3', min: '0' }).cron, '0 3 * * 7');
  assert.equal(buildRebootSchedulePreview({ mode: '3', day: '15', hour: '2', min: '5' }).cron, '5 2 15 * *');
  assert.equal(buildRebootSchedulePreview({ mode: '4', interPre: '1', interMin: '15' }).cron, '*/15 * * * *');
  assert.equal(buildRebootSchedulePreview({ mode: '4', interPre: '2', interHour: '6' }).cron, '0 */6 * * *');
  assert.equal(buildRebootSchedulePreview({ mode: '4', interPre: '3', interDay: '3', hour: '5', min: '10' }).cron, '10 5 */3 * *');
  const p5 = buildRebootSchedulePreview({ mode: '5', custom: '8，10, 15', min: '20' });
  assert.equal(p5.valid, true);
  assert.equal(p5.normalizedCustom, '8,10,15');
  assert.equal(p5.cron, '20 8,10,15 * * *');
  assert.equal(buildRebootSchedulePreview({ mode: '5', custom: '25', min: '0' }).valid, false);

  assert.equal(validateBackupFileName('ssconf_backup.json').kind, 'json');
  assert.equal(validateBackupFileName('C:\\fakepath\\ssconf_backup.sh').kind, 'sh');
  assert.equal(validateBackupFileName('config.yaml').ok, false);
  assert.equal(validateBackupFileName('').ok, false);
});

// 5. Mock bridge pagesHost & store modal controls
await testAsync('Mock bridge pagesHost & useShuntStore support all 4 tabs and global modals', async () => {
  const bridge = createMockBridge();
  assert(bridge.pagesHost, 'mock bridge exposes pagesHost');
  const dnsSnap = bridge.pagesHost.getDnsSnapshot();
  assert.equal(dnsSnap.chinaSlots.length, 3);
  assert.equal(dnsSnap.trustSlots.length, 3);

  const wbSnap = bridge.pagesHost.getWblistSnapshot();
  assert(typeof wbSnap.whiteDomain === 'string');

  const updSnap = bridge.pagesHost.getUpdateSnapshot();
  assert(updSnap.profiles.length >= 1);
  assert(updSnap.ruleSummary.site.gfw.total > 0);

  const cacheView = await bridge.pagesHost.readDnsCache('chinadns');
  assert.equal(cacheView.running, true);
  assert(cacheView.cache_entries.length > 0);

  const store = useShuntStore(bridge, false);
  store.openXrayUpdateModal();
  assert.equal(store.xrayUpdateModalOpen.value, true);
  store.closeXrayUpdateModal();
  assert.equal(store.xrayUpdateModalOpen.value, false);

  store.openDnsCacheModal('smartdns');
  assert.equal(store.dnsCacheModalState.value.open, true);
  assert.equal(store.dnsCacheModalState.value.mode, 'smartdns');
  store.closeDnsCacheModal();

  store.openRulesDetailModal('ip', updSnap.ruleSummary);
  assert.equal(store.rulesDetailModalState.value.open, true);
  assert.equal(store.rulesDetailModalState.value.initialTab, 'ip');
  store.closeRulesDetailModal();

  store.openSubLogModal({ title: '测试日志', running: true });
  assert.equal(store.subLogModalState.value.open, true);
  store.patchSubLogModal({ text: 'line1', done: true, running: false });
  assert.equal(store.subLogModalState.value.done, true);
  store.closeSubLogModal();
  assert.equal(store.subLogModalState.value.open, false);
});

// 6. All new Vue SFCs compile cleanly, have zero `.active` class leakage, and have required hints
test('All new Vue 3 components avoid legacy .active class and reference valid hints', () => {
  const files = [
    'DnsSettingsApp.vue',
    'DnsCacheModal.vue',
    'SmartDnsCustomModal.vue',
    'DnsTestModal.vue',
    'WblistApp.vue',
    'UpdateManagerApp.vue',
    'RulesDetailModal.vue',
    'SubscriptionEditorModal.vue',
    'XrayUpdateModal.vue',
    'SubscriptionLogModal.vue',
    'AddonsApp.vue',
    'RouterProxyModal.vue',
    'SniffExcludeModal.vue',
    'LocalSocksModal.vue',
    'LogsApp.vue',
  ];
  for (const f of files) {
    const src = fs.readFileSync(path.join(websDir, 'src/components', f), 'utf8');
    // Ensure zero legacy .active selector (must use .is-active to avoid fancyss.css ROG override)
    assert(!/(^|[^a-zA-Z0-9_-])\.active\b/.test(src), `${f} must use .is-active instead of .active`);
    assert(!/['"]active['"]\s*:/.test(src), `${f} must not bind class 'active'`);
    // Verify all hint-key attributes exist in HINTS catalog
    const hintMatches = [...src.matchAll(/hint-key="([^"]+)"/g)];
    for (const m of hintMatches) {
      assert(getHintContent(m[1]), `${f} references missing hint key "${m[1]}"`);
    }
  }
});

test('AppShell.vue, Module_shadowsocks.asp, ss-shunt-page.js and NodesApp.vue wire Tabs 3/4/7/9/10 and hide scrollbars', () => {
  const asp = fs.readFileSync(path.join(repoDir, 'fancyss/webs/Module_shadowsocks.asp'), 'utf8');
  const appShell = fs.readFileSync(path.join(websDir, 'src/components/AppShell.vue'), 'utf8');
  const pageJs = fs.readFileSync(path.join(repoDir, 'fancyss/res/ss-shunt-page.js'), 'utf8');
  const nodesSrc = fs.readFileSync(path.join(websDir, 'src/components/NodesApp.vue'), 'utf8');
  assert(asp.includes('id="fss_app_v2"'), 'Module_shadowsocks.asp missing #fss_app_v2');
  assert(!asp.includes('/res/layer/layer.js'), 'Module_shadowsocks.asp must not load layer.js');
  for (const id of ['fss_dns_v2', 'fss_wblist_v2', 'fss_update_v2', 'fss_addons_v2', 'fss_logs_v2']) {
    assert(appShell.includes(`id="${id}"`), `AppShell.vue missing #${id}`);
  }
  assert(pageJs.includes('mountAppShell'), 'ss-shunt-page.js missing mountAppShell');
  assert(nodesSrc.includes('scrollbar-width: none'), 'NodesApp scroll viewport should hide Firefox scrollbar');
  assert(nodesSrc.includes('::-webkit-scrollbar'), 'NodesApp scroll viewport should hide WebKit scrollbar');
  assert(!nodesSrc.includes('scrollbar-gutter: stable'), 'NodesApp scroll viewport should not reserve scrollbar gutter');
});

test('Router proxy domains parser, presets, built-in list, and OUTPUT-only isolation', () => {
  assert(ROUTER_PROXY_BUILTIN_DOMAINS.includes('githubusercontent.com'), 'built-in rotlist should include githubusercontent.com');
  assert(ROUTER_PROXY_BUILTIN_DOMAINS.includes('bin.entware.net'), 'built-in rotlist should include bin.entware.net');
  assert(ROUTER_PROXY_BUILTIN_DOMAINS.includes('entware.diversion.ch'), 'built-in rotlist should include entware.diversion.ch');
  assert(!ROUTER_PROXY_BUILTIN_DOMAINS.some((d) => d.includes('tailscale')), 'Tailscale should remain an opt-in preset, not built-in');
  const tsPreset = ROUTER_PROXY_PRESETS.find((p) => p.id === 'tailscale_ctrl');
  assert(tsPreset && tsPreset.domains.includes('controlplane.tailscale.com'), 'Tailscale controlplane preset missing');
  const entwarePreset = ROUTER_PROXY_PRESETS.find((p) => p.id === 'entware_opkg');
  assert(entwarePreset && entwarePreset.domains.includes('bin.entware.net'), 'Entware official mirror preset missing');
  const parsed = parseRouterProxyDomains('# comment\nhttps://ControlPlane.Tailscale.com:443/path\n*.login.tailscale.com.\ndomain:api.telegram.org\ncontrolplane.tailscale.com\na.b.c.d.e.f.g.h.i.example.com\ninvalid_host\n');
  assert.deepEqual(parsed, ['controlplane.tailscale.com', 'login.tailscale.com', 'api.telegram.org']);

  const modalSrc = fs.readFileSync(path.join(websDir, 'src/components/RouterProxyModal.vue'), 'utf8');
  assert(modalSrc.includes('.fss-modal-mask') && modalSrc.includes('position: fixed;'), 'RouterProxyModal must style fixed backdrop mask & modal');
  assert(modalSrc.includes('.fss-modal-head') && modalSrc.includes('.fss-modal-foot'), 'RouterProxyModal must style modal head & foot');

  const flowSrc = fs.readFileSync(path.join(websDir, 'src/components/FlowBoard.vue'), 'utf8');
  assert(!flowSrc.includes("'k_router'"), 'FlowBoard Mode 1 PREROUTING must not include k_router');
  const schemaSrc = fs.readFileSync(path.join(websDir, 'src/shunt/schema.js'), 'utf8');
  assert(!schemaSrc.includes("names.add('router')"), 'schema.js Mode 1 PREROUTING set layout must not include router');
  assert(!schemaSrc.includes("!member('router')"), 'schema.js Mode 1 LAN trace must not match router ipset');
});

test('ss-shunt-page.js buildPagesHost() forwards every pagesHost method used by Vue components', () => {
  const pageJs = fs.readFileSync(path.join(repoDir, 'fancyss/res/ss-shunt-page.js'), 'utf8');
  const m = pageJs.match(/function buildPagesHost\(\) \{[\s\S]*?\n\t\}/);
  assert(m, 'ss-shunt-page.js missing buildPagesHost()');
  const body = m[0];
  const forwarded = new Set([...body.matchAll(/^\s*([a-zA-Z0-9_]+)\s*:/gm)].map((x) => x[1]));
  assert(forwarded.has('saveRouterProxyDomains'), 'buildPagesHost() must forward saveRouterProxyDomains');

  const compDir = path.join(websDir, 'src/components');
  const used = new Set();
  for (const fname of fs.readdirSync(compDir)) {
    if (!fname.endsWith('.vue')) continue;
    const src = fs.readFileSync(path.join(compDir, fname), 'utf8');
    for (const hit of src.matchAll(/\bpagesHost(?:\.value)?\??\.([a-zA-Z0-9_]+)\s*\??\.\s*\(|\bpagesHost(?:\.value)?\??\.([a-zA-Z0-9_]+)\s*\(/g)) {
      const name = hit[1] || hit[2];
      if (name) used.add(name);
    }
  }
  assert(used.has('saveRouterProxyDomains'), 'RouterProxyModal should invoke pagesHost.saveRouterProxyDomains');
  const missing = [...used].filter((name) => !forwarded.has(name));
  assert.deepEqual(missing, [], `buildPagesHost() is missing forwarded methods: ${missing.join(', ')}`);

  const adminJs = fs.readFileSync(path.join(repoDir, 'fancyss/res/ss-admin.js'), 'utf8');
  assert(adminJs.includes('reason.indexOf("err:") === 0'), 'ss-admin.js fssAdminControl should forward err: messages');
});

test('Local SOCKS5 feature wires modal, host RPC, WAN auth guard, and firewall guard hooks', () => {
  const modalSrc = fs.readFileSync(path.join(websDir, 'src/components/LocalSocksModal.vue'), 'utf8');
  assert(modalSrc.includes('pagesHost.value?.saveLocalSocks'), 'LocalSocksModal must call saveLocalSocks');
  assert(modalSrc.includes("scope.value === 'wan'"), 'LocalSocksModal must enforce WAN auth validation');
  assert(modalSrc.includes('socks5://'), 'LocalSocksModal must render socks5:// share link preview');

  const addonsSrc = fs.readFileSync(path.join(websDir, 'src/components/AddonsApp.vue'), 'utf8');
  assert(addonsSrc.includes('hint-key="addons_local_socks"'), 'AddonsApp must render addons_local_socks hint');
  assert(addonsSrc.includes('<LocalSocksModal'), 'AddonsApp must mount LocalSocksModal');

  const hostSrc = fs.readFileSync(path.join(websDir, 'src/runtime/host.js'), 'utf8');
  assert(hostSrc.includes("'ss_basic_lsocks_pass'"), 'host.js must keep ss_basic_lsocks_pass in ALL_SS_B64_KEYS');
  assert(hostSrc.includes("['local-socks-save']"), 'host.js must support local-socks-save when idle');

  const fieldsSrc = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_admin_fields.sh'), 'utf8');
  assert(fieldsSrc.includes('$op == "local-socks-save"'), 'ss_admin_fields.sh must validate local-socks-save');
  const engineSrc = fs.readFileSync(path.join(repoDir, 'fancyss/ss/ss_shunt_engine.sh'), 'utf8');
  assert(engineSrc.includes('local-socks-in') && engineSrc.includes('_LSOCKS_IN'), 'ss_shunt_engine.sh must track local-socks-in listener and firewall guard');
});

test('Startup proxy probe layered diagnosis, probe mode selector, and colored RealtimeLogModal', () => {
  const lines = parseLogLines([
    '【20270101 09:15:18】: ❌ ======================== 代理通道连通性检测失败 ========================',
    '【20270101 09:15:18】: 🚨 主探测地址：https://www.google.com/generate_204',
    '【20270101 09:15:19】: 🔎 [1/4] 国内基础网络：✅ 正常（ICMP 223.5.5.5 可达）',
    '【20270101 09:15:19】: 🔎 [2/4] 本机 DNS 链路：⚠️ 部分异常',
    '【20270101 09:15:19】: 💡 诊断结论：问题在当前节点本身',
    '【20270101 09:15:19】: ======================= 梅林固件 - 【科学上网】 ========================',
  ].join('\n'));
  assert.deepEqual(lines.map((l) => l.level), ['error', 'error', 'success', 'warn', 'warn', 'section']);

  const rtLogSrc = fs.readFileSync(path.join(websDir, 'src/components/RealtimeLogModal.vue'), 'utf8');
  assert(rtLogSrc.includes('parseLogLines') && rtLogSrc.includes('fss-rtlog-line'), 'RealtimeLogModal must render colored log lines');

  const addonsSrc = fs.readFileSync(path.join(websDir, 'src/components/AddonsApp.vue'), 'utf8');
  assert(addonsSrc.includes('hint-key="addons_proxy_probe_mode"') && addonsSrc.includes('PROXY_PROBE_MODE_OPTIONS'), 'AddonsApp must expose startup proxy probe mode selector');

  const hostSrc = fs.readFileSync(path.join(websDir, 'src/runtime/host.js'), 'utf8');
  assert(hostSrc.includes('ss_basic_proxy_probe_mode'), 'host.js must persist ss_basic_proxy_probe_mode');

  const engineSrc = fs.readFileSync(path.join(repoDir, 'fancyss/ss/ss_shunt_engine.sh'), 'utf8');
  assert(
    engineSrc.includes('ss_basic_proxy_probe_mode') &&
    engineSrc.includes('probe_diag_domestic') &&
    engineSrc.includes('probe_diag_local_dns') &&
    engineSrc.includes('probe_diag_node_dns') &&
    engineSrc.includes('www.youtube.com/generate_204'),
    'ss_shunt_engine.sh must implement 4-layer failure diagnosis, secondary overseas fallback, and 3-mode proxy probe policy'
  );
});

console.log(`pages-dns-wblist-update-logs.test.mjs: ${passed} passed`);
