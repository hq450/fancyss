import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  Base64,
  buildProcStatusHtmlReport,
  buildProcStatusMarkdownReport,
  formatPluginUptime,
  fss_validate_wblist_domain_line,
  fss_validate_wblist_ip_line,
  getActionProgressMeta,
  parseProbeDisplay,
  parseProcStatusOutput,
  sanitizeProcStatusText,
  validateWblistFields,
} from '../src/runtime/utils.js';
import { createFssUi, uiState } from '../src/runtime/ui-state.js';
import {
  encode_node_id_spec,
  get_node_empty_default,
  get_static_node_cfg_err,
  parse_airport_dns_conflicts,
  parse_cfg_err_map,
  parse_webtest_complete,
  parse_webtest_lines,
  sanitize_node_payload_value,
  translate_xray_cfg_err,
} from '../src/runtime/nodes.js';
import { getHintContent } from '../src/shunt/hints.js';
import {
  GROUP_PROBE_URL_OPTIONS,
  evaluateGroupMembers,
  formatLatency,
  getPresetAssetLinks,
  getPresetRuleGithubUrl,
  groupBuiltinPresets,
  kernelModeOptions,
} from '../src/shunt/schema.js';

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

// 1. Slim Module_shadowsocks.asp invariants & zero layer.js dependency
test('Module_shadowsocks.asp is ultra-slim, zero-layer, and preserves packaging/nvram invariants', () => {
  const aspPath = path.join(repoDir, 'fancyss/webs/Module_shadowsocks.asp');
  const asp = fs.readFileSync(aspPath, 'utf8');
  const bytes = Buffer.byteLength(asp, 'utf8');
  assert(bytes < 12000, `Expected slim ASP < 12 KB, got ${bytes} bytes`);

  // Zero legacy layer / menu / fancyss.css / ss-xdrive dependencies
  for (const forbidden of ['/res/layer/layer.js', '/res/layer/theme/default/layer.css', '/res/ss-menu.js', '/res/fancyss.css', '/res/tablednd.js', '/res/ss-xdrive.js', '/client_function.js']) {
    assert(!asp.includes(forbidden), `Slim ASP must not load legacy ${forbidden}`);
  }
  // Zero lite/arm sed markers
  for (const marker of ['fancyss-full', 'fancyss-dns', 'fancyss-hnd', 'fancyss_full_1', 'fancyss_naive_1', 'fancyss_tuic_1']) {
    assert(!asp.includes(marker), `Slim ASP must not contain build.sh sed marker ${marker}`);
  }

  // Required packaging & nvram tokens (repro-packages.py + install.sh + ss_pkg_meta.sh)
  for (const token of [
    '/res/ss-shunt-page.js?v=3.7.6',
    '/res/ss-admin.js?v=3.7.6',
    '/res/dns_servers.json.js?v=3.7.6',
    '/res/shunt_manifest.json.js?v=3.7.6',
    'id="fss_app_v2"',
    'fssShuntPage.init()',
    'function menu_hook()',
    'show_menu(menu_hook)',
    'id="FormTitle"',
  ]) {
    assert(asp.includes(token), `Slim ASP missing required token: ${token}`);
  }

  // Exact column-0 PKG_* metadata declarations (release-only, no _debug default)
  for (const line of [
    /^var PKG_NAME="fancyss"$/m,
    /^var PKG_ARCH="unknown"$/m,
    /^var PKG_TYPE="full"$/m,
    /^var PKG_EXTA=""$/m,
  ]) {
    assert.match(asp, line);
  }
  const buildSh = fs.readFileSync(path.join(repoDir, 'build.sh'), 'utf8');
  assert(!buildSh.includes('BUILD_DEBUG') && !buildSh.includes('_debug'), 'build.sh must not contain debug package build logic');

  // All 11 nvram_get tags preserved
  for (const key of [
    'sc_skin', 'odmpid', 'productid', 'lan_ipaddr', 'ipv6_service',
    'update_gfwlist', 'update_chnroute', 'gfwlist_numbers',
    'chnlist_numbers', 'chnroute_numbers', 'chnroute_ips',
  ]) {
    assert(asp.includes(`nvram_get("${key}")`), `Slim ASP missing nvram_get("${key}")`);
  }
});

// 2. Production dist bundle invariants
test('Built dist/shunt-v2.js & dist/shunt-v2.css satisfy production guards and export AppShell', () => {
  const js = fs.readFileSync(path.join(websDir, 'dist/shunt-v2.js'), 'utf8');
  const css = fs.readFileSync(path.join(websDir, 'dist/shunt-v2.css'), 'utf8');
  for (const token of ['FssShuntV2', 'createFssBridge', 'fssAdminProfileGrant', 'loadProfiles', 'preview', 'pageRevision', 'mountAppShell', 'initRuntime', '3.7.6']) {
    assert(js.includes(token), `Production JS bundle missing ${token}`);
  }
  for (const forbidden of ['createMockBridge', 'A4:83:E7:11:22:33', 'mockDevices', 'localhost:5179']) {
    assert(!js.includes(forbidden), `Production JS bundle leaked mock symbol ${forbidden}`);
  }
  assert(css.includes('#fss_app_v2') && css.includes('#fss_shunt_v2'), 'Production CSS missing #fss_app_v2 / #fss_shunt_v2');
  assert(/--fss-page-revision:\s*"s06\.1"/.test(css), 'Production CSS must quote --fss-page-revision as a CSS string token for WebKit/Safari');
  assert(/--fss-css-fingerprint:\s*"[0-9a-f]{12}"/.test(css), 'Production CSS must quote --fss-css-fingerprint as a CSS string token for WebKit/Safari');
  assert(!css.includes('__FSS_CSS_FINGERPRINT__'), 'Production CSS fingerprint placeholder was not stamped');
  assert(!/\(\?<[=!]/.test(js), 'Production JS bundle must not contain regex lookbehind assertions (incompatible with Safari < 16.4)');
  const pageJs = fs.readFileSync(path.join(repoDir, 'fancyss/res/ss-shunt-page.js'), 'utf8');
  assert(pageJs.includes('function normalizeCssToken(') && pageJs.includes('replace(/\\/\\*\\*\\//g'), 'ss-shunt-page.js cssMatches must normalize CSS string tokens and WebKit /**/ separators');
});

// 3. Four-theme ROG/TUF transparent surface tokens & zero .active leakage across all new SFCs
test('ROG & TUF use transparent card surfaces while keeping modals opaque, and all new SFCs avoid .active', () => {
  const tokens = fs.readFileSync(path.join(websDir, 'src/styles/tokens.css'), 'utf8');
  const rogBlock = tokens.slice(tokens.indexOf('[data-fss-skin="ROG"]'), tokens.indexOf('[data-fss-skin="TUF"]'));
  const tufBlock = tokens.slice(tokens.indexOf('[data-fss-skin="TUF"]'), tokens.indexOf('[data-fss-skin="TS"]'));
  assert.match(rogBlock, /--fss-panel-bg:\s*transparent/);
  assert.match(rogBlock, /--fss-surface:\s*transparent/);
  assert.match(rogBlock, /--fss-modal-bg:\s*#18181c/);
  assert.match(tufBlock, /--fss-panel-bg:\s*transparent/);
  assert.match(tufBlock, /--fss-surface:\s*transparent/);
  assert.match(tufBlock, /--fss-modal-bg:\s*#1c1c1d/);

  for (const sfc of [
    'AppShell.vue',
    'HeroBackdrop.vue',
    'GlobalOverlays.vue',
    'RealtimeLogModal.vue',
    'LatencySettingsModal.vue',
    'StatusMonitorModal.vue',
    'ProcStatusDashboardModal.vue',
    'HelpAboutModal.vue',
  ]) {
    const src = fs.readFileSync(path.join(websDir, 'src/components', sfc), 'utf8');
    assert(!/(^|[^a-zA-Z0-9_-])\.active\b/.test(src), `${sfc} must use .is-active instead of .active`);
    assert(!/['"]active['"]\s*:/.test(src), `${sfc} must not bind legacy active class`);
  }

  // New hints exist
  for (const hk of ['status_check', 'latency_furl', 'latency_curl', 'latency_auto']) {
    assert.ok(getHintContent(hk)?.title, `Missing hint ${hk}`);
  }

  // Scheme B promo bar & D3-D Hero Command Center invariants
  assert.equal((tokens.match(/--fss-promo-gold:/g) || []).length, 4, 'All 4 skins must define --fss-promo-gold');
  assert.equal((tokens.match(/--fss-promo-link:/g) || []).length, 4, 'All 4 skins must define --fss-promo-link');
  assert.equal((tokens.match(/--fss-hero-halo-rgb:/g) || []).length, 4, 'All 4 skins must define --fss-hero-halo-rgb');
  assert(!/\[data-fss-skin="ASUSWRT"\]\s+\.fss-shell-hero::after/.test(tokens), 'ASUSWRT Hero must stay rounded without corner brackets');
  const shellSrc = fs.readFileSync(path.join(websDir, 'src/components/AppShell.vue'), 'utf8');
  for (const token of ['SOCKS5', '链式代理', 'visibleScrollLines', 'shouldScrollAds', 'scrollPaused', 'HeroBackdrop', 'restartPlugin', 'liveUptimeText']) {
    assert(shellSrc.includes(token), `AppShell.vue missing required token: ${token}`);
  }
  const backdropSrc = fs.readFileSync(path.join(websDir, 'src/components/HeroBackdrop.vue'), 'utf8');
  assert(backdropSrc.includes("theme === 'globe'") && backdropSrc.includes("theme === 'radar'"), 'HeroBackdrop must support globe default and preserve radar variant');

  // Plugin uptime & probe metric parsers
  assert.equal(formatPluginUptime(42), '42秒');
  assert.equal(formatPluginUptime(12 * 60 + 8), '12分 08秒');
  assert.equal(formatPluginUptime(2 * 3600 + 18 * 60 + 4), '2时 18分 04秒');
  assert.equal(formatPluginUptime(3 * 86400 + 14 * 3600 + 22 * 60 + 15), '3天 14时 22分');
  assert.equal(formatPluginUptime(-1), '');

  const okProbe = parseProbeDisplay('国外链接 【2026-12-23 11:09:04】 ✓ 206 ms', 'foreign', true);
  assert.equal(okProbe.label, '国外');
  assert.equal(okProbe.value, '206');
  assert.equal(okProbe.unit, 'ms');
  assert.equal(okProbe.time, '11:09:04');
  assert.equal(okProbe.tone, 'ok');
  const errProbe = parseProbeDisplay('国外IPv6 【2026-12-23 11:09:04】 ✗ Problem detected', 'ipv6', true);
  assert.equal(errProbe.tone, 'err');
  assert.equal(errProbe.value, '异常');
  const offProbe = parseProbeDisplay('国外链接 - 插件未开启', 'foreign', false);
  assert.equal(offProbe.tone, 'off');
  assert.equal(offProbe.value, '--');

  // Backend uptime hooks stay intact
  const viewsSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_admin_views.sh'), 'utf8');
  const hostSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_shunt_host.sh'), 'utf8');
  assert(viewsSh.includes('fss_plugin_uptime_seconds') && viewsSh.includes('"uptimeSeconds":'), 'ss_admin_views.sh must expose uptimeSeconds in shunt-host');
  assert(viewsSh.includes('"runtimeState":') && viewsSh.includes('"suspendReason":'), 'ss_admin_views.sh must expose runtimeState and suspendReason in shunt-host');
  assert(hostSh.includes('host_mark_runtime_start') && hostSh.includes('host_clear_runtime_start'), 'ss_shunt_host.sh must track runtime start/clear');
  assert(
    hostSh.includes('host_mark_suspended') && hostSh.includes('host_clear_suspended') && hostSh.includes('host_start_resume_watcher'),
    'ss_shunt_host.sh must support suspended state and auto-resume watcher'
  );
  const heroVue = fs.readFileSync(path.join(repoDir, 'webs/src/components/HeroBackdrop.vue'), 'utf8');
  assert(heroVue.includes('suspended:') && heroVue.includes('is-suspended'), 'HeroBackdrop.vue must support suspended red-arc animation');
  const appShellVue = fs.readFileSync(path.join(repoDir, 'webs/src/components/AppShell.vue'), 'utf8');
  assert(
    appShellVue.includes('isSuspended') && appShellVue.includes('已挂起') && appShellVue.includes('立即重试'),
    'AppShell.vue must render suspended third-state badge, red switch label, and retry CTA'
  );
});

// 4. Diagnostic Dashboard parser, sharing sanitizer & standalone HTML exporter
test('Proc status diagnostic parser, sharing sanitizer and static HTML board exporter work accurately', () => {
  const sampleRaw = [
    '🟠 当前模式：Xray分流模式',
    '🟠 当前节点：Private-Airport-Node-01',
    '1️⃣ 检测当前相关进程工作状态：',
    '--------------------------------------------------------------------------------------------------------',
    '程序\t状态\t作用\tPID',
    'xray\t🟢运行中\t透明代理核心\t12345\t22.4 MB\t12m',
    'chinadns-ng\t🟢运行中\tDNS分流解析\t12346\t3.1 MB\t12m',
    'haveged\t🔴未运行\t熵池补充\t-\t-\t-',
    '',
    '2️⃣ 插件主要二进制程序版本：',
    'xray 26.6.1 Xray-core',
    'chinadns-ng 2026.01.10 DNS resolver',
    '',
    '3️⃣ 检测iptables工作状态：',
    '--- nat表 SHADOWSOCKS 链 ---',
    'RETURN     all  --  192.168.7.10         203.0.113.45 /* node_ip */',
    'uuid: 12345678-1234-4abc-9def-1234567890ab mac: AA:BB:CC:DD:EE:FF',
    'ipv6: 2001:db8:85a3::8a2e:370:7334',
  ].join('\n');

  const parsed = parseProcStatusOutput(sampleRaw);
  assert.equal(parsed.notRunning, false);
  assert.equal(parsed.overview.length, 2);
  assert.equal(parsed.processes.length, 3);
  assert.equal(parsed.processes.filter((p) => p.running).length, 2);
  assert.equal(parsed.binaries.length, 2);
  assert.equal(parsed.binaries[0].name, 'xray');
  assert.equal(parsed.binaries[0].version, '26.6.1');
  assert.equal(parsed.iptablesV4.length, 1);

  const sanitized = sanitizeProcStatusText(sampleRaw);
  // Private node name, public IP, UUID, MAC, and global IPv6 must be masked; RFC1918 LAN IP stays readable
  assert(sanitized.includes('192.168.7.10'), 'LAN IP should remain readable');
  assert(!sanitized.includes('Private-Airport-Node-01'), 'Private node name must be masked');
  assert(!sanitized.includes('203.0.113.45'), 'Public IPv4 must be masked');
  assert(!sanitized.includes('12345678-1234-4abc-9def-1234567890ab'), 'UUID must be masked');
  assert(!sanitized.includes('AA:BB:CC:DD:EE:FF'), 'MAC address must be masked');
  assert(!sanitized.includes('2001:db8:85a3::8a2e:370:7334'), 'Public IPv6 must be masked');

  const v2Lite = {
    ok: true,
    enabled: true,
    system: { model: 'GS7', pkgName: 'fancyss_mtk_full', pkgVersion: '3.7.6', mem: { totalKb: 2048000, availKb: 1500000, usedPct: 26 }, jffs: { availKb: 12000000 }, conntrack: { count: 500, max: 300000 } },
    runtime: {
      modeName: 'Xray 分流模式', proxyCore: 'xray-core', nodeName: 'Private-Airport-Node-01', nodeType: 'VLESS',
      shunt: { xrayVersion: '26.11.9', xrayCaps: 'fancyss-vnode:v2', deviceGroupCount: 1, ruleGroupCount: 2 },
      dns: { planName: 'ChinaDNS-NG', modeName: '国内优先', hijack: true, wanDns: ['203.0.113.45'] },
      network: { udpTproxy: true, ipv6Enabled: false },
    },
    processes: { totalRssKb: 38000, items: [{ name: 'Xray', running: true, role: '透明代理', pids: [12345], ports: [3333, 23456], rssKb: 33000, uptimeSec: 720 }] },
    firewallSummary: { natReady: true, mangleReady: true, tproxyV4Active: true, tproxyV6Active: false, policyRuleV4Ready: true, policyRuleV6Ready: false, ipsetCount: 5 },
    binaries: { items: [{ name: 'xray', version: '26.11.9', extra: '676eaf6', caps: 'fancyss-vnode:v2', note: 'Xray', url: 'https://github.com/hq450/fancyss/tree/3.0/binaries/xray' }] },
    checks: [{ id: 'procs', level: 'ok', title: '代理进程正常', detail: 'OK' }],
  };
  const v2Net = {
    ipsets: [{ name: 'fss_chnroute_a', type: 'hash:net', family: 'inet', entries: 4107, memBytes: 90752, references: 5 }],
    policyRoutes: { ipv4Rules: ['10146:\tfrom all fwmark 0x7 lookup 346'], ipv6Rules: [], tables: [{ family: 'ipv4', table: '346', lines: ['local default dev lo'] }] },
    iptablesV4: [{ table: 'nat', chain: 'SHADOWSOCKS', activeRules: 1, totalRules: 2, lines: ['RETURN all -- 192.168.7.10 203.0.113.45 uuid: 12345678-1234-4abc-9def-1234567890ab mac: AA:BB:CC:DD:EE:FF'] }],
    iptablesV6: [],
  };
  const html = buildProcStatusHtmlReport(v2Lite, v2Net, null, { sanitized: true });
  assert(html.startsWith('<!doctype html>') || html.startsWith('<!DOCTYPE html>'));
  assert(html.includes('GS7'));
  assert(html.includes('https://github.com/hq450/fancyss/tree/3.0/binaries/xray'));
  assert(html.includes('192.168.7.10'), 'Sanitized HTML export should preserve RFC1918 LAN IP');
  assert(!html.includes('Private-Airport-Node-01'), 'Sanitized HTML export must not leak private node name');
  assert(!html.includes('203.0.113.45'), 'Sanitized HTML export must not leak public IP');
  assert(!html.includes('12345678-1234-4abc-9def-1234567890ab'), 'Sanitized HTML export must not leak UUID');

  const md = buildProcStatusMarkdownReport(v2Lite, v2Net, null, { sanitized: true, transport: 'WS :803' });
  assert(md.includes('GS7') && md.includes('fss_chnroute_a') && md.includes('lookup 346'));
  assert(md.includes('v4=OK v6=OFF'), 'Active IPv4 TPROXY with route ready should render v4=OK v6=OFF');
  assert(!md.includes('Private-Airport-Node-01') && !md.includes('203.0.113.45'));

  const v2LiteTcpOnly = {
    ...v2Lite,
    runtime: { ...v2Lite.runtime, network: { udpTproxy: false, ipv6Enabled: false } },
    firewallSummary: { natReady: true, mangleReady: true, tproxyV4Active: false, tproxyV6Active: false, policyRuleV4Ready: false, policyRuleV6Ready: false, ipsetCount: 5 },
  };
  const mdTcpOnly = buildProcStatusMarkdownReport(v2LiteTcpOnly, null, null, { sanitized: true });
  assert(mdTcpOnly.includes('v4=OFF v6=OFF'), 'TCP-only mode without TPROXY rules should render v4=OFF v6=OFF');
});

// 5. Headless FssUi state machine
await testAsync('createFssUi manages toasts, hot-reload progress, confirm dialogs, log modal and diagnostic panels', async () => {
  const api = createFssUi();
  const tid = api.msg('测试消息', { tone: 'success', duration: 0 });
  assert.equal(uiState.toasts.length, 1);
  assert.equal(uiState.toasts[0].text, '测试消息');
  api.dismissToast(tid);
  assert.equal(uiState.toasts.length, 0);

  api.showHotToast({ running: true, title: '正在热切换主节点', from: 'A', to: 'B', step: '准备中', elapsedMs: 1200 });
  assert.equal(uiState.hotToast.open, true);
  assert.equal(uiState.hotToast.from, 'A');
  assert.equal(uiState.hotToast.elapsedSec, 1);
  api.updateHotToastStep('热重载完成');
  assert.equal(uiState.hotToast.step, '热重载完成');
  api.showHotToast({ running: false, title: 'DNS 服务已热重载', elapsedMs: 3200, time: 0 });
  assert.equal(uiState.hotToast.running, false);
  assert.equal(uiState.hotToast.elapsedSec, 3, 'showHotToast completion must preserve real elapsed seconds instead of resetting to <1s');
  api.hideHotToast();
  assert.equal(uiState.hotToast.open, false);

  const p = api.confirm('确认重启', '是否继续？');
  assert.equal(uiState.dialog.open, true);
  api.closeDialog(true);
  assert.equal(await p, true);

  let finishCalled = 0;
  api.openLogModal({ title: '重启插件', text: 'line1', running: true, onFinish() { finishCalled++; } });
  assert.equal(api.isLogOpen(), true);
  api.appendLogText('line2');
  assert.equal(api.getLogText(), 'line1\nline2');
  api.finishLogModal({ unchanged: true });
  assert.equal(finishCalled, 1);
  assert.equal(uiState.logModal.running, false);
  assert.equal(uiState.logModal.unchanged, true);
  api.closeLogModal();
  assert.equal(api.isLogOpen(), false);

  // Status engine auto-resumes polling on DBus refresh after stop -> start / restart
  const hostSrc = fs.readFileSync(path.join(websDir, 'src/runtime/host.js'), 'utf8');
  assert(hostSrc.includes('sync_status_polling_after_dbus_refresh'), 'host.js must re-sync live status polling on DBus refresh');
  assert(hostSrc.includes('clear_back_status_poll_timer'), 'host.js must track and clear failover status poll timers');

  api.openProcStatus();
  api.setProcStatusText('ok');
  assert.equal(uiState.procStatus.open, true);
  assert.equal(uiState.procStatus.rawText, 'ok');
  api.closeProcStatus();
  assert.equal(uiState.procStatus.open, false);

  assert.ok(getActionProgressMeta('28').title.includes('分流'));
});

// 6. Runtime pure helpers (wblist, webtest, cfg_err, sanitizer, airport DNS conflicts)
test('Runtime pure helpers match backend invariants for wblist, webtest, cfg_err and conflicts', () => {
  assert.equal(validateWblistFields({ whiteIp: '1.2.3.4/24\n2001:db8::/64', whiteDomain: 'example.com' }), '');
  assert.match(validateWblistFields({ blackIp: '0.0.0.0/0' }), /\/0/);
  assert.equal(fss_validate_wblist_ip_line('[2001:db8::9]/64').ok, true);
  assert.equal(fss_validate_wblist_ip_line('1:2:3:4:5:6:7::8').ok, false);
  assert.equal(fss_validate_wblist_domain_line('google.com').ok, true);
  assert.equal(fss_validate_wblist_domain_line('https://google.com').ok, false);

  assert.equal(encode_node_id_spec([1, 2, 3, 7, 9, 10]), '1-3.7.9-10');
  const wtLines = parse_webtest_lines('1>23\n2>timeout\nstop>stop');
  assert.equal(wtLines.length, 3);
  assert.deepEqual(wtLines[0], ['1', '23']);
  const wtComp = parse_webtest_complete('1>23\n2>timeout\nstop>stop');
  assert.equal(wtComp.complete, true);
  assert.equal(wtComp.list.length, 2);
  assert.deepEqual(wtComp.list[0], ['1', '23']);

  const rawJson = '{"outbounds":[{"streamSettings":{"tlsSettings":{"allowInsecure":true}}}]}';
  const b64Json = Base64.encode(rawJson);
  assert.equal(sanitize_node_payload_value('xray_json', rawJson), rawJson);
  assert.equal(sanitize_node_payload_value('xray_json', b64Json), rawJson);

  const cfgMap = parse_cfg_err_map(Base64.encode(JSON.stringify({ '2': { err: 'allowInsecure removed', xver: '26.6.1', rev: 5 } })));
  assert.equal(cfgMap['2'].rev, 5);
  assert.ok(translate_xray_cfg_err('allowInsecure').includes('allowInsecure'));
  assert.equal(get_static_node_cfg_err({ type: '4', xray_use_json: '1', xray_json: rawJson })?.isStatic, true);
  assert.equal(get_node_empty_default('4', 'xray_encryption'), 'none');

  const conflicts = parse_airport_dns_conflicts(Base64.encode(JSON.stringify({ count: 1, items: [{ domain: 'a.test', sources: ['Alpha', 'Beta'] }] })));
  assert.equal(conflicts.count, 1);
  assert.equal(conflicts.items[0].domain, 'a.test');
});

// 7. AddonsApp & NodesApp UI preference deduplication and live row-count binding
test('AddonsApp omits redundant card/noserver toggles, jumps to Nodes on row change, and NodesApp persists view prefs', () => {
  const addonsSrc = fs.readFileSync(path.join(websDir, 'src/components/AddonsApp.vue'), 'utf8');
  assert(!addonsSrc.includes('节点管理使用卡片视图'), 'AddonsApp must not duplicate card view toggle');
  assert(!addonsSrc.includes('节点管理隐藏服务器地址'), 'AddonsApp must not duplicate hideServer toggle');
  assert(addonsSrc.includes('节点列表最大显示行数'), 'AddonsApp must keep max row setting');
  assert(addonsSrc.includes("if (key === 'row')") && addonsSrc.includes('switchToNodesTab'), 'AddonsApp must jump to Nodes tab after changing row count');
  assert(
    addonsSrc.includes("value: '0', label: '帐号设置（默认）'") &&
    addonsSrc.includes("value: '1', label: '节点管理'") &&
    addonsSrc.includes("value: '6', label: '高级分流'") &&
    addonsSrc.includes("handleUiPrefChange('defaultTab'") &&
    addonsSrc.includes("else if (key === 'defaultTab')") &&
    addonsSrc.includes('switchToSelectedDefaultTab(targetTab)'),
    'AddonsApp default tab dropdown must support Account (0), Nodes (1), Advanced Shunt (6) and switch immediately after saving'
  );
  const pageGlueSrc = fs.readFileSync(path.join(repoDir, 'fancyss/res/ss-shunt-page.js'), 'utf8');
  assert(
    pageGlueSrc.includes('switchToTab: function (idx)') &&
    pageGlueSrc.includes('w.fssSwitchTab(idx)'),
    'ss-shunt-page.js nodesHost must expose switchToTab(idx) backed by window.fssSwitchTab'
  );

  const nodesSrc = fs.readFileSync(path.join(websDir, 'src/components/NodesApp.vue'), 'utf8');
  assert(nodesSrc.includes('tableTargetRows'), 'NodesApp must bind table height to ss_basic_row maxRows');
  assert(nodesSrc.includes("saveAddonsUiPref?.('ss_basic_node_cards'"), 'NodesApp must persist card/table toggle');
  assert(nodesSrc.includes("saveAddonsUiPref?.('ss_basic_noserver'"), 'NodesApp must persist hideServer toggle');

  const hostSrc = fs.readFileSync(path.join(websDir, 'src/runtime/host.js'), 'utf8');
  assert(hostSrc.includes('maxRows:'), 'host.js getNodesState must expose maxRows from ss_basic_row');
  assert(
    hostSrc.includes('function normalizeDefaultTab(') &&
    hostSrc.includes("if (pref === '6') return hasNodes ? 6 : 0;") &&
    hostSrc.includes('w.fssShuntPage.tab(nextTab)'),
    'host.js must resolve ss_basic_tablet 0/1/6 with 0-node fallback and sync fssShuntPage.tab on boot'
  );
});

// 8. TODO-1: A2 spotlight underline tabs + unified left-aligned KV form baseline
test('TODO-1 applies A2 underline tabs and unified Form-B KV layout to AccountSettings, NodeProtocolForm, and NodeEditorModal', () => {
  const tokens = fs.readFileSync(path.join(websDir, 'src/styles/tokens.css'), 'utf8');
  assert.equal((tokens.match(/--fss-brand-rgb:/g) || []).length, 4, 'All 4 skins must define --fss-brand-rgb');
  assert(tokens.includes('background: rgba(var(--fss-brand-rgb), 0.13)') && tokens.includes('border: 1px solid rgba(var(--fss-brand-rgb), 0.34)'), 'tokens.css must apply Scheme 3 soft-tinted brand button styling to .fss-form-btn');
  assert(tokens.includes('.fss-kv-card') && tokens.includes('.fss-kv-band') && tokens.includes('.fss-kv-row') && tokens.includes('.fss-ctrl-auto') && tokens.includes('.fss-form-btn') && tokens.includes('min-width: 164px') && tokens.includes('field-sizing: content'), 'tokens.css must define shared Form-B KV primitives, 164px adaptive sizing, and themed form buttons');
  assert(!/\[data-fss-skin="ROG"\][^\n]*\.fss-shell-tabs/.test(tokens), 'ROG reticle rule must not box .fss-shell-tabs');

  const shellSrc = fs.readFileSync(path.join(websDir, 'src/components/AppShell.vue'), 'utf8');
  assert(shellSrc.includes('radial-gradient(ellipse 80% 95% at 50% 100%'), 'AppShell tabs must use Scheme A2 radial spotlight');

  const accSrc = fs.readFileSync(path.join(websDir, 'src/components/AccountSettingsApp.vue'), 'utf8');
  assert(!accSrc.includes('class="fss-topbar"'), 'AccountSettingsApp must remove redundant fss-topbar');
  assert(!accSrc.includes('<span>添加节点</span>'), 'AccountSettingsApp band must omit + 添加节点 button');
  assert(!accSrc.includes('fss-acc-filter'), 'AccountSettingsApp must remove quick filter input next to main node select');
  assert(!accSrc.includes('fss-acc-mode-note'), 'AccountSettingsApp must not render right-side mode helper text');
  assert(accSrc.includes('hint-key="main_node"'), 'AccountSettingsApp must attach main_node hint to 当前主节点');
  assert.ok(getHintContent('main_node')?.title, 'hints.js must define main_node hint');
  assert(accSrc.includes('fss-kv-card') && accSrc.includes('fss-kv-band') && accSrc.includes('fss-kv-row') && accSrc.includes('fss-ctrl-auto'), 'AccountSettingsApp must use unified Form-B KV card with adaptive auto controls');

  const npfSrc = fs.readFileSync(path.join(websDir, 'src/components/NodeProtocolForm.vue'), 'utf8');
  assert(!npfSrc.includes('fss-npf-grid'), 'NodeProtocolForm must replace 2-col grid with vertical KV rows');
  assert(!npfSrc.includes('fss-npf-hint'), 'NodeProtocolForm must keep explanations in hints rather than right of inputs');
  assert(!npfSrc.includes('更新 Xray 核心'), 'NodeProtocolForm must remove 更新 Xray 核心 button');
  assert(!npfSrc.includes('连接与证书选项'), 'NodeProtocolForm must keep TFO and AllowInsecure in separate rows');
  assert(npfSrc.includes('v-model="form.tuic_json"') && npfSrc.includes(':rows="tuicJsonRows"') && npfSrc.includes('Math.min(20, Math.max(16,'), 'TUIC JSON editor must default to 16 rows and grow up to 20 rows dynamically');
  const jceSrc = fs.readFileSync(path.join(websDir, 'src/components/JsonCodeEditor.vue'), 'utf8');
  assert(jceSrc.includes('max-height: 520px'), 'JsonCodeEditor max-height must accommodate 20 visible lines without clipping');
  assert(npfSrc.includes('fss-form-btn') && npfSrc.includes('fss-chain-topo') && npfSrc.includes('fss-ctrl-auto') && npfSrc.includes('最大上行（Mbps）'), 'NodeProtocolForm must use themed form buttons, vertical 4-hop chain topology, 164px auto controls, and left-label units');
  assert(npfSrc.indexOf('class="fss-npf-warn"') > npfSrc.indexOf('class="fss-chain-topo"'), 'Bad-config warning panel must sit below all form rows');

  const neSrc = fs.readFileSync(path.join(websDir, 'src/components/NodeEditorModal.vue'), 'utf8');
  assert(!neSrc.includes('fss-ne-common-grid'), 'NodeEditorModal must replace 2-col common grid with vertical KV rows');
  assert(!neSrc.includes('--fss-kv-label-w: 168px'), 'NodeEditorModal must inherit unified --fss-kv-label-w split from AccountSettings');
  assert(neSrc.includes('fss-kv-row') && neSrc.includes('updateModalPosition') && neSrc.includes('.fss-shell-viewport') && neSrc.includes('field-sizing: fixed'), 'NodeEditorModal must align width/position with plugin viewport and stretch modal form controls full-width');
});

// 9. TODO-2: Unified Form-B KV layout for DnsSettingsApp and plugin-centered DNS modals
test('TODO-2 unifies DnsSettingsApp into a single Form-B KV card and aligns all 3 DNS modals to plugin body', () => {
  const dnsSrc = fs.readFileSync(path.join(websDir, 'src/components/DnsSettingsApp.vue'), 'utf8');
  assert(!dnsSrc.includes('class="fss-topbar"'), 'DnsSettingsApp must omit redundant fss-topbar');
  assert(!dnsSrc.includes('fss-plan-grid') && !dnsSrc.includes('fss-toggles-grid'), 'DnsSettingsApp must replace multi-column card grids with vertical KV rows');
  assert(dnsSrc.includes('class="fss-kv-card"') && dnsSrc.includes('class="fss-kv-band"') && dnsSrc.includes('class="fss-kv-row"') && dnsSrc.includes('class="fss-kv-foot"') && dnsSrc.includes('fss-form-btn') && dnsSrc.includes('fss-ctrl-auto'), 'DnsSettingsApp must use unified Form-B KV layout, Scheme 3 form buttons, and adaptive selects');
  assert(dnsSrc.includes('fss-dns-chip-star') && dnsSrc.includes('fss-dns-chiptip') && dnsSrc.includes('is-draft-new') && dnsSrc.includes('is-isp'), 'DnsSettingsApp must restore classic 3.6.11 soft-square SmartDNS chip styling with ISP/custom/draft states and instant tooltip');
  assert(!dnsSrc.includes('dns_no_ipv6') && !dnsSrc.includes('过滤 AAAA 记录'), 'DnsSettingsApp must leave proxy AAAA filtering to automatic runtime management');
  for (const hk of ['dns_plan', 'dns_strategy', 'dns_china_upstream', 'dns_trust_upstream', 'dns_smrt_groups', 'dns_block_resov', 'dns_hijack', 'dns_custom_dnsmasq', 'dns_cache_verdict']) {
    assert.ok(getHintContent(hk)?.title, `hints.js missing ${hk}`);
  }

  for (const modalFile of ['DnsCacheModal.vue', 'SmartDnsCustomModal.vue', 'DnsTestModal.vue']) {
    const src = fs.readFileSync(path.join(websDir, 'src/components', modalFile), 'utf8');
    assert(src.includes('usePluginModalPosition'), `${modalFile} must use usePluginModalPosition for plugin-body centering & viewport width alignment`);
  }
  const cacheSrc = fs.readFileSync(path.join(websDir, 'src/components/DnsCacheModal.vue'), 'utf8');
  assert(!cacheSrc.includes('fss-cache-grid') && cacheSrc.includes('fss-kv-row'), 'DnsCacheModal must use vertical KV rows instead of 2-col cache grid');
  assert(cacheSrc.includes("verticalAnchor: 'top'"), 'DnsCacheModal must anchor top edge to prevent vertical jump when switching sub-tabs');
  assert(cacheSrc.includes('fss-cache-overlay') && cacheSrc.includes('backdrop-filter: blur(') && cacheSrc.includes('已保存，已重启'), 'DnsCacheModal must render Gaussian-blur save/reload overlay with restart confirmation');
  assert(cacheSrc.includes('https://pymumu.github.io/smartdns/config/cache/'), 'SmartDNS cache modal header must link to official SmartDNS cache docs');
  for (const ck of [
    'dns_cache_enable_chng', 'dns_cache_enable_smart', 'dns_cache_size',
    'dns_cache_ttl_reply_max', 'dns_cache_nodata_ttl', 'dns_cache_ttl_min',
    'dns_cache_ttl_max', 'dns_cache_stale', 'dns_cache_refresh',
    'dns_cache_prefetch', 'dns_cache_serve_expired', 'dns_cache_serve_expired_ttl',
    'dns_cache_serve_expired_reply_ttl', 'dns_cache_persist',
    'dns_cache_verdict', 'dns_cache_verdict_size', 'dns_cache_verdict_persist',
    'dns_cache_nocache',
  ]) {
    assert(cacheSrc.includes(ck), `DnsCacheModal missing hint-key ${ck}`);
    assert.ok(getHintContent(ck)?.title, `hints.js missing ${ck}`);
  }
  const customSrc = fs.readFileSync(path.join(websDir, 'src/components/SmartDnsCustomModal.vue'), 'utf8');
  assert(!customSrc.includes('fss-field-grid') && customSrc.includes('fss-kv-row') && customSrc.includes('fss-ctrl-full'), 'SmartDnsCustomModal must use vertical KV rows with full-width inputs');

  // Fresh-install defaults & global const dns_servers.json.js lookup
  const hostSrc = fs.readFileSync(path.join(websDir, 'src/runtime/host.js'), 'utf8');
  assert(hostSrc.includes('hasSavedRole') && hostSrc.includes("udpOpt: 'isp_udp_1'") && hostSrc.includes("tcpOpt: '8.8.8.8'") && hostSrc.includes('typeof china_dnsData !=='), 'host.js getDnsSnapshot must expose active ChinaDNS-NG defaults on fresh install and read lexical global china_dnsData/trust_dnsData');
  assert(hostSrc.includes("const hasIsp2 = Boolean(wanDnsAddresses['2'])") && hostSrc.includes('smrtChnSaved:') && !hostSrc.includes('db_ss.ss_basic_smrt = normalize_smartdns_mode_value'), 'host.js must only seed isp_udp_2 when WAN DNS slot 2 exists and avoid mutating db_ss.ss_basic_smrt before compfilter');
  const procSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_proc_status.sh'), 'utf8');
  assert(!procSh.includes('[ "${ss_basic_dns_plan}" = "1" ]') && !procSh.includes('[ "${ss_basic_dns_plan}" == "1" ]') && procSh.includes('${ss_basic_dns_hijack:-1}'), 'ss_proc_status.sh must treat unset ss_basic_dns_plan as chinadns-ng and unset ss_basic_dns_hijack as enabled');
  const engSh = fs.readFileSync(path.join(repoDir, 'fancyss/ss/ss_shunt_engine.sh'), 'utf8');
  assert(!engSh.includes('[ -s "$ap_v6_file" ] && cat "$ap_v6_file"\n\t} >dns.conf'), 'ss_shunt_engine.sh host_smartdns must not end { ... } >dns.conf with a failing [ -s "$ap_v6_file" ] && test');
  assert(engSh.includes('host_dns_reload()') && engSh.includes('dns-reload)') && engSh.includes('fss_joint_owner=1 fss_joint_previous="$live_dir"'), 'ss_shunt_engine.sh must provide hot dns-reload and reuse joint domain classification cache');
  const hostSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_shunt_host.sh'), 'utf8');
  assert(hostSh.includes('host_save_dns_sig()') && hostSh.includes('host_engine dns-reload') && hostSh.includes('apply_progress dns') && hostSh.includes('start_ts') && hostSh.includes('dig_opt') && hostSh.includes('node_cards'), 'ss_shunt_host.sh must classify DNS-only changes into hot dns-reload and ignore transient/UI-only keys like ss_basic_start_ts, dig_opt, node_cards');
  const jointSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_dns_joint.sh'), 'utf8');
  assert(!jointSh.includes('no-ipv6|server|server-tcp|server-tls') && jointSh.includes('china-dns|trust-dns|default-tag'), 'ss_dns_joint.sh must reuse domain-list classification across upstream/strategy edits while rotating cache-file sig');
  const overlaySrc = fs.readFileSync(path.join(websDir, 'src/components/GlobalOverlays.vue'), 'utf8');
  assert(overlaySrc.includes('usePluginModalPosition') && overlaySrc.includes('hotCardStyle') && overlaySrc.includes('.fss-hot-backdrop.is-busy') && overlaySrc.includes('backdrop-filter: blur('), 'GlobalOverlays hot-reload card must center within plugin body and apply Gaussian blur backdrop');
  const adminJs = fs.readFileSync(path.join(repoDir, 'fancyss/res/ss-admin.js'), 'utf8');
  assert(adminJs.includes('elapsedMs: elapsedMs') && adminJs.includes('finish(true)'), 'ss-admin.js must pass real elapsedMs and preserve hot toast transition without resetting timer to <1s');
});

// 10. TODO-3: Unified Form-B KV layout for AddonsApp
test('TODO-3 unifies AddonsApp into a single Form-B KV card with Scheme 3 buttons and complete hints', () => {
  const addonsSrc = fs.readFileSync(path.join(websDir, 'src/components/AddonsApp.vue'), 'utf8');
  assert(!addonsSrc.includes('class="fss-topbar"'), 'AddonsApp must omit redundant fss-topbar');
  assert(!addonsSrc.includes('fss-page-card') && !addonsSrc.includes('fss-export-grid') && !addonsSrc.includes('fss-pref-grid') && !addonsSrc.includes('fss-toggles-grid') && !addonsSrc.includes('fss-acc-savebar'), 'AddonsApp must replace fragmented cards and multi-column grids with a single Form-B KV card');
  assert(addonsSrc.includes('class="fss-kv-card"') && addonsSrc.includes('class="fss-kv-band"') && addonsSrc.includes('class="fss-kv-row"') && addonsSrc.includes('class="fss-kv-foot"') && addonsSrc.includes('fss-form-btn') && addonsSrc.includes('fss-form-btn--danger') && addonsSrc.includes('fss-ctrl-auto'), 'AddonsApp must use Form-B KV primitives, Scheme 3 form buttons, and adaptive selects');

  const tokens = fs.readFileSync(path.join(websDir, 'src/styles/tokens.css'), 'utf8');
  assert(tokens.includes('.fss-form-btn--danger'), 'tokens.css must define .fss-form-btn--danger');

  for (const hk of [
    'addons_backup',
    'addons_restore',
    'addons_reset',
    'addons_reboot',
    'addons_node_rows',
    'addons_default_nodes_tab',
    'addons_hero_theme',
    'addons_proxy_ipv6',
    'addons_node_ipv4_only',
    'addons_proxy_newb',
    'addons_nonetcheck',
    'addons_nochnipcheck',
    'addons_nofrnipcheck',
  ]) {
    assert(addonsSrc.includes(`hint-key="${hk}"`), `AddonsApp must attach hint-key="${hk}"`);
    assert.ok(getHintContent(hk)?.title, `hints.js missing ${hk}`);
  }
  assert(addonsSrc.includes('ss_basic_hero_theme') && addonsSrc.includes('旋转星球') && addonsSrc.includes('战术雷达'), 'AddonsApp must expose live hero backdrop theme selector');
  const hostSrc = fs.readFileSync(path.join(websDir, 'src/runtime/host.js'), 'utf8');
  assert(hostSrc.includes('ss_basic_hero_theme') && hostSrc.includes('normalizeHeroTheme'), 'host.js must hydrate and instantly apply ss_basic_hero_theme');
  const hostSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_shunt_host.sh'), 'utf8');
  const partialSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_partial_apply.sh'), 'utf8');
  assert(hostSh.includes('|hero_theme|') && partialSh.includes('|hero_theme|'), 'Backend signature filters must exclude UI-only ss_basic_hero_theme');
});

// 11. TODO-4: Light frame unification for WblistApp (single fss-kv-card + preserved 2x2 grid)
test('TODO-4 unifies WblistApp into a single fss-kv-card frame with integrated footer while keeping 2x2 textarea grid', () => {
  const wbSrc = fs.readFileSync(path.join(websDir, 'src/components/WblistApp.vue'), 'utf8');
  assert(!wbSrc.includes('class="fss-topbar"'), 'WblistApp must omit redundant fss-topbar');
  assert(!wbSrc.includes('fss-page-card') && !wbSrc.includes('fss-acc-savebar'), 'WblistApp must replace split cards and floating savebar with unified fss-kv-card + fss-kv-foot');
  assert(wbSrc.includes('class="fss-kv-card"') && wbSrc.includes('class="fss-kv-band"') && wbSrc.includes('class="fss-kv-block"') && wbSrc.includes('class="fss-kv-foot"') && wbSrc.includes('fss-wb-grid'), 'WblistApp must wrap the 2x2 textarea grid inside fss-kv-card / fss-kv-band / fss-kv-foot');
  for (const hk of ['wblist_white', 'wblist_black']) {
    assert(wbSrc.includes(`hint-key="${hk}"`), `WblistApp must keep hint-key="${hk}"`);
    assert.ok(getHintContent(hk)?.title, `hints.js missing ${hk}`);
  }
});

// 12. TODO-5: UpdateManagerApp (Rules + Subscriptions only, restored 3.5.11 ad) & Form-B SubscriptionEditorModal
test('TODO-5 removes UpdateManager topbar/Xray button, restores 3.5.11 sub promo, and aligns SubscriptionEditor/RulesDetail/SubLog modals', () => {
  const updSrc = fs.readFileSync(path.join(websDir, 'src/components/UpdateManagerApp.vue'), 'utf8');
  assert(!updSrc.includes('class="fss-topbar"'), 'UpdateManagerApp must omit redundant fss-topbar');
  assert(!updSrc.includes('openXrayUpdateModal') && !updSrc.includes('更新 Xray'), 'UpdateManagerApp must omit 更新 Xray button for now');
  assert(!updSrc.includes('fss-page-card') && !updSrc.includes('fss-rules-grid'), 'UpdateManagerApp must unify into single fss-kv-card with vertical Form-B rule rows');
  assert(updSrc.includes('class="fss-kv-card"') && updSrc.includes('class="fss-kv-band"') && updSrc.includes('class="fss-kv-row"') && updSrc.includes('fss-form-btn') && updSrc.includes('fss-sub-promo') && updSrc.includes('adsUrl1') && updSrc.includes('adsDes1'), 'UpdateManagerApp must keep 2 sections (rules + subscriptions), Scheme 3 form buttons, and restored 3.5.11 promo ad');

  const subEdSrc = fs.readFileSync(path.join(websDir, 'src/components/SubscriptionEditorModal.vue'), 'utf8');
  assert(!subEdSrc.includes('fss-subed-grid') && !subEdSrc.includes('fss-sec-flags') && !subEdSrc.includes('fss-hy2-row'), 'SubscriptionEditorModal must use compact Form-B KV rows instead of old multi-column grids');
  assert(subEdSrc.includes('usePluginModalPosition') && subEdSrc.includes('fss-kv-band') && subEdSrc.includes('fss-kv-row') && subEdSrc.includes('fss-ctrl-full') && subEdSrc.includes('fss-subed-hy2') && subEdSrc.includes('Mbps'), 'SubscriptionEditorModal must align to plugin body with compact Form-B KV layout and single-row Hysteria2 controls');
  for (const hk of ['sub_url', 'sub_mode', 'sub_download_policy', 'sub_ua', 'sub_filter', 'sub_security', 'sub_hy2']) {
    assert(subEdSrc.includes(`hint-key="${hk}"`), `SubscriptionEditorModal must attach hint-key="${hk}"`);
    assert.ok(getHintContent(hk)?.title, `hints.js missing ${hk}`);
  }

  const rdSrc = fs.readFileSync(path.join(websDir, 'src/components/RulesDetailModal.vue'), 'utf8');
  assert(rdSrc.includes('usePluginModalPosition') && rdSrc.includes("verticalAnchor: 'top'"), 'RulesDetailModal must align to plugin body with fixed top anchor across tabs');
  const slSrc = fs.readFileSync(path.join(websDir, 'src/components/SubscriptionLogModal.vue'), 'utf8');
  assert(slSrc.includes('usePluginModalPosition'), 'SubscriptionLogModal must align to plugin body');

  // Online rule update must reload managed catalog via ssconfig.sh catalog_sync (not fail on unset txn_work)
  const ruleSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_rule_update.sh'), 'utf8');
  assert(ruleSh.includes('FSS_RULE_APPLY=1 FSS_FORCE_RESTART=1 sh /koolshare/ss/ssconfig.sh catalog_sync 9>&-'), 'ss_rule_update.sh apply_rules must invoke catalog_sync cleanly when standalone');
  const hostSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_shunt_host.sh'), 'utf8');
  assert(hostSh.includes('if [ "$event_kind" = rules ]; then') && hostSh.includes('host_write_numbers'), 'ss_shunt_host.sh host_catalog_sync must handle rules events and sync nvram rule counts');
  assert(hostSh.includes('[ ! -e "$ledger/ingress" ] && [ ! -L "$ledger/ingress" ] && [ ! -e /tmp/fancyss-host/active ]'), 'ss_shunt_host.sh must auto-attach local LAN ingress when starting a restored v3 backup ledger');
});

// 13. TODO-6: Unified Form-B deck for NodesApp + Form-B LatencySettingsModal + plugin-centered QrCodeModal
test('TODO-6 unifies NodesApp top deck into a single Form-B card and aligns LatencySettingsModal & QrCodeModal', () => {
  const nodesSrc = fs.readFileSync(path.join(websDir, 'src/components/NodesApp.vue'), 'utf8');
  assert(!nodesSrc.includes('class="fss-topbar"'), 'NodesApp must omit redundant fss-topbar');
  assert(!nodesSrc.includes('class="fss-filter-bar"'), 'NodesApp must fold filter bar into unified fss-nodes-deck card');
  assert(nodesSrc.includes('class="fss-kv-card fss-nodes-deck"') && nodesSrc.includes('fss-kv-band fss-nodes-band') && nodesSrc.includes('fss-nodes-filter-row'), 'NodesApp must use single fss-kv-card deck with band + integrated filter row');
  assert(nodesSrc.includes('linear-gradient(var(--fss-brand-soft), var(--fss-brand-soft)), var(--fss-modal-bg)'), 'NodesApp sticky section header must use opaque brand-tinted surface');

  const latSrc = fs.readFileSync(path.join(websDir, 'src/components/LatencySettingsModal.vue'), 'utf8');
  assert(!latSrc.includes('fss-lat-row'), 'LatencySettingsModal must replace stacked rows with Form-B KV rows');
  assert(latSrc.includes('usePluginModalPosition') && latSrc.includes('useModalA11y') && latSrc.includes('fss-kv-band') && latSrc.includes('fss-kv-row') && latSrc.includes('fss-ctrl-full'), 'LatencySettingsModal must use Form-B KV layout, full-width selects, plugin positioning, and modal a11y');
  for (const hk of ['latency_furl', 'latency_curl', 'latency_auto']) {
    assert(latSrc.includes(`hint-key="${hk}"`), `LatencySettingsModal must keep hint-key="${hk}"`);
    assert.ok(getHintContent(hk)?.title, `hints.js missing ${hk}`);
  }

  const qrSrc = fs.readFileSync(path.join(websDir, 'src/components/QrCodeModal.vue'), 'utf8');
  assert(qrSrc.includes('usePluginModalPosition') && qrSrc.includes(':style="modalStyle"'), 'QrCodeModal must align vertically & horizontally within the plugin body');

  const overlaySrc = fs.readFileSync(path.join(websDir, 'src/components/GlobalOverlays.vue'), 'utf8');
  assert(!overlaySrc.includes('uiState.latencySettings.open'), 'GlobalOverlays must defer LatencySettingsModal Escape handling to useModalA11y stack');
  assert(overlaySrc.includes('toastStackStyle') && overlaySrc.includes('applyWidth: false') && !overlaySrc.includes('top: 22px;'), 'GlobalOverlays toast stack must center within visible fancyss plugin body instead of top browser edge');
});

// 14. Empty-node guided onboarding restrictions & unified 3-button CTA (Account / Nodes / Update / Addons / AppShell)
test('Empty-node mode restricts non-onboarding tabs, disables 4 status buttons, trims Update/Addons/Nodes, and unifies 3 CTA buttons', () => {
  const hostSrc = fs.readFileSync(path.join(websDir, 'src/runtime/host.js'), 'utf8');
  assert(hostSrc.includes('export const EMPTY_NODE_ALLOWED_TABS = new Set([0, 1, 7, 9])'), 'host.js must export EMPTY_NODE_ALLOWED_TABS for Account/Nodes/Update/Addons');
  assert(hostSrc.includes('!EMPTY_NODE_ALLOWED_TABS.has(idx)'), 'host.js switchTab must block restricted tabs when nodeCount === 0');
  assert(!hostSrc.includes('if (node_nu === 0 && !emptyNodePopped) showEmptyNodeDialog()'), 'host.js message_show must not auto-pop redundant empty-node modal on page load');

  const shellSrc = fs.readFileSync(path.join(websDir, 'src/components/AppShell.vue'), 'utf8');
  assert(shellSrc.includes('isEmptyNodeMode') && shellSrc.includes('EMPTY_NODE_ALLOWED_TABS') && shellSrc.includes(':disabled="isTabDisabled(t.id)"'), 'AppShell must lock non-onboarding tabs when nodeCount === 0');
  assert(shellSrc.includes('v-if="!isEmptyNodeMode" class="fss-hero-mode-chip"'), 'AppShell must hide proxy mode chip when nodeCount === 0');
  assert(shellSrc.includes('!isEmptyNodeMode && openShuntCheck()'), 'AppShell must disable hero button for openShuntCheck() in empty-node mode');
  assert(shellSrc.includes('@click="get_proc_status()"'), 'AppShell must allow opening ProcStatusDashboardModal even in empty-node mode');
  assert(shellSrc.includes('@click="fssUi.openPluginUpdate()"'), 'AppShell must open PluginUpdateModal from hero 检查更新 button even in empty-node mode');
  assert(!shellSrc.includes('lookup_status_log'), 'AppShell must remove retired status history button');

  const accSrc = fs.readFileSync(path.join(websDir, 'src/components/AccountSettingsApp.vue'), 'utf8');
  const nodesSrc = fs.readFileSync(path.join(websDir, 'src/components/NodesApp.vue'), 'utf8');
  assert(nodesSrc.includes('v-if="totalNodeCount > 0" class="fss-kv-card fss-nodes-deck"'), 'NodesApp must hide fss-nodes-deck when totalNodeCount === 0');
  for (const [name, src] of [['AccountSettingsApp', accSrc], ['NodesApp', nodesSrc]]) {
    const idxSub = src.indexOf('<span>配置机场订阅</span>');
    const idxMan = src.indexOf('<span>手动添加节点</span>');
    const idxRec = src.indexOf('<span>高速机场推荐</span>');
    assert(idxSub > 0 && idxMan > idxSub && idxRec > idxMan, `${name} empty state must order CTA buttons: 配置机场订阅 -> 手动添加节点 -> 高速机场推荐`);
    assert(src.includes('shellState.notices?.adsUrl1'), `${name} must bind 高速机场推荐 to 3.5.11 fancyss_msg.json adsUrl1`);
  }

  const updSrc = fs.readFileSync(path.join(websDir, 'src/components/UpdateManagerApp.vue'), 'utf8');
  assert(updSrc.includes('const noNodes = computed(') && updSrc.includes('<template v-if="!noNodes">\n      <!-- Band 1: Rules Update -->'), 'UpdateManagerApp must hide Rules Update section when noNodes');
  assert(updSrc.includes('<div v-if="!noNodes" class="fss-danger-strip">'), 'UpdateManagerApp must hide bulk cleanup row when noNodes');
  const emptySubStart = updSrc.indexOf('<div v-else-if="!profiles.length" class="fss-sub-empty">');
  const profListStart = updSrc.indexOf('<div v-else class="fss-prof-list">');
  const promoPos = updSrc.indexOf('class="fss-sub-promo"');
  assert(emptySubStart > 0 && promoPos > emptySubStart && promoPos < profListStart, 'UpdateManagerApp must place promo banner inside empty-subscription container so it hides once any subscription exists');

  const confSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_conf.sh'), 'utf8');
  const archSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_shunt_archive.sh'), 'utf8');
  assert(archSh.includes('fss_archive_init_empty()') && confSh.includes('fss_archive_init_empty /koolshare/bin/node-tool /koolshare/bin/jq /koolshare/configs'), 'ss_conf.sh remove_now must re-initialize clean native empty archive to avoid protected-mode warning after reset');

  const addonsSrc = fs.readFileSync(path.join(websDir, 'src/components/AddonsApp.vue'), 'utf8');
  assert(addonsSrc.includes('const noNodes = computed(') && addonsSrc.includes('<div v-if="!noNodes" class="fss-kv-row">\n        <div class="fss-kv-key"><HintLabel text="导出与离线打包"') && addonsSrc.includes('<template v-if="!noNodes">\n      <!-- Band 2: Reboot Cron Schedule -->'), 'AddonsApp must expose only Restore and Reset rows when noNodes');
});

// 15. Plan A: Airport special-DNS latency gate when plugin is stopped & removal of ephemeral wt-xray-dns stack
test('Plan A gates airport special-DNS node tests while plugin is stopped, removes ephemeral wt-xray-dns, and hot-reloads DNS on airport change', () => {
  assert.deepEqual(formatLatency('need_enable'), { text: '需启用', level: 'na' });

  const webtestSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_webtest.sh'), 'utf8');
  assert(!webtestSh.includes('wt-xray-dns') && !webtestSh.includes('wt_prepare_airport_dns_hosts'), 'ss_webtest.sh must remove complex ephemeral wt-xray-dns stack');
  assert(webtestSh.includes('wt_service_is_running()') && webtestSh.includes('wt_get_need_enable_airports_json()') && webtestSh.includes('wt_node_needs_enable_for_airport_dns()'), 'ss_webtest.sh must implement Plan A gate helpers');
  assert(webtestSh.includes('wt_skip_need_enable.txt') && webtestSh.includes('NEED_ENABLE\\t') && webtestSh.includes('v == "need_enable"'), 'ss_webtest.sh must skip special-DNS airport nodes in batch/group/single when stopped and mark need_enable');

  const commonSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_node_common.sh'), 'utf8');
  assert(commonSh.includes('fss_sync_airport_special_dbus()') && commonSh.includes('fss_data_airport_special_ids'), 'ss_node_common.sh must mirror active airport_special.list to fss_data_airport_special_ids');

  const hostSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_shunt_host.sh'), 'utf8');
  const engineSh = fs.readFileSync(path.join(repoDir, 'fancyss/ss/ss_shunt_engine.sh'), 'utf8');
  assert(hostSh.includes('host_engine dns-reload "$ingress"'), 'ss_shunt_host.sh host_refresh_node_direct_dns must hot-reload DNS when plugin is running');
  assert(engineSh.includes('( cd "$stg" && host_prepare_airport_dns )') && engineSh.includes('bak_ap="airport.reloadbak.$$"'), 'ss_shunt_engine.sh host_dns_reload must regenerate airport DNS directory atomically');

  const hostJs = fs.readFileSync(path.join(websDir, 'src/runtime/host.js'), 'utf8');
  assert(hostJs.includes('fss_data_airport_special_ids') && hostJs.includes('node_needs_plugin_enable_for_test') && hostJs.includes('all_testable_nodes_need_enable') && hostJs.includes('clear_stale_need_enable_latency'), 'host.js must parse fss_data_airport_special_ids, gate single/group/all/auto webtests when stopped, and clear stale need_enable on enable');
  const selectCardBlock = hostJs.slice(hostJs.indexOf('w.select_node_card ='), hostJs.indexOf('w.select_default_node ='));
  assert(!selectCardBlock.includes('shellState.enabled = true'), 'select_node_card must not flip shellState.enabled to true while plugin is stopped');

  const nodesVue = fs.readFileSync(path.join(websDir, 'src/components/NodesApp.vue'), 'utf8');
  assert(nodesVue.includes("if (n.needsEnableForTest) return { text: '需启用'") && nodesVue.includes('is-need-enable-btn'), 'NodesApp must display 需启用 badge and muted button hint for airport special-DNS nodes when stopped');
});

// 16. TODO-7 / Virtual Nodes Unified Integration: merged into NodesApp & AccountSettingsApp (8 tabs), Hero gear StatusMonitorModal
test('TODO-7 integrates Virtual Nodes into NodesApp & AccountSettingsApp, retires standalone NodeGroupsApp tab, and moves status monitor to Hero gear modal', () => {
  assert(!fs.existsSync(path.join(websDir, 'src/components/NodeGroupsApp.vue')), 'Standalone NodeGroupsApp.vue must be retired after merging into NodesApp');

  const nodesSrc = fs.readFileSync(path.join(websDir, 'src/components/NodesApp.vue'), 'utf8');
  assert(nodesSrc.includes('is-vnode-sec') && nodesSrc.includes('fss-vnode-ghost') && nodesSrc.includes('fss-vnode-drawer'), 'NodesApp must render Virtual Nodes section, Ghost create card, and inline member drawer');
  assert(nodesSrc.includes('function isExitRunning(key)') && nodesSrc.includes('function isExitSelected(key)') && nodesSrc.includes('appliedMainKey') && nodesSrc.includes('pendingMainKey') && !nodesSrc.includes('Boolean(appliedMainGroupId)'), 'NodesApp must unify virtual and physical node highlight state so stale ssconf_basic_node never highlights when a virtual node is active');
  assert(nodesSrc.indexOf('is-vnode-sec') < nodesSrc.indexOf('v-for="sec in filteredSections"'), 'Virtual Nodes section must appear BEFORE local/subscription node sections');
  assert(nodesSrc.includes('hint-key="virtual_node_intro"') && nodesSrc.includes('commitProfilesImmediate') && nodesSrc.includes('clashModalStyle') && nodesSrc.includes('useModalA11y'), 'NodesApp must include virtual_node_intro hint, immediate save/apply, and plugin-aligned Clash import modal');
  assert(!nodesSrc.includes('<span>导入 Clash</span>'), 'NodesApp must hide visible Clash proxy-group import button until fancyss native subscription ships');

  const accSrc = fs.readFileSync(path.join(websDir, 'src/components/AccountSettingsApp.vue'), 'utf8');
  assert(!accSrc.includes('fss-acc-grp-banner'), 'AccountSettingsApp must remove legacy group takeover banner');
  assert(accSrc.includes('enabledVirtualNodes') && accSrc.includes('VNODE_PREFIX') && accSrc.includes('selectManualVNodeMember') && accSrc.includes('<GroupEditorModal'), 'AccountSettingsApp must allow selecting Virtual Nodes directly in main exit dropdown with inline summary/member panel');

  const editorSrc = fs.readFileSync(path.join(websDir, 'src/components/GroupEditorModal.vue'), 'utf8');
  assert(!editorSrc.includes('fss-probe-grid'), 'GroupEditorModal Step 3 must replace 3-column probe grid with Form-B KV rows');
  assert(editorSrc.includes('isManualStrategy') && editorSrc.includes('selectedMemberId') && editorSrc.includes('usePluginModalPosition') && editorSrc.includes("verticalAnchor: 'center'") && editorSrc.includes('fixedHeight: 620') && editorSrc.includes('backdrop-filter: blur(5px)') && editorSrc.includes('hint-key="node_group_fallback"') && editorSrc.includes('data-1p-ignore="true"'), 'GroupEditorModal must support manual strategy, center vertically inside plugin viewport with constant height and blur backdrop, Form-B KV rows, and autofill protection');

  const shellSrc = fs.readFileSync(path.join(websDir, 'src/components/AppShell.vue'), 'utf8');
  assert(!shellSrc.includes('NodeGroupsApp') && !shellSrc.includes("label: '节点分组'"), 'AppShell must remove standalone 节点分组 tab (8 tabs total)');
  assert(!shellSrc.includes('fss-hero-q-btn') && shellSrc.includes('fss-hero-node-pill') && shellSrc.includes('!isEmptyNodeMode && fssUi.openStatusMonitor()'), 'AppShell hero must open StatusMonitorModal from latency metrics, remove gear/history buttons, and render main node pill');

  assert(!fs.existsSync(path.join(websDir, 'src/components/StatusHistoryModal.vue')), 'StatusHistoryModal.vue must be removed');
  const smSrc = fs.readFileSync(path.join(websDir, 'src/components/StatusMonitorModal.vue'), 'utf8');
  assert(smSrc.includes('usePluginModalPosition') && smSrc.includes('useModalA11y') && smSrc.includes('hint-key="status_check"') && smSrc.includes('hint-key="status_interval"') && smSrc.includes('draft.bg') && smSrc.includes('furlMismatch') && smSrc.includes('GROUP_PROBE_URL_OPTIONS') && smSrc.includes('GROUP_CONNECTIVITY_URL_OPTIONS') && !smSrc.includes('国外状态历史'), 'StatusMonitorModal must expose background toggle, interval, independent 204 URL selects, cross-URL mismatch warning, and status_check hint without status history');

  const latSrc = fs.readFileSync(path.join(websDir, 'src/components/LatencySettingsModal.vue'), 'utf8');
  assert(latSrc.includes('furlMismatch') && latSrc.includes('shellState.statusMonitor?.furl') && latSrc.includes('主节点状态检测'), 'LatencySettingsModal must warn when foreign URL differs from main-node status monitor');
  assert(!editorSrc.includes('fss-ge-probe-note') && editorSrc.includes('node_group_probe_interval') && editorSrc.includes('node_group_probe_timeout') && editorSrc.includes('node_group_probe_sampling') && editorSrc.includes('node_group_max_rtt') && editorSrc.includes('node_group_tolerance') && editorSrc.includes('getStrategyProbeDefaults'), 'GroupEditorModal must move Xray-core probe note into hints, attach HintLabels to every probe field, and apply per-strategy defaults');
  for (const hk of ['node_group_probe', 'node_group_connectivity', 'node_group_probe_interval', 'node_group_probe_timeout', 'node_group_probe_sampling', 'node_group_max_rtt', 'node_group_tolerance']) {
    assert.ok(getHintContent(hk)?.title, `hints.js missing ${hk}`);
  }
  assert(JSON.stringify(getHintContent('node_group_probe')).includes('Xray-core') && JSON.stringify(getHintContent('node_group_probe')).includes('互不冲突'), 'node_group_probe hint must carry the Xray-core non-conflict explanation');

  const ovSrc = fs.readFileSync(path.join(websDir, 'src/components/GlobalOverlays.vue'), 'utf8');
  assert(ovSrc.includes('<StatusMonitorModal') && !ovSrc.includes('StatusHistoryModal'), 'GlobalOverlays must mount StatusMonitorModal and remove StatusHistoryModal');

  for (const hk of ['virtual_node_intro', 'node_group_main_exit', 'node_group_fallback', 'status_interval']) {
    assert.ok(getHintContent(hk)?.title, `hints.js missing ${hk}`);
  }
});

// 17. Unified Modal Positioning: all <=760px modals horizontally centered on plugin body; all wizard/tabbed modals fixed-top with steady height
test('All modals <=760px center horizontally against fancyss plugin body and all wizard/tabbed modals pin top anchor with fixedHeight', () => {
  const posSrc = fs.readFileSync(path.join(websDir, 'src/shunt/usePluginModalPosition.js'), 'utf8');
  assert(
    posSrc.includes("horizontalAlign = 'plugin'") && posSrc.includes('fixedHeight = 0') && posSrc.includes('Array.isArray(watchSources)'),
    'usePluginModalPosition must support horizontalAlign (plugin/page), fixedHeight, and array watchSources'
  );

  // Every modal <= 760px (except NodeEditorModal which has dedicated viewport alignment) must use usePluginModalPosition
  const pluginAlignedModals = [
    'GlobalOverlays.vue',
    'HelpAboutModal.vue',
    'XrayUpdateModal.vue',
    'NodeProtocolForm.vue',
    'AdvancedShuntApp.vue',
    'PresetManager.vue',
    'DeviceEditorModal.vue',
    'RuleEditorModal.vue',
    'TemplateModal.vue',
    'GroupEditorModal.vue',
    'NodesApp.vue',
    'DnsCacheModal.vue',
    'DnsTestModal.vue',
    'SmartDnsCustomModal.vue',
    'RulesDetailModal.vue',
    'SubscriptionEditorModal.vue',
    'SubscriptionLogModal.vue',
    'LatencySettingsModal.vue',
    'StatusMonitorModal.vue',
    'QrCodeModal.vue',
  ];
  for (const mf of pluginAlignedModals) {
    const src = fs.readFileSync(path.join(websDir, 'src/components', mf), 'utf8');
    assert(src.includes('usePluginModalPosition'), `${mf} must align horizontally with fancyss plugin body via usePluginModalPosition`);
  }

  // Variable-height tabbed modals anchor top + fixedHeight
  const fixedHeightTabbedModals = [
    'DnsCacheModal.vue',
    'RulesDetailModal.vue',
    'IngressGuideModal.vue',
  ];
  for (const mf of fixedHeightTabbedModals) {
    const src = fs.readFileSync(path.join(websDir, 'src/components', mf), 'utf8');
    assert(
      src.includes("verticalAnchor: 'top'"),
      `${mf} must anchor top edge to prevent vertical movement across tabs/steps`
    );
    assert(src.includes('fixedHeight:'), `${mf} must configure fixedHeight for steady layout across tabs/steps`);
  }
  // Constant-height wizard & diagnostic modals center vertically with fixedHeight
  for (const cf of ['GroupEditorModal.vue', 'DeviceEditorModal.vue', 'RuleEditorModal.vue', 'TemplateModal.vue', 'ProcStatusDashboardModal.vue']) {
    const src = fs.readFileSync(path.join(websDir, 'src/components', cf), 'utf8');
    assert(
      src.includes("verticalAnchor: 'center'") && src.includes('fixedHeight:'),
      `${cf} must vertically center with constant fixedHeight across steps`
    );
  }

  // Wide (>760px) tabbed modals stay page-centered horizontally while pinning top
  for (const wf of ['IngressGuideModal.vue', 'ProcStatusDashboardModal.vue']) {
    const src = fs.readFileSync(path.join(websDir, 'src/components', wf), 'utf8');
    assert(src.includes("horizontalAlign: 'page'"), `${wf} (>760px) must keep horizontalAlign: 'page'`);
  }

  // GroupEditorModal, NodesApp clashModal, NodeProtocolForm jsonSubModal & PresetManager must Teleport out of container-type: inline-size
  assert(fs.readFileSync(path.join(websDir, 'src/components/GroupEditorModal.vue'), 'utf8').includes('<Teleport to="body">'), 'GroupEditorModal must Teleport to body');
  assert(fs.readFileSync(path.join(websDir, 'src/components/NodeProtocolForm.vue'), 'utf8').includes('<Teleport to="body">'), 'NodeProtocolForm jsonSubModal must Teleport to body');
  assert(fs.readFileSync(path.join(websDir, 'src/components/NodesApp.vue'), 'utf8').includes('<Teleport to="body">'), 'NodesApp clashModal must Teleport to body');
  const advSrc = fs.readFileSync(path.join(websDir, 'src/components/AdvancedShuntApp.vue'), 'utf8');
  assert(advSrc.indexOf('<PresetManager') > advSrc.indexOf('<Teleport to="body">'), 'PresetManager must be mounted inside AdvancedShuntApp Teleport portal');
});

// 18. Fast boot waterfall: <head> static preload, defer scripts, DOMContentLoaded sync mount, parallel DBus hydration
test('Boot waterfall preloads Vue bundle in <head>, boots synchronously on DOMContentLoaded, and parallelizes DBus hydration', () => {
  const asp = fs.readFileSync(path.join(repoDir, 'fancyss/webs/Module_shadowsocks.asp'), 'utf8');
  const pageJs = fs.readFileSync(path.join(repoDir, 'fancyss/res/ss-shunt-page.js'), 'utf8');
  const hostJs = fs.readFileSync(path.join(websDir, 'src/runtime/host.js'), 'utf8');
  const buildSh = fs.readFileSync(path.join(repoDir, 'build.sh'), 'utf8');
  const accSrc = fs.readFileSync(path.join(websDir, 'src/components/AccountSettingsApp.vue'), 'utf8');

  // Static <head> stylesheet + defer script for Vue bundle (no query string on CSS!)
  assert(asp.includes('href="/res/app/shunt-v2.css"'), 'ASP must preload /res/app/shunt-v2.css directly in <head>');
  assert(!asp.includes('shunt-v2.css?'), 'ASP must not append query string to /res/app/shunt-v2.css (ASUS httpd 404)');
  assert(asp.includes('<script defer language="JavaScript" type="text/javascript" src="/res/app/shunt-v2.js?v=3.7.6"></script>'), 'ASP must defer-load /res/app/shunt-v2.js in <head>');

  // Non-render-blocking flag-emoji font CSS & removal of unused blocking firmware scripts
  assert(asp.includes('href="/res/flag-emoji.css" media="print" onload="this.media=\'all\'"'), 'flag-emoji.css must load non-render-blocking');
  for (const unused of ['/help.js', '/validator.js', 'usp_style.css']) {
    assert(!asp.includes(unused), `ASP must omit unused blocking firmware asset ${unused}`);
  }

  // DOMContentLoaded boot + delayed boot loading fade-in (no flash on normal load)
  assert(asp.includes("document.addEventListener('DOMContentLoaded', init)"), 'ASP must boot on DOMContentLoaded');
  assert(asp.includes('opacity: 0; animation: fssBootFade'), '#fss_boot_loading must delay opacity fade-in to prevent flash');

  // ss-shunt-page.js synchronous fast path & zero duplicate injection
  assert(pageJs.includes('function bundleApiValid(app)'), 'ss-shunt-page.js must validate preloaded bundle via bundleApiValid');
  assert(pageJs.includes('if (bundleApiValid(w.FssShuntV2) && cssMatches(w.FssShuntV2))'), 'ss-shunt-page.js must short-circuit synchronously when <head> preloaded assets match');

  // host.js prefers WS dbus-bundle and falls back to parallelizing all 4 HTTP DBus reads
  assert(
    hostJs.includes('function apply_fss_bundle_results(')
      && hostJs.includes('function fetch_dbus_bundle_or_http(')
      && hostJs.includes("fetch_dbus_json($, '/_api/ss', ssExtraOpts)")
      && hostJs.includes("fetch_dbus_json($, '/_api/ss_subprof_')"),
    'host.js must support WS dbus-bundle with parallel /_api/ss, /_api/fss_data, /_api/fss_node, /_api/ss_subprof_ fallback'
  );

  // AccountSettingsApp suppresses empty-node flash before initial DBus hydration finishes
  assert(accSrc.includes('isBootHydrating') && accSrc.includes('fss-acc-hydrating') && accSrc.includes('mainTargetHint') && accSrc.includes('canUseBootVNodeCache'), 'AccountSettingsApp must render instant boot bypass for confirmed main physical node / verified virtual node cache while still gating unknown boot states');
  const poolSrc = fs.readFileSync(path.join(websDir, 'src/components/DevicePoolPicker.vue'), 'utf8');
  assert(poolSrc.includes('tailscalePeersLoaded') && poolSrc.includes('refresh-tailscale') && poolSrc.includes('强制刷新'), 'DevicePoolPicker must hide Tailscale count until loaded and expose force-refresh button');
  const adminJs = fs.readFileSync(path.join(repoDir, 'fancyss/res/ss-admin.js'), 'utf8');
  assert(adminJs.includes('startingFromOff') && adminJs.includes('logOpenDelayMs') && adminJs.includes('expectedUi') && adminJs.includes('scopeHint'), 'ss-admin.js must show tier-predicted hot-toast/log feedback immediately on save & delay log modal briefly for master switch transition');
  assert(hostJs.includes('fromMasterSwitch') && hostJs.includes('toggledMaster') && hostJs.includes('predictApplyUiMode'), 'host.js must optimistically toggle shellState.enabled on master switch and predict hot-reload vs cold-restart UI mode');

  // build.sh stamps ?v=${VERSION} onto both Module_shadowsocks.asp and ss-shunt-page.js
  assert(buildSh.includes('./shadowsocks/webs/Module_shadowsocks.asp ./shadowsocks/res/ss-shunt-page.js'), 'build.sh must stamp shunt-v2.js?v=${VERSION} in both ASP and ss-shunt-page.js');
});

// 19. Auto latency refresh on entering Tab 1 & aligned speed icon button on untested nodes
test('Switching to Nodes tab triggers auto latency refresh and untested nodes use aligned speed icon', () => {
  const hostJs = fs.readFileSync(path.join(websDir, 'src/runtime/host.js'), 'utf8');
  const nodesVue = fs.readFileSync(path.join(websDir, 'src/components/NodesApp.vue'), 'utf8');
  const webtestSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_webtest.sh'), 'utf8');

  assert(hostJs.includes('function maybe_start_node_latency_auto_refresh()'), 'host.js must define maybe_start_node_latency_auto_refresh');
  const switchTabBlock = hostJs.slice(hostJs.indexOf('export function switchTab('), hostJs.indexOf('export function call_script_api('));
  assert(switchTabBlock.includes('maybe_start_node_latency_auto_refresh()'), 'switchTab(1) must trigger maybe_start_node_latency_auto_refresh');

  assert(!nodesVue.includes("formatNodeLatency(n).text || '测速'"), 'NodesApp must render speed icon instead of literal 测速 text for untested nodes');
  assert(nodesVue.includes("['fss-nc-tool', 'fss-nc-lat-btn']") && nodesVue.includes('<FssIcon v-else name="speed" size="xs" />'), 'NodesApp must align untested latency button with QR/edit .fss-nc-tool icons');

  assert(!webtestSh.includes('TS_LST=$(/bin/date -r "${WT_WEBTEST_FILE}"'), 'ss_webtest.sh webtest_web must not mistake single-node test mtime for a completed batch timestamp');
});

// 20. NodesApp empty-vnode default collapse, persisted collapse state, and smart active-node auto-scroll
test('NodesApp collapses empty virtual nodes, persists section collapse states, and auto-scrolls to active node', () => {
  const nodesVue = fs.readFileSync(path.join(websDir, 'src/components/NodesApp.vue'), 'utf8');

  assert(nodesVue.includes("const COLLAPSE_STORAGE_KEY = 'fss_nodes_collapsed_sections_v1'"), 'NodesApp must persist section collapse state in localStorage');
  assert(nodesVue.includes('loadPersistedCollapseMap') && nodesVue.includes('savePersistedCollapseMap'), 'NodesApp must load and save persisted section collapse states');
  assert(nodesVue.includes('{ ...loadPersistedCollapseMap(), __vnodes__: true }'), 'NodesApp must default empty virtual nodes section to collapsed');
  assert(nodesVue.includes('__vnodes__: hasVNodes ? next : true'), 'toggleCollapseAll must keep empty virtual nodes section collapsed');

  assert(nodesVue.includes('data-fss-sec-key="__vnodes__') && nodesVue.includes(':data-fss-node-id="n.id"') && nodesVue.includes(':data-fss-vnode-id="item.group.id"'), 'NodesApp cards and rows must expose data-fss-* attributes for active-node auto-scroll');
  assert(nodesVue.includes('async function scrollToActiveNode()') && nodesVue.includes('if (collapsedSections.value[target.secKey]) return;'), 'scrollToActiveNode must skip collapsed sections');
  assert(nodesVue.includes('(nodeBottom - secTop + 8) <= boxH') && nodesVue.includes('nodeCenter - headH - (boxH - headH) / 2'), 'scrollToActiveNode must align group header when header+node fit and otherwise center active node below sticky header');
});

// 21. Unified virtual node visual styling & local node dashed ghost create card (top 添加节点 removed)
test('Virtual nodes match physical node visual palette and local nodes use dashed ghost create card instead of top 添加节点 button', () => {
  const nodesVue = fs.readFileSync(path.join(websDir, 'src/components/NodesApp.vue'), 'utf8');

  assert(!nodesVue.includes('.fss-node-sec.is-vnode-sec {'), 'Virtual nodes section must not override border color with purple');
  assert(!nodesVue.includes('.fss-sec-head.is-vnode-head {'), 'Virtual nodes header must not override background with purple');
  assert(!nodesVue.includes('.fss-nc-card.is-vnode {'), 'Virtual node cards must not use separate purple card background/border');
  const bandStart = nodesVue.indexOf('class="fss-kv-band fss-nodes-band"');
  const bandEnd = nodesVue.indexOf('<!-- Inline Virtual Node', bandStart);
  const topBandSlice = bandStart >= 0 ? nodesVue.slice(bandStart, bandEnd > bandStart ? bandEnd : bandStart + 1800) : '';
  assert(topBandSlice && !topBandSlice.includes('<span>添加节点</span>'), 'NodesApp top band must remove redundant 添加节点 button');
  assert(nodesVue.includes('toggleQuickAddNode(expandedVNodeItem, cand)') && nodesVue.includes('commitQuickAddMembers(expandedVNodeItem)'), 'NodesApp virtual node drawer must support multi-select batch adding members');
  assert(nodesVue.includes('class="fss-nc-card fss-local-ghost"') && nodesVue.includes('<span>新建本地节点</span>'), 'Local nodes section must provide dashed ghost + 新建本地节点 card');
  assert(nodesVue.includes('fss-nt-lghost') && nodesVue.includes('EMPTY_LOCAL_SECTION_KEY'), 'Table view and empty-local fallback must provide local node creation entry');
});

// 22. Interactive feedback on testBusy icon clicks & stopped-state current-node clearing
test('NodesApp gives toast feedback on testBusy clicks and ss_shunt_catalog clears main slot when disabled', () => {
  const nodesVue = fs.readFileSync(path.join(websDir, 'src/components/NodesApp.vue'), 'utf8');
  const hostJs = fs.readFileSync(path.join(websDir, 'src/runtime/host.js'), 'utf8');
  const catalogSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_shunt_catalog.sh'), 'utf8');

  assert(nodesVue.includes('function notifyBusyAction('), 'NodesApp must define notifyBusyAction for interactive feedback during webtest');
  assert(nodesVue.includes('handleTestSingle(n.id)') && nodesVue.includes("notifyBusyAction('编辑节点')") && nodesVue.includes("notifyBusyAction('删除节点')"), 'NodesApp must wire click feedback on speed, edit, and delete icons during webtest');
  assert(nodesVue.includes('is-busy-disabled') && !nodesVue.includes(':disabled="testBusy && !isTransientLat'), 'NodesApp must use soft-disabled styling instead of native disabled so clicks emit toast feedback');
  assert(hostJs.includes('正在进行节点测速，请等待完成或先点击「停止测速」'), 'host.js latency handlers must emit warning toast instead of silently returning when busy');

  assert(catalogSh.includes('if [ "$enabled" != "0" ]; then') && catalogSh.includes('dbus remove fss_node_current'), 'ss_shunt_catalog.sh must allow deleting saved current node when ss_basic_enable=0 and clear main slot instead of auto-promoting');
});

// 23. State-aware deletion, awaiting-main slot, live shunt store reload, and unified virtual-node model
test('State-aware deletion policy, awaiting-main display, silent shunt reload, and unified virtual-node wizard/removal', () => {
  const evalList = evaluateGroupMembers(
    {
      id: 'grp_hk',
      name: 'HK',
      strategy: 'least_load',
      members: [{ node_id: '1', identity: 'id1', label_snapshot: '🇭🇰 香港 01' }],
    },
    [
      { id: '1', identity: 'id1', type: 3, name: '🇭🇰 香港 01' },
      { id: '2', identity: 'id2', type: 3, name: '🇭🇰 香港 02' },
    ]
  );
  assert.deepEqual(evalList.validMembers.map((m) => m.nodeId), ['1']);
  assert.equal(GROUP_PROBE_URL_OPTIONS.length, 12);

  const advVue = fs.readFileSync(path.join(websDir, 'src/components/AdvancedShuntApp.vue'), 'utf8');
  const flowVue = fs.readFileSync(path.join(websDir, 'src/components/FlowBoard.vue'), 'utf8');
  const accVue = fs.readFileSync(path.join(websDir, 'src/components/AccountSettingsApp.vue'), 'utf8');
  const nodesVue = fs.readFileSync(path.join(websDir, 'src/components/NodesApp.vue'), 'utf8');
  const grpModalVue = fs.readFileSync(path.join(websDir, 'src/components/GroupEditorModal.vue'), 'utf8');
  const storeJs = fs.readFileSync(path.join(websDir, 'src/shared/useShuntStore.js'), 'utf8');
  const shuntPageJs = fs.readFileSync(path.join(repoDir, 'fancyss/res/ss-shunt-page.js'), 'utf8');
  const adminJs = fs.readFileSync(path.join(repoDir, 'fancyss/res/ss-admin.js'), 'utf8');

  assert(advVue.includes('主节点待选') && flowVue.includes('主节点待选') && accVue.includes('主节点待选') && nodesVue.includes('主节点待选'), 'All main-node surfaces must display 主节点待选 when cleared');
  assert(shuntPageJs.includes('scheduleSilentReload') && shuntPageJs.includes('editor.reload({ silent: true })'), 'ss-shunt-page.js must trigger silent reload on invalidation and Tab 6 activation');
  assert(adminJs.includes('window.fssShuntPage.invalidate()') && storeJs.includes('reload: (opts) => reloadFromBridge(opts)'), 'ss-admin.js and useShuntStore must refresh Advanced Shunt after full start/stop/delete without page reload');
  assert(storeJs.includes('isMember') && storeJs.includes('groupDetails') && !storeJs.includes('isDynamicMatch'), 'useShuntStore nodeReferenceMap must track unified virtual node members cleanly');
  assert(nodesVue.includes('runtimeState,') && nodesVue.includes('removeMemberFromVNode(expandedVNodeItem, m)') && !nodesVue.includes('已单独移出') && !nodesVue.includes('source_mode') && nodesVue.includes('fss-vd-vm-grid') && nodesVue.includes('grid-template-columns: repeat(4, minmax(0, 1fr))') && nodesVue.includes('scrollExpandedVNodeActiveIntoView'), 'NodesApp must destructure runtimeState, render Scheme B 4-col × 8-row member grid, and omit dynamic/excluded-bar complexity');
  assert(grpModalVue.includes("verticalAnchor: 'center'") && grpModalVue.includes('fixedHeight: 620') && grpModalVue.includes('GROUP_PROBE_URL_OPTIONS') && grpModalVue.includes('GROUP_CONNECTIVITY_URL_OPTIONS') && grpModalVue.includes('form.probe.max_rtt_ms') && grpModalVue.includes('form.probe.tolerance_pct') && grpModalVue.includes('v-if="isLeastLoadStrategy"') && grpModalVue.includes('selectAllFiltered') && grpModalVue.includes('protoFilter') && grpModalVue.includes('includeRegex') && grpModalVue.includes('nodeSections') && grpModalVue.includes('mergedNodes') && grpModalVue.includes('fss-regex-clear') && grpModalVue.includes('fss-step-line') && grpModalVue.includes('generateDefaultGroupName') && grpModalVue.includes("strategy: 'least_load'") && !grpModalVue.includes('source_mode') && !grpModalVue.includes('exclude_regex'), 'GroupEditorModal must center vertically with constant height, centered 3-step bar, least_load default, auto strategy naming, host nodeSections, and leastLoad-only RTT/tolerance gating');
  assert(accVue.includes(':node-sections="nodesHostSnapshot?.sections || []"') && accVue.includes(':existing-groups="nodeGroups"') && nodesVue.includes(':node-sections="nodesHostSnapshot?.sections || []"') && nodesVue.includes(':existing-groups="nodeGroups"') && nodesVue.includes('quickAddSourceOptions') && nodesVue.includes('toggleQuickAddDrawer'), 'AccountSettingsApp and NodesApp must pass host nodeSections and existingGroups into GroupEditorModal and use host source aliases in quick-add');
  assert(storeJs.includes('const partialCatalog = ref(false);') && storeJs.includes('bridge.loadProfiles({ usePrefetch: false })'), 'useShuntStore must track partialCatalog separately and retry/fallback on catalog hydration failure');
  const adminViewsSh = fs.readFileSync(path.join(repoDir, 'fancyss/scripts/ss_admin_views.sh'), 'utf8');
  assert(adminViewsSh.includes('length(s)>=768') && adminViewsSh.includes('fflush()'), 'ss_admin_views.sh must emit atomic <=768-char DATA lines with fflush() for ws-tool compatibility');
  assert(accVue.includes('grid-template-columns: repeat(4, minmax(0, 1fr))') && accVue.includes('--vm-max-rows: 8') && accVue.includes('scrollActiveVNodeMemberIntoView') && accVue.includes('stageRemoveVNodeMember') && !accVue.includes('stageRestoreDynamicMember') && !accVue.includes('动态正则筛选'), 'AccountSettingsApp must render Scheme B 4-col × 8-row grid without dynamic/excluded badges');
  assert(getHintContent('node_group_member_cap')?.title && getHintContent('node_group_connectivity')?.title && getHintContent('node_group_least_load_tune')?.title, 'virtual node cap, connectivity and leastLoad tuning hints must exist');
  assert(getHintContent('shunt_kernel_flow')?.tabs?.length === 2 && getHintContent('shunt_xray_flow')?.tabs?.length === 2 && JSON.stringify(getHintContent('shunt_xray_flow')).includes('xtls.github.io/config/routing.html'), 'shunt_kernel_flow and shunt_xray_flow hints with Xray official docs link must exist');
  assert(advVue.includes('流量总计') && !advVue.includes('节点总计') && !advVue.includes('>试算路径<') && !advVue.includes('>导入模板<') && advVue.includes(':wblist-counts="wblistCounts"') && advVue.includes(':node-sections="nodeSections"'), 'AdvancedShuntApp topbar must be streamlined and pass wblistCounts + nodeSections');
  assert(flowVue.includes('内核分流') && !flowVue.includes('决定哪些流量进入 Xray') && flowVue.includes('Xray 分流') && !flowVue.includes('Xray 选出口') && flowVue.includes('v-if="showKernelZone" class="fss-bridge-pill"') && flowVue.includes('hint-key="shunt_kernel_flow"') && flowVue.includes('hint-key="shunt_xray_flow"') && flowVue.includes('__sys_white__') && flowVue.includes('__sys_black__') && flowVue.includes('__ondemand_direct__') && !flowVue.includes('fss-fallthrough-bar'), 'FlowBoard must rename zones with hints, hide bridge pill on collapse, draw conditional whitelist/blacklist/catch-all directly in SVG, and remove bottom fallthrough bar');
  const presetMgrVue = fs.readFileSync(path.join(websDir, 'src/components/PresetManager.vue'), 'utf8');
  assert(presetMgrVue.includes('fss-modal-head') && presetMgrVue.includes('confirmDelete') && !presetMgrVue.includes('window.confirm'), 'PresetManager must use standard modal shell and inline delete confirmation');
  const guideVue = fs.readFileSync(path.join(websDir, 'src/components/IngressGuideModal.vue'), 'utf8');
  assert(!guideVue.includes('方案 D'), 'IngressGuideModal must not expose internal development codenames');

  // TODO-8 Phase 2: clean wblist/catch-all cards, WblistInspectModal, OutboundTargetPicker 3-action buttons, unified 1-5 / 1-3 rule wizard
  assert(!flowVue.includes('customBlackDesc') && !flowVue.includes('customWhiteDesc') && !flowVue.includes('fss-rule-def-edit') && flowVue.includes("emit('inspect-wblist', 'black')") && flowVue.includes("emit('inspect-wblist', 'white')"), 'FlowBoard must omit black/white sub-descriptions & 改出站 on catch-all, and emit inspect-wblist on click');
  assert(!flowVue.includes('拖拽调优先级') && !flowVue.includes('点击更换 · 拖动排序') && !flowVue.includes("'改出站'") && flowVue.includes('fss-out-group-traffic') && flowVue.includes('fss-gate-entry-svg') && flowVue.includes('isGroupAggregate'), 'FlowBoard must remove col-sub helper text & outbound 改出站, display aggregated traffic on virtual node cards, and render collapsed kernel gate entry flow line');
  assert(flowVue.includes('iptables 匹配规则') && !flowVue.includes('● 进 · ○ 未命中下流') && !flowVue.includes('>固定位置<') && flowVue.includes('导入 Xray 核心，可在下方精细分流') && !flowVue.includes('拦截 UDP443') && !flowVue.includes('fss-quic-ico') && flowVue.includes('v-if="!showKernelZone && bridgeGeom.path"'), 'FlowBoard kernel zone must align headings, hide inboundTag & QUIC subtext/shield, and show collapsed hollow amber exit dot');
  const gateVue = fs.readFileSync(path.join(websDir, 'src/components/DeviceGate.vue'), 'utf8');
  const cardVue = fs.readFileSync(path.join(websDir, 'src/components/DeviceCard.vue'), 'utf8');
  assert(gateVue.includes('height: var(--fss-mode-height, 26px)'), 'DeviceGate 入口闸门 badge must match select/ModePicker height');
  assert(cardVue.includes('margin-left: 46px'), 'DeviceCard member bar must leave exposed left channel for gate flow line');
  assert(JSON.stringify(getHintContent('main_node')).includes('单独更改兜底出站'), 'main_node hint must accurately note default fallback only applies if user did not change fallback outbound');
  const wblistModalVue = fs.readFileSync(path.join(websDir, 'src/components/WblistInspectModal.vue'), 'utf8');
  assert(wblistModalVue.includes('bing.com') && wblistModalVue.includes('proxyNewb') && wblistModalVue.includes('jump-edit') && advVue.includes('WblistInspectModal') && advVue.includes('openWblistInspect'), 'WblistInspectModal must display live black/white domains & IPs including proxyNewb and integrate into AdvancedShuntApp');
  const pickerVue = fs.readFileSync(path.join(websDir, 'src/components/OutboundTargetPicker.vue'), 'utf8');
  assert(pickerVue.includes('data-action="proxy"') && pickerVue.includes('data-action="direct"') && pickerVue.includes('data-action="block"') && !pickerVue.includes('<option value="direct"') && !pickerVue.includes('<option value="block"'), 'OutboundTargetPicker must use 3 explicit action buttons (节点/直连/屏蔽) and keep direct/block out of the node select');
  const builderVue = fs.readFileSync(path.join(websDir, 'src/components/RuleBuilderSteps.vue'), 'utf8');
  const devModalVue = fs.readFileSync(path.join(websDir, 'src/components/DeviceEditorModal.vue'), 'utf8');
  const ruleModalVue = fs.readFileSync(path.join(websDir, 'src/components/RuleEditorModal.vue'), 'utf8');
  assert(builderVue.includes('groupBuiltinPresets') && builderVue.includes('getPresetAssetLinks') && builderVue.includes('Fancyss 上游规则文件') && builderVue.includes('OutboundTargetPicker'), 'RuleBuilderSteps must group presets by category, show fancyss rules_ng2 upstream links, and use OutboundTargetPicker');
  assert(devModalVue.includes('新建设备分流') && devModalVue.includes('创建设备分流') && devModalVue.includes('requiresDeviceSelection') && devModalVue.includes('canProceedFromStep1') && devModalVue.includes('OutboundTargetPicker') && !devModalVue.includes('RuleBuilderSteps') && advVue.includes('+ 新建设备分流'), 'DeviceEditorModal must be a clean 3-step 新建设备分流 wizard requiring >=1 device and without embedding Xray rule authoring');
  assert(!kernelModeOptions(7).some((m) => m.value === 6) && !devModalVue.includes('回国模式') && !JSON.stringify(getHintContent('mode')).includes('回国模式') && !JSON.stringify(getHintContent('main_node')).includes('回国'), 'mode 6 (回国模式) must be hidden from all UI mode pickers and hints until verified');
  assert(ruleModalVue.includes('RuleBuilderSteps') && ruleModalVue.includes('fallbackWidth: () => (props.mode === \'rule\' ? 760 : 580)') && ruleModalVue.includes('OutboundTargetPicker'), 'RuleEditorModal must share RuleBuilderSteps at 760px width and use OutboundTargetPicker');

  // Verify schema preset categorization & fancyss GitHub rules_ng2 URLs
  const samplePresets = [
    { id: 'ai', policy: 'proxy', site: ['ai'], ip: [] },
    { id: 'youtube', policy: 'proxy', site: ['youtube'], ip: [] },
    { id: 'networktest', policy: 'proxy', site: ['networktest'], ip: [] },
    { id: 'google-cn', policy: 'direct', site: ['google-cn'], ip: [] },
    { id: 'chnlist', policy: 'direct', site: ['cn'], ip: ['cn', 'private'] },
  ];
  const grouped = groupBuiltinPresets(samplePresets);
  assert.deepEqual(grouped.map((g) => g.label), ['代理与平台', '流媒体与娱乐', '网络与工具', '直连推荐']);
  assert.deepEqual(grouped[3].items.map((x) => x.id), ['chnlist', 'google-cn']);
  const cnLinks = getPresetAssetLinks(samplePresets[4]);
  assert.equal(cnLinks.site[0].url, 'https://github.com/hq450/fancyss/blob/3.0/rules_ng2/site/cn.txt');
  assert.deepEqual(cnLinks.ip.map((x) => x.url), [
    getPresetRuleGithubUrl('ip', 'cn'),
    getPresetRuleGithubUrl('ip', 'private'),
  ]);
});

console.log(`full-vue-shell.test.mjs: ${passed} tests passed!`);
