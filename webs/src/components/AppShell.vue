<script setup>
import { computed, reactive, ref, watch, nextTick, provide, onMounted, onBeforeUnmount } from 'vue';
import FssIcon from './FssIcon.vue';
import HeroBackdrop from './HeroBackdrop.vue';
import AccountSettingsApp from './AccountSettingsApp.vue';
import NodesApp from './NodesApp.vue';
import AdvancedShuntApp from './AdvancedShuntApp.vue';
import DnsSettingsApp from './DnsSettingsApp.vue';
import WblistApp from './WblistApp.vue';
import UpdateManagerApp from './UpdateManagerApp.vue';
import AddonsApp from './AddonsApp.vue';
import LogsApp from './LogsApp.vue';
import GlobalOverlays from './GlobalOverlays.vue';
import {
  EMPTY_NODE_ALLOWED_TABS,
  shellState,
  switchTab,
  toggleMasterEnable,
  restartPlugin,
  update_ss,
  get_proc_status,
} from '../runtime/host.js';
import { formatPluginUptime, parseProbeDisplay } from '../runtime/utils.js';
import { fssUi } from '../runtime/ui-state.js';
import { evaluateGroupMembers } from '../shunt/schema.js';
import { useShuntStore } from '../shared/useShuntStore.js';

const props = defineProps({
  bridge: { type: Object, default: null },
  productionGuard: { type: Boolean, default: false },
});

const store = useShuntStore(props.bridge, props.productionGuard);
const {
  skin: storeSkin,
  openHintModal,
  nodeDisplayIndexMap,
  displayNodes,
  nodeGroups,
  savedProfiles,
  runningProfiles,
  mainTarget,
  runtimeState,
  observatory,
  bootVNodeCache,
  accountHostSnapshot,
  nodesHostSnapshot,
  capabilities,
  limits,
  loadState,
} = store;

const effectiveSkin = computed(() => storeSkin.value || shellState.skin || 'ASUSWRT');

provide('fssSkin', effectiveSkin);
provide('fssOpenHint', openHintModal);
provide('fssDisplayIndexMap', nodeDisplayIndexMap);

const TABS = [
  { id: 0, label: '帐号设置' },
  { id: 1, label: '节点管理' },
  { id: 6, label: '高级分流' },
  { id: 3, label: 'DNS设定' },
  { id: 4, label: '黑白名单' },
  { id: 7, label: '更新管理' },
  { id: 9, label: '附加功能' },
  { id: 10, label: '查看日志' },
];

const MODE_NAMES = {
  '1': 'GFWList 模式',
  '2': '大陆白名单模式',
  '3': '游戏模式',
  '5': '全局模式',
  '6': '回国模式',
  '7': 'Xray 分流模式',
};

const visited = reactive({ 0: false, 1: false, 3: false, 4: false, 6: false, 7: false, 9: false, 10: false });
const activeTab = computed(() => shellState.activeTab);
const isEmptyNodeMode = computed(() => Boolean(shellState.ready && Number(shellState.nodeCount || 0) === 0));

function isTabDisabled(id) {
  return isEmptyNodeMode.value && !EMPTY_NODE_ALLOWED_TABS.has(Number(id));
}

watch(
  [isEmptyNodeMode, activeTab],
  ([empty, tab]) => {
    if (empty && !EMPTY_NODE_ALLOWED_TABS.has(Number(tab))) {
      shellState.activeTab = 0;
    }
  },
  { immediate: true }
);

// Keep initial tab visited and mark subsequent tabs on demand (instant cached switching)
watch(
  activeTab,
  async (idx) => {
    visited[idx] = true;
    await nextTick();
    if (typeof window !== 'undefined') {
      window.dispatchEvent(new Event('resize'));
    }
  },
  { immediate: true }
);

const isLite = computed(() => String(shellState.pkg.type || 'full').toLowerCase() === 'lite');
const modeLabel = computed(() => MODE_NAMES[String(shellState.mode || '7')] || `模式 ${shellState.mode}`);

// Live 1s uptime clock synced from router monotonic /proc/uptime or ss_basic_start_ts
const uptimeNowMs = ref(Date.now());
let uptimeTimer = null;

const isSuspended = computed(() => Boolean(shellState.enabled && shellState.runtime?.state === 'suspended'));
const isRunning = computed(() => Boolean(shellState.enabled && !isSuspended.value));

const suspendShortLabel = computed(() => {
  const code = String(shellState.runtime?.suspendCode || '');
  if (code === 'wan_down') return '等待外网恢复';
  if (code === 'nat_pending') return '等待 NAT 就绪';
  if (code === 'start_failed') return '启动未通过 · 等待重试';
  return '后台未运行 · 等待恢复';
});

const suspendDurationText = computed(() => {
  if (!isSuspended.value) return '';
  const since = Number(shellState.runtime?.suspendSince || 0);
  if (!Number.isFinite(since) || since < 1577836800) return '';
  const delta = Math.max(0, Math.floor(uptimeNowMs.value / 1000) - since);
  return formatPluginUptime(delta);
});

const suspendBannerText = computed(() => {
  if (!isSuspended.value) return '';
  const raw = String(shellState.runtime?.suspendReason || '').trim();
  return raw || '服务当前已挂起（保留开启开关），外网或防火墙恢复后将自动重新拉起。';
});

const liveUptimeText = computed(() => {
  if (!isRunning.value) return '';
  const base = Number(shellState.uptime?.baseSeconds);
  if (!Number.isFinite(base) || base < 0) return '';
  const syncedAt = Number(shellState.uptime?.syncedAtMs) || uptimeNowMs.value;
  const delta = Math.max(0, Math.floor((uptimeNowMs.value - syncedAt) / 1000));
  return formatPluginUptime(base + delta);
});

const heroTheme = computed(() => shellState.uptime?.heroTheme || 'globe');

const probeMetrics = computed(() => {
  const on = isRunning.value;
  const list = [parseProbeDisplay(shellState.status.foreignText, 'foreign', on)];
  if (shellState.status.ipv6Mode) {
    list.push(parseProbeDisplay(shellState.status.foreignIpv6Text, 'ipv6', on));
  }
  list.push(parseProbeDisplay(shellState.status.chinaText, 'china', on));
  return list;
});

const latestProbeTime = computed(() => {
  if (!isRunning.value) return '';
  for (let i = 0; i < probeMetrics.value.length; i++) {
    if (probeMetrics.value[i].time) return probeMetrics.value[i].time;
  }
  return '';
});

const isForeignAlert = computed(() => {
  if (!isRunning.value) return false;
  return probeMetrics.value.some((p) => p.label !== '国内' && p.tone === 'err');
});

const heroMainNodePill = computed(() => {
  if (isEmptyNodeMode.value) return null;
  const mainTargetHint = String(accountHostSnapshot.value?.mainTargetHint || '');
  const bootCache = bootVNodeCache.value;
  const useBootCache = Boolean(
    loadState.value === 'loading' &&
    mainTargetHint &&
    mainTargetHint !== 'main' &&
    bootCache &&
    bootCache.mainGroupId === mainTargetHint &&
    Array.isArray(bootCache.nodeGroups)
  );
  const committedTarget = useBootCache
    ? (bootCache.mainTarget || null)
    : (runtimeState.value === 'disabled'
        ? (savedProfiles.value?.main_target || null)
        : (runningProfiles.value ? (runningProfiles.value.main_target || null) : (mainTarget.value || null)));

  if (committedTarget?.kind === 'group') {
    const groups = useBootCache ? (bootCache.nodeGroups || []) : (nodeGroups.value || []);
    const group = groups.find((g) => g.id === committedTarget.group_id);
    if (group) {
      const obs = (observatory.value?.outbounds?.length || Object.keys(observatory.value?.balancers || {}).length)
        ? observatory.value
        : (useBootCache && bootCache.observatory ? bootCache.observatory : observatory.value);
      const obsByTag = obs?.byTag instanceof Map
        ? obs.byTag
        : new Map((Array.isArray(obs?.outbounds) ? obs.outbounds : []).filter((it) => it?.tag).map((it) => [it.tag, it]));
      const balMap = (obs?.balancers && typeof obs.balancers === 'object') ? obs.balancers : {};
      let nodeList = displayNodes.value || [];
      if (!nodeList.length && nodesHostSnapshot.value?.sections?.length) {
        nodeList = [];
        for (const sec of nodesHostSnapshot.value.sections) {
          for (const n of sec.nodes || []) {
            nodeList.push({
              id: String(n.id || ''),
              identity: String(n.identity || ''),
              name: String(n.name || ''),
              type: Number(n.type || 0),
              typeName: String(n.typeLabel || ''),
              group: String(n.group || ''),
              ss_obfs: String(n.ss_obfs || ''),
              shuntSupported: n.shuntSupported !== false,
              cfgErr: n.cfgErr || null,
            });
          }
        }
      }
      const evalRes = evaluateGroupMembers(group, nodeList, {
        capabilities: capabilities.value,
        limits: limits.value,
      });
      const balInfo = balMap[`bal_${group.id}`] || null;
      const overrideTag = balInfo?.override_target || '';
      const principleTags = Array.isArray(balInfo?.principle_targets) ? balInfo.principle_targets : [];
      const firstLivePrinciple = group.strategy === 'round_robin'
        ? (principleTags.find((t) => { const o = obsByTag.get(t); return !o || o.alive !== false; }) || principleTags[0] || '')
        : (principleTags[0] || '');
      const activeTag = group.strategy === 'manual'
        ? (overrideTag || evalRes.selectedMember?.tag || '')
        : (overrideTag || firstLivePrinciple);
      const activeMember = activeTag ? (evalRes.validMembers.find((m) => m.tag === activeTag) || null) : null;
      const activeExit = (isRunning.value && activeMember?.label) ? String(activeMember.label) : '';
      const gName = String(group.name || '虚拟节点');
      return {
        isVirtual: true,
        isEmpty: false,
        text: activeExit ? `${gName} → ${activeExit}` : gName,
        title: `当前主节点（虚拟节点）：${gName}${activeExit ? ` → 实际出口：${activeExit}` : ''}（点击查看或切换）`,
      };
    }
  }

  const runName = String(shellState.runningNodeName || '').trim();
  if (runName) {
    const typeLbl = String(shellState.runningNodeTypeLabel || '').trim();
    return {
      isVirtual: false,
      isEmpty: false,
      text: runName,
      title: `当前主节点：${runName}${typeLbl ? ` [${typeLbl}]` : ''}（点击查看或切换）`,
    };
  }
  const fallbackId = String(shellState.runningNodeId || shellState.selectedNodeId || '');
  const found = fallbackId ? (displayNodes.value || []).find((n) => String(n.id) === fallbackId) : null;
  if (found?.name) {
    return {
      isVirtual: false,
      isEmpty: false,
      text: String(found.name),
      title: `当前主节点：${found.name}（点击查看或切换）`,
    };
  }
  return shellState.ready
    ? {
        isVirtual: false,
        isEmpty: true,
        text: '主节点待选',
        title: '尚未选择主节点，点击前往配置',
      }
    : null;
});

function onClickMainNodePill() {
  if (isEmptyNodeMode.value) return;
  switchTab(activeTab.value === 0 ? 1 : 0);
}

// Scheme B: Protocol links + smooth vertical promo ticker (scroll whenever matched > scroll_line)
const PROMO_ROW_HEIGHT = 23;
const introProtocols = computed(() => {
  const list = [
    { name: 'SS', url: 'https://github.com/shadowsocks/shadowsocks-libev' },
    { name: 'SSR', url: 'https://github.com/shadowsocksrr/shadowsocksr-libev' },
    { name: 'V2ray', url: 'https://github.com/v2fly/v2ray-core' },
    { name: 'Xray', url: 'https://github.com/XTLS/xray-core' },
    { name: 'Trojan', url: 'https://github.com/trojan-gfw/trojan' },
  ];
  if (!isLite.value) {
    list.push(
      { name: 'Naïve', url: 'https://github.com/klzgrad/naiveproxy' },
      { name: 'TUIC', url: 'https://github.com/EAimTY/tuic' }
    );
  }
  list.push(
    { name: 'Hysteria2', url: 'https://v2.hysteria.network/' },
    { name: 'AnyTLS', url: 'https://github.com/anytls/anytls-go' },
    { name: 'Mieru', url: 'https://github.com/enfein/mieru' },
    { name: 'SOCKS5', url: '' },
    { name: '链式代理', url: '' }
  );
  return list;
});

const scrollQueue = ref([]);
const scrollStepIdx = ref(0);
const scrollAnimating = ref(false);
const scrollPaused = ref(false);
let scrollTimer = null;
let scrollAnimTimer = null;

const visibleScrollLines = computed(() => {
  const items = shellState.notices.scrollItems || [];
  if (!items.length) return 0;
  const cfg = Math.max(1, Number(shellState.notices.scrollLines) || 1);
  return Math.min(items.length, cfg);
});

const shouldScrollAds = computed(() => {
  const items = shellState.notices.scrollItems || [];
  return items.length > visibleScrollLines.value && visibleScrollLines.value > 0;
});

const hasNoticeAds = computed(() =>
  shellState.notices.enabled &&
  ((shellState.notices.fixedItems && shellState.notices.fixedItems.length > 0) ||
    (shellState.notices.scrollItems && shellState.notices.scrollItems.length > 0))
);

function stopPromoTicker() {
  if (scrollTimer) { clearInterval(scrollTimer); scrollTimer = null; }
  if (scrollAnimTimer) { clearTimeout(scrollAnimTimer); scrollAnimTimer = null; }
  scrollAnimating.value = false;
}

function startPromoTicker() {
  stopPromoTicker();
  const items = shellState.notices.scrollItems || [];
  scrollQueue.value = items.slice();
  scrollStepIdx.value = 0;
  if (!shouldScrollAds.value) return;
  const interval = Math.max(1500, Number(shellState.notices.scrollMs) || 5000);
  scrollTimer = setInterval(() => {
    if (scrollPaused.value || scrollQueue.value.length <= visibleScrollLines.value) return;
    scrollAnimating.value = true;
    scrollAnimTimer = setTimeout(() => {
      scrollAnimTimer = null;
      if (scrollQueue.value.length > 1) {
        scrollQueue.value = [...scrollQueue.value.slice(1), scrollQueue.value[0]];
        scrollStepIdx.value = (scrollStepIdx.value + 1) % scrollQueue.value.length;
      }
      scrollAnimating.value = false;
    }, 500);
  }, interval);
}

watch(
  () => [
    (shellState.notices.scrollItems || []).map((x) => x.id).join(','),
    shellState.notices.scrollLines,
    shellState.notices.scrollMs,
  ],
  () => {
    startPromoTicker();
  },
  { immediate: true }
);

function onSelectTab(id) {
  if (isTabDisabled(id)) return;
  switchTab(id);
}

function onToggleMaster() {
  toggleMasterEnable(!shellState.enabled);
}

function onRestartPlugin() {
  restartPlugin();
}

function returnToSoftCenter() {
  if (typeof location !== 'undefined') location.href = '/Module_Softcenter.asp';
}

function openShuntCheck() {
  if (typeof window !== 'undefined') window.open('https://ip.skk.moe/', '_blank', 'noopener,noreferrer');
}

function openChangelog() {
  if (typeof window !== 'undefined') window.open('https://github.com/hq450/fancyss/blob/3.0/Changelog.txt', '_blank', 'noopener,noreferrer');
}

let detachStore = null;
onMounted(() => {
  detachStore = store.attach();
  startPromoTicker();
  uptimeTimer = setInterval(() => {
    if (shellState.enabled && shellState.uptime.baseSeconds >= 0) {
      uptimeNowMs.value = Date.now();
    }
  }, 1000);
});
onBeforeUnmount(() => {
  stopPromoTicker();
  if (uptimeTimer) { clearInterval(uptimeTimer); uptimeTimer = null; }
  if (detachStore) detachStore();
});
</script>

<template>
  <div class="fss-adv-shunt fss-shell-root" :data-fss-skin="effectiveSkin">
    <!-- 1. Compact Header Bar -->
    <header class="fss-shell-header">
      <div class="fss-shell-brand">
        <h1 class="fss-shell-title">
          {{ shellState.pkg.model }} 科学上网插件
        </h1>
        <span class="fss-shell-pkg-pill">{{ shellState.pkg.fullName }}</span>
        <button
          type="button"
          class="fss-shell-ver-pill"
          :class="{ 'is-upgrade': shellState.pkg.hasUpdate }"
          :title="shellState.pkg.hasUpdate ? `点击查看更新至 ${shellState.pkg.versionRemote}${shellState.pkg.versionRemotePrerelease ? '（Pre-release 测试版）' : ''}` : '点击查看更新日志'"
          @click="shellState.pkg.hasUpdate ? fssUi.openPluginUpdate() : openChangelog()"
        >
          <span>v{{ shellState.pkg.versionLocal || '3.7.4' }}</span>
          <span v-if="shellState.pkg.hasUpdate" class="fss-shell-upg-tag">
            → {{ shellState.pkg.versionRemote }}<template v-if="shellState.pkg.versionRemotePrerelease"> 测试</template>
          </span>
        </button>
      </div>
      <div class="fss-shell-head-acts">
        <button type="button" class="fss-btn fss-btn--xs fss-btn--ghost" @click="openChangelog">
          更新日志
        </button>
        <button type="button" class="fss-btn fss-btn--xs fss-btn--ghost" @click="fssUi.openHelp()">
          <FssIcon name="info" :size="13" />
          帮助
        </button>
        <button type="button" class="fss-btn fss-btn--sm" @click="returnToSoftCenter">
          <FssIcon name="arrow-left" :size="13" />
          返回软件中心
        </button>
      </div>
    </header>

    <!-- 2. Scheme B: Dual-Layer Compact Protocol Intro & Smooth-Scrolling Notice/Promo Bar -->
    <section class="fss-shell-promo">
      <div class="fss-promo-top">
        <div class="fss-promo-protos" :title="'支持协议：' + introProtocols.map((p) => p.name).join(' / ')">
          <span class="fss-promo-lbl">📌 支持协议：</span>
          <template v-for="(p, idx) in introProtocols" :key="p.name">
            <span v-if="idx > 0" class="fss-promo-sep">/</span>
            <a v-if="p.url" :href="p.url" target="_blank" rel="noopener noreferrer" class="fss-promo-plink">{{ p.name }}</a>
            <span v-else class="fss-promo-ptext">{{ p.name }}</span>
          </template>
        </div>
        <div class="fss-promo-right">
          <span v-if="shouldScrollAds && shellState.notices.enabled" class="fss-promo-ind">
            {{ scrollPaused ? '暂停' : `${scrollStepIdx + 1}/${scrollQueue.length}` }}
          </span>
          <a href="https://t.me/+QLumBX28909wnh0n" target="_blank" rel="noopener noreferrer" class="fss-promo-tg">
            Telegram 交流群 ↗
          </a>
        </div>
      </div>

      <div v-if="hasNoticeAds" class="fss-promo-ads">
        <div
          v-for="item in shellState.notices.fixedItems"
          :key="item.id"
          class="fss-promo-row fss-promo-html"
          v-html="item.html"
        ></div>
        <div
          v-if="scrollQueue.length"
          class="fss-promo-viewport"
          :style="{ height: `${visibleScrollLines * PROMO_ROW_HEIGHT}px` }"
          @mouseenter="scrollPaused = true"
          @mouseleave="scrollPaused = false"
        >
          <div
            class="fss-promo-track"
            :class="{ 'is-animating': scrollAnimating }"
            :style="{ transform: scrollAnimating ? `translateY(-${PROMO_ROW_HEIGHT}px)` : 'translateY(0)' }"
          >
            <div
              v-for="item in scrollQueue"
              :key="item.id"
              class="fss-promo-row fss-promo-html"
              v-html="item.html"
            ></div>
          </div>
        </div>
      </div>
    </section>

    <!-- 3. D3-D Command Center Hero: Live Latency Metrics, Uptime, Tilted 3D Globe Backdrop & Master Switch -->
    <section class="fss-shell-hero" :class="isSuspended ? 'is-suspended' : (shellState.enabled ? 'is-on' : 'is-off')">
      <HeroBackdrop
        :theme="heroTheme"
        :skin="effectiveSkin"
        :enabled="shellState.enabled"
        :alert="isForeignAlert"
        :suspended="isSuspended"
      />

      <div class="fss-hero-main">
        <div class="fss-hero-left">
          <div class="fss-hero-eyebrow">
            <span class="fss-hero-state-pill" :class="{ 'is-on': isRunning, 'is-suspended': isSuspended }">
              <span class="fss-hero-dot" :class="isSuspended ? 'is-suspended' : (shellState.enabled ? 'is-on' : 'is-off')"></span>
              <span>{{ isSuspended ? '已挂起' : (shellState.enabled ? '运行中' : '已关闭') }}</span>
            </span>
            <span v-if="!isEmptyNodeMode" class="fss-hero-mode-chip">{{ modeLabel }}</span>
            <span v-if="!isEmptyNodeMode && shellState.proxyIpv6" class="fss-hero-v6-chip">IPv6</span>
            <span
              class="fss-hero-uptime"
              :class="{ 'is-suspended': isSuspended }"
              :title="isSuspended ? suspendBannerText : (shellState.enabled ? '本次插件持续运行时长' : '服务未运行')"
            >
              <FssIcon name="clock" :size="12" />
              <template v-if="isSuspended">
                <span>{{ suspendShortLabel }}</span>
                <b v-if="suspendDurationText">{{ suspendDurationText }}</b>
              </template>
              <template v-else-if="shellState.enabled && liveUptimeText">
                <span>已运行</span>
                <b>{{ liveUptimeText }}</b>
              </template>
              <template v-else-if="shellState.enabled">
                <span>运行中</span>
              </template>
              <template v-else>
                <span>未运行</span>
              </template>
            </span>
          </div>

          <div class="fss-hero-metrics">
            <div
              v-for="m in probeMetrics"
              :key="m.label"
              class="fss-hero-metric"
              :class="[`is-${m.tone}`, { 'is-disabled': isEmptyNodeMode }]"
              :role="isEmptyNodeMode ? undefined : 'button'"
              :tabindex="isEmptyNodeMode ? undefined : 0"
              :title="isEmptyNodeMode ? '请先添加代理节点' : `${m.raw ? `${m.raw} · ` : ''}点击配置主节点状态检测`"
              @click="!isEmptyNodeMode && fssUi.openStatusMonitor()"
              @keydown.enter.prevent="!isEmptyNodeMode && fssUi.openStatusMonitor()"
              @keydown.space.prevent="!isEmptyNodeMode && fssUi.openStatusMonitor()"
            >
              <span class="fss-metric-k">
                <span class="fss-probe-dot"></span>
                <span>{{ m.label }}</span>
              </span>
              <span class="fss-metric-v">
                {{ m.value }}<small v-if="m.unit">{{ m.unit }}</small>
              </span>
            </div>
          </div>

          <div v-if="isSuspended" class="fss-probe-tip is-suspended">
            <FssIcon name="warn" :size="12" />
            <span>{{ suspendBannerText }}</span>
          </div>
          <div v-else-if="shellState.status.tip" class="fss-probe-tip">
            <FssIcon name="warn" :size="12" />
            <span>{{ shellState.status.tip }}</span>
          </div>
        </div>

        <div class="fss-hero-sw-col">
          <button
            type="button"
            class="fss-master-switch"
            :class="{ 'is-on': isRunning, 'is-suspended': isSuspended }"
            role="switch"
            :aria-checked="shellState.enabled"
            :aria-label="isSuspended ? '科学上网总开关（已挂起，点击关闭并取消待恢复）' : '科学上网总开关'"
            :title="isSuspended ? '当前已挂起（保留开启开关）；点击可彻底关闭并取消自动恢复' : undefined"
            @click="onToggleMaster"
          >
            <span class="fss-master-track"><span class="fss-master-thumb"></span></span>
          </button>
          <span class="fss-hero-sw-cap" :class="{ 'is-on': isRunning, 'is-suspended': isSuspended }">
            {{ isSuspended ? '已挂起' : (shellState.enabled ? '已开启' : '已关闭') }}
          </span>
        </div>
      </div>

      <div class="fss-hero-bottom">
        <div class="fss-hero-acts">
          <button
            type="button"
            class="fss-btn fss-btn--sm"
            title="打开运行状态诊断看板（查看组件进程、资源水位、防火墙规则与排障报告）"
            @click="get_proc_status()"
          >
            <FssIcon name="cpu" :size="13" />
            详细状态
          </button>
          <button
            type="button"
            class="fss-btn fss-btn--sm"
            :disabled="isEmptyNodeMode"
            :title="isEmptyNodeMode ? '请先添加代理节点' : undefined"
            @click="!isEmptyNodeMode && openShuntCheck()"
          >
            <FssIcon name="globe" :size="13" />
            分流检测
          </button>
          <button
            type="button"
            class="fss-btn fss-btn--sm fss-btn--ghost"
            title="检查插件在线更新与版本通道"
            @click="fssUi.openPluginUpdate()"
          >
            <FssIcon name="download" :size="13" />
            检查更新
          </button>
          <button
            v-if="!isEmptyNodeMode && heroMainNodePill"
            type="button"
            class="fss-hero-node-pill"
            :class="{ 'is-virtual': heroMainNodePill.isVirtual, 'is-empty': heroMainNodePill.isEmpty, 'is-on': isRunning, 'is-suspended': isSuspended }"
            :title="heroMainNodePill.title"
            @click="onClickMainNodePill"
          >
            <span v-if="heroMainNodePill.isVirtual" class="fss-hero-node-vtag">虚</span>
            <span v-else class="fss-hero-node-dot"></span>
            <span class="fss-hero-node-name">{{ heroMainNodePill.text }}</span>
          </button>
        </div>

        <div class="fss-hero-acts fss-hero-acts--right">
          <span v-if="latestProbeTime" class="fss-hero-probe-ts" title="最近连通性探测时间">{{ latestProbeTime }}</span>
          <button
            v-if="shellState.enabled"
            type="button"
            class="fss-btn fss-btn--sm fss-hero-restart-btn"
            :class="{ 'is-suspended': isSuspended }"
            @click="onRestartPlugin"
          >
            <FssIcon name="refresh" :size="13" />
            {{ isSuspended ? '立即重试' : '重启插件' }}
          </button>
        </div>
      </div>
    </section>

    <!-- 4. Unified 9-Tab Navigation Bar -->
    <nav class="fss-shell-tabs" role="tablist" aria-label="科学上网功能标签页">
      <button
        v-for="t in TABS"
        :key="t.id"
        type="button"
        role="tab"
        class="fss-shell-tab"
        :class="{ 'is-active': activeTab === t.id, 'is-disabled': isTabDisabled(t.id) }"
        :disabled="isTabDisabled(t.id)"
        :aria-selected="activeTab === t.id"
        :aria-disabled="isTabDisabled(t.id)"
        :title="isTabDisabled(t.id) ? '请先配置机场订阅或手动添加节点后再使用此功能' : undefined"
        @click="onSelectTab(t.id)"
      >
        {{ t.label }}
      </button>
    </nav>

    <!-- 5. Unified Tab Content Viewport (All 9 Vue 3 Apps in One Instance) -->
    <main class="fss-shell-viewport">
      <div v-if="shellState.loadError" class="fss-shell-err-banner">
        <FssIcon name="warn" :size="15" />
        <span>{{ shellState.loadError }}</span>
      </div>

      <div v-show="activeTab === 0" id="fss_account_v2" class="fss-shell-pane">
        <AccountSettingsApp v-if="visited[0]" :bridge="bridge" :production-guard="productionGuard" />
      </div>
      <div v-show="activeTab === 1" id="fss_nodes_v2" class="fss-shell-pane">
        <NodesApp v-if="visited[1]" :bridge="bridge" :production-guard="productionGuard" />
      </div>
      <div v-show="activeTab === 6" id="fss_shunt_v2" class="fss-shell-pane">
        <AdvancedShuntApp v-if="visited[6]" :bridge="bridge" :production-guard="productionGuard" />
      </div>
      <div v-show="activeTab === 3" id="fss_dns_v2" class="fss-shell-pane">
        <DnsSettingsApp v-if="visited[3]" :bridge="bridge" :production-guard="productionGuard" />
      </div>
      <div v-show="activeTab === 4" id="fss_wblist_v2" class="fss-shell-pane">
        <WblistApp v-if="visited[4]" :bridge="bridge" :production-guard="productionGuard" />
      </div>
      <div v-show="activeTab === 7" id="fss_update_v2" class="fss-shell-pane">
        <UpdateManagerApp v-if="visited[7]" :bridge="bridge" :production-guard="productionGuard" />
      </div>
      <div v-show="activeTab === 9" id="fss_addons_v2" class="fss-shell-pane">
        <AddonsApp v-if="visited[9]" :bridge="bridge" :production-guard="productionGuard" />
      </div>
      <div v-show="activeTab === 10" id="fss_logs_v2" class="fss-shell-pane">
        <LogsApp v-if="visited[10]" :bridge="bridge" :production-guard="productionGuard" />
      </div>
    </main>

    <!-- 6. All Global Overlays & Modals -->
    <GlobalOverlays :skin="effectiveSkin" :bridge="bridge" :production-guard="productionGuard" />
  </div>
</template>

<style scoped>
.fss-shell-root {
  display: flex;
  flex-direction: column;
  gap: 10px;
  padding: 10px 10px 14px;
}

/* 1. Header Bar */
.fss-shell-header {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  flex-wrap: wrap;
  padding: 2px 2px 6px;
  border-bottom: 1px solid var(--fss-border);
}

.fss-shell-brand {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
  min-width: 0;
}

.fss-shell-title {
  margin: 0;
  font-size: 16px;
  font-weight: 700;
  color: var(--fss-text);
  letter-spacing: 0.2px;
}

.fss-shell-pkg-pill {
  font-family: var(--fss-mono);
  font-size: 11px;
  padding: 2px 7px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text-2);
}

.fss-shell-ver-pill {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  font-family: var(--fss-mono);
  font-size: 11px;
  padding: 2px 8px;
  border-radius: var(--fss-radius-pill);
  border: 1px solid var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  cursor: pointer;
}

.fss-shell-ver-pill.is-upgrade {
  border-color: var(--fss-warn-border);
  background: var(--fss-warn-soft);
  color: var(--fss-warn-text);
  font-weight: 600;
}

.fss-shell-head-acts {
  display: flex;
  align-items: center;
  gap: 6px;
  margin-left: auto;
}

/* 2. Scheme B: Dual-Layer Compact Protocol Intro & Smooth-Scrolling Promo Bar */
.fss-shell-promo {
  padding: 5px 9px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  font-size: 11px;
  color: var(--fss-text-2);
}

.fss-promo-top {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  height: 23px;
  line-height: 23px;
  white-space: nowrap;
}

.fss-promo-protos {
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  font-size: 10.8px;
}

.fss-promo-lbl {
  color: var(--fss-text-3);
  margin-right: 2px;
}

.fss-promo-plink {
  color: var(--fss-text);
  text-decoration: none;
}

.fss-promo-plink:hover {
  color: var(--fss-promo-link);
  text-decoration: underline;
}

.fss-promo-ptext {
  color: var(--fss-text);
}

.fss-promo-sep {
  color: var(--fss-text-3);
  opacity: 0.45;
  margin: 0 2px;
}

.fss-promo-right {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  flex: none;
}

.fss-promo-ind {
  font-size: 10px;
  font-family: var(--fss-mono);
  color: var(--fss-text-3);
  padding: 0 5px;
  line-height: 16px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}

.fss-promo-tg {
  color: var(--fss-brand-text);
  text-decoration: none;
  font-weight: 600;
  font-size: 10.8px;
  flex: none;
}

.fss-promo-tg:hover {
  text-decoration: underline;
}

.fss-promo-ads {
  margin-top: 4px;
  padding-top: 4px;
  border-top: 1px solid var(--fss-border);
}

.fss-promo-viewport {
  overflow: hidden;
  position: relative;
}

.fss-promo-track {
  display: flex;
  flex-direction: column;
  will-change: transform;
}

.fss-promo-track.is-animating {
  transition: transform 0.48s cubic-bezier(0.22, 0.85, 0.36, 1);
}

@media (prefers-reduced-motion: reduce) {
  .fss-promo-track.is-animating {
    transition: none;
  }
}

.fss-promo-row {
  flex: none;
  height: 23px;
  line-height: 23px;
  font-size: 11px;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.fss-promo-html :deep(i) {
  color: var(--fss-promo-gold);
  font-style: normal;
  font-weight: 600;
}

.fss-promo-html :deep(em) {
  color: var(--fss-promo-link);
  font-style: normal;
}

.fss-promo-html :deep(a) {
  color: var(--fss-promo-link);
  text-decoration: none;
}

.fss-promo-html :deep(a:hover) {
  text-decoration: underline;
}

/* 3. D3-D Command Center Hero Card */
.fss-shell-hero {
  padding: 13px 16px 11px;
  display: flex;
  flex-direction: column;
  gap: 11px;
  transition: border-color 0.22s ease, box-shadow 0.22s ease;
}

.fss-shell-hero.is-suspended {
  border-color: color-mix(in srgb, var(--fss-block) 62%, transparent);
  box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--fss-block) 22%, transparent),
    0 0 18px color-mix(in srgb, var(--fss-block) 16%, transparent);
}

.fss-hero-main {
  position: relative;
  z-index: 2;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 14px;
}

.fss-hero-left {
  display: flex;
  flex-direction: column;
  gap: 10px;
  min-width: 0;
  flex: 1;
}

.fss-hero-eyebrow {
  display: flex;
  align-items: center;
  gap: 7px;
  flex-wrap: wrap;
  min-height: 23px;
}

.fss-hero-state-pill {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  height: 23px;
  padding: 0 8px;
  border-radius: 999px;
  font-size: 11.5px;
  font-weight: 600;
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text-2);
  white-space: nowrap;
}

.fss-hero-state-pill.is-on {
  border-color: var(--fss-direct-border);
  background: var(--fss-direct-soft);
  color: var(--fss-direct-text);
}

.fss-hero-state-pill.is-suspended {
  border-color: var(--fss-block-border);
  background: var(--fss-block-soft);
  color: var(--fss-block-text);
}

.fss-hero-dot {
  width: 6.5px;
  height: 6.5px;
  border-radius: 50%;
  flex-shrink: 0;
}

.fss-hero-dot.is-on {
  background: var(--fss-direct);
  box-shadow: 0 0 6px var(--fss-direct);
}

.fss-hero-dot.is-suspended {
  background: var(--fss-block);
  box-shadow: 0 0 7px var(--fss-block);
  animation: fss-suspend-pulse 1.8s ease-in-out infinite;
}

.fss-hero-dot.is-off {
  background: var(--fss-text-3);
}

.fss-hero-mode-chip,
.fss-hero-v6-chip {
  display: inline-flex;
  align-items: center;
  height: 22px;
  font-size: 11px;
  font-weight: 600;
  padding: 0 8px;
  border-radius: var(--fss-radius-pill);
  border: 1px solid var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  white-space: nowrap;
}

.fss-hero-v6-chip {
  padding: 0 6px;
  font-family: var(--fss-mono);
  font-size: 10.5px;
  border-color: var(--fss-direct-border);
  background: var(--fss-direct-soft);
  color: var(--fss-direct-text);
}

.fss-hero-uptime {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  font-size: 11.5px;
  color: var(--fss-text-3);
  font-family: var(--fss-mono);
  padding-left: 3px;
  white-space: nowrap;
}

.fss-hero-uptime b {
  color: var(--fss-text-2);
  font-weight: 600;
}

.fss-hero-uptime.is-suspended {
  color: var(--fss-block-text);
}

.fss-hero-uptime.is-suspended b {
  color: var(--fss-block-text);
}

.fss-hero-metrics {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px 0;
  min-height: 26px;
}

.fss-hero-metric {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  min-height: 26px;
  padding-right: 16px;
  cursor: pointer;
  border-radius: var(--fss-radius-sm);
  transition: opacity 0.14s ease, filter 0.14s ease;
}

.fss-hero-metric:not(.is-disabled):hover .fss-metric-k {
  color: var(--fss-brand-text);
}

.fss-hero-metric:not(.is-disabled):hover .fss-metric-v {
  filter: brightness(1.12);
}

.fss-hero-metric.is-disabled {
  cursor: default;
}

.fss-hero-metric + .fss-hero-metric {
  padding-left: 16px;
  border-left: 1px solid var(--fss-border);
}

.fss-metric-k {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 11.5px;
  color: var(--fss-text-3);
  white-space: nowrap;
}

.fss-probe-dot {
  width: 6.5px;
  height: 6.5px;
  border-radius: 50%;
  flex-shrink: 0;
  background: var(--fss-text-3);
}

.fss-metric-v {
  display: inline-flex;
  align-items: baseline;
  height: 26px;
  line-height: 26px;
  min-width: 66px;
  font-family: var(--fss-mono);
  font-size: 21px;
  font-weight: 700;
  font-variant-numeric: tabular-nums;
  color: var(--fss-text);
  white-space: nowrap;
}

.fss-metric-v small {
  font-size: 11px;
  font-weight: 500;
  line-height: 1;
  margin-left: 2px;
  opacity: 0.75;
}

.fss-hero-metric.is-ok .fss-probe-dot {
  background: var(--fss-direct);
  box-shadow: 0 0 6px var(--fss-direct);
}
.fss-hero-metric.is-ok .fss-metric-v {
  color: var(--fss-direct-text);
}

.fss-hero-metric.is-err .fss-probe-dot {
  background: var(--fss-block);
  box-shadow: 0 0 6px var(--fss-block);
}
.fss-hero-metric.is-err .fss-metric-v {
  color: var(--fss-block-text);
  font-size: 15px;
}

.fss-hero-metric.is-wait .fss-probe-dot {
  background: var(--fss-warn);
}
.fss-hero-metric.is-wait .fss-metric-v,
.fss-hero-metric.is-off .fss-metric-v {
  color: var(--fss-text-3);
  font-size: 15px;
  font-weight: 500;
}

.fss-probe-tip {
  display: flex;
  align-items: center;
  gap: 5px;
  font-size: 11px;
  color: var(--fss-warn-text);
}

.fss-probe-tip.is-suspended {
  color: var(--fss-block-text);
}

/* Right Independent Master Switch Column */
.fss-hero-sw-col {
  position: relative;
  z-index: 2;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 5px;
  padding-left: 16px;
  border-left: 1px solid var(--fss-border);
  flex-shrink: 0;
}

.fss-master-switch {
  display: inline-flex;
  align-items: center;
  cursor: pointer;
  user-select: none;
  border: 0;
  background: transparent;
  padding: 0;
}

.fss-master-track {
  position: relative;
  width: 52px;
  height: 28px;
  border-radius: 999px;
  background: rgba(148, 163, 184, 0.22);
  border: 1px solid var(--fss-border-strong);
  transition: background 0.2s ease, border-color 0.2s ease, box-shadow 0.2s ease;
}

.fss-master-switch.is-on .fss-master-track {
  background: var(--fss-direct-soft);
  border-color: var(--fss-direct);
  box-shadow: 0 0 12px color-mix(in srgb, var(--fss-direct) 40%, transparent);
}

.fss-master-switch.is-suspended .fss-master-track {
  background: var(--fss-block-soft);
  border-color: var(--fss-block);
  box-shadow: 0 0 14px color-mix(in srgb, var(--fss-block) 48%, transparent);
  animation: fss-suspend-glow 2.2s ease-in-out infinite;
}

.fss-master-thumb {
  position: absolute;
  top: 2px;
  left: 2px;
  width: 22px;
  height: 22px;
  border-radius: 50%;
  background: #cbd5e1;
  transition: transform 0.2s cubic-bezier(0.22, 0.85, 0.36, 1), background 0.2s ease;
}

.fss-master-switch.is-on .fss-master-thumb {
  transform: translateX(24px);
  background: var(--fss-direct);
}

.fss-master-switch.is-suspended .fss-master-thumb {
  transform: translateX(24px);
  background: var(--fss-block);
  box-shadow: 0 0 8px color-mix(in srgb, var(--fss-block) 65%, transparent);
}

.fss-hero-sw-cap {
  font-size: 11px;
  color: var(--fss-text-3);
  font-weight: 600;
  white-space: nowrap;
}

.fss-hero-sw-cap.is-on {
  color: var(--fss-direct-text);
}

.fss-hero-sw-cap.is-suspended {
  color: var(--fss-block-text);
}

@keyframes fss-suspend-pulse {
  0%, 100% { opacity: 1; transform: scale(1); }
  50% { opacity: 0.42; transform: scale(0.84); }
}

@keyframes fss-suspend-glow {
  0%, 100% { box-shadow: 0 0 10px color-mix(in srgb, var(--fss-block) 36%, transparent); }
  50% { box-shadow: 0 0 18px color-mix(in srgb, var(--fss-block) 65%, transparent); }
}

@media (prefers-reduced-motion: reduce) {
  .fss-hero-dot.is-suspended,
  .fss-master-switch.is-suspended .fss-master-track {
    animation: none;
  }
}

/* Bottom Action Toolbar */
.fss-hero-bottom {
  position: relative;
  z-index: 2;
  padding-top: 10px;
  min-height: 36px;
  border-top: 1px solid var(--fss-border);
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: nowrap;
}

.fss-hero-acts {
  display: flex;
  align-items: center;
  gap: 6px;
  flex: 1 1 0;
  min-width: 0;
  flex-wrap: nowrap;
}

.fss-hero-acts > .fss-btn {
  flex: none;
}

.fss-hero-acts--right {
  flex: none;
  margin-left: auto;
}

.fss-hero-node-pill {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  height: 24px;
  flex: 0 1 auto;
  min-width: 0;
  max-width: 100%;
  padding: 0 6px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid transparent;
  background: transparent;
  color: var(--fss-text-2);
  font-family: inherit;
  font-size: 11.5px;
  cursor: pointer;
  transition: border-color 0.15s ease, background 0.15s ease, color 0.15s ease;
}

.fss-hero-node-pill:hover {
  border-color: var(--fss-border);
  background: var(--fss-brand-soft);
  color: var(--fss-text);
}

.fss-hero-node-pill.is-empty {
  color: var(--fss-text-3);
}

.fss-hero-node-dot {
  width: 5px;
  height: 5px;
  border-radius: 50%;
  flex: none;
  background: var(--fss-text-3);
  opacity: 0.7;
}

.fss-hero-node-pill.is-on .fss-hero-node-dot {
  background: var(--fss-direct);
  opacity: 0.9;
}

.fss-hero-node-pill.is-suspended .fss-hero-node-dot {
  background: var(--fss-block);
  opacity: 0.92;
}

.fss-hero-restart-btn.is-suspended {
  border-color: var(--fss-block-border);
  background: var(--fss-block-soft);
  color: var(--fss-block-text);
}

.fss-hero-restart-btn.is-suspended:hover {
  border-color: var(--fss-block);
  background: color-mix(in srgb, var(--fss-block) 24%, transparent);
}

.fss-hero-node-vtag {
  flex: none;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  height: 14px;
  padding: 0 3.5px;
  border-radius: 3px;
  border: 1px solid color-mix(in srgb, var(--fss-brand) 42%, transparent);
  background: transparent;
  color: var(--fss-brand-text);
  font-size: 9.5px;
  font-weight: 600;
  line-height: 1;
  opacity: 0.85;
}

.fss-hero-node-name {
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  font-weight: 400;
}

.fss-hero-probe-ts {
  font-family: var(--fss-mono);
  font-size: 10.5px;
  color: var(--fss-text-3);
  margin-right: 4px;
  white-space: nowrap;
}

.fss-hero-restart-btn {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
}

.fss-hero-restart-btn:hover {
  filter: brightness(1.12);
}

/* 4. 9-Tab Navigation Bar — Scheme A2: Card-Free Radial Spotlight Underline */
.fss-shell-tabs {
  display: flex;
  align-items: center;
  gap: 0;
  flex-wrap: nowrap;
  overflow-x: auto;
  scrollbar-width: none;
  padding: 0;
  margin-top: 2px;
  border: 0;
  border-bottom: 1px solid var(--fss-border-strong);
  border-radius: 0;
  background: transparent;
}
.fss-shell-tabs::-webkit-scrollbar {
  display: none;
}

.fss-shell-tab {
  position: relative;
  flex: 1 0 auto;
  min-width: 64px;
  height: 36px;
  padding: 0 11px;
  border-radius: 0;
  border: 0;
  background: transparent;
  color: var(--fss-text-3);
  font-family: inherit;
  font-size: 12.5px;
  font-weight: 500;
  cursor: pointer;
  white-space: nowrap;
  transition: background 0.15s ease, color 0.15s ease;
}

.fss-shell-tab:hover:not(:disabled) {
  background: radial-gradient(ellipse 70% 80% at 50% 100%, rgba(255, 255, 255, 0.06), transparent 72%);
  color: var(--fss-text);
}

.fss-shell-tab:disabled,
.fss-shell-tab.is-disabled {
  opacity: 0.34;
  cursor: not-allowed;
  color: var(--fss-text-3);
}

.fss-shell-tab.is-active {
  background: radial-gradient(ellipse 80% 95% at 50% 100%, rgba(var(--fss-brand-rgb), 0.24), transparent 72%);
  color: var(--fss-brand-text);
  font-weight: 700;
}

.fss-shell-tab.is-active::after {
  content: "";
  position: absolute;
  left: 8px;
  right: 8px;
  bottom: -1px;
  height: 2px;
  background: linear-gradient(90deg, transparent 0%, var(--fss-brand) 22%, var(--fss-brand) 78%, transparent 100%);
  box-shadow: 0 -1px 10px rgba(var(--fss-brand-rgb), 0.70);
  pointer-events: none;
}

/* 5. Tab Viewport */
.fss-shell-viewport {
  min-height: 420px;
}

.fss-shell-pane {
  width: 100%;
}

.fss-shell-err-banner {
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 10px 12px;
  margin-bottom: 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-block-border);
  background: var(--fss-block-soft);
  color: var(--fss-block-text);
  font-size: 12.5px;
}

/* Responsive (Mobile & Narrow Containers) */
@container fss-root (max-width: 560px) {
  .fss-shell-hero {
    padding: 11px 12px 10px;
  }
  .fss-hero-bottom,
  .fss-hero-acts {
    flex-wrap: wrap;
  }
  .fss-hero-main {
    align-items: flex-start;
    gap: 10px;
  }
  .fss-hero-sw-col {
    padding-left: 10px;
  }
  .fss-hero-metric {
    padding-right: 11px;
  }
  .fss-hero-metric + .fss-hero-metric {
    padding-left: 11px;
  }
  .fss-hero-metrics,
  .fss-hero-metric {
    min-height: 24px;
  }
  .fss-metric-v {
    font-size: 18px;
    height: 24px;
    line-height: 24px;
    min-width: 56px;
  }
  .fss-shell-tab {
    flex: 0 0 auto;
    height: 34px;
    font-size: 12px;
    padding: 0 10px;
  }
}

@media (max-width: 560px) {
  .fss-hero-sw-col {
    padding-left: 10px;
  }
}
</style>
