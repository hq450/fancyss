<script setup>
import { computed, nextTick, onBeforeUnmount, onMounted, provide, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import { shellState } from '../runtime/host.js';
import { fssUi } from '../runtime/ui-state.js';
import { fallback_copy_text } from '../runtime/utils.js';
import { useShuntStore } from '../shared/useShuntStore.js';
import { parseLogLines } from '../shunt/pages-utils.js';
import {
  VNODE_LOG_MODES,
  buildVNodeLogContext,
  parseVNodeLogText,
  vnodeEventsToPlainText,
} from '../shunt/vnode-log.js';

const props = defineProps({
  bridge: { type: Object, default: null },
  productionGuard: { type: Boolean, default: false },
});

const store = useShuntStore(props.bridge, props.productionGuard);
const { skin, pagesRefreshTick, nodeGroups, displayNodes, nodesHostSnapshot } = store;
provide('fssSkin', skin);

const pagesHost = computed(() => props.bridge?.pagesHost || null);

// 'plugin' | 'subscribe' | 'xray' | 'vnode' | 'dns'
const activeTab = ref('plugin');
const smartdnsKind = ref('audit'); // 'audit' | 'error'
const vnodeFilterBal = ref(''); // '' = all virtual nodes
const vnodeSwitchOnly = ref(false);

const runtimeStatus = ref({
  plugin_enabled: false,
  core: 'none',
  xray_available: false,
  dns_engine: 'chinadns',
  max_bytes: 262144,
  xray: { enabled: false, level: 'info', remaining_sec: 0, size_bytes: 0 },
  chinadns: { enabled: false, remaining_sec: 0, size_bytes: 0 },
  smartdns: { available: false, audit_bytes: 0, error_bytes: 0 },
  vnode: { mode: 1, size_bytes: 0, max_bytes: 131072 },
});

const xrayLevel = ref('info');
const xrayTtlMin = ref('10');
const chinadnsTtlMin = ref('10');
const toggling = ref(false);
const clearing = ref(false);

const rawText = ref('');
const loading = ref(false);
const errorText = ref('');
const lineWrap = ref(true);
const autoScroll = ref(true);
const livePaused = ref(false);
const copied = ref(false);
const viewportRef = ref(null);

let cancelLoader = null;
let livePollTimer = null;
let countdownTimer = null;

const isLogsPageVisible = computed(() => Number(shellState.activeTab) === 10);
const isXrayTabAvailable = computed(() => Boolean(runtimeStatus.value.plugin_enabled && runtimeStatus.value.xray_available));
const isVNodeTabAvailable = computed(() => Boolean(isXrayTabAvailable.value || (nodeGroups.value || []).length > 0));
const isDnsTabAvailable = computed(() => Boolean(runtimeStatus.value.plugin_enabled));
const dnsEngine = computed(() => (runtimeStatus.value.dns_engine === 'smartdns' ? 'smartdns' : 'chinadns'));
const dnsTabLabel = computed(() => (dnsEngine.value === 'smartdns' ? 'SmartDNS' : 'ChinaDNS-NG'));

const currentLoadKey = computed(() => {
  if (activeTab.value === 'subscribe') return 'subscribe';
  if (activeTab.value === 'xray') return 'xray';
  if (activeTab.value === 'vnode') return 'vnode';
  if (activeTab.value === 'dns') {
    if (dnsEngine.value === 'smartdns') {
      return smartdnsKind.value === 'error' ? 'smartdns-error' : 'smartdns-audit';
    }
    return 'chinadns';
  }
  return 'plugin';
});

const isRuntimeLiveTab = computed(() => activeTab.value === 'xray' || activeTab.value === 'dns' || activeTab.value === 'vnode');

const isCurrentLiveEnabled = computed(() => {
  if (activeTab.value === 'xray') return Boolean(runtimeStatus.value.xray?.enabled);
  if (activeTab.value === 'vnode') return true;
  if (activeTab.value === 'dns') {
    if (dnsEngine.value === 'smartdns') return Boolean(runtimeStatus.value.smartdns?.available);
    return Boolean(runtimeStatus.value.chinadns?.enabled);
  }
  return false;
});

const currentRemainingSec = computed(() => {
  if (activeTab.value === 'xray') return Math.max(0, Number(runtimeStatus.value.xray?.remaining_sec || 0));
  if (activeTab.value === 'dns' && dnsEngine.value === 'chinadns') {
    return Math.max(0, Number(runtimeStatus.value.chinadns?.remaining_sec || 0));
  }
  return 0;
});

const currentSizeBytes = computed(() => {
  if (activeTab.value === 'xray') return Number(runtimeStatus.value.xray?.size_bytes || 0);
  if (activeTab.value === 'vnode') return Number(runtimeStatus.value.vnode?.size_bytes || 0);
  if (activeTab.value === 'dns') {
    if (dnsEngine.value === 'smartdns') {
      return Number(smartdnsKind.value === 'error' ? runtimeStatus.value.smartdns?.error_bytes : runtimeStatus.value.smartdns?.audit_bytes) || 0;
    }
    return Number(runtimeStatus.value.chinadns?.size_bytes || 0);
  }
  return 0;
});

const currentMaxBytes = computed(() => {
  if (activeTab.value === 'vnode') return Number(runtimeStatus.value.vnode?.max_bytes || 131072);
  if (activeTab.value === 'dns' && dnsEngine.value === 'smartdns') {
    return smartdnsKind.value === 'error' ? 65536 : 262144;
  }
  return Number(runtimeStatus.value.max_bytes || 262144);
});

const allLines = computed(() => parseLogLines(rawText.value));

const vnodeLogContext = computed(() =>
  buildVNodeLogContext({
    groups: nodeGroups.value,
    nodes: displayNodes.value,
    nodesHost: nodesHostSnapshot.value,
  })
);

const vnodeEvents = computed(() =>
  activeTab.value === 'vnode'
    ? parseVNodeLogText(rawText.value, vnodeLogContext.value, {
        balancerTag: vnodeFilterBal.value,
        switchOnly: vnodeSwitchOnly.value,
        newestFirst: false,
      })
    : []
);

const hasExportableContent = computed(() =>
  activeTab.value === 'vnode' ? vnodeEvents.value.length > 0 : allLines.value.length > 0
);

function groupBalTag(g) {
  const id = String(g?.id || '').trim();
  if (!id) return '';
  return id.startsWith('bal_') ? id : `bal_${id}`;
}

function formatBytesShort(bytes) {
  const n = Math.max(0, Number(bytes) || 0);
  if (n < 1024) return `${n} B`;
  if (n < 1024 * 1024) return `${(n / 1024).toFixed(n < 10240 ? 1 : 0)} KB`;
  return `${(n / (1024 * 1024)).toFixed(2)} MB`;
}

function formatCountdown(sec) {
  const s = Math.max(0, Math.floor(Number(sec) || 0));
  const mm = String(Math.floor(s / 60)).padStart(2, '0');
  const ss = String(s % 60).padStart(2, '0');
  return `${mm}:${ss}`;
}

async function scrollBottom(force = false) {
  if (!force && !autoScroll.value) return;
  await nextTick();
  if (viewportRef.value) {
    viewportRef.value.scrollTop = viewportRef.value.scrollHeight;
  }
}

function scrollTopNow() {
  if (viewportRef.value) viewportRef.value.scrollTop = 0;
}

function stopCurrentLoader() {
  if (typeof cancelLoader === 'function') {
    try { cancelLoader(); } catch { /* ignore */ }
    cancelLoader = null;
  }
}

function stopLivePoll() {
  if (livePollTimer) {
    clearTimeout(livePollTimer);
    livePollTimer = null;
  }
}

function scheduleLivePoll() {
  stopLivePoll();
  if (!isLogsPageVisible.value || livePaused.value) return;
  if (typeof document !== 'undefined' && document.hidden) return;
  if (!isRuntimeLiveTab.value || !isCurrentLiveEnabled.value) return;
  livePollTimer = setTimeout(async () => {
    livePollTimer = null;
    if (!isLogsPageVisible.value || livePaused.value || !isRuntimeLiveTab.value || !isCurrentLiveEnabled.value) return;
    await refreshRuntimeStatus(false);
    if (!isCurrentLiveEnabled.value) return;
    fetchLog({ silent: true });
  }, 2000);
}

async function refreshRuntimeStatus(syncDraft = false) {
  if (!pagesHost.value?.getRuntimeLogStatus) return;
  const st = await pagesHost.value.getRuntimeLogStatus();
  if (!st || typeof st !== 'object') return;
  runtimeStatus.value = {
    plugin_enabled: Boolean(st.plugin_enabled),
    core: String(st.core || 'none'),
    xray_available: Boolean(st.xray_available),
    dns_engine: st.dns_engine === 'smartdns' ? 'smartdns' : 'chinadns',
    max_bytes: Number(st.max_bytes || 262144),
    xray: {
      enabled: Boolean(st.xray?.enabled),
      level: st.xray?.level === 'warning' ? 'warning' : 'info',
      remaining_sec: Number(st.xray?.remaining_sec || 0),
      size_bytes: Number(st.xray?.size_bytes || 0),
    },
    chinadns: {
      enabled: Boolean(st.chinadns?.enabled),
      remaining_sec: Number(st.chinadns?.remaining_sec || 0),
      size_bytes: Number(st.chinadns?.size_bytes || 0),
    },
    smartdns: {
      available: Boolean(st.smartdns?.available),
      audit_bytes: Number(st.smartdns?.audit_bytes || 0),
      error_bytes: Number(st.smartdns?.error_bytes || 0),
    },
    vnode: {
      mode: Number(st.vnode?.mode) === 0 || Number(st.vnode?.mode) === 2 ? Number(st.vnode.mode) : 1,
      size_bytes: Number(st.vnode?.size_bytes || 0),
      max_bytes: Number(st.vnode?.max_bytes || 131072),
    },
  };
  if (syncDraft && runtimeStatus.value.xray.enabled) {
    xrayLevel.value = runtimeStatus.value.xray.level;
  }
  if (activeTab.value === 'xray' && !isXrayTabAvailable.value) {
    activeTab.value = 'plugin';
  } else if (activeTab.value === 'vnode' && !isVNodeTabAvailable.value) {
    activeTab.value = 'plugin';
  } else if (activeTab.value === 'dns' && !isDnsTabAvailable.value) {
    activeTab.value = 'plugin';
  }
}

function fetchLog({ silent = false } = {}) {
  stopCurrentLoader();
  stopLivePoll();
  const key = currentLoadKey.value;
  if (isRuntimeLiveTab.value && !isCurrentLiveEnabled.value) {
    rawText.value = '';
    errorText.value = '';
    loading.value = false;
    return;
  }
  if (!silent) {
    errorText.value = '';
    loading.value = true;
  }
  if (!pagesHost.value?.loadLog) {
    loading.value = false;
    errorText.value = '当前宿主未提供日志读取接口。';
    return;
  }

  let acc = '';
  cancelLoader = pagesHost.value.loadLog(key, {
    onLine: (line) => {
      acc += (acc ? '\n' : '') + String(line ?? '');
      rawText.value = acc;
      scrollBottom();
    },
    onReplace: (full) => {
      acc = String(full || '');
      rawText.value = acc;
      errorText.value = '';
      scrollBottom();
    },
    onDone: () => {
      loading.value = false;
      scrollBottom();
      scheduleLivePoll();
    },
    onError: (msg) => {
      loading.value = false;
      if (!silent) {
        errorText.value = String(msg || '获取日志失败。');
      }
      scheduleLivePoll();
    },
  });
}

async function selectTab(tab) {
  if (activeTab.value === tab && rawText.value) {
    await refreshRuntimeStatus(false);
    fetchLog({ silent: true });
    return;
  }
  stopCurrentLoader();
  stopLivePoll();
  activeTab.value = tab;
  livePaused.value = false;
  rawText.value = '';
  errorText.value = '';
  if (tab === 'xray' || tab === 'dns' || tab === 'vnode') {
    await refreshRuntimeStatus(true);
  }
  fetchLog({ silent: false });
}

async function handleSetVNodeMode(mode) {
  const next = Number(mode);
  if (toggling.value || next === Number(runtimeStatus.value.vnode?.mode)) return;
  if (!pagesHost.value?.setVNodeLogMode) return;
  toggling.value = true;
  try {
    const res = await pagesHost.value.setVNodeLogMode(next);
    if (!res?.ok) {
      fssUi.msg(res?.message || '切换虚拟节点日志档位失败', { tone: 'danger' });
      return;
    }
    runtimeStatus.value.vnode.mode = next;
    const meta = VNODE_LOG_MODES.find((m) => m.value === next);
    fssUi.msg(`虚拟节点日志已切换至「${meta?.label || next}」档（实时热生效，无需重启 Xray）`, { tone: 'success' });
    await refreshRuntimeStatus(false);
    fetchLog({ silent: true });
  } finally {
    toggling.value = false;
  }
}

function switchSmartDnsKind(kind) {
  if (smartdnsKind.value === kind) return;
  smartdnsKind.value = kind;
  rawText.value = '';
  fetchLog({ silent: false });
}

async function handleEnableLive(target) {
  if (toggling.value || !pagesHost.value?.enableRuntimeLog) return;
  toggling.value = true;
  errorText.value = '';
  try {
    const opts = target === 'xray'
      ? { level: xrayLevel.value, ttlMin: xrayTtlMin.value }
      : { ttlMin: chinadnsTtlMin.value };
    const res = await pagesHost.value.enableRuntimeLog(target, opts);
    if (!res?.ok) {
      fssUi.msg(res?.message || '开启实时日志失败', { tone: 'danger' });
      return;
    }
    livePaused.value = false;
    await refreshRuntimeStatus(true);
    fssUi.msg(
      target === 'xray'
        ? `Xray 实时日志已开启（${xrayTtlMin.value} 分钟后自动关闭）`
        : `ChinaDNS-NG 实时日志已开启（${chinadnsTtlMin.value} 分钟后自动关闭）`,
      { tone: 'success' }
    );
    fetchLog({ silent: false });
  } finally {
    toggling.value = false;
  }
}

async function handleDisableLive(target) {
  if (toggling.value || !pagesHost.value?.disableRuntimeLog) return;
  toggling.value = true;
  stopLivePoll();
  try {
    const res = await pagesHost.value.disableRuntimeLog(target);
    if (!res?.ok) {
      fssUi.msg(res?.message || '关闭实时日志失败', { tone: 'danger' });
      return;
    }
    rawText.value = '';
    await refreshRuntimeStatus(false);
    fssUi.msg('实时日志已关闭，已恢复静默零开销模式', { tone: 'success' });
  } finally {
    toggling.value = false;
  }
}

async function handleClearLive() {
  if (clearing.value || !pagesHost.value?.clearRuntimeLog) return;
  clearing.value = true;
  try {
    const res = await pagesHost.value.clearRuntimeLog(currentLoadKey.value);
    if (!res?.ok) {
      fssUi.msg(res?.message || '清空日志失败', { tone: 'danger' });
      return;
    }
    rawText.value = '';
    await refreshRuntimeStatus(false);
    fssUi.msg('已清空当前日志缓冲', { tone: 'success' });
    scheduleLivePoll();
  } finally {
    clearing.value = false;
  }
}

function toggleLivePause() {
  livePaused.value = !livePaused.value;
  if (!livePaused.value) {
    fetchLog({ silent: true });
  } else {
    stopLivePoll();
  }
}

async function copyAll() {
  const txt = activeTab.value === 'vnode'
    ? vnodeEventsToPlainText(vnodeEvents.value)
    : allLines.value.map((l) => l.text).join('\n');
  if (!txt) return;
  const ok = await fallback_copy_text(txt);
  if (ok) {
    copied.value = true;
    fssUi.msg('已复制日志到剪贴板', { tone: 'success', duration: 2000 });
    setTimeout(() => { copied.value = false; }, 1600);
  } else {
    fssUi.msg('复制失败，请手动选中复制', { tone: 'warn' });
  }
}

function downloadLog() {
  const txt = activeTab.value === 'vnode'
    ? vnodeEventsToPlainText(vnodeEvents.value)
    : allLines.value.map((l) => l.text).join('\n');
  if (!txt) return;
  const model = String(shellState.pkg?.model || 'router').replace(/[^A-Za-z0-9_-]+/g, '_').replace(/^_+|_+$/g, '') || 'router';
  const now = new Date();
  const pad = (v) => (v < 10 ? `0${v}` : `${v}`);
  const ts = `${now.getFullYear()}${pad(now.getMonth() + 1)}${pad(now.getDate())}-${pad(now.getHours())}${pad(now.getMinutes())}`;
  const blob = new Blob([txt], { type: 'text/plain;charset=utf-8' });
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = `fancyss_${currentLoadKey.value}_log_${model}_${ts}.txt`;
  a.click();
  URL.revokeObjectURL(url);
}

function handleVisibilityChange() {
  if (typeof document === 'undefined') return;
  if (document.hidden) {
    stopLivePoll();
  } else if (isLogsPageVisible.value) {
    scheduleLivePoll();
  }
}

let detachStore = null;
onMounted(async () => {
  detachStore = store.attach();
  if (typeof document !== 'undefined') {
    document.addEventListener('visibilitychange', handleVisibilityChange);
  }
  countdownTimer = setInterval(() => {
    if (runtimeStatus.value.xray.enabled && runtimeStatus.value.xray.remaining_sec > 0) {
      runtimeStatus.value.xray.remaining_sec = Math.max(0, runtimeStatus.value.xray.remaining_sec - 1);
      if (runtimeStatus.value.xray.remaining_sec === 0) refreshRuntimeStatus(false);
    }
    if (runtimeStatus.value.chinadns.enabled && runtimeStatus.value.chinadns.remaining_sec > 0) {
      runtimeStatus.value.chinadns.remaining_sec = Math.max(0, runtimeStatus.value.chinadns.remaining_sec - 1);
      if (runtimeStatus.value.chinadns.remaining_sec === 0) refreshRuntimeStatus(false);
    }
  }, 1000);
  await refreshRuntimeStatus(true);
  fetchLog({ silent: false });
});

onBeforeUnmount(() => {
  stopCurrentLoader();
  stopLivePoll();
  if (countdownTimer) { clearInterval(countdownTimer); countdownTimer = null; }
  if (typeof document !== 'undefined') {
    document.removeEventListener('visibilitychange', handleVisibilityChange);
  }
  if (detachStore) detachStore();
});

watch(isLogsPageVisible, async (vis) => {
  if (vis) {
    await refreshRuntimeStatus(false);
    fetchLog({ silent: Boolean(rawText.value) });
  } else {
    stopLivePoll();
  }
});

watch(pagesRefreshTick, async () => {
  if (!isLogsPageVisible.value) return;
  await refreshRuntimeStatus(false);
  fetchLog({ silent: Boolean(rawText.value) });
});

watch(() => props.bridge?.getSkin?.(), () => {
  if (props.bridge?.getSkin) skin.value = props.bridge.getSkin();
});
</script>

<template>
  <div class="fss-adv-shunt fss-logs-page" :data-fss-skin="skin">
    <section class="fss-kv-card fss-log-card">
      <!-- Unified Compact Header Band -->
      <div class="fss-kv-band fss-logs-band">
        <div class="fss-kv-band-left fss-logs-band-left">
          <div class="fss-seg-switch" role="tablist" aria-label="日志分类">
            <button
              type="button"
              class="fss-seg-btn"
              :class="{ 'is-active': activeTab === 'plugin' }"
              role="tab"
              :aria-selected="activeTab === 'plugin'"
              @click="selectTab('plugin')"
            >
              <FssIcon name="terminal" size="xs" />
              <span>插件</span>
            </button>
            <button
              type="button"
              class="fss-seg-btn"
              :class="{ 'is-active': activeTab === 'subscribe' }"
              role="tab"
              :aria-selected="activeTab === 'subscribe'"
              @click="selectTab('subscribe')"
            >
              <FssIcon name="sync" size="xs" />
              <span>订阅</span>
            </button>
            <button
              v-if="isXrayTabAvailable"
              type="button"
              class="fss-seg-btn"
              :class="{ 'is-active': activeTab === 'xray' }"
              role="tab"
              :aria-selected="activeTab === 'xray'"
              @click="selectTab('xray')"
            >
              <span v-if="runtimeStatus.xray.enabled" class="fss-live-dot" aria-hidden="true" />
              <FssIcon v-else name="activity" size="xs" />
              <span>Xray</span>
            </button>
            <button
              v-if="isVNodeTabAvailable"
              type="button"
              class="fss-seg-btn"
              :class="{ 'is-active': activeTab === 'vnode' }"
              role="tab"
              :aria-selected="activeTab === 'vnode'"
              @click="selectTab('vnode')"
            >
              <span v-if="runtimeStatus.vnode.mode > 0" class="fss-live-dot" aria-hidden="true" />
              <FssIcon v-else name="layers" size="xs" />
              <span>虚拟节点</span>
            </button>
            <button
              v-if="isDnsTabAvailable"
              type="button"
              class="fss-seg-btn"
              :class="{ 'is-active': activeTab === 'dns' }"
              role="tab"
              :aria-selected="activeTab === 'dns'"
              @click="selectTab('dns')"
            >
              <span
                v-if="(dnsEngine === 'chinadns' && runtimeStatus.chinadns.enabled) || (dnsEngine === 'smartdns' && runtimeStatus.smartdns.available)"
                class="fss-live-dot"
                aria-hidden="true"
              />
              <FssIcon v-else name="globe" size="xs" />
              <span>{{ dnsTabLabel }}</span>
            </button>
          </div>
        </div>

        <div class="fss-kv-band-right fss-log-ops">
          <button
            type="button"
            class="fss-btn fss-btn--xs"
            :class="{ 'fss-btn--primary': lineWrap }"
            title="切换自动换行"
            @click="lineWrap = !lineWrap"
          >
            <FssIcon name="wrap" size="xs" />
            <span>换行</span>
          </button>
          <button
            type="button"
            class="fss-btn fss-btn--xs"
            :disabled="loading"
            @click="refreshRuntimeStatus(false).then(() => fetchLog({ silent: false }))"
          >
            <FssIcon name="sync" size="xs" />
            <span>{{ loading ? '读取中…' : '刷新' }}</span>
          </button>
          <button type="button" class="fss-btn fss-btn--xs" :disabled="!hasExportableContent" @click="copyAll">
            <FssIcon :name="copied ? 'check' : 'copy'" size="xs" />
            <span>{{ copied ? '已复制' : '复制' }}</span>
          </button>
          <button type="button" class="fss-btn fss-btn--xs" :disabled="!hasExportableContent" @click="downloadLog">
            <FssIcon name="download" size="xs" />
            <span>导出</span>
          </button>
        </div>
      </div>

      <!-- Runtime Live Debug Control Strip (Xray / ChinaDNS-NG / SmartDNS) -->
      <div v-if="activeTab === 'xray'" class="fss-live-strip" :class="{ 'is-live': runtimeStatus.xray.enabled }">
        <template v-if="!runtimeStatus.xray.enabled">
          <div class="fss-live-desc">
            <FssIcon name="info" size="xs" />
            <span>默认静默零开销；按需开启将短暂重载 Xray，滚动上限 <strong>256 KB</strong>，到期自动恢复静默。</span>
          </div>
          <div class="fss-live-ctrls">
            <select v-model="xrayLevel" class="fss-select fss-live-sel" aria-label="Xray 日志级别" :disabled="toggling">
              <option value="info">连接与分流 (info)</option>
              <option value="warning">仅告警/错误 (warning)</option>
            </select>
            <select v-model="xrayTtlMin" class="fss-select fss-live-sel" aria-label="自动关闭时长" :disabled="toggling">
              <option value="5">5 分钟后自动关闭</option>
              <option value="10">10 分钟后自动关闭</option>
              <option value="15">15 分钟后自动关闭</option>
              <option value="30">30 分钟后自动关闭</option>
            </select>
            <button type="button" class="fss-btn fss-btn--xs fss-btn--primary" :disabled="toggling" @click="handleEnableLive('xray')">
              <span>{{ toggling ? '重载 Xray 中…' : '开启实时日志' }}</span>
            </button>
          </div>
        </template>
        <template v-else>
          <div class="fss-live-desc">
            <span class="fss-live-dot" aria-hidden="true" />
            <span>
              Xray 实时记录中（级别 <code>{{ runtimeStatus.xray.level }}</code>）·
              剩余 <strong class="fss-mono">{{ formatCountdown(currentRemainingSec) }}</strong> ·
              缓冲 <span class="fss-mono">{{ formatBytesShort(currentSizeBytes) }} / {{ formatBytesShort(currentMaxBytes) }}</span>
            </span>
          </div>
          <div class="fss-live-ctrls">
            <button type="button" class="fss-btn fss-btn--xs" @click="toggleLivePause">
              <span>{{ livePaused ? '恢复自动刷新' : '暂停自动刷新' }}</span>
            </button>
            <button type="button" class="fss-btn fss-btn--xs" :disabled="clearing" @click="handleClearLive">清空</button>
            <button type="button" class="fss-btn fss-btn--xs fss-btn--danger" :disabled="toggling" @click="handleDisableLive('xray')">
              {{ toggling ? '关闭中…' : '立即停止' }}
            </button>
          </div>
        </template>
      </div>

      <div v-else-if="activeTab === 'vnode'" class="fss-live-strip" :class="{ 'is-live': runtimeStatus.vnode.mode > 0 }">
        <div class="fss-live-desc">
          <div class="fss-seg-mini" role="radiogroup" aria-label="虚拟节点日志档位">
            <button
              v-for="m in VNODE_LOG_MODES"
              :key="m.value"
              type="button"
              class="fss-seg-mbtn"
              :class="{ 'is-active': Number(runtimeStatus.vnode.mode) === m.value }"
              :disabled="toggling"
              :title="m.desc"
              @click="handleSetVNodeMode(m.value)"
            >{{ m.label }}</button>
          </div>
          <select
            v-if="(nodeGroups || []).length > 0"
            v-model="vnodeFilterBal"
            class="fss-select fss-live-sel"
            aria-label="按虚拟节点筛选"
          >
            <option value="">全部虚拟节点</option>
            <option v-for="(g, idx) in nodeGroups" :key="g.id" :value="groupBalTag(g)">V{{ idx + 1 }}. {{ g.name }}</option>
          </select>
          <label class="fss-chk-inline">
            <input v-model="vnodeSwitchOnly" type="checkbox" />
            <span>仅看切换</span>
          </label>
          <span>
            缓冲 <span class="fss-mono">{{ formatBytesShort(currentSizeBytes) }} / {{ formatBytesShort(currentMaxBytes) }}</span>
          </span>
        </div>
        <div class="fss-live-ctrls">
          <button type="button" class="fss-btn fss-btn--xs" @click="toggleLivePause">
            <span>{{ livePaused ? '恢复自动刷新' : '暂停自动刷新' }}</span>
          </button>
          <button type="button" class="fss-btn fss-btn--xs" :disabled="clearing || !rawText.trim()" @click="handleClearLive">清空</button>
        </div>
      </div>

      <div v-else-if="activeTab === 'dns' && dnsEngine === 'chinadns'" class="fss-live-strip" :class="{ 'is-live': runtimeStatus.chinadns.enabled }">
        <template v-if="!runtimeStatus.chinadns.enabled">
          <div class="fss-live-desc">
            <FssIcon name="info" size="xs" />
            <span>默认静默零开销；开启详细解析日志（<code>-v</code>）仅热重载 ChinaDNS-NG（约 150ms，不断代理），上限 <strong>256 KB</strong>。</span>
          </div>
          <div class="fss-live-ctrls">
            <select v-model="chinadnsTtlMin" class="fss-select fss-live-sel" aria-label="自动关闭时长" :disabled="toggling">
              <option value="5">5 分钟后自动关闭</option>
              <option value="10">10 分钟后自动关闭</option>
              <option value="15">15 分钟后自动关闭</option>
              <option value="30">30 分钟后自动关闭</option>
            </select>
            <button type="button" class="fss-btn fss-btn--xs fss-btn--primary" :disabled="toggling" @click="handleEnableLive('chinadns')">
              <span>{{ toggling ? '热重载 DNS 中…' : '开启实时日志' }}</span>
            </button>
          </div>
        </template>
        <template v-else>
          <div class="fss-live-desc">
            <span class="fss-live-dot" aria-hidden="true" />
            <span>
              ChinaDNS-NG 详细记录中（<code>-v</code>）·
              剩余 <strong class="fss-mono">{{ formatCountdown(currentRemainingSec) }}</strong> ·
              缓冲 <span class="fss-mono">{{ formatBytesShort(currentSizeBytes) }} / {{ formatBytesShort(currentMaxBytes) }}</span>
            </span>
          </div>
          <div class="fss-live-ctrls">
            <button type="button" class="fss-btn fss-btn--xs" @click="toggleLivePause">
              <span>{{ livePaused ? '恢复自动刷新' : '暂停自动刷新' }}</span>
            </button>
            <button type="button" class="fss-btn fss-btn--xs" :disabled="clearing" @click="handleClearLive">清空</button>
            <button type="button" class="fss-btn fss-btn--xs fss-btn--danger" :disabled="toggling" @click="handleDisableLive('chinadns')">
              {{ toggling ? '关闭中…' : '立即停止' }}
            </button>
          </div>
        </template>
      </div>

      <div v-else-if="activeTab === 'dns' && dnsEngine === 'smartdns'" class="fss-live-strip is-live">
        <div class="fss-live-desc">
          <div class="fss-seg-mini" role="tablist" aria-label="SmartDNS 日志类型">
            <button
              type="button"
              class="fss-seg-mbtn"
              :class="{ 'is-active': smartdnsKind === 'audit' }"
              @click="switchSmartDnsKind('audit')"
            >查询审计</button>
            <button
              type="button"
              class="fss-seg-mbtn"
              :class="{ 'is-active': smartdnsKind === 'error' }"
              @click="switchSmartDnsKind('error')"
            >错误日志</button>
          </div>
          <span>
            内置滚动日志（免重启直读）· 缓冲 <span class="fss-mono">{{ formatBytesShort(currentSizeBytes) }} / {{ formatBytesShort(currentMaxBytes) }}</span>
          </span>
        </div>
        <div class="fss-live-ctrls">
          <button type="button" class="fss-btn fss-btn--xs" @click="toggleLivePause">
            <span>{{ livePaused ? '恢复自动刷新' : '暂停自动刷新' }}</span>
          </button>
          <button type="button" class="fss-btn fss-btn--xs" :disabled="clearing" @click="handleClearLive">清空</button>
        </div>
      </div>

      <!-- Log Terminal Body -->
      <div class="fss-log-body-wrap">
        <div ref="viewportRef" class="fss-log-viewport" :class="{ 'is-wrap': lineWrap }">
          <div v-if="errorText" class="fss-log-empty is-err">{{ errorText }}</div>
          <div v-else-if="isRuntimeLiveTab && !isCurrentLiveEnabled" class="fss-log-empty">
            {{ activeTab === 'xray' ? 'Xray 实时日志未开启，点击上方「开启实时日志」即可实时查看连接与分流命中。' : 'ChinaDNS-NG 实时日志未开启，点击上方「开启实时日志」即可实时查看域名解析与分组判定。' }}
          </div>
          <div v-else-if="activeTab === 'vnode'">
            <div v-if="loading && !vnodeEvents.length" class="fss-log-empty">正在读取虚拟节点调度日志…</div>
            <div v-else-if="!vnodeEvents.length" class="fss-log-empty">
              <template v-if="Number(runtimeStatus.vnode.mode) === 0">
                当前已关闭虚拟节点调度日志，点击上方「标准」或「详细」即可实时开始记录（无需重启 Xray）。
              </template>
              <template v-else-if="vnodeSwitchOnly">
                当前筛选下暂无出口切换记录，取消勾选「仅看切换」可查看探活保护与复测等事件。
              </template>
              <template v-else>
                暂无虚拟节点调度记录；主出口初选、主动让位、竞争取代或手动锁定时将自动记录于此。
              </template>
            </div>
            <div v-else class="fss-vnode-log-list">
              <div
                v-for="ev in vnodeEvents"
                :key="ev.id"
                class="fss-vnode-log-row"
                :class="`is-${ev.badge.tone}`"
              >
                <span class="fss-vnode-log-time fss-mono">{{ ev.timeText }}</span>
                <span class="fss-vnode-log-badge" :class="`is-${ev.badge.tone}`">{{ ev.badge.label }}</span>
                <div class="fss-vnode-log-main">
                  <div class="fss-vnode-log-top">
                    <span v-if="!vnodeFilterBal" class="fss-vnode-log-grp">{{ ev.groupName }}</span>
                    <span v-if="ev.transitionText" class="fss-vnode-log-trans">{{ ev.transitionText }}</span>
                  </div>
                  <div class="fss-vnode-log-reason">{{ ev.reasonText }}</div>
                </div>
              </div>
            </div>
          </div>
          <div v-else-if="loading && !allLines.length" class="fss-log-empty">正在读取日志…</div>
          <div v-else-if="!allLines.length" class="fss-log-empty">
            暂无日志记录（等待新流量或任务输出）。
          </div>
          <div v-else class="fss-log-lines fss-mono">
            <div v-for="ln in allLines" :key="ln.num" class="fss-log-line" :class="`is-${ln.level}`">
              <span class="fss-log-num">{{ ln.num }}</span>
              <span class="fss-log-txt">{{ ln.text }}</span>
            </div>
          </div>
        </div>
      </div>

      <!-- Footer -->
      <div class="fss-log-foot">
        <div class="fss-log-foot-left">
          <span v-if="isRuntimeLiveTab && isCurrentLiveEnabled" class="fss-log-live-tag">
            {{ livePaused ? '已暂停刷新' : '每 2 秒自动更新（最多展示末 400 行）' }}
          </span>
        </div>
        <div class="fss-log-foot-right">
          <button type="button" class="fss-foot-link" :disabled="!hasExportableContent" @click="scrollTopNow">回顶部</button>
          <button type="button" class="fss-foot-link" :disabled="!hasExportableContent" @click="scrollBottom(true)">到底部</button>
          <label class="fss-chk-inline">
            <input v-model="autoScroll" type="checkbox" />
            <span>自动滚至底部</span>
          </label>
        </div>
      </div>
    </section>
  </div>
</template>

<style scoped>
.fss-logs-page {
  display: flex;
  flex-direction: column;
  gap: 10px;
  padding: 0;
  border: none;
  background: transparent;
}

.fss-log-card {
  display: flex;
  flex-direction: column;
  overflow: hidden;
}

.fss-logs-band {
  gap: 8px;
  flex-wrap: nowrap;
  justify-content: space-between;
}

.fss-logs-band-left {
  display: flex;
  align-items: center;
  min-width: 0;
}

.fss-seg-switch {
  display: inline-flex;
  padding: 2px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
  gap: 2px;
  flex-wrap: nowrap;
}

.fss-seg-btn {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  height: 25px;
  padding: 0 8px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid transparent;
  background: transparent;
  color: var(--fss-text-2);
  font-family: inherit;
  font-size: 12px;
  font-weight: 500;
  cursor: pointer;
  white-space: nowrap;
}

.fss-seg-btn:hover:not(.is-active) {
  color: var(--fss-text);
}

.fss-seg-btn.is-active {
  background: var(--fss-primary-bg);
  border-color: var(--fss-primary-border);
  color: var(--fss-primary-fg);
  font-weight: 600;
}

.fss-live-dot {
  width: 7px;
  height: 7px;
  border-radius: 50%;
  flex: none;
  background: var(--fss-direct);
  box-shadow: 0 0 6px var(--fss-direct);
  animation: fss-log-pulse 1.5s ease-in-out infinite;
}

@keyframes fss-log-pulse {
  0%, 100% { opacity: 1; }
  50% { opacity: 0.4; }
}

.fss-live-strip {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 8px;
  padding: 8px 14px;
  border-bottom: 1px solid var(--fss-kv-hline);
  background: color-mix(in srgb, var(--fss-surface-2) 68%, transparent);
  font-size: 11.8px;
  color: var(--fss-text-2);
}

.fss-live-strip.is-live {
  background: color-mix(in srgb, var(--fss-direct-soft) 55%, var(--fss-surface-2));
}

.fss-live-desc {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 7px;
  min-width: 0;
  line-height: 1.45;
}

.fss-live-desc code {
  font-family: var(--fss-mono);
  font-size: 11px;
  color: var(--fss-brand-text);
}

.fss-live-ctrls {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px;
  margin-left: auto;
}

.fss-live-sel {
  height: 26px;
  padding: 0 24px 0 8px;
  font-size: 11.5px;
  width: auto;
  min-width: 0;
}

.fss-seg-mini {
  display: inline-flex;
  padding: 1px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  gap: 1px;
}

.fss-seg-mbtn {
  height: 21px;
  padding: 0 8px;
  border: 1px solid transparent;
  border-radius: 3px;
  background: transparent;
  color: var(--fss-text-2);
  font-family: inherit;
  font-size: 11px;
  cursor: pointer;
}

.fss-seg-mbtn.is-active {
  background: var(--fss-primary-bg);
  border-color: var(--fss-primary-border);
  color: var(--fss-primary-fg);
  font-weight: 600;
}

.fss-log-ops {
  display: flex;
  flex-wrap: nowrap;
  align-items: center;
  gap: 5px;
  flex: none;
}

.fss-log-ops .fss-btn {
  padding: 0 8px;
  white-space: nowrap;
}

.fss-log-body-wrap {
  padding: 10px 14px;
}

.fss-log-viewport {
  height: 540px;
  overflow: auto;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-input-bg);
  border: 1px solid var(--fss-border-strong);
  padding: 8px 0;
}

.fss-log-lines {
  display: table;
  width: 100%;
  font-size: 11.5px;
  line-height: 1.56;
}

.fss-log-line {
  display: table-row;
}

.fss-log-line:hover {
  background: rgba(255, 255, 255, 0.04);
}

.fss-log-line.is-error {
  background: color-mix(in srgb, var(--fss-block-soft) 45%, transparent);
}

.fss-log-line.is-warn {
  background: color-mix(in srgb, var(--fss-warn-soft) 35%, transparent);
}

.fss-log-num {
  display: table-cell;
  width: 42px;
  padding: 0 10px 0 8px;
  text-align: right;
  color: var(--fss-text-3);
  opacity: 0.6;
  user-select: none;
  vertical-align: top;
}

.fss-log-txt {
  display: table-cell;
  padding: 0 12px 0 2px;
  color: var(--fss-text-2);
  white-space: pre;
}

.fss-log-viewport.is-wrap .fss-log-txt {
  white-space: pre-wrap;
  word-break: break-word;
}

.fss-log-line.is-section .fss-log-txt { color: var(--fss-brand-text); }
.fss-log-line.is-error .fss-log-txt { color: var(--fss-block-text); }
.fss-log-line.is-warn .fss-log-txt { color: var(--fss-warn-text); }
.fss-log-line.is-success .fss-log-txt { color: var(--fss-direct-text); }

.fss-log-empty {
  padding: 48px 18px;
  text-align: center;
  font-size: 12.5px;
  color: var(--fss-text-3);
  line-height: 1.6;
}

.fss-log-empty.is-err {
  color: var(--fss-block-text);
}

.fss-log-foot {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 8px;
  padding: 8px 14px 10px;
  border-top: 1px solid var(--fss-kv-hline);
  font-size: 11.5px;
  color: var(--fss-text-3);
}

.fss-log-foot-left,
.fss-log-foot-right {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 10px;
}

.fss-log-live-tag {
  color: var(--fss-direct-text);
  font-size: 11px;
}

.fss-foot-link {
  border: 0;
  background: transparent;
  padding: 0;
  color: var(--fss-text-2);
  font-family: inherit;
  font-size: 11.5px;
  cursor: pointer;
}

.fss-foot-link:hover:not(:disabled) {
  color: var(--fss-brand-text);
  text-decoration: underline;
}

.fss-foot-link:disabled {
  opacity: 0.4;
  cursor: not-allowed;
}

.fss-chk-inline {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  cursor: pointer;
  user-select: none;
}

.fss-chk-inline input[type='checkbox'] {
  margin: 0;
  accent-color: var(--fss-brand);
}

.fss-vnode-log-list {
  display: flex;
  flex-direction: column;
  gap: 5px;
  padding: 2px;
}
.fss-vnode-log-row {
  display: grid;
  grid-template-columns: 128px 66px minmax(0, 1fr);
  align-items: start;
  gap: 8px;
  padding: 6px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  font-size: 11.5px;
  line-height: 1.42;
}
.fss-vnode-log-row.is-warn { border-left: 2px solid var(--fss-warn-text, #f59e0b); }
.fss-vnode-log-row.is-danger { border-left: 2px solid var(--fss-block-text, #ef4444); }
.fss-vnode-log-row.is-brand { border-left: 2px solid var(--fss-brand-text, #38bdf8); }
.fss-vnode-log-row.is-ok { border-left: 2px solid var(--fss-direct-text, #22c55e); }
.fss-vnode-log-row.is-purple { border-left: 2px solid var(--fss-purple, #a78bfa); }
.fss-vnode-log-time {
  font-size: 11px;
  color: var(--fss-text-3);
  white-space: nowrap;
  padding-top: 1px;
}
.fss-vnode-log-badge {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  padding: 1px 6px;
  border-radius: 4px;
  font-size: 10.5px;
  font-weight: 600;
  white-space: nowrap;
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text-2);
}
.fss-vnode-log-badge.is-warn {
  background: var(--fss-warn-soft);
  border-color: var(--fss-warn-border);
  color: var(--fss-warn-text);
}
.fss-vnode-log-badge.is-danger {
  background: var(--fss-block-soft);
  border-color: var(--fss-block-border);
  color: var(--fss-block-text);
}
.fss-vnode-log-badge.is-brand {
  background: var(--fss-brand-soft);
  border-color: var(--fss-brand-border);
  color: var(--fss-brand-text);
}
.fss-vnode-log-badge.is-ok {
  background: var(--fss-direct-soft);
  border-color: var(--fss-direct-border);
  color: var(--fss-direct-text);
}
.fss-vnode-log-badge.is-purple {
  background: var(--fss-purple-soft);
  border-color: var(--fss-purple-border);
  color: var(--fss-purple);
}
.fss-vnode-log-main {
  min-width: 0;
  display: flex;
  flex-direction: column;
  gap: 2px;
}
.fss-vnode-log-top {
  display: flex;
  align-items: center;
  gap: 6px;
  flex-wrap: wrap;
}
.fss-vnode-log-grp {
  font-size: 10.5px;
  padding: 0 5px;
  border-radius: 3px;
  background: var(--fss-purple-soft);
  color: var(--fss-purple);
  font-weight: 600;
}
.fss-vnode-log-trans {
  font-weight: 600;
  color: var(--fss-text);
  word-break: break-word;
}
.fss-vnode-log-reason {
  color: var(--fss-text-2);
  word-break: break-word;
}
</style>
