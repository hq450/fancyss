<script setup>
import { ref, computed, watch, provide, onMounted, onBeforeUnmount } from 'vue';
import GroupEditorModal from './GroupEditorModal.vue';
import HintLabel from './HintLabel.vue';
import {
  DEFAULT_GROUP_PROBE,
  MODE_LABELS,
  cloneNodeGroup,
  createNodeGroup,
  evaluateGroupMembers,
  formatLatency,
  getGroupStrategyInfo,
  getMainTarget,
  groupUsageReferences,
  uid,
} from '../shunt/schema.js';
import { parseClashProxyGroups } from '../shunt/clash-import.js';
import { useShuntStore } from '../shared/useShuntStore.js';

const props = defineProps({
  bridge: { type: Object, default: null },
  productionGuard: { type: Boolean, default: false },
});

const store = useShuntStore(props.bridge, props.productionGuard);
const {
  skin,
  mainMode,
  displayNodes,
  displayCurrentNode,
  catalogReady,
  capabilities,
  limits,
  profiles,
  nodeGroups,
  mainTarget,
  observatory,
  legacyFailover,
  runtimeState,
  loadState,
  loadErrorMsg,
  diagnosticRaw,
  saving,
  planning,
  probing,
  lastProbedAt,
  overridingGroupId,
  unresolved,
  isShuntMode,
  isReadOnlyBlocked,
  livePlan,
  dirty,
  draftPending,
  headerStatusChip,
  statusBanner,
  undoState,
  applyFeedback,
  reloadFromBridge,
  ensureCatalogReady,
  showBanner,
  pushUndo,
  markDirty,
  handleDirectApply,
  handleSaveDraft,
  discardDraft,
  checkApplyStatus,
  overrideGroup,
  probeGroups,
  downloadDiagnosticJson,
  pendingGroupDraft,
  consumePendingGroupDraft,
  openHintModal,
} = store;

provide('fssSkin', skin);
provide('fssOpenHint', openHintModal);

const groupModal = ref({ open: false, group: null });
const clashModal = ref({ open: false, raw: '', parsed: null, selected: new Set(), error: '' });
const showToolsFooter = ref(false);
const recentlyRefreshed = ref(false);
let refreshFlashTimer = 0;

watch(lastProbedAt, (v) => {
  if (!v) return;
  recentlyRefreshed.value = true;
  if (refreshFlashTimer) clearTimeout(refreshFlashTimer);
  refreshFlashTimer = setTimeout(() => {
    recentlyRefreshed.value = false;
    refreshFlashTimer = 0;
  }, 750);
});
const statusInterval = ref(props.bridge?.getStatusInterval?.() || '2');
const INTERVAL_OPTIONS = [
  { value: '1', label: '2s - 3s' },
  { value: '2', label: '4s - 7s (默认)' },
  { value: '3', label: '8s - 15s' },
  { value: '4', label: '16s - 31s' },
  { value: '5', label: '32s - 63s' },
];

let detach = null;
onMounted(() => {
  detach = store.attach();
  if (!catalogReady.value) ensureCatalogReady();
});
onBeforeUnmount(() => {
  if (refreshFlashTimer) { clearTimeout(refreshFlashTimer); refreshFlashTimer = 0; }
  if (detach) detach();
});

watch(
  pendingGroupDraft,
  async (draft) => {
    if (!draft) return;
    const consumed = consumePendingGroupDraft();
    if (!consumed) return;
    if (!catalogReady.value) await ensureCatalogReady();
    groupModal.value = { open: true, group: consumed };
  },
  { immediate: true }
);

async function openClashImportModal() {
  if (!catalogReady.value) await ensureCatalogReady();
  clashModal.value = { open: true, raw: '', parsed: null, selected: new Set(), error: '' };
}

function parseClashImportText() {
  clashModal.value.error = '';
  const raw = clashModal.value.raw || '';
  if (!raw.trim()) {
    clashModal.value.parsed = null;
    clashModal.value.error = '请粘贴 Clash YAML 中的 proxy-groups: 片段。';
    return;
  }
  const res = parseClashProxyGroups(raw, displayNodes.value, {
    capabilities: capabilities.value,
    limits: limits.value,
  });
  clashModal.value.parsed = res;
  const sel = new Set();
  res.groups.forEach((item, idx) => {
    if (!item.regexError) sel.add(idx);
  });
  clashModal.value.selected = sel;
  if (!res.groups.length) {
    clashModal.value.error = res.skipped.length
      ? `未找到可导入的 Clash 分组（跳过 ${res.skipped.length} 项）。`
      : '未能解析出 proxy-groups 条目，请确认粘贴格式。';
  }
}

function toggleClashImportRow(idx) {
  const next = new Set(clashModal.value.selected);
  if (next.has(idx)) next.delete(idx);
  else next.add(idx);
  clashModal.value.selected = next;
}

function confirmClashImport() {
  const res = clashModal.value.parsed;
  if (!res || !clashModal.value.selected.size) return;
  const list = ensureGroupList();
  const maxGroups = Number(limits.value?.maxGroups || 16);
  const remaining = Math.max(0, maxGroups - list.length);
  if (remaining <= 0) {
    clashModal.value.error = `节点分组数量已达上限（${maxGroups} 组），请先删除不需要的分组。`;
    return;
  }
  const picked = [];
  res.groups.forEach((item, idx) => {
    if (clashModal.value.selected.has(idx)) picked.push(item.group);
  });
  const toAdd = picked.slice(0, remaining);
  const existingNames = new Set(list.map((g) => g.name));
  for (const g of toAdd) {
    const baseName = g.name || '导入分组';
    let finalName = baseName;
    let suffix = 2;
    while (existingNames.has(finalName)) {
      finalName = `${baseName.slice(0, 42)} (${suffix++})`;
    }
    existingNames.add(finalName);
    list.push({ ...g, id: uid('grp'), name: finalName });
  }
  clashModal.value.open = false;
  markDirty();
  const cappedMsg = picked.length > toAdd.length ? `（受上限限制已截取前 ${toAdd.length} 组）` : '';
  showBanner('success', `已导入 ${toAdd.length} 个 Clash 节点分组${cappedMsg}，点击底部「应用」生效。`);
}

const enabledGroups = computed(() => nodeGroups.value.filter((g) => g.enabled !== false));

function formatObsTooltip(obs) {
  if (!obs) return '节点列表缓存延迟（待 Xray 首次连接观测）';
  if (!obs.alive) return `离线 · ${obs.last_error || '探测失败'}`;
  const avg = obs.avg_ms ?? obs.delay_ms ?? 0;
  const min = obs.min_ms ?? avg;
  const max = obs.max_ms ?? avg;
  const dev = obs.dev_ms ?? 0;
  const fail = obs.fail ?? 0;
  const all = obs.all ?? 0;
  const statLine = `均值 ${avg}ms · 最低 ${min}ms · 最高 ${max}ms · 抖动 ±${dev}ms` + (all > 0 ? `（失败 ${fail}/${all}）` : '');
  return `Xray 热连接观测（1次预热 + 2次热测取最低，对齐节点列表）\n${statLine}`;
}

const mainTargetMode = computed(() => (mainTarget.value.kind === 'group' ? 'group' : 'main'));
const mainTargetGroupId = computed(() => (mainTarget.value.kind === 'group' ? mainTarget.value.group_id : ''));

const showLegacyBanner = computed(() =>
  Boolean(legacyFailover.value?.enabled) && mainTarget.value.kind !== 'group'
);

const evaluatedGroups = computed(() => {
  const obsMap = observatory.value.byTag;
  const balMap = observatory.value.balancers;
  return nodeGroups.value.map((group) => {
    const evalRes = evaluateGroupMembers(group, displayNodes.value, {
      capabilities: capabilities.value,
      limits: limits.value,
    });
    const usages = groupUsageReferences(profiles.value, group.id, mainMode.value);
    const activeUsages = usages.filter((u) => u.active);
    const balTag = `bal_${group.id}`;
    const isReferenced = group.enabled !== false && activeUsages.length > 0;
    const balInfo = isReferenced ? (balMap[balTag] || null) : null;
    const overrideTag = balInfo?.override_target || '';
    const principleTags = Array.isArray(balInfo?.principle_targets) ? balInfo.principle_targets : [];
    const activeTag = isReferenced ? (overrideTag || principleTags[0] || '') : '';

    let aliveCount = 0;
    let probedCount = 0;
    const memberRows = evalRes.members.map((m) => {
      const obs = m.tag ? obsMap.get(m.tag) : null;
      if (obs) {
        probedCount++;
        if (obs.alive) aliveCount++;
      }
      const isOverride = Boolean(m.tag && overrideTag && overrideTag === m.tag);
      const isActive = Boolean(m.tag && (isOverride || (!overrideTag && principleTags.includes(m.tag))));
      const rttRaw = obs ? (obs.alive ? String(obs.delay_ms) : 'failed') : (m.node?.latency || '');
      return {
        ...m,
        obs,
        isOverride,
        isActive,
        lat: formatLatency(rttRaw),
      };
    });

    const activeMember = memberRows.find((m) => m.tag === activeTag) || null;
    const activeInRuntime = Boolean(balInfo) && group.enabled !== false && activeUsages.length > 0;
    const strategy = getGroupStrategyInfo(group.strategy);

    let healthTone = 'muted';
    let healthText = group.enabled === false
      ? '已暂停'
      : !activeUsages.length
        ? '未引用（待命）'
        : !evalRes.validMembers.length
          ? '无可用节点'
          : probedCount === 0
            ? (activeInRuntime ? '探测中...' : '待应用')
            : aliveCount === evalRes.validMembers.length
              ? `${aliveCount}/${evalRes.validMembers.length} 健康`
              : aliveCount > 0
                ? `${aliveCount}/${evalRes.validMembers.length} 降级`
                : `0/${evalRes.validMembers.length} 全离线`;

    if (group.enabled !== false && activeUsages.length > 0 && evalRes.validMembers.length > 0) {
      if (probedCount > 0) {
        healthTone = aliveCount === evalRes.validMembers.length ? 'direct' : aliveCount > 0 ? 'warn' : 'block';
      } else if (activeInRuntime) {
        healthTone = 'proxy';
      }
    } else if (group.enabled !== false && !evalRes.validMembers.length) {
      healthTone = 'block';
    }

    return {
      group,
      strategy,
      evalRes,
      memberRows,
      usages,
      activeUsages,
      balTag,
      balInfo,
      overrideTag,
      activeMember,
      activeInRuntime,
      aliveCount,
      probedCount,
      healthTone,
      healthText,
    };
  });
});

const hasActiveRuntimeGroups = computed(() => evaluatedGroups.value.some((g) => g.activeInRuntime));

function ensureGroupList() {
  if (!Array.isArray(profiles.value.node_groups)) profiles.value.node_groups = [];
  return profiles.value.node_groups;
}

async function openCreateGroup(preset = null) {
  if (!catalogReady.value) await ensureCatalogReady();
  if (preset === 'failover') {
    const cur = displayCurrentNode.value;
    groupModal.value = {
      open: true,
      group: createNodeGroup({
        id: '',
        name: '🛡️ 主备容灾组',
        strategy: 'failover',
        source_mode: 'manual',
        members: cur ? [{ node_id: String(cur.id), identity: String(cur.identity || ''), label_snapshot: String(cur.name || '') }] : [],
      }),
    };
    groupModal.value.group.id = '';
  } else if (preset === 'dynamic') {
    groupModal.value = {
      open: true,
      group: createNodeGroup({
        id: '',
        name: '⚡ 自动优选组',
        strategy: 'least_load',
        source_mode: 'dynamic',
        selector: { groups: [], include_regex: '香港|台湾|新加坡|日本', exclude_regex: '剩余|到期|官网|测试', protocols: [], max_members: 8 },
      }),
    };
    groupModal.value.group.id = '';
  } else {
    groupModal.value = { open: true, group: null };
  }
}

async function openEditGroup(group) {
  if (!catalogReady.value) await ensureCatalogReady();
  groupModal.value = { open: true, group };
}

function handleSaveGroup(saved) {
  const list = ensureGroupList();
  const next = { ...saved, id: saved.id || uid('grp') };
  const idx = list.findIndex((g) => g.id === next.id);
  if (idx >= 0) {
    list.splice(idx, 1, next);
    if (profiles.value.main_target?.kind === 'group' && profiles.value.main_target.group_id === next.id) {
      profiles.value.main_target = { kind: 'group', group_id: next.id, label_snapshot: next.name };
    }
  } else {
    list.push(next);
  }
  groupModal.value.open = false;
  markDirty();
}

function toggleGroupEnabled(group) {
  group.enabled = group.enabled === false;
  markDirty();
}

function duplicateGroup(group) {
  const copy = cloneNodeGroup(group);
  ensureGroupList().push(copy);
  markDirty();
  showBanner('info', `已复制节点分组【${copy.name}】`);
}

function deleteGroup(group) {
  const usages = groupUsageReferences(profiles.value, group.id, mainMode.value);
  if (usages.length) {
    const names = usages.slice(0, 3).map((u) => u.label).join('、');
    showBanner('warn', `节点分组【${group.name || group.id}】仍被 ${usages.length} 处引用（${names}），请先调整引用后再删除。`);
    return;
  }
  const list = ensureGroupList();
  const idx = list.findIndex((g) => g.id === group.id);
  if (idx < 0) return;
  const removed = list.splice(idx, 1)[0];
  pushUndo(`节点分组【${removed.name || removed.id}】`, 'node_groups', removed, idx);
  markDirty();
}

function setMainTargetMode(mode) {
  if (mode === 'main') {
    delete profiles.value.main_target;
    markDirty();
    return;
  }
  const first = enabledGroups.value[0];
  if (!first) {
    showBanner('info', '请先创建一个启用的节点分组，再绑定为全局主出口。');
    openCreateGroup('failover');
    return;
  }
  profiles.value.main_target = { kind: 'group', group_id: first.id, label_snapshot: first.name || first.id };
  markDirty();
}

function selectMainTargetGroup(gid) {
  if (!gid) {
    delete profiles.value.main_target;
  } else {
    const found = nodeGroups.value.find((g) => g.id === gid);
    profiles.value.main_target = { kind: 'group', group_id: gid, label_snapshot: found?.name || gid };
  }
  markDirty();
}

function importLegacyFailover() {
  const fo = legacyFailover.value;
  const cur = displayCurrentNode.value;
  const members = [];
  if (cur?.id) members.push({ node_id: String(cur.id), identity: String(cur.identity || ''), label_snapshot: String(cur.name || '') });
  if (fo?.backupId && String(fo.backupId) !== String(cur?.id || '')) {
    const backup = displayNodes.value.find((n) => String(n.id) === String(fo.backupId));
    if (backup) members.push({ node_id: String(backup.id), identity: String(backup.identity || ''), label_snapshot: String(backup.name || '') });
  }
  const grp = createNodeGroup({
    id: uid('grp'),
    name: '🛡️ 主节点自动容灾组',
    strategy: fo?.strategy === 'lowest_ping' ? 'least_ping' : 'failover',
    source_mode: 'manual',
    members,
    probe: { ...DEFAULT_GROUP_PROBE },
    fallback_mode: 'first_member',
  });
  ensureGroupList().unshift(grp);
  profiles.value.main_target = { kind: 'group', group_id: grp.id, label_snapshot: grp.name };
  markDirty();
  showBanner('success', '已按旧版故障转移生成原生容灾分组并绑定全局主出口，点击「应用」生效。');
}

function onStatusIntervalChange() {
  props.bridge?.setStatusInterval?.(statusInterval.value);
  showBanner('info', '状态检测时间间隔已更新。');
}

function openStatusLog(kind) {
  props.bridge?.openStatusLog?.(kind);
}

function handleUndo() {
  store.performUndo(null);
}
</script>

<template>
  <div class="fss-adv-shunt fss-groups-page" :data-fss-skin="skin">
    <!-- Top Header -->
    <header class="fss-topbar">
      <div class="fss-topbar-left">
        <div class="fss-topbar-title">
          <h2 class="fss-title-text">节点分组</h2>
          <span v-if="!isReadOnlyBlocked || Number.isFinite(mainMode)" class="fss-badge" :class="isShuntMode ? 'fss-badge--proxy' : 'fss-badge--kernel'">
            {{ MODE_LABELS[mainMode] || `模式 ${mainMode}` }}
          </span>
          <span class="fss-status-pill" :class="`is-${headerStatusChip.tone}`">
            <span class="fss-status-dot" />
            <span>{{ headerStatusChip.text }}</span>
          </span>
        </div>
        <div v-if="!isReadOnlyBlocked" class="fss-topbar-meta">
          <span class="fss-meta-stat">Xray 原生多路探活 · 零重启秒级容灾与优选</span>
          <span class="fss-meta-stat fss-mono">{{ nodeGroups.length }} / {{ limits.maxGroups || 16 }} 组</span>
        </div>
      </div>

      <div v-if="!isReadOnlyBlocked" class="fss-topbar-actions">
        <button
          v-if="hasActiveRuntimeGroups && bridge?.probeGroups"
          type="button"
          class="fss-btn fss-btn--sm"
          :disabled="probing"
          title="立即对已生效探活池执行一轮全员并行 204 测速"
          @click="probeGroups"
        >
          {{ probing ? '探活中...' : '⚡ 立即复测' }}
        </button>
        <button type="button" class="fss-btn fss-btn--sm" title="粘贴 Clash proxy-groups YAML 片段批量导入节点分组" @click="openClashImportModal">
          📥 导入 Clash 分组
        </button>
        <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="openCreateGroup()">
          + 新建节点分组
        </button>
      </div>
    </header>

    <!-- Read-Only Recovery Screen -->
    <section v-if="isReadOnlyBlocked" class="fss-recovery-panel" role="alert">
      <div class="fss-recovery-head">
        <span>🛡️</span>
        <strong>
          {{
            loadState === 'loading'
              ? '正在读取节点分组与分流档案...'
              : loadState === 'future_schema'
                ? '检测到较新版本配置 · 只读保护已激活'
                : '配置加载异常 · 已阻止空白覆盖'
          }}
        </strong>
      </div>
      <p v-if="loadErrorMsg" class="fss-recovery-msg">{{ loadErrorMsg }}</p>
      <div v-if="loadState !== 'loading'" class="fss-recovery-actions">
        <button v-if="bridge" type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="reloadFromBridge">重试加载</button>
        <button v-if="diagnosticRaw" type="button" class="fss-btn fss-btn--sm" @click="downloadDiagnosticJson">下载原始 JSON</button>
      </div>
    </section>

    <template v-else>
      <!-- Optional 1-Click Legacy Failover Migration Banner -->
      <div v-if="showLegacyBanner" class="fss-legacy-banner">
        <div class="fss-legacy-txt">
          <strong>🔄 检测到旧版故障转移已开启</strong>
          <span>升级为原生 Xray 容灾分组后，主节点断线可秒级无感切至备用并自动切回，无需重载插件进程。</span>
        </div>
        <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="importLegacyFailover">
          一键迁移为容灾分组
        </button>
      </div>

      <!-- Global Main Exit Binder -->
      <section class="fss-main-exit-card">
        <div class="fss-me-left">
          <div class="fss-me-title">
            <span class="fss-me-dot" />
            <strong>全局主出口</strong>
            <span class="fss-badge" :class="mainTargetMode === 'group' ? 'fss-badge--purple' : 'fss-badge--muted'">
              {{ mainTargetMode === 'group' ? '已接入节点分组' : '单节点模式' }}
            </span>
          </div>
          <p class="fss-me-desc">
            {{
              mainTargetMode === 'group'
                ? '所有未指定独立出口的流量、选择「当前主节点」的分流规则及非分流主模式均统一由下方节点分组调度容灾。'
                : `当前由主节点「${displayCurrentNode?.name || '未选择'}」直出；可绑定任意节点分组实现全局容灾或延迟优选。`
            }}
          </p>
        </div>
        <div class="fss-me-controls">
          <div class="fss-me-seg" role="group" aria-label="全局主出口方式">
            <button type="button" class="fss-me-seg-btn" :class="{ 'is-active': mainTargetMode === 'main' }" @click="setMainTargetMode('main')">
              单节点
            </button>
            <button type="button" class="fss-me-seg-btn" :class="{ 'is-active': mainTargetMode === 'group' }" @click="setMainTargetMode('group')">
              ⚡ 节点分组
            </button>
          </div>
          <select
            v-if="mainTargetMode === 'group'"
            :value="mainTargetGroupId"
            class="fss-select fss-me-sel"
            aria-label="选择全局主出口节点分组"
            @change="selectMainTargetGroup($event.target.value)"
          >
            <option v-for="g in nodeGroups" :key="g.id" :value="g.id" :disabled="g.enabled === false">
              ⚡ {{ g.name || g.id }}（{{ getGroupStrategyInfo(g.strategy).shortLabel }}）{{ g.enabled === false ? ' · 已暂停' : '' }}
            </option>
          </select>
        </div>
      </section>

      <!-- Node Groups Section -->
      <section class="fss-section">
        <div class="fss-section-head">
          <div class="fss-section-title">
            <span class="fss-sec-dot" />
            <span>已配置的节点分组</span>
            <span class="fss-badge fss-badge--muted">{{ nodeGroups.length }} 组</span>
          </div>
          <span class="fss-section-sub fss-section-sub-row">
            <span>创建后可在上方绑定全局主出口，或在「高级分流」中直接作为规则出站</span>
            <HintLabel text="观测延迟说明" hint-key="node_group_probe" />
          </span>
        </div>

        <!-- Empty Quick-Start State -->
        <div v-if="!evaluatedGroups.length" class="fss-empty-stage">
          <div class="fss-empty-lead">尚未创建节点分组</div>
          <p class="fss-empty-sub">将多个节点编排为虚拟出站组，由 Xray 原生探活引擎自动实现主备容灾、最低延迟优选或并发负载均衡。</p>
          <div class="fss-quick-grid">
            <button type="button" class="fss-quick-card" @click="openCreateGroup('failover')">
              <strong>🛡️ 新建主备容灾组</strong>
              <span>手动指定主节点与备用节点顺序，主节点断线后自动切换，恢复后自动回切。</span>
            </button>
            <button type="button" class="fss-quick-card" @click="openCreateGroup('dynamic')">
              <strong>⚡ 新建正则动态优选组</strong>
              <span>按地区关键词自动纳入订阅节点，后续更新订阅时成员自动同步。</span>
            </button>
          </div>
        </div>

        <!-- Node Group Cards -->
        <div v-else class="fss-ng-list">
          <article
            v-for="item in evaluatedGroups"
            :key="item.group.id"
            class="fss-ng-card"
            :class="{ 'is-paused': item.group.enabled === false, 'is-active-rt': item.activeInRuntime }"
          >
            <!-- Card Header -->
            <div class="fss-ng-head">
              <div class="fss-ng-identity">
                <span class="fss-ng-dot" :class="`is-${item.healthTone}`" />
                <strong class="fss-ng-name" :title="item.group.name">{{ item.group.name || item.group.id }}</strong>
                <span class="fss-badge fss-badge--purple">{{ item.strategy.label }}</span>
                <span class="fss-badge fss-badge--muted">
                  {{ item.group.source_mode === 'dynamic' ? '正则动态' : '手动顺序' }} · {{ item.evalRes.validMembers.length }} 节点
                </span>
                <span class="fss-badge" :class="`fss-badge--${item.healthTone}`">{{ item.healthText }}</span>
              </div>

              <div class="fss-ng-ops">
                <button type="button" class="fss-btn fss-btn--xs" @click="openEditGroup(item.group)">编辑</button>
                <button type="button" class="fss-btn fss-btn--xs" @click="toggleGroupEnabled(item.group)">
                  {{ item.group.enabled === false ? '启用' : '暂停' }}
                </button>
                <button type="button" class="fss-btn fss-btn--xs" @click="duplicateGroup(item.group)">复制</button>
                <button type="button" class="fss-btn fss-btn--xs fss-btn--danger" @click="deleteGroup(item.group)">删除</button>
              </div>
            </div>

            <!-- Active Election & Usage Bar -->
            <div class="fss-ng-meta">
              <div class="fss-ng-election">
                <template v-if="item.overrideTag && item.activeMember">
                  <span class="fss-el-pill is-locked">📌 手动锁定：{{ item.activeMember.label }}</span>
                  <button
                    type="button"
                    class="fss-link-btn"
                    :disabled="overridingGroupId === item.group.id"
                    @click="overrideGroup(item.group.id, '')"
                  >恢复自动调度</button>
                </template>
                <template v-else-if="item.activeMember">
                  <span
                    class="fss-el-pill is-auto"
                    :title="probing && item.activeInRuntime ? '正在并行复测最新延迟...' : formatObsTooltip(item.activeMember.obs)"
                  >
                    ⚡ 当前出站：{{ item.activeMember.label }}
                    <em
                      v-if="item.activeMember.lat.text"
                      class="fss-mono fss-el-lat"
                      :class="{
                        'is-probing': probing && item.activeInRuntime,
                        'is-refreshed': !probing && recentlyRefreshed && item.activeInRuntime,
                      }"
                    >{{ item.activeMember.lat.text }}</em>
                  </span>
                </template>
                <template v-else-if="item.activeInRuntime">
                  <span class="fss-el-pill is-pending">⏳ 等待首轮探活选举结果...</span>
                </template>
                <template v-else-if="!item.activeUsages.length">
                  <span class="fss-el-muted">当前未被主出口或分流规则引用（不占用探测资源）</span>
                </template>
                <template v-else>
                  <span class="fss-el-muted">点击底部「应用」后开始实时探活与自动调度</span>
                </template>
              </div>

              <div v-if="item.usages.length" class="fss-ng-usages">
                <span class="fss-usage-lbl">已用于：</span>
                <span v-for="(u, ui) in item.usages.slice(0, 3)" :key="ui" class="fss-usage-chip" :class="{ 'is-idle': !u.active }">
                  {{ u.label }}
                </span>
                <span v-if="item.usages.length > 3" class="fss-usage-more">+{{ item.usages.length - 3 }}</span>
              </div>
            </div>

            <!-- Dynamic Regex Rule Summary -->
            <div v-if="item.group.source_mode === 'dynamic'" class="fss-ng-regex-bar">
              <span v-if="item.group.selector?.groups?.length" class="fss-rx-chip">订阅：{{ item.group.selector.groups.join(', ') }}</span>
              <span v-if="item.group.selector?.include_regex" class="fss-rx-chip fss-mono">匹配：{{ item.group.selector.include_regex }}</span>
              <span v-if="item.group.selector?.exclude_regex" class="fss-rx-chip fss-mono">排除：{{ item.group.selector.exclude_regex }}</span>
              <span v-if="item.group.selector?.protocols?.length" class="fss-rx-chip">协议：{{ item.group.selector.protocols.join('/') }}</span>
              <span class="fss-rx-chip">上限 {{ item.group.selector?.max_members || 12 }}</span>
            </div>

            <!-- Member Matrix -->
            <div class="fss-ng-members">
              <div
                v-for="(m, mi) in item.memberRows"
                :key="`${m.nodeId || m.identity}-${mi}`"
                class="fss-ng-member"
                :class="{
                  'is-active': m.isActive,
                  'is-locked': m.isOverride,
                  'is-dead': m.obs && !m.obs.alive,
                  'is-broken': !m.tag,
                }"
              >
                <span class="fss-nm-rank fss-mono">{{ m.pinned ? '📌' : `#${mi + 1}` }}</span>
                <span
                  class="fss-nm-dot"
                  :class="
                    !m.tag ? 'is-err'
                    : (probing && item.activeInRuntime) ? 'is-probing'
                    : m.obs ? (m.obs.alive ? 'is-alive' : 'is-dead')
                    : 'is-wait'
                  "
                  :title="probing && item.activeInRuntime ? '正在并行复测...' : (m.obs ? (m.obs.alive ? `健康 · 均值 ${m.obs.avg_ms}ms · 最低 ${m.obs.min_ms}ms · 最高 ${m.obs.max_ms}ms · 失败 ${m.obs.fail}/${m.obs.all}` : `离线 · ${m.obs.last_error || '探测超时'}`) : '等待探活数据')"
                />
                <span class="fss-nm-name" :title="m.label">{{ m.label }}</span>
                <span v-if="m.node?.typeName" class="fss-nm-proto">{{ m.node.typeName }}</span>
                <span v-if="!m.tag" class="fss-nm-err">{{ m.reason || '节点不可用' }}</span>
                <span
                  v-else-if="m.obs && !m.obs.alive"
                  class="fss-nm-lat is-bad fss-mono"
                  :class="{
                    'is-probing': probing && item.activeInRuntime,
                    'is-refreshed': !probing && recentlyRefreshed && item.activeInRuntime,
                  }"
                  :title="probing && item.activeInRuntime ? '正在并行复测最新延迟...' : (m.obs.last_error || '探测失败')"
                >离线</span>
                <span
                  v-else-if="m.lat.text"
                  class="fss-nm-lat fss-mono"
                  :class="[
                    `is-${m.lat.level}`,
                    {
                      'is-probing': probing && item.activeInRuntime,
                      'is-refreshed': !probing && recentlyRefreshed && item.activeInRuntime,
                    },
                  ]"
                  :title="probing && item.activeInRuntime ? '正在并行复测最新延迟...' : formatObsTooltip(m.obs)"
                >{{ m.lat.text }}</span>

                <span v-if="m.isOverride" class="fss-nm-tag is-lock">已锁定</span>
                <span v-else-if="m.isActive" class="fss-nm-tag is-use">当前</span>
                <button
                  v-else-if="item.activeInRuntime && m.tag && bridge?.overrideGroup"
                  type="button"
                  class="fss-nm-lock-btn"
                  :disabled="overridingGroupId === item.group.id"
                  title="临时强制锁定流量走此节点（无需重启）"
                  @click="overrideGroup(item.group.id, m.tag)"
                >锁定</button>
              </div>
              <div v-if="!item.memberRows.length" class="fss-ng-empty-mem">
                {{ item.evalRes.regexError || (catalogReady ? '暂无匹配成员节点，请点击右上角「编辑」调整' : '正在同步完整节点目录...') }}
              </div>
            </div>
          </article>
        </div>
      </section>

      <!-- Collapsible Legacy Status Monitoring & History Logs Footer -->
      <footer class="fss-tools-footer">
        <button type="button" class="fss-tools-toggle" @click="showToolsFooter = !showToolsFooter">
          <span>{{ showToolsFooter ? '▾' : '▸' }}</span>
          <span>状态检测与历史日志（顶部连通性监测）</span>
        </button>
        <div v-if="showToolsFooter" class="fss-tools-body">
          <div class="fss-tools-row">
            <label class="fss-tools-item">
              <span>检测时间间隔：</span>
              <select v-model="statusInterval" class="fss-select" @change="onStatusIntervalChange">
                <option v-for="opt in INTERVAL_OPTIONS" :key="opt.value" :value="opt.value">{{ opt.label }}</option>
              </select>
            </label>
            <div class="fss-tools-btns">
              <button type="button" class="fss-btn fss-btn--xs" @click="openStatusLog(1)">国外状态历史</button>
              <button type="button" class="fss-btn fss-btn--xs" @click="openStatusLog(2)">国内状态历史</button>
            </div>
          </div>
        </div>
      </footer>

      <!-- Shared Sticky Savebar -->
      <div
        v-if="dirty || statusBanner || undoState || unresolved"
        class="fss-savebar"
        :class="statusBanner ? `is-${statusBanner.tone}` : 'is-dirty'"
        role="status"
        aria-live="polite"
      >
        <div class="fss-savebar-left">
          <template v-if="statusBanner">
            <span class="fss-savebar-ico">
              {{ statusBanner.tone === 'success' ? '✅' : statusBanner.tone === 'error' ? '❌' : statusBanner.tone === 'warn' ? '⚠️' : 'ℹ️' }}
            </span>
            <div class="fss-savebar-txt">
              <div>{{ statusBanner.text }}</div>
              <div v-if="statusBanner.detail" class="fss-savebar-detail">{{ statusBanner.detail }}</div>
            </div>
          </template>
          <template v-else-if="undoState">
            <span class="fss-savebar-ico">↩️</span>
            <div class="fss-savebar-txt">已删除 {{ undoState.label }}（可撤销）</div>
          </template>
          <template v-else>
            <span class="fss-savebar-ico">⚠️</span>
            <div class="fss-savebar-txt">
              有 <strong>{{ livePlan.affectedDevices.length || 1 }}</strong> 项未应用更改 · 预计执行：{{ livePlan.tierLabel }}
            </div>
          </template>
        </div>

        <div class="fss-savebar-actions">
          <button v-if="undoState" type="button" class="fss-btn fss-btn--sm" @click="handleUndo">撤销删除</button>
          <button
            v-if="statusBanner && !dirty"
            type="button"
            class="fss-icon-btn"
            aria-label="关闭提示"
            @click="statusBanner = null"
          >×</button>
          <button
            v-if="draftPending && !unresolved && bridge?.discardDraft"
            type="button"
            class="fss-btn fss-btn--sm"
            :disabled="saving || planning"
            @click="discardDraft"
          >放弃草稿</button>
          <button v-if="unresolved" type="button" class="fss-btn fss-btn--sm" :disabled="saving" @click="checkApplyStatus">查询结果</button>
          <button
            v-else-if="dirty && runtimeState === 'disabled'"
            type="button"
            class="fss-btn fss-btn--primary fss-btn--sm"
            :disabled="saving || planning"
            @click="handleSaveDraft"
          >
            {{ planning ? '正在校验...' : saving ? '正在暂存...' : '暂存草稿' }}
          </button>
          <button
            v-else-if="dirty"
            type="button"
            class="fss-btn fss-btn--primary fss-btn--sm"
            :disabled="saving || planning"
            @click="handleDirectApply"
          >
            {{ planning ? '正在校验...' : saving ? '正在应用...' : (statusBanner?.retryable ? '重试应用' : '应用') }}
          </button>
        </div>
      </div>
    </template>

    <!-- Teleported Modals -->
    <Teleport to="body">
      <div class="fss-modal-portal" :data-fss-skin="skin">
        <GroupEditorModal
          :open="groupModal.open"
          :edit-group="groupModal.group"
          :nodes="displayNodes"
          :current-node="displayCurrentNode"
          :capabilities="capabilities"
          :limits="limits"
          @close="groupModal.open = false"
          @save="handleSaveGroup"
        />

        <!-- Clash Proxy-Groups Importer Modal -->
        <div v-if="clashModal.open" class="fss-confirm-mask" @click.self="clashModal.open = false">
          <div class="fss-confirm-modal fss-clash-modal" role="dialog" aria-modal="true" aria-label="导入 Clash 节点分组">
            <div class="fss-confirm-head">
              <span>📥 导入 Clash 节点分组 (proxy-groups)</span>
              <button type="button" class="fss-icon-btn" aria-label="关闭" @click="clashModal.open = false">×</button>
            </div>
            <div class="fss-confirm-body fss-clash-body">
              <p class="fss-clash-tip">
                粘贴 Clash YAML 中的 <code>proxy-groups:</code> 片段，自动映射 <code>url-test</code> / <code>fallback</code> / <code>load-balance</code> / <code>select</code> 与正则 <code>filter</code> / <code>exclude-filter</code> 并预览本机匹配节点数。
              </p>
              <textarea
                v-model="clashModal.raw"
                class="fss-textarea fss-clash-ta"
                rows="6"
                spellcheck="false"
                placeholder="proxy-groups:&#10;  - name: 香港自动&#10;    type: url-test&#10;    include-all: true&#10;    filter: '(?i)香港|HK'&#10;    exclude-filter: '倍率|到期'&#10;    interval: 120"
              />
              <div class="fss-clash-act-row">
                <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="parseClashImportText">解析并预览匹配</button>
                <span v-if="clashModal.parsed" class="fss-clash-stat">
                  解析出 {{ clashModal.parsed.groups.length }} 个分组{{ clashModal.parsed.skipped.length ? ` · 跳过 ${clashModal.parsed.skipped.length} 项` : '' }}
                </span>
              </div>
              <p v-if="clashModal.error" class="fss-clash-err" role="alert">{{ clashModal.error }}</p>

              <div v-if="clashModal.parsed?.groups?.length" class="fss-clash-preview-list">
                <label
                  v-for="(item, idx) in clashModal.parsed.groups"
                  :key="idx"
                  class="fss-clash-preview-row"
                  :class="{ 'is-selected': clashModal.selected.has(idx) }"
                >
                  <input
                    type="checkbox"
                    :checked="clashModal.selected.has(idx)"
                    @change="toggleClashImportRow(idx)"
                  />
                  <div class="fss-clash-row-main">
                    <div class="fss-clash-row-head">
                      <strong>{{ item.group.name }}</strong>
                      <span class="fss-badge fss-badge--purple">{{ getGroupStrategyInfo(item.group.strategy).shortLabel }}</span>
                      <span class="fss-badge fss-badge--muted">{{ item.group.source_mode === 'dynamic' ? '正则动态' : '手动列表' }}</span>
                      <span class="fss-badge" :class="item.matchedCount > 0 ? 'fss-badge--direct' : 'fss-badge--warn'">
                        命中 {{ item.matchedCount }} 节点
                      </span>
                    </div>
                    <div v-if="item.group.selector?.include_regex || item.group.selector?.exclude_regex" class="fss-clash-row-rx fss-mono">
                      <span v-if="item.group.selector.include_regex">包含: {{ item.group.selector.include_regex }}</span>
                      <span v-if="item.group.selector.exclude_regex">排除: {{ item.group.selector.exclude_regex }}</span>
                    </div>
                    <div v-if="item.regexError" class="fss-clash-row-err">正则异常: {{ item.regexError }}</div>
                    <div v-if="item.notes.length" class="fss-clash-row-note">{{ item.notes.join('；') }}</div>
                  </div>
                </label>
              </div>

              <div v-if="clashModal.parsed?.skipped?.length" class="fss-clash-skipped">
                已跳过：{{ clashModal.parsed.skipped.map((s) => `${s.name}(${s.reason})`).join('；') }}
              </div>
            </div>
            <div class="fss-clash-foot">
              <button type="button" class="fss-btn fss-btn--sm" @click="clashModal.open = false">取消</button>
              <button
                type="button"
                class="fss-btn fss-btn--primary fss-btn--sm"
                :disabled="!clashModal.selected.size"
                @click="confirmClashImport"
              >
                导入已选 ({{ clashModal.selected.size }})
              </button>
            </div>
          </div>
        </div>

        <!-- Standalone Apply Feedback Overlay (when host bridge.ui is absent) -->
        <div v-if="applyFeedback.open && !bridge?.ui" class="fss-confirm-mask" @click.self="!applyFeedback.running && (applyFeedback.open = false)">
          <div class="fss-confirm-modal" role="status" aria-live="polite">
            <div class="fss-confirm-head">
              <span>{{ applyFeedback.running ? '⏳' : '✅' }} {{ applyFeedback.title }}</span>
              <button v-if="!applyFeedback.running" type="button" class="fss-icon-btn" aria-label="关闭" @click="applyFeedback.open = false">×</button>
            </div>
            <div class="fss-confirm-body">
              <p v-if="applyFeedback.detail">{{ applyFeedback.detail }}</p>
              <pre v-if="applyFeedback.lines?.length" class="fss-feedback-log fss-mono">{{ applyFeedback.lines.join('\n') }}</pre>
            </div>
          </div>
        </div>
      </div>
    </Teleport>
  </div>
</template>

<style scoped>
.fss-groups-page {
  display: flex;
  flex-direction: column;
  gap: 10px;
  padding: 10px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-panel-border);
  background: var(--fss-panel-bg);
}

.fss-topbar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  flex-wrap: wrap;
  padding: 10px 12px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
}
.fss-topbar-left { display: flex; flex-direction: column; gap: 4px; min-width: 0; }
.fss-topbar-title { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
.fss-title-text { margin: 0; font-size: 15px; font-weight: 700; color: var(--fss-text); }
.fss-topbar-meta { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; font-size: 11.5px; color: var(--fss-text-3); }
.fss-topbar-actions { display: inline-flex; align-items: center; gap: 6px; flex-wrap: wrap; }

.fss-status-pill {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 2px 8px;
  border-radius: var(--fss-radius-pill);
  font-size: 11px;
  font-weight: 600;
  border: 1px solid var(--fss-border);
  background: rgba(255, 255, 255, 0.04);
  color: var(--fss-text-2);
}
.fss-status-dot { width: 6px; height: 6px; border-radius: 50%; background: currentColor; }
.fss-status-pill.is-direct { border-color: var(--fss-direct-border); background: var(--fss-direct-soft); color: var(--fss-direct-text); }
.fss-status-pill.is-warn { border-color: var(--fss-warn-border); background: var(--fss-warn-soft); color: var(--fss-warn-text); }
.fss-status-pill.is-error { border-color: var(--fss-block-border); background: var(--fss-block-soft); color: var(--fss-block-text); }
.fss-status-pill.is-proxy { border-color: var(--fss-proxy-border); background: var(--fss-proxy-soft); color: var(--fss-proxy-text); }

.fss-recovery-panel {
  padding: 14px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-block-border);
  background: var(--fss-block-soft);
  display: flex;
  flex-direction: column;
  gap: 8px;
}
.fss-recovery-head { display: flex; align-items: center; gap: 7px; font-size: 13px; }
.fss-recovery-msg { margin: 0; font-size: 12px; color: var(--fss-text-2); }
.fss-recovery-actions { display: flex; gap: 8px; }

.fss-legacy-banner {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  flex-wrap: wrap;
  padding: 9px 12px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-warn-border);
  background: var(--fss-warn-soft);
}
.fss-legacy-txt { display: flex; flex-direction: column; gap: 2px; font-size: 12px; }
.fss-legacy-txt span { font-size: 11.5px; color: var(--fss-text-2); }

.fss-main-exit-card {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  flex-wrap: wrap;
  padding: 10px 12px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border);
  border-left: 3px solid var(--fss-purple);
  background: var(--fss-surface);
}
.fss-me-left { flex: 1; min-width: 220px; display: flex; flex-direction: column; gap: 4px; }
.fss-me-title { display: flex; align-items: center; gap: 7px; flex-wrap: wrap; font-size: 13px; }
.fss-me-dot { width: 8px; height: 8px; border-radius: 50%; background: var(--fss-purple); }
.fss-me-desc { margin: 0; font-size: 11.5px; color: var(--fss-text-2); line-height: 1.45; }
.fss-me-controls { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
.fss-me-seg {
  display: inline-flex;
  padding: 2px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}
.fss-me-seg-btn {
  padding: 4px 10px;
  border: 0;
  border-radius: 4px;
  background: transparent;
  color: var(--fss-text-2);
  font: inherit;
  font-size: 11.5px;
  cursor: pointer;
}
.fss-me-seg-btn.is-active {
  background: var(--fss-purple-soft);
  color: var(--fss-purple);
  font-weight: 600;
}
.fss-me-sel { min-width: 210px; max-width: 100%; }

.fss-section { display: flex; flex-direction: column; gap: 8px; }
.fss-section-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
  padding: 0 2px;
}
.fss-section-title { display: flex; align-items: center; gap: 7px; font-size: 12.5px; font-weight: 600; }
.fss-sec-dot { width: 7px; height: 7px; border-radius: 50%; background: var(--fss-brand); }
.fss-section-sub { font-size: 11.5px; color: var(--fss-text-3); }
.fss-section-sub-row { display: inline-flex; align-items: center; gap: 10px; flex-wrap: wrap; }

.fss-empty-stage {
  padding: 18px 14px;
  border-radius: var(--fss-radius);
  border: 1px dashed var(--fss-border-strong);
  background: var(--fss-surface);
  text-align: center;
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 8px;
}
.fss-empty-lead { font-size: 14px; font-weight: 600; }
.fss-empty-sub { margin: 0; max-width: 520px; font-size: 12px; color: var(--fss-text-2); }
.fss-quick-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 10px;
  width: 100%;
  max-width: 580px;
  margin-top: 6px;
}
.fss-quick-card {
  display: flex;
  flex-direction: column;
  gap: 4px;
  padding: 11px 12px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text);
  font: inherit;
  text-align: left;
  cursor: pointer;
  transition: border-color 0.14s ease, background 0.14s ease;
}
.fss-quick-card:hover { border-color: var(--fss-purple-border); background: var(--fss-surface-hover); }
.fss-quick-card span { font-size: 11.5px; color: var(--fss-text-2); line-height: 1.45; }

.fss-ng-list { display: flex; flex-direction: column; gap: 9px; }
.fss-ng-card {
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border);
  border-left: 3px solid var(--fss-purple-border);
  background: var(--fss-surface);
  overflow: hidden;
  display: flex;
  flex-direction: column;
}
.fss-ng-card.is-active-rt { border-left-color: var(--fss-purple); }
.fss-ng-card.is-paused { opacity: 0.6; border-style: dashed; border-left-style: solid; }

.fss-ng-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
  padding: 9px 11px;
  border-bottom: 1px solid var(--fss-border);
}
.fss-ng-identity { display: flex; align-items: center; gap: 7px; flex-wrap: wrap; min-width: 0; }
.fss-ng-dot { width: 8px; height: 8px; border-radius: 50%; flex: none; background: var(--fss-text-3); }
.fss-ng-dot.is-direct { background: var(--fss-direct); }
.fss-ng-dot.is-warn { background: var(--fss-warn); }
.fss-ng-dot.is-block { background: var(--fss-block); }
.fss-ng-dot.is-proxy { background: var(--fss-proxy); }
.fss-ng-name { font-size: 13.5px; font-weight: 600; color: var(--fss-text); }
.fss-ng-ops { display: inline-flex; align-items: center; gap: 5px; flex-wrap: wrap; }

.fss-ng-meta {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
  padding: 7px 11px;
  background: rgba(0, 0, 0, 0.12);
  border-bottom: 1px solid var(--fss-border);
  font-size: 11.5px;
}
.fss-ng-election { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
.fss-el-pill {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 2px 8px;
  border-radius: var(--fss-radius-pill);
  font-size: 11.5px;
  font-weight: 500;
}
.fss-el-pill.is-auto { background: var(--fss-direct-soft); color: var(--fss-direct-text); border: 1px solid var(--fss-direct-border); }
.fss-el-pill.is-locked { background: var(--fss-warn-soft); color: var(--fss-warn-text); border: 1px solid var(--fss-warn-border); }
.fss-el-pill.is-pending { background: var(--fss-proxy-soft); color: var(--fss-proxy-text); border: 1px solid var(--fss-proxy-border); }
.fss-el-pill em { font-style: normal; opacity: 0.9; font-size: 11px; }
.fss-el-muted { color: var(--fss-text-3); }
.fss-link-btn {
  border: 0;
  background: transparent;
  color: var(--fss-brand-text);
  font: inherit;
  font-size: 11.5px;
  cursor: pointer;
  text-decoration: underline;
  padding: 0;
}
.fss-ng-usages { display: flex; align-items: center; gap: 4px; flex-wrap: wrap; }
.fss-usage-lbl { color: var(--fss-text-3); font-size: 11px; }
.fss-usage-chip {
  padding: 1px 6px;
  border-radius: 4px;
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text-2);
  font-size: 10.5px;
}
.fss-usage-chip.is-idle { opacity: 0.55; }
.fss-usage-more { font-size: 10.5px; color: var(--fss-text-3); }

.fss-ng-regex-bar {
  display: flex;
  flex-wrap: wrap;
  gap: 5px;
  padding: 6px 11px;
  border-bottom: 1px dashed var(--fss-border);
  background: rgba(167, 139, 250, 0.04);
}
.fss-rx-chip {
  padding: 1px 6px;
  border-radius: 4px;
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
  font-size: 10.5px;
  color: var(--fss-text-2);
}

.fss-ng-members {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(290px, 1fr));
  gap: 7px;
  padding: 9px 11px;
}
.fss-ng-member {
  display: flex;
  align-items: center;
  gap: 6px;
  padding: 6px 8px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  font-size: 11.5px;
  min-width: 0;
}
.fss-ng-member.is-active {
  border-color: var(--fss-direct-border);
  background: rgba(52, 211, 153, 0.07);
}
.fss-ng-member.is-locked {
  border-color: var(--fss-warn-border);
  background: var(--fss-warn-soft);
}
.fss-ng-member.is-dead {
  border-color: var(--fss-block-border);
  opacity: 0.72;
}
.fss-ng-member.is-broken {
  border-color: var(--fss-block-border);
  background: var(--fss-block-soft);
}
.fss-nm-rank { font-size: 10.5px; color: var(--fss-text-3); width: 20px; text-align: center; flex: none; }
.fss-nm-dot { width: 7px; height: 7px; border-radius: 50%; flex: none; }
.fss-nm-dot.is-alive { background: var(--fss-direct); }
.fss-nm-dot.is-dead, .fss-nm-dot.is-err { background: var(--fss-block); }
.fss-nm-dot.is-wait { background: var(--fss-text-3); }
.fss-nm-dot.is-probing { background: var(--fss-text-3); opacity: 0.55; animation: fssProbePulse 1.1s ease-in-out infinite; }
.fss-nm-name {
  flex: 1;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  color: var(--fss-text);
}
.fss-nm-proto {
  font-size: 9.5px;
  padding: 0 4px;
  border-radius: 3px;
  background: rgba(255, 255, 255, 0.06);
  color: var(--fss-text-3);
  flex: none;
}
.fss-nm-err { font-size: 10.5px; color: var(--fss-block-text); flex: none; }
.fss-nm-lat { font-size: 11px; flex: none; font-variant-numeric: tabular-nums; }
.fss-nm-lat.is-fast { color: var(--fss-direct-text); }
.fss-nm-lat.is-good { color: var(--fss-proxy-text); }
.fss-nm-lat.is-mid { color: var(--fss-warn-text); }
.fss-nm-lat.is-bad { color: var(--fss-block-text); }
.fss-nm-lat.is-probing,
.fss-el-lat.is-probing {
  color: var(--fss-text-3) !important;
  opacity: 0.55;
  animation: fssProbePulse 1.1s ease-in-out infinite;
}
.fss-nm-lat.is-refreshed,
.fss-el-lat.is-refreshed {
  animation: fssLatRefresh 0.72s ease-out;
}
@keyframes fssProbePulse {
  0%, 100% { opacity: 0.42; }
  50% { opacity: 0.78; }
}
@keyframes fssLatRefresh {
  0% { filter: brightness(1.45); transform: scale(1.06); }
  100% { filter: brightness(1); transform: scale(1); }
}
@media (prefers-reduced-motion: reduce) {
  .fss-nm-dot.is-probing,
  .fss-nm-lat.is-probing,
  .fss-el-lat.is-probing,
  .fss-nm-lat.is-refreshed,
  .fss-el-lat.is-refreshed {
    animation: none;
  }
}
.fss-nm-tag {
  font-size: 10px;
  padding: 1px 5px;
  border-radius: 4px;
  flex: none;
  font-weight: 600;
}
.fss-nm-tag.is-use { background: var(--fss-direct-soft); color: var(--fss-direct-text); }
.fss-nm-tag.is-lock { background: var(--fss-warn-soft); color: var(--fss-warn-text); }
.fss-nm-lock-btn {
  padding: 1px 6px;
  border-radius: 4px;
  border: 1px solid var(--fss-border);
  background: transparent;
  color: var(--fss-text-2);
  font: inherit;
  font-size: 10.5px;
  cursor: pointer;
  flex: none;
}
.fss-nm-lock-btn:hover:not(:disabled) {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
}
.fss-ng-empty-mem {
  grid-column: 1 / -1;
  padding: 8px;
  text-align: center;
  font-size: 11.5px;
  color: var(--fss-text-3);
}

.fss-tools-footer {
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  padding: 7px 10px;
}
.fss-tools-toggle {
  display: flex;
  align-items: center;
  gap: 6px;
  width: 100%;
  border: 0;
  background: transparent;
  color: var(--fss-text-2);
  font: inherit;
  font-size: 12px;
  cursor: pointer;
  text-align: left;
}
.fss-tools-body {
  margin-top: 8px;
  padding-top: 8px;
  border-top: 1px dashed var(--fss-border);
}
.fss-tools-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  flex-wrap: wrap;
}
.fss-tools-item {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 12px;
  color: var(--fss-text-2);
}
.fss-tools-btns { display: inline-flex; gap: 6px; flex-wrap: wrap; }

.fss-savebar {
  position: sticky;
  bottom: 8px;
  z-index: 40;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  flex-wrap: wrap;
  padding: 9px 12px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-warn-border);
  background: var(--fss-modal-bg);
  box-shadow: var(--fss-shadow);
}
.fss-savebar.is-success { border-color: var(--fss-direct-border); }
.fss-savebar.is-error { border-color: var(--fss-block-border); }
.fss-savebar.is-info { border-color: var(--fss-brand-border); }
.fss-savebar-left { display: flex; align-items: center; gap: 8px; min-width: 0; flex: 1; }
.fss-savebar-txt { font-size: 12px; color: var(--fss-text); min-width: 0; }
.fss-savebar-detail { font-size: 11px; color: var(--fss-text-3); margin-top: 1px; }
.fss-savebar-actions { display: inline-flex; align-items: center; gap: 6px; flex-wrap: wrap; }

.fss-confirm-mask {
  position: fixed;
  inset: 0;
  z-index: 10000;
  background: var(--fss-mask);
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 12px;
}
.fss-confirm-modal {
  width: 100%;
  max-width: 480px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-modal-border, var(--fss-brand-border));
  background: var(--fss-modal-bg);
  box-shadow: var(--fss-modal-shadow);
  overflow: hidden;
}
.fss-confirm-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 10px 14px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  font-weight: 600;
}
.fss-confirm-body { padding: 12px 14px; font-size: 12px; }
.fss-feedback-log {
  margin: 6px 0 0;
  padding: 8px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
  max-height: 220px;
  overflow: auto;
  font-size: 11px;
}

.fss-clash-modal { max-width: 620px; max-height: 88vh; display: flex; flex-direction: column; }
.fss-clash-body { display: flex; flex-direction: column; gap: 9px; overflow-y: auto; }
.fss-clash-tip { margin: 0; font-size: 11.5px; color: var(--fss-text-2); line-height: 1.5; }
.fss-clash-ta { min-height: 118px; }
.fss-clash-act-row { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
.fss-clash-stat { font-size: 11.5px; color: var(--fss-text-2); }
.fss-clash-err { margin: 0; font-size: 11.5px; color: var(--fss-block-text); }
.fss-clash-preview-list { display: flex; flex-direction: column; gap: 6px; max-height: 240px; overflow-y: auto; }
.fss-clash-preview-row {
  display: flex;
  align-items: flex-start;
  gap: 8px;
  padding: 8px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  cursor: pointer;
}
.fss-clash-preview-row.is-selected { border-color: var(--fss-purple-border); background: rgba(167, 139, 250, 0.08); }
.fss-clash-preview-row input { margin-top: 3px; accent-color: var(--fss-brand); }
.fss-clash-row-main { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 3px; }
.fss-clash-row-head { display: flex; align-items: center; gap: 6px; flex-wrap: wrap; font-size: 12px; }
.fss-clash-row-rx { display: flex; gap: 10px; flex-wrap: wrap; font-size: 10.5px; color: var(--fss-text-3); }
.fss-clash-row-err { font-size: 11px; color: var(--fss-block-text); }
.fss-clash-row-note { font-size: 11px; color: var(--fss-warn-text); }
.fss-clash-skipped { font-size: 11px; color: var(--fss-text-3); padding: 6px 8px; border-radius: 5px; background: var(--fss-surface-2); }
.fss-clash-foot {
  display: flex;
  align-items: center;
  justify-content: flex-end;
  gap: 8px;
  padding: 10px 14px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}

@container fss-root (max-width: 560px) {
  .fss-quick-grid { grid-template-columns: 1fr; }
  .fss-ng-members { grid-template-columns: 1fr; }
  .fss-me-sel { width: 100%; }
}
</style>
