<script setup>
import { computed, onBeforeUnmount, onMounted, provide, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import HintLabel from './HintLabel.vue';
import { useShuntStore } from '../shared/useShuntStore.js';
import {
  REBOOT_INTER_MIN_OPTIONS,
  REBOOT_INTER_PRE_OPTIONS,
  REBOOT_MODE_OPTIONS,
  REBOOT_WEEK_OPTIONS,
  buildRebootSchedulePreview,
  formatRuleBytes,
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

const enabled = ref(false);
const notice = ref({ tone: '', text: '' });
let noticeTimer = null;

// Card 1: Backup & Restore
const backupFile = ref(null);
const backupFileRef = ref(null);
const backupDragging = ref(false);
const backupBusy = ref(false);
const exportBusy = ref(''); // '' | 'json' | 'legacy' | 'pack'
const confirmReset = ref(false);

// Card 2: Reboot Cron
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

// Card 3: Node List & UI Preferences (instant DBus save)
const uiPrefs = ref({
  row: '15',
  nodeCards: true,
  defaultNodesTab: false,
  hideServer: false,
});
const prefSavedTag = ref('');
let prefTagTimer = null;

// Card 4: Proxy Behavior & Startup Checks (saved via Save & Apply)
const behavior = ref({
  proxyIpv6: false,
  nodeIpv4Only: false,
  proxyNewb: true,
  noNetCheck: true,
  noChnIpCheck: true,
  noFrnIpCheck: false,
});
const dirty = ref(false);
const applying = ref(false);
let baselineJson = '';

const ROW_OPTIONS = Array.from({ length: 50 }, (_, i) => String(i + 1));
const DAY_OPTIONS = Array.from({ length: 31 }, (_, i) => String(i + 1));
const INTER_HOUR_OPTIONS = Array.from({ length: 12 }, (_, i) => String(i + 1));
const INTER_DAY_OPTIONS = Array.from({ length: 30 }, (_, i) => String(i + 1));
const HOUR_OPTIONS = Array.from({ length: 24 }, (_, i) => String(i));
const MIN_OPTIONS = Array.from({ length: 60 }, (_, i) => String(i));

function flashNotice(tone, text) {
  if (noticeTimer) clearTimeout(noticeTimer);
  notice.value = { tone, text };
  if (text) noticeTimer = setTimeout(() => { notice.value = { tone: '', text: '' }; }, 4200);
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
  enabled.value = Boolean(snap.enabled);
  if (snap.uiPrefs) {
    uiPrefs.value = {
      row: String(snap.uiPrefs.row || '15'),
      nodeCards: snap.uiPrefs.nodeCards !== false,
      defaultNodesTab: Boolean(snap.uiPrefs.defaultNodesTab),
      hideServer: Boolean(snap.uiPrefs.hideServer),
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
  if (!force && dirty.value) return;
  if (snap.behavior) {
    behavior.value = {
      proxyIpv6: Boolean(snap.behavior.proxyIpv6),
      nodeIpv4Only: Boolean(snap.behavior.nodeIpv4Only),
      proxyNewb: snap.behavior.proxyNewb !== false,
      noNetCheck: snap.behavior.noNetCheck !== false,
      noChnIpCheck: snap.behavior.noChnIpCheck !== false,
      noFrnIpCheck: Boolean(snap.behavior.noFrnIpCheck),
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
async function handleUiPrefChange(key, value) {
  const dbusMap = {
    row: ['ss_basic_row', String(value || '15')],
    nodeCards: ['ss_basic_node_cards', value ? '1' : '0'],
    defaultNodesTab: ['ss_basic_tablet', value ? '1' : '0'],
    hideServer: ['ss_basic_noserver', value ? '1' : '0'],
  };
  const pair = dbusMap[key];
  if (!pair) return;
  try {
    const res = await pagesHost.value?.saveAddonsUiPref?.(pair[0], pair[1]);
    if (res?.ok === false) {
      flashNotice('error', res.message || '保存界面偏好失败');
    } else {
      flashPrefSaved('已即时保存');
    }
  } catch (e) {
    flashNotice('error', e?.message || '保存界面偏好异常');
  }
}

// ---------- Proxy Behavior & Startup Checks ----------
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
    <!-- Topbar -->
    <header class="fss-topbar">
      <div class="fss-topbar-left">
        <div class="fss-topbar-title">
          <h2 class="fss-title-text">附加功能</h2>
          <span class="fss-status-pill" :class="enabled ? 'is-direct' : ''">
            <span class="fss-status-dot" />
            <span>{{ enabled ? '服务已开启' : '服务未开启' }}</span>
          </span>
          <span v-if="behavior.proxyIpv6" class="fss-badge fss-badge--proxy">IPv6 代理开启</span>
          <span v-if="reboot.mode !== '0'" class="fss-badge fss-badge--brand">定时重启已启用</span>
        </div>
        <div class="fss-topbar-meta">管理配置备份与恢复、插件定时重启、节点列表偏好与代理运行行为</div>
      </div>
    </header>

    <div v-if="notice.text" class="fss-inline-notice" :class="`is-${notice.tone || 'info'}`" role="status">
      {{ notice.text }}
    </div>

    <!-- Card 1: Backup / Restore / Pack / Reset -->
    <section class="fss-page-card">
      <div class="fss-card-head">
        <div class="fss-card-title">
          <FssIcon name="package" size="sm" />
          <strong><HintLabel text="备份、恢复与离线打包" hint-key="addons_backup" /></strong>
        </div>
        <span class="fss-badge fss-badge--muted">支持新版 JSON &amp; 旧版 .sh</span>
      </div>

      <div class="fss-export-grid">
        <button
          type="button"
          class="fss-action-tile is-primary-accent"
          :disabled="Boolean(exportBusy)"
          @click="handleExport('json')"
        >
          <div class="fss-action-tile-top">
            <span class="fss-action-tile-ico"><FssIcon name="download" size="sm" /></span>
            <strong>导出新版本 JSON 配置</strong>
            <span class="fss-badge fss-badge--proxy">推荐</span>
          </div>
          <p>原生完整导出 3.6.12+ 节点、高级分流、节点分组、DNS 与黑白名单设置。</p>
        </button>

        <button
          type="button"
          class="fss-action-tile"
          :disabled="Boolean(exportBusy)"
          @click="handleExport('legacy')"
        >
          <div class="fss-action-tile-top">
            <span class="fss-action-tile-ico"><FssIcon name="file" size="sm" /></span>
            <strong>导出旧版兼容配置</strong>
            <span class="fss-badge fss-badge--muted">.sh</span>
          </div>
          <p>生成旧版脚本格式备份文件，适用于需要回退旧版本 fancyss 时恢复。</p>
        </button>

        <button
          type="button"
          class="fss-action-tile"
          :disabled="Boolean(exportBusy)"
          @click="handleExport('pack')"
        >
          <div class="fss-action-tile-top">
            <span class="fss-action-tile-ico"><FssIcon name="package" size="sm" /></span>
            <strong>打包插件离线安装包</strong>
            <span class="fss-badge fss-badge--muted">.tar.gz</span>
          </div>
          <p>打包路由器内已安装的插件本体（不含私人节点与分流档案），方便离线重装。</p>
        </button>
      </div>

      <!-- Restore Upload Zone -->
      <div class="fss-restore-box">
        <div class="fss-restore-head">
          <span class="fss-restore-lbl"><FssIcon name="upload" size="xs" /><span>恢复 fancyss 配置</span></span>
          <span class="fss-restore-hint">支持拖入或选择 .json（新版原生）或 .sh（旧版兼容）备份文件</span>
        </div>

        <div class="fss-restore-row">
          <div
            class="fss-drop-compact"
            :class="{ 'is-dragging': backupDragging, 'is-selected': Boolean(backupFileInfo?.ok) }"
            @click="backupFileRef?.click()"
            @dragover.prevent="backupDragging = true"
            @dragleave.prevent="backupDragging = false"
            @drop.prevent="handleDropBackup"
          >
            <FssIcon :name="backupFileInfo?.ok ? 'file' : 'upload'" size="sm" />
            <template v-if="backupFileInfo?.ok">
              <strong class="fss-mono fss-drop-name">{{ backupFileInfo.name }}</strong>
              <span class="fss-badge fss-badge--direct">{{ backupFileInfo.label }}</span>
              <span class="fss-drop-size">{{ backupFileInfo.size }}</span>
            </template>
            <template v-else>
              <span>点击选择或拖拽备份文件到此处（.json / .sh）</span>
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
            class="fss-btn fss-btn--primary fss-btn--sm"
            :disabled="!backupFileInfo?.ok || backupBusy"
            @click="handleRestoreBackup"
          >
            <FssIcon name="upload" size="xs" />
            <span>{{ backupBusy ? '上传恢复中…' : '恢复配置' }}</span>
          </button>
        </div>
      </div>

      <!-- Danger Strip: Reset Config -->
      <div class="fss-danger-strip">
        <span class="fss-danger-lbl">危险操作：</span>
        <template v-if="confirmReset">
          <span class="fss-danger-confirm-txt">确认清空全部节点、分流与插件配置？（不可撤销，建议先导出备份）</span>
          <button type="button" class="fss-btn fss-btn--xs fss-btn--danger" @click="handleConfirmReset">确认清空</button>
          <button type="button" class="fss-btn fss-btn--xs" @click="confirmReset = false">取消</button>
        </template>
        <button
          v-else
          type="button"
          class="fss-btn fss-btn--xs fss-btn--danger"
          @click="confirmReset = true"
        >
          <FssIcon name="trash" size="xs" />
          <span>清空配置</span>
        </button>
      </div>
    </section>

    <!-- Card 2: Reboot Cron Schedule -->
    <section class="fss-page-card">
      <div class="fss-card-head">
        <div class="fss-card-title">
          <FssIcon name="clock" size="sm" />
          <strong><HintLabel text="插件定时重启设定" hint-key="addons_reboot" /></strong>
        </div>
        <span class="fss-badge" :class="reboot.mode === '0' ? 'fss-badge--muted' : 'fss-badge--direct'">
          {{ reboot.mode === '0' ? '已关闭' : '定时开启' }}
        </span>
      </div>

      <div class="fss-sched-box">
        <div class="fss-sched-controls">
          <select v-model="reboot.mode" class="fss-select fss-w-auto">
            <option v-for="o in REBOOT_MODE_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
          </select>

          <select v-if="showRebootWeek" v-model="reboot.week" class="fss-select fss-w-auto">
            <option v-for="w in REBOOT_WEEK_OPTIONS" :key="w.value" :value="w.value">{{ w.label }}</option>
          </select>

          <select v-if="showRebootDay" v-model="reboot.day" class="fss-select fss-w-auto">
            <option v-for="d in DAY_OPTIONS" :key="d" :value="d">{{ d }} 日</option>
          </select>

          <template v-if="showRebootInter">
            <select v-if="showRebootInterMin" v-model="reboot.interMin" class="fss-select fss-w-auto">
              <option v-for="m in REBOOT_INTER_MIN_OPTIONS" :key="m" :value="m">{{ m }}</option>
            </select>
            <select v-if="showRebootInterHour" v-model="reboot.interHour" class="fss-select fss-w-auto">
              <option v-for="h in INTER_HOUR_OPTIONS" :key="h" :value="h">{{ h }}</option>
            </select>
            <select v-if="showRebootInterDay" v-model="reboot.interDay" class="fss-select fss-w-auto">
              <option v-for="d in INTER_DAY_OPTIONS" :key="d" :value="d">{{ d }}</option>
            </select>
            <select v-model="reboot.interPre" class="fss-select fss-w-auto">
              <option v-for="u in REBOOT_INTER_PRE_OPTIONS" :key="u.value" :value="u.value">{{ u.label }}</option>
            </select>
          </template>

          <template v-if="showRebootCustom">
            <input
              v-model="reboot.custom"
              type="text"
              class="fss-input fss-mono"
              style="width: 140px;"
              placeholder="8,10,15"
              autocomplete="off"
              data-1p-ignore="true"
              data-lpignore="true"
            />
            <span class="fss-unit-txt">点</span>
          </template>

          <select v-if="showRebootHour" v-model="reboot.hour" class="fss-select fss-w-auto">
            <option v-for="h in HOUR_OPTIONS" :key="h" :value="h">{{ h.padStart(2, '0') }} 时</option>
          </select>

          <select v-if="showRebootMin" v-model="reboot.min" class="fss-select fss-w-auto">
            <option v-for="m in MIN_OPTIONS" :key="m" :value="m">{{ m.padStart(2, '0') }} 分</option>
          </select>

          <button
            type="button"
            class="fss-btn fss-btn--primary fss-btn--sm"
            :disabled="rebootSaving || !rebootPreview.valid"
            @click="handleSaveRebootCron"
          >
            <FssIcon name="check" size="xs" />
            <span>{{ rebootSaving ? '保存中…' : '保存定时设置' }}</span>
          </button>
        </div>

        <div class="fss-sched-preview" :class="{ 'is-err': !rebootPreview.valid }">
          <span v-if="!rebootPreview.valid">⚠️ {{ rebootPreview.error }}</span>
          <template v-else>
            <span>{{ rebootPreview.text }}</span>
            <code v-if="rebootPreview.cron" class="fss-mono">{{ rebootPreview.cron }}</code>
          </template>
        </div>
      </div>
    </section>

    <!-- Card 3: Node List & UI Preferences (Instant Save) -->
    <section class="fss-page-card">
      <div class="fss-card-head">
        <div class="fss-card-title">
          <FssIcon name="grid" size="sm" />
          <strong>节点列表与界面偏好</strong>
        </div>
        <span class="fss-badge" :class="prefSavedTag ? 'fss-badge--direct' : 'fss-badge--muted'">
          {{ prefSavedTag || '修改即时保存 · 无需重启' }}
        </span>
      </div>

      <div class="fss-pref-grid">
        <label class="fss-toggle-tile">
          <input
            v-model="uiPrefs.nodeCards"
            type="checkbox"
            @change="handleUiPrefChange('nodeCards', uiPrefs.nodeCards)"
          />
          <div>
            <strong>节点管理使用卡片视图</strong>
            <span>默认以多列卡片网格展示节点；关闭则默认切换为紧凑表格视图</span>
          </div>
        </label>

        <label class="fss-toggle-tile">
          <input
            v-model="uiPrefs.defaultNodesTab"
            type="checkbox"
            @change="handleUiPrefChange('defaultNodesTab', uiPrefs.defaultNodesTab)"
          />
          <div>
            <strong>节点管理设为默认标签页</strong>
            <span>每次进入插件页面时直接定位到「节点管理」而非帐号设置 / 高级分流</span>
          </div>
        </label>

        <label class="fss-toggle-tile">
          <input
            v-model="uiPrefs.hideServer"
            type="checkbox"
            @change="handleUiPrefChange('hideServer', uiPrefs.hideServer)"
          />
          <div>
            <strong>节点管理隐藏服务器地址</strong>
            <span>在节点列表视图中隐藏节点域名与端口，适合截图或公共演示防泄露</span>
          </div>
        </label>

        <div class="fss-pref-row-box">
          <div>
            <strong>节点列表最大显示行数</strong>
            <span>用于兼容旧版节点表高度偏好（1–50 行）</span>
          </div>
          <select
            v-model="uiPrefs.row"
            class="fss-select fss-w-auto"
            @change="handleUiPrefChange('row', uiPrefs.row)"
          >
            <option v-for="r in ROW_OPTIONS" :key="r" :value="r">{{ r }} 行</option>
          </select>
        </div>
      </div>
    </section>

    <!-- Card 4: Proxy Behavior & Startup Checks -->
    <section class="fss-page-card">
      <div class="fss-card-head">
        <div class="fss-card-title">
          <FssIcon name="sliders" size="sm" />
          <strong>代理行为与启动检测</strong>
        </div>
        <span class="fss-badge fss-badge--muted">需点击底部「保存&amp;应用」生效</span>
      </div>

      <div class="fss-group-sub">代理行为</div>
      <div class="fss-toggles-grid">
        <label class="fss-toggle-tile">
          <input v-model="behavior.proxyIpv6" type="checkbox" @change="recomputeDirty" />
          <div>
            <strong><HintLabel text="开启 IPv6 代理" hint-key="addons_proxy_ipv6" /></strong>
            <span>接管局域网匹配规则的 IPv6 透明代理，并自动放行代理域名 AAAA 解析</span>
          </div>
        </label>

        <label class="fss-toggle-tile">
          <input v-model="behavior.nodeIpv4Only" type="checkbox" @change="recomputeDirty" />
          <div>
            <strong><HintLabel text="节点域名仅解析 IPv4" hint-key="addons_node_ipv4_only" /></strong>
            <span>过滤代理服务器域名 AAAA 记录，强制核心仅通过 IPv4 连接落地节点</span>
          </div>
        </label>

        <label class="fss-toggle-tile">
          <input v-model="behavior.proxyNewb" type="checkbox" @change="recomputeDirty" />
          <div>
            <strong><HintLabel text="New Bing 模式" hint-key="addons_proxy_newb" /></strong>
            <span>访问 bing.com 走代理通道，避免自动跳转至 cn.bing.com</span>
          </div>
        </label>
      </div>

      <div v-if="behavior.proxyIpv6" class="fss-ipv6-tip">
        <FssIcon name="sparkles" size="xs" />
        <span>已勾选 IPv6 代理：保存应用后，DNS 设定中的「过滤代理 AAAA」将自动关闭以放行 IPv6 解析，状态栏同步展示国外 IPv4 / IPv6。</span>
      </div>

      <div class="fss-group-sub" style="margin-top: 4px;">插件开启时启动检测</div>
      <div class="fss-toggles-grid">
        <label class="fss-toggle-tile">
          <input v-model="behavior.noNetCheck" type="checkbox" @change="recomputeDirty" />
          <div>
            <strong><HintLabel text="跳过网络可用性检测" hint-key="addons_nonetcheck" /></strong>
            <span>网络稳定时可跳过启动前的基础连通检测以加快启动</span>
          </div>
        </label>

        <label class="fss-toggle-tile">
          <input v-model="behavior.noChnIpCheck" type="checkbox" @change="recomputeDirty" />
          <div>
            <strong><HintLabel text="跳过国内出口 IP 检测" hint-key="addons_nochnipcheck" /></strong>
            <span>仅用于日志诊断提示，勾选可省去启动初期国内出口查询</span>
          </div>
        </label>

        <label class="fss-toggle-tile">
          <input v-model="behavior.noFrnIpCheck" type="checkbox" @change="recomputeDirty" />
          <div>
            <strong><HintLabel text="跳过代理出口 IP 检测" hint-key="addons_nofrnipcheck" /></strong>
            <span>启动后期通过代理探测海外出口 IP，建议取消勾选以验证节点连通</span>
          </div>
        </label>
      </div>
    </section>

    <!-- Sticky Bottom Save Bar -->
    <footer class="fss-acc-savebar" :class="{ 'is-dirty': dirty }">
      <div class="fss-savebar-left">
        <span v-if="dirty" class="fss-badge fss-badge--warn">代理行为或启动检测有未保存的更改</span>
        <span v-else class="fss-savebar-hint">备份导出、定时重启与界面偏好已独立生效；代理行为开关点右侧保存应用</span>
      </div>
      <div class="fss-savebar-right">
        <button v-if="dirty" type="button" class="fss-btn fss-btn--sm" :disabled="applying" @click="resetBehavior">还原修改</button>
        <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" :disabled="applying" @click="handleApplyBehavior">
          <FssIcon name="check" size="xs" />
          <span>{{ applying ? '应用中…' : '保存&amp;应用' }}</span>
        </button>
      </div>
    </footer>
  </div>
</template>

<style scoped>
.fss-addons-page {
  display: flex;
  flex-direction: column;
  gap: 10px;
  padding: 10px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-panel-border);
  background: var(--fss-panel-bg);
}
.fss-page-card {
  padding: 12px 14px;
  border-radius: var(--fss-radius);
  background: var(--fss-surface);
  border: 1px solid var(--fss-border);
  display: flex;
  flex-direction: column;
  gap: 10px;
}
.fss-card-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 8px;
}
.fss-card-title {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  font-size: 13.5px;
  color: var(--fss-text);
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

/* Export / Pack Tiles */
.fss-export-grid {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 8px;
}
@container fss-root (max-width: 600px) {
  .fss-export-grid { grid-template-columns: 1fr; }
}
.fss-action-tile {
  text-align: left;
  padding: 10px 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text);
  cursor: pointer;
  display: flex;
  flex-direction: column;
  gap: 5px;
  transition: border-color 0.15s ease, background 0.15s ease;
}
.fss-action-tile:hover:not(:disabled) {
  border-color: var(--fss-brand-border);
  background: var(--fss-surface-hover);
}
.fss-action-tile.is-primary-accent {
  border-color: var(--fss-proxy-border);
}
.fss-action-tile:disabled { opacity: 0.52; cursor: not-allowed; }
.fss-action-tile-top {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px;
  font-size: 12.5px;
}
.fss-action-tile-ico {
  color: var(--fss-brand-text);
  display: inline-flex;
  align-items: center;
}
.fss-action-tile p {
  margin: 0;
  font-size: 11px;
  line-height: 1.45;
  color: var(--fss-text-3);
}

/* Restore Box */
.fss-restore-box {
  padding: 10px 11px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
  display: flex;
  flex-direction: column;
  gap: 8px;
}
.fss-restore-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 6px;
}
.fss-restore-lbl {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 12px;
  font-weight: 600;
  color: var(--fss-text);
}
.fss-restore-hint {
  font-size: 11px;
  color: var(--fss-text-3);
}
.fss-restore-row {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 7px;
}
.fss-drop-compact {
  flex: 1 1 220px;
  min-width: 0;
  min-height: 34px;
  padding: 6px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px dashed var(--fss-border-strong);
  background: var(--fss-input-bg);
  color: var(--fss-text-2);
  font-size: 12px;
  display: flex;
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
  border-style: solid;
  border-color: var(--fss-direct-border);
}
.fss-drop-name {
  color: var(--fss-text);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  max-width: 240px;
}
.fss-drop-size {
  font-size: 11px;
  color: var(--fss-text-3);
}

.fss-danger-strip {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 8px;
  padding-top: 9px;
  border-top: 1px solid var(--fss-border);
}
.fss-danger-lbl { font-size: 12px; color: var(--fss-text-3); }
.fss-danger-confirm-txt { font-size: 11.5px; color: var(--fss-block-text); font-weight: 500; }

/* Reboot Schedule */
.fss-sched-box {
  padding: 10px 11px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
  display: flex;
  flex-direction: column;
  gap: 7px;
}
.fss-sched-controls {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
}
.fss-w-auto { width: auto; min-width: 72px; }
.fss-unit-txt { font-size: 12px; color: var(--fss-text-2); }
.fss-sched-preview {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
  font-size: 11.5px;
  color: var(--fss-text-3);
}
.fss-sched-preview.is-err { color: var(--fss-warn-text); }
.fss-sched-preview code {
  padding: 1px 6px;
  border-radius: 3px;
  background: var(--fss-surface);
  border: 1px solid var(--fss-border);
  color: var(--fss-brand-text);
}

/* Preferences & Toggles */
.fss-pref-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 8px;
}
@container fss-root (max-width: 560px) {
  .fss-pref-grid { grid-template-columns: 1fr; }
}
.fss-pref-row-box {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 9px 10px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
}
.fss-pref-row-box strong { display: block; font-size: 12px; color: var(--fss-text); }
.fss-pref-row-box span { display: block; font-size: 11px; color: var(--fss-text-3); margin-top: 2px; line-height: 1.4; }

.fss-group-sub {
  font-size: 12px;
  font-weight: 600;
  color: var(--fss-text-2);
  padding-left: 8px;
  border-left: 3px solid var(--fss-brand);
}
.fss-toggles-grid {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 8px;
}
@container fss-root (max-width: 620px) {
  .fss-toggles-grid { grid-template-columns: 1fr; }
}
.fss-toggle-tile {
  display: flex;
  align-items: flex-start;
  gap: 8px;
  padding: 9px 10px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
  cursor: pointer;
  transition: border-color 0.14s ease;
}
.fss-toggle-tile:hover { border-color: var(--fss-border-strong); }
.fss-toggle-tile input { margin-top: 2px; flex: none; }
.fss-toggle-tile strong { display: block; font-size: 12px; color: var(--fss-text); }
.fss-toggle-tile span { display: block; font-size: 11px; color: var(--fss-text-3); margin-top: 2px; line-height: 1.4; }

.fss-ipv6-tip {
  display: flex;
  align-items: center;
  gap: 6px;
  padding: 7px 10px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-proxy-soft);
  border: 1px solid var(--fss-proxy-border);
  color: var(--fss-proxy-text);
  font-size: 11.5px;
  line-height: 1.45;
}

.fss-acc-savebar {
  position: sticky;
  bottom: 8px;
  z-index: 30;
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 8px;
  padding: 10px 14px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border-strong);
  background: var(--fss-modal-bg);
  box-shadow: var(--fss-shadow);
}
.fss-acc-savebar.is-dirty { border-color: var(--fss-warn-border); }
.fss-savebar-hint { font-size: 12px; color: var(--fss-text-3); }
.fss-savebar-right { display: flex; align-items: center; gap: 8px; margin-left: auto; }
</style>
