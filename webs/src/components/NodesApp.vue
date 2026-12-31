<script setup>
import { ref, computed, watch, nextTick, provide, onMounted, onBeforeUnmount } from 'vue';
import FssIcon from './FssIcon.vue';
import HintLabel from './HintLabel.vue';
import GroupEditorModal from './GroupEditorModal.vue';
import VNodeLogModal from './VNodeLogModal.vue';
import { shellState } from '../runtime/host.js';
import { fssUi } from '../runtime/ui-state.js';
import { vReorder } from '../shunt/reorder.js';
import {
  DEFAULT_GROUP_PROBE,
  MODE_LABELS,
  cloneNodeGroup,
  createNodeGroup,
  evaluateGroupMembers,
  formatLatency,
  getGroupMemberCap,
  getGroupStrategyInfo,
  groupUsageReferences,
  isNodeEligibleForGroup,
  sanitizeSingleLineText,
  truncateSingleLineText,
  uid,
} from '../shunt/schema.js';
import { parseClashProxyGroups } from '../shunt/clash-import.js';
import { useShuntStore } from '../shared/useShuntStore.js';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';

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
  profiles,
  savedProfiles,
  runningProfiles,
  runtimeState,
  loadState,
  nodeGroups,
  mainTarget,
  observatory,
  limits,
  capabilities,
  saving,
  probing,
  lastProbedAt,
  overridingGroupId,
  isReadOnlyBlocked,
  nodesHostSnapshot,
  accountHostSnapshot,
  nodeDisplayIndexMap,
  nodeReferenceMap,
  statusBanner,
  showBanner,
  syncNodesHost,
  ensureCatalogReady,
  commitProfilesImmediate,
  overrideGroup,
  probeGroups,
  openAddNodeModal,
  openEditNodeModal,
  openQrModal,
  openHintModal,
} = store;

provide('fssSkin', skin);
provide('fssOpenHint', openHintModal);
provide('fssDisplayIndexMap', store.nodeDisplayIndexMap);

const COLLAPSE_STORAGE_KEY = 'fss_nodes_collapsed_sections_v1';

function loadPersistedCollapseMap() {
  if (typeof window === 'undefined' || !window.localStorage) return {};
  try {
    const raw = window.localStorage.getItem(COLLAPSE_STORAGE_KEY);
    if (!raw) return {};
    const parsed = JSON.parse(raw);
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) return {};
    const out = {};
    for (const [k, v] of Object.entries(parsed)) {
      if (typeof v === 'boolean') out[k] = v;
    }
    return out;
  } catch {
    return {};
  }
}

function savePersistedCollapseMap(map, hasVNodes) {
  if (typeof window === 'undefined' || !window.localStorage) return;
  try {
    const prev = loadPersistedCollapseMap();
    const out = {};
    for (const [k, v] of Object.entries(map || {})) {
      if (k === '__vnodes__') continue;
      if (typeof v === 'boolean') out[k] = v;
    }
    if (hasVNodes) {
      out.__vnodes__ = Boolean(map && map.__vnodes__);
    } else if (typeof prev.__vnodes__ === 'boolean') {
      out.__vnodes__ = prev.__vnodes__;
    }
    window.localStorage.setItem(COLLAPSE_STORAGE_KEY, JSON.stringify(out));
  } catch {}
}

const search = ref('');
const protoFilter = ref('');
const statusFilter = ref('all'); // all | fast | tested | referenced | problem
const sortMode = ref('default'); // default | latency | name | id
const viewMode = ref('cards'); // cards | table
const hideServer = ref(false);
const batchMode = ref(false);
const selectedBatchIds = ref(new Set());
const collapsedSections = ref({ ...loadPersistedCollapseMap(), __vnodes__: true });
const expandedLimits = ref({});
const showLatencyMenu = ref(false);
let vnodeExpandAfterCreate = false;
const SECTION_PAGE_SIZE = 120;
const CARD_VIEW_TARGET_ROWS = 9;
const DEFAULT_TABLE_VIEW_TARGET_ROWS = 16;
const EMPTY_LOCAL_SECTION_KEY = encodeURIComponent('local:本地节点');

// Virtual Node UI state
const expandedVNodeId = ref('');
const quickAddOpen = ref(false);
const quickAddSearch = ref('');
const quickAddGroupFilter = ref('');
const quickAddSelectedIds = ref([]);
// null = no pending virtual/real switch; '' = pending switch back to real node; '<gid>' = pending switch to vnode
const pendingMainGroupId = ref(null);
const applyingMainExit = ref(false);
const groupModal = ref({ open: false, group: null });
const vnodeLogModal = ref({ open: false, group: null });

function openVNodeLog(group = null) {
  vnodeLogModal.value = { open: true, group: group || null };
}
const clashModal = ref({ open: false, raw: '', parsed: null, selected: new Set(), error: '' });
const clashModalRef = ref(null);
const recentlyRefreshed = ref(false);
let refreshFlashTimer = 0;

useModalA11y(
  () => clashModal.value.open,
  clashModalRef,
  () => { clashModal.value.open = false; }
);

const { modalStyle: clashModalStyle } = usePluginModalPosition(
  () => clashModal.value.open,
  clashModalRef,
  {
    fallbackWidth: 680,
    matchViewportWidth: true,
    verticalAnchor: 'top',
    topOffset: 24,
    maxTopRatio: 0.12,
    maxHeightRatio: 0.88,
    watchSources: () => clashModal.value.parsed?.groups?.length || 0,
  }
);

watch(lastProbedAt, (v) => {
  if (!v) return;
  recentlyRefreshed.value = true;
  if (refreshFlashTimer) clearTimeout(refreshFlashTimer);
  refreshFlashTimer = setTimeout(() => {
    recentlyRefreshed.value = false;
    refreshFlashTimer = 0;
  }, 750);
});

const scrollBoxRef = ref(null);
const scrollBoxMaxHeight = ref('');
let scrollRo = null;
let scrollRaf = 0;
let activeScrollRaf = 0;
let suppressNextAutoScroll = false;
let hasAutoScrolledInitial = false;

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
  nextTick(() => {
    scheduleMeasureScrollBox();
    if (shellState.activeTab === 1 && activeScrollTarget.value) {
      hasAutoScrolledInitial = true;
      scheduleScrollToActiveNode();
    }
  });
});
onBeforeUnmount(() => {
  document.removeEventListener('click', handleDocClick);
  if (scrollRaf) cancelAnimationFrame(scrollRaf);
  if (activeScrollRaf) cancelAnimationFrame(activeScrollRaf);
  if (vnodeDrawerScrollRaf) cancelAnimationFrame(vnodeDrawerScrollRaf);
  if (refreshFlashTimer) { clearTimeout(refreshFlashTimer); refreshFlashTimer = 0; }
  if (scrollRo) { scrollRo.disconnect(); scrollRo = null; }
  if (detach) detach();
});

function handleDocClick(e) {
  if (showLatencyMenu.value && !e.target?.closest?.('.fss-lat-menu-wrap')) {
    showLatencyMenu.value = false;
  }
}

const host = computed(() => props.bridge?.nodesHost || null);

function notifyBusyAction(actionLabel = '执行此操作') {
  const msg = rawState.value.deleteBusy
    ? `正在删除节点，请稍候再${actionLabel}`
    : `正在进行节点测速，请等待完成或先点击「停止测速」后再${actionLabel}`;
  if (typeof window !== 'undefined' && window.FssUi && typeof window.FssUi.msg === 'function') {
    window.FssUi.msg(msg, { tone: 'warn', duration: 2800 });
  } else {
    showBanner('warn', msg);
  }
}

function handleAddNode() {
  if (testBusy.value) {
    notifyBusyAction('新建节点');
    return;
  }
  openAddNodeModal();
}

function handleEditNode(id) {
  if (testBusy.value) {
    notifyBusyAction('编辑节点');
    return;
  }
  openEditNodeModal(id);
}

function handleTestSingle(id) {
  if (testBusy.value) {
    notifyBusyAction('单独测速');
    return;
  }
  host.value?.testSingle?.(id);
}

function handleTestGroup(secKey) {
  if (testBusy.value) {
    notifyBusyAction('分组测速');
    return;
  }
  host.value?.testGroup?.(secKey);
}

function handleTestAll() {
  if (testBusy.value) {
    notifyBusyAction('全部测速');
    return;
  }
  host.value?.testAll?.();
}

function handleClearLatency() {
  showLatencyMenu.value = false;
  if (testBusy.value) {
    notifyBusyAction('清空延迟结果');
    return;
  }
  host.value?.clearLatency?.();
}

function handleOpenQr(id) {
  openQrModal(id);
}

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
const runningNodeObj = computed(() => allNodesFlat.value.find((n) => n.id === runningId.value) || null);
const selectedNodeObj = computed(() => allNodesFlat.value.find((n) => n.id === selectedId.value) || null);
const deletingSet = computed(() => new Set((rawState.value.deletingIds || []).map(String)));

const appliedMainGroupId = computed(() => {
  if (loadState.value === 'loading') {
    const hint = String(accountHostSnapshot.value?.mainTargetHint || '');
    if (hint && hint !== 'main') return hint;
  }
  const mt = runtimeState.value === 'disabled'
    ? savedProfiles.value?.main_target
    : (runningProfiles.value ? runningProfiles.value.main_target : mainTarget.value);
  return mt?.kind === 'group' ? String(mt.group_id || '') : '';
});

const activeMainGroup = computed(() => {
  if (!appliedMainGroupId.value) return null;
  return nodeGroups.value.find((g) => g.id === appliedMainGroupId.value) || null;
});

// Unified main-exit identity model: virtual nodes ('vnode:<gid>') and physical nodes ('node:<id>')
// share the exact same applied/pending/highlight state machine so stale ssconf_basic_node never
// highlights a physical node while a virtual node is the active main exit.
const appliedMainKey = computed(() =>
  appliedMainGroupId.value
    ? `vnode:${appliedMainGroupId.value}`
    : (runningId.value ? `node:${runningId.value}` : '')
);

const pendingMainKey = computed(() => {
  if (pendingMainGroupId.value) return `vnode:${pendingMainGroupId.value}`;
  if (pendingMainGroupId.value === '') return selectedId.value ? `node:${selectedId.value}` : '';
  if (!appliedMainGroupId.value && selectedId.value && selectedId.value !== runningId.value) {
    return `node:${selectedId.value}`;
  }
  return '';
});

const effectiveMainKey = computed(() => pendingMainKey.value || appliedMainKey.value);

function isExitRunning(key) {
  return Boolean(rawState.value.enabled && key && appliedMainKey.value === key);
}

function isExitSelected(key) {
  if (!key) return false;
  if (rawState.value.enabled) {
    return Boolean(pendingMainKey.value && pendingMainKey.value === key && pendingMainKey.value !== appliedMainKey.value);
  }
  return effectiveMainKey.value === key;
}

// Effective pending exit selection (either a virtual node or a real node)
const pendingMainGroupObj = computed(() => {
  if (!pendingMainKey.value.startsWith('vnode:')) return null;
  const gid = pendingMainKey.value.slice(6);
  return nodeGroups.value.find((g) => g.id === gid) || null;
});

const hasPendingSwitch = computed(() =>
  Boolean(pendingMainKey.value && pendingMainKey.value !== appliedMainKey.value)
);

// Reset pendingMainGroupId if applied main_target changes externally
watch(appliedMainGroupId, (gid) => {
  if (pendingMainGroupId.value !== null && pendingMainGroupId.value === gid) {
    pendingMainGroupId.value = null;
  }
});

// ==================== Virtual Nodes Computed State ====================

function formatObsTooltip(obs, isManual = false) {
  if (!obs) {
    return isManual
      ? '手动选择模式（固定使用当前选中成员，原生协议启用后将自动更新实时落地延迟）'
      : '节点列表缓存延迟（待 Xray 首次连接观测）';
  }
  if (!obs.alive) return `离线 · ${obs.last_error || '探测失败'}${isManual ? '（手动模式不会自动切换）' : ''}`;
  const avg = obs.avg_ms ?? obs.delay_ms ?? 0;
  const min = obs.min_ms ?? avg;
  const max = obs.max_ms ?? avg;
  const dev = obs.dev_ms ?? 0;
  const fail = obs.fail ?? 0;
  const all = obs.all ?? 0;
  const statLine = `均值 ${avg}ms · 最低 ${min}ms · 最高 ${max}ms · 抖动 ±${dev}ms` + (all > 0 ? `（失败 ${fail}/${all}）` : '') + (isManual ? ' · 手动固定出口（仅测速不自动切换）' : '');
  return `Xray 热连接观测（1次预热 + 2次热测取最低）\n${statLine}`;
}

const evaluatedVNodes = computed(() => {
  const obsMap = observatory.value.byTag;
  const balMap = observatory.value.balancers;
  return (nodeGroups.value || []).map((group, idx) => {
    const evalRes = evaluateGroupMembers(group, displayNodes.value, {
      capabilities: capabilities.value,
      limits: limits.value,
    });
    const effectiveProfiles = runningProfiles.value || profiles.value;
    const savedUsages = groupUsageReferences(profiles.value, group.id, mainMode.value);
    const runUsages = effectiveProfiles !== profiles.value
      ? groupUsageReferences(effectiveProfiles, group.id, mainMode.value)
      : savedUsages;
    const usageKeySet = new Set();
    const usages = [];
    for (const u of [...savedUsages, ...runUsages]) {
      const uk = `${u.scope}:${u.cardId || ''}:${u.ruleId || ''}`;
      if (!usageKeySet.has(uk)) {
        usageKeySet.add(uk);
        usages.push(u);
      }
    }
    const activeUsages = usages.filter((u) => u.active);
    const isManual = group.strategy === 'manual';
    const balTag = `bal_${group.id}`;
    const liveBalInfo = balMap[balTag] || null;
    const isReferenced = activeUsages.length > 0 || Boolean(liveBalInfo);
    const balInfo = liveBalInfo;
    const overrideTag = balInfo?.override_target || '';
    const principleTags = Array.isArray(balInfo?.principle_targets) ? balInfo.principle_targets : [];
    const firstLivePrinciple = group.strategy === 'round_robin'
      ? (principleTags.find((t) => { const o = obsMap.get(t); return !o || o.alive !== false; }) || principleTags[0] || '')
      : (principleTags[0] || '');
    const activeTag = isManual
      ? (overrideTag || evalRes.selectedMember?.tag || '')
      : (balInfo ? (overrideTag || firstLivePrinciple) : '');

    let aliveCount = 0;
    let probedCount = 0;
    const memberRows = evalRes.members.map((m) => {
      const obs = m.tag ? obsMap.get(m.tag) : null;
      if (obs) {
        probedCount++;
        if (obs.alive) aliveCount++;
      }
      const isOverride = Boolean(!isManual && m.tag && overrideTag && overrideTag === m.tag);
      const isAliveInObs = !obs || obs.alive !== false;
      const isActive = isManual
        ? Boolean(m.tag && activeTag && m.tag === activeTag)
        : Boolean(
            m.tag && (
              isOverride ||
              (!overrideTag && principleTags.includes(m.tag) && (group.strategy !== 'round_robin' || isAliveInObs))
            )
          );
      const rttRaw = obs ? (obs.alive ? String(obs.delay_ms) : 'failed') : (m.node?.latency || '');
      const lat = formatLatency(rttRaw);
      const isOffline = Boolean((obs && !obs.alive) || lat.level === 'bad');
      const displayLatText = !m.tag ? '不可用' : ((obs && !obs.alive) ? '离线' : (lat.text || '--'));
      return {
        ...m,
        obs,
        isOverride,
        isActive,
        isOffline,
        lat,
        displayLatText,
      };
    });

    const activeMember = activeTag ? (memberRows.find((m) => m.tag === activeTag) || null) : null;
    const activeInRuntime = Boolean(balInfo);
    const strategy = getGroupStrategyInfo(group.strategy);

    // Card summary RTT: prefer active member's RTT; fallback to lowest member RTT
    let displayLat = activeMember ? activeMember.lat : formatLatency('');
    let displayObs = activeMember?.obs || null;
    if (displayLat.level === 'na') {
      let bestMs = Infinity;
      for (const m of memberRows) {
        const ms = m.obs?.alive ? m.obs.delay_ms : parseNumericMs(m.node?.latency);
        if (ms !== null && ms < bestMs) {
          bestMs = ms;
          displayLat = formatLatency(String(ms));
          displayObs = m.obs || null;
        }
      }
    }

    return {
      vSeq: idx + 1,
      group,
      strategy,
      isManual,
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
      displayLat,
      displayObs,
    };
  });
});

const filteredVNodes = computed(() => {
  const q = search.value.trim().toLowerCase();
  if (!q) return evaluatedVNodes.value;
  return evaluatedVNodes.value.filter((item) => {
    const g = item.group;
    const hay = `v${item.vSeq} ${g.name} ${item.strategy.label} ${item.memberRows.map((m) => m.label).join(' ')}`.toLowerCase();
    return hay.includes(q);
  });
});

const showVirtualSection = computed(() => {
  if (totalNodeCount.value === 0) return false;
  if (protoFilter.value || statusFilter.value !== 'all') return false;
  if (search.value.trim() && filteredVNodes.value.length === 0) return false;
  return true;
});

const hasActiveAutoVNodes = computed(() => evaluatedVNodes.value.some((x) => x.activeInRuntime && x.evalRes.validMembers.length > 1));

const vnodeDrawerGridRef = ref(null);
const VNODE_DRAWER_MAX_ROWS = 8;
let vnodeDrawerScrollRaf = 0;

function scrollExpandedVNodeActiveIntoView(force = false) {
  if (typeof window === 'undefined') return;
  const item = expandedVNodeItem.value;
  const wrap = vnodeDrawerGridRef.value;
  if (!item || !wrap) return;
  const cards = wrap.querySelectorAll('.fss-vd-vm-tile');
  if (!cards.length) return;
  let cols = 4;
  try {
    const gtc = window.getComputedStyle(wrap).gridTemplateColumns || '';
    const parsedCols = gtc.trim().split(/\s+/).filter(Boolean).length;
    if (parsedCols >= 1 && parsedCols <= 8) cols = parsedCols;
  } catch { /* fallback 4 */ }
  const totalRows = Math.ceil(cards.length / cols);
  if (totalRows <= VNODE_DRAWER_MAX_ROWS || wrap.scrollHeight <= wrap.clientHeight + 1) {
    wrap.scrollTop = 0;
    return;
  }
  const activeId = String(item.activeMember?.nodeId || '');
  let activeIdx = activeId
    ? item.memberRows.findIndex((m) => String(m.nodeId) === activeId)
    : item.memberRows.findIndex((m) => m.isActive);
  if (activeIdx < 0) return;
  const activeEl = cards[activeIdx];
  if (!activeEl) return;
  const boxH = wrap.clientHeight;
  const elTop = activeEl.offsetTop;
  const elBottom = elTop + activeEl.offsetHeight;
  if (!force && elTop >= wrap.scrollTop && elBottom <= wrap.scrollTop + boxH) return;
  const activeRow = Math.floor(activeIdx / cols);
  const topRow = activeRow < VNODE_DRAWER_MAX_ROWS
    ? 0
    : Math.max(0, Math.min(totalRows - VNODE_DRAWER_MAX_ROWS, activeRow - 3));
  const anchorEl = cards[topRow * cols];
  wrap.scrollTop = anchorEl ? anchorEl.offsetTop : 0;
}

function scheduleScrollExpandedVNode(force = false) {
  if (typeof window === 'undefined') return;
  if (vnodeDrawerScrollRaf) cancelAnimationFrame(vnodeDrawerScrollRaf);
  vnodeDrawerScrollRaf = requestAnimationFrame(async () => {
    vnodeDrawerScrollRaf = 0;
    await nextTick();
    scrollExpandedVNodeActiveIntoView(force);
  });
}

const expandedVNodeItem = computed(() => {
  if (!expandedVNodeId.value) return null;
  return evaluatedVNodes.value.find((x) => x.group.id === expandedVNodeId.value) || null;
});

watch(expandedVNodeItem, (item, prev) => {
  if (!item) {
    quickAddOpen.value = false;
    quickAddSelectedIds.value = [];
    return;
  }
  if (!prev || prev.group.id !== item.group.id) {
    quickAddSelectedIds.value = [];
    scheduleScrollExpandedVNode(true);
  }
});

watch(quickAddOpen, (open) => {
  if (!open) quickAddSelectedIds.value = [];
});

watch(
  () => evaluatedVNodes.value.length,
  (len, prevLen) => {
    if (len === 0) {
      if (!collapsedSections.value.__vnodes__) {
        collapsedSections.value = { ...collapsedSections.value, __vnodes__: true };
      }
      return;
    }
    if (vnodeExpandAfterCreate) {
      vnodeExpandAfterCreate = false;
      if (collapsedSections.value.__vnodes__) {
        const next = { ...collapsedSections.value, __vnodes__: false };
        collapsedSections.value = next;
        savePersistedCollapseMap(next, true);
      }
    } else if (!prevLen) {
      const saved = loadPersistedCollapseMap();
      const wantCollapsed = Boolean(saved.__vnodes__);
      if (Boolean(collapsedSections.value.__vnodes__) !== wantCollapsed) {
        collapsedSections.value = { ...collapsedSections.value, __vnodes__: wantCollapsed };
      }
    }
  },
  { immediate: true },
);

const quickAddSourceOptions = computed(() => {
  const sections = nodesHostSnapshot.value?.sections || [];
  if (sections.length) {
    const out = [];
    let localCount = 0;
    for (const sec of sections) {
      const cnt = Array.isArray(sec.nodes) ? sec.nodes.length : 0;
      if (!cnt) continue;
      if (!sec.isSubscribe) {
        localCount += cnt;
      } else {
        const key = String(sec.key || `sub:${sec.label || ''}`);
        out.push({ value: key, label: String(sec.label || '订阅节点'), count: cnt });
      }
    }
    if (localCount > 0) out.unshift({ value: '__local__', label: '本地节点', count: localCount });
    return out;
  }
  const seen = new Map();
  let localCount = 0;
  for (const n of displayNodes.value || []) {
    const g = String(n.group || '').trim();
    if (!g) localCount++;
    else seen.set(g, (seen.get(g) || 0) + 1);
  }
  const out = [...seen.entries()].map(([g, count]) => ({ value: g, label: g, count }));
  if (localCount > 0) out.unshift({ value: '__local__', label: '本地节点', count: localCount });
  return out;
});

const quickAddNodePool = computed(() => {
  const sections = nodesHostSnapshot.value?.sections || [];
  const byId = new Map((displayNodes.value || []).map((n) => [String(n.id), n]));
  if (!sections.length) {
    return (displayNodes.value || []).map((n) => {
      const g = String(n.group || '').trim();
      return {
        ...n,
        sourceKey: g || '__local__',
        sourceLabel: g || '本地节点',
      };
    });
  }
  const merged = [];
  const seenIds = new Set();
  for (const sec of sections) {
    const isSub = Boolean(sec.isSubscribe);
    const sourceKey = isSub ? String(sec.key || `sub:${sec.label || ''}`) : '__local__';
    const sourceLabel = isSub ? String(sec.label || '订阅节点') : '本地节点';
    for (const hn of sec.nodes || []) {
      const nid = String(hn.id || '');
      if (!nid || seenIds.has(nid)) continue;
      seenIds.add(nid);
      const cat = byId.get(nid);
      merged.push(
        cat
          ? { ...cat, latency: cat.latency || hn.latency || '', sourceKey, sourceLabel }
          : {
              id: nid,
              identity: String(hn.identity || ''),
              name: String(hn.name || `节点 #${nid}`),
              type: Number(hn.type),
              typeName: String(hn.typeLabel || ''),
              group: sourceLabel,
              ss_obfs: String(hn.ss_obfs || ''),
              shuntSupported: hn.shuntSupported !== false,
              cfgErr: hn.cfgErr || null,
              latency: hn.latency || '',
              sourceKey,
              sourceLabel,
            }
      );
    }
  }
  for (const n of displayNodes.value || []) {
    const nid = String(n.id || '');
    if (!nid || seenIds.has(nid)) continue;
    seenIds.add(nid);
    const g = String(n.group || '').trim();
    merged.push({ ...n, sourceKey: g || '__local__', sourceLabel: g || '本地节点' });
  }
  return merged;
});

const quickAddSelectedSet = computed(() => new Set(quickAddSelectedIds.value));

const quickAddCandidates = computed(() => {
  const item = expandedVNodeItem.value;
  if (!item) return [];
  const existingIds = new Set((item.group.members || []).map((m) => String(m.node_id || '')));
  const q = quickAddSearch.value.trim().toLowerCase();
  const gFilter = quickAddGroupFilter.value;
  return quickAddNodePool.value
    .filter((n) => {
      if (!isNodeEligibleForGroup(n, capabilities.value)) return false;
      if (existingIds.has(String(n.id))) return false;
      if (gFilter && n.sourceKey !== gFilter) return false;
      if (!q) return true;
      return `${n.name} ${n.sourceLabel || ''} ${n.typeName || ''} #${displayIdx(n.id)}`.toLowerCase().includes(q);
    })
    .slice(0, 60);
});

// ==================== Virtual Node Actions (Immediate Save/Apply) ====================

function ensureGroupList() {
  if (!Array.isArray(profiles.value.node_groups)) profiles.value.node_groups = [];
  return profiles.value.node_groups;
}

async function openCreateGroup(preset = null) {
  if (!catalogReady.value) await ensureCatalogReady();
  if (preset === 'failover') {
    const cur = displayCurrentNode.value;
    const g = createNodeGroup({
      id: '',
      name: '主备容灾',
      strategy: 'failover',
      members: cur ? [{ node_id: String(cur.id), identity: String(cur.identity || ''), label_snapshot: String(cur.name || '') }] : [],
    });
    g.id = '';
    groupModal.value = { open: true, group: g };
  } else {
    groupModal.value = { open: true, group: null };
  }
}

async function openEditGroup(group) {
  if (!catalogReady.value) await ensureCatalogReady();
  groupModal.value = { open: true, group };
}

async function handleSaveGroup(saved) {
  const list = ensureGroupList();
  const prevGroups = JSON.parse(JSON.stringify(list));
  const prevMain = profiles.value.main_target
    ? JSON.parse(JSON.stringify(profiles.value.main_target))
    : null;
  const next = createNodeGroup({ ...saved, id: saved.id || uid('grp') });
  const idx = list.findIndex((g) => g.id === next.id);
  if (idx >= 0) {
    list.splice(idx, 1, next);
    if (profiles.value.main_target?.kind === 'group' && profiles.value.main_target.group_id === next.id) {
      profiles.value.main_target = {
        kind: 'group',
        group_id: next.id,
        label_snapshot: sanitizeSingleLineText(next.name || next.id).trim(),
      };
    }
  } else {
    vnodeExpandAfterCreate = true;
    list.push(next);
  }
  groupModal.value.open = false;
  const ok = await commitProfilesImmediate();
  if (ok === false) {
    vnodeExpandAfterCreate = false;
    profiles.value.node_groups = prevGroups;
    if (prevMain) profiles.value.main_target = prevMain;
    else delete profiles.value.main_target;
  }
}

function toggleVNodeExpand(gid) {
  if (expandedVNodeId.value === gid) {
    expandedVNodeId.value = '';
    quickAddOpen.value = false;
    quickAddSelectedIds.value = [];
  } else {
    expandedVNodeId.value = gid;
    quickAddOpen.value = false;
    quickAddSearch.value = '';
    quickAddGroupFilter.value = '';
    quickAddSelectedIds.value = [];
  }
}

async function toggleQuickAddDrawer() {
  if (!quickAddOpen.value && !catalogReady.value) await ensureCatalogReady();
  quickAddOpen.value = !quickAddOpen.value;
  if (!quickAddOpen.value) quickAddSelectedIds.value = [];
}

async function openQuickAddForVNode(gid) {
  if (!catalogReady.value) await ensureCatalogReady();
  if (collapsedSections.value['__vnodes__']) {
    const next = { ...collapsedSections.value, __vnodes__: false };
    collapsedSections.value = next;
    savePersistedCollapseMap(next, evaluatedVNodes.value.length > 0);
  }
  expandedVNodeId.value = gid;
  quickAddOpen.value = true;
  quickAddSearch.value = '';
  quickAddGroupFilter.value = '';
  quickAddSelectedIds.value = [];
}

function focusVNode(gid) {
  if (collapsedSections.value['__vnodes__']) {
    const next = { ...collapsedSections.value, __vnodes__: false };
    collapsedSections.value = next;
    savePersistedCollapseMap(next, evaluatedVNodes.value.length > 0);
  }
  expandedVNodeId.value = gid;
  quickAddOpen.value = false;
  quickAddSelectedIds.value = [];
  if (scrollBoxRef.value) scrollBoxRef.value.scrollTop = 0;
}

function onVNodeCardClick(item) {
  if (batchMode.value) return;
  if (!item.evalRes.validMembers.length) {
    showBanner('warn', `虚拟节点「${item.group.name}」暂无可用成员节点，请先添加成员。`);
    return;
  }
  suppressNextAutoScroll = true;
  setTimeout(() => { suppressNextAutoScroll = false; }, 120);
  if (item.group.id === appliedMainGroupId.value) {
    pendingMainGroupId.value = null;
    host.value?.cancelSelection?.();
  } else {
    pendingMainGroupId.value = item.group.id;
  }
}

function toggleQuickAddNode(item, node) {
  if (saving.value || isReadOnlyBlocked.value || !item || !node) return;
  const nid = String(node.id);
  const idx = quickAddSelectedIds.value.indexOf(nid);
  if (idx >= 0) {
    quickAddSelectedIds.value = quickAddSelectedIds.value.filter((x) => x !== nid);
    return;
  }
  const maxCap = getGroupMemberCap(item.group.strategy, limits.value);
  const baseCount = (item.group.members || []).length;
  if (baseCount + quickAddSelectedIds.value.length >= maxCap) {
    showBanner('warn', `单个虚拟节点最多包含 ${maxCap} 个成员。`);
    return;
  }
  quickAddSelectedIds.value = [...quickAddSelectedIds.value, nid];
}

async function commitQuickAddMembers(item) {
  if (saving.value || isReadOnlyBlocked.value || !item || !quickAddSelectedIds.value.length) return;
  const maxCap = getGroupMemberCap(item.group.strategy, limits.value);
  const nodeById = new Map((displayNodes.value || []).map((n) => [String(n.id), n]));
  const picked = quickAddSelectedIds.value
    .map((id) => nodeById.get(String(id)))
    .filter(Boolean);
  if (!picked.length) {
    quickAddSelectedIds.value = [];
    return;
  }

  const prevGroup = JSON.parse(JSON.stringify(item.group));
  let addedCount = 0;
  if (!Array.isArray(item.group.members)) item.group.members = [];
  const seen = new Set(item.group.members.map((m) => String(m.node_id || '')));
  for (const node of picked) {
    if (item.group.members.length >= maxCap) break;
    const nid = String(node.id);
    if (seen.has(nid)) continue;
    seen.add(nid);
    const mObj = {
      node_id: nid,
      identity: sanitizeSingleLineText(node.identity || ''),
      label_snapshot: sanitizeSingleLineText(node.name || '').trim(),
    };
    item.group.members.push(mObj);
    if (item.isManual && !item.group.selected_member) {
      item.group.selected_member = { ...mObj };
    }
    addedCount++;
  }
  if (!addedCount) {
    quickAddSelectedIds.value = [];
    return;
  }

  quickAddOpen.value = false;
  quickAddSelectedIds.value = [];
  const ok = await commitProfilesImmediate();
  if (ok === false) {
    Object.assign(item.group, prevGroup);
    return;
  }
  notifyInfo(`已添加 ${addedCount} 个节点到虚拟节点「${item.group.name}」`);
}

function notifyWarn(text, duration = 3800) {
  if (typeof window !== 'undefined' && window.FssUi && typeof window.FssUi.msg === 'function') {
    window.FssUi.msg(text, { tone: 'warn', duration });
  }
  showBanner('warn', text, { duration });
}

function notifyInfo(text, duration = 2600) {
  if (typeof window !== 'undefined' && window.FssUi && typeof window.FssUi.msg === 'function') {
    window.FssUi.msg(text, { tone: 'info', duration });
  }
  showBanner('info', text, { duration });
}

async function confirmAction(title, message, opts = {}) {
  if (typeof window !== 'undefined' && window.FssUi && typeof window.FssUi.confirm === 'function') {
    return await window.FssUi.confirm(title, message, opts);
  }
  if (typeof window !== 'undefined' && typeof window.confirm === 'function') {
    const extra = Array.isArray(opts.items) && opts.items.length ? `\n\n${opts.items.map((x) => `• ${x}`).join('\n')}` : '';
    return window.confirm(`${message}${extra}`);
  }
  return true;
}

function stripNodeFromVirtualGroups(nodeIds) {
  const idSet = new Set((nodeIds || []).map((x) => String(x || '')).filter(Boolean));
  if (!idSet.size) return { changed: false, clearedMainGroup: '' };
  const nodeIdentSet = new Set(
    allNodesFlat.value
      .filter((n) => idSet.has(String(n.id)))
      .map((n) => String(n.identity || ''))
      .filter(Boolean)
  );
  const matchesTarget = (refObj) => {
    if (!refObj || typeof refObj !== 'object') return false;
    if (refObj.node_id && idSet.has(String(refObj.node_id))) return true;
    if (refObj.identity && nodeIdentSet.has(String(refObj.identity))) return true;
    return false;
  };
  let changed = false;
  let clearedMainGroup = '';
  const remainingNodes = (displayNodes.value || []).filter((n) => !idSet.has(String(n.id)));
  for (const g of profiles.value.node_groups || []) {
    if (Array.isArray(g.members)) {
      const before = g.members.length;
      g.members = g.members.filter((m) => !matchesTarget(m));
      if (g.members.length !== before) changed = true;
    }
    if (g.selected_member && matchesTarget(g.selected_member)) {
      const evalNext = evaluateGroupMembers(g, remainingNodes, { capabilities: capabilities.value, limits: limits.value });
      const first = evalNext.validMembers[0] || null;
      g.selected_member = first
        ? {
            node_id: String(first.nodeId),
            identity: sanitizeSingleLineText(first.identity || ''),
            label_snapshot: sanitizeSingleLineText(first.label || '').trim(),
          }
        : null;
      changed = true;
    }
    if (g.fallback_mode === 'node' && g.fallback_target && matchesTarget(g.fallback_target)) {
      g.fallback_mode = 'first_member';
      g.fallback_target = null;
      changed = true;
    }
    if (profiles.value.main_target?.kind === 'group' && profiles.value.main_target.group_id === g.id) {
      const evalAfter = evaluateGroupMembers(g, remainingNodes, { capabilities: capabilities.value, limits: limits.value });
      if (!evalAfter.validMembers.length) {
        delete profiles.value.main_target;
        clearedMainGroup = g.name || g.id;
        changed = true;
      }
    }
  }
  return { changed, clearedMainGroup };
}

async function removeMemberFromVNode(item, member) {
  if (saving.value || isReadOnlyBlocked.value || !item || !member) return;
  const nodeId = String(member.nodeId || '');
  const label = String(member.label || `节点 #${nodeId}`);
  const isMainExit = profiles.value.main_target?.kind === 'group' && profiles.value.main_target.group_id === item.group.id;
  const isLastValid = Boolean(member.tag) && item.evalRes.validMembers.length <= 1;

  if (rawState.value.enabled && item.usages.length > 0 && isLastValid) {
    notifyWarn('插件正在运行，正在使用的虚拟节点至少需要保留 1 个有效成员；请先添加其他成员或停用插件。');
    return;
  }

  let clearMainTarget = false;
  if (isLastValid && isMainExit) {
    const ok = await confirmAction(
      '移出最后一个成员',
      `移出「${label}」后，虚拟节点「${item.group.name}」将没有可用成员，且全局主出口会清空为「主节点待选」。确认继续吗？`,
      { tone: 'warn', confirmText: '确认移出' }
    );
    if (!ok) return;
    clearMainTarget = true;
  }

  const prevGroup = JSON.parse(JSON.stringify(item.group));
  const prevMain = profiles.value.main_target ? JSON.parse(JSON.stringify(profiles.value.main_target)) : null;
  const rollback = () => {
    Object.assign(item.group, prevGroup);
    if (prevMain) profiles.value.main_target = prevMain;
    else delete profiles.value.main_target;
  };

  const arr = item.group.members || [];
  const idx = arr.findIndex((m) => String(m.node_id) === nodeId || (member.identity && m.identity === member.identity));
  if (idx < 0) return;
  arr.splice(idx, 1);
  if (item.isManual && String(item.group.selected_member?.node_id || '') === nodeId) {
    item.group.selected_member = arr[0] ? { ...arr[0] } : null;
  }

  if (clearMainTarget) {
    delete profiles.value.main_target;
    if (pendingMainGroupId.value === item.group.id) pendingMainGroupId.value = null;
  }

  const ok = await commitProfilesImmediate();
  if (ok === false) {
    rollback();
    return;
  }
  notifyInfo(`已将「${label}」移出虚拟节点「${item.group.name}」（原节点保留在节点列表中）`);
}

function onVNodeMemberTileClick(item, member) {
  if (!item || !member || !member.tag || isReadOnlyBlocked.value) return;
  if (item.isManual) {
    selectManualVNodeMember(item, member);
    return;
  }
  if (item.activeInRuntime && overridingGroupId.value !== item.group.id) {
    overrideGroup(item.group.id, member.isOverride ? '' : member.tag);
  }
}

async function selectManualVNodeMember(item, member) {
  if (!item.isManual || !member.tag || saving.value || isReadOnlyBlocked.value || overridingGroupId.value === item.group.id) return;
  if (member.isActive) return;
  if (runtimeState.value !== 'disabled' && item.balInfo) {
    const res = await overrideGroup(item.group.id, member.tag);
    if (!res?.ok) {
      notifyWarn(res?.message || '切换虚拟节点成员失败，请检查配置。');
    }
    return;
  }
  const prevSelected = item.group.selected_member
    ? JSON.parse(JSON.stringify(item.group.selected_member))
    : null;
  item.group.selected_member = {
    node_id: String(member.nodeId),
    identity: sanitizeSingleLineText(member.identity || ''),
    label_snapshot: sanitizeSingleLineText(member.label || '').trim(),
  };
  const ok = await commitProfilesImmediate();
  if (ok === false) {
    item.group.selected_member = prevSelected;
  }
}

async function duplicateVNode(item) {
  if (saving.value || isReadOnlyBlocked.value) return;
  const maxGroups = Number(limits.value?.maxGroups || 16);
  const list = ensureGroupList();
  if (list.length >= maxGroups) {
    showBanner('warn', `虚拟节点数量已达上限（${maxGroups} 个）。`);
    return;
  }
  const prevGroups = JSON.parse(JSON.stringify(list));
  const copy = cloneNodeGroup(item.group);
  list.push(copy);
  const ok = await commitProfilesImmediate();
  if (ok === false) {
    profiles.value.node_groups = prevGroups;
  }
}

async function deleteVNode(item) {
  if (saving.value || isReadOnlyBlocked.value) return;
  const gName = item.group.name || item.group.id;
  const usages = item.usages || groupUsageReferences(profiles.value, item.group.id, mainMode.value);
  const isMainExit = usages.some((u) => u.scope === 'main_target');
  const ruleUsages = usages.filter((u) => u.scope !== 'main_target');

  if (rawState.value.enabled) {
    if (isMainExit) {
      notifyWarn(`插件正在运行，虚拟节点「${gName}」正作为全局主节点使用，请先切换其他主节点或停用插件后再删除。`);
      return;
    }
    if (ruleUsages.length) {
      const names = ruleUsages.slice(0, 3).map((u) => u.label).join('、');
      notifyWarn(`插件正在运行，虚拟节点「${gName}」正被高级分流引用（${names}），请先调整分流规则或停用插件后再删除。`);
      return;
    }
    const ok = await confirmAction(
      '删除虚拟节点',
      `确认删除虚拟节点「${gName}」？（仅删除虚拟节点分组，不会删除其成员真实节点）`,
      { tone: 'danger', confirmText: '确认删除' }
    );
    if (!ok) return;
  } else {
    const impacts = [];
    if (isMainExit) {
      impacts.push('该虚拟节点为当前全局主出口：删除后将解除虚拟主出口绑定。');
    }
    if (ruleUsages.length) {
      const names = ruleUsages.slice(0, 3).map((u) => u.label).join('、');
      impacts.push(`被高级分流 ${ruleUsages.length} 处规则引用（${names}）：删除后这些规则将自动切回「跟随主节点」。`);
    }
    impacts.push('仅删除虚拟节点分组本身，成员真实节点会保留在节点列表中。');
    const ok = await confirmAction(
      '删除虚拟节点',
      `确认删除虚拟节点「${gName}」？`,
      { tone: isMainExit || ruleUsages.length ? 'warn' : 'danger', items: impacts, confirmText: '确认删除' }
    );
    if (!ok) return;
  }

  const prevProfiles = JSON.parse(JSON.stringify(profiles.value));
  const list = ensureGroupList();
  const idx = list.findIndex((g) => g.id === item.group.id);
  if (idx < 0) return;
  list.splice(idx, 1);

  if (profiles.value.main_target?.kind === 'group' && profiles.value.main_target.group_id === item.group.id) {
    delete profiles.value.main_target;
  }
  const orderKey = `group:${item.group.id}`;
  const cleanTree = (tree) => {
    if (!tree || typeof tree !== 'object') return;
    if (tree.default_target?.kind === 'group' && tree.default_target.group_id === item.group.id) {
      tree.default_target = { kind: 'main' };
    }
    for (const r of tree.rules || []) {
      if (r.target?.kind === 'group' && r.target.group_id === item.group.id) {
        r.target = { kind: 'main' };
      }
    }
    if (Array.isArray(tree.outbound_order)) {
      tree.outbound_order = tree.outbound_order.filter((k) => k !== orderKey);
    }
  };
  cleanTree(profiles.value.remaining_xray);
  for (const d of profiles.value.devices || []) cleanTree(d);

  if (expandedVNodeId.value === item.group.id) expandedVNodeId.value = '';
  if (pendingMainGroupId.value === item.group.id) pendingMainGroupId.value = null;
  const savedOk = await commitProfilesImmediate();
  if (savedOk === false) {
    profiles.value = prevProfiles;
  }
}

// ==================== Clash proxy-groups Import ====================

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

async function confirmClashImport() {
  const res = clashModal.value.parsed;
  if (!res || !clashModal.value.selected.size || saving.value) return;
  const list = ensureGroupList();
  const maxGroups = Number(limits.value?.maxGroups || 16);
  const remaining = Math.max(0, maxGroups - list.length);
  if (remaining <= 0) {
    clashModal.value.error = `虚拟节点数量已达上限（${maxGroups} 个），请先删除不需要的虚拟节点。`;
    return;
  }
  const picked = [];
  res.groups.forEach((item, idx) => {
    if (clashModal.value.selected.has(idx)) picked.push(item.group);
  });
  const toAdd = picked.slice(0, remaining);
  const prevGroups = JSON.parse(JSON.stringify(list));
  const existingNames = new Set(list.map((g) => g.name));
  for (const g of toAdd) {
    const baseName = sanitizeSingleLineText(g.name || '导入虚拟节点').trim() || '导入虚拟节点';
    let finalName = baseName;
    let suffix = 2;
    while (existingNames.has(finalName)) {
      finalName = `${truncateSingleLineText(baseName, 42)} (${suffix++})`;
    }
    existingNames.add(finalName);
    list.push(createNodeGroup({ ...g, id: uid('grp'), name: finalName }));
  }
  if (toAdd.length > 0) vnodeExpandAfterCreate = true;
  clashModal.value.open = false;
  const ok = await commitProfilesImmediate();
  if (ok === false) {
    vnodeExpandAfterCreate = false;
    profiles.value.node_groups = prevGroups;
  }
}

// ==================== Main Exit Apply (Virtual Node <-> Real Node) ====================

function handleCancelMainSwitch() {
  pendingMainGroupId.value = null;
  host.value?.cancelSelection?.();
}

async function handleApplyMainExit() {
  if (applyingMainExit.value || saving.value) return;
  // Subcase 1: User selected a Virtual Node as the new main exit
  if (pendingMainGroupId.value) {
    const gid = pendingMainGroupId.value;
    const grp = nodeGroups.value.find((g) => g.id === gid);
    if (!grp) {
      pendingMainGroupId.value = null;
      return;
    }
    const prevMain = profiles.value.main_target
      ? JSON.parse(JSON.stringify(profiles.value.main_target))
      : null;
    applyingMainExit.value = true;
    try {
      profiles.value.main_target = {
        kind: 'group',
        group_id: grp.id,
        label_snapshot: sanitizeSingleLineText(grp.name || grp.id).trim(),
      };
      const ok = await commitProfilesImmediate();
      if (ok !== false) {
        pendingMainGroupId.value = null;
      } else if (prevMain) {
        profiles.value.main_target = prevMain;
      } else {
        delete profiles.value.main_target;
      }
    } finally {
      applyingMainExit.value = false;
    }
    return;
  }

  // Subcase 2: User was on a Virtual Node and clicked a Real Node to switch back
  if (pendingMainGroupId.value === '' && appliedMainGroupId.value) {
    const prevMain = profiles.value.main_target
      ? JSON.parse(JSON.stringify(profiles.value.main_target))
      : null;
    const targetRealId = selectedId.value ? String(selectedId.value) : '';
    applyingMainExit.value = true;
    try {
      delete profiles.value.main_target;
      const ok = await commitProfilesImmediate(targetRealId ? { mainNodeId: targetRealId } : {});
      if (ok === false) {
        if (prevMain) profiles.value.main_target = prevMain;
        return;
      }
      pendingMainGroupId.value = null;
    } finally {
      applyingMainExit.value = false;
    }
    return;
  }

  // Subcase 3: Standard Real Node apply
  host.value?.applySelected?.();
}

// ==================== Real Nodes Logic ====================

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
  if (n.isPureSocks && !n.isCnNode) return { text: '不直测', cls: 'is-muted', tip: '纯 SOCKS5 节点请作为链式代理落地节点测速' };
  if (n.needsEnableForTest) return { text: '需启用', cls: 'is-muted is-need-enable', tip: '该节点所属机场依赖专属节点 DNS，请先启用插件后再测速' };
  const raw = String(n.latency || '').trim();
  const cnSuffix = n.isCnNode ? ' · 国内网址测速' : '';
  if (!raw || raw.toLowerCase() === 'need_enable') return { text: '', cls: '', tip: `点击测试此节点延迟${cnSuffix}` };
  if (isTransientLat(raw)) return { text: raw === 'testing' ? '测速中' : raw, cls: 'is-busy', tip: '测速进行中...' };
  const fmt = formatLatency(raw);
  const clsMap = { fast: 'is-fast', good: 'is-good', mid: 'is-mid', bad: 'is-err', na: 'is-muted' };
  return { text: fmt.text, cls: clsMap[fmt.level] || 'is-muted', tip: `最新延迟：${fmt.text}${cnSuffix}（点击重新测速）` };
}

function protoToneClass(typeLabel) {
  const t = String(typeLabel || '').toLowerCase();
  if (t.includes('vless')) return 'is-vless';
  if (t.includes('vmess')) return 'is-vmess';
  if (t.includes('trojan')) return 'is-trojan';
  if (t.includes('hy2') || t.includes('hysteria')) return 'is-hy2';
  if (t.includes('anytls')) return 'is-anytls';
  if (t.includes('mieru')) return 'is-mieru';
  if (t.includes('wireguard')) return 'is-wireguard';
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
      showLocalAddGhost: !sec.isSubscribe,
      nodes: list,
      visibleNodes: list.slice(0, limit),
      hiddenCount: Math.max(0, list.length - limit),
      aliveCount: alive,
      fastestMs: fastest,
      allBatchSelected: list.length > 0 && list.every((n) => selectedBatchIds.value.has(n.id)),
    });
  }
  if (!q && !pf && sf === 'all' && totalNodeCount.value > 0 && !out.some((s) => !s.isSubscribe)) {
    out.unshift({
      key: EMPTY_LOCAL_SECTION_KEY,
      label: '本地节点',
      isSubscribe: false,
      showLocalAddGhost: true,
      profileId: '',
      needEnableCount: 0,
      allNeedEnableForTest: false,
      nodes: [],
      visibleNodes: [],
      hiddenCount: 0,
      aliveCount: 0,
      fastestMs: null,
      allBatchSelected: false,
    });
  }
  return out;
});

const visibleTotalCount = computed(() => filteredSections.value.reduce((acc, s) => acc + s.nodes.length, 0));

const allCollapsed = computed(() => {
  const keys = filteredSections.value.map((s) => s.key);
  if (showVirtualSection.value && evaluatedVNodes.value.length > 0) keys.unshift('__vnodes__');
  return keys.length > 0 && keys.every((k) => collapsedSections.value[k]);
});

function toggleSection(key) {
  const next = { ...collapsedSections.value, [key]: !collapsedSections.value[key] };
  collapsedSections.value = next;
  savePersistedCollapseMap(next, evaluatedVNodes.value.length > 0);
}

function toggleCollapseAll() {
  const next = !allCollapsed.value;
  const hasVNodes = evaluatedVNodes.value.length > 0;
  const map = { ...collapsedSections.value, __vnodes__: hasVNodes ? next : true };
  for (const s of rawState.value.sections || []) map[s.key] = next;
  for (const s of filteredSections.value || []) map[s.key] = next;
  collapsedSections.value = map;
  savePersistedCollapseMap(map, hasVNodes);
}

const activeScrollTarget = computed(() => {
  const vgid = pendingMainGroupId.value
    ? String(pendingMainGroupId.value)
    : (pendingMainGroupId.value === '' ? '' : appliedMainGroupId.value);
  if (vgid) {
    return { kind: 'vnode', id: vgid, secKey: '__vnodes__', idx: 0, visibleLen: filteredVNodes.value.length };
  }
  const nid = selectedId.value || runningId.value;
  if (!nid) return null;
  for (const sec of filteredSections.value) {
    const idx = sec.nodes.findIndex((n) => n.id === nid);
    if (idx >= 0) return { kind: 'node', id: nid, secKey: sec.key, idx, visibleLen: sec.visibleNodes.length };
  }
  return null;
});

function cssEscapeAttr(val) {
  return String(val || '').replace(/\\/g, '\\\\').replace(/"/g, '\\"');
}

async function scrollToActiveNode() {
  if (typeof window === 'undefined') return;
  if (shellState.activeTab !== 1) return;
  const target = activeScrollTarget.value;
  if (!target) return;

  // Respect collapsed sections: never expand or scroll when the node's section is collapsed
  if (collapsedSections.value[target.secKey]) return;

  // Auto-reveal target node if it lies beyond the initial progressive slice (120)
  if (target.kind === 'node' && target.idx >= target.visibleLen) {
    const curLimit = expandedLimits.value[target.secKey] || SECTION_PAGE_SIZE;
    const nextLimit = Math.max(curLimit, target.idx + 24);
    if (nextLimit > curLimit) {
      expandedLimits.value = { ...expandedLimits.value, [target.secKey]: nextLimit };
      await nextTick();
    }
  }

  // Ensure scrollBoxMaxHeight is computed and committed before calculating scroll offsets
  measureScrollBox();
  await nextTick();

  const wrap = scrollBoxRef.value;
  if (!wrap) return;
  const wrapRect = wrap.getBoundingClientRect();
  if (wrapRect.width < 40 || wrapRect.height < 40) return;

  const selector = target.kind === 'vnode'
    ? `[data-fss-vnode-id="${cssEscapeAttr(target.id)}"]`
    : `[data-fss-node-id="${cssEscapeAttr(target.id)}"]`;
  const nodeEl = wrap.querySelector(selector);
  if (!nodeEl) return;

  const secEl = nodeEl.closest('.fss-node-sec');
  const headEl = secEl ? secEl.querySelector('.fss-sec-head') : null;
  const nodeRect = nodeEl.getBoundingClientRect();
  if (nodeRect.height < 6) return;

  const boxH = wrap.clientHeight;
  const maxScroll = Math.max(0, wrap.scrollHeight - boxH);

  if (maxScroll > 2) {
    const secTop = secEl ? (secEl.getBoundingClientRect().top - wrapRect.top + wrap.scrollTop) : 0;
    const nodeTop = nodeRect.top - wrapRect.top + wrap.scrollTop;
    const nodeBottom = nodeTop + nodeRect.height;
    const headH = headEl ? headEl.getBoundingClientRect().height : 0;

    let nextTop;
    if (secEl && (nodeBottom - secTop + 8) <= boxH) {
      // Group header + active node fit together in viewport -> align group header to top
      nextTop = secTop;
    } else {
      // Cannot fit both group header and active node -> center active node below sticky header
      const nodeCenter = nodeTop + nodeRect.height / 2;
      nextTop = nodeCenter - headH - (boxH - headH) / 2;
    }
    wrap.scrollTop = Math.round(Math.max(0, Math.min(maxScroll, nextTop)));
    return;
  }

  // Non-scrollable inner box (e.g. very large maxRows): only adjust page scroll if active node is outside viewport
  const vh = window.innerHeight || 0;
  if (vh > 100 && (nodeRect.top < 12 || nodeRect.bottom > vh - 12)) {
    const secTopDoc = secEl ? (secEl.getBoundingClientRect().top + window.scrollY) : 0;
    const nodeTopDoc = nodeRect.top + window.scrollY;
    const nodeBottomDoc = nodeTopDoc + nodeRect.height;
    const nextY = (secEl && (nodeBottomDoc - secTopDoc + 24) <= vh)
      ? Math.max(0, secTopDoc - 12)
      : Math.max(0, nodeTopDoc + nodeRect.height / 2 - vh / 2);
    window.scrollTo({ top: Math.round(nextY), behavior: 'auto' });
  }
}

function scheduleScrollToActiveNode() {
  if (typeof window === 'undefined') return;
  if (activeScrollRaf) cancelAnimationFrame(activeScrollRaf);
  activeScrollRaf = requestAnimationFrame(() => {
    activeScrollRaf = 0;
    scrollToActiveNode();
  });
}

watch(
  () => shellState.activeTab,
  (tab) => {
    if (tab === 1) scheduleScrollToActiveNode();
  },
  { flush: 'post' },
);

watch(
  () => [
    activeScrollTarget.value?.kind || '',
    activeScrollTarget.value?.id || '',
    activeScrollTarget.value?.secKey || '',
    viewMode.value,
    tableTargetRows.value,
  ],
  ([_kind, id], prev) => {
    if (!id || shellState.activeTab !== 1) return;
    if (suppressNextAutoScroll) {
      suppressNextAutoScroll = false;
      return;
    }
    const prevId = prev ? prev[1] : '';
    const viewChanged = Boolean(prev && (prev[3] !== viewMode.value || prev[4] !== tableTargetRows.value));
    if (!hasAutoScrolledInitial || id !== prevId || viewChanged) {
      hasAutoScrolledInitial = true;
      scheduleScrollToActiveNode();
    }
  },
  { flush: 'post' },
);

function showMoreInSection(key, total) {
  expandedLimits.value = { ...expandedLimits.value, [key]: total };
}

function onCardClick(n) {
  if (batchMode.value) {
    toggleBatchNode(n.id);
    return;
  }
  if (n.id !== selectedId.value || appliedMainGroupId.value) {
    suppressNextAutoScroll = true;
    setTimeout(() => { suppressNextAutoScroll = false; }, 120);
  }
  if (appliedMainGroupId.value) {
    pendingMainGroupId.value = '';
  } else {
    pendingMainGroupId.value = null;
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

async function createGroupFromBatch() {
  const picked = allNodesFlat.value.filter((n) => selectedBatchIds.value.has(n.id));
  if (!picked.length) return;
  const eligible = [];
  let skippedNaive = 0;
  for (const n of picked) {
    if (isNodeEligibleForGroup(n, capabilities.value)) eligible.push(n);
    else skippedNaive++;
  }
  if (!eligible.length) {
    showBanner('warn', '所选节点均不可加入虚拟节点（例如 NaïveProxy 暂不支持并发组）。');
    return;
  }
  const cap = getGroupMemberCap('least_load', limits.value);
  const trimmed = eligible.slice(0, cap);
  const draft = createNodeGroup({
    id: '',
    name: '',
    strategy: 'least_load',
    members: trimmed.map((n) => ({
      node_id: n.id,
      identity: n.identity || '',
      label_snapshot: n.name || '',
    })),
    probe: { ...DEFAULT_GROUP_PROBE },
  });
  draft.id = '';
  if (skippedNaive > 0) {
    showBanner('info', `已自动排除 ${skippedNaive} 个不支持入组的节点，正在打开虚拟节点向导...`);
  }
  batchMode.value = false;
  selectedBatchIds.value = new Set();
  if (!catalogReady.value) await ensureCatalogReady();
  groupModal.value = { open: true, group: draft };
}

function handleSyncSectionSubscribe(sec) {
  if (testBusy.value) {
    notifyBusyAction('更新订阅');
    return;
  }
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
  [viewMode, tableTargetRows, filteredSections, filteredVNodes, expandedVNodeId, quickAddOpen, collapsedSections, expandedLimits, scrollBoxRef],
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

function findChainReferencingNodes(nodeId) {
  const sid = String(nodeId || '');
  if (!sid) return [];
  return allNodesFlat.value.filter(
    (item) => item.type === 10 && (String(item.chainRelayId || '') === sid || String(item.chainLandingId || '') === sid)
  );
}

async function deleteSingleNode(n) {
  if (deletingSet.value.has(n.id)) return;
  if (testBusy.value) {
    notifyBusyAction('删除节点');
    return;
  }
  const isPhysicalMain = !appliedMainGroupId.value && (
    n.id === runningId.value || String(displayCurrentNode.value?.id || '') === n.id
  );
  const chainRefs = findChainReferencingNodes(n.id);
  const refs = nodeReferenceMap.value.get(n.id) || { groups: [], groupDetails: [], rules: [] };
  const shuntRules = refs.rules || [];
  const vnodeDetails = refs.groupDetails || [];
  const activeVNodes = vnodeDetails.filter((g) => g.isGroupUsed);
  const idleVNodes = vnodeDetails.filter((g) => !g.isGroupUsed);

  if (rawState.value.enabled) {
    if (isPhysicalMain) {
      notifyWarn(`插件正在运行，节点【${n.name}】为当前主节点，请先切换其他主节点或停用插件后再删除。`);
      return;
    }
    if (shuntRules.length) {
      const where = shuntRules.slice(0, 3).join('、');
      notifyWarn(`插件正在运行，节点【${n.name}】正被高级分流引用（${where}），请先调整分流规则或停用插件后再删除。`);
      return;
    }
    if (activeVNodes.length) {
      const gnames = activeVNodes.slice(0, 3).map((g) => `「${g.groupName}」`).join('、');
      notifyWarn(`插件正在运行，节点【${n.name}】属于正在使用的虚拟节点 ${gnames}，请先在虚拟节点中移出该成员或停用插件后再删除。`);
      return;
    }
    if (chainRefs.length) {
      const names = chainRefs.slice(0, 3).map((x) => x.name || `#${displayIdx(x.id)}`).join('、');
      notifyWarn(`节点【${n.name}】正被链式节点（${names}）引用，请先调整或删除对应链式节点。`);
      return;
    }
    if (idleVNodes.length) {
      const gnames = idleVNodes.map((g) => `「${g.groupName}」`).join('、');
      const ok = await confirmAction(
        '节点属于虚拟节点成员',
        `节点【${n.name}】属于未在用虚拟节点 ${gnames} 的成员。确认删除该真实节点吗？（删除后将自动从对应虚拟节点移出）`,
        { tone: 'warn', confirmText: '确认删除' }
      );
      if (!ok) return;
      const needsExplicitClean = idleVNodes.some((g) => g.isMember || g.isSelectedManual || g.isFallback);
      if (needsExplicitClean && !isReadOnlyBlocked.value) {
        const prevProfiles = JSON.parse(JSON.stringify(profiles.value));
        const res = stripNodeFromVirtualGroups([n.id]);
        if (res.changed) {
          const saved = await commitProfilesImmediate();
          if (saved === false) {
            profiles.value = prevProfiles;
            return;
          }
        }
      }
    }
    host.value?.deleteNode?.(n.id);
    return;
  }

  // Plugin is stopped: allow deleting any node (including main, shunt-referenced, vnode member, chain-referenced)
  const impacts = [];
  if (isPhysicalMain) {
    impacts.push('该节点为当前主节点：删除后主节点槽位将清空，高级分流将显示为「主节点待选」。');
  }
  if (vnodeDetails.length) {
    const gnames = vnodeDetails.map((g) => `「${g.groupName}」`).join('、');
    impacts.push(`属于虚拟节点成员（${gnames}）：删除后将自动从对应虚拟节点中移出。`);
  }
  if (shuntRules.length) {
    impacts.push(`被高级分流引用（${shuntRules.slice(0, 3).join('、')}）：删除后对应规则出口将失效，启用前需重新指定。`);
  }
  if (chainRefs.length) {
    const names = chainRefs.slice(0, 3).map((x) => x.name || `#${displayIdx(x.id)}`).join('、');
    impacts.push(`被链式节点（${names}）引用：删除后该链式节点将变为断链状态。`);
  }
  if (impacts.length) {
    const ok = await confirmAction(
      '删除节点提示',
      `插件当前已停用，确认删除节点【${n.name}】吗？`,
      { tone: 'warn', items: impacts, confirmText: '确认删除' }
    );
    if (!ok) return;
  }

  const hasExplicitVNodeRef = vnodeDetails.some((g) => g.isMember || g.isSelectedManual || g.isFallback);
  if (hasExplicitVNodeRef && !isReadOnlyBlocked.value) {
    const prevProfiles = JSON.parse(JSON.stringify(profiles.value));
    const res = stripNodeFromVirtualGroups([n.id]);
    if (res.changed) {
      const saved = await commitProfilesImmediate();
      if (saved === false) profiles.value = prevProfiles;
    }
  }
  host.value?.deleteNode?.(n.id);
}

async function batchDeleteSelected() {
  if (!selectedBatchIds.value.size) return;
  if (testBusy.value) {
    notifyBusyAction('批量删除');
    return;
  }
  const safeIds = [];
  const blocked = [];
  const vnodeTouchedNames = new Set();
  let includesMain = false;
  let shuntTouchedCount = 0;
  let explicitVNodeCleanIds = [];

  for (const n of allNodesFlat.value) {
    if (!selectedBatchIds.value.has(n.id)) continue;
    const isPhysicalMain = !appliedMainGroupId.value && (
      n.id === runningId.value || String(displayCurrentNode.value?.id || '') === n.id
    );
    const hasChainRef = findChainReferencingNodes(n.id).length > 0;
    const refs = nodeReferenceMap.value.get(n.id) || { groups: [], groupDetails: [], rules: [] };
    const shuntRules = refs.rules || [];
    const vnodeDetails = refs.groupDetails || [];
    const activeVNodes = vnodeDetails.filter((g) => g.isGroupUsed);

    if (rawState.value.enabled) {
      if (isPhysicalMain) { blocked.push(`${n.name}(主节点)`); continue; }
      if (shuntRules.length) { blocked.push(`${n.name}(分流引用)`); continue; }
      if (activeVNodes.length) { blocked.push(`${n.name}(在用虚拟节点)`); continue; }
      if (hasChainRef) { blocked.push(`${n.name}(链式引用)`); continue; }
      if (vnodeDetails.length) {
        vnodeDetails.forEach((g) => vnodeTouchedNames.add(g.groupName));
        if (vnodeDetails.some((g) => g.isMember || g.isSelectedManual || g.isFallback)) {
          explicitVNodeCleanIds.push(n.id);
        }
      }
      safeIds.push(n.id);
    } else {
      if (isPhysicalMain) includesMain = true;
      if (shuntRules.length) shuntTouchedCount++;
      if (vnodeDetails.length) {
        vnodeDetails.forEach((g) => vnodeTouchedNames.add(g.groupName));
        if (vnodeDetails.some((g) => g.isMember || g.isSelectedManual || g.isFallback)) {
          explicitVNodeCleanIds.push(n.id);
        }
      }
      safeIds.push(n.id);
    }
  }
  if (!safeIds.length) {
    notifyWarn(`插件正在运行，所选节点均为主节点或已被分流/虚拟节点/链式引用，已跳过删除：${blocked.slice(0, 3).join('、')}`);
    return;
  }

  const items = [];
  if (blocked.length) items.push(`将自动跳过 ${blocked.length} 个运行中受保护节点（${blocked.slice(0, 3).join('、')}）。`);
  if (includesMain) items.push('包含当前主节点：删除后主节点槽位将清空为「主节点待选」。');
  if (vnodeTouchedNames.size) items.push(`将自动从虚拟节点（${[...vnodeTouchedNames].slice(0, 4).join('、')}）中移出所含成员。`);
  if (shuntTouchedCount > 0) items.push(`包含 ${shuntTouchedCount} 个被高级分流引用的节点，启用插件前需重新指定相关规则出口。`);

  const ok = await confirmAction(
    '批量删除节点',
    `确认删除 ${safeIds.length} 个节点吗？`,
    { tone: items.length ? 'warn' : 'danger', items, confirmText: `确认删除 (${safeIds.length})` }
  );
  if (!ok) return;

  if (explicitVNodeCleanIds.length && !isReadOnlyBlocked.value) {
    const prevProfiles = JSON.parse(JSON.stringify(profiles.value));
    const res = stripNodeFromVirtualGroups(explicitVNodeCleanIds);
    if (res.changed) {
      const saved = await commitProfilesImmediate();
      if (saved === false) {
        profiles.value = prevProfiles;
        if (rawState.value.enabled) return;
      }
    }
  }
  host.value?.batchDeleteNodes?.(safeIds);
  selectedBatchIds.value = new Set();
  batchMode.value = false;
  if (blocked.length) {
    notifyInfo(`已提交删除 ${safeIds.length} 个节点，已保护 ${blocked.length} 个运行中或被引用的节点。`);
  }
}

function openSectionAirportDns(sec) {
  if (!sec?.airportDnsId) return;
  fssUi.openAirportDns({
    airportId: sec.airportDnsId,
    label: sec.label || '',
    profileId: sec.profileId || '',
  });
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
          <span class="fss-badge fss-badge--muted fss-mono">
            {{ totalNodeCount }} 节点<template v-if="evaluatedVNodes.length"> · {{ evaluatedVNodes.length }} 虚拟</template>
          </span>
          <button
            v-if="activeMainGroup"
            type="button"
            class="fss-status-pill fss-pill-btn"
            :class="rawState.enabled ? 'is-direct' : 'is-muted'"
            title="当前全局主出口为虚拟节点，点击展开查看成员"
            @click="focusVNode(activeMainGroup.id)"
          >
            <span class="fss-status-dot" />
            <span class="fss-pill-truncate">当前：{{ activeMainGroup.name }}</span>
          </button>
          <span v-else-if="rawState.enabled && runningNodeObj" class="fss-status-pill is-direct" :title="`当前主节点：${runningNodeObj.name}（${MODE_LABELS[mainMode] || `模式 ${mainMode}`}）`">
            <span class="fss-status-dot" />
            <span class="fss-pill-truncate">当前：{{ runningNodeObj.name }}</span>
          </span>
          <span v-else-if="!rawState.enabled" class="fss-status-pill" :class="runningNodeObj ? 'is-muted' : 'is-warn'">
            <span class="fss-status-dot" />
            <span>{{ runningNodeObj ? '插件已停用' : '插件已停用 · 主节点待选' }}</span>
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
              :class="{ 'is-need-enable-btn': rawState.allNeedEnableForTest, 'is-busy-disabled': testBusy }"
              :aria-disabled="testBusy"
              :title="testBusy ? '正在测速或删除节点，请稍候' : (rawState.allNeedEnableForTest ? '当前节点均依赖机场专属节点 DNS，请先启用插件后再测速' : (finishTimeText ? `对全部节点执行并行 Web 落地延迟测速（上次测速 ${finishTimeText}）` : '对全部节点执行并行 Web 落地延迟测速'))"
              @click="handleTestAll()"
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
                :class="{ 'is-busy-disabled': testBusy }"
                :aria-disabled="testBusy"
                @click="handleClearLatency()"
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

          <button
            v-if="totalNodeCount > 0"
            type="button"
            class="fss-btn fss-btn--sm"
            :class="hasPendingSwitch ? 'fss-btn--apply-pulse' : 'fss-btn--accent'"
            :disabled="applyingMainExit || saving"
            title="应用当前选中的主节点或虚拟节点"
            @click="handleApplyMainExit"
          >
            {{ applyingMainExit ? '应用中...' : '保存&amp;应用' }}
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
            placeholder="搜索节点名 / 虚拟节点 / 服务器 / 协议 / 编号..."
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
          <option value="referenced">已被虚拟节点/分流引用</option>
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

    <!-- Pending Main-Exit Switch Banner (Virtual Node OR Real Node) -->
    <div v-if="hasPendingSwitch && (pendingMainGroupObj || selectedNodeObj)" class="fss-switch-bar" role="status">
      <div class="fss-switch-txt">
        <span class="fss-switch-dot" :class="{ 'is-vnode': Boolean(pendingMainGroupObj) }" />
        <template v-if="pendingMainGroupObj">
          <span>已选中待切换主出口（虚拟节点）：<strong>{{ pendingMainGroupObj.name }}</strong></span>
          <span class="fss-badge fss-badge--muted">{{ getGroupStrategyInfo(pendingMainGroupObj.strategy).label }}</span>
        </template>
        <template v-else-if="selectedNodeObj">
          <span>已选中待切换主节点：<strong>{{ selectedNodeObj.name }}</strong></span>
          <span class="fss-badge fss-badge--muted">{{ selectedNodeObj.typeLabel }}</span>
        </template>
      </div>
      <div class="fss-switch-ops">
        <button type="button" class="fss-btn fss-btn--xs" :disabled="applyingMainExit || saving" @click="handleCancelMainSwitch">取消切换</button>
        <button type="button" class="fss-btn fss-btn--primary fss-btn--xs" :disabled="applyingMainExit || saving" @click="handleApplyMainExit">
          {{ applyingMainExit ? '应用中...' : '立即保存&amp;应用' }}
        </button>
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
    <section v-else-if="filteredSections.length === 0 && !showVirtualSection" class="fss-empty-nodes">
      <div class="fss-empty-title">没有符合筛选条件的节点</div>
      <p class="fss-empty-desc">当前共 {{ totalNodeCount }} 个节点，尝试放宽关键词或筛选条件。</p>
      <button type="button" class="fss-btn fss-btn--sm" @click="search = ''; protoFilter = ''; statusFilter = 'all'">重置筛选</button>
    </section>

    <!-- Collapsible Node Sections (Virtual Nodes FIRST, then Local & Subscriptions) -->
    <template v-else>
      <div v-if="visibleTotalCount !== totalNodeCount" class="fss-filter-summary">
        显示 <strong>{{ visibleTotalCount }}</strong> / {{ totalNodeCount }} 个物理节点
        <button type="button" class="fss-link-btn" @click="search = ''; protoFilter = ''; statusFilter = 'all'">清除筛选</button>
      </div>

      <div
        ref="scrollBoxRef"
        class="fss-sections-wrap"
        :class="{ 'is-scrollable': Boolean(scrollBoxMaxHeight) }"
        :style="scrollBoxMaxHeight ? { maxHeight: scrollBoxMaxHeight } : undefined"
      >
        <!-- ==================== VIRTUAL NODES SECTION (TOP, BEFORE 本地节点) ==================== -->
        <section
          v-if="showVirtualSection"
          data-fss-sec-key="__vnodes__"
          class="fss-node-sec is-vnode-sec"
          :class="{ 'is-collapsed': collapsedSections['__vnodes__'] }"
        >
          <div class="fss-sec-head is-vnode-head" @click="toggleSection('__vnodes__')">
            <div class="fss-sec-left">
              <span class="fss-sec-chevron is-vnode-chev">
                <FssIcon :name="collapsedSections['__vnodes__'] ? 'chevron-right' : 'chevron-down'" size="xs" />
              </span>
              <strong class="fss-sec-name">虚拟节点</strong>
              <span class="fss-sec-cnt fss-mono">{{ filteredVNodes.length }}</span>
              <span class="fss-vnode-hint-wrap" @click.stop>
                <HintLabel text="" hint-key="virtual_node_intro" />
              </span>
              <span v-if="evaluatedVNodes.length === 0" class="fss-vnode-subtip">
                多节点组合 · 自动容灾 / 优选 / 手动选择
              </span>
            </div>

            <div class="fss-sec-ops" @click.stop>
              <button
                v-if="hasActiveAutoVNodes"
                type="button"
                class="fss-btn fss-btn--xs"
                :disabled="probing"
                title="立即并行复测全部活跃虚拟节点的实时连接延迟"
                @click="probeGroups()"
              >
                <FssIcon name="speed" size="xs" />
                <span>{{ probing ? '复测中...' : '立即复测' }}</span>
              </button>
              <button
                v-if="nodeGroups.length"
                type="button"
                class="fss-btn fss-btn--xs"
                title="查看虚拟节点主出口切换与调度日志"
                @click="openVNodeLog(null)"
              >
                <FssIcon name="terminal" size="xs" />
                <span>调度日志</span>
              </button>
              <!-- 导入 Clash 策略组功能暂隐，列入 future todo，待未来 fancyss 专属订阅与订阅转换器一并规划开放 -->
            </div>
          </div>

          <!-- Virtual Nodes Card View -->
          <div v-if="!collapsedSections['__vnodes__'] && viewMode === 'cards'" class="fss-nc-grid">
            <article
              v-for="item in filteredVNodes"
              :key="item.group.id"
              :data-fss-vnode-id="item.group.id"
              class="fss-nc-card is-vnode"
              :class="{
                'is-running': isExitRunning(`vnode:${item.group.id}`),
                'is-selected': isExitSelected(`vnode:${item.group.id}`),
                'is-expanded': expandedVNodeId === item.group.id,
                'is-error': item.evalRes.validMembers.length === 0,
              }"
              @click="onVNodeCardClick(item)"
            >
              <div class="fss-nc-top">
                <div class="fss-nc-idrow">
                  <span class="fss-nc-dot" />
                  <span
                    class="fss-nc-name"
                    :title="`虚拟节点 · ${item.group.name}\n策略：${item.strategy.label}\n有效成员：${item.evalRes.validMembers.length} 个${item.activeMember ? '\n当前出站：' + item.activeMember.label : ''}`"
                  >{{ item.group.name }}</span>
                </div>
                <button
                  type="button"
                  class="fss-nc-del"
                  :disabled="saving"
                  title="删除虚拟节点"
                  aria-label="删除虚拟节点"
                  @click.stop="deleteVNode(item)"
                ><FssIcon name="trash" size="xs" /></button>
              </div>

              <div class="fss-nc-bottom">
                <div class="fss-nc-tags">
                  <span class="fss-vnode-pill" :class="`is-st-${item.group.strategy}`">{{ item.strategy.label }}</span>
                  <span class="fss-vnode-cnt fss-mono">{{ item.evalRes.validMembers.length }}节点</span>
                </div>

                <div class="fss-nc-right" @click.stop>
                  <span
                    v-if="item.displayLat.text && item.displayLat.level !== 'na'"
                    class="fss-nc-lat fss-mono"
                    :class="[
                      `is-${item.displayLat.level === 'bad' ? 'err' : item.displayLat.level}`,
                      { 'is-probing': probing && item.activeInRuntime, 'is-refreshed': recentlyRefreshed && item.activeInRuntime }
                    ]"
                    :title="formatObsTooltip(item.displayObs, item.isManual)"
                  >{{ item.displayLat.text }}</span>
                  <button
                    type="button"
                    class="fss-nc-tool is-vtool"
                    title="快捷添加成员节点"
                    aria-label="添加成员节点"
                    @click="openQuickAddForVNode(item.group.id)"
                  ><FssIcon name="plus" size="xs" /></button>
                  <button
                    type="button"
                    class="fss-nc-tool is-vtool"
                    :class="{ 'is-active': expandedVNodeId === item.group.id }"
                    :title="expandedVNodeId === item.group.id ? '收起成员面板' : '展开查看与切换成员'"
                    :aria-label="expandedVNodeId === item.group.id ? '收起成员' : '展开成员'"
                    @click="toggleVNodeExpand(item.group.id)"
                  ><FssIcon :name="expandedVNodeId === item.group.id ? 'chevron-up' : 'chevron-down'" size="xs" /></button>
                  <button
                    type="button"
                    class="fss-nc-tool is-vtool"
                    title="编辑虚拟节点策略与成员"
                    aria-label="编辑虚拟节点"
                    @click="openEditGroup(item.group)"
                  ><FssIcon name="edit" size="xs" /></button>
                </div>
              </div>
            </article>

            <!-- Trailing Ghost Card: + 新建虚拟节点 -->
            <button
              type="button"
              class="fss-nc-card fss-vnode-ghost"
              title="创建一个新的虚拟节点（支持自动容灾 / 综合优选 / 最低延迟 / 负载均衡 / 手动选择）"
              @click="openCreateGroup()"
            >
              <FssIcon name="plus" size="sm" />
              <span>新建虚拟节点</span>
            </button>
          </div>

          <!-- Virtual Nodes Compact Table View -->
          <div v-else-if="!collapsedSections['__vnodes__'] && viewMode === 'table'" class="fss-nt-wrap">
            <table class="fss-nt-table">
              <thead>
                <tr>
                  <th class="col-idx">V#</th>
                  <th class="col-name">虚拟节点</th>
                  <th v-if="!hideServer" class="col-srv">当前出口 / 成员</th>
                  <th class="col-proto">策略</th>
                  <th v-if="rawState.latencyEnabled" class="col-lat">延迟</th>
                  <th class="col-ops">操作</th>
                </tr>
              </thead>
              <tbody>
                <tr
                  v-for="item in filteredVNodes"
                  :key="item.group.id"
                  :data-fss-vnode-id="item.group.id"
                  class="fss-nt-row is-vnode-row"
                  :class="{
                    'is-running': isExitRunning(`vnode:${item.group.id}`),
                    'is-selected': isExitSelected(`vnode:${item.group.id}`),
                    'is-expanded': expandedVNodeId === item.group.id,
                  }"
                  @click="onVNodeCardClick(item)"
                >
                  <td class="col-idx fss-mono fss-vseq">V{{ item.vSeq }}</td>
                  <td class="col-name">
                    <div class="fss-nt-namecell">
                      <span class="fss-nc-dot" />
                      <span class="fss-nt-name" :title="item.group.name">{{ item.group.name }}</span>
                      <span class="fss-vnode-cnt fss-mono">{{ item.evalRes.validMembers.length }}节点</span>
                    </div>
                  </td>
                  <td v-if="!hideServer" class="col-srv" :title="item.activeMember ? item.activeMember.label : ''">
                    {{ item.activeMember ? item.activeMember.label : '暂无可用成员' }}
                  </td>
                  <td class="col-proto">
                    <span class="fss-vnode-pill" :class="`is-st-${item.group.strategy}`">{{ item.strategy.label }}</span>
                  </td>
                  <td v-if="rawState.latencyEnabled" class="col-lat fss-mono">
                    <span
                      v-if="item.displayLat.text && item.displayLat.level !== 'na'"
                      class="fss-nc-lat"
                      :class="[`is-${item.displayLat.level === 'bad' ? 'err' : item.displayLat.level}`, { 'is-probing': probing && item.activeInRuntime }]"
                    >{{ item.displayLat.text }}</span>
                    <span v-else class="fss-text-muted">--</span>
                  </td>
                  <td class="col-ops" @click.stop>
                    <button type="button" class="fss-nc-tool is-vtool" title="快捷添加成员" @click="openQuickAddForVNode(item.group.id)"><FssIcon name="plus" size="xs" /></button>
                    <button type="button" class="fss-nc-tool is-vtool" title="展开成员" @click="toggleVNodeExpand(item.group.id)"><FssIcon :name="expandedVNodeId === item.group.id ? 'chevron-up' : 'chevron-down'" size="xs" /></button>
                    <button type="button" class="fss-nc-tool is-vtool" title="编辑" @click="openEditGroup(item.group)"><FssIcon name="edit" size="xs" /></button>
                    <button type="button" class="fss-nc-tool is-del" :disabled="saving" title="删除" @click="deleteVNode(item)"><FssIcon name="trash" size="xs" /></button>
                  </td>
                </tr>
                <tr class="fss-nt-row fss-nt-vghost" @click="openCreateGroup()">
                  <td :colspan="hideServer ? (rawState.latencyEnabled ? 5 : 4) : (rawState.latencyEnabled ? 6 : 5)">
                    <span class="fss-nt-vghost-inner"><FssIcon name="plus" size="xs" /><span>新建虚拟节点（多节点自动容灾 / 优选 / 手动选择）</span></span>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>

          <!-- Inline Expandable Virtual Node Member Drawer -->
          <div v-if="!collapsedSections['__vnodes__'] && expandedVNodeItem" class="fss-vnode-drawer">
            <div class="fss-vd-head">
              <div class="fss-vd-title">
                <strong class="fss-vd-name" :title="expandedVNodeItem.group.name">{{ expandedVNodeItem.group.name }}</strong>
                <button
                  type="button"
                  class="fss-vnode-pill fss-vd-strat-btn"
                  :class="`is-st-${expandedVNodeItem.group.strategy}`"
                  :title="`点击查看「${expandedVNodeItem.strategy.label}」策略详细说明`"
                  @click="openHintModal(`vnode_strategy_${expandedVNodeItem.group.strategy}`)"
                >{{ expandedVNodeItem.strategy.label }}</button>
              </div>
              <div class="fss-vd-ops">
                <button
                  v-if="!expandedVNodeItem.isManual && expandedVNodeItem.overrideTag"
                  type="button"
                  class="fss-btn fss-btn--xs"
                  title="解除手动锁定，恢复自动调度"
                  :disabled="overridingGroupId === expandedVNodeItem.group.id"
                  @click="overrideGroup(expandedVNodeItem.group.id, '')"
                >
                  <FssIcon name="unlock" size="xs" />
                  <span>解除锁定</span>
                </button>
                <button
                  v-if="expandedVNodeItem.activeInRuntime && expandedVNodeItem.evalRes.validMembers.length > 1"
                  type="button"
                  class="fss-btn fss-btn--xs"
                  :disabled="probing"
                  @click="probeGroups()"
                >
                  <FssIcon name="speed" size="xs" />
                  <span>{{ probing ? '复测中...' : '立即复测' }}</span>
                </button>
                <button
                  type="button"
                  class="fss-btn fss-btn--xs"
                  title="查看本虚拟节点主出口切换与调度日志"
                  @click="openVNodeLog(expandedVNodeItem.group)"
                >
                  <FssIcon name="terminal" size="xs" />
                  <span>调度日志</span>
                </button>
                <button
                  type="button"
                  class="fss-btn fss-btn--xs"
                  :class="{ 'is-active-toggle': quickAddOpen }"
                  @click="toggleQuickAddDrawer"
                >
                  <FssIcon name="plus" size="xs" />
                  <span>添加节点</span>
                </button>
                <button type="button" class="fss-btn fss-btn--xs" @click="openEditGroup(expandedVNodeItem.group)">
                  <FssIcon name="edit" size="xs" />
                  <span>策略设置</span>
                </button>
                <button type="button" class="fss-btn fss-btn--xs" :disabled="saving" @click="duplicateVNode(expandedVNodeItem)">复制</button>
                <button type="button" class="fss-btn fss-btn--xs fss-btn--danger" :disabled="saving" @click="deleteVNode(expandedVNodeItem)">删除</button>
                <button type="button" class="fss-btn fss-btn--xs" @click="expandedVNodeId = ''">收起</button>
              </div>
            </div>

            <!-- Usage Reference Bar -->
            <div v-if="expandedVNodeItem.usages.length" class="fss-vd-usages">
              <span class="fss-vd-ulabel">已引用：</span>
              <span v-for="(u, ui) in expandedVNodeItem.usages" :key="ui" class="fss-badge" :class="u.active ? 'fss-badge--proxy' : 'fss-badge--muted'">
                {{ u.label }}
              </span>
            </div>

            <!-- Inline Quick-Add Member Picker (Multi-select Batch Commit) -->
            <div v-if="quickAddOpen" class="fss-vd-picker">
              <div class="fss-vd-picker-bar">
                <input
                  v-model="quickAddSearch"
                  type="text"
                  class="fss-input fss-flex-1"
                  placeholder="搜索可加入的真实节点..."
                  autocomplete="off"
                  data-1p-ignore="true"
                  data-lpignore="true"
                  data-bwignore="true"
                />
                <select v-if="quickAddSourceOptions.length" v-model="quickAddGroupFilter" class="fss-select">
                  <option value="">全部来源</option>
                  <option v-for="opt in quickAddSourceOptions" :key="opt.value" :value="opt.value">{{ opt.label }} ({{ opt.count }})</option>
                </select>
                <button type="button" class="fss-btn fss-btn--xs" @click="quickAddOpen = false">取消</button>
              </div>
              <div v-if="quickAddCandidates.length" class="fss-vd-cand-pool">
                <button
                  v-for="cand in quickAddCandidates"
                  :key="cand.id"
                  type="button"
                  class="fss-vd-cand-chip"
                  :class="{ 'is-selected': quickAddSelectedSet.has(String(cand.id)) }"
                  :disabled="saving"
                  @click="toggleQuickAddNode(expandedVNodeItem, cand)"
                >
                  <span>{{ quickAddSelectedSet.has(String(cand.id)) ? '✓' : '+' }} {{ cand.name }}</span>
                  <span v-if="cand.latency && /^\d+$/.test(String(cand.latency))" class="fss-mono fss-vd-cand-ms">{{ cand.latency }}ms</span>
                </button>
              </div>
              <div v-else class="fss-vd-empty">没有更多可添加的节点</div>
              <div class="fss-vd-picker-foot">
                <span class="fss-vd-picker-hint">
                  {{ quickAddSelectedIds.length ? `已选 ${quickAddSelectedIds.length} 个节点，确认后一次性提交生效` : '可连续点选多个节点，确认后一次性添加' }}
                </span>
                <div class="fss-vd-picker-acts">
                  <button
                    v-if="quickAddSelectedIds.length"
                    type="button"
                    class="fss-btn fss-btn--xs"
                    :disabled="saving"
                    @click="quickAddSelectedIds = []"
                  >清空已选</button>
                  <button
                    type="button"
                    class="fss-btn fss-btn--xs fss-btn--primary"
                    :disabled="saving || !quickAddSelectedIds.length"
                    @click="commitQuickAddMembers(expandedVNodeItem)"
                  >确认添加{{ quickAddSelectedIds.length ? `（${quickAddSelectedIds.length}）` : '' }}</button>
                </div>
              </div>
            </div>

            <!-- Member Subheader (Aligned with Account Settings Scheme B) -->
            <div class="fss-vd-vm-bar">
              <HintLabel
                :text="`成员节点（${expandedVNodeItem.memberRows.length}）`"
                hint-key="node_group_strategy"
                title="查看成员颜色含义与全部调度策略对比"
              />
            </div>

            <!-- Member Grid (4-Column × 8-Row Ultra-Compact Tiles, matching Account Settings) -->
            <div v-if="expandedVNodeItem.memberRows.length" ref="vnodeDrawerGridRef" class="fss-vd-vm-grid">
              <div
                v-for="(m, mi) in expandedVNodeItem.memberRows"
                :key="`${m.nodeId}-${mi}`"
                :data-fss-vm-id="m.nodeId"
                class="fss-vd-vm-tile"
                :class="{
                  'is-active': m.isActive,
                  'is-locked': m.isOverride,
                  'is-offline': m.isOffline,
                  'is-invalid': !m.tag,
                  'is-clickable': Boolean(m.tag) && (expandedVNodeItem.isManual || expandedVNodeItem.activeInRuntime),
                }"
                :title="`#${mi + 1} ${m.label} · ${m.reason || m.displayLatText}${m.obs && !m.obs.alive && m.obs.last_error ? ' (' + m.obs.last_error + ')' : ''}${m.isActive ? (expandedVNodeItem.isManual ? ' · 已选中' : (m.isOverride ? ' · 已锁定' : ' · 生效中')) : ''}${m.obs ? '\n' + formatObsTooltip(m.obs, expandedVNodeItem.isManual) : ''}`"
                @click="onVNodeMemberTileClick(expandedVNodeItem, m)"
              >
                <span class="fss-vd-vm-dot" />
                <span class="fss-vd-vm-name">{{ m.label }}</span>
                <span class="fss-vd-vm-meta">
                  <FssIcon v-if="m.isOverride" name="lock" size="xs" class="fss-vd-vm-lockpin" />
                  <span
                    class="fss-vd-vm-lat fss-mono"
                    :class="[
                      !m.tag ? 'is-mid' : `is-${m.lat.level}`,
                      {
                        'is-probing': probing && expandedVNodeItem.activeInRuntime && Boolean(m.tag),
                        'is-refreshed': recentlyRefreshed && expandedVNodeItem.activeInRuntime && Boolean(m.tag),
                      }
                    ]"
                  >{{ m.displayLatText }}</span>
                </span>
                <span class="fss-vd-vm-ops" @click.stop>
                  <button
                    v-if="!expandedVNodeItem.isManual && expandedVNodeItem.activeInRuntime && m.tag"
                    type="button"
                    class="fss-vd-vm-op"
                    :class="{ 'is-locked': m.isOverride }"
                    :disabled="overridingGroupId === expandedVNodeItem.group.id"
                    :title="m.isOverride ? '解除锁定恢复自动调度' : '临时锁定该成员为活跃出口（即时生效）'"
                    :aria-label="m.isOverride ? '解锁成员' : '锁定成员'"
                    @click="overrideGroup(expandedVNodeItem.group.id, m.isOverride ? '' : m.tag)"
                  ><FssIcon :name="m.isOverride ? 'unlock' : 'lock'" size="xs" /></button>
                  <button
                    type="button"
                    class="fss-vd-vm-op is-del"
                    :disabled="saving"
                    title="移出本虚拟节点（不删除原节点）"
                    aria-label="移出成员"
                    @click="removeMemberFromVNode(expandedVNodeItem, m)"
                  ><FssIcon name="x" size="xs" /></button>
                </span>
              </div>
            </div>
            <div v-else class="fss-vd-empty">
              当前虚拟节点暂无可用成员，请点击上方「添加节点」或「策略设置」。
            </div>
          </div>
        </section>

        <!-- ==================== PHYSICAL NODE SECTIONS (本地节点 & 机场订阅) ==================== -->
        <section
          v-for="sec in filteredSections"
          :key="sec.key"
          :data-fss-sec-key="sec.key"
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
                v-if="batchMode && sec.nodes.length > 0"
                type="button"
                class="fss-btn fss-btn--xs"
                @click="toggleSectionBatch(sec)"
              >{{ sec.allBatchSelected ? '取消本组' : '全选本组' }}</button>
              <button
                v-if="sec.isSubscribe && sec.airportDnsId"
                type="button"
                class="fss-btn fss-btn--xs fss-btn--airport-dns"
                :title="`查看「${sec.label}」机场节点专属 DNS`"
                @click="openSectionAirportDns(sec)"
              >
                <FssIcon name="dns" size="xs" />
                <span>专属DNS</span>
              </button>
              <button
                v-if="sec.isSubscribe"
                type="button"
                class="fss-btn fss-btn--xs"
                :class="{ 'is-busy-disabled': testBusy }"
                :aria-disabled="testBusy"
                :title="testBusy ? '正在测速中，请稍候再更新订阅' : (sec.profileId ? `仅更新「${sec.label}」订阅节点` : '更新全部机场订阅')"
                @click="handleSyncSectionSubscribe(sec)"
              >
                <FssIcon name="sync" size="xs" />
                <span>更新订阅</span>
              </button>
              <button
                v-if="rawState.latencyEnabled && sec.nodes.length > 0"
                type="button"
                class="fss-btn fss-btn--xs"
                :class="{ 'is-need-enable-btn': sec.allNeedEnableForTest, 'is-busy-disabled': testBusy }"
                :aria-disabled="testBusy"
                :title="testBusy ? '正在进行节点测速，请等待完成或点击「停止测速」' : (sec.allNeedEnableForTest ? `「${sec.label}」依赖机场专属节点 DNS，请先启用插件后再测速` : `测试「${sec.label}」本组节点延迟`)"
                @click="handleTestGroup(sec.key)"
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
              :data-fss-node-id="n.id"
              v-reorder="{ group: `node-${sec.key}`, index: idx, touchMode: 'longpress', disabled: !canDragReorder || sec.visibleNodes.length < 2, move: ({ from, to }) => moveNodeInSection(sec.key, from, to) }"
              :data-fss-touch-longpress="canDragReorder && sec.visibleNodes.length >= 2 ? '' : undefined"
              class="fss-nc-card"
              :class="{
                'is-draggable': canDragReorder && sec.visibleNodes.length >= 2,
                'is-running': isExitRunning(`node:${n.id}`),
                'is-selected': isExitSelected(`node:${n.id}`),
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
                  <span
                    class="fss-nc-name"
                    :title="`${sec.label} · 序号 ${displayIdx(n.id)}\n${n.name}${n.chainSummary ? '\n' + n.chainSummary : (n.server ? '\n' + n.server + (n.port ? ':' + n.port : '') : '')}${n.cfgErr ? '\n⚠ ' + n.cfgErr.tip : ''}${canDragReorder && sec.visibleNodes.length >= 2 ? '\n提示：拖动卡片可调整顺序（触屏长按后拖动）' : ''}`"
                  >{{ n.name }}</span>
                </div>
                <button
                  v-if="!batchMode"
                  type="button"
                  class="fss-nc-del"
                  :class="{ 'is-busy-disabled': testBusy || deletingSet.has(n.id) }"
                  :aria-disabled="testBusy || deletingSet.has(n.id)"
                  :title="testBusy ? '正在测速中，请先停止测速后再删除节点' : '删除节点'"
                  aria-label="删除节点"
                  @click.stop="deleteSingleNode(n)"
                ><FssIcon name="trash" size="xs" /></button>
              </div>

              <div class="fss-nc-bottom">
                <div class="fss-nc-tags">
                  <span class="fss-proto-pill" :class="protoToneClass(n.typeLabel)">{{ n.typeLabel }}</span>
                  <span
                    v-if="n.isCnNode"
                    class="fss-ref-pill is-cn"
                    title="已标记国内落地节点：测速与高级分流热重载探活使用国内测速网址，且不参与故障转移自动切换"
                  >内</span>
                  <span
                    v-if="nodeReferenceMap.get(n.id)?.groups?.length"
                    class="fss-ref-pill is-grp"
                    :title="`已加入虚拟节点：${nodeReferenceMap.get(n.id).groups.join('、')}`"
                  >虚</span>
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
                    :class="[
                      ...(formatNodeLatency(n).text ? ['fss-nc-lat', 'fss-mono', formatNodeLatency(n).cls] : ['fss-nc-tool', 'fss-nc-lat-btn']),
                      { 'is-busy-disabled': testBusy && !isTransientLat(n.latency) },
                    ]"
                    :title="testBusy && !isTransientLat(n.latency) ? '正在测速中，请等待完成或先点击「停止测速」' : formatNodeLatency(n).tip"
                    :aria-label="formatNodeLatency(n).text ? `节点延迟 ${formatNodeLatency(n).text}` : '测试节点延迟'"
                    :aria-disabled="testBusy && !isTransientLat(n.latency)"
                    @click="handleTestSingle(n.id)"
                  >
                    <template v-if="formatNodeLatency(n).text">{{ formatNodeLatency(n).text }}</template>
                    <FssIcon v-else name="speed" size="xs" />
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
                    :class="{ 'is-busy-disabled': testBusy }"
                    :aria-disabled="testBusy"
                    :title="testBusy ? '正在测速中，请等待完成或先点击「停止测速」后再编辑节点' : '编辑节点配置'"
                    aria-label="编辑"
                    @click="handleEditNode(n.id)"
                  ><FssIcon name="edit" size="xs" /></button>
                </div>
              </div>
            </article>

            <!-- Trailing Ghost Card: + 新建本地节点 -->
            <button
              v-if="sec.showLocalAddGhost && !batchMode"
              type="button"
              class="fss-nc-card fss-local-ghost"
              title="手动添加一个新的本地代理节点（支持全协议与分享链接导入）"
              @click="handleAddNode()"
            >
              <FssIcon name="plus" size="sm" />
              <span>新建本地节点</span>
            </button>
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
                  :data-fss-node-id="n.id"
                  class="fss-nt-row"
                  :class="{
                    'is-running': isExitRunning(`node:${n.id}`),
                    'is-selected': isExitSelected(`node:${n.id}`),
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
                        v-if="n.isCnNode"
                        class="fss-ref-pill is-cn"
                        title="已标记国内落地节点：测速与高级分流热重载探活使用国内测速网址，且不参与故障转移自动切换"
                      >内</span>
                      <span
                        v-if="nodeReferenceMap.get(n.id)?.groups?.length"
                        class="fss-ref-pill is-grp"
                        :title="`已加入虚拟节点：${nodeReferenceMap.get(n.id).groups.join('、')}`"
                      >虚</span>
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
                      :class="[
                        ...(formatNodeLatency(n).text ? ['fss-nc-lat', 'fss-mono', formatNodeLatency(n).cls] : ['fss-nc-tool', 'fss-nc-lat-btn']),
                        { 'is-busy-disabled': testBusy && !isTransientLat(n.latency) },
                      ]"
                      :title="testBusy && !isTransientLat(n.latency) ? '正在测速中，请等待完成或先点击「停止测速」' : formatNodeLatency(n).tip"
                      :aria-label="formatNodeLatency(n).text ? `节点延迟 ${formatNodeLatency(n).text}` : '测试节点延迟'"
                      :aria-disabled="testBusy && !isTransientLat(n.latency)"
                      @click="handleTestSingle(n.id)"
                    >
                      <template v-if="formatNodeLatency(n).text">{{ formatNodeLatency(n).text }}</template>
                      <FssIcon v-else name="speed" size="xs" />
                    </button>
                  </td>
                  <td class="col-ops" @click.stop>
                    <button type="button" class="fss-nc-tool" title="二维码" aria-label="二维码" @click="handleOpenQr(n.id)"><FssIcon name="qr" size="xs" /></button>
                    <button
                      type="button"
                      class="fss-nc-tool"
                      :class="{ 'is-busy-disabled': testBusy }"
                      :aria-disabled="testBusy"
                      :title="testBusy ? '正在测速中，请等待完成或先点击「停止测速」后再编辑节点' : '编辑'"
                      aria-label="编辑"
                      @click="handleEditNode(n.id)"
                    ><FssIcon name="edit" size="xs" /></button>
                    <button
                      type="button"
                      class="fss-nc-tool is-del"
                      :class="{ 'is-busy-disabled': testBusy || deletingSet.has(n.id) }"
                      :aria-disabled="testBusy || deletingSet.has(n.id)"
                      :title="testBusy ? '正在测速中，请先停止测速后再删除节点' : '删除'"
                      aria-label="删除"
                      @click="deleteSingleNode(n)"
                    ><FssIcon name="trash" size="xs" /></button>
                  </td>
                </tr>
                <tr v-if="sec.showLocalAddGhost && !batchMode" class="fss-nt-row fss-nt-lghost" @click="handleAddNode()">
                  <td :colspan="hideServer ? (rawState.latencyEnabled ? 5 : 4) : (rawState.latencyEnabled ? 6 : 5)">
                    <span class="fss-nt-vghost-inner"><FssIcon name="plus" size="xs" /><span>新建本地节点（手动配置或粘贴分享链接导入）</span></span>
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
        <button
          type="button"
          class="fss-btn fss-btn--xs fss-btn--danger"
          :class="{ 'is-busy-disabled': testBusy }"
          :aria-disabled="testBusy"
          @click="batchDeleteSelected"
        >
          <FssIcon name="trash" size="xs" /><span>批量删除</span>
        </button>
        <button type="button" class="fss-btn fss-btn--sm fss-btn--primary" @click="createGroupFromBatch">
          <FssIcon name="zap" size="xs" /><span>生成虚拟节点</span>
        </button>
      </div>
    </div>

    <!-- Virtual Node Creation / Editing Wizard -->
    <GroupEditorModal
      :open="groupModal.open"
      :edit-group="groupModal.group"
      :existing-groups="nodeGroups"
      :nodes="displayNodes"
      :node-sections="nodesHostSnapshot?.sections || []"
      :current-node="displayCurrentNode"
      :capabilities="capabilities"
      :limits="limits"
      :saving="saving"
      @close="groupModal.open = false"
      @save="handleSaveGroup"
    />

    <VNodeLogModal
      :open="vnodeLogModal.open"
      :bridge="bridge"
      :group="vnodeLogModal.group"
      :groups="nodeGroups"
      :nodes="displayNodes"
      :nodes-host="nodesHostSnapshot"
      @close="vnodeLogModal.open = false"
    />

    <!-- Clash proxy-groups Import Modal -->
    <Teleport to="body">
      <div v-if="clashModal.open" class="fss-modal-portal" :data-fss-skin="skin">
        <div class="fss-modal-mask" @click.self="clashModal.open = false">
          <div
            ref="clashModalRef"
            class="fss-modal fss-clash-modal"
            :style="clashModalStyle"
            role="dialog"
            aria-modal="true"
            aria-label="导入 Clash 虚拟节点"
            tabindex="-1"
          >
            <div class="fss-modal-head">
              <span class="fss-inline-ico"><FssIcon name="download" size="sm" />导入 Clash 分组为虚拟节点 (proxy-groups)</span>
              <button type="button" class="fss-icon-btn" aria-label="关闭弹窗" @click="clashModal.open = false">×</button>
            </div>
            <div class="fss-clash-body">
              <p class="fss-clash-tip">
                粘贴 Clash / Mihomo 配置中的 <code>proxy-groups:</code> 片段，自动识别 <code>select</code>（手动选择）、<code>url-test</code>（最低延迟）、<code>fallback</code>（自动容灾）、<code>load-balance</code>（负载均衡）及 <code>filter / exclude-filter</code> 正则。
              </p>
              <textarea
                v-model="clashModal.raw"
                class="fss-clash-textarea fss-mono"
                rows="6"
                placeholder="proxy-groups:&#10;  - name: 香港自动&#10;    type: url-test&#10;    filter: '(?i)香港|HK'&#10;    exclude-filter: '剩余|到期'&#10;  - name: AI 固定出口&#10;    type: select&#10;    filter: '美国|US|日本|JP'"
                autocomplete="off"
                data-1p-ignore="true"
                data-lpignore="true"
                data-bwignore="true"
              />
              <div class="fss-clash-act-row">
                <button type="button" class="fss-btn fss-btn--sm" @click="parseClashImportText">解析并预览匹配结果</button>
                <span v-if="clashModal.parsed" class="fss-clash-stat">
                  识别 {{ clashModal.parsed.groups.length }} 个可导入虚拟节点
                  <template v-if="clashModal.parsed.skipped.length"> · 跳过 {{ clashModal.parsed.skipped.length }} 项</template>
                </span>
              </div>
              <div v-if="clashModal.error" class="fss-clash-err">{{ clashModal.error }}</div>
              <div v-if="clashModal.parsed && clashModal.parsed.groups.length" class="fss-clash-list">
                <label
                  v-for="(item, idx) in clashModal.parsed.groups"
                  :key="idx"
                  class="fss-clash-row"
                  :class="{ 'is-checked': clashModal.selected.has(idx) }"
                >
                  <input
                    type="checkbox"
                    :checked="clashModal.selected.has(idx)"
                    @change="toggleClashImportRow(idx)"
                  />
                  <div class="fss-clash-row-main">
                    <div class="fss-clash-row-top">
                      <strong>{{ item.group.name }}</strong>
                      <span class="fss-vnode-pill" :class="`is-st-${item.group.strategy}`">{{ getGroupStrategyInfo(item.group.strategy).label }}</span>
                      <span class="fss-badge fss-badge--muted fss-mono">Clash: {{ item.clashType }}</span>
                      <span class="fss-badge" :class="item.matchedCount > 0 ? 'fss-badge--direct' : 'fss-badge--warn'">
                        命中 {{ item.matchedCount }} 节点
                      </span>
                    </div>
                    <div v-if="item.notes.length" class="fss-clash-notes">{{ item.notes.join(' · ') }}</div>
                  </div>
                </label>
              </div>
            </div>
            <div class="fss-clash-foot">
              <button type="button" class="fss-btn fss-btn--sm" @click="clashModal.open = false">取消</button>
              <button
                type="button"
                class="fss-btn fss-btn--primary fss-btn--sm"
                :disabled="!clashModal.selected.size || saving"
                @click="confirmClashImport"
              >
                {{ saving ? '导入中...' : `导入所选 (${clashModal.selected.size}) 并保存` }}
              </button>
            </div>
          </div>
        </div>
      </div>
    </Teleport>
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
.fss-flex-1 { flex: 1; min-width: 120px; }
.fss-text-muted { color: var(--fss-text-3); }

/* Unified single-card control deck */
.fss-nodes-deck { overflow: visible; }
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
  display: flex; align-items: center; gap: 6px; min-width: 0;
  flex: 1 1 0; flex-wrap: nowrap; overflow: hidden;
}
.fss-nodes-actions {
  display: inline-flex; align-items: center; gap: 5px;
  flex-wrap: nowrap; flex: none; margin-left: auto;
}
.fss-nodes-actions .fss-btn--sm { height: 26px; padding: 0 8px; font-size: 11.5px; }
.fss-nodes-actions .fss-btn--icon { padding: 0 6px; }

.fss-badge {
  display: inline-flex; align-items: center; gap: 4px; flex: none;
  padding: 2px 7px; border-radius: var(--fss-radius-pill); font-size: 11px; line-height: 1.3;
  border: 1px solid transparent; white-space: nowrap;
}
.fss-badge--muted { background: var(--fss-surface-2); color: var(--fss-text-2); border-color: var(--fss-border); }
.fss-badge--purple { background: var(--fss-purple-soft); color: var(--fss-purple); border-color: var(--fss-purple-border); }
.fss-badge--direct { background: var(--fss-direct-soft); color: var(--fss-direct-text); border-color: var(--fss-direct-border); }
.fss-badge--warn { background: var(--fss-warn-soft); color: var(--fss-warn-text); border-color: var(--fss-warn-border); }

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
.fss-btn--airport-dns {
  border-color: var(--fss-proxy-border);
  background: var(--fss-proxy-soft);
  color: var(--fss-proxy-text);
}
.fss-btn--airport-dns:hover:not(:disabled) {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
}
.fss-btn--apply-pulse { background: var(--fss-direct); border-color: var(--fss-direct); color: #052e16; font-weight: 700; }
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
  padding: 4px 9px 6px; margin-bottom: 2px; font-size: 10.5px; font-weight: 500;
  color: var(--fss-text-3); border-bottom: 1px solid var(--fss-border); white-space: nowrap;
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
.fss-switch-dot.is-vnode { background: var(--fss-brand); }
.fss-switch-ops { display: flex; align-items: center; gap: 6px; }

.fss-nodes-filter-row { display: flex; align-items: center; gap: 6px; flex-wrap: wrap; padding: 8px 10px; }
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
.fss-banner.is-success { border-color: var(--fss-direct-border); background: var(--fss-direct-soft); color: var(--fss-direct-text); }
.fss-banner.is-error { border-color: var(--fss-block-border); background: var(--fss-block-soft); color: var(--fss-block-text); }
.fss-icon-btn { border: 0; background: transparent; color: inherit; font-size: 15px; cursor: pointer; padding: 0 4px; }

.fss-empty-nodes {
  padding: 28px 16px; text-align: center; border-radius: var(--fss-radius);
  border: 1px dashed var(--fss-border-strong); background: var(--fss-surface);
  display: flex; flex-direction: column; align-items: center; gap: 8px;
}
.fss-empty-title { font-size: 14px; font-weight: 600; }
.fss-empty-desc { margin: 0; max-width: 480px; font-size: 12px; color: var(--fss-text-2); }
.fss-empty-actions { display: flex; gap: 8px; flex-wrap: wrap; justify-content: center; margin-top: 4px; }

.fss-sections-wrap { display: flex; flex-direction: column; gap: 9px; }
.fss-sections-wrap.is-scrollable {
  overflow-y: auto; overflow-x: hidden; padding-right: 0;
  scrollbar-width: none; -ms-overflow-style: none;
}
.fss-sections-wrap.is-scrollable::-webkit-scrollbar { width: 0 !important; height: 0 !important; display: none; }
.fss-filter-summary { display: flex; align-items: center; gap: 8px; font-size: 11.5px; color: var(--fss-text-2); padding: 0 2px; }
.fss-link-btn { border: 0; background: transparent; color: var(--fss-brand-text); text-decoration: underline; cursor: pointer; font: inherit; font-size: 11.5px; padding: 0; }

.fss-node-sec {
  border-radius: var(--fss-radius); border: 1px solid var(--fss-border);
  background: var(--fss-surface); flex: none;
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
.fss-vnode-hint-wrap { display: inline-flex; align-items: center; }
.fss-vnode-subtip { font-size: 11px; color: var(--fss-text-3); }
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
.fss-nc-card.is-vnode.is-expanded {
  border-color: var(--fss-brand-border);
  box-shadow: 0 0 0 1px color-mix(in srgb, var(--fss-brand) 35%, transparent);
}

.fss-nc-card.fss-vnode-ghost,
.fss-nc-card.fss-local-ghost {
  flex-direction: row;
  align-items: center;
  justify-content: center;
  gap: 6px;
  border-style: dashed;
  border-color: var(--fss-border-strong);
  background: transparent;
  color: var(--fss-text-2);
  font: inherit;
  font-size: 12px;
  font-weight: 500;
}
.fss-nc-card.fss-vnode-ghost:hover,
.fss-nc-card.fss-local-ghost:hover {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
}

.fss-nc-card.is-draggable { cursor: grab; }
.fss-nc-card.is-draggable:active { cursor: grabbing; }
.fss-nc-card.fss-sort-source { opacity: 0.32; border-style: dashed; }
.fss-nc-card.fss-insert-before { border-color: var(--fss-brand); box-shadow: -3px 0 0 0 var(--fss-brand); }
.fss-nc-card.fss-insert-after { border-color: var(--fss-brand); box-shadow: 3px 0 0 0 var(--fss-brand); }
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
.fss-nc-card.is-batch-picked { border-color: var(--fss-purple); background: var(--fss-purple-soft); }
.fss-nc-card.is-error { border-color: var(--fss-block-border); }
.fss-nc-card.is-deleting { opacity: 0.45; pointer-events: none; }

.fss-nc-top { display: flex; align-items: center; justify-content: space-between; gap: 5px; min-width: 0; }
.fss-nc-idrow { display: flex; align-items: center; gap: 5px; min-width: 0; flex: 1; }
.fss-nc-chk { margin: 0; cursor: pointer; flex: none; }
.fss-nc-dot { width: 7px; height: 7px; border-radius: 50%; flex: none; background: var(--fss-text-3); opacity: 0.55; }
.fss-vseq { color: var(--fss-text-3); font-weight: 500; }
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
  color: var(--fss-block-text); border-color: var(--fss-block-border);
  background: var(--fss-block-soft); opacity: 1;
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
.fss-proto-pill.is-mieru { color: #22d3ee; border-color: rgba(34, 211, 238, 0.35); background: rgba(34, 211, 238, 0.1); }
.fss-proto-pill.is-wireguard { color: #f87171; border-color: rgba(248, 113, 113, 0.38); background: rgba(248, 113, 113, 0.1); }
.fss-proto-pill.is-tuic { color: #34d399; border-color: rgba(52, 211, 153, 0.35); background: rgba(52, 211, 153, 0.1); }
.fss-proto-pill.is-chain { color: #fb923c; border-color: rgba(251, 146, 60, 0.4); background: rgba(251, 146, 60, 0.12); }
.fss-proto-pill.is-ss, .fss-proto-pill.is-ssr { color: #93c5fd; border-color: rgba(147, 197, 253, 0.32); background: rgba(147, 197, 253, 0.08); }
.fss-proto-pill.is-vmess { color: #c084fc; border-color: rgba(192, 132, 252, 0.32); background: rgba(192, 132, 252, 0.08); }
.fss-proto-pill.is-naive { color: #94a3b8; }

.fss-vnode-pill {
  padding: 1px 5px; border-radius: 4px; font-size: 10px; font-weight: 600; white-space: nowrap; flex: none;
  border: 1px solid var(--fss-border); background: rgba(255, 255, 255, 0.05); color: var(--fss-text-2);
}
.fss-vnode-pill.is-st-manual {
  border-color: var(--fss-proxy-border); background: var(--fss-proxy-soft); color: var(--fss-proxy-text);
}
.fss-vnode-pill.is-st-least_ping {
  border-color: var(--fss-direct-border); background: var(--fss-direct-soft); color: var(--fss-direct-text);
}
.fss-vnode-cnt { font-size: 10px; color: var(--fss-text-3); white-space: nowrap; flex: none; }

.fss-ref-pill { padding: 0 4px; border-radius: 3px; font-size: 9.5px; font-weight: 700; line-height: 1.5; flex: none; }
.fss-ref-pill.is-grp { background: var(--fss-purple-soft); color: var(--fss-purple); border: 1px solid var(--fss-purple-border); }
.fss-ref-pill.is-rule { background: var(--fss-proxy-soft); color: var(--fss-proxy-text); border: 1px solid var(--fss-proxy-border); }
.fss-ref-pill.is-cn { background: var(--fss-direct-soft); color: var(--fss-direct-text); border: 1px solid var(--fss-direct-border); }

.fss-nc-right { display: inline-flex; align-items: center; gap: 2px; flex: none; }
.fss-nc-lat {
  height: 21px; padding: 0 5px; border-radius: var(--fss-radius-sm); border: 1px solid transparent;
  background: transparent; color: var(--fss-text-3); font-size: 11px; line-height: 1;
  display: inline-flex; align-items: center; justify-content: center;
  cursor: pointer; white-space: nowrap;
  transition: color 0.14s ease, border-color 0.14s ease, background 0.14s ease;
}
.fss-nc-lat:hover:not(:disabled) { border-color: var(--fss-border); background: rgba(255, 255, 255, 0.06); }
.fss-nc-lat:disabled { opacity: 0.55; cursor: not-allowed; }
.fss-nc-lat.is-fast { color: var(--fss-direct-text); }
.fss-nc-lat.is-good { color: var(--fss-proxy-text); }
.fss-nc-lat.is-mid { color: var(--fss-warn-text); }
.fss-nc-lat.is-err { color: var(--fss-block-text); }
.fss-nc-lat.is-busy { color: var(--fss-brand-text); }
.fss-nc-lat.is-muted { color: var(--fss-text-3); }
.fss-nc-lat.is-probing, .fss-vd-vm-lat.is-probing { color: var(--fss-text-3) !important; opacity: 0.45; }
.fss-nc-lat.is-refreshed, .fss-vd-vm-lat.is-refreshed { animation: fssLatPulse 0.7s ease; }
@keyframes fssLatPulse {
  0% { background: var(--fss-direct-soft); }
  100% { background: transparent; }
}
.fss-nc-lat.is-need-enable { color: var(--fss-text-3); border-color: var(--fss-border); border-style: dashed; opacity: 0.82; }
.fss-btn.is-need-enable-btn { opacity: 0.62; border-style: dashed; }

.fss-nc-tool {
  width: 21px; height: 21px; padding: 0; border-radius: var(--fss-radius-sm);
  border: 1px solid transparent; background: transparent; color: var(--fss-text-2);
  cursor: pointer; display: inline-flex; align-items: center; justify-content: center;
  transition: color 0.14s ease, border-color 0.14s ease, background 0.14s ease;
}
.fss-nc-tool:disabled,
.fss-nc-tool.is-busy-disabled,
.fss-nc-del.is-busy-disabled,
.fss-nc-lat.is-busy-disabled,
.fss-btn.is-busy-disabled,
.fss-dd-item.is-busy-disabled { opacity: 0.45; cursor: not-allowed; }
.fss-nc-tool:hover:not(:disabled) { border-color: var(--fss-brand-border); background: var(--fss-brand-soft); color: var(--fss-brand-text); }
.fss-nc-tool.is-vtool:hover:not(:disabled), .fss-nc-tool.is-vtool.is-active {
  border-color: var(--fss-brand-border); background: var(--fss-brand-soft); color: var(--fss-brand-text);
}
.fss-nc-tool.is-del:hover:not(:disabled) { color: var(--fss-block-text); border-color: var(--fss-block-border); background: var(--fss-block-soft); }

/* ==================== Inline Virtual Node Member Drawer ==================== */
.fss-vnode-drawer {
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  padding: 10px 11px;
  display: flex;
  flex-direction: column;
  gap: 8px;
  border-bottom-left-radius: var(--fss-radius);
  border-bottom-right-radius: var(--fss-radius);
}
.fss-vd-head {
  display: flex; align-items: center; justify-content: space-between; gap: 8px; flex-wrap: nowrap;
}
.fss-vd-title {
  display: inline-flex; align-items: center; gap: 6px; flex: 1 1 auto; flex-wrap: nowrap;
  min-width: 0; overflow: hidden; font-size: 12.5px;
}
.fss-vd-name {
  min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap;
}
.fss-vd-strat-btn {
  flex: 0 0 auto; cursor: pointer; font-family: inherit; white-space: nowrap;
  transition: filter 0.14s ease;
}
.fss-vd-strat-btn:hover { filter: brightness(1.14); }
.fss-vd-ops {
  display: inline-flex; align-items: center; gap: 4px; flex: 0 0 auto; flex-wrap: nowrap;
}
.fss-vd-ops .fss-btn--xs {
  padding: 0 6px; gap: 3px; white-space: nowrap;
}
@container fss-root (max-width: 620px) {
  .fss-vd-head { flex-wrap: wrap; }
  .fss-vd-ops { flex-wrap: wrap; }
}
.fss-vd-usages { display: flex; align-items: center; gap: 5px; flex-wrap: wrap; font-size: 11px; }
.fss-vd-ulabel { color: var(--fss-text-3); }

.fss-vd-picker {
  padding: 8px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px dashed var(--fss-border-strong);
  background: var(--fss-surface);
  display: flex;
  flex-direction: column;
  gap: 7px;
}
.fss-vd-picker-bar { display: flex; align-items: center; gap: 6px; flex-wrap: wrap; }
.fss-vd-cand-pool {
  display: flex; flex-wrap: wrap; gap: 5px; max-height: 132px; overflow-y: auto;
}
.fss-vd-cand-chip {
  display: inline-flex; align-items: center; gap: 5px;
  padding: 3px 8px; border-radius: var(--fss-radius-pill);
  border: 1px solid var(--fss-border); background: var(--fss-surface-2); color: var(--fss-text);
  font: inherit; font-size: 11px; cursor: pointer;
}
.fss-vd-cand-chip:hover:not(:disabled) {
  border-color: var(--fss-brand-border); background: var(--fss-brand-soft); color: var(--fss-brand-text);
}
.fss-vd-cand-chip.is-selected {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
}
.fss-vd-cand-ms { font-size: 10px; color: var(--fss-direct-text); }
.fss-vd-picker-foot {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
  padding-top: 6px;
  border-top: 1px dashed var(--fss-border);
}
.fss-vd-picker-hint {
  font-size: 11px;
  color: var(--fss-text-3);
}
.fss-vd-picker-acts {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}

.fss-vd-vm-bar {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
  padding-top: 2px;
  font-size: 11.5px;
  font-weight: 600;
  color: var(--fss-text);
}
.fss-vd-vm-grid {
  --vm-row-h: 30px;
  --vm-gap: 5px;
  --vm-max-rows: 8;
  position: relative;
  display: grid;
  grid-template-columns: repeat(4, minmax(0, 1fr));
  gap: var(--vm-gap);
  width: 100%;
  max-height: calc(var(--vm-max-rows) * var(--vm-row-h) + (var(--vm-max-rows) - 1) * var(--vm-gap));
  overflow-y: auto;
  padding-right: 2px;
}
.fss-vd-vm-tile {
  box-sizing: border-box;
  height: var(--vm-row-h);
  padding: 0 7px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  display: flex;
  align-items: center;
  gap: 5px;
  min-width: 0;
  font-size: 11px;
  transition: border-color 0.12s ease, background 0.12s ease;
}
.fss-vd-vm-tile.is-clickable { cursor: pointer; }
.fss-vd-vm-tile:hover {
  border-color: var(--fss-brand-border);
  background: var(--fss-surface-hover);
}
.fss-vd-vm-tile.is-active {
  border-color: var(--fss-direct-border);
  background: var(--fss-direct-soft);
}
.fss-vd-vm-tile.is-offline:not(.is-active) {
  border-color: rgba(239, 68, 68, 0.24);
}
.fss-vd-vm-tile.is-invalid {
  opacity: 0.65;
  border-style: dashed;
}
.fss-vd-vm-dot {
  width: 6px;
  height: 6px;
  border-radius: 50%;
  flex: none;
  background: var(--fss-text-3);
  opacity: 0.45;
}
.fss-vd-vm-tile.is-active .fss-vd-vm-dot {
  background: var(--fss-direct);
  opacity: 1;
  box-shadow: 0 0 6px var(--fss-direct);
}
.fss-vd-vm-tile.is-offline:not(.is-active) .fss-vd-vm-dot {
  background: var(--fss-block);
  opacity: 0.85;
}
.fss-vd-vm-pin {
  color: var(--fss-brand-text);
  flex: none;
}
.fss-vd-vm-name {
  flex: 1;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  font-weight: 500;
  font-size: 11px;
}
.fss-vd-vm-meta {
  display: inline-flex;
  align-items: center;
  gap: 3px;
  flex: none;
}
.fss-vd-vm-lockpin {
  color: var(--fss-direct-text);
  flex: none;
}
.fss-vd-vm-lat {
  font-size: 10.5px;
  text-align: right;
  flex: none;
}
.fss-vd-vm-lat.is-fast { color: var(--fss-direct-text); }
.fss-vd-vm-lat.is-good { color: var(--fss-proxy-text); }
.fss-vd-vm-lat.is-mid { color: var(--fss-warn-text); }
.fss-vd-vm-lat.is-bad { color: var(--fss-block-text); }
.fss-vd-vm-lat.is-na { color: var(--fss-text-3); }
.fss-vd-vm-ops {
  display: none;
  align-items: center;
  gap: 3px;
  flex: none;
}
.fss-vd-vm-tile:hover .fss-vd-vm-meta,
.fss-vd-vm-tile:focus-within .fss-vd-vm-meta {
  display: none;
}
.fss-vd-vm-tile:hover .fss-vd-vm-ops,
.fss-vd-vm-tile:focus-within .fss-vd-vm-ops {
  display: inline-flex;
}
.fss-vd-vm-op {
  width: 19px;
  height: 19px;
  padding: 0;
  border-radius: 4px;
  border: 1px solid var(--fss-border);
  background: var(--fss-btn-bg);
  color: var(--fss-text-2);
  font-size: 10.5px;
  cursor: pointer;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex: none;
}
.fss-vd-vm-op:hover:not(:disabled) {
  border-color: var(--fss-brand-border);
  color: var(--fss-brand-text);
  background: var(--fss-brand-soft);
}
.fss-vd-vm-op.is-locked {
  border-color: var(--fss-direct-border);
  background: var(--fss-direct-soft);
  color: var(--fss-direct-text);
}
.fss-vd-vm-op.is-del:hover:not(:disabled) {
  border-color: var(--fss-block-border);
  background: var(--fss-block-soft);
  color: var(--fss-block-text);
}
.fss-vd-vm-op:disabled { opacity: 0.35; cursor: not-allowed; }
@media (hover: none) {
  .fss-vd-vm-tile .fss-vd-vm-ops { display: inline-flex; }
  .fss-vd-vm-tile .fss-vd-vm-meta { display: inline-flex; }
}
@container fss-root (max-width: 580px) {
  .fss-vd-vm-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); }
}
.fss-vd-empty { padding: 10px; text-align: center; font-size: 11.5px; color: var(--fss-text-3); }
.fss-vd-excluded {
  display: flex; align-items: center; flex-wrap: wrap; gap: 5px;
  padding-top: 6px; border-top: 1px dashed var(--fss-border);
}
.fss-vd-ex-label { font-size: 10.5px; color: var(--fss-text-3); }
.fss-vd-ex-chip {
  padding: 2px 7px; border-radius: 4px; border: 1px dashed var(--fss-border-strong);
  background: transparent; color: var(--fss-text-2); font: inherit; font-size: 10.5px; cursor: pointer;
}
.fss-vd-ex-chip:hover:not(:disabled) {
  border-color: var(--fss-brand-border); color: var(--fss-brand-text); background: var(--fss-brand-soft);
}
.fss-vd-ex-chip:disabled { opacity: 0.45; cursor: not-allowed; }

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
.fss-nt-row.fss-nt-vghost,
.fss-nt-row.fss-nt-lghost { background: transparent; color: var(--fss-text-2); }
.fss-nt-row.fss-nt-vghost:hover,
.fss-nt-row.fss-nt-lghost:hover { background: var(--fss-brand-soft); color: var(--fss-brand-text); }
.fss-nt-vghost-inner { display: inline-flex; align-items: center; gap: 6px; font-weight: 500; }
.fss-nt-table td { padding: 5px 8px; vertical-align: middle; }
.col-idx { width: 42px; text-align: center; color: var(--fss-text-3); }
.col-name { width: auto; }
.fss-nt-namecell { display: flex; align-items: center; gap: 5px; min-width: 0; }
.fss-nt-name { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-weight: 500; }
.col-srv { width: 26%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; color: var(--fss-text-2); }
.col-proto { width: 76px; white-space: nowrap; }
.col-lat { width: 70px; white-space: nowrap; }
.col-ops { width: 96px; white-space: nowrap; text-align: right; }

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

/* Clash Import Modal */
.fss-modal-mask {
  position: fixed; inset: 0; z-index: 9998;
  background: var(--fss-mask);
  backdrop-filter: blur(5px);
  -webkit-backdrop-filter: blur(5px);
}
.fss-clash-modal {
  position: fixed; display: flex; flex-direction: column;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-modal-border, var(--fss-brand-border));
  background: var(--fss-modal-bg);
  box-shadow: var(--fss-modal-shadow);
  overflow: hidden;
  color: var(--fss-text);
}
.fss-modal-head {
  flex-shrink: 0; display: flex; align-items: center; justify-content: space-between;
  padding: 10px 14px; border-bottom: 1px solid var(--fss-border); background: var(--fss-surface-2);
  font-size: 13px; font-weight: 600;
}
.fss-inline-ico { display: inline-flex; align-items: center; gap: 6px; }
.fss-clash-body {
  padding: 12px 14px; overflow-y: auto; display: flex; flex-direction: column; gap: 9px;
}
.fss-clash-tip { margin: 0; font-size: 12px; color: var(--fss-text-2); line-height: 1.5; }
.fss-clash-tip code {
  padding: 1px 4px; border-radius: 3px; background: var(--fss-surface-2);
  border: 1px solid var(--fss-border); font-family: var(--fss-mono); font-size: 11px;
}
.fss-clash-textarea {
  width: 100%; padding: 8px 10px; border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-input-border); background: var(--fss-input-bg); color: var(--fss-input-text);
  font-size: 11.5px; resize: vertical; outline: none;
}
.fss-clash-textarea:focus { border-color: var(--fss-brand); }
.fss-clash-act-row { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
.fss-clash-stat { font-size: 11.5px; color: var(--fss-text-2); }
.fss-clash-err {
  padding: 7px 10px; border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-block-border); background: var(--fss-block-soft); color: var(--fss-block-text);
  font-size: 12px;
}
.fss-clash-list { display: flex; flex-direction: column; gap: 6px; max-height: 220px; overflow-y: auto; }
.fss-clash-row {
  display: flex; align-items: flex-start; gap: 8px;
  padding: 7px 9px; border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border); background: var(--fss-surface-2); cursor: pointer;
}
.fss-clash-row.is-checked { border-color: var(--fss-purple-border); background: var(--fss-purple-soft); }
.fss-clash-row-main { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 3px; }
.fss-clash-row-top { display: flex; align-items: center; gap: 6px; flex-wrap: wrap; font-size: 12px; }
.fss-clash-notes { font-size: 11px; color: var(--fss-text-2); }
.fss-clash-foot {
  flex-shrink: 0; display: flex; align-items: center; justify-content: flex-end; gap: 8px;
  padding: 9px 14px; border-top: 1px solid var(--fss-border); background: var(--fss-surface-2);
}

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
