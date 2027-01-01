<script setup>
import { computed, onBeforeUnmount, onMounted, provide, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import HintLabel from './HintLabel.vue';
import RouterProxyModal from './RouterProxyModal.vue';
import SniffExcludeModal from './SniffExcludeModal.vue';
import LocalSocksModal from './LocalSocksModal.vue';
import { shellState } from '../runtime/host.js';
import { fssUi } from '../runtime/ui-state.js';
import { formatDownloadChannelSummary } from '../runtime/utils.js';
import { useShuntStore } from '../shared/useShuntStore.js';
import {
  REBOOT_INTER_MIN_OPTIONS,
  REBOOT_INTER_PRE_OPTIONS,
  REBOOT_MODE_OPTIONS,
  REBOOT_WEEK_OPTIONS,
  ROUTER_PROXY_BUILTIN_DOMAINS,
  SNIFF_EXCLUDE_BUILTIN_DOMAINS,
  buildRebootSchedulePreview,
  formatRuleBytes,
  parseRouterProxyDomains,
  parseSniffExcludeDomains,
  validateBackupFileName,
} from '../shunt/pages-utils.js';

const props = defineProps({
  bridge: { type: Object, default: null },
  productionGuard: { type: Boolean, default: false },
});

const store = useShuntStore(props.bridge, props.productionGuard);
const { skin, openHintModal, pagesRefreshTick } = store;
provide('fssSkin', skin);
provide('fssOpenHint', openHintModal);

const pagesHost = computed(() => props.bridge?.pagesHost || null);
const noNodes = computed(() => Boolean(shellState.ready && Number(shellState.nodeCount || 0) === 0));
const downloadChannelSummary = computed(() => formatDownloadChannelSummary(shellState.updateSettings));

const notice = ref({ tone: '', text: '' });
let noticeTimer = null;

// Band 1: Backup / Restore / Pack / Reset
const backupFile = ref(null);
const backupFileRef = ref(null);
const backupDragging = ref(false);
const backupBusy = ref(false);
const exportBusy = ref(''); // '' | 'json' | 'legacy' | 'pack'
const confirmReset = ref(false);

// Band 2: Reboot Cron
const reboot = ref({
  mode: '0',
  week: '1',
  day: '1',
  interPre: '1',
  interMin: '10',
  interHour: '1',
  interDay: '1',
  custom: '',
  hour: '0',
  min: '0',
});
const rebootSaving = ref(false);

// Band 3: Node List & UI Preferences (instant DBus save)
const DEFAULT_TAB_OPTIONS = [
  { value: '0', label: '帐号设置（默认）' },
  { value: '1', label: '节点管理' },
  { value: '6', label: '高级分流' },
];
const HERO_THEME_OPTIONS = [
  { value: 'globe', label: '旋转星球（默认）' },
  { value: 'radar', label: '战术雷达' },
  { value: 'none', label: '关闭动效' },
];
const PROXY_PROBE_MODE_OPTIONS = [
  { value: '0', label: '检测并挂起（默认，推荐）' },
  { value: '1', label: '仅检测告警（不挂起）' },
  { value: '2', label: '跳过检测（加速启动）' },
];
const uiPrefs = ref({
  row: '16',
  defaultTab: '0',
  heroTheme: 'globe',
});
const prefSavedTag = ref('');
let prefTagTimer = null;

// Band 4 & 5: Proxy Behavior & Startup Checks (saved via Save & Apply)
const behavior = ref({
  proxyIpv6: false,
  routerProxy: true,
  sniffOverride: true,
  nodeIpv4Only: false,
  proxyNewb: true,
  noNetCheck: true,
  noChnIpCheck: true,
  noFrnIpCheck: false,
  proxyProbeMode: '0',
});
const routerDomains = ref('');
const sniffExclude = ref('');
const savedSniffOverride = ref(true);
const localSocks = ref({
  enabled: false,
  port: '10808',
  scope: 'lan',
  mode: 'proxy',
  user: '',
  pass: '',
  activePort: '',
});
const currentMode = ref('7');
const routerProxyModalOpen = ref(false);
const sniffExcludeModalOpen = ref(false);
const localSocksModalOpen = ref(false);
const dirty = ref(false);
const applying = ref(false);
let baselineJson = '';

const routerCustomCount = computed(() => parseRouterProxyDomains(routerDomains.value).length);
const routerProxySummary = computed(() => {
  if (currentMode.value === '6') return '回国模式下自动暂停';
  if (!behavior.value.routerProxy) return '已关闭';
  const base = `内置 ${ROUTER_PROXY_BUILTIN_DOMAINS.length} 项`;
  return routerCustomCount.value > 0 ? `${base} · 自定义 ${routerCustomCount.value} 项` : base;
});
const sniffCustomCount = computed(() => parseSniffExcludeDomains(sniffExclude.value).length);
const sniffOverrideSummary = computed(() => {
  if (!behavior.value.sniffOverride) return '已关闭（仅用于分流路由）';
  const base = `仅 Web/CDN 端口 · 排除内置 ${SNIFF_EXCLUDE_BUILTIN_DOMAINS.length} 项`;
  return sniffCustomCount.value > 0 ? `${base} · 自定义 ${sniffCustomCount.value} 项` : base;
});
const localSocksSummary = computed(() => {
  const ls = localSocks.value || {};
  if (!ls.enabled) return '已关闭';
  const scopeTxt = ls.scope === 'wan' ? 'LAN & WAN' : '仅 LAN';
  const modeTxt = ls.mode === 'direct' ? '转发本地 WAN' : '转发主节点';
  const authTxt = ls.user && ls.pass ? ' · 已设认证' : '';
  if (shellState.enabled && ls.activePort === 'standalone') {
    return `已启用（独立核心自动跳过） · ${scopeTxt} · ${modeTxt}`;
  }
  const active = /^\d{4,5}$/.test(String(ls.activePort || '')) ? String(ls.activePort) : '';
  const cfgPort = String(ls.port || '10808');
  if (shellState.enabled && active && active !== cfgPort) {
    return `端口 ${active}（原 ${cfgPort} 顺延） · ${scopeTxt} · ${modeTxt}${authTxt}`;
  }
  const portTxt = active || cfgPort;
  return `端口 ${portTxt} · ${scopeTxt} · ${modeTxt}${authTxt}`;
});

const ROW_OPTIONS = Array.from({ length: 50 }, (_, i) => String(i + 1));
const DAY_OPTIONS = Array.from({ length: 31 }, (_, i) => String(i + 1));
const INTER_HOUR_OPTIONS = Array.from({ length: 12 }, (_, i) => String(i + 1));
const INTER_DAY_OPTIONS = Array.from({ length: 30 }, (_, i) => String(i + 1));
const HOUR_OPTIONS = Array.from({ length: 24 }, (_, i) => String(i));
const MIN_OPTIONS = Array.from({ length: 60 }, (_, i) => String(i));

function flashNotice(tone, text) {
  if (noticeTimer) clearTimeout(noticeTimer);
  notice.value = { tone, text };
  if (text) noticeTimer = setTimeout(() => { notice.value = { tone: '', text: '' }; }, tone === 'error' ? 7500 : 4200);
}

function flashPrefSaved(msg = '已即时保存') {
  if (prefTagTimer) clearTimeout(prefTagTimer);
  prefSavedTag.value = msg;
  prefTagTimer = setTimeout(() => { prefSavedTag.value = ''; }, 2400);
}

const backupFileInfo = computed(() => {
  if (!backupFile.value) return null;
  const check = validateBackupFileName(backupFile.value.name);
  return {
    name: backupFile.value.name,
    size: formatRuleBytes(backupFile.value.size || 0),
    ...check,
  };
});

const rebootPreview = computed(() => buildRebootSchedulePreview(reboot.value));
const showRebootWeek = computed(() => reboot.value.mode === '2');
const showRebootDay = computed(() => reboot.value.mode === '3');
const showRebootInter = computed(() => reboot.value.mode === '4');
const showRebootInterMin = computed(() => reboot.value.mode === '4' && reboot.value.interPre === '1');
const showRebootInterHour = computed(() => reboot.value.mode === '4' && reboot.value.interPre === '2');
const showRebootInterDay = computed(() => reboot.value.mode === '4' && reboot.value.interPre === '3');
const showRebootCustom = computed(() => reboot.value.mode === '5');
const showRebootHour = computed(() =>
  ['1', '2', '3'].includes(reboot.value.mode) || (reboot.value.mode === '4' && reboot.value.interPre === '3'),
);
const showRebootMin = computed(() =>
  ['1', '2', '3', '5'].includes(reboot.value.mode) || (reboot.value.mode === '4' && reboot.value.interPre === '3'),
);

function recomputeDirty() {
  dirty.value = JSON.stringify(behavior.value) !== baselineJson;
}

function hydrateFromHost(force = false) {
  const snap = pagesHost.value?.getAddonsSnapshot?.();
  if (!snap) return;
  if (snap.uiPrefs) {
    const rawDef = snap.uiPrefs.defaultTab != null
      ? String(snap.uiPrefs.defaultTab)
      : (snap.uiPrefs.defaultNodesTab ? '1' : '0');
    uiPrefs.value = {
      row: String(snap.uiPrefs.row || '16'),
      defaultTab: ['0', '1', '6'].includes(rawDef) ? rawDef : '0',
      heroTheme: String(snap.uiPrefs.heroTheme || 'globe'),
    };
  }
  if (snap.reboot && (force || !rebootSaving.value)) {
    const rawMin = String(snap.reboot.min ?? '0');
    reboot.value = {
      mode: String(snap.reboot.mode ?? '0'),
      week: String(snap.reboot.week ?? '1'),
      day: String(snap.reboot.day ?? '1'),
      interPre: String(snap.reboot.interPre ?? '1'),
      interMin: String(snap.reboot.interMin ?? '10'),
      interHour: String(snap.reboot.interHour ?? '1'),
      interDay: String(snap.reboot.interDay ?? '1'),
      custom: String(snap.reboot.custom ?? ''),
      hour: String(snap.reboot.hour ?? '0'),
      min: rawMin === '60' ? '59' : rawMin,
    };
  }
  if (snap.mode != null) currentMode.value = String(snap.mode || '7');
  if (snap.routerDomains != null) routerDomains.value = String(snap.routerDomains || '');
  if (snap.sniffExclude != null) sniffExclude.value = String(snap.sniffExclude || '');
  if (snap.savedSniffOverride != null) savedSniffOverride.value = snap.savedSniffOverride !== false;
  if (snap.localSocks) {
    localSocks.value = {
      enabled: Boolean(snap.localSocks.enabled),
      port: String(snap.localSocks.port || '10808'),
      scope: snap.localSocks.scope === 'wan' ? 'wan' : 'lan',
      mode: snap.localSocks.mode === 'direct' ? 'direct' : 'proxy',
      user: String(snap.localSocks.user || ''),
      pass: String(snap.localSocks.pass || ''),
      activePort: String(snap.localSocks.activePort || ''),
    };
  }
  if (!force && dirty.value) return;
  if (snap.behavior) {
    behavior.value = {
      proxyIpv6: Boolean(snap.behavior.proxyIpv6),
      routerProxy: snap.behavior.routerProxy !== false,
      sniffOverride: snap.behavior.sniffOverride !== false,
      nodeIpv4Only: Boolean(snap.behavior.nodeIpv4Only),
      proxyNewb: snap.behavior.proxyNewb !== false,
      noNetCheck: snap.behavior.noNetCheck !== false,
      noChnIpCheck: snap.behavior.noChnIpCheck !== false,
      noFrnIpCheck: Boolean(snap.behavior.noFrnIpCheck),
      proxyProbeMode: ['0', '1', '2'].includes(String(snap.behavior.proxyProbeMode || '0'))
        ? String(snap.behavior.proxyProbeMode || '0')
        : '0',
    };
  }
  baselineJson = JSON.stringify(behavior.value);
  dirty.value = false;
}

let detachStore = null;
onMounted(() => {
  detachStore = store.attach();
  hydrateFromHost(true);
});

onBeforeUnmount(() => {
  if (detachStore) detachStore();
  if (noticeTimer) clearTimeout(noticeTimer);
  if (prefTagTimer) clearTimeout(prefTagTimer);
});

watch(pagesRefreshTick, () => hydrateFromHost(false));
watch(() => props.bridge?.getSkin?.(), () => {
  if (props.bridge?.getSkin) skin.value = props.bridge.getSkin();
});

// ---------- Backup / Restore / Pack / Reset ----------
async function handleExport(kind) {
  if (exportBusy.value) return;
  exportBusy.value = kind;
  try {
    const res = kind === 'pack'
      ? await pagesHost.value?.packPlugin?.()
      : await pagesHost.value?.exportBackup?.(kind);
    if (res?.ok === false) flashNotice('error', res.message || '导出任务发起失败');
    else if (res?.message) flashNotice('info', res.message);
  } catch (e) {
    flashNotice('error', e?.message || '操作异常');
  } finally {
    exportBusy.value = '';
  }
}

function handlePickBackup(e) {
  const file = e?.target?.files?.[0] || null;
  if (file) {
    const check = validateBackupFileName(file.name);
    if (!check.ok) {
      backupFile.value = null;
      flashNotice('error', check.error);
    } else {
      backupFile.value = file;
    }
  }
  if (e?.target) e.target.value = '';
}

function handleDropBackup(e) {
  backupDragging.value = false;
  const file = e?.dataTransfer?.files?.[0] || null;
  if (!file) return;
  const check = validateBackupFileName(file.name);
  if (!check.ok) {
    backupFile.value = null;
    flashNotice('error', check.error);
  } else {
    backupFile.value = file;
  }
}

async function handleRestoreBackup() {
  if (backupBusy.value || !backupFile.value) return;
  const check = validateBackupFileName(backupFile.value.name);
  if (!check.ok) {
    flashNotice('error', check.error);
    return;
  }
  backupBusy.value = true;
  try {
    const res = await pagesHost.value?.restoreBackupFile?.(backupFile.value, check.kind);
    if (res?.ok === false) {
      flashNotice('error', res.message || '上传或恢复配置失败');
    } else {
      backupFile.value = null;
      flashNotice('success', res?.message || '备份文件已上传，正在执行恢复流程');
    }
  } catch (e) {
    flashNotice('error', e?.message || '恢复配置异常');
  } finally {
    backupBusy.value = false;
  }
}

async function handleConfirmReset() {
  confirmReset.value = false;
  try {
    const res = await pagesHost.value?.resetAllConfig?.();
    if (res?.ok === false) flashNotice('error', res.message || '清空配置失败');
    else if (res?.message) flashNotice('warn', res.message);
  } catch (e) {
    flashNotice('error', e?.message || '清空配置异常');
  }
}

// ---------- Reboot Cron ----------
async function handleSaveRebootCron() {
  if (rebootSaving.value) return;
  if (!rebootPreview.value.valid) {
    flashNotice('error', rebootPreview.value.error || '自定义小时格式不正确');
    return;
  }
  if (reboot.value.mode === '5' && rebootPreview.value.normalizedCustom) {
    reboot.value.custom = rebootPreview.value.normalizedCustom;
  }
  rebootSaving.value = true;
  try {
    const res = await pagesHost.value?.saveRebootCron?.({ ...reboot.value });
    if (res?.ok === false) flashNotice('error', res.message || '保存定时重启设置失败');
    else flashNotice('success', res?.message || '插件定时重启设置已提交');
  } catch (e) {
    flashNotice('error', e?.message || '保存定时重启异常');
  } finally {
    rebootSaving.value = false;
  }
}

// ---------- Instant UI Preferences ----------
function switchToSelectedDefaultTab(tabIdx) {
  const idx = Number(tabIdx);
  const nh = props.bridge?.nodesHost;
  if (idx === 1 && typeof nh?.switchToNodesTab === 'function') {
    nh.switchToNodesTab();
    return true;
  }
  if (idx === 6 && typeof nh?.switchToShuntTab === 'function') {
    nh.switchToShuntTab();
    return true;
  }
  if (typeof nh?.switchToTab === 'function') {
    return nh.switchToTab(idx) !== false;
  }
  if (typeof window !== 'undefined' && typeof window.fssSwitchTab === 'function') {
    return window.fssSwitchTab(idx) !== false;
  }
  return false;
}

async function handleUiPrefChange(key, value) {
  const dbusMap = {
    row: ['ss_basic_row', String(value || '16')],
    defaultTab: ['ss_basic_tablet', ['1', '6'].includes(String(value)) ? String(value) : '0'],
    heroTheme: ['ss_basic_hero_theme', String(value || 'globe')],
  };
  const pair = dbusMap[key];
  if (!pair) return;
  try {
    const res = await pagesHost.value?.saveAddonsUiPref?.(pair[0], pair[1]);
    if (res?.ok === false) {
      flashNotice('error', res.message || '保存界面偏好失败');
    } else {
      flashPrefSaved('已即时保存');
      if (key === 'row') {
        props.bridge?.nodesHost?.switchToNodesTab?.();
      } else if (key === 'defaultTab') {
        const targetTab = Number(pair[1]);
        if (targetTab === 6 && noNodes.value) {
          flashNotice('info', '已保存默认进入「高级分流」，当前暂无节点，添加节点后即可进入');
        } else {
          switchToSelectedDefaultTab(targetTab);
        }
      }
    }
  } catch (e) {
    flashNotice('error', e?.message || '保存界面偏好异常');
  }
}

// ---------- Proxy Behavior & Startup Checks ----------
function onRouterProxyDomainsSaved(joined) {
  routerDomains.value = String(joined || '');
}

function onSniffExcludeSaved(joined) {
  sniffExclude.value = String(joined || '');
}

function onLocalSocksSaved(cfg) {
  if (!cfg) return;
  localSocks.value = {
    ...localSocks.value,
    enabled: Boolean(cfg.enabled),
    port: String(cfg.port || '10808'),
    scope: cfg.scope === 'wan' ? 'wan' : 'lan',
    mode: cfg.mode === 'direct' ? 'direct' : 'proxy',
    user: String(cfg.user || ''),
    pass: String(cfg.pass || ''),
  };
}

function resetBehavior() {
  hydrateFromHost(true);
  flashNotice('info', '已还原未保存的更改');
}

async function handleApplyBehavior() {
  if (applying.value) return;
  applying.value = true;
  try {
    const res = await pagesHost.value?.applyAddons?.({ ...behavior.value });
    if (res?.ok === false) {
      flashNotice('error', res.message || '应用配置失败');
      return;
    }
    baselineJson = JSON.stringify(behavior.value);
    dirty.value = false;
    flashNotice('success', res?.message || '附加功能配置已提交应用');
  } catch (e) {
    flashNotice('error', e?.message || '保存附加功能异常');
  } finally {
    applying.value = false;
  }
}
</script>

<template>
  <div class="fss-adv-shunt fss-addons-page" :data-fss-skin="skin">
    <div v-if="notice.text" class="fss-inline-notice" :class="`is-${notice.tone || 'info'}`" role="status">
      {{ notice.text }}
    </div>

    <!-- Unified Form-B Single Card (consistent with AccountSettingsApp & DnsSettingsApp) -->
    <section class="fss-kv-card">
      <!-- Band 1: Backup, Restore & Offline Pack -->
      <div class="fss-kv-band">
        <span class="fss-kv-band-left">
          <span>{{ noNodes ? '配置恢复与重置' : '配置备份、恢复与离线打包' }}</span>
        </span>
        <span class="fss-kv-band-right">
          <span class="fss-badge fss-badge--muted">支持新版 JSON &amp; 旧版 .sh</span>
        </span>
      </div>

      <div v-if="!noNodes" class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="导出与离线打包" hint-key="addons_backup" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <button
              type="button"
              class="fss-form-btn"
              :disabled="Boolean(exportBusy)"
              @click="handleExport('json')"
            >
              <FssIcon name="download" size="xs" />
              <span>{{ exportBusy === 'json' ? '导出中…' : '导出 JSON 配置（推荐）' }}</span>
            </button>
            <button
              type="button"
              class="fss-form-btn"
              :disabled="Boolean(exportBusy)"
              @click="handleExport('legacy')"
            >
              <FssIcon name="file" size="xs" />
              <span>{{ exportBusy === 'legacy' ? '导出中…' : '导出旧版配置 (.sh)' }}</span>
            </button>
            <button
              type="button"
              class="fss-form-btn"
              :disabled="Boolean(exportBusy)"
              @click="handleExport('pack')"
            >
              <FssIcon name="package" size="xs" />
              <span>{{ exportBusy === 'pack' ? '打包中…' : '打包插件 (.tar.gz)' }}</span>
            </button>
          </div>
        </div>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="恢复插件配置" hint-key="addons_restore" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl fss-restore-ctrl">
            <div
              class="fss-drop-compact"
              :class="{ 'is-dragging': backupDragging, 'is-selected': Boolean(backupFileInfo?.ok) }"
              role="button"
              tabindex="0"
              @click="backupFileRef?.click()"
              @keydown.enter.prevent="backupFileRef?.click()"
              @keydown.space.prevent="backupFileRef?.click()"
              @dragover.prevent="backupDragging = true"
              @dragleave.prevent="backupDragging = false"
              @drop.prevent="handleDropBackup"
            >
              <FssIcon :name="backupFileInfo?.ok ? 'file' : 'upload'" size="xs" />
              <template v-if="backupFileInfo?.ok">
                <strong class="fss-mono fss-drop-name">{{ backupFileInfo.name }}</strong>
                <span class="fss-badge fss-badge--direct">{{ backupFileInfo.label }}</span>
                <span class="fss-drop-size">{{ backupFileInfo.size }}</span>
              </template>
              <template v-else>
                <span class="fss-drop-placeholder">点击选择或拖拽备份文件（.json / .sh）</span>
              </template>
            </div>
            <input
              ref="backupFileRef"
              type="file"
              accept=".json,.sh"
              style="display: none;"
              @change="handlePickBackup"
            />
            <button
              v-if="backupFile"
              type="button"
              class="fss-btn fss-btn--sm"
              :disabled="backupBusy"
              @click="backupFile = null"
            >清除</button>
            <button
              type="button"
              class="fss-form-btn"
              :class="{ 'is-has-val': Boolean(backupFileInfo?.ok) }"
              :disabled="!backupFileInfo?.ok || backupBusy"
              @click="handleRestoreBackup"
            >
              <FssIcon name="upload" size="xs" />
              <span>{{ backupBusy ? '上传恢复中…' : '恢复配置' }}</span>
            </button>
          </div>
        </div>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="重置全部配置" hint-key="addons_reset" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <template v-if="confirmReset">
              <span class="fss-danger-confirm-txt">确认清空全部节点、分流与插件配置？（不可撤销）</span>
              <button type="button" class="fss-btn fss-btn--sm fss-btn--danger" @click="handleConfirmReset">确认清空</button>
              <button type="button" class="fss-btn fss-btn--sm" @click="confirmReset = false">取消</button>
            </template>
            <button
              v-else
              type="button"
              class="fss-form-btn fss-form-btn--danger"
              @click="confirmReset = true"
            >
              <FssIcon name="trash" size="xs" />
              <span>清空全部配置</span>
            </button>
          </div>
        </div>
      </div>

      <!-- Global GitHub Download & Mirror Settings (available even in empty-node mode) -->
      <div class="fss-kv-band">
        <span class="fss-kv-band-left">
          <span>GitHub 下载与加速</span>
        </span>
        <span class="fss-kv-band-right">
          <span class="fss-badge fss-badge--muted">作用于插件 / 规则 / Xray 更新</span>
        </span>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="下载通道与加速源" hint-key="addons_github_download" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl fss-dl-src-ctrl">
            <button
              type="button"
              class="fss-form-btn"
              @click="fssUi.openDownloadSource()"
            >
              <FssIcon name="globe" size="xs" />
              <span>下载源设置</span>
            </button>
            <span class="fss-dl-src-summary">{{ downloadChannelSummary }}</span>
          </div>
        </div>
      </div>

      <template v-if="!noNodes">
      <!-- Band 2: Reboot Cron Schedule -->
      <div class="fss-kv-band">
        <span class="fss-kv-band-left">
          <span>插件定时重启设定</span>
        </span>
        <span class="fss-kv-band-right">
          <span class="fss-badge" :class="reboot.mode === '0' ? 'fss-badge--muted' : 'fss-badge--direct'">
            {{ reboot.mode === '0' ? '已关闭' : '定时开启' }}
          </span>
        </span>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="定时重启周期" hint-key="addons_reboot" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl fss-sched-controls">
            <select
              v-model="reboot.mode"
              class="fss-select"
              :class="reboot.mode === '0' ? 'fss-ctrl-auto' : 'fss-sched-sel'"
              aria-label="选择定时重启模式"
            >
              <option v-for="o in REBOOT_MODE_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
            </select>

            <select v-if="showRebootWeek" v-model="reboot.week" class="fss-select fss-sched-sel" aria-label="选择星期">
              <option v-for="w in REBOOT_WEEK_OPTIONS" :key="w.value" :value="w.value">{{ w.label }}</option>
            </select>

            <select v-if="showRebootDay" v-model="reboot.day" class="fss-select fss-sched-sel" aria-label="选择日期">
              <option v-for="d in DAY_OPTIONS" :key="d" :value="d">{{ d }} 日</option>
            </select>

            <template v-if="showRebootInter">
              <select v-if="showRebootInterMin" v-model="reboot.interMin" class="fss-select fss-sched-sel" aria-label="间隔分钟">
                <option v-for="m in REBOOT_INTER_MIN_OPTIONS" :key="m" :value="m">{{ m }}</option>
              </select>
              <select v-if="showRebootInterHour" v-model="reboot.interHour" class="fss-select fss-sched-sel" aria-label="间隔小时">
                <option v-for="h in INTER_HOUR_OPTIONS" :key="h" :value="h">{{ h }}</option>
              </select>
              <select v-if="showRebootInterDay" v-model="reboot.interDay" class="fss-select fss-sched-sel" aria-label="间隔天数">
                <option v-for="d in INTER_DAY_OPTIONS" :key="d" :value="d">{{ d }}</option>
              </select>
              <select v-model="reboot.interPre" class="fss-select fss-sched-sel" aria-label="间隔单位">
                <option v-for="u in REBOOT_INTER_PRE_OPTIONS" :key="u.value" :value="u.value">{{ u.label }}</option>
              </select>
            </template>

            <template v-if="showRebootCustom">
              <input
                v-model="reboot.custom"
                type="text"
                class="fss-input fss-mono fss-sched-custom"
                placeholder="8,10,15"
                aria-label="自定义重启小时"
                autocomplete="off"
                data-1p-ignore="true"
                data-lpignore="true"
                data-bwignore="true"
              />
              <span class="fss-unit-txt">点</span>
            </template>

            <select v-if="showRebootHour" v-model="reboot.hour" class="fss-select fss-sched-sel" aria-label="选择小时">
              <option v-for="h in HOUR_OPTIONS" :key="h" :value="h">{{ h.padStart(2, '0') }} 时</option>
            </select>

            <select v-if="showRebootMin" v-model="reboot.min" class="fss-select fss-sched-sel" aria-label="选择分钟">
              <option v-for="m in MIN_OPTIONS" :key="m" :value="m">{{ m.padStart(2, '0') }} 分</option>
            </select>

            <button
              type="button"
              class="fss-form-btn"
              :disabled="rebootSaving || !rebootPreview.valid"
              @click="handleSaveRebootCron"
            >
              <FssIcon name="check" size="xs" />
              <span>{{ rebootSaving ? '保存中…' : '保存定时设置' }}</span>
            </button>
          </div>

          <div
            v-if="reboot.mode !== '0' || !rebootPreview.valid"
            class="fss-sched-preview"
            :class="{ 'is-err': !rebootPreview.valid }"
          >
            <span v-if="!rebootPreview.valid">⚠️ {{ rebootPreview.error }}</span>
            <template v-else>
              <span>{{ rebootPreview.text }}</span>
              <code v-if="rebootPreview.cron" class="fss-mono">{{ rebootPreview.cron }}</code>
            </template>
          </div>
        </div>
      </div>

      <!-- Band 3: Node List & UI Preferences (Instant Save) -->
      <div class="fss-kv-band">
        <span class="fss-kv-band-left">
          <span>节点列表与界面偏好</span>
        </span>
        <span class="fss-kv-band-right">
          <span class="fss-badge" :class="prefSavedTag ? 'fss-badge--direct' : 'fss-badge--muted'">
            {{ prefSavedTag || '修改即时保存 · 无需重启' }}
          </span>
        </span>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="节点列表最大显示行数" hint-key="addons_node_rows" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <select
              v-model="uiPrefs.row"
              class="fss-select fss-ctrl-auto"
              aria-label="节点列表最大显示行数"
              @change="handleUiPrefChange('row', uiPrefs.row)"
            >
              <option v-for="r in ROW_OPTIONS" :key="r" :value="r">{{ r }} 行</option>
            </select>
          </div>
        </div>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="默认进入标签页" hint-key="addons_default_nodes_tab" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <select
              v-model="uiPrefs.defaultTab"
              class="fss-select fss-ctrl-auto"
              aria-label="默认进入标签页"
              @change="handleUiPrefChange('defaultTab', uiPrefs.defaultTab)"
            >
              <option v-for="t in DEFAULT_TAB_OPTIONS" :key="t.value" :value="t.value">{{ t.label }}</option>
            </select>
          </div>
        </div>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="状态卡片动效" hint-key="addons_hero_theme" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <select
              v-model="uiPrefs.heroTheme"
              class="fss-select fss-ctrl-auto"
              aria-label="状态卡片动效"
              @change="handleUiPrefChange('heroTheme', uiPrefs.heroTheme)"
            >
              <option v-for="t in HERO_THEME_OPTIONS" :key="t.value" :value="t.value">{{ t.label }}</option>
            </select>
          </div>
        </div>
      </div>

      <!-- Band 4: Proxy Behavior -->
      <div class="fss-kv-band">
        <span class="fss-kv-band-left">
          <span>代理行为</span>
        </span>
        <span class="fss-kv-band-right">
          <span class="fss-badge fss-badge--muted">需点击底部「保存&amp;应用」生效</span>
        </span>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="开启 IPv6 代理" hint-key="addons_proxy_ipv6" /></div>
        <div class="fss-kv-val">
          <label class="fss-kv-check">
            <input v-model="behavior.proxyIpv6" type="checkbox" @change="recomputeDirty" />
            <span>开启</span>
          </label>
        </div>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="本机代理" hint-key="addons_router_proxy" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl fss-dl-src-ctrl">
            <label class="fss-kv-check">
              <input v-model="behavior.routerProxy" type="checkbox" @change="recomputeDirty" />
              <span>开启</span>
            </label>
            <button
              type="button"
              class="fss-form-btn"
              @click="routerProxyModalOpen = true"
            >
              <FssIcon name="globe" size="xs" />
              <span>配置域名</span>
            </button>
            <span class="fss-dl-src-summary">{{ routerProxySummary }}</span>
          </div>
        </div>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="本机 SOCKS5" hint-key="addons_local_socks" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl fss-dl-src-ctrl">
            <button
              type="button"
              class="fss-form-btn"
              @click="localSocksModalOpen = true"
            >
              <FssIcon name="server" size="xs" />
              <span>{{ localSocks.enabled ? '配置服务' : '配置开启' }}</span>
            </button>
            <span class="fss-dl-src-summary">{{ localSocksSummary }}</span>
          </div>
        </div>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="域名覆写" hint-key="addons_sniff_override" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl fss-dl-src-ctrl">
            <label class="fss-kv-check">
              <input v-model="behavior.sniffOverride" type="checkbox" @change="recomputeDirty" />
              <span>开启（推荐）</span>
            </label>
            <button
              type="button"
              class="fss-form-btn"
              @click="sniffExcludeModalOpen = true"
            >
              <FssIcon name="shield" size="xs" />
              <span>排除域名</span>
            </button>
            <span class="fss-dl-src-summary">{{ sniffOverrideSummary }}</span>
          </div>
        </div>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="节点域名仅解析 IPv4" hint-key="addons_node_ipv4_only" /></div>
        <div class="fss-kv-val">
          <label class="fss-kv-check">
            <input v-model="behavior.nodeIpv4Only" type="checkbox" @change="recomputeDirty" />
            <span>开启</span>
          </label>
        </div>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="New Bing 模式" hint-key="addons_proxy_newb" /></div>
        <div class="fss-kv-val">
          <label class="fss-kv-check">
            <input v-model="behavior.proxyNewb" type="checkbox" @change="recomputeDirty" />
            <span>开启</span>
          </label>
        </div>
      </div>

      <!-- Band 5: Startup Checks -->
      <div class="fss-kv-band">
        <span class="fss-kv-band-left">
          <span>插件开启时启动检测</span>
        </span>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="启动时代理通道检测" hint-key="addons_proxy_probe_mode" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <select
              v-model="behavior.proxyProbeMode"
              class="fss-select fss-ctrl-auto"
              aria-label="启动时代理通道检测"
              @change="recomputeDirty"
            >
              <option v-for="opt in PROXY_PROBE_MODE_OPTIONS" :key="opt.value" :value="opt.value">{{ opt.label }}</option>
            </select>
          </div>
        </div>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="跳过网络可用性检测" hint-key="addons_nonetcheck" /></div>
        <div class="fss-kv-val">
          <label class="fss-kv-check">
            <input v-model="behavior.noNetCheck" type="checkbox" @change="recomputeDirty" />
            <span>开启</span>
          </label>
        </div>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="跳过国内出口 IP 检测" hint-key="addons_nochnipcheck" /></div>
        <div class="fss-kv-val">
          <label class="fss-kv-check">
            <input v-model="behavior.noChnIpCheck" type="checkbox" @change="recomputeDirty" />
            <span>开启（推荐）</span>
          </label>
        </div>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="跳过代理出口 IP 检测" hint-key="addons_nofrnipcheck" /></div>
        <div class="fss-kv-val">
          <label class="fss-kv-check">
            <input v-model="behavior.noFrnIpCheck" type="checkbox" @change="recomputeDirty" />
            <span>开启</span>
          </label>
        </div>
      </div>

      <!-- Integrated Save Footer (consistent with AccountSettingsApp & DnsSettingsApp) -->
      <footer class="fss-kv-foot" :class="{ 'is-dirty': dirty }">
        <div class="fss-addons-save-info">
          <span v-if="dirty" class="fss-badge fss-badge--warn">代理行为或启动检测有未保存的更改</span>
          <span v-else>代理行为与启动检测修改后请点击保存&amp;应用。</span>
        </div>
        <div class="fss-addons-save-ops">
          <button v-if="dirty" type="button" class="fss-btn fss-btn--sm" :disabled="applying" @click="resetBehavior">还原修改</button>
          <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" :disabled="applying" @click="handleApplyBehavior">
            {{ applying ? '应用中…' : '保存&应用' }}
          </button>
        </div>
      </footer>
      </template>
    </section>

    <RouterProxyModal
      :open="routerProxyModalOpen"
      :skin="skin"
      :bridge="bridge"
      :router-proxy-enabled="behavior.routerProxy"
      :main-mode="currentMode"
      @close="routerProxyModalOpen = false"
      @saved="onRouterProxyDomainsSaved"
    />

    <SniffExcludeModal
      :open="sniffExcludeModalOpen"
      :skin="skin"
      :bridge="bridge"
      :sniff-override-enabled="behavior.sniffOverride"
      :saved-sniff-override="savedSniffOverride"
      :plugin-enabled="shellState.enabled"
      @close="sniffExcludeModalOpen = false"
      @saved="onSniffExcludeSaved"
    />

    <LocalSocksModal
      :open="localSocksModalOpen"
      :skin="skin"
      :bridge="bridge"
      :plugin-enabled="shellState.enabled"
      @close="localSocksModalOpen = false"
      @saved="onLocalSocksSaved"
    />
  </div>
</template>

<style scoped>
.fss-addons-page {
  display: flex;
  flex-direction: column;
  gap: 10px;
  padding: 0;
  border: none;
  background: transparent;
}

.fss-inline-notice {
  padding: 8px 12px;
  border-radius: var(--fss-radius-sm);
  font-size: 12px;
  border: 1px solid var(--fss-border);
}
.fss-inline-notice.is-success { background: var(--fss-direct-soft); border-color: var(--fss-direct-border); color: var(--fss-direct-text); }
.fss-inline-notice.is-warn { background: var(--fss-warn-soft); border-color: var(--fss-warn-border); color: var(--fss-warn-text); }
.fss-inline-notice.is-error { background: var(--fss-block-soft); border-color: var(--fss-block-border); color: var(--fss-block-text); }
.fss-inline-notice.is-info { background: var(--fss-proxy-soft); border-color: var(--fss-proxy-border); color: var(--fss-proxy-text); }

/* Restore Dropzone (inline with 28px form controls) */
.fss-restore-ctrl {
  gap: 7px;
}
.fss-drop-compact {
  flex: 0 1 300px;
  min-width: 220px;
  max-width: 100%;
  min-height: 28px;
  padding: 3px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px dashed var(--fss-border-strong);
  background: var(--fss-input-bg);
  color: var(--fss-text-2);
  font-size: 12px;
  display: inline-flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px;
  cursor: pointer;
  transition: border-color 0.15s ease, background 0.15s ease;
}
.fss-drop-compact:hover,
.fss-drop-compact.is-dragging {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
}
.fss-drop-compact.is-selected {
  flex: 0 1 auto;
  border-style: solid;
  border-color: var(--fss-direct-border);
}
.fss-drop-placeholder {
  color: var(--fss-text-2);
  opacity: 0.85;
}
.fss-drop-name {
  color: var(--fss-text);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  max-width: 220px;
}
.fss-drop-size {
  font-size: 11px;
  color: var(--fss-text-3);
}

.fss-danger-confirm-txt {
  font-size: 12px;
  color: var(--fss-block-text);
  font-weight: 500;
}

.fss-dl-src-ctrl {
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
}
.fss-dl-src-summary {
  font-size: 12px;
  color: var(--fss-text-2);
}

/* Reboot Schedule Inline Controls */
.fss-sched-controls {
  gap: 6px;
}
.fss-sched-sel {
  width: auto;
  field-sizing: content;
  min-width: 64px;
  max-width: 100%;
  padding-right: 26px;
}
.fss-sched-custom {
  width: 132px;
  max-width: 100%;
}
.fss-unit-txt {
  font-size: 12px;
  color: var(--fss-text-2);
}
.fss-sched-preview {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
  margin-top: 2px;
  font-size: 11.5px;
  color: var(--fss-text-3);
}
.fss-sched-preview.is-err {
  color: var(--fss-warn-text);
}
.fss-sched-preview code {
  padding: 1px 6px;
  border-radius: 3px;
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
  color: var(--fss-brand-text);
}

/* Checkboxes (matching DnsSettingsApp & NodeProtocolForm) */
.fss-kv-check {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  min-height: 26px;
  font-size: 12.5px;
  color: var(--fss-text);
  cursor: pointer;
  user-select: none;
}
.fss-kv-check input {
  margin: 0;
  flex: none;
}

.fss-addons-save-info {
  font-size: 12px;
  color: var(--fss-text-2);
}
.fss-addons-save-ops {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  margin-left: auto;
}

@container fss-root (max-width: 580px) {
  .fss-drop-compact {
    flex: 1 1 100%;
    min-width: 0;
  }
}
@media (max-width: 580px) {
  .fss-drop-compact {
    flex: 1 1 100%;
    min-width: 0;
  }
}
</style>
