<script setup>
import { computed, reactive, ref, watch, nextTick, provide, onMounted, onBeforeUnmount } from 'vue';
import FssIcon from './FssIcon.vue';
import AccountSettingsApp from './AccountSettingsApp.vue';
import NodesApp from './NodesApp.vue';
import AdvancedShuntApp from './AdvancedShuntApp.vue';
import NodeGroupsApp from './NodeGroupsApp.vue';
import DnsSettingsApp from './DnsSettingsApp.vue';
import WblistApp from './WblistApp.vue';
import UpdateManagerApp from './UpdateManagerApp.vue';
import AddonsApp from './AddonsApp.vue';
import LogsApp from './LogsApp.vue';
import GlobalOverlays from './GlobalOverlays.vue';
import {
  shellState,
  switchTab,
  toggleMasterEnable,
  update_ss,
  get_proc_status,
  lookup_status_log,
} from '../runtime/host.js';
import { fssUi } from '../runtime/ui-state.js';
import { useShuntStore } from '../shared/useShuntStore.js';

const props = defineProps({
  bridge: { type: Object, default: null },
  productionGuard: { type: Boolean, default: false },
});

const store = useShuntStore(props.bridge, props.productionGuard);
const { skin: storeSkin, openHintModal, nodeDisplayIndexMap } = store;

const effectiveSkin = computed(() => storeSkin.value || shellState.skin || 'ASUSWRT');

provide('fssSkin', effectiveSkin);
provide('fssOpenHint', openHintModal);
provide('fssDisplayIndexMap', nodeDisplayIndexMap);

const TABS = [
  { id: 0, label: '帐号设置' },
  { id: 1, label: '节点管理' },
  { id: 6, label: '高级分流' },
  { id: 2, label: '节点分组' },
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

const visited = reactive({ 0: false, 1: false, 2: false, 3: false, 4: false, 6: false, 7: false, 9: false, 10: false });
const activeTab = computed(() => shellState.activeTab);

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

const foreignStatusClass = computed(() => {
  const t = shellState.status.foreignText || '';
  if (t.includes('✓')) return 'is-ok';
  if (t.includes('X') || t.includes('×') || t.includes('失败') || t.includes('Problem')) return 'is-err';
  return 'is-wait';
});

const foreignV6StatusClass = computed(() => {
  const t = shellState.status.foreignIpv6Text || '';
  if (t.includes('✓')) return 'is-ok';
  if (t.includes('X') || t.includes('×') || t.includes('失败') || t.includes('Problem')) return 'is-err';
  return 'is-wait';
});

const chinaStatusClass = computed(() => {
  const t = shellState.status.chinaText || '';
  if (t.includes('✓')) return 'is-ok';
  if (t.includes('X') || t.includes('×') || t.includes('失败') || t.includes('Problem')) return 'is-err';
  return 'is-wait';
});

// Scrolling promo ticker with hover pause
const scrollIdx = ref(0);
const scrollPaused = ref(false);
let scrollTimer = null;

function startPromoTicker() {
  if (scrollTimer) { clearInterval(scrollTimer); scrollTimer = null; }
  const items = shellState.notices.scrollItems || [];
  if (items.length <= 2) return;
  scrollTimer = setInterval(() => {
    if (scrollPaused.value) return;
    const len = (shellState.notices.scrollItems || []).length;
    if (len > 2) scrollIdx.value = (scrollIdx.value + 1) % len;
  }, shellState.notices.scrollMs || 5000);
}

watch(() => shellState.notices.scrollItems.length, () => {
  scrollIdx.value = 0;
  startPromoTicker();
});

const visibleScrollItems = computed(() => {
  const items = shellState.notices.scrollItems || [];
  if (items.length <= 2) return items;
  const count = Math.min(items.length, Math.max(1, shellState.notices.scrollLines || 1));
  const out = [];
  for (let i = 0; i < count; i++) {
    out.push(items[(scrollIdx.value + i) % items.length]);
  }
  return out;
});

function onSelectTab(id) {
  switchTab(id);
}

function onToggleMaster() {
  toggleMasterEnable(!shellState.enabled);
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
});
onBeforeUnmount(() => {
  if (scrollTimer) clearInterval(scrollTimer);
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
          :title="shellState.pkg.hasUpdate ? `点击升级至 ${shellState.pkg.versionRemote}` : '点击查看更新日志'"
          @click="shellState.pkg.hasUpdate ? update_ss() : openChangelog()"
        >
          <span>v{{ shellState.pkg.versionLocal || '3.6.12' }}</span>
          <span v-if="shellState.pkg.hasUpdate" class="fss-shell-upg-tag">→ {{ shellState.pkg.versionRemote }}</span>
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

    <!-- 2. Notice & Announcement Strip -->
    <section v-if="shellState.notices.enabled" class="fss-shell-promo">
      <div class="fss-shell-promo-line">
        <FssIcon name="bell" :size="13" class="fss-shell-promo-ic" />
        <span class="fss-shell-promo-text">
          支持协议：SS / SSR / VMess / VLESS / Trojan<template v-if="!isLite"> / Naïve / TUIC</template> / Hysteria2 / AnyTLS / SOCKS5 / 链式代理 ·
          <a href="https://t.me/xbchat" target="_blank" rel="noopener noreferrer">Telegram 交流群 ↗</a>
        </span>
      </div>
      <div
        v-for="item in shellState.notices.fixedItems"
        :key="item.id"
        class="fss-shell-promo-remote"
        v-html="item.html"
      ></div>
      <div
        v-if="visibleScrollItems.length"
        class="fss-shell-promo-scroll"
        @mouseenter="scrollPaused = true"
        @mouseleave="scrollPaused = false"
      >
        <div
          v-for="item in visibleScrollItems"
          :key="item.id"
          class="fss-shell-promo-remote"
          v-html="item.html"
        ></div>
      </div>
    </section>

    <!-- 3. Hero Master Switch & Live Status Card (Left-Right Split inspired by Module_tailscale.asp) -->
    <section class="fss-shell-hero">
      <div class="fss-hero-left">
        <div class="fss-hero-status-row">
          <span class="fss-hero-dot" :class="shellState.enabled ? 'is-on' : 'is-off'"></span>
          <span class="fss-hero-state-label">
            科学上网服务 · <strong>{{ shellState.enabled ? '运行中' : '已关闭' }}</strong>
          </span>
          <span class="fss-hero-mode-chip">{{ modeLabel }}</span>
          <span v-if="shellState.proxyIpv6" class="fss-hero-v6-chip">IPv6</span>
        </div>

        <div class="fss-hero-node-line">
          <template v-if="shellState.nodeCount > 0">
            <span class="fss-hero-node-lbl">主节点</span>
            <span v-if="shellState.runningNodeTypeLabel" class="fss-hero-proto-tag">{{ shellState.runningNodeTypeLabel }}</span>
            <span class="fss-hero-node-name" :title="shellState.runningNodeName">
              {{ shellState.runningNodeName || '未选择' }}
            </span>
            <span class="fss-hero-node-cnt">共 {{ shellState.nodeCount }} 节点</span>
          </template>
          <template v-else>
            <span class="fss-hero-node-empty">暂无节点，请先前往「节点管理」添加或导入订阅</span>
          </template>
        </div>

        <div class="fss-hero-switch-row">
          <button
            type="button"
            class="fss-master-toggle"
            :class="{ 'is-on': shellState.enabled }"
            role="switch"
            :aria-checked="shellState.enabled"
            @click="onToggleMaster"
          >
            <span class="fss-master-track"><span class="fss-master-thumb"></span></span>
            <span class="fss-master-txt">{{ shellState.enabled ? '已开启' : '已关闭' }}</span>
          </button>

          <button type="button" class="fss-btn fss-btn--sm" @click="get_proc_status">
            <FssIcon name="cpu" :size="13" />
            详细状态
          </button>
          <button type="button" class="fss-btn fss-btn--sm" @click="openShuntCheck">
            <FssIcon name="globe" :size="13" />
            分流检测
          </button>
          <button type="button" class="fss-btn fss-btn--sm" @click="update_ss">
            <FssIcon name="refresh" :size="13" />
            检查更新
          </button>
        </div>
      </div>

      <div class="fss-hero-right">
        <div class="fss-hero-probe-head">
          <button type="button" class="fss-hero-probe-title" title="点击查看状态检测说明" @click="openHintModal('status_check')">
            <FssIcon name="activity" :size="13" />
            <span>实时连通性状态</span>
            <span class="fss-hero-hint-q">?</span>
          </button>
          <button type="button" class="fss-hero-hist-btn" @click="lookup_status_log(1)">
            历史记录
          </button>
        </div>

        <div class="fss-hero-probe-list">
          <div class="fss-probe-row" :class="foreignStatusClass" @click="openHintModal('status_check')">
            <span class="fss-probe-dot"></span>
            <span class="fss-probe-text">{{ shellState.status.foreignText }}</span>
          </div>
          <div v-if="shellState.status.ipv6Mode" class="fss-probe-row" :class="foreignV6StatusClass" @click="openHintModal('status_check')">
            <span class="fss-probe-dot"></span>
            <span class="fss-probe-text">{{ shellState.status.foreignIpv6Text }}</span>
          </div>
          <div class="fss-probe-row" :class="chinaStatusClass" @click="openHintModal('status_check')">
            <span class="fss-probe-dot"></span>
            <span class="fss-probe-text">{{ shellState.status.chinaText }}</span>
          </div>
          <div v-if="shellState.status.tip" class="fss-probe-tip">
            <FssIcon name="warn" :size="12" />
            <span>{{ shellState.status.tip }}</span>
          </div>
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
        :class="{ 'is-active': activeTab === t.id }"
        :aria-selected="activeTab === t.id"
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
      <div v-show="activeTab === 2" id="fss_groups_v2" class="fss-shell-pane">
        <NodeGroupsApp v-if="visited[2]" :bridge="bridge" :production-guard="productionGuard" />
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

/* 2. Notice & Promo Strip */
.fss-shell-promo {
  padding: 7px 11px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  display: flex;
  flex-direction: column;
  gap: 4px;
  font-size: 12px;
  color: var(--fss-text-2);
}

.fss-shell-promo-line {
  display: flex;
  align-items: center;
  gap: 6px;
  line-height: 1.45;
}

.fss-shell-promo-ic {
  color: var(--fss-brand-text);
  flex-shrink: 0;
}

.fss-shell-promo a,
.fss-shell-promo :deep(a) {
  color: var(--fss-brand-text);
  text-decoration: none;
}

.fss-shell-promo a:hover,
.fss-shell-promo :deep(a:hover) {
  text-decoration: underline;
}

.fss-shell-promo-remote {
  line-height: 1.5;
  padding-left: 19px;
}

/* 3. Hero Master Switch & Live Status Card */
.fss-shell-hero {
  display: grid;
  grid-template-columns: minmax(0, 1.02fr) minmax(0, 1.12fr);
  gap: 12px;
  padding: 12px 14px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border);
  background: var(--fss-panel-bg);
}

.fss-hero-left {
  display: flex;
  flex-direction: column;
  justify-content: space-between;
  gap: 9px;
  min-width: 0;
}

.fss-hero-status-row {
  display: flex;
  align-items: center;
  gap: 7px;
  flex-wrap: wrap;
}

.fss-hero-dot {
  width: 9px;
  height: 9px;
  border-radius: 50%;
  flex-shrink: 0;
}

.fss-hero-dot.is-on {
  background: var(--fss-direct);
  box-shadow: 0 0 8px var(--fss-direct);
}

.fss-hero-dot.is-off {
  background: var(--fss-text-3);
}

.fss-hero-state-label {
  font-size: 13px;
  color: var(--fss-text-2);
}

.fss-hero-state-label strong {
  color: var(--fss-text);
}

.fss-hero-mode-chip,
.fss-hero-v6-chip {
  font-size: 11px;
  padding: 1px 7px;
  border-radius: var(--fss-radius-pill);
  border: 1px solid var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
}

.fss-hero-v6-chip {
  border-color: var(--fss-direct-border);
  background: var(--fss-direct-soft);
  color: var(--fss-direct-text);
}

.fss-hero-node-line {
  display: flex;
  align-items: center;
  gap: 6px;
  font-size: 12px;
  min-width: 0;
  flex-wrap: wrap;
}

.fss-hero-node-lbl {
  color: var(--fss-text-3);
  flex-shrink: 0;
}

.fss-hero-proto-tag {
  font-family: var(--fss-mono);
  font-size: 10.5px;
  padding: 1px 6px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-proxy-border);
  background: var(--fss-proxy-soft);
  color: var(--fss-proxy-text);
  flex-shrink: 0;
}

.fss-hero-node-name {
  color: var(--fss-text);
  font-weight: 600;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  max-width: 240px;
}

.fss-hero-node-cnt {
  color: var(--fss-text-3);
  font-size: 11.5px;
  flex-shrink: 0;
}

.fss-hero-node-empty {
  color: var(--fss-warn-text);
}

.fss-hero-switch-row {
  display: flex;
  align-items: center;
  gap: 7px;
  flex-wrap: wrap;
}

.fss-master-toggle {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  height: 28px;
  padding: 0 10px 0 5px;
  border-radius: var(--fss-radius-pill);
  border: 1px solid var(--fss-border-strong);
  background: var(--fss-surface-2);
  color: var(--fss-text-2);
  cursor: pointer;
  font-size: 12px;
  font-weight: 600;
  transition: border-color 0.16s ease, background 0.16s ease;
}

.fss-master-toggle.is-on {
  border-color: var(--fss-direct-border);
  background: var(--fss-direct-soft);
  color: var(--fss-direct-text);
}

.fss-master-track {
  position: relative;
  width: 30px;
  height: 16px;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.2);
  transition: background 0.16s ease;
}

.fss-master-toggle.is-on .fss-master-track {
  background: var(--fss-direct);
}

.fss-master-thumb {
  position: absolute;
  top: 2px;
  left: 2px;
  width: 12px;
  height: 12px;
  border-radius: 50%;
  background: #ffffff;
  transition: transform 0.16s ease;
}

.fss-master-toggle.is-on .fss-master-thumb {
  transform: translateX(14px);
}

/* Right Half: Live Connectivity Probes */
.fss-hero-right {
  display: flex;
  flex-direction: column;
  gap: 6px;
  padding-left: 12px;
  border-left: 1px solid var(--fss-border);
  min-width: 0;
}

.fss-hero-probe-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}

.fss-hero-probe-title {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  background: none;
  border: none;
  padding: 0;
  color: var(--fss-text-2);
  font-size: 12px;
  font-weight: 600;
  cursor: pointer;
}

.fss-hero-probe-title:hover {
  color: var(--fss-brand-text);
}

.fss-hero-hint-q {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 14px;
  height: 14px;
  border-radius: 50%;
  border: 1px solid var(--fss-border-strong);
  font-size: 10px;
  color: var(--fss-text-3);
}

.fss-hero-hist-btn {
  background: none;
  border: none;
  padding: 0;
  color: var(--fss-brand-text);
  font-size: 11.5px;
  cursor: pointer;
}

.fss-hero-hist-btn:hover {
  text-decoration: underline;
}

.fss-hero-probe-list {
  display: flex;
  flex-direction: column;
  gap: 5px;
}

.fss-probe-row {
  display: flex;
  align-items: center;
  gap: 6px;
  padding: 4px 7px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  font-size: 11.5px;
  color: var(--fss-text-2);
  cursor: pointer;
  min-width: 0;
}

.fss-probe-dot {
  width: 7px;
  height: 7px;
  border-radius: 50%;
  flex-shrink: 0;
  background: var(--fss-text-3);
}

.fss-probe-row.is-ok {
  border-color: var(--fss-direct-border);
  color: var(--fss-direct-text);
}
.fss-probe-row.is-ok .fss-probe-dot { background: var(--fss-direct); }

.fss-probe-row.is-err {
  border-color: var(--fss-block-border);
  color: var(--fss-block-text);
}
.fss-probe-row.is-err .fss-probe-dot { background: var(--fss-block); }

.fss-probe-text {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.fss-probe-tip {
  display: flex;
  align-items: center;
  gap: 5px;
  font-size: 11px;
  color: var(--fss-warn-text);
}

/* 4. 9-Tab Navigation Bar */
.fss-shell-tabs {
  display: flex;
  align-items: center;
  gap: 4px;
  flex-wrap: wrap;
  padding: 5px 6px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
}

.fss-shell-tab {
  flex: 1 1 auto;
  min-width: 68px;
  height: 31px;
  padding: 0 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid transparent;
  background: transparent;
  color: var(--fss-text-2);
  font-family: inherit;
  font-size: 12.5px;
  font-weight: 500;
  cursor: pointer;
  white-space: nowrap;
  transition: background 0.14s ease, color 0.14s ease, border-color 0.14s ease;
}

.fss-shell-tab:hover {
  background: var(--fss-brand-soft);
  color: var(--fss-text);
}

.fss-shell-tab.is-active {
  background: var(--fss-primary-bg);
  border-color: var(--fss-primary-border);
  color: var(--fss-primary-fg);
  font-weight: 600;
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
@container fss-root (max-width: 640px) {
  .fss-shell-hero {
    grid-template-columns: 1fr;
  }
  .fss-hero-right {
    padding-left: 0;
    padding-top: 10px;
    border-left: none;
    border-top: 1px solid var(--fss-border);
  }
  .fss-shell-tab {
    flex: 0 1 auto;
    font-size: 12px;
    padding: 0 9px;
  }
}

@media (max-width: 640px) {
  .fss-shell-hero {
    grid-template-columns: 1fr;
  }
  .fss-hero-right {
    padding-left: 0;
    padding-top: 10px;
    border-left: none;
    border-top: 1px solid var(--fss-border);
  }
}
</style>
