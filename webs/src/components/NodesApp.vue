<script setup>
import { ref, computed, watch, nextTick, provide, onMounted, onBeforeUnmount } from 'vue';
import FssIcon from './FssIcon.vue';
import { shellState } from '../runtime/host.js';
import { vReorder } from '../shunt/reorder.js';
import {
  DEFAULT_GROUP_PROBE,
  MODE_LABELS,
  createNodeGroup,
  formatLatency,
  isNodeEligibleForGroup,
} from '../shunt/schema.js';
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
  nodeGroups,
  mainTarget,
  limits,
  capabilities,
  nodesHostSnapshot,
  nodeDisplayIndexMap,
  nodeReferenceMap,
  statusBanner,
  showBanner,
  syncNodesHost,
  openAddNodeModal,
  openEditNodeModal,
  openQrModal,
  openHintModal,
  openGroupCreatorWithDraft,
} = store;

provide('fssSkin', skin);
provide('fssOpenHint', openHintModal);

const search = ref('');
const protoFilter = ref('');
const statusFilter = ref('all'); // all | fast | tested | referenced | problem
const sortMode = ref('default'); // default | latency | name | id
const viewMode = ref('cards'); // cards | table
const hideServer = ref(false);
const batchMode = ref(false);
const selectedBatchIds = ref(new Set());
const collapsedSections = ref({});
const expandedLimits = ref({});
const showLatencyMenu = ref(false);
const SECTION_PAGE_SIZE = 120;
const CARD_VIEW_TARGET_ROWS = 9;
const DEFAULT_TABLE_VIEW_TARGET_ROWS = 16;

const scrollBoxRef = ref(null);
const scrollBoxMaxHeight = ref('');
let scrollRo = null;
let scrollRaf = 0;

function displayIdx(id) {
  return nodeDisplayIndexMap.value.get(String(id || '')) || String(id || '');
}

function measureScrollBox() {
  const wrap = scrollBoxRef.value;
  if (!wrap) {
    scrollBoxMaxHeight.value = '';
    return;
  }
  const wrapRect = wrap.getBoundingClientRect();
  if (wrapRect.width < 40) return;

  if (viewMode.value === 'cards') {
    const cards = Array.from(wrap.querySelectorAll('.fss-nc-card'));
    if (!cards.length) {
      scrollBoxMaxHeight.value = '';
      return;
    }
    // Group cards into exact visual rows by rounded top coordinate (supports 1/2/3+ columns)
    const rows = [];
    for (const el of cards) {
      const r = el.getBoundingClientRect();
      if (r.height < 10) continue;
      const topKey = Math.round((r.top - wrapRect.top + wrap.scrollTop) / 6);
      let row = rows.find((item) => Math.abs(item.topKey - topKey) <= 1);
      if (!row) {
        row = { topKey, maxBottom: r.bottom, sec: el.closest('.fss-node-sec') };
        rows.push(row);
      } else {
        row.maxBottom = Math.max(row.maxBottom, r.bottom);
      }
    }
    rows.sort((a, b) => a.topKey - b.topKey);
    if (rows.length <= CARD_VIEW_TARGET_ROWS) {
      scrollBoxMaxHeight.value = '';
      return;
    }
    const targetRow = rows[CARD_VIEW_TARGET_ROWS - 1];
    const nextRow = rows[CARD_VIEW_TARGET_ROWS];
    const sameSec = Boolean(nextRow && targetRow.sec && nextRow.sec === targetRow.sec);
    const bottomPad = sameSec ? 3 : 11;
    const exactPx = Math.ceil(targetRow.maxBottom - wrapRect.top + wrap.scrollTop + bottomPad);
    if (exactPx > 120) scrollBoxMaxHeight.value = `${exactPx}px`;
    return;
  }

  // Table view: exact N complete rows (from ss_basic_row, default 16)
  const targetRows = tableTargetRows.value;
  const trs = Array.from(wrap.querySelectorAll('tr.fss-nt-row'));
  if (trs.length <= targetRows) {
    scrollBoxMaxHeight.value = '';
    return;
  }
  const targetRect = trs[targetRows - 1].getBoundingClientRect();
  const sameSec = trs[targetRows - 1].closest('.fss-node-sec') === trs[targetRows]?.closest('.fss-node-sec');
  const exactPx = Math.ceil(targetRect.bottom - wrapRect.top + wrap.scrollTop + (sameSec ? 1 : 2));
  if (exactPx > 40) scrollBoxMaxHeight.value = `${exactPx}px`;
}

function scheduleMeasureScrollBox() {
  if (typeof window === 'undefined') return;
  measureScrollBox();
  if (scrollRaf) cancelAnimationFrame(scrollRaf);
  scrollRaf = requestAnimationFrame(() => {
    scrollRaf = 0;
    measureScrollBox();
  });
}

let detach = null;
onMounted(() => {
  detach = store.attach();
  syncNodesHost();
  document.addEventListener('click', handleDocClick);
  if (typeof ResizeObserver !== 'undefined') {
    scrollRo = new ResizeObserver(() => scheduleMeasureScrollBox());
    if (scrollBoxRef.value) scrollRo.observe(scrollBoxRef.value);
  }
  nextTick(() => scheduleMeasureScrollBox());
});
onBeforeUnmount(() => {
  document.removeEventListener('click', handleDocClick);
  if (scrollRaf) cancelAnimationFrame(scrollRaf);
  if (scrollRo) { scrollRo.disconnect(); scrollRo = null; }
  if (detach) detach();
});

function handleDocClick(e) {
  if (showLatencyMenu.value && !e.target?.closest?.('.fss-lat-menu-wrap')) {
    showLatencyMenu.value = false;
  }
}

const host = computed(() => props.bridge?.nodesHost || null);

function handleAddNode() {
  if (host.value?.getNodeEditorData) openAddNodeModal();
  else host.value?.addNode?.();
}

function handleEditNode(id) {
  if (host.value?.getNodeEditorData) openEditNodeModal(id);
  else host.value?.editNode?.(id);
}

function handleOpenQr(id) {
  if (host.value?.getNodeQrData) openQrModal(id);
  else host.value?.openQr?.(id);
}

// Build unified sections from host snapshot (instant, zero extra network calls)
// with graceful fallback to store.displayNodes if nodesHostSnapshot is absent.
const rawState = computed(() => {
  if (nodesHostSnapshot.value && Array.isArray(nodesHostSnapshot.value.sections)) {
    return nodesHostSnapshot.value;
  }
  const byGroup = new Map();
  for (const n of displayNodes.value || []) {
    const grp = String(n.group || '').trim();
    const isSub = Boolean(grp && grp !== '本地节点' && grp !== '手动节点');
    const label = isSub ? grp : '本地节点';
    const key = encodeURIComponent((isSub ? 'subscribe:' : 'local:') + label);
    if (!byGroup.has(key)) byGroup.set(key, { key, label, isSubscribe: isSub, nodes: [] });
    byGroup.get(key).nodes.push({
      id: String(n.id),
      identity: String(n.identity || ''),
      name: String(n.name || `节点 #${n.id}`),
      type: Number(n.type),
      typeLabel: n.typeName || `类型 ${n.type}`,
      protoClass: '',
      group: grp,
      server: String(n.server || ''),
      port: String(n.port || ''),
      isPureSocks: false,
      chainSummary: '',
      chainBroken: null,
      cfgErr: null,
      latency: String(n.latency || ''),
    });
  }
  return {
    enabled: true,
    runningId: String(store.currentNode.value?.id || ''),
    selectedId: String(store.currentNode.value?.id || ''),
    latencyEnabled: true,
    webtest: { batchRunning: false, batchStopPending: false, batchGroupKey: '', batchGroupLabel: '', singleRunning: false, singleNodeId: '', finishTs: '' },
    deletingIds: [],
    deleteBusy: false,
    subscribeLinkCount: 0,
    sections: [...byGroup.values()],
  };
});

const tableTargetRows = computed(() => {
  const n = Number(rawState.value?.maxRows);
  return Number.isFinite(n) && n >= 1 && n <= 50 ? Math.round(n) : DEFAULT_TABLE_VIEW_TARGET_ROWS;
});

const allNodesFlat = computed(() => {
  const out = [];
  for (const s of rawState.value.sections || []) {
    for (const n of s.nodes || []) out.push(n);
  }
  return out;
});

const totalNodeCount = computed(() => allNodesFlat.value.length);
const runningId = computed(() => String(rawState.value.runningId || ''));
const selectedId = computed(() => String(rawState.value.selectedId || ''));
const hasPendingSwitch = computed(() => Boolean(selectedId.value && selectedId.value !== runningId.value));
const runningNodeObj = computed(() => allNodesFlat.value.find((n) => n.id === runningId.value) || null);
const selectedNodeObj = computed(() => allNodesFlat.value.find((n) => n.id === selectedId.value) || null);
const deletingSet = computed(() => new Set((rawState.value.deletingIds || []).map(String)));

const activeMainGroup = computed(() => {
  if (mainTarget.value?.kind !== 'group') return null;
  return nodeGroups.value.find((g) => g.id === mainTarget.value.group_id) || null;
});

const webtest = computed(() => rawState.value.webtest || {});
const testBusy = computed(() =>
  Boolean(webtest.value.batchRunning || webtest.value.singleRunning || webtest.value.batchStopPending || rawState.value.deleteBusy)
);

const availableProtos = computed(() => {
  const set = new Set();
  for (const n of allNodesFlat.value) {
    if (n.typeLabel) set.add(n.typeLabel);
  }
  return [...set].sort();
});

const canDragReorder = computed(() =>
  sortMode.value === 'default' &&
  !search.value.trim() &&
  !protoFilter.value &&
  statusFilter.value === 'all' &&
  !batchMode.value &&
  Boolean(host.value?.saveOrder)
);

function parseNumericMs(raw) {
  const s = String(raw || '').trim();
  if (!/^\d+$/.test(s)) return null;
  const v = Number(s);
  return Number.isFinite(v) && v >= 0 ? v : null;
}

function isTransientLat(raw) {
  return /^(waiting|loading|booting|queued|testing|warming)$/i.test(String(raw || '').trim());
}

function formatNodeLatency(n) {
  if (n.chainBroken) return { text: '链式断链', cls: 'is-err', tip: n.chainBroken.tip || '链式节点引用已失效' };
  if (n.cfgErr) return { text: '配置异常', cls: 'is-err', tip: n.cfgErr.tip || n.cfgErr.zhReason || '配置不被 Xray 核心支持' };
  if (n.isPureSocks) return { text: '不直测', cls: 'is-muted', tip: '纯 SOCKS5 节点请作为链式代理落地节点测速' };
  if (n.needsEnableForTest) return { text: '需启用', cls: 'is-muted is-need-enable', tip: '该节点所属机场依赖专属节点 DNS，请先启用插件后再测速' };
  const raw = String(n.latency || '').trim();
  if (!raw || raw.toLowerCase() === 'need_enable') return { text: '', cls: '', tip: '点击测试此节点延迟' };
  if (isTransientLat(raw)) return { text: raw === 'testing' ? '测速中' : raw, cls: 'is-busy', tip: '测速进行中...' };
  const fmt = formatLatency(raw);
  const clsMap = { fast: 'is-fast', good: 'is-good', mid: 'is-mid', bad: 'is-err', na: 'is-muted' };
  return { text: fmt.text, cls: clsMap[fmt.level] || 'is-muted', tip: `最新延迟：${fmt.text}（点击重新测速）` };
}

function protoToneClass(typeLabel) {
  const t = String(typeLabel || '').toLowerCase();
  if (t.includes('vless')) return 'is-vless';
  if (t.includes('vmess')) return 'is-vmess';
  if (t.includes('trojan')) return 'is-trojan';
  if (t.includes('hy2') || t.includes('hysteria')) return 'is-hy2';
  if (t.includes('anytls')) return 'is-anytls';
  if (t.includes('tuic')) return 'is-tuic';
  if (t.includes('chain') || t.includes('链')) return 'is-chain';
  if (t.includes('naïve') || t.includes('naive')) return 'is-naive';
  if (t.includes('ssr')) return 'is-ssr';
  if (t.includes('ss')) return 'is-ss';
  return 'is-other';
}

const filteredSections = computed(() => {
  const q = search.value.trim().toLowerCase();
  const pf = protoFilter.value;
  const sf = statusFilter.value;
  const sort = sortMode.value;
  const refMap = nodeReferenceMap.value;

  const out = [];
  for (const sec of rawState.value.sections || []) {
    let list = (sec.nodes || []).filter((n) => {
      if (pf && n.typeLabel !== pf) return false;
      if (q) {
        const vIdx = displayIdx(n.id);
        const hay = `${n.name} ${n.server} ${n.port} ${n.typeLabel} ${n.group} #${vIdx} ${vIdx} #${n.id}`.toLowerCase();
        if (!hay.includes(q)) return false;
      }
      if (sf === 'fast') {
        const ms = parseNumericMs(n.latency);
        if (ms === null || ms >= 500) return false;
      } else if (sf === 'tested') {
        if (parseNumericMs(n.latency) === null) return false;
      } else if (sf === 'referenced') {
        const refInfo = refMap.get(n.id);
        if (!refInfo || (!refInfo.groups.length && !refInfo.rules.length)) return false;
      } else if (sf === 'problem') {
        const raw = String(n.latency || '').toLowerCase();
        const hasProb = Boolean(n.chainBroken || n.cfgErr || raw === 'failed' || raw === 'timeout' || raw === 'config_err');
        if (!hasProb) return false;
      }
      return true;
    });

    if (sort !== 'default') {
      list = [...list].sort((a, b) => {
        if (sort === 'latency') {
          const la = parseNumericMs(a.latency);
          const lb = parseNumericMs(b.latency);
          if (la !== null && lb !== null) return la - lb;
          if (la !== null) return -1;
          if (lb !== null) return 1;
          return a.name.localeCompare(b.name, 'zh-Hans-CN');
        }
        if (sort === 'name') return a.name.localeCompare(b.name, 'zh-Hans-CN');
        if (sort === 'id') return (Number(displayIdx(a.id)) || 0) - (Number(displayIdx(b.id)) || 0);
        return 0;
      });
    }

    if (!list.length && (q || pf || sf !== 'all')) continue;

    let alive = 0;
    let fastest = null;
    for (const n of list) {
      const ms = parseNumericMs(n.latency);
      if (ms !== null) {
        alive++;
        if (fastest === null || ms < fastest) fastest = ms;
      }
    }
    const limit = expandedLimits.value[sec.key] || SECTION_PAGE_SIZE;
    out.push({
      ...sec,
      nodes: list,
      visibleNodes: list.slice(0, limit),
      hiddenCount: Math.max(0, list.length - limit),
      aliveCount: alive,
      fastestMs: fastest,
      allBatchSelected: list.length > 0 && list.every((n) => selectedBatchIds.value.has(n.id)),
    });
  }
  return out;
});

const visibleTotalCount = computed(() => filteredSections.value.reduce((acc, s) => acc + s.nodes.length, 0));

const allCollapsed = computed(() =>
  filteredSections.value.length > 0 && filteredSections.value.every((s) => collapsedSections.value[s.key])
);

function toggleSection(key) {
  collapsedSections.value = { ...collapsedSections.value, [key]: !collapsedSections.value[key] };
}

function toggleCollapseAll() {
  const next = !allCollapsed.value;
  const map = {};
  for (const s of rawState.value.sections || []) map[s.key] = next;
  collapsedSections.value = map;
}

function showMoreInSection(key, total) {
  expandedLimits.value = { ...expandedLimits.value, [key]: total };
}

function onCardClick(n) {
  if (batchMode.value) {
    toggleBatchNode(n.id);
    return;
  }
  host.value?.selectNode?.(n.id);
}

function toggleBatchMode() {
  batchMode.value = !batchMode.value;
  if (!batchMode.value) selectedBatchIds.value = new Set();
}

function toggleBatchNode(id) {
  const next = new Set(selectedBatchIds.value);
  if (next.has(id)) next.delete(id);
  else next.add(id);
  selectedBatchIds.value = next;
}

function toggleSectionBatch(sec) {
  const next = new Set(selectedBatchIds.value);
  if (sec.allBatchSelected) {
    for (const n of sec.nodes) next.delete(n.id);
  } else {
    for (const n of sec.nodes) next.add(n.id);
  }
  selectedBatchIds.value = next;
}

function createGroupFromBatch() {
  const picked = allNodesFlat.value.filter((n) => selectedBatchIds.value.has(n.id));
  if (!picked.length) return;
  const eligible = [];
  let skippedNaive = 0;
  for (const n of picked) {
    if (isNodeEligibleForGroup(n, capabilities.value)) eligible.push(n);
    else skippedNaive++;
  }
  if (!eligible.length) {
    showBanner('warn', '所选节点均不可加入节点分组（例如 NaïveProxy 暂不支持并发组）。');
    return;
  }
  const cap = limits.value?.maxGroupMembers || 12;
  const trimmed = eligible.slice(0, cap);
  const draft = createNodeGroup({
    id: '',
    name: trimmed.length === 1 ? `${trimmed[0].name.slice(0, 20)} 容灾组` : `自定义节点组 (${trimmed.length} 节点)`,
    strategy: 'failover',
    source_mode: 'manual',
    members: trimmed.map((n) => ({
      node_id: n.id,
      identity: n.identity || '',
      label_snapshot: n.name || '',
    })),
    probe: { ...DEFAULT_GROUP_PROBE },
  });
  if (skippedNaive > 0) {
    showBanner('info', `已自动排除 ${skippedNaive} 个不支持入组的节点，正在打开分组向导...`);
  }
  batchMode.value = false;
  selectedBatchIds.value = new Set();
  openGroupCreatorWithDraft(draft);
}

function handleSyncSectionSubscribe(sec) {
  if (host.value?.syncSectionSubscribe) {
    host.value.syncSectionSubscribe(sec?.profileId || '');
  } else if (host.value?.runSubscribe) {
    host.value.runSubscribe();
  }
}

watch(
  () => rawState.value.preferCards,
  (val) => {
    if (typeof val === 'boolean') viewMode.value = val ? 'cards' : 'table';
  },
  { immediate: true },
);

watch(
  () => rawState.value.hideServer,
  (val) => {
    if (typeof val === 'boolean') hideServer.value = val;
  },
  { immediate: true },
);

function setViewMode(mode) {
  const next = mode === 'table' ? 'table' : 'cards';
  if (viewMode.value === next) return;
  viewMode.value = next;
  props.bridge?.pagesHost?.saveAddonsUiPref?.('ss_basic_node_cards', next === 'cards' ? '1' : '0');
}

function toggleHideServer() {
  const next = !hideServer.value;
  hideServer.value = next;
  props.bridge?.pagesHost?.saveAddonsUiPref?.('ss_basic_noserver', next ? '1' : '0');
}

watch(
  [viewMode, tableTargetRows, filteredSections, collapsedSections, expandedLimits, scrollBoxRef],
  async () => {
    if (scrollRo && scrollBoxRef.value) {
      scrollRo.disconnect();
      scrollRo.observe(scrollBoxRef.value);
    }
    await nextTick();
    scheduleMeasureScrollBox();
  },
  { flush: 'post' },
);

function deleteSingleNode(n) {
  if (testBusy.value || deletingSet.value.has(n.id)) return;
  if (rawState.value.enabled && n.id === runningId.value) {
    showBanner('warn', '该节点正在作为当前主节点运行，无法删除。');
    return;
  }
  const refs = nodeReferenceMap.value.get(n.id);
  if (refs && (refs.groups.length || refs.rules.length)) {
    const where = [...refs.groups.map((g) => `节点分组:${g}`), ...refs.rules].slice(0, 3).join('、');
    showBanner('warn', `节点【${n.name}】仍被引用（${where}），请先调整分流或分组后再删除。`);
    return;
  }
  host.value?.deleteNode?.(n.id);
}

function batchDeleteSelected() {
  if (testBusy.value || !selectedBatchIds.value.size) return;
  const safeIds = [];
  const blocked = [];
  for (const n of allNodesFlat.value) {
    if (!selectedBatchIds.value.has(n.id)) continue;
    if (rawState.value.enabled && n.id === runningId.value) {
      blocked.push(`${n.name}(运行中)`);
      continue;
    }
    const refs = nodeReferenceMap.value.get(n.id);
    if (refs && (refs.groups.length || refs.rules.length)) {
      blocked.push(`${n.name}(已引用)`);
      continue;
    }
    safeIds.push(n.id);
  }
  if (!safeIds.length) {
    showBanner('warn', `所选节点均处于运行中或已被引用，已跳过删除：${blocked.slice(0, 3).join('、')}`);
    return;
  }
  const msg = blocked.length
    ? `确认删除 ${safeIds.length} 个未引用节点？（将自动跳过 ${blocked.length} 个运行中/已引用节点）`
    : `确认批量删除已勾选的 ${safeIds.length} 个节点？`;
  if (typeof window !== 'undefined' && typeof window.confirm === 'function' && !window.confirm(msg)) return;
  host.value?.batchDeleteNodes?.(safeIds);
  selectedBatchIds.value = new Set();
  batchMode.value = false;
  if (blocked.length) {
    showBanner('info', `已提交删除 ${safeIds.length} 个节点，已保护 ${blocked.length} 个运行中或被引用的节点。`);
  }
}

function moveNodeInSection(secKey, fromIdx, toIdx) {
  if (!canDragReorder.value || fromIdx === toIdx) return;
  const sections = rawState.value.sections || [];
  const nextOrder = [];
  for (const s of sections) {
    const ids = (s.nodes || []).map((n) => n.id);
    if (s.key === secKey) {
      if (fromIdx < 0 || fromIdx >= ids.length || toIdx < 0 || toIdx >= ids.length) return;
      const [moved] = ids.splice(fromIdx, 1);
      ids.splice(toIdx, 0, moved);
    }
    nextOrder.push(...ids);
  }
  host.value?.saveOrder?.(nextOrder);
}

const recommendAirportUrl = computed(() => {
  if (!shellState.notices?.enabled) return '';
  return String(shellState.notices?.adsUrl1 || '').trim();
});
const recommendAirportDesc = computed(() => String(shellState.notices?.adsDes1 || '').trim());

const finishTimeText = computed(() => {
  const raw = String(webtest.value.finishTs || '').trim();
  if (!raw) return '';
  if (/^\d+$/.test(raw)) {
    const ts = Number(raw);
    if (!Number.isFinite(ts) || ts <= 0) return '';
    const d = new Date(ts * 1000);
    const pad = (x) => String(x).padStart(2, '0');
    return `${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`;
  }
  return raw;
});
</script>

<template>
  <div class="fss-adv-shunt fss-nodes-page" :data-fss-skin="skin">
    <!-- Unified Control Deck (Hidden in empty-node onboarding mode) -->
    <section v-if="totalNodeCount > 0" class="fss-kv-card fss-nodes-deck">
      <div class="fss-kv-band fss-nodes-band">
        <div class="fss-kv-band-left fss-nodes-band-left">
          <span class="fss-badge fss-badge--muted fss-mono">{{ totalNodeCount }} 节点 · {{ (rawState.sections || []).length }} 组</span>
          <button
            v-if="activeMainGroup"
            type="button"
            class="fss-status-pill is-purple fss-pill-btn"
            title="当前全局主出口已接入节点分组，点击前往管理"
            @click="host?.switchToGroupsTab?.()"
          >
            <span class="fss-status-dot" />
            <span class="fss-pill-truncate">主出口分组：{{ activeMainGroup.name }}</span>
          </button>
          <span v-else-if="rawState.enabled && runningNodeObj" class="fss-status-pill is-direct" :title="`当前主节点：${runningNodeObj.name}（${MODE_LABELS[mainMode] || `模式 ${mainMode}`}）`">
            <span class="fss-status-dot" />
            <span class="fss-pill-truncate">当前：{{ runningNodeObj.name }}</span>
          </span>
          <span v-else-if="!rawState.enabled" class="fss-status-pill is-muted">
            <span class="fss-status-dot" />
            <span>插件已停用</span>
          </span>
          <span
            v-if="webtest.batchRunning"
            class="fss-status-pill is-warn"
            :title="webtest.batchGroupLabel ? `测速中：${webtest.batchGroupLabel}` : '批量测速中'"
          >
            <span class="fss-status-dot" />
            <span>{{ webtest.batchStopPending ? '停止中...' : '测速中...' }}</span>
          </span>
        </div>

        <div class="fss-kv-band-right fss-nodes-actions">
          <div class="fss-lat-menu-wrap">
            <button
              v-if="webtest.batchRunning"
              type="button"
              class="fss-btn fss-btn--sm fss-btn--danger"
              :disabled="webtest.batchStopPending"
              @click="host?.stopTest?.()"
            >
              <FssIcon name="stop" size="xs" />
              <span>{{ webtest.batchStopPending ? '停止中...' : '停止测速' }}</span>
            </button>
            <button
              v-else-if="totalNodeCount > 0 && rawState.latencyEnabled"
              type="button"
              class="fss-btn fss-btn--sm"
              :class="{ 'is-need-enable-btn': rawState.allNeedEnableForTest }"
              :disabled="testBusy"
              :title="rawState.allNeedEnableForTest ? '当前节点均依赖机场专属节点 DNS，请先启用插件后再测速' : (finishTimeText ? `对全部节点执行并行 Web 落地延迟测速（上次测速 ${finishTimeText}）` : '对全部节点执行并行 Web 落地延迟测速')"
              @click="host?.testAll?.()"
            >
              <FssIcon name="speed" size="sm" />
              <span>全部测速</span>
            </button>
            <button
              v-if="totalNodeCount > 0"
              type="button"
              class="fss-btn fss-btn--sm fss-btn--icon"
              title="测速更多选项（清空结果 / 测速设置）"
              aria-label="测速选项"
              @click.stop="showLatencyMenu = !showLatencyMenu"
            >▾</button>
            <div v-if="showLatencyMenu" class="fss-dropdown-menu" @click.stop>
              <div v-if="finishTimeText" class="fss-dd-meta fss-mono">上次测速 {{ finishTimeText }}</div>
              <button
                v-if="rawState.latencyEnabled"
                type="button"
                class="fss-dd-item"
                :disabled="testBusy"
                @click="showLatencyMenu = false; host?.clearLatency?.()"
              >清空延迟测试结果</button>
              <button
                type="button"
                class="fss-dd-item"
                @click="showLatencyMenu = false; host?.openLatencySettings?.()"
              >测速参数设置</button>
              <button
                type="button"
                class="fss-dd-item"
                @click="showLatencyMenu = false; host?.toggleLatencyFeature?.(!rawState.latencyEnabled)"
              >{{ rawState.latencyEnabled ? '关闭延迟测试列' : '开启批量延迟测试' }}</button>
            </div>
          </div>

          <button
            type="button"
            class="fss-btn fss-btn--sm"
            :title="rawState.subscribeLinkCount > 0 ? `已配置 ${rawState.subscribeLinkCount} 条订阅，点击立即更新` : '前往配置机场订阅'"
            @click="rawState.subscribeLinkCount > 0 ? host?.runSubscribe?.() : host?.openSubscribeTab?.()"
          >
            <FssIcon name="sync" size="sm" />
            <span>{{ rawState.subscribeLinkCount > 0 ? '更新订阅' : '订阅设置' }}</span>
          </button>

          <button
            v-if="totalNodeCount > 0"
            type="button"
            class="fss-btn fss-btn--sm"
            :class="{ 'is-active-toggle': batchMode }"
            @click="toggleBatchMode"
          >
            <FssIcon name="batch" size="sm" />
            <span>{{ batchMode ? '退出批量' : '批量操作' }}</span>
          </button>

          <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="handleAddNode">
            <FssIcon name="plus" size="sm" />
            <span>添加节点</span>
          </button>

          <button
            v-if="totalNodeCount > 0"
            type="button"
            class="fss-btn fss-btn--sm"
            :class="hasPendingSwitch ? 'fss-btn--apply-pulse' : 'fss-btn--accent'"
            title="应用当前选中的主节点（支持秒级零重启热切）"
            @click="host?.applySelected?.()"
          >
            保存&amp;应用
          </button>
        </div>
      </div>

      <!-- Integrated Filter / Search / Sort Row -->
      <div v-if="totalNodeCount > 0" class="fss-nodes-filter-row">
        <div class="fss-search-box">
          <input
            v-model="search"
            type="text"
            class="fss-input fss-search-input"
            placeholder="搜索节点名 / 服务器 / 协议 / 订阅 / 编号..."
            aria-label="搜索节点"
            autocomplete="off"
            data-1p-ignore="true"
            data-lpignore="true"
            data-bwignore="true"
          />
          <button v-if="search" type="button" class="fss-search-clear" aria-label="清空搜索" @click="search = ''">×</button>
        </div>

        <select v-model="protoFilter" class="fss-select fss-filter-sel" aria-label="按协议筛选">
          <option value="">全部协议</option>
          <option v-for="p in availableProtos" :key="p" :value="p">{{ p }}</option>
        </select>

        <select v-model="statusFilter" class="fss-select fss-filter-sel" aria-label="按状态筛选">
          <option value="all">全部状态</option>
          <option value="fast">低延迟 (&lt;500ms)</option>
          <option value="tested">已测速可用</option>
          <option value="referenced">已被分组/分流引用</option>
          <option value="problem">异常 / 超时 / 断链</option>
        </select>

        <select v-model="sortMode" class="fss-select fss-filter-sel" aria-label="排序方式">
          <option value="default">默认顺序</option>
          <option value="latency">延迟由低到高</option>
          <option value="name">名称 A → Z</option>
          <option value="id">编号升序</option>
        </select>

        <div class="fss-view-tools">
          <div class="fss-seg-mini" role="group" aria-label="节点视图模式">
            <button type="button" class="fss-seg-mbtn" :class="{ 'is-active': viewMode === 'cards' }" @click="setViewMode('cards')">
              <FssIcon name="grid" size="xs" /><span>卡片</span>
            </button>
            <button type="button" class="fss-seg-mbtn" :class="{ 'is-active': viewMode === 'table' }" @click="setViewMode('table')">
              <FssIcon name="list" size="xs" /><span>列表</span>
            </button>
          </div>
          <button
            v-if="viewMode === 'table'"
            type="button"
            class="fss-btn fss-btn--xs"
            :class="{ 'is-active-toggle': hideServer }"
            title="隐藏或显示服务器地址列（方便截图）"
            @click="toggleHideServer"
          >{{ hideServer ? '显址' : '隐址' }}</button>
          <button type="button" class="fss-btn fss-btn--xs" @click="toggleCollapseAll">
            {{ allCollapsed ? '全展' : '全收' }}
          </button>
        </div>
      </div>
    </section>

    <!-- Pending Main-Node Switch Banner -->
    <div v-if="hasPendingSwitch && selectedNodeObj" class="fss-switch-bar" role="status">
      <div class="fss-switch-txt">
        <span class="fss-switch-dot" />
        <span>已选中待切换主节点：<strong>{{ selectedNodeObj.name }}</strong></span>
        <span class="fss-badge fss-badge--muted">{{ selectedNodeObj.typeLabel }}</span>
      </div>
      <div class="fss-switch-ops">
        <button type="button" class="fss-btn fss-btn--xs" @click="host?.cancelSelection?.()">取消切换</button>
        <button type="button" class="fss-btn fss-btn--primary fss-btn--xs" @click="host?.applySelected?.()">立即保存&amp;应用</button>
      </div>
    </div>

    <!-- Status Banner -->
    <div v-if="statusBanner" class="fss-banner" :class="`is-${statusBanner.tone}`" role="status">
      <span>{{ statusBanner.text }}</span>
      <button type="button" class="fss-icon-btn" aria-label="关闭提示" @click="store.statusBanner.value = null">×</button>
    </div>

    <!-- Empty State -->
    <section v-if="totalNodeCount === 0" class="fss-empty-nodes">
      <div class="fss-empty-title">当前还没有可用节点</div>
      <p class="fss-empty-desc">推荐先配置机场订阅（支持 Clash YAML / 通用订阅 / 分享链接与本地文件导入），也可以手动添加单个节点。</p>
      <div class="fss-empty-actions">
        <button type="button" class="fss-btn fss-btn--primary" @click="host?.openSubscribeTab?.()">
          <FssIcon name="sync" size="xs" />
          <span>配置机场订阅</span>
        </button>
        <button type="button" class="fss-btn" @click="handleAddNode">
          <FssIcon name="plus" size="xs" />
          <span>手动添加节点</span>
        </button>
        <a
          v-if="recommendAirportUrl"
          :href="recommendAirportUrl"
          target="_blank"
          rel="noopener noreferrer"
          class="fss-btn fss-btn--promo"
          :title="recommendAirportDesc || '查看 fancyss 推荐的高速稳定机场'"
        >
          <FssIcon name="zap" size="xs" />
          <span>高速机场推荐</span>
          <FssIcon name="external-link" size="xs" />
        </a>
      </div>
    </section>

    <!-- No Search Match -->
    <section v-else-if="filteredSections.length === 0" class="fss-empty-nodes">
      <div class="fss-empty-title">没有符合筛选条件的节点</div>
      <p class="fss-empty-desc">当前共 {{ totalNodeCount }} 个节点，尝试放宽关键词或筛选条件。</p>
      <button type="button" class="fss-btn fss-btn--sm" @click="search = ''; protoFilter = ''; statusFilter = 'all'">重置筛选</button>
    </section>

    <!-- Collapsible Node Sections (Exact 9-row card / 16-row table scroll viewport) -->
    <template v-else>
      <div v-if="visibleTotalCount !== totalNodeCount" class="fss-filter-summary">
        显示 <strong>{{ visibleTotalCount }}</strong> / {{ totalNodeCount }} 个节点
        <button type="button" class="fss-link-btn" @click="search = ''; protoFilter = ''; statusFilter = 'all'">清除筛选</button>
      </div>

      <div
        ref="scrollBoxRef"
        class="fss-sections-wrap"
        :class="{ 'is-scrollable': Boolean(scrollBoxMaxHeight) }"
        :style="scrollBoxMaxHeight ? { maxHeight: scrollBoxMaxHeight } : undefined"
      >
      <section
        v-for="sec in filteredSections"
        :key="sec.key"
        class="fss-node-sec"
        :class="{ 'is-collapsed': collapsedSections[sec.key] }"
      >
        <!-- Section Header -->
        <div class="fss-sec-head" @click="toggleSection(sec.key)">
          <div class="fss-sec-left">
            <span class="fss-sec-chevron">
              <FssIcon :name="collapsedSections[sec.key] ? 'chevron-right' : 'chevron-down'" size="xs" />
            </span>
            <strong class="fss-sec-name">{{ sec.label }}</strong>
            <span class="fss-sec-cnt fss-mono">{{ sec.nodes.length }}</span>
            <span v-if="sec.aliveCount > 0" class="fss-sec-stat fss-mono">
              {{ sec.aliveCount }} 可用 · 最快 {{ sec.fastestMs }}ms
            </span>
          </div>

          <div class="fss-sec-ops" @click.stop>
            <button
              v-if="batchMode"
              type="button"
              class="fss-btn fss-btn--xs"
              @click="toggleSectionBatch(sec)"
            >{{ sec.allBatchSelected ? '取消本组' : '全选本组' }}</button>
            <button
              v-if="sec.isSubscribe"
              type="button"
              class="fss-btn fss-btn--xs"
              :disabled="testBusy"
              :title="sec.profileId ? `仅更新「${sec.label}」订阅节点` : '更新全部机场订阅'"
              @click="handleSyncSectionSubscribe(sec)"
            >
              <FssIcon name="sync" size="xs" />
              <span>更新订阅</span>
            </button>
            <button
              v-if="rawState.latencyEnabled"
              type="button"
              class="fss-btn fss-btn--xs"
              :class="{ 'is-need-enable-btn': sec.allNeedEnableForTest }"
              :disabled="testBusy"
              :title="sec.allNeedEnableForTest ? `「${sec.label}」依赖机场专属节点 DNS，请先启用插件后再测速` : `测试「${sec.label}」本组节点延迟`"
              @click="host?.testGroup?.(sec.key)"
            >
              <FssIcon name="speed" size="xs" />
              <span>{{ webtest.batchRunning && webtest.batchGroupKey === sec.key ? '测速中...' : '测试延迟' }}</span>
            </button>
          </div>
        </div>

        <!-- Card Grid View -->
        <div v-if="!collapsedSections[sec.key] && viewMode === 'cards'" class="fss-nc-grid">
          <article
            v-for="(n, idx) in sec.visibleNodes"
            :key="n.id"
            v-reorder="{ group: `node-${sec.key}`, index: idx, disabled: !canDragReorder || sec.visibleNodes.length < 2, move: ({ from, to }) => moveNodeInSection(sec.key, from, to) }"
            :data-fss-touch-drag="canDragReorder && sec.visibleNodes.length >= 2 ? '' : undefined"
            class="fss-nc-card"
            :class="{
              'is-draggable': canDragReorder && sec.visibleNodes.length >= 2,
              'is-running': rawState.enabled && n.id === runningId,
              'is-selected': n.id === selectedId && (!rawState.enabled || n.id !== runningId),
              'is-batch-picked': batchMode && selectedBatchIds.has(n.id),
              'is-error': Boolean(n.cfgErr || n.chainBroken),
              'is-deleting': deletingSet.has(n.id),
            }"
            @click="onCardClick(n)"
          >
            <div class="fss-nc-top">
              <div class="fss-nc-idrow">
                <input
                  v-if="batchMode"
                  type="checkbox"
                  class="fss-nc-chk"
                  :checked="selectedBatchIds.has(n.id)"
                  aria-label="勾选节点"
                  @click.stop="toggleBatchNode(n.id)"
                />
                <span class="fss-nc-dot" />
                <span class="fss-nc-seq fss-mono" :title="`序号 ${displayIdx(n.id)} (内部 ID #${n.id})`">{{ displayIdx(n.id) }}</span>
                <span
                  class="fss-nc-name"
                  :title="`${sec.label} · 序号 ${displayIdx(n.id)}\n${n.name}${n.chainSummary ? '\n' + n.chainSummary : (n.server ? '\n' + n.server + (n.port ? ':' + n.port : '') : '')}${n.cfgErr ? '\n⚠ ' + n.cfgErr.tip : ''}${canDragReorder && sec.visibleNodes.length >= 2 ? '\n提示：按住卡片直接拖动可调整顺序' : ''}`"
                >{{ n.name }}</span>
              </div>
              <button
                v-if="!batchMode"
                type="button"
                class="fss-nc-del"
                :disabled="testBusy || deletingSet.has(n.id)"
                title="删除节点"
                aria-label="删除节点"
                @click.stop="deleteSingleNode(n)"
              ><FssIcon name="trash" size="xs" /></button>
            </div>

            <div class="fss-nc-bottom">
              <div class="fss-nc-tags">
                <span class="fss-proto-pill" :class="protoToneClass(n.typeLabel)">{{ n.typeLabel }}</span>
                <span
                  v-if="nodeReferenceMap.get(n.id)?.groups?.length"
                  class="fss-ref-pill is-grp"
                  :title="`已加入节点分组：${nodeReferenceMap.get(n.id).groups.join('、')}`"
                >组</span>
                <span
                  v-if="nodeReferenceMap.get(n.id)?.rules?.length"
                  class="fss-ref-pill is-rule"
                  :title="`已被分流引用：${nodeReferenceMap.get(n.id).rules.join('、')}`"
                >流</span>
              </div>

              <div class="fss-nc-right" @click.stop>
                <button
                  v-if="rawState.latencyEnabled"
                  type="button"
                  class="fss-nc-lat fss-mono"
                  :class="formatNodeLatency(n).cls"
                  :title="formatNodeLatency(n).tip"
                  :disabled="testBusy && !isTransientLat(n.latency)"
                  @click="host?.testSingle?.(n.id)"
                >
                  {{ formatNodeLatency(n).text || '测速' }}
                </button>
                <button
                  type="button"
                  class="fss-nc-tool"
                  title="分享链接 / 二维码"
                  aria-label="二维码"
                  @click="handleOpenQr(n.id)"
                ><FssIcon name="qr" size="xs" /></button>
                <button
                  type="button"
                  class="fss-nc-tool"
                  title="编辑节点配置"
                  aria-label="编辑"
                  @click="handleEditNode(n.id)"
                ><FssIcon name="edit" size="xs" /></button>
              </div>
            </div>
          </article>
        </div>

        <!-- Compact Table View -->
        <div v-else-if="!collapsedSections[sec.key] && viewMode === 'table'" class="fss-nt-wrap">
          <table class="fss-nt-table">
            <thead>
              <tr>
                <th class="col-idx">{{ batchMode ? '选' : '#' }}</th>
                <th class="col-name">节点名称</th>
                <th v-if="!hideServer" class="col-srv">服务器 / 链路</th>
                <th class="col-proto">协议</th>
                <th v-if="rawState.latencyEnabled" class="col-lat">延迟</th>
                <th class="col-ops">操作</th>
              </tr>
            </thead>
            <tbody>
              <tr
                v-for="n in sec.visibleNodes"
                :key="n.id"
                class="fss-nt-row"
                :class="{
                  'is-running': rawState.enabled && n.id === runningId,
                  'is-selected': n.id === selectedId && (!rawState.enabled || n.id !== runningId),
                  'is-batch-picked': batchMode && selectedBatchIds.has(n.id),
                }"
                @click="onCardClick(n)"
              >
                <td class="col-idx fss-mono" :title="`序号 ${displayIdx(n.id)} (内部 ID #${n.id})`">
                  <input
                    v-if="batchMode"
                    type="checkbox"
                    :checked="selectedBatchIds.has(n.id)"
                    @click.stop="toggleBatchNode(n.id)"
                  />
                  <span v-else>{{ displayIdx(n.id) }}</span>
                </td>
                <td class="col-name">
                  <div class="fss-nt-namecell">
                    <span class="fss-nc-dot" />
                    <span class="fss-nt-name" :title="n.name">{{ n.name }}</span>
                    <span
                      v-if="nodeReferenceMap.get(n.id)?.groups?.length"
                      class="fss-ref-pill is-grp"
                      :title="`已加入节点分组：${nodeReferenceMap.get(n.id).groups.join('、')}`"
                    >组</span>
                    <span
                      v-if="nodeReferenceMap.get(n.id)?.rules?.length"
                      class="fss-ref-pill is-rule"
                      :title="`已被分流引用：${nodeReferenceMap.get(n.id).rules.join('、')}`"
                    >流</span>
                  </div>
                </td>
                <td v-if="!hideServer" class="col-srv fss-mono" :title="n.chainSummary || `${n.server}:${n.port}`">
                  {{ n.chainSummary || (n.server ? `${n.server}${n.port ? ':' + n.port : ''}` : '-') }}
                </td>
                <td class="col-proto">
                  <span class="fss-proto-pill" :class="protoToneClass(n.typeLabel)">{{ n.typeLabel }}</span>
                </td>
                <td v-if="rawState.latencyEnabled" class="col-lat" @click.stop>
                  <button
                    type="button"
                    class="fss-nc-lat fss-mono"
                    :class="formatNodeLatency(n).cls"
                    :title="formatNodeLatency(n).tip"
                    @click="host?.testSingle?.(n.id)"
                  >{{ formatNodeLatency(n).text || '测速' }}</button>
                </td>
                <td class="col-ops" @click.stop>
                  <button type="button" class="fss-nc-tool" title="二维码" aria-label="二维码" @click="handleOpenQr(n.id)"><FssIcon name="qr" size="xs" /></button>
                  <button type="button" class="fss-nc-tool" title="编辑" aria-label="编辑" @click="handleEditNode(n.id)"><FssIcon name="edit" size="xs" /></button>
                  <button type="button" class="fss-nc-tool is-del" :disabled="testBusy || deletingSet.has(n.id)" title="删除" aria-label="删除" @click="deleteSingleNode(n)"><FssIcon name="trash" size="xs" /></button>
                </td>
              </tr>
            </tbody>
          </table>
        </div>

        <!-- Progressive Expand Button for Very Large Sections -->
        <div v-if="!collapsedSections[sec.key] && sec.hiddenCount > 0" class="fss-sec-more">
          <button type="button" class="fss-btn fss-btn--xs" @click="showMoreInSection(sec.key, sec.nodes.length)">
            展开剩余 {{ sec.hiddenCount }} 个节点（共 {{ sec.nodes.length }} 个）
          </button>
        </div>
      </section>
      </div>
    </template>

    <!-- Sticky Batch Action Bar -->
    <div v-if="batchMode && selectedBatchIds.size > 0" class="fss-batch-bar">
      <div class="fss-batch-info">
        已勾选 <strong>{{ selectedBatchIds.size }}</strong> 个节点
      </div>
      <div class="fss-batch-ops">
        <button type="button" class="fss-btn fss-btn--xs" @click="selectedBatchIds = new Set()">清空</button>
        <button type="button" class="fss-btn fss-btn--xs fss-btn--danger" :disabled="testBusy" @click="batchDeleteSelected">
          <FssIcon name="trash" size="xs" /><span>批量删除</span>
        </button>
        <button type="button" class="fss-btn fss-btn--sm fss-btn--primary" @click="createGroupFromBatch">
          <FssIcon name="zap" size="xs" /><span>生成节点分组</span>
        </button>
      </div>
    </div>
  </div>
</template>

<style scoped>
.fss-nodes-page {
  container-type: inline-size;
  display: flex;
  flex-direction: column;
  gap: 10px;
  padding: 0;
  background: transparent;
  color: var(--fss-text);
  border: none;
  font-family: var(--fss-font);
  font-size: 12.5px;
  line-height: 1.45;
  box-sizing: border-box;
}
.fss-nodes-page *, .fss-nodes-page *::before, .fss-nodes-page *::after { box-sizing: border-box; }
.fss-mono { font-family: var(--fss-mono); font-variant-numeric: tabular-nums; }

/* Unified single-card control deck (Form-B frame family, overflow visible for dropdown) */
.fss-nodes-deck {
  overflow: visible;
}
.fss-nodes-band {
  padding: 7px 10px;
  gap: 6px;
  flex-wrap: nowrap;
  border-top-left-radius: var(--fss-radius);
  border-top-right-radius: var(--fss-radius);
}
.fss-nodes-band:only-child {
  border-bottom: 0;
  border-radius: var(--fss-radius);
}
.fss-nodes-band-left {
  display: flex;
  align-items: center;
  gap: 6px;
  min-width: 0;
  flex: 1 1 0;
  flex-wrap: nowrap;
  overflow: hidden;
}
.fss-nodes-actions {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  flex-wrap: nowrap;
  flex: none;
  margin-left: auto;
}
.fss-nodes-actions .fss-btn--sm {
  height: 26px;
  padding: 0 8px;
  font-size: 11.5px;
}
.fss-nodes-actions .fss-btn--icon {
  padding: 0 6px;
}

.fss-badge {
  display: inline-flex; align-items: center; gap: 4px; flex: none;
  padding: 2px 7px; border-radius: var(--fss-radius-pill); font-size: 11px; line-height: 1.3;
  border: 1px solid transparent; white-space: nowrap;
}
.fss-badge--muted { background: var(--fss-surface-2); color: var(--fss-text-2); border-color: var(--fss-border); }

.fss-status-pill {
  display: inline-flex; align-items: center; gap: 5px; min-width: 0; max-width: 100%; flex: 0 1 auto;
  padding: 2px 8px; border-radius: var(--fss-radius-pill); font-size: 11px; font-weight: 500;
  border: 1px solid var(--fss-border); background: var(--fss-surface-2); color: var(--fss-text-2);
}
.fss-pill-btn { cursor: pointer; font: inherit; font-size: 11px; }
.fss-pill-truncate { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.fss-status-dot { width: 6px; height: 6px; border-radius: 50%; background: currentColor; flex: none; }
.fss-status-pill.is-direct { background: var(--fss-direct-soft); color: var(--fss-direct-text); border-color: var(--fss-direct-border); }
.fss-status-pill.is-purple { background: var(--fss-purple-soft); color: var(--fss-purple); border-color: var(--fss-purple-border); }
.fss-status-pill.is-warn { background: var(--fss-warn-soft); color: var(--fss-warn-text); border-color: var(--fss-warn-border); }
.fss-status-pill.is-muted { color: var(--fss-text-3); }

.fss-btn {
  display: inline-flex; align-items: center; justify-content: center; gap: 5px;
  padding: 6px 11px; border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border); background: var(--fss-btn-bg); color: var(--fss-text);
  font: inherit; font-size: 12px; font-weight: 500; cursor: pointer; white-space: nowrap;
  transition: background 0.14s ease, border-color 0.14s ease, color 0.14s ease;
}
.fss-btn:hover:not(:disabled) { background: var(--fss-brand-soft); border-color: var(--fss-brand-border); color: var(--fss-brand-text); }
.fss-btn:disabled { opacity: 0.48; cursor: not-allowed; }
.fss-btn--sm { padding: 5px 9px; font-size: 11.5px; }
.fss-btn--xs { padding: 3px 7px; font-size: 11px; }
.fss-btn--icon { padding: 5px 7px; }
.fss-btn--primary { background: var(--fss-primary-bg); border-color: var(--fss-primary-border); color: var(--fss-primary-fg); font-weight: 600; }
.fss-btn--primary:hover:not(:disabled) { background: var(--fss-primary-bg-hover); border-color: var(--fss-brand); color: var(--fss-primary-fg); }
.fss-btn--accent { border-color: var(--fss-direct-border); background: var(--fss-direct-soft); color: var(--fss-direct-text); }
.fss-btn--apply-pulse { background: var(--fss-direct); border-color: var(--fss-direct); color: #052e16; font-weight: 700; }
.fss-btn--purple { border-color: var(--fss-purple-border); background: var(--fss-purple-soft); color: var(--fss-purple); }
.fss-btn--purple:hover:not(:disabled) { filter: brightness(1.12); color: var(--fss-purple); }
.fss-btn--danger { border-color: var(--fss-block-border); background: var(--fss-block-soft); color: var(--fss-block-text); }
.fss-btn--promo {
  border-color: color-mix(in srgb, var(--fss-promo-gold) 44%, transparent);
  background: color-mix(in srgb, var(--fss-promo-gold) 12%, transparent);
  color: var(--fss-promo-gold);
  text-decoration: none;
}
.fss-btn--promo:hover:not(:disabled) {
  border-color: var(--fss-promo-gold);
  background: color-mix(in srgb, var(--fss-promo-gold) 22%, transparent);
  color: var(--fss-promo-gold);
}
.fss-btn.is-active-toggle { border-color: var(--fss-primary-border); background: var(--fss-primary-bg); color: var(--fss-primary-fg); font-weight: 600; }

.fss-lat-menu-wrap { position: relative; display: inline-flex; align-items: center; gap: 3px; }
.fss-dropdown-menu {
  position: absolute; top: calc(100% + 4px); right: 0; z-index: 40; min-width: 176px;
  padding: 4px; border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border-strong); background: var(--fss-modal-bg);
  box-shadow: var(--fss-modal-shadow);
  display: flex; flex-direction: column; gap: 2px;
}
.fss-dd-meta {
  padding: 4px 9px 6px;
  margin-bottom: 2px;
  font-size: 10.5px;
  font-weight: 500;
  color: var(--fss-text-3);
  border-bottom: 1px solid var(--fss-border);
  white-space: nowrap;
}
.fss-dd-item {
  width: 100%; text-align: left; padding: 6px 9px; border: 0; border-radius: var(--fss-radius-sm);
  background: transparent; color: var(--fss-text); font: inherit; font-size: 11.5px; cursor: pointer;
}
.fss-dd-item:hover:not(:disabled) { background: var(--fss-surface-hover); }
.fss-dd-item:disabled { opacity: 0.45; cursor: not-allowed; }

.fss-switch-bar {
  display: flex; align-items: center; justify-content: space-between; gap: 10px; flex-wrap: wrap;
  padding: 8px 12px; border-radius: var(--fss-radius);
  border: 1px solid var(--fss-brand-border); background: var(--fss-brand-soft);
}
.fss-switch-txt { display: flex; align-items: center; gap: 7px; flex-wrap: wrap; font-size: 12px; }
.fss-switch-dot { width: 8px; height: 8px; border-radius: 50%; background: var(--fss-brand); }
.fss-switch-ops { display: flex; align-items: center; gap: 6px; }

.fss-nodes-filter-row {
  display: flex; align-items: center; gap: 6px; flex-wrap: wrap;
  padding: 8px 10px;
}
.fss-search-box { position: relative; flex: 1 1 150px; min-width: 130px; }
.fss-input, .fss-select {
  height: 28px; padding: 0 8px; border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-input-border); background-color: var(--fss-input-bg); color: var(--fss-input-text);
  font: inherit; font-size: 11.5px; outline: none;
}
.fss-select { padding-right: 24px; }
.fss-input:focus, .fss-select:focus { border-color: var(--fss-brand); box-shadow: 0 0 0 2px var(--fss-brand-soft); }
.fss-search-input { width: 100%; padding-right: 22px; }
.fss-search-clear {
  position: absolute; right: 5px; top: 50%; transform: translateY(-50%);
  border: 0; background: transparent; color: var(--fss-text-3); font-size: 14px; cursor: pointer;
}
.fss-filter-sel { flex: 0 1 auto; max-width: 118px; }
.fss-view-tools { display: flex; align-items: center; gap: 5px; margin-left: auto; }
.fss-seg-mini {
  display: inline-flex; padding: 2px; border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border); background: var(--fss-input-bg);
}
.fss-seg-mbtn {
  display: inline-flex; align-items: center; gap: 4px;
  padding: 2px 8px; border: 1px solid transparent; border-radius: var(--fss-radius-sm); background: transparent;
  color: var(--fss-text-2); font: inherit; font-size: 11px; cursor: pointer;
}
.fss-seg-mbtn.is-active { background: var(--fss-primary-bg); border-color: var(--fss-primary-border); color: var(--fss-primary-fg); font-weight: 600; }

.fss-banner {
  display: flex; align-items: center; justify-content: space-between; gap: 10px;
  padding: 8px 11px; border-radius: var(--fss-radius-sm); font-size: 12px;
  border: 1px solid var(--fss-border); background: var(--fss-surface-2);
}
.fss-banner.is-warn { border-color: var(--fss-warn-border); background: var(--fss-warn-soft); color: var(--fss-warn-text); }
.fss-banner.is-info { border-color: var(--fss-proxy-border); background: var(--fss-proxy-soft); color: var(--fss-proxy-text); }
.fss-icon-btn { border: 0; background: transparent; color: inherit; font-size: 15px; cursor: pointer; padding: 0 4px; }

.fss-empty-nodes {
  padding: 28px 16px; text-align: center; border-radius: var(--fss-radius);
  border: 1px dashed var(--fss-border-strong); background: var(--fss-surface);
  display: flex; flex-direction: column; align-items: center; gap: 8px;
}
.fss-empty-title { font-size: 14px; font-weight: 600; }
.fss-empty-desc { margin: 0; max-width: 480px; font-size: 12px; color: var(--fss-text-2); }
.fss-empty-actions { display: flex; gap: 8px; flex-wrap: wrap; justify-content: center; margin-top: 4px; }

.fss-sections-wrap {
  display: flex;
  flex-direction: column;
  gap: 9px;
}
.fss-sections-wrap.is-scrollable {
  overflow-y: auto;
  overflow-x: hidden;
  padding-right: 0;
  scrollbar-width: none;
  -ms-overflow-style: none;
}
.fss-sections-wrap.is-scrollable::-webkit-scrollbar {
  width: 0 !important;
  height: 0 !important;
  display: none;
}
.fss-filter-summary { display: flex; align-items: center; gap: 8px; font-size: 11.5px; color: var(--fss-text-2); padding: 0 2px; }
.fss-link-btn { border: 0; background: transparent; color: var(--fss-brand-text); text-decoration: underline; cursor: pointer; font: inherit; font-size: 11.5px; padding: 0; }

.fss-node-sec {
  border-radius: var(--fss-radius); border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  flex: none;
}
.fss-sec-head {
  position: sticky; top: 0; z-index: 4;
  display: flex; align-items: center; justify-content: space-between; gap: 8px; flex-wrap: wrap;
  padding: 7px 11px;
  background: linear-gradient(var(--fss-brand-soft), var(--fss-brand-soft)), var(--fss-modal-bg);
  cursor: pointer; user-select: none;
  border-bottom: 1px solid var(--fss-border);
  border-top-left-radius: var(--fss-radius);
  border-top-right-radius: var(--fss-radius);
}
.fss-node-sec.is-collapsed .fss-sec-head {
  border-bottom: 0;
  border-bottom-left-radius: var(--fss-radius);
  border-bottom-right-radius: var(--fss-radius);
}
.fss-sec-left { display: flex; align-items: center; gap: 7px; min-width: 0; flex-wrap: wrap; }
.fss-sec-chevron { color: var(--fss-brand-text); display: inline-flex; align-items: center; justify-content: center; width: 14px; }
.fss-sec-name { font-size: 13px; font-weight: 600; color: var(--fss-text); }
.fss-sec-cnt {
  padding: 1px 6px; border-radius: var(--fss-radius-pill); font-size: 10.5px;
  background: rgba(255, 255, 255, 0.06); color: var(--fss-text-2); border: 1px solid var(--fss-border);
}
.fss-sec-stat { font-size: 11px; color: var(--fss-direct-text); }
.fss-sec-ops { display: inline-flex; align-items: center; gap: 5px; flex-wrap: wrap; }

.fss-nc-grid {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 7px;
  padding: 9px;
}
@container (max-width: 639px) {
  .fss-nc-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); }
}
@container (max-width: 429px) {
  .fss-nc-grid { grid-template-columns: minmax(0, 1fr); }
}

.fss-nc-card {
  display: flex; flex-direction: column; justify-content: space-between; gap: 6px;
  height: 60px;
  padding: 7px 9px; border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border); background: var(--fss-surface-2);
  cursor: pointer; min-width: 0; position: relative;
  user-select: none;
  transition: border-color 0.14s ease, background 0.14s ease, box-shadow 0.14s ease;
}
.fss-nc-card.is-draggable { cursor: grab; }
.fss-nc-card.is-draggable:active { cursor: grabbing; }
.fss-nc-card.fss-sort-source { opacity: 0.32; border-style: dashed; }
.fss-nc-card.fss-insert-before {
  border-color: var(--fss-brand);
  box-shadow: -3px 0 0 0 var(--fss-brand);
}
.fss-nc-card.fss-insert-after {
  border-color: var(--fss-brand);
  box-shadow: 3px 0 0 0 var(--fss-brand);
}
.fss-nc-card:hover { border-color: var(--fss-border-strong); background: var(--fss-surface-hover); }
.fss-nc-card.is-running {
  border-color: var(--fss-direct-border);
  background: rgba(52, 211, 153, 0.09);
  box-shadow: inset 3px 0 0 var(--fss-direct);
}
.fss-nc-card.is-selected {
  border-color: var(--fss-brand);
  background: var(--fss-brand-soft);
  box-shadow: inset 3px 0 0 var(--fss-brand);
}
.fss-nc-card.is-batch-picked {
  border-color: var(--fss-purple);
  background: var(--fss-purple-soft);
}
.fss-nc-card.is-error { border-color: var(--fss-block-border); }
.fss-nc-card.is-deleting { opacity: 0.45; pointer-events: none; }

.fss-nc-top { display: flex; align-items: center; justify-content: space-between; gap: 5px; min-width: 0; }
.fss-nc-idrow { display: flex; align-items: center; gap: 5px; min-width: 0; flex: 1; }
.fss-nc-chk { margin: 0; cursor: pointer; flex: none; }
.fss-nc-dot { width: 7px; height: 7px; border-radius: 50%; flex: none; background: var(--fss-text-3); opacity: 0.55; }
.fss-nc-seq { font-size: 10.5px; color: var(--fss-text-3); flex: none; min-width: 14px; }
.fss-nc-card.is-running .fss-nc-dot, .fss-nt-row.is-running .fss-nc-dot { background: var(--fss-direct); opacity: 1; }
.fss-nc-card.is-selected .fss-nc-dot, .fss-nt-row.is-selected .fss-nc-dot { background: var(--fss-brand); opacity: 1; }
.fss-nc-card.is-error .fss-nc-dot { background: var(--fss-block); opacity: 1; }
.fss-nc-name {
  flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap;
  font-size: 12px; font-weight: 500; color: var(--fss-text);
}
.fss-nc-del {
  width: 20px; height: 20px; border: 1px solid transparent; border-radius: var(--fss-radius-sm);
  background: transparent; color: var(--fss-text-3);
  display: inline-flex; align-items: center; justify-content: center;
  padding: 0; cursor: pointer; opacity: 0.65; flex: none;
  transition: color 0.14s ease, border-color 0.14s ease, background 0.14s ease, opacity 0.14s ease;
}
.fss-nc-del:hover:not(:disabled) {
  color: var(--fss-block-text);
  border-color: var(--fss-block-border);
  background: var(--fss-block-soft);
  opacity: 1;
}

.fss-nc-bottom { display: flex; align-items: center; justify-content: space-between; gap: 4px; min-width: 0; }
.fss-nc-tags { display: flex; align-items: center; gap: 3px; min-width: 0; overflow: hidden; }
.fss-proto-pill {
  padding: 1px 5px; border-radius: 4px; font-size: 10px; font-weight: 600;
  border: 1px solid var(--fss-border); background: rgba(255, 255, 255, 0.05); color: var(--fss-text-2);
  white-space: nowrap; flex: 0 1 auto; max-width: 82px; overflow: hidden; text-overflow: ellipsis;
}
.fss-proto-pill.is-vless { color: #7dd3fc; border-color: rgba(56, 189, 248, 0.35); background: rgba(56, 189, 248, 0.1); }
.fss-proto-pill.is-hy2 { color: #f472b6; border-color: rgba(244, 114, 182, 0.35); background: rgba(244, 114, 182, 0.1); }
.fss-proto-pill.is-trojan { color: #fbbf24; border-color: rgba(251, 191, 36, 0.35); background: rgba(251, 191, 36, 0.1); }
.fss-proto-pill.is-anytls { color: #a78bfa; border-color: rgba(167, 139, 250, 0.35); background: rgba(167, 139, 250, 0.1); }
.fss-proto-pill.is-tuic { color: #34d399; border-color: rgba(52, 211, 153, 0.35); background: rgba(52, 211, 153, 0.1); }
.fss-proto-pill.is-chain { color: #fb923c; border-color: rgba(251, 146, 60, 0.4); background: rgba(251, 146, 60, 0.12); }
.fss-proto-pill.is-ss, .fss-proto-pill.is-ssr { color: #93c5fd; border-color: rgba(147, 197, 253, 0.32); background: rgba(147, 197, 253, 0.08); }
.fss-proto-pill.is-vmess { color: #c084fc; border-color: rgba(192, 132, 252, 0.32); background: rgba(192, 132, 252, 0.08); }
.fss-proto-pill.is-naive { color: #94a3b8; }

.fss-ref-pill {
  padding: 0 4px; border-radius: 3px; font-size: 9.5px; font-weight: 700; line-height: 1.5; flex: none;
}
.fss-ref-pill.is-grp { background: var(--fss-purple-soft); color: var(--fss-purple); border: 1px solid var(--fss-purple-border); }
.fss-ref-pill.is-rule { background: var(--fss-proxy-soft); color: var(--fss-proxy-text); border: 1px solid var(--fss-proxy-border); }

.fss-nc-right { display: inline-flex; align-items: center; gap: 2px; flex: none; }
.fss-nc-lat {
  padding: 1px 4px; border-radius: 4px; border: 1px solid transparent;
  background: transparent; color: var(--fss-text-3); font-size: 11px; cursor: pointer; white-space: nowrap;
}
.fss-nc-lat:hover:not(:disabled) { border-color: var(--fss-border); background: rgba(255, 255, 255, 0.06); }
.fss-nc-lat.is-fast { color: var(--fss-direct-text); }
.fss-nc-lat.is-good { color: var(--fss-proxy-text); }
.fss-nc-lat.is-mid { color: var(--fss-warn-text); }
.fss-nc-lat.is-err { color: var(--fss-block-text); }
.fss-nc-lat.is-busy { color: var(--fss-brand-text); }
.fss-nc-lat.is-muted { color: var(--fss-text-3); }
.fss-nc-lat.is-need-enable {
  color: var(--fss-text-3);
  border-color: var(--fss-border);
  border-style: dashed;
  opacity: 0.82;
}
.fss-btn.is-need-enable-btn {
  opacity: 0.62;
  border-style: dashed;
}

.fss-nc-tool {
  width: 21px; height: 21px; padding: 0; border-radius: var(--fss-radius-sm);
  border: 1px solid transparent; background: transparent; color: var(--fss-text-2);
  cursor: pointer; display: inline-flex; align-items: center; justify-content: center;
  transition: color 0.14s ease, border-color 0.14s ease, background 0.14s ease;
}
.fss-nc-tool:hover:not(:disabled) { border-color: var(--fss-brand-border); background: var(--fss-brand-soft); color: var(--fss-brand-text); }
.fss-nc-tool.is-del:hover:not(:disabled) { color: var(--fss-block-text); border-color: var(--fss-block-border); background: var(--fss-block-soft); }

/* Compact Table View */
.fss-nt-wrap { width: 100%; }
.fss-nt-table { width: 100%; border-collapse: collapse; font-size: 11.5px; table-layout: fixed; }
.fss-nt-table th {
  position: sticky; top: 37px; z-index: 3;
  text-align: left; padding: 6px 8px; font-weight: 600; color: var(--fss-text-3);
  border-bottom: 1px solid var(--fss-border); background: var(--fss-bg); white-space: nowrap;
}
.fss-nt-row { cursor: pointer; border-bottom: 1px solid var(--fss-border); height: 33px; }
.fss-nt-row:last-child { border-bottom: 0; }
.fss-nt-row:hover { background: var(--fss-surface-hover); }
.fss-nt-row.is-running { background: rgba(52, 211, 153, 0.08); }
.fss-nt-row.is-selected { background: var(--fss-brand-soft); }
.fss-nt-row.is-batch-picked { background: var(--fss-purple-soft); }
.fss-nt-table td { padding: 5px 8px; vertical-align: middle; }
.col-idx { width: 42px; text-align: center; color: var(--fss-text-3); }
.col-name { width: auto; }
.fss-nt-namecell { display: flex; align-items: center; gap: 5px; min-width: 0; }
.fss-nt-name { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-weight: 500; }
.col-srv { width: 26%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; color: var(--fss-text-2); }
.col-proto { width: 76px; white-space: nowrap; }
.col-lat { width: 70px; white-space: nowrap; }
.col-ops { width: 82px; white-space: nowrap; text-align: right; }

.fss-sec-more { padding: 8px; text-align: center; border-top: 1px solid var(--fss-border); }

.fss-batch-bar {
  position: sticky; bottom: 8px; z-index: 25;
  display: flex; align-items: center; justify-content: space-between; gap: 10px; flex-wrap: wrap;
  padding: 9px 12px; border-radius: var(--fss-radius);
  border: 1px solid var(--fss-purple-border); background: var(--fss-modal-bg);
  box-shadow: 0 8px 28px rgba(0, 0, 0, 0.48);
}
.fss-batch-info { font-size: 12.5px; }
.fss-batch-ops { display: flex; align-items: center; gap: 6px; flex-wrap: wrap; }

@container (max-width: 660px) {
  .fss-nodes-band, .fss-nodes-band-left, .fss-nodes-actions { flex-wrap: wrap; }
}
@container (max-width: 480px) {
  .fss-nodes-band, .fss-nodes-filter-row { padding: 8px 9px; }
  .fss-filter-sel { flex: 1 1 115px; max-width: none; }
  .fss-view-tools { margin-left: 0; width: 100%; justify-content: space-between; }
  .col-srv { display: none; }
}
</style>
