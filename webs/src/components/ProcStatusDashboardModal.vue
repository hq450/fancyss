<script setup>
import { ref, computed, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import { uiState, fssUi } from '../runtime/ui-state.js';
import {
  close_proc_status,
  load_proc_status_net,
  run_proc_status_probe,
  refresh_proc_status,
} from '../runtime/host.js';
import {
  buildProcStatusHtmlReport,
  buildProcStatusMarkdownReport,
  fallback_copy_text,
  formatDiagBytes,
  formatDiagDuration,
  formatDiagKb,
  sanitizeProcStatusData,
} from '../runtime/utils.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';

defineProps({
  skin: { type: String, default: 'ASUSWRT' },
});

const modalRef = ref(null);
const activeSubTab = ref('overview'); // overview | processes | network | binaries
const sanitize = ref(true);
const copied = ref(false);
const exporting = ref(false);
const checksExpanded = ref(false);
const ipFamily = ref('v4'); // v4 | v6
const fwSearch = ref('');
const fwActiveOnly = ref(false);
const fwExpandAll = ref(false);
const copiedChainKey = ref('');
const probeLogsOpen = ref(false);

const st = computed(() => uiState.procStatus);
const { modalStyle } = usePluginModalPosition(() => st.value.open, modalRef, {
  fallbackWidth: 960,
  matchViewportWidth: false,
  horizontalAlign: 'page',
  verticalAnchor: 'center',
  maxHeightRatio: 0.92,
  fixedHeight: 775,
});

// Reset sub-state when modal opens
watch(() => st.value.open, (isOpen) => {
  if (isOpen) {
    activeSubTab.value = 'overview';
    checksExpanded.value = false;
    fwSearch.value = '';
    fwActiveOnly.value = false;
    fwExpandAll.value = false;
    ipFamily.value = 'v4';
    probeLogsOpen.value = false;
  }
});

// Stage-2 lazy fetch when user switches to "网络与规则"
watch(activeSubTab, (tab) => {
  if (tab === 'network' && st.value.open && !st.value.net && !st.value.netLoading) {
    load_proc_status_net(false);
  }
});

// Sanitized or raw structured views
const viewData = computed(() =>
  sanitizeProcStatusData(st.value.lite, st.value.net, st.value.probe, sanitize.value)
);
const lite = computed(() => viewData.value.lite);
const net = computed(() => viewData.value.net);
const probe = computed(() => viewData.value.probe);

const sys = computed(() => lite.value?.system || {});
const rt = computed(() => lite.value?.runtime || {});
const sh = computed(() => rt.value.shunt || {});
const dns = computed(() => rt.value.dns || {});
const nw = computed(() => rt.value.network || {});
const fw = computed(() => lite.value?.firewallSummary || {});
const checks = computed(() => lite.value?.checks || []);
const procItems = computed(() => lite.value?.processes?.items || []);
const totalRssKb = computed(() => lite.value?.processes?.totalRssKb || 0);
const binItems = computed(() => lite.value?.binaries?.items || []);

const runningProcCount = computed(() => procItems.value.filter((p) => p.running).length);
const checkCounts = computed(() => {
  let err = 0; let warn = 0; let ok = 0; let info = 0;
  for (const c of checks.value) {
    if (c.level === 'err') err++;
    else if (c.level === 'warn') warn++;
    else if (c.level === 'ok') ok++;
    else info++;
  }
  return { err, warn, ok, info, hasIssue: err > 0 || warn > 0 };
});

// Auto-expand checks if issues exist
const showChecksList = computed(() => checkCounts.value.hasIssue || checksExpanded.value);

const transportLabel = computed(() => {
  if (st.value.transport === 'ws') return 'WS :803';
  if (st.value.transport === 'http') return 'HTTP /_api/';
  if (st.value.transport === 'mock') return '预览模拟';
  return '';
});

const tproxyDiag = computed(() => {
  const v4Active = fw.value.tproxyV4Active !== undefined
    ? Boolean(fw.value.tproxyV4Active)
    : Boolean(fw.value.mangleReady && nw.value.udpTproxy);
  const v6Active = Boolean(fw.value.tproxyV6Active);
  if (!v4Active && !v6Active) {
    return { active: false, v4Active: false, v6Active: false, missing: false, text: '关闭' };
  }
  const parts = [];
  let missing = false;
  if (v4Active) {
    if (fw.value.policyRuleV4Ready) parts.push('v4 ✓');
    else { parts.push('v4 缺失'); missing = true; }
  }
  if (v6Active) {
    if (fw.value.policyRuleV6Ready) parts.push('v6 ✓');
    else { parts.push('v6 缺失'); missing = true; }
  }
  return {
    active: true,
    v4Active,
    v6Active,
    missing,
    text: `开启 · 策略路由 ${parts.join(' / ')}`,
  };
});

// Compact 4-stage pipeline nodes for overview strip
const pipelineNodes = computed(() => {
  const l = lite.value;
  if (!l) return [];
  const enabled = Boolean(l.enabled);
  const coreProcs = procItems.value.filter((p) => p.group === 'core' && p.running);
  const corePorts = coreProcs.flatMap((p) => p.ports || []);
  const dnsProc = procItems.value.find((p) => p.group === 'dns');

  const tp = tproxyDiag.value;
  const fwTone = !enabled
    ? (fw.value.natReady || fw.value.mangleReady ? 'warn' : 'off')
    : (!fw.value.natReady && !fw.value.mangleReady) ? 'err'
    : tp.missing ? 'err'
    : 'ok';

  const coreTone = !enabled
    ? (coreProcs.length > 0 ? 'warn' : 'off')
    : (coreProcs.length > 0 && dnsProc?.running) ? 'ok' : 'err';

  const vn = rt.value.vnode;
  const exitTone = !enabled
    ? 'off'
    : (vn ? (vn.healthyCount > 0 ? 'ok' : (sh.value.xrayApiReady ? 'warn' : 'ok')) : 'ok');

  return [
    {
      id: 'lan',
      title: 'LAN 接入',
      icon: 'layers',
      tone: enabled ? 'ok' : 'off',
      main: nw.value.bridge || 'br0',
      sub: `${nw.value.ipv6Enabled ? (nw.value.ipv6Deferred ? 'IPv4 (v6待就绪)' : 'IPv4 + IPv6') : '纯 IPv4'} · ${sh.value.deviceGroupCount || 0} 组策略`,
      tab: 'overview',
    },
    {
      id: 'fw',
      title: '防火墙 / 规则',
      icon: 'shield',
      tone: fwTone,
      main: enabled
        ? (tp.active
          ? `TCP ${fw.value.tcpProxyPkts || '0'} · UDP ${fw.value.udpProxyPkts || '0'}`
          : `TCP ${fw.value.tcpProxyPkts || '0'} · UDP 关`)
        : (fwTone === 'warn' ? '存在残留规则' : '已卸载'),
      sub: `ipset ${fw.value.ipsetCount ?? 0} 个 · ${
        tp.active
          ? (tp.missing ? 'TPROXY 路由缺失' : 'TPROXY 就绪')
          : 'TPROXY 未启用'
      }`,
      tab: 'network',
    },
    {
      id: 'core',
      title: 'DNS 与代理核心',
      icon: 'cpu',
      tone: coreTone,
      main: `${dns.value.planName || '-'} · ${rt.value.proxyCore || '-'}`,
      sub: enabled
        ? `${corePorts.length} 代理端口 · 合计 ${formatDiagKb(totalRssKb.value)}`
        : (coreProcs.length ? `残留 ${coreProcs.length} 个核心进程` : '已停止'),
      tab: 'processes',
    },
    {
      id: 'exit',
      title: rt.value.isVirtualNode ? '虚拟节点出口' : '主节点出口',
      icon: 'globe',
      tone: exitTone,
      main: rt.value.isVirtualNode
        ? (vn?.activeExitName || rt.value.nodeName || '-')
        : (rt.value.nodeName || '-'),
      sub: rt.value.isVirtualNode && vn
        ? `${vn.strategyName} · 健康 ${vn.healthyCount}/${vn.memberCount}${vn.activeExitDelayMs > 0 ? ` · ${vn.activeExitDelayMs}ms` : ''}${vn.lockedTarget ? ' · 已锁定' : ''}`
        : (rt.value.nodeType || '-'),
      tab: rt.value.isVirtualNode ? 'overview' : 'binaries',
    },
  ];
});

// Grouped processes for Tab 2
const groupedProcs = computed(() => {
  const groups = [
    { key: 'core', title: '代理核心与协议组件', items: [] },
    { key: 'dns', title: 'DNS 分流引擎', items: [] },
    { key: 'aux', title: '辅助与通信服务', items: [] },
  ];
  const map = Object.fromEntries(groups.map((g) => [g.key, g]));
  for (const p of procItems.value) {
    (map[p.group] || map.aux).items.push(p);
  }
  return groups.filter((g) => g.items.length > 0);
});

const memFancyssPct = computed(() => {
  const tot = Number(sys.value.mem?.totalKb || 0);
  if (!tot || !totalRssKb.value) return '0.0';
  return ((totalRssKb.value * 100) / tot).toFixed(1);
});

const BIN_FALLBACK_URLS = {
  xray: 'https://github.com/hq450/fancyss/tree/3.0/binaries/xray',
  'chinadns-ng': 'https://github.com/hq450/chinadns-ng',
  smartdns: 'https://github.com/hq450/fancyss/tree/3.0/binaries/smartdns/patches',
  'anytls-zig': 'https://github.com/hq450/anytls-zig',
  'tuic-client': 'https://github.com/Itsusinn/tuic',
  naive: 'https://github.com/klzgrad/naiveproxy',
  ipt2socks: 'https://github.com/zfl9/ipt2socks',
  'rss-local': 'https://github.com/shadowsocksrr/shadowsocksr-libev',
  'obfs-local': 'https://github.com/shadowsocks/simple-obfs',
  'shadow-tls-zig': 'https://github.com/hq450/shadow-tls-zig',
  dnsclient: 'https://github.com/hq450/fancyss/tree/3.0/tool/dnsclient-zig',
  'curl-fancyss': 'https://github.com/hq450/fancyss/tree/3.0/binaries/curl',
  'node-tool': 'https://github.com/hq450/node-tool',
  'sub-tool': 'https://github.com/hq450/sub-tool',
  'xapi-tool': 'https://github.com/hq450/xapi-tool',
  'status-tool': 'https://github.com/hq450/status-tool',
  statusctl: 'https://github.com/hq450/status-tool',
  'webtest-tool': 'https://github.com/hq450/webtest-tool',
  webtestctl: 'https://github.com/hq450/webtest-tool',
  geotool: 'https://github.com/hq450/geotool',
  websocketd: 'https://github.com/hq450/ws-tool',
  'timeout-zig': 'https://github.com/hq450/fancyss/tree/3.0/tool/timeout-zig',
  'proc-tool': 'https://github.com/hq450/fancyss/tree/3.0/tool/proc-tool',
};

function binProjectUrl(b) {
  return (b && b.url) || BIN_FALLBACK_URLS[b?.name] || '';
}

function binCapBadge(b) {
  if (!b || !b.caps) return null;
  if (b.caps === 'fancyss-vnode:v2') return { text: 'fancyss-vnode:v2 定制版', tone: 'ok' };
  if (b.caps === 'fancyss-mod') return { text: 'fancyss 维护修改版', tone: 'ok' };
  if (b.caps === 'fancyss-patch') return { text: 'fancyss 补丁修改版', tone: 'ok' };
  return { text: '非定制原版', tone: 'warn' };
}

// Grouped binaries for Tab 4
const coreBins = computed(() => binItems.value.filter((b) => b.group === 'core'));
const zigBins = computed(() => binItems.value.filter((b) => b.group !== 'core'));

// Network tab filtered iptables chains
const rawChains = computed(() => {
  if (!net.value) return [];
  return ipFamily.value === 'v6' ? (net.value.iptablesV6 || []) : (net.value.iptablesV4 || []);
});

function isActiveIptLine(line) {
  return /^\s*[1-9][0-9]*(\.[0-9]+)?[KMG]?\s/.test(String(line || ''));
}

const filteredChains = computed(() => {
  const q = fwSearch.value.trim().toLowerCase();
  const activeOnly = fwActiveOnly.value;
  return rawChains.value
    .map((c) => {
      const chainMatch = q && (`${c.table} ${c.chain}`.toLowerCase().includes(q));
      let lines = Array.isArray(c.lines) ? c.lines : [];
      if (activeOnly) {
        lines = lines.filter((ln) => isActiveIptLine(ln));
      }
      if (q && !chainMatch) {
        lines = lines.filter((ln) => String(ln).toLowerCase().includes(q));
      }
      return { ...c, displayLines: lines, matched: !q || chainMatch || lines.length > 0 };
    })
    .filter((c) => c.matched && (!activeOnly || c.displayLines.length > 0));
});

const policyRulesList = computed(() => {
  const pr = net.value?.policyRoutes;
  if (!pr) return [];
  return ipFamily.value === 'v6' ? (pr.ipv6Rules || []) : (pr.ipv4Rules || []);
});

const policyTablesList = computed(() => {
  const pr = net.value?.policyRoutes;
  if (!pr || !Array.isArray(pr.tables)) return [];
  const fam = ipFamily.value === 'v6' ? 'ipv6' : 'ipv4';
  return pr.tables.filter((t) => t.family === fam);
});

function isFancyssPolicyRule(line) {
  return /fwmark 0x0*7\b|lookup 346\b|table 346\b/i.test(String(line || ''));
}

function jumpTab(tab) {
  if (tab && ['overview', 'processes', 'network', 'binaries'].includes(tab)) {
    activeSubTab.value = tab;
  }
}

function onRefresh() {
  refresh_proc_status(activeSubTab.value === 'network');
}

async function copyChainText(c) {
  const key = `${ipFamily.value}:${c.table}:${c.chain}`;
  const text = `# ${ipFamily.value.toUpperCase()} ${c.table} :: ${c.chain}\n${(c.displayLines || c.lines || []).join('\n')}`;
  const ok = await fallback_copy_text(text);
  if (ok) {
    copiedChainKey.value = key;
    fssUi.msg(`已复制 ${c.table} 表 ${c.chain} 链`, { tone: 'success' });
    setTimeout(() => { if (copiedChainKey.value === key) copiedChainKey.value = ''; }, 1400);
  }
}

async function copyPolicyRoutes() {
  const lines = [
    `# ip -${ipFamily.value === 'v6' ? '6' : '4'} rule`,
    ...policyRulesList.value,
    ...policyTablesList.value.flatMap((t) => ['', `# ${t.family} route table ${t.table}`, ...(t.lines || [])]),
  ];
  const ok = await fallback_copy_text(lines.join('\n'));
  if (ok) fssUi.msg('已复制策略路由信息', { tone: 'success' });
}

async function ensureFullDataForExport() {
  const tasks = [];
  if (!st.value.net && !st.value.netLoading) {
    tasks.push(load_proc_status_net(false));
  }
  if (tasks.length) await Promise.all(tasks);
}

async function copyIssueReport() {
  if (!st.value.lite || exporting.value) return;
  exporting.value = true;
  try {
    await ensureFullDataForExport();
    const md = buildProcStatusMarkdownReport(st.value.lite, st.value.net, st.value.probe, {
      sanitized: sanitize.value,
      transport: transportLabel.value,
    });
    const ok = await fallback_copy_text(md);
    if (ok) {
      copied.value = true;
      fssUi.msg(
        sanitize.value
          ? '已复制脱敏 Markdown 诊断报告，可直接粘贴到 GitHub Issue'
          : '已复制未脱敏完整 Markdown 诊断报告',
        { tone: 'success' }
      );
      setTimeout(() => { copied.value = false; }, 1800);
    }
  } finally {
    exporting.value = false;
  }
}

async function exportHtmlBoard() {
  if (!st.value.lite || exporting.value) return;
  exporting.value = true;
  try {
    await ensureFullDataForExport();
    const html = buildProcStatusHtmlReport(st.value.lite, st.value.net, st.value.probe, {
      sanitized: sanitize.value,
    });
    const blob = new Blob([html], { type: 'text/html;charset=utf-8' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    const now = new Date();
    const ts = `${now.getFullYear()}${String(now.getMonth() + 1).padStart(2, '0')}${String(now.getDate()).padStart(2, '0')}-${String(now.getHours()).padStart(2, '0')}${String(now.getMinutes()).padStart(2, '0')}`;
    a.href = url;
    a.download = `fancyss_diag_${sanitize.value ? 'sanitized' : 'raw'}_${ts}.html`;
    document.body.appendChild(a);
    a.click();
    document.body.removeChild(a);
    setTimeout(() => URL.revokeObjectURL(url), 1500);
    fssUi.msg('诊断看板 HTML 已导出，可离线查阅或附于 Issue', { tone: 'success' });
  } finally {
    exporting.value = false;
  }
}

function meterTone(pct) {
  const n = Number(pct || 0);
  if (n >= 88) return 'err';
  if (n >= 75) return 'warn';
  return 'ok';
}
</script>

<template>
  <Teleport to="body">
    <div v-if="st.open" class="fss-modal-portal fss-diag-mask" :data-fss-skin="skin" @click.self="close_proc_status">
      <div
        ref="modalRef"
        class="fss-modal fss-diag-modal"
        :style="modalStyle"
        role="dialog"
        aria-modal="true"
        aria-label="fancyss 运行状态诊断看板"
      >
        <!-- Header -->
        <div class="fss-modal-head fss-diag-head">
          <div class="fss-diag-title-wrap">
            <FssIcon name="cpu" :size="17" />
            <div>
              <div class="fss-diag-title-row">
                <h3>运行状态诊断看板</h3>
                <span v-if="lite" class="fss-diag-run-pill" :class="lite.suspended ? 'is-suspended' : (lite.enabled ? 'is-on' : 'is-off')">
                  <span class="fss-diag-run-dot"></span>
                  {{ lite.suspended ? '已挂起' : (lite.enabled ? '运行中' : '已关闭') }}
                </span>
                <span v-if="lite && lite.elapsedMs >= 0" class="fss-diag-meta-tag">{{ lite.elapsedMs }}ms</span>
                <span v-if="transportLabel" class="fss-diag-meta-tag">{{ transportLabel }}</span>
              </div>
              <p class="fss-diag-sub">组件链路看板 · 自动健康体检 · 按需内核排障与脱敏 Issue 报告导出</p>
            </div>
          </div>
          <div class="fss-diag-head-acts">
            <label class="fss-diag-san-toggle" title="自动脱敏节点名、虚拟节点名、公网 IP、MAC 与 UUID，适合发帖或提交 GitHub Issue">
              <input v-model="sanitize" type="checkbox" class="fss-check" />
              <span>分享脱敏</span>
            </label>
            <button type="button" class="fss-btn fss-btn--sm" :disabled="st.loading" @click="onRefresh">
              <FssIcon name="refresh" :size="13" />
              刷新
            </button>
            <button type="button" class="fss-icon-btn" aria-label="关闭" @click="close_proc_status">
              <FssIcon name="close" :size="15" />
            </button>
          </div>
        </div>

        <!-- Tabs -->
        <div class="fss-diag-tabs">
          <button
            type="button"
            class="fss-diag-tab"
            :class="{ 'is-active': activeSubTab === 'overview' }"
            @click="activeSubTab = 'overview'"
          >
            <FssIcon name="activity" :size="13" />
            <span>运行看板</span>
            <span
              v-if="checks.length"
              class="fss-diag-badge"
              :class="checkCounts.err ? 'is-err' : (checkCounts.warn ? 'is-warn' : 'is-ok')"
            >
              {{ checkCounts.err ? `${checkCounts.err} 异常` : (checkCounts.warn ? `${checkCounts.warn} 告警` : '健康') }}
            </span>
          </button>
          <button
            type="button"
            class="fss-diag-tab"
            :class="{ 'is-active': activeSubTab === 'processes' }"
            @click="activeSubTab = 'processes'"
          >
            <FssIcon name="server" :size="13" />
            <span>进程与端口</span>
            <span v-if="procItems.length" class="fss-diag-badge">{{ runningProcCount }}/{{ procItems.length }}</span>
          </button>
          <button
            type="button"
            class="fss-diag-tab"
            :class="{ 'is-active': activeSubTab === 'network' }"
            @click="activeSubTab = 'network'"
          >
            <FssIcon name="shield" :size="13" />
            <span>网络与规则</span>
            <span v-if="net" class="fss-diag-badge">
              {{ (net.iptablesV4?.length || 0) + (net.iptablesV6?.length || 0) }} 链
            </span>
            <span v-else-if="fw.ipsetCount" class="fss-diag-badge">按需</span>
          </button>
          <button
            type="button"
            class="fss-diag-tab"
            :class="{ 'is-active': activeSubTab === 'binaries' }"
            @click="activeSubTab = 'binaries'"
          >
            <FssIcon name="package" :size="13" />
            <span>组件与版本</span>
            <span v-if="binItems.length" class="fss-diag-badge">{{ binItems.length }}</span>
          </button>
        </div>

        <!-- Body -->
        <div class="fss-diag-body">
          <div v-if="st.loading && !lite" class="fss-diag-loading">
            正在采集路由器系统资源、核心进程、端口属主与运行态体检数据…
          </div>
          <div v-else-if="st.error && !lite" class="fss-diag-err">
            <FssIcon name="warn" :size="16" />
            <span>{{ st.error }}</span>
          </div>

          <template v-else-if="lite">
            <!-- ==================== TAB 1: 运行看板 ==================== -->
            <div v-if="activeSubTab === 'overview'" class="fss-diag-overview">
              <!-- Automated Health Checks Banner -->
              <div
                v-if="checks.length"
                class="fss-diag-health"
                :class="checkCounts.err ? 'is-err' : (checkCounts.warn ? 'is-warn' : 'is-ok')"
              >
                <button
                  type="button"
                  class="fss-diag-health-bar"
                  @click="checksExpanded = !checksExpanded"
                >
                  <div class="fss-diag-health-left">
                    <FssIcon :name="checkCounts.hasIssue ? 'warn' : 'check'" :size="14" />
                    <span class="fss-diag-health-sum">
                      <template v-if="checkCounts.err">
                        体检发现 {{ checkCounts.err }} 项异常{{ checkCounts.warn ? `、${checkCounts.warn} 项告警` : '' }}
                      </template>
                      <template v-else-if="checkCounts.warn">
                        体检发现 {{ checkCounts.warn }} 项注意事项
                      </template>
                      <template v-else>
                        全部 {{ checks.length }} 项运行体检正常
                      </template>
                    </span>
                    <span class="fss-diag-health-hint">
                      {{ showChecksList ? '点击项可直达排查页' : '点击展开全部体检明细' }}
                    </span>
                  </div>
                  <FssIcon :name="showChecksList ? 'chevron-up' : 'chevron-down'" :size="14" />
                </button>
                <div v-if="showChecksList" class="fss-diag-health-list">
                  <button
                    v-for="chk in checks"
                    :key="chk.id"
                    type="button"
                    class="fss-diag-chk-row"
                    :class="`is-${chk.level}`"
                    @click="jumpTab(chk.targetTab)"
                  >
                    <span class="fss-diag-chk-dot"></span>
                    <span class="fss-diag-chk-title">{{ chk.title }}</span>
                    <span class="fss-diag-chk-detail">{{ chk.detail }}</span>
                    <FssIcon name="chevron-right" :size="12" class="fss-diag-chk-go" />
                  </button>
                </div>
              </div>

              <!-- 4-Stage Pipeline Flow Strip -->
              <div class="fss-diag-pipe">
                <template v-for="(node, idx) in pipelineNodes" :key="node.id">
                  <button
                    type="button"
                    class="fss-diag-pipe-node"
                    :class="`is-${node.tone}`"
                    @click="jumpTab(node.tab)"
                  >
                    <div class="fss-diag-pipe-top">
                      <span class="fss-diag-pdot"></span>
                      <FssIcon :name="node.icon" :size="12" />
                      <span class="fss-diag-pipe-lbl">{{ node.title }}</span>
                    </div>
                    <div class="fss-diag-pipe-main" :title="node.main">{{ node.main }}</div>
                    <div class="fss-diag-pipe-sub" :title="node.sub">{{ node.sub }}</div>
                  </button>
                  <FssIcon
                    v-if="idx < pipelineNodes.length - 1"
                    name="chevron-right"
                    :size="14"
                    class="fss-diag-pipe-arrow"
                  />
                </template>
              </div>

              <!-- System Resource Meters + Hardware Strip -->
              <div class="fss-diag-res-grid">
                <div class="fss-diag-meter-card">
                  <div class="fss-diag-meter-head">
                    <span>系统内存</span>
                    <strong :class="`is-${meterTone(sys.mem?.usedPct)}`">{{ sys.mem?.usedPct ?? 0 }}%</strong>
                  </div>
                  <div class="fss-diag-meter-track">
                    <div
                      class="fss-diag-meter-fill"
                      :class="`is-${meterTone(sys.mem?.usedPct)}`"
                      :style="{ width: `${Math.min(100, sys.mem?.usedPct || 0)}%` }"
                    ></div>
                  </div>
                  <div class="fss-diag-meter-foot">
                    <span>可用 {{ formatDiagKb(sys.mem?.availKb) }} / {{ formatDiagKb(sys.mem?.totalKb) }}</span>
                    <span class="is-accent">插件 {{ formatDiagKb(totalRssKb) }}</span>
                  </div>
                </div>

                <div class="fss-diag-meter-card">
                  <div class="fss-diag-meter-head">
                    <span>/jffs 存储</span>
                    <strong :class="`is-${meterTone(sys.jffs?.usedPct)}`">{{ sys.jffs?.usedPct ?? 0 }}%</strong>
                  </div>
                  <div class="fss-diag-meter-track">
                    <div
                      class="fss-diag-meter-fill"
                      :class="`is-${meterTone(sys.jffs?.usedPct)}`"
                      :style="{ width: `${Math.min(100, sys.jffs?.usedPct || 0)}%` }"
                    ></div>
                  </div>
                  <div class="fss-diag-meter-foot">
                    <span>剩余 {{ formatDiagKb(sys.jffs?.availKb) }}</span>
                    <span>/tmp 剩 {{ formatDiagKb(sys.tmp?.availKb) }}</span>
                  </div>
                </div>

                <div class="fss-diag-meter-card">
                  <div class="fss-diag-meter-head">
                    <span>Conntrack 连接追踪</span>
                    <strong :class="`is-${meterTone(sys.conntrack?.usedPct)}`">{{ sys.conntrack?.count ?? 0 }} / {{ sys.conntrack?.max ?? 0 }}</strong>
                  </div>
                  <div class="fss-diag-meter-track">
                    <div
                      class="fss-diag-meter-fill"
                      :class="`is-${meterTone(sys.conntrack?.usedPct)}`"
                      :style="{ width: `${Math.min(100, Math.max(sys.conntrack?.count ? 2 : 0, sys.conntrack?.usedPct || 0))}%` }"
                    ></div>
                  </div>
                  <div class="fss-diag-meter-foot">
                    <span>Load {{ sys.loadAvg || '-' }}</span>
                    <span>开机 {{ formatDiagDuration(sys.uptimeSec) }}</span>
                  </div>
                </div>
              </div>

              <!-- Compact Environment Line -->
              <div class="fss-diag-env-strip">
                <span><b>型号</b> {{ sys.model || '-' }}</span>
                <span><b>固件</b> {{ sys.fwType || '-' }} {{ sys.fwVer || '' }}</span>
                <span><b>内核</b> {{ sys.kernel || '-' }} ({{ sys.arch || '-' }})</span>
                <span><b>插件</b> {{ sys.pkgName || '-' }} {{ sys.pkgVersion || '' }}</span>
                <span v-if="sys.pluginUptimeSec >= 0"><b>持续运行</b> {{ formatDiagDuration(sys.pluginUptimeSec) }}</span>
              </div>

              <!-- 2x2 Architecture Detail Cards -->
              <div class="fss-diag-arch-grid">
                <div class="fss-diag-card">
                  <div class="fss-diag-card-hd">
                    <FssIcon name="globe" :size="13" />
                    <span>代理与出口架构</span>
                  </div>
                  <div class="fss-diag-kv-list">
                    <div class="fss-diag-kv"><span>主代理模式</span><strong>{{ rt.modeName || '-' }}</strong></div>
                    <div class="fss-diag-kv"><span>运行核心</span><strong class="is-mono">{{ rt.proxyCore || '-' }}</strong></div>
                    <div class="fss-diag-kv"><span>当前出口</span><strong>{{ rt.nodeName || '-' }}</strong></div>
                    <div class="fss-diag-kv"><span>出口类型</span><strong>{{ rt.nodeType || '-' }}</strong></div>
                    <template v-if="rt.isVirtualNode && rt.vnode">
                      <div class="fss-diag-kv">
                        <span>活跃成员</span>
                        <strong>
                          {{ rt.vnode.activeExitName || '待定' }}
                          <em v-if="rt.vnode.activeExitDelayMs > 0" class="fss-diag-ms">{{ rt.vnode.activeExitDelayMs }}ms</em>
                        </strong>
                      </div>
                      <div class="fss-diag-kv">
                        <span>健康度 / 锁定</span>
                        <strong>
                          {{ rt.vnode.healthyCount }}/{{ rt.vnode.memberCount }} 可用
                          <span v-if="rt.vnode.lockedTarget" class="fss-diag-lock-tag">
                            <FssIcon name="lock" :size="10" /> 已锁定
                          </span>
                        </strong>
                      </div>
                    </template>
                  </div>
                </div>

                <div class="fss-diag-card">
                  <div class="fss-diag-card-hd">
                    <FssIcon name="sliders" :size="13" />
                    <span>Xray 内核与高级分流</span>
                  </div>
                  <div class="fss-diag-kv-list">
                    <div class="fss-diag-kv">
                      <span>Xray 版本</span>
                      <strong class="is-mono">{{ sh.xrayVersion || '-' }} <em v-if="sh.xrayBuild" class="is-dim">({{ sh.xrayBuild }})</em></strong>
                    </div>
                    <div class="fss-diag-kv">
                      <span>虚拟节点能力</span>
                      <strong>
                        <span class="fss-diag-cap-pill" :class="sh.xrayCaps === 'fancyss-vnode:v2' ? 'is-ok' : 'is-warn'">
                          {{ sh.xrayCaps === 'fancyss-vnode:v2' ? 'fancyss-vnode:v2 (定制)' : (sh.xrayCaps || '未检测') }}
                        </span>
                      </strong>
                    </div>
                    <div class="fss-diag-kv"><span>Xray gRPC API</span><strong :class="sh.xrayApiReady ? 'is-ok' : 'is-dim'">{{ sh.xrayApiReady ? '127.0.0.1:10085 就绪' : '未监听' }}</strong></div>
                    <div class="fss-diag-kv"><span>高级分流规模</span><strong>设备 {{ sh.deviceGroupCount ?? 0 }} 组 · 规则 {{ sh.ruleGroupCount ?? 0 }} 条 · 虚拟节点 {{ sh.totalVNodes ?? 0 }} 个</strong></div>
                    <div class="fss-diag-kv">
                      <span>透明嗅探策略</span>
                      <strong class="is-mono">
                        {{ sh.routeOnly === 'false' ? 'routeOnly=false (域名远端解析)' : (sh.routeOnly === 'true' ? 'routeOnly=true (仅路由)' : sh.routeOnly || '-') }}
                      </strong>
                    </div>
                  </div>
                </div>

                <div class="fss-diag-card">
                  <div class="fss-diag-card-hd">
                    <FssIcon name="dns" :size="13" />
                    <span>DNS 与透明代理网络</span>
                  </div>
                  <div class="fss-diag-kv-list">
                    <div class="fss-diag-kv"><span>DNS 引擎</span><strong>{{ dns.planName || '-' }} · {{ dns.modeName || '-' }} (:{{ dns.listenPort || 1053 }})</strong></div>
                    <div class="fss-diag-kv">
                      <span>DNS 重定向</span>
                      <strong>
                        <template v-if="dns.hijackMode === '0' || (!dns.hijackMode && !dns.hijack)">关闭</template>
                        <template v-else-if="dns.hijackMode === '2' || dns.hijackPort === 53">本机 :53（命中 {{ fw.dnsHijackPkts || '0' }} 包）</template>
                        <template v-else>分流 :1053（命中 {{ fw.dnsHijackPkts || '0' }} 包）</template>
                      </strong>
                    </div>
                    <div class="fss-diag-kv"><span>WAN DNS</span><strong class="is-mono">{{ (dns.wanDns || []).join(', ') || '-' }}</strong></div>
                    <div class="fss-diag-kv"><span>UDP TPROXY</span><strong :class="tproxyDiag.missing ? 'is-err' : ''">{{ tproxyDiag.text }}</strong></div>
                    <div class="fss-diag-kv">
                      <span>IPv6 代理</span>
                      <strong>{{ nw.ipv6Enabled ? (nw.ipv6Deferred ? '开启（等待 IPv6 就绪）' : '开启') : '关闭' }}</strong>
                    </div>
                  </div>
                </div>

                <div class="fss-diag-card">
                  <div class="fss-diag-card-hd">
                    <FssIcon name="database" :size="13" />
                    <span>规则、订阅与计划任务</span>
                  </div>
                  <div class="fss-diag-kv-list">
                    <div class="fss-diag-kv"><span>规则库日期</span><strong class="is-mono">{{ nw.ruleDate || '-' }}</strong></div>
                    <div class="fss-diag-kv"><span>订阅 / 节点</span><strong>{{ nw.subsSummary || '-' }} · 共 {{ nw.nodeCount ?? 0 }} 节点</strong></div>
                    <div class="fss-diag-kv"><span>节点协议分布</span><strong>{{ nw.nodeDist || '-' }}</strong></div>
                    <div class="fss-diag-kv"><span>黑白名单</span><strong>黑 {{ nw.blackDomain }}域/{{ nw.blackIp }}IP · 白 {{ nw.whiteDomain }}域/{{ nw.whiteIp }}IP</strong></div>
                    <div class="fss-diag-kv"><span>定时任务</span><strong>规则:{{ nw.ruleUpdate }} · 订阅:{{ nw.subsUpdate }}</strong></div>
                  </div>
                </div>
              </div>

              <!-- On-demand Local Channel Probe -->
              <div class="fss-diag-probe-box">
                <div class="fss-diag-probe-hd">
                  <div class="fss-diag-probe-title">
                    <FssIcon name="zap" :size="13" />
                    <span>本地通道与端口主动自检（按需触发）</span>
                    <span v-if="probe" class="fss-diag-meta-tag">耗时 {{ probe.elapsedMs }}ms</span>
                  </div>
                  <button
                    type="button"
                    class="fss-btn fss-btn--sm"
                    :disabled="st.probeLoading"
                    @click="run_proc_status_probe"
                  >
                    <FssIcon name="play" :size="12" />
                    {{ st.probeLoading ? '探测中…' : (probe ? '重新自检' : '运行通道自检') }}
                  </button>
                </div>
                <div v-if="st.probeError" class="fss-diag-probe-err">{{ st.probeError }}</div>
                <div v-else-if="probe?.probes?.length" class="fss-diag-probe-grid">
                  <div
                    v-for="item in probe.probes"
                    :key="item.id"
                    class="fss-diag-probe-item"
                    :class="`is-${item.status}`"
                  >
                    <div class="fss-diag-probe-top">
                      <span class="fss-diag-pdot"></span>
                      <strong>{{ item.name }}</strong>
                      <code class="fss-diag-probe-ep">{{ item.endpoint }}</code>
                      <span v-if="item.status !== 'skip'" class="fss-diag-probe-ms">{{ item.latencyMs }}ms</span>
                    </div>
                    <div class="fss-diag-probe-dt">{{ item.detail }}</div>
                  </div>
                </div>
                <div v-else class="fss-diag-probe-idle">
                  点击右侧按钮可按需实测 SOCKS5 (:23456)、Xray API (:10085)、本地 DNS (:1053 解析实测)、WS (:803) 与 status-tool 响应，并自动抓取近期异常日志附入 Issue 报告。
                </div>
                <div
                  v-if="probe?.recentLogs && (probe.recentLogs.pluginErrors.length || probe.recentLogs.xrayErrors.length || probe.recentLogs.vnodeEvents.length)"
                  class="fss-diag-probe-logs"
                >
                  <button type="button" class="fss-diag-link-btn" @click="probeLogsOpen = !probeLogsOpen">
                    <FssIcon :name="probeLogsOpen ? 'chevron-up' : 'chevron-down'" :size="12" />
                    {{ probeLogsOpen ? '收起' : '查看' }}近期日志摘录（导出 Issue 报告时将一并附上）
                  </button>
                  <pre v-if="probeLogsOpen" class="fss-diag-pre">{{ [
                    probe.recentLogs.pluginErrors.length ? '# 插件近期日志\n' + probe.recentLogs.pluginErrors.join('\n') : '',
                    probe.recentLogs.xrayErrors.length ? '# Xray 近期告警/错误\n' + probe.recentLogs.xrayErrors.join('\n') : '',
                    probe.recentLogs.vnodeEvents.length ? '# 虚拟节点近期事件\n' + probe.recentLogs.vnodeEvents.join('\n') : '',
                  ].filter(Boolean).join('\n\n') }}</pre>
                </div>
              </div>
            </div>

            <!-- ==================== TAB 2: 进程与端口 ==================== -->
            <div v-else-if="activeSubTab === 'processes'" class="fss-diag-procs-wrap">
              <div class="fss-diag-summary-strip">
                <span>服务状态：<strong>{{ runningProcCount }}/{{ procItems.length }}</strong> 运行中</span>
                <span>fancyss 合计内存：<strong>{{ formatDiagKb(totalRssKb) }}</strong>（占路由器总内存 {{ memFancyssPct }}%）</span>
                <span>路由时间：<code class="is-mono">{{ sys.routerTime || '-' }}</code></span>
              </div>

              <div v-for="grp in groupedProcs" :key="grp.key" class="fss-diag-proc-group">
                <div class="fss-diag-sec-title">{{ grp.title }}</div>
                <div class="fss-diag-table-scroll">
                  <table class="fss-diag-table">
                    <thead>
                      <tr>
                        <th style="width:130px;">程序</th>
                        <th style="width:82px;">状态</th>
                        <th>职责</th>
                        <th style="width:92px;">PID</th>
                        <th style="width:190px;">监听端口</th>
                        <th style="width:88px;text-align:right;">内存 RSS</th>
                        <th style="width:96px;text-align:right;">运行时长</th>
                      </tr>
                    </thead>
                    <tbody>
                      <tr v-for="p in grp.items" :key="p.bin + p.name">
                        <td class="is-mono is-strong">{{ p.name }}</td>
                        <td>
                          <span class="fss-diag-state" :class="p.running ? 'is-up' : (p.expected ? 'is-down' : 'is-off')">
                            {{ p.running ? '运行中' : '未运行' }}
                          </span>
                        </td>
                        <td class="is-muted">{{ p.role }}</td>
                        <td class="is-mono">{{ (p.pids || []).join(', ') || '-' }}</td>
                        <td>
                          <div v-if="p.ports && p.ports.length" class="fss-diag-ports">
                            <span v-for="pt in p.ports" :key="pt" class="fss-diag-port-tag">:{{ pt }}</span>
                          </div>
                          <span v-else class="is-dim">-</span>
                        </td>
                        <td class="is-mono" style="text-align:right;">{{ p.running ? formatDiagKb(p.rssKb) : '-' }}</td>
                        <td class="is-mono" style="text-align:right;">{{ p.running ? formatDiagDuration(p.uptimeSec) : '-' }}</td>
                      </tr>
                    </tbody>
                  </table>
                </div>
              </div>
            </div>

            <!-- ==================== TAB 3: 网络与规则 (Stage 2 On-Demand) ==================== -->
            <div v-else-if="activeSubTab === 'network'" class="fss-diag-net-wrap">
              <div v-if="st.netLoading && !net" class="fss-diag-loading">
                正在按需采集 ipset 集合、策略路由与 iptables / ip6tables 链详情…
              </div>
              <div v-else-if="st.netError && !net" class="fss-diag-err">
                <FssIcon name="warn" :size="16" />
                <span>{{ st.netError }}</span>
                <button type="button" class="fss-btn fss-btn--sm" style="margin-left:auto;" @click="load_proc_status_net(true)">重试</button>
              </div>
              <template v-else-if="net">
                <!-- ipset summary table -->
                <div class="fss-diag-net-sec">
                  <div class="fss-diag-net-hd">
                    <span class="fss-diag-sec-title" style="margin:0;">ipset 规则集合（{{ net.ipsets?.length || 0 }} 个）</span>
                    <span class="fss-diag-meta-tag">采集耗时 {{ net.elapsedMs }}ms</span>
                  </div>
                  <div v-if="net.ipsets?.length" class="fss-diag-table-scroll">
                    <table class="fss-diag-table is-compact">
                      <thead>
                        <tr>
                          <th>集合名</th>
                          <th>类型</th>
                          <th>协议族</th>
                          <th style="text-align:right;">条目数</th>
                          <th style="text-align:right;">内核内存</th>
                          <th style="text-align:right;">规则引用</th>
                        </tr>
                      </thead>
                      <tbody>
                        <tr v-for="s in net.ipsets" :key="s.name">
                          <td class="is-mono is-strong">{{ s.name }}</td>
                          <td class="is-mono is-muted">{{ s.type }}</td>
                          <td>{{ s.family }}</td>
                          <td class="is-mono" style="text-align:right;">{{ s.entries.toLocaleString() }}</td>
                          <td class="is-mono" style="text-align:right;">{{ formatDiagBytes(s.memBytes) }}</td>
                          <td class="is-mono" style="text-align:right;">{{ s.references }}</td>
                        </tr>
                      </tbody>
                    </table>
                  </div>
                  <div v-else class="fss-diag-empty-inline">当前未检测到 ipset 集合。</div>
                </div>

                <!-- IPv4 / IPv6 switcher + search toolbar -->
                <div class="fss-diag-fw-toolbar">
                  <div class="fss-diag-seg">
                    <button type="button" :class="{ 'is-active': ipFamily === 'v4' }" @click="ipFamily = 'v4'">
                      IPv4 ({{ net.iptablesV4?.length || 0 }} 链)
                    </button>
                    <button type="button" :class="{ 'is-active': ipFamily === 'v6' }" @click="ipFamily = 'v6'">
                      IPv6 ({{ net.iptablesV6?.length || 0 }} 链)
                    </button>
                  </div>
                  <div class="fss-diag-search-box">
                    <FssIcon name="search" :size="13" />
                    <input
                      v-model="fwSearch"
                      type="text"
                      placeholder="过滤链名 / 端口 / ipset / 关键字…"
                      class="fss-diag-search-inp"
                    />
                  </div>
                  <label class="fss-diag-chk-inline">
                    <input v-model="fwActiveOnly" type="checkbox" class="fss-check" />
                    <span>仅看命中包 &gt; 0</span>
                  </label>
                  <button type="button" class="fss-btn fss-btn--sm" @click="fwExpandAll = !fwExpandAll">
                    {{ fwExpandAll ? '全部收起' : '全部展开' }}
                  </button>
                </div>

                <!-- Policy Routing -->
                <details class="fss-diag-acc" :open="fwExpandAll">
                  <summary class="fss-diag-acc-sum">
                    <span>策略路由（{{ ipFamily === 'v6' ? 'ip -6 rule' : 'ip -4 rule' }} · {{ policyRulesList.length }} 条 / TPROXY 路由表 {{ policyTablesList.length }} 张）</span>
                    <button type="button" class="fss-diag-mini-copy" @click.stop.prevent="copyPolicyRoutes">复制</button>
                  </summary>
                  <div class="fss-diag-rule-lines">
                    <div
                      v-for="(ln, idx) in policyRulesList"
                      :key="'pr-' + idx"
                      class="fss-diag-rule-ln"
                      :class="{ 'is-hit': isFancyssPolicyRule(ln) }"
                    >{{ ln }}</div>
                    <template v-for="tbl in policyTablesList" :key="tbl.family + tbl.table">
                      <div class="fss-diag-rule-subhd"># {{ tbl.family }} route table {{ tbl.table }}</div>
                      <div v-for="(ln, idx) in tbl.lines" :key="'tb-' + tbl.table + '-' + idx" class="fss-diag-rule-ln is-hit">{{ ln }}</div>
                    </template>
                    <div v-if="!policyRulesList.length && !policyTablesList.length" class="fss-diag-empty-inline">无策略路由输出</div>
                  </div>
                </details>

                <!-- iptables / ip6tables chains -->
                <div v-if="filteredChains.length" class="fss-diag-accordions">
                  <details
                    v-for="(c, idx) in filteredChains"
                    :key="`${ipFamily}-${c.table}-${c.chain}`"
                    class="fss-diag-acc"
                    :open="fwExpandAll || Boolean(fwSearch.trim()) || (idx < 3 && c.activeRules > 0)"
                  >
                    <summary class="fss-diag-acc-sum">
                      <div class="fss-diag-chain-title">
                        <span class="fss-diag-tbl-pill">{{ c.table }}</span>
                        <span class="is-mono">{{ c.chain }}</span>
                        <span v-if="c.policy" class="fss-diag-meta-tag">{{ c.policy }} · {{ c.packets }} pkts</span>
                      </div>
                      <div class="fss-diag-chain-right">
                        <span class="fss-diag-acc-cnt" :class="{ 'is-hit-cnt': c.activeRules > 0 }">
                          活跃 {{ c.activeRules }} / {{ c.totalRules }} 条
                        </span>
                        <button
                          type="button"
                          class="fss-diag-mini-copy"
                          @click.stop.prevent="copyChainText(c)"
                        >
                          {{ copiedChainKey === `${ipFamily}:${c.table}:${c.chain}` ? '已复制' : '复制' }}
                        </button>
                      </div>
                    </summary>
                    <div class="fss-diag-rule-lines">
                      <div
                        v-for="(ln, li) in c.displayLines"
                        :key="li"
                        class="fss-diag-rule-ln"
                        :class="{ 'is-hit': isActiveIptLine(ln) }"
                      >{{ ln }}</div>
                      <div v-if="!c.displayLines.length" class="fss-diag-empty-inline">该链暂无匹配规则</div>
                    </div>
                  </details>
                </div>
                <div v-else class="fss-diag-empty">
                  {{ ipFamily === 'v6' && !(net.iptablesV6?.length) ? '当前未挂载 IPv6 防火墙代理链。' : '没有匹配当前筛选条件的规则链。' }}
                </div>
              </template>
            </div>

            <!-- ==================== TAB 4: 组件与版本 ==================== -->
            <div v-else class="fss-diag-bins-wrap">
              <div class="fss-diag-summary-strip">
                <span>已安装组件：<strong>{{ binItems.length }}</strong> 项（核心 {{ coreBins.length }} · 工具链 {{ zigBins.length }}）</span>
                <span class="fss-diag-meta-tag">{{ lite.binaries?.cached ? '指纹缓存命中' : '已实时扫描并缓存' }}</span>
              </div>

              <div v-if="coreBins.length" class="fss-diag-bin-sec">
                <div class="fss-diag-sec-title">代理与 DNS 核心组件</div>
                <div class="fss-diag-bin-grid">
                  <div v-for="b in coreBins" :key="b.name" class="fss-diag-bin-card">
                    <div class="fss-diag-bin-top">
                      <a
                        v-if="binProjectUrl(b)"
                        :href="binProjectUrl(b)"
                        target="_blank"
                        rel="noopener noreferrer"
                        class="fss-diag-bin-link"
                        :title="`打开 ${b.name} 项目主页：${binProjectUrl(b)}`"
                      >
                        <span class="fss-diag-bin-name">{{ b.name }}</span>
                        <FssIcon name="external-link" :size="11" />
                      </a>
                      <span v-else class="fss-diag-bin-name">{{ b.name }}</span>
                      <code class="fss-diag-bin-ver">{{ b.version }}</code>
                    </div>
                    <div class="fss-diag-bin-note">{{ b.note }}</div>
                    <div v-if="b.extra || binCapBadge(b)" class="fss-diag-bin-caps">
                      <span v-if="b.extra" class="fss-diag-meta-tag is-mono">{{ b.extra }}</span>
                      <span
                        v-if="binCapBadge(b)"
                        class="fss-diag-cap-pill"
                        :class="`is-${binCapBadge(b).tone}`"
                      >
                        {{ binCapBadge(b).text }}
                      </span>
                    </div>
                  </div>
                </div>
              </div>

              <div v-if="zigBins.length" class="fss-diag-bin-sec">
                <div class="fss-diag-sec-title">fancyss Zig 辅助工具链</div>
                <div class="fss-diag-bin-grid">
                  <div v-for="b in zigBins" :key="b.name" class="fss-diag-bin-card">
                    <div class="fss-diag-bin-top">
                      <a
                        v-if="binProjectUrl(b)"
                        :href="binProjectUrl(b)"
                        target="_blank"
                        rel="noopener noreferrer"
                        class="fss-diag-bin-link"
                        :title="`打开 ${b.name} 项目主页：${binProjectUrl(b)}`"
                      >
                        <span class="fss-diag-bin-name">{{ b.name }}</span>
                        <FssIcon name="external-link" :size="11" />
                      </a>
                      <span v-else class="fss-diag-bin-name">{{ b.name }}</span>
                      <code class="fss-diag-bin-ver">{{ b.version }}</code>
                    </div>
                    <div class="fss-diag-bin-note">{{ b.note }}</div>
                  </div>
                </div>
              </div>
            </div>
          </template>
        </div>

        <!-- Footer -->
        <div class="fss-modal-foot fss-diag-foot">
          <span class="fss-diag-foot-note">
            <FssIcon name="shield" :size="13" />
            {{ sanitize ? '已开启脱敏模式：节点名、公网 IP、MAC 与 UUID 将自动打码' : '当前显示未脱敏原始信息，公开反馈前建议开启「分享脱敏」' }}
          </span>
          <div class="fss-diag-foot-btns">
            <button
              type="button"
              class="fss-btn fss-btn--sm"
              :disabled="!lite || exporting"
              @click="copyIssueReport"
            >
              <FssIcon :name="copied ? 'check' : 'copy'" :size="13" />
              {{ exporting ? '打包中…' : (copied ? '已复制' : (sanitize ? '复制 Issue 报告' : '复制完整报告')) }}
            </button>
            <button
              type="button"
              class="fss-btn fss-btn--sm"
              :disabled="!lite || exporting"
              @click="exportHtmlBoard"
            >
              <FssIcon name="download" :size="13" />
              导出 HTML 看板
            </button>
            <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="close_proc_status">关闭</button>
          </div>
        </div>
      </div>
    </div>
  </Teleport>
</template>

<style scoped>
.fss-diag-mask {
  position: fixed;
  inset: 0;
  z-index: 9540;
  background: var(--fss-mask);
  backdrop-filter: blur(5px);
  -webkit-backdrop-filter: blur(5px);
}

.fss-diag-modal {
  position: fixed;
  width: min(960px, calc(100vw - 24px));
  max-height: min(790px, 92vh);
  display: flex;
  flex-direction: column;
  overflow: hidden;
}

.fss-diag-head {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 11px 16px;
  border-bottom: 1px solid var(--fss-border);
  flex-wrap: wrap;
}

.fss-diag-title-wrap {
  display: flex;
  align-items: center;
  gap: 10px;
  color: var(--fss-brand-text);
}

.fss-diag-title-row {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}

.fss-diag-title-wrap h3 {
  margin: 0;
  font-size: 14.5px;
  font-weight: 600;
  color: var(--fss-text);
}

.fss-diag-sub {
  margin: 2px 0 0;
  font-size: 11.5px;
  color: var(--fss-text-3);
}

.fss-diag-run-pill {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 1px 8px;
  border-radius: var(--fss-radius-pill);
  font-size: 11px;
  font-weight: 600;
}

.fss-diag-run-pill.is-on {
  background: var(--fss-direct-soft);
  border: 1px solid var(--fss-direct-border);
  color: var(--fss-direct-text);
}

.fss-diag-run-pill.is-suspended {
  background: var(--fss-block-soft);
  border: 1px solid var(--fss-block-border);
  color: var(--fss-block-text);
}

.fss-diag-run-pill.is-off {
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
  color: var(--fss-text-3);
}

.fss-diag-run-dot {
  width: 6px;
  height: 6px;
  border-radius: 50%;
  background: currentColor;
}

.fss-diag-meta-tag {
  font-size: 10.5px;
  padding: 1px 6px;
  border-radius: 4px;
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text-3);
  font-family: var(--fss-mono);
}

.fss-diag-head-acts {
  display: flex;
  align-items: center;
  gap: 8px;
}

.fss-diag-san-toggle {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 12px;
  color: var(--fss-direct-text);
  cursor: pointer;
  user-select: none;
  padding: 4px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-direct-border);
  background: var(--fss-direct-soft);
}

.fss-diag-tabs {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  gap: 4px;
  padding: 6px 16px 0;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  overflow-x: auto;
}

.fss-diag-tab {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 7px 12px;
  border: none;
  border-bottom: 2px solid transparent;
  background: transparent;
  color: var(--fss-text-2);
  font-size: 12.5px;
  font-weight: 500;
  cursor: pointer;
  white-space: nowrap;
}

.fss-diag-tab:hover { color: var(--fss-text); }

.fss-diag-tab.is-active {
  color: var(--fss-brand-text);
  border-bottom-color: var(--fss-brand);
  font-weight: 600;
}

.fss-diag-badge {
  font-size: 10.5px;
  padding: 1px 6px;
  border-radius: 999px;
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
}

.fss-diag-badge.is-ok { background: var(--fss-direct-soft); color: var(--fss-direct-text); }
.fss-diag-badge.is-warn { background: var(--fss-warn-soft); color: var(--fss-warn-text); }
.fss-diag-badge.is-err { background: var(--fss-block-soft); color: var(--fss-block-text); }

.fss-diag-body {
  flex: 1 1 auto;
  min-height: 0;
  overflow-y: auto;
  padding: 12px 16px 14px;
}

.fss-diag-loading,
.fss-diag-empty {
  padding: 42px 16px;
  text-align: center;
  color: var(--fss-text-3);
  font-size: 13px;
}

.fss-diag-empty-inline {
  padding: 10px 12px;
  color: var(--fss-text-3);
  font-size: 12px;
}

.fss-diag-err {
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 12px 14px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-block-border);
  background: var(--fss-block-soft);
  color: var(--fss-block-text);
  font-size: 12.5px;
}

/* Overview Tab */
.fss-diag-overview {
  display: flex;
  flex-direction: column;
  gap: 11px;
}

/* Health Check Banner */
.fss-diag-health {
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  overflow: hidden;
  background: var(--fss-surface-2);
}

.fss-diag-health.is-ok { border-color: var(--fss-direct-border); }
.fss-diag-health.is-warn { border-color: var(--fss-warn-border); }
.fss-diag-health.is-err { border-color: var(--fss-block-border); }

.fss-diag-health-bar {
  width: 100%;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 7px 12px;
  border: none;
  background: transparent;
  cursor: pointer;
  color: var(--fss-text);
  text-align: left;
}

.fss-diag-health.is-ok .fss-diag-health-bar { background: var(--fss-direct-soft); color: var(--fss-direct-text); }
.fss-diag-health.is-warn .fss-diag-health-bar { background: var(--fss-warn-soft); color: var(--fss-warn-text); }
.fss-diag-health.is-err .fss-diag-health-bar { background: var(--fss-block-soft); color: var(--fss-block-text); }

.fss-diag-health-left {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}

.fss-diag-health-sum {
  font-size: 12.5px;
  font-weight: 600;
}

.fss-diag-health-hint {
  font-size: 11px;
  opacity: 0.78;
}

.fss-diag-health-list {
  display: flex;
  flex-direction: column;
  border-top: 1px solid var(--fss-border);
}

.fss-diag-chk-row {
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 6px 12px;
  border: none;
  border-bottom: 1px solid var(--fss-border);
  background: transparent;
  color: var(--fss-text);
  font-size: 12px;
  text-align: left;
  cursor: pointer;
}

.fss-diag-chk-row:last-child { border-bottom: none; }
.fss-diag-chk-row:hover { background: var(--fss-surface-hover, rgba(255, 255, 255, 0.04)); }

.fss-diag-chk-dot {
  width: 7px;
  height: 7px;
  border-radius: 50%;
  flex-shrink: 0;
  background: var(--fss-direct);
}
.fss-diag-chk-row.is-warn .fss-diag-chk-dot { background: var(--fss-warn); }
.fss-diag-chk-row.is-err .fss-diag-chk-dot { background: var(--fss-block); }
.fss-diag-chk-row.is-info .fss-diag-chk-dot { background: var(--fss-brand); }

.fss-diag-chk-title {
  font-weight: 600;
  white-space: nowrap;
}
.fss-diag-chk-detail {
  color: var(--fss-text-2);
  flex: 1 1 auto;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.fss-diag-chk-go { color: var(--fss-text-3); flex-shrink: 0; }

/* 4-Stage Pipeline Flow Strip */
.fss-diag-pipe {
  display: flex;
  align-items: stretch;
  gap: 6px;
}

.fss-diag-pipe-node {
  flex: 1 1 0;
  min-width: 0;
  display: flex;
  flex-direction: column;
  gap: 3px;
  padding: 8px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  text-align: left;
  cursor: pointer;
  color: var(--fss-text);
  transition: border-color 0.15s ease;
}

.fss-diag-pipe-node:hover { border-color: var(--fss-brand-border); }
.fss-diag-pipe-node.is-ok { border-top: 2px solid var(--fss-direct); }
.fss-diag-pipe-node.is-warn { border-top: 2px solid var(--fss-warn); }
.fss-diag-pipe-node.is-err { border-top: 2px solid var(--fss-block); }
.fss-diag-pipe-node.is-off { border-top: 2px solid var(--fss-border); opacity: 0.8; }

.fss-diag-pipe-top {
  display: flex;
  align-items: center;
  gap: 5px;
  font-size: 11px;
  color: var(--fss-text-3);
}

.fss-diag-pipe-lbl { font-weight: 600; }

.fss-diag-pipe-main {
  font-size: 12.5px;
  font-weight: 600;
  color: var(--fss-text);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.fss-diag-pipe-sub {
  font-size: 11px;
  color: var(--fss-text-2);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.fss-diag-pipe-arrow {
  align-self: center;
  flex-shrink: 0;
  color: var(--fss-text-3);
  opacity: 0.65;
}

.fss-diag-pdot {
  width: 7px;
  height: 7px;
  border-radius: 50%;
  flex-shrink: 0;
  background: var(--fss-direct);
}
.is-warn > .fss-diag-pipe-top .fss-diag-pdot,
.fss-diag-probe-item.is-warn .fss-diag-pdot { background: var(--fss-warn); }
.is-err > .fss-diag-pipe-top .fss-diag-pdot,
.fss-diag-probe-item.is-err .fss-diag-pdot { background: var(--fss-block); }
.is-off > .fss-diag-pipe-top .fss-diag-pdot,
.fss-diag-probe-item.is-skip .fss-diag-pdot { background: var(--fss-text-3); }

/* Resource Meters */
.fss-diag-res-grid {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 8px;
}

.fss-diag-meter-card {
  padding: 8px 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  display: flex;
  flex-direction: column;
  gap: 5px;
}

.fss-diag-meter-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  font-size: 11.5px;
  color: var(--fss-text-2);
}

.fss-diag-meter-head strong {
  font-family: var(--fss-mono);
  font-size: 12px;
  color: var(--fss-text);
}

.fss-diag-meter-head strong.is-ok { color: var(--fss-direct-text); }
.fss-diag-meter-head strong.is-warn { color: var(--fss-warn-text); }
.fss-diag-meter-head strong.is-err { color: var(--fss-block-text); }

.fss-diag-meter-track {
  height: 5px;
  border-radius: 999px;
  background: rgba(128, 128, 128, 0.22);
  overflow: hidden;
}

.fss-diag-meter-fill {
  height: 100%;
  border-radius: 999px;
  background: var(--fss-direct);
  transition: width 0.25s ease;
}

.fss-diag-meter-fill.is-warn { background: var(--fss-warn); }
.fss-diag-meter-fill.is-err { background: var(--fss-block); }

.fss-diag-meter-foot {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  font-size: 11px;
  color: var(--fss-text-3);
}

.fss-diag-meter-foot .is-accent {
  color: var(--fss-brand-text);
  font-weight: 500;
}

/* Compact Environment Metadata Strip */
.fss-diag-env-strip {
  display: flex;
  flex-wrap: wrap;
  gap: 6px 14px;
  padding: 6px 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  font-size: 11.5px;
  color: var(--fss-text-2);
}

.fss-diag-env-strip b {
  color: var(--fss-text-3);
  font-weight: 500;
  margin-right: 4px;
}

/* 2x2 Architecture Grid */
.fss-diag-arch-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 9px;
}

.fss-diag-card {
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  overflow: hidden;
}

.fss-diag-card-hd {
  display: flex;
  align-items: center;
  gap: 6px;
  padding: 7px 11px;
  font-size: 12px;
  font-weight: 600;
  color: var(--fss-brand-text);
  border-bottom: 1px solid var(--fss-border);
  background: rgba(128, 128, 128, 0.05);
}

.fss-diag-kv-list {
  padding: 6px 11px;
  display: flex;
  flex-direction: column;
  gap: 4px;
}

.fss-diag-kv {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: 10px;
  font-size: 11.8px;
  line-height: 1.45;
}

.fss-diag-kv > span {
  color: var(--fss-text-3);
  flex-shrink: 0;
}

.fss-diag-kv > strong {
  color: var(--fss-text);
  font-weight: 500;
  text-align: right;
  word-break: break-word;
}

.fss-diag-kv > strong.is-ok { color: var(--fss-direct-text); }
.fss-diag-kv > strong.is-err { color: var(--fss-block-text); }
.fss-diag-ms {
  font-style: normal;
  font-family: var(--fss-mono);
  font-size: 11px;
  color: var(--fss-direct-text);
  margin-left: 5px;
}

.fss-diag-lock-tag {
  display: inline-flex;
  align-items: center;
  gap: 3px;
  margin-left: 5px;
  padding: 0 5px;
  border-radius: 4px;
  font-size: 10.5px;
  background: var(--fss-warn-soft);
  color: var(--fss-warn-text);
}

.fss-diag-cap-pill {
  display: inline-block;
  padding: 1px 6px;
  border-radius: 4px;
  font-size: 10.8px;
  font-family: var(--fss-mono);
}

.fss-diag-cap-pill.is-ok {
  background: var(--fss-direct-soft);
  border: 1px solid var(--fss-direct-border);
  color: var(--fss-direct-text);
}

.fss-diag-cap-pill.is-warn {
  background: var(--fss-block-soft);
  border: 1px solid var(--fss-block-border);
  color: var(--fss-block-text);
}

/* On-demand Probe Card */
.fss-diag-probe-box {
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  padding: 9px 11px;
}

.fss-diag-probe-hd {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
}

.fss-diag-probe-title {
  display: flex;
  align-items: center;
  gap: 6px;
  font-size: 12px;
  font-weight: 600;
  color: var(--fss-brand-text);
}

.fss-diag-probe-idle {
  margin-top: 6px;
  font-size: 11.5px;
  color: var(--fss-text-3);
  line-height: 1.45;
}

.fss-diag-probe-err {
  margin-top: 6px;
  font-size: 12px;
  color: var(--fss-block-text);
}

.fss-diag-probe-grid {
  margin-top: 8px;
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(260px, 1fr));
  gap: 7px;
}

.fss-diag-probe-item {
  padding: 6px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
}

.fss-diag-probe-item.is-ok { border-color: var(--fss-direct-border); }
.fss-diag-probe-item.is-warn { border-color: var(--fss-warn-border); }
.fss-diag-probe-item.is-err { border-color: var(--fss-block-border); }

.fss-diag-probe-top {
  display: flex;
  align-items: center;
  gap: 6px;
  font-size: 11.8px;
}

.fss-diag-probe-ep {
  font-family: var(--fss-mono);
  font-size: 10.5px;
  color: var(--fss-text-3);
}

.fss-diag-probe-ms {
  margin-left: auto;
  font-family: var(--fss-mono);
  font-size: 11px;
  color: var(--fss-direct-text);
}

.fss-diag-probe-dt {
  margin-top: 3px;
  font-size: 11px;
  color: var(--fss-text-2);
}

.fss-diag-probe-logs {
  margin-top: 8px;
}

.fss-diag-link-btn {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  padding: 2px 0;
  border: none;
  background: transparent;
  color: var(--fss-brand-text);
  font-size: 11.5px;
  cursor: pointer;
}

/* Processes Tab */
.fss-diag-procs-wrap,
.fss-diag-net-wrap,
.fss-diag-bins-wrap {
  display: flex;
  flex-direction: column;
  gap: 11px;
}

.fss-diag-summary-strip {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 8px 16px;
  padding: 7px 12px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  font-size: 12px;
  color: var(--fss-text-2);
}

.fss-diag-summary-strip strong { color: var(--fss-text); }

.fss-diag-sec-title {
  font-size: 12px;
  font-weight: 600;
  color: var(--fss-text-2);
  margin-bottom: 6px;
}

.fss-diag-table-scroll {
  overflow-x: auto;
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
}

.fss-diag-table {
  width: 100%;
  border-collapse: collapse;
  font-size: 12px;
}

.fss-diag-table th,
.fss-diag-table td {
  text-align: left;
  padding: 7px 10px;
  border-bottom: 1px solid var(--fss-border);
}

.fss-diag-table.is-compact th,
.fss-diag-table.is-compact td {
  padding: 5px 10px;
}

.fss-diag-table tbody tr:last-child td { border-bottom: none; }

.fss-diag-table th {
  color: var(--fss-text-3);
  font-weight: 600;
  background: var(--fss-surface-2);
  white-space: nowrap;
}

.is-mono { font-family: var(--fss-mono); }
.is-strong { font-weight: 600; color: var(--fss-text); }
.is-muted { color: var(--fss-text-2); }
.is-dim { color: var(--fss-text-3); font-style: normal; }

.fss-diag-state {
  display: inline-block;
  padding: 1px 7px;
  border-radius: var(--fss-radius-pill);
  font-size: 11px;
  font-weight: 600;
  white-space: nowrap;
}

.fss-diag-state.is-up { background: var(--fss-direct-soft); color: var(--fss-direct-text); }
.fss-diag-state.is-down { background: var(--fss-block-soft); color: var(--fss-block-text); }
.fss-diag-state.is-off { background: var(--fss-surface-2); color: var(--fss-text-3); }

.fss-diag-ports {
  display: flex;
  flex-wrap: wrap;
  gap: 4px;
}

.fss-diag-port-tag {
  font-family: var(--fss-mono);
  font-size: 11px;
  padding: 1px 5px;
  border-radius: 4px;
  border: 1px solid var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
}

/* Network & Rules Tab */
.fss-diag-net-hd {
  display: flex;
  align-items: center;
  justify-content: space-between;
  margin-bottom: 6px;
}

.fss-diag-fw-toolbar {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}

.fss-diag-seg {
  display: inline-flex;
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  overflow: hidden;
  background: var(--fss-surface-2);
}

.fss-diag-seg button {
  padding: 4px 10px;
  border: none;
  background: transparent;
  color: var(--fss-text-2);
  font-size: 11.8px;
  cursor: pointer;
}

.fss-diag-seg button.is-active {
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
}

.fss-diag-search-box {
  flex: 1 1 200px;
  display: flex;
  align-items: center;
  gap: 6px;
  padding: 0 9px;
  height: 28px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text-3);
}

.fss-diag-search-inp {
  flex: 1;
  min-width: 0;
  border: none;
  outline: none;
  background: transparent;
  color: var(--fss-text);
  font-size: 12px;
}

.fss-diag-chk-inline {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 12px;
  color: var(--fss-text-2);
  cursor: pointer;
  user-select: none;
}

.fss-diag-accordions {
  display: flex;
  flex-direction: column;
  gap: 7px;
}

.fss-diag-acc {
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  overflow: hidden;
  background: var(--fss-surface-2);
}

.fss-diag-acc-sum {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 7px 11px;
  cursor: pointer;
  font-size: 12px;
  font-weight: 600;
  color: var(--fss-text);
  user-select: none;
}

.fss-diag-chain-title {
  display: flex;
  align-items: center;
  gap: 7px;
  flex-wrap: wrap;
}

.fss-diag-tbl-pill {
  font-family: var(--fss-mono);
  font-size: 10.5px;
  padding: 1px 6px;
  border-radius: 4px;
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  text-transform: uppercase;
}

.fss-diag-chain-right {
  display: flex;
  align-items: center;
  gap: 8px;
}

.fss-diag-acc-cnt {
  font-size: 11px;
  color: var(--fss-text-3);
  font-weight: 400;
}

.fss-diag-acc-cnt.is-hit-cnt {
  color: var(--fss-direct-text);
  font-weight: 500;
}

.fss-diag-mini-copy {
  padding: 2px 7px;
  border-radius: 4px;
  border: 1px solid var(--fss-border);
  background: var(--fss-btn-bg);
  color: var(--fss-text-2);
  font-size: 11px;
  cursor: pointer;
}

.fss-diag-mini-copy:hover {
  border-color: var(--fss-brand-border);
  color: var(--fss-brand-text);
}

.fss-diag-rule-lines {
  background: rgba(0, 0, 0, 0.28);
  padding: 6px 0;
  overflow-x: auto;
  font-family: var(--fss-mono);
  font-size: 11.2px;
  line-height: 1.5;
}

.fss-diag-rule-subhd {
  padding: 4px 12px 2px;
  color: var(--fss-brand-text);
  font-weight: 600;
}

.fss-diag-rule-ln {
  padding: 1px 12px;
  white-space: pre;
  color: var(--fss-text-2);
  border-left: 2px solid transparent;
}

.fss-diag-rule-ln.is-hit {
  color: var(--fss-text);
  border-left-color: var(--fss-direct);
  background: rgba(34, 197, 94, 0.06);
}

.fss-diag-pre {
  margin: 6px 0 0;
  padding: 9px 11px;
  border-radius: var(--fss-radius-sm);
  background: rgba(0, 0, 0, 0.30);
  color: var(--fss-text);
  font-family: var(--fss-mono);
  font-size: 11px;
  line-height: 1.48;
  max-height: 220px;
  overflow: auto;
  white-space: pre-wrap;
  word-break: break-all;
}

/* Binaries Tab */
.fss-diag-bin-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(260px, 1fr));
  gap: 8px;
}

.fss-diag-bin-card {
  display: flex;
  flex-direction: column;
  gap: 4px;
  padding: 9px 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}

.fss-diag-bin-top {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}

.fss-diag-bin-link {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  color: var(--fss-text);
  text-decoration: none;
  transition: color 0.15s ease;
}

.fss-diag-bin-link:hover,
.fss-diag-bin-link:hover .fss-diag-bin-name {
  color: var(--fss-brand-text);
  text-decoration: underline;
  text-underline-offset: 2px;
}

.fss-diag-bin-link :deep(svg) {
  color: var(--fss-text-3);
  flex-shrink: 0;
}

.fss-diag-bin-link:hover :deep(svg) {
  color: var(--fss-brand-text);
}

.fss-diag-bin-name { font-weight: 600; font-size: 12.5px; color: var(--fss-text); font-family: var(--fss-mono); }
.fss-diag-bin-ver { font-family: var(--fss-mono); font-size: 11.5px; color: var(--fss-brand-text); }
.fss-diag-bin-note { font-size: 11.2px; color: var(--fss-text-3); }
.fss-diag-bin-caps { display: flex; align-items: center; gap: 6px; margin-top: 2px; flex-wrap: wrap; }

/* Footer */
.fss-diag-foot {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 10px 16px;
  border-top: 1px solid var(--fss-border);
  flex-wrap: wrap;
}

.fss-diag-foot-note {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 11.5px;
  color: var(--fss-text-3);
}

.fss-diag-foot-btns {
  display: flex;
  align-items: center;
  gap: 8px;
  margin-left: auto;
  flex-wrap: wrap;
}

@media (max-width: 760px) {
  .fss-diag-pipe { flex-direction: column; }
  .fss-diag-pipe-arrow { display: none; }
  .fss-diag-res-grid,
  .fss-diag-arch-grid { grid-template-columns: 1fr; }
}
</style>
