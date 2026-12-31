<script setup>
import { ref, computed, watch, nextTick, provide, onMounted, onBeforeUnmount } from 'vue';
import FssIcon from './FssIcon.vue';
import HintLabel from './HintLabel.vue';
import NodeProtocolForm from './NodeProtocolForm.vue';
import GroupEditorModal from './GroupEditorModal.vue';
import VNodeLogModal from './VNodeLogModal.vue';
import { shellState } from '../runtime/host.js';
import {
  MAIN_MODE_OPTIONS,
  PROTOCOL_TABS,
  createEmptyNodeForm,
  isProtocolShuntSupported,
  normalizeNodeForEditor,
  protocolFlagToType,
  validateNodeForm,
} from '../shunt/node-form-schema.js';
import {
  createNodeGroup,
  evaluateGroupMembers,
  formatLatency,
  formatPhysicalNodeOptionLabel,
  formatVirtualNodeOptionLabel,
  getGroupStrategyInfo,
  sanitizeSingleLineText,
  uid,
} from '../shunt/schema.js';
import { useShuntStore } from '../shared/useShuntStore.js';

const VNODE_PREFIX = 'vnode:';

const props = defineProps({
  bridge: { type: Object, default: null },
  productionGuard: { type: Boolean, default: false },
});

const store = useShuntStore(props.bridge, props.productionGuard);
const {
  skin,
  displayNodes,
  capabilities,
  limits,
  profiles,
  savedProfiles,
  runningProfiles,
  runtimeState,
  loadState,
  loadErrorMsg,
  statusBanner,
  nodeGroups,
  mainTarget,
  observatory,
  bootVNodeCache,
  catalogReady,
  saving,
  probing,
  overridingGroupId,
  nodesHostSnapshot,
  accountHostSnapshot,
  nodeDisplayIndexMap,
  syncNodesHost,
  ensureCatalogReady,
  reloadFromBridge,
  commitProfilesImmediate,
  overrideGroup,
  probeGroups,
  showBanner,
  openAddNodeModal,
  openEditNodeModal,
  openQrModal,
  openHintModal,
} = store;

provide('fssSkin', skin);
provide('fssOpenHint', openHintModal);
provide('fssDisplayIndexMap', nodeDisplayIndexMap);

function displayIdx(id) {
  return nodeDisplayIndexMap.value.get(String(id || '')) || String(id || '');
}

const host = computed(() => props.bridge?.nodesHost || null);

function handleOpenQr(id) {
  if (host.value?.getNodeQrData) openQrModal(id);
  else host.value?.openQr?.(id);
}

const selectedExitKey = ref(''); // 'vnode:<gid>' or '<realNodeId>'
const selectedNodeId = ref('');
const selectedMode = ref('7');
const form = ref(createEmptyNodeForm('shadowsocks'));
const formDirty = ref(false);
const errorMsg = ref('');
const applying = ref(false);
const groupModal = ref({ open: false, group: null });
const vnodeLogModal = ref({ open: false, group: null });

function openVNodeLogModal() {
  vnodeLogModal.value = { open: true, group: selectedVNodeItem.value?.group || null };
}
const vnodeMembersRef = ref(null);
const VNODE_MEMBER_MAX_ROWS = 8;
// Staged local draft for virtual node member removal/restore in Account Settings
// (applied in a single commit via「保存&应用」to avoid repeated Xray restarts on multi-remove)
const vnodeMemberDraft = ref(null); // { groupId, group, pendingManualRemoved: [{ nodeId, member, index }], pendingCount }
let baselineSignature = '';
let userPickedExitLocally = false;
let vmScrollRaf = 0;

function scrollActiveVNodeMemberIntoView(force = false) {
  if (typeof window === 'undefined') return;
  if (shellState.activeTab !== 0) return;
  const item = selectedVNodeItem.value;
  const wrap = vnodeMembersRef.value;
  if (!item || !wrap) return;
  const cards = wrap.querySelectorAll('.fss-acc-vm-tile');
  if (!cards.length) return;
  let cols = 4;
  try {
    const gtc = window.getComputedStyle(wrap).gridTemplateColumns || '';
    const parsedCols = gtc.trim().split(/\s+/).filter(Boolean).length;
    if (parsedCols >= 1 && parsedCols <= 8) cols = parsedCols;
  } catch { /* fallback 4 */ }
  const totalRows = Math.ceil(cards.length / cols);
  if (totalRows <= VNODE_MEMBER_MAX_ROWS || wrap.scrollHeight <= wrap.clientHeight + 1) {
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
  if (!force && elTop >= wrap.scrollTop && elBottom <= wrap.scrollTop + boxH) {
    return;
  }
  const activeRow = Math.floor(activeIdx / cols);
  const topRow = activeRow < VNODE_MEMBER_MAX_ROWS
    ? 0
    : Math.max(0, Math.min(totalRows - VNODE_MEMBER_MAX_ROWS, activeRow - 3));
  const anchorEl = cards[topRow * cols];
  wrap.scrollTop = anchorEl ? anchorEl.offsetTop : 0;
}

function scheduleScrollActiveVNodeMember(force = false) {
  if (typeof window === 'undefined') return;
  if (vmScrollRaf) cancelAnimationFrame(vmScrollRaf);
  vmScrollRaf = requestAnimationFrame(async () => {
    vmScrollRaf = 0;
    await nextTick();
    scrollActiveVNodeMemberIntoView(force);
  });
}

let detach = null;
onMounted(() => {
  detach = store.attach();
  syncNodesHost();
  hydrateFromHost(true);
  scheduleScrollActiveVNodeMember(true);
});
onBeforeUnmount(() => {
  if (vmScrollRaf) cancelAnimationFrame(vmScrollRaf);
  if (detach) detach();
});

const accState = computed(() => accountHostSnapshot.value || null);
const pkgType = computed(() => String(accState.value?.pkgType || 'full').toLowerCase());
const pluginEnabled = computed(() => Boolean(accState.value?.enabled));
const savedNodeId = computed(() => String(accState.value?.runningId || ''));
const savedMode = computed(() => String(accState.value?.savedMode || '7'));
const chainCandidates = computed(() => accState.value?.chainCandidates || { relays: [], landings: [] });
const cfgErr = computed(() => accState.value?.cfgErr || null);
const mainTargetHint = computed(() => String(accState.value?.mainTargetHint || ''));
const profileLoadFailed = computed(() =>
  props.productionGuard && !['loading', 'ok'].includes(loadState.value)
);
const retryingProfile = ref(false);

async function retryLoadProfiles() {
  if (retryingProfile.value) return;
  retryingProfile.value = true;
  try {
    await reloadFromBridge({ _retried: true });
  } finally {
    retryingProfile.value = false;
  }
}

const canUseBootVNodeCache = computed(() => {
  if (loadState.value !== 'loading') return false;
  const hint = mainTargetHint.value;
  const cache = bootVNodeCache.value;
  if (!hint || hint === 'main' || !cache) return false;
  return cache.mainGroupId === hint && Array.isArray(cache.nodeGroups) && cache.nodeGroups.some((g) => g.id === hint);
});

const bootHostNodes = computed(() => {
  if (!canUseBootVNodeCache.value) return [];
  const out = [];
  for (const sec of nodesHostSnapshot.value?.sections || []) {
    for (const n of sec.nodes || []) {
      out.push({
        id: String(n.id || ''),
        identity: String(n.identity || ''),
        name: String(n.name || ''),
        type: Number(n.type || 0),
        typeName: String(n.typeLabel || ''),
        group: String(n.group || ''),
        ss_obfs: String(n.ss_obfs || ''),
        shuntSupported: n.shuntSupported !== false,
        cfgErr: n.cfgErr || null,
        latency: n.latency || '',
      });
    }
  }
  return out;
});

const effectiveNodeGroups = computed(() =>
  canUseBootVNodeCache.value ? (bootVNodeCache.value?.nodeGroups || []) : (nodeGroups.value || [])
);

const effectiveNodesForVNode = computed(() =>
  displayNodes.value.length ? displayNodes.value : bootHostNodes.value
);

const effectiveObservatory = computed(() => {
  if (observatory.value.outbounds.length || Object.keys(observatory.value.balancers || {}).length) {
    return observatory.value;
  }
  const cachedObs = canUseBootVNodeCache.value ? bootVNodeCache.value?.observatory : null;
  if (!cachedObs || typeof cachedObs !== 'object') return observatory.value;
  const list = Array.isArray(cachedObs.outbounds) ? cachedObs.outbounds : [];
  const byTag = new Map();
  for (const it of list) {
    if (it?.tag) byTag.set(it.tag, it);
  }
  return {
    outbounds: list,
    byTag,
    balancers: (cachedObs.balancers && typeof cachedObs.balancers === 'object') ? cachedObs.balancers : {},
  };
});

const committedMainTarget = computed(() => {
  if (canUseBootVNodeCache.value) {
    return bootVNodeCache.value?.mainTarget || null;
  }
  if (runtimeState.value === 'disabled') {
    return savedProfiles.value?.main_target || null;
  }
  return runningProfiles.value ? (runningProfiles.value.main_target || null) : (mainTarget.value || null);
});

const activeMainGroup = computed(() => {
  if (committedMainTarget.value?.kind !== 'group') return null;
  return effectiveNodeGroups.value.find((g) => g.id === committedMainTarget.value.group_id) || null;
});

const savedExitKey = computed(() =>
  activeMainGroup.value ? `${VNODE_PREFIX}${activeMainGroup.value.id}` : savedNodeId.value
);

const evaluatedVirtualNodes = computed(() => {
  const obsMap = effectiveObservatory.value.byTag;
  const balMap = effectiveObservatory.value.balancers;
  const draft = vnodeMemberDraft.value;
  const evalNodeList = effectiveNodesForVNode.value;
  return effectiveNodeGroups.value.map((origGroup, idx) => {
    const hasDraft = Boolean(draft && draft.groupId === origGroup.id);
    const group = hasDraft ? draft.group : origGroup;
    const evalRes = evaluateGroupMembers(group, evalNodeList, {
      capabilities: capabilities.value,
      limits: limits.value,
    });
    const strategy = getGroupStrategyInfo(group.strategy);
    const isManual = group.strategy === 'manual';
    const balTag = `bal_${group.id}`;
    const balInfo = balMap[balTag] || null;
    const overrideTag = balInfo?.override_target || '';
    const principleTags = Array.isArray(balInfo?.principle_targets) ? balInfo.principle_targets : [];
    const firstLivePrinciple = group.strategy === 'round_robin'
      ? (principleTags.find((t) => { const o = obsMap.get(t); return !o || o.alive !== false; }) || principleTags[0] || '')
      : (principleTags[0] || '');
    const activeTag = isManual
      ? (overrideTag || evalRes.selectedMember?.tag || '')
      : (overrideTag || firstLivePrinciple);

    const memberRows = evalRes.validMembers.map((m) => {
      const obs = m.tag ? obsMap.get(m.tag) : null;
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
      const displayLatText = (obs && !obs.alive) ? '离线' : (lat.text || '--');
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
    const pendingManualRemoved = hasDraft ? (draft.pendingManualRemoved || []) : [];
    return {
      vSeq: idx + 1,
      group,
      origGroup,
      hasDraft,
      strategy,
      isManual,
      evalRes,
      memberRows,
      overrideTag,
      activeMember,
      activeInRuntime,
      pendingManualRemoved,
    };
  });
});

const enabledVirtualNodes = computed(() =>
  evaluatedVirtualNodes.value.filter((item) =>
    item.evalRes.validMembers.length > 0 ||
    item.group.id === selectedVirtualGroupId.value ||
    item.group.id === committedMainTarget.value?.group_id
  )
);

const isVirtualSelected = computed(() => selectedExitKey.value.startsWith(VNODE_PREFIX));

const selectedVirtualGroupId = computed(() =>
  isVirtualSelected.value ? selectedExitKey.value.slice(VNODE_PREFIX.length) : ''
);

const selectedVNodeItem = computed(() => {
  if (!isVirtualSelected.value) return null;
  return evaluatedVirtualNodes.value.find((item) => item.group.id === selectedVirtualGroupId.value) || null;
});

// Grouped node options built from live nodesHostSnapshot (0 extra requests)
const nodeOptionGroups = computed(() => {
  const sections = nodesHostSnapshot.value?.sections || [];
  const out = [];
  for (const sec of sections) {
    const items = sec.nodes || [];
    if (items.length) out.push({ label: sec.label, items });
  }
  return out;
});

const selectedNodeLatency = computed(() => {
  const sid = String(selectedNodeId.value || '');
  if (!sid) return '';
  for (const sec of nodesHostSnapshot.value?.sections || []) {
    const found = (sec.nodes || []).find((n) => String(n.id) === sid);
    if (found) return String(found.latency || '');
  }
  return '';
});

const totalNodeCount = computed(() =>
  (nodesHostSnapshot.value?.sections || []).reduce((acc, s) => acc + (s.nodes?.length || 0), 0)
);
const isBootHydrating = computed(() => {
  if (!props.productionGuard) return false;
  if (!shellState.ready) return true;
  if (totalNodeCount.value === 0) return false;
  if (loadState.value !== 'loading') return false;
  if (mainTargetHint.value === 'main') return false;
  if (canUseBootVNodeCache.value) return false;
  return true;
});

const recommendAirportUrl = computed(() => {
  if (!shellState.notices?.enabled) return '';
  return String(shellState.notices?.adsUrl1 || '').trim();
});
const recommendAirportDesc = computed(() => String(shellState.notices?.adsDes1 || '').trim());

const currentProtocolMeta = computed(() =>
  PROTOCOL_TABS.find((p) => p.flag === form.value.flag) || PROTOCOL_TABS[0]
);

const shuntSupported = computed(() =>
  isVirtualSelected.value || isProtocolShuntSupported(form.value.flag, form.value.ss_obfs, pkgType.value)
);

const hasTopLevelChange = computed(() => {
  const exitChanged = Boolean(selectedExitKey.value && selectedExitKey.value !== savedExitKey.value);
  const modeChanged = Boolean(selectedMode.value && selectedMode.value !== savedMode.value);
  return exitChanged || modeChanged;
});

const hasVNodeMemberEdit = computed(() =>
  Boolean(isVirtualSelected.value && vnodeMemberDraft.value && vnodeMemberDraft.value.groupId === selectedVirtualGroupId.value)
);

const hasAnyEdit = computed(() =>
  (!isVirtualSelected.value && formDirty.value) || hasTopLevelChange.value || hasVNodeMemberEdit.value
);

const vnodeDraftChangeSummary = computed(() => {
  const item = selectedVNodeItem.value;
  if (!item || !item.hasDraft) return '';
  const origCnt = evaluateGroupMembers(item.origGroup, displayNodes.value, {
    capabilities: capabilities.value,
    limits: limits.value,
  }).validMembers.length;
  const curCnt = item.evalRes.validMembers.length;
  const diff = origCnt - curCnt;
  if (diff > 0) return `待移出 ${diff} 个成员`;
  if (diff < 0) return `待恢复 ${Math.abs(diff)} 个成员`;
  return '虚拟节点成员已调整';
});

function captureSignature() {
  return JSON.stringify(form.value);
}

function hydrateFromHost(force = false) {
  const st = accState.value;
  if (!st) return;
  const hostNodeId = String(st.selectedId || st.runningId || '');
  const hostMode = String(st.mode || st.savedMode || '7');
  if (!force && formDirty.value && !isVirtualSelected.value && hostNodeId === selectedNodeId.value) return;

  selectedNodeId.value = hostNodeId;
  selectedMode.value = hostMode;
  if (force || !userPickedExitLocally) {
    selectedExitKey.value = activeMainGroup.value
      ? `${VNODE_PREFIX}${activeMainGroup.value.id}`
      : hostNodeId;
  }
  if (st.node) {
    form.value = normalizeNodeForEditor(st.node, { pkgType: pkgType.value });
  } else {
    form.value = createEmptyNodeForm('shadowsocks', { pkgType: pkgType.value });
  }
  baselineSignature = captureSignature();
  formDirty.value = false;
  errorMsg.value = '';
}

watch(
  () => [accState.value?.selectedId, accState.value?.runningId, accState.value?.mode, accState.value?.nodeDigest],
  () => {
    hydrateFromHost(false);
  }
);

watch(
  () => [activeMainGroup.value?.id || '', loadState.value],
  ([gid]) => {
    if (userPickedExitLocally) return;
    selectedExitKey.value = gid ? `${VNODE_PREFIX}${gid}` : (selectedNodeId.value || savedNodeId.value);
  }
);

watch(
  () => [
    selectedVNodeItem.value?.group?.id || '',
    selectedVNodeItem.value?.activeMember?.nodeId || '',
    selectedVNodeItem.value?.memberRows?.length || 0,
    shellState.activeTab,
    isBootHydrating.value,
  ],
  ([gid, activeId, _len, tab, hydrating], prev) => {
    if (!gid || tab !== 0 || hydrating) return;
    const switchedGroupOrTab = !prev || prev[0] !== gid || prev[3] !== tab || prev[4] !== hydrating;
    if (activeId) scheduleScrollActiveVNodeMember(switchedGroupOrTab);
  },
  { flush: 'post' }
);

function onExitDropdownChange() {
  errorMsg.value = '';
  vnodeMemberDraft.value = null;
  const val = String(selectedExitKey.value || '');
  if (!val) return;
  userPickedExitLocally = true;
  if (val.startsWith(VNODE_PREFIX)) {
    formDirty.value = false;
    return;
  }
  selectedNodeId.value = val;
  host.value?.selectAccountNode?.(val);
  syncNodesHost();
  const st = accState.value;
  if (st?.node) {
    form.value = normalizeNodeForEditor(st.node, { pkgType: pkgType.value });
    baselineSignature = captureSignature();
    formDirty.value = false;
  }
}

function onModeDropdownChange() {
  errorMsg.value = '';
  if (!isVirtualSelected.value) {
    host.value?.selectAccountMode?.(String(selectedMode.value || '7'));
  }
}

function onFormDirty() {
  errorMsg.value = '';
  formDirty.value = captureSignature() !== baselineSignature;
}

function resetChanges() {
  userPickedExitLocally = false;
  vnodeMemberDraft.value = null;
  if (savedNodeId.value && savedNodeId.value !== selectedNodeId.value) {
    host.value?.selectAccountNode?.(savedNodeId.value);
  }
  if (savedMode.value && savedMode.value !== selectedMode.value) {
    host.value?.selectAccountMode?.(savedMode.value);
  }
  syncNodesHost();
  hydrateFromHost(true);
}

async function openEditVirtualNode() {
  if (!selectedVNodeItem.value || loadState.value === 'loading') return;
  if (!catalogReady.value) await ensureCatalogReady();
  groupModal.value = { open: true, group: selectedVNodeItem.value.group };
}

function restoreMainTarget(prev) {
  if (prev) profiles.value.main_target = prev;
  else delete profiles.value.main_target;
}

async function handleSaveVirtualNode(saved) {
  if (!Array.isArray(profiles.value.node_groups)) profiles.value.node_groups = [];
  const prevGroups = JSON.parse(JSON.stringify(profiles.value.node_groups));
  const prevMain = profiles.value.main_target ? JSON.parse(JSON.stringify(profiles.value.main_target)) : null;
  const list = profiles.value.node_groups;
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
    list.push(next);
  }
  groupModal.value.open = false;
  const ok = await commitProfilesImmediate();
  if (ok === false) {
    profiles.value.node_groups = prevGroups;
    restoreMainTarget(prevMain);
    errorMsg.value = statusBanner.value?.text || '保存虚拟节点配置失败，请检查配置。';
  } else if (vnodeMemberDraft.value?.groupId === next.id) {
    vnodeMemberDraft.value = null;
  }
}

function notifyToastWarn(text, duration = 3400) {
  if (typeof window !== 'undefined' && window.FssUi && typeof window.FssUi.msg === 'function') {
    window.FssUi.msg(text, { tone: 'warn', duration });
  } else {
    showBanner('warn', text, { duration });
  }
}

function ensureVNodeDraft(item) {
  if (vnodeMemberDraft.value && vnodeMemberDraft.value.groupId === item.group.id) {
    return vnodeMemberDraft.value;
  }
  const cloned = JSON.parse(JSON.stringify(item.origGroup || item.group));
  const next = { groupId: item.group.id, group: cloned, pendingManualRemoved: [] };
  vnodeMemberDraft.value = next;
  return next;
}

function syncOrClearVNodeDraft(origGroup) {
  const draft = vnodeMemberDraft.value;
  if (!draft || !origGroup) return;
  if (JSON.stringify(draft.group) === JSON.stringify(origGroup)) {
    vnodeMemberDraft.value = null;
  }
}

async function stageRemoveVNodeMember(item, member) {
  if (!item || !member || applying.value || saving.value || loadState.value === 'loading') return;
  errorMsg.value = '';
  if (item.evalRes.validMembers.length <= 1) {
    notifyToastWarn('虚拟节点至少需要保留 1 个有效成员节点，无法移出最后一个成员。');
    return;
  }
  const nodeId = String(member.nodeId || '');
  const label = String(member.label || `节点 #${nodeId}`);
  const draft = ensureVNodeDraft(item);
  const g = draft.group;

  const arr = g.members || [];
  const idx = arr.findIndex((m) => String(m.node_id) === nodeId || (member.identity && m.identity === member.identity));
  if (idx < 0) return;
  const [removed] = arr.splice(idx, 1);
  draft.pendingManualRemoved.push({ nodeId, label, member: removed, index: idx });
  if (g.strategy === 'manual' && String(g.selected_member?.node_id || '') === nodeId) {
    g.selected_member = arr[0] ? { ...arr[0] } : null;
  }
  vnodeMemberDraft.value = { ...draft };
  syncOrClearVNodeDraft(item.origGroup);
}

function stageRestoreManualMember(item, entry) {
  if (!item || !entry || !vnodeMemberDraft.value || vnodeMemberDraft.value.groupId !== item.group.id) return;
  const draft = vnodeMemberDraft.value;
  const g = draft.group;
  if (!Array.isArray(g.members)) g.members = [];
  if (!g.members.some((m) => String(m.node_id) === String(entry.nodeId))) {
    const pos = Math.max(0, Math.min(g.members.length, Number(entry.index) || g.members.length));
    g.members.splice(pos, 0, entry.member);
  }
  draft.pendingManualRemoved = (draft.pendingManualRemoved || []).filter((x) => x.nodeId !== entry.nodeId);
  vnodeMemberDraft.value = { ...draft };
  syncOrClearVNodeDraft(item.origGroup);
}

function onVNodeTileClick(item, m) {
  if (!item || !m || loadState.value === 'loading') return;
  if (item.isManual) {
    if (item.hasDraft) {
      const draft = ensureVNodeDraft(item);
      draft.group.selected_member = {
        node_id: String(m.nodeId),
        identity: sanitizeSingleLineText(m.identity || ''),
        label_snapshot: sanitizeSingleLineText(m.label || '').trim(),
      };
      vnodeMemberDraft.value = { ...draft };
      return;
    }
    selectManualVNodeMember(item, m);
    return;
  }
  if (item.activeInRuntime && overridingGroupId.value !== item.group.id) {
    overrideGroup(item.group.id, m.isOverride ? '' : m.tag);
  }
}

async function selectManualVNodeMember(item, member) {
  if (!item || !member || !item.isManual || saving.value || overridingGroupId.value === item.group.id) return;
  if (member.isActive) return;
  errorMsg.value = '';
  // Fast Scheme A path: balancer-backed running manual virtual node switches via gRPC
  // + atomic ledger persistence in ~200ms without rebuilding Xray or restarting services.
  if (runtimeState.value !== 'disabled' && item.activeInRuntime && member.tag) {
    const res = await overrideGroup(item.group.id, member.tag);
    if (!res?.ok) {
      errorMsg.value = res?.message || statusBanner.value?.text || '切换虚拟节点成员失败，请检查配置。';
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
    errorMsg.value = statusBanner.value?.text || '切换虚拟节点成员失败，请检查配置。';
  }
}

async function handleSaveApply() {
  if (applying.value || saving.value) return;
  errorMsg.value = '';
  if (!selectedExitKey.value) {
    errorMsg.value = '当前主节点待选，请先在上方选择一个主节点或虚拟节点。';
    return;
  }

  // Case 1: Selected main exit is a Virtual Node
  if (isVirtualSelected.value) {
    if (loadState.value === 'loading') {
      errorMsg.value = '正在同步虚拟节点档案，请稍候片刻再保存。';
      return;
    }
    const vItem = selectedVNodeItem.value;
    if (!vItem || !vItem.evalRes.validMembers.length) {
      errorMsg.value = '所选虚拟节点没有可用成员节点，请先在编辑弹窗中调整。';
      return;
    }
    applying.value = true;
    try {
      const targetChanged =
        committedMainTarget.value?.kind !== 'group' ||
        committedMainTarget.value.group_id !== vItem.group.id;
      const memberDraftChanged = hasVNodeMemberEdit.value;
      const modeChanged = selectedMode.value !== savedMode.value;
      if (targetChanged || memberDraftChanged) {
        const prevGroups = JSON.parse(JSON.stringify(profiles.value.node_groups || []));
        const prevMain = profiles.value.main_target
          ? JSON.parse(JSON.stringify(profiles.value.main_target))
          : null;
        if (memberDraftChanged && vnodeMemberDraft.value) {
          if (!Array.isArray(profiles.value.node_groups)) profiles.value.node_groups = [];
          const gIdx = profiles.value.node_groups.findIndex((g) => g.id === vItem.group.id);
          const nextGroup = JSON.parse(JSON.stringify(vnodeMemberDraft.value.group));
          if (gIdx >= 0) profiles.value.node_groups.splice(gIdx, 1, nextGroup);
          else profiles.value.node_groups.push(nextGroup);
        }
        if (targetChanged) {
          profiles.value.main_target = {
            kind: 'group',
            group_id: vItem.group.id,
            label_snapshot: sanitizeSingleLineText(vItem.group.name || vItem.group.id).trim(),
          };
        }
        const ok = await commitProfilesImmediate();
        if (ok === false) {
          profiles.value.node_groups = prevGroups;
          restoreMainTarget(prevMain);
          errorMsg.value = statusBanner.value?.text || '应用虚拟节点配置失败，请检查配置。';
          return;
        }
        if (memberDraftChanged) vnodeMemberDraft.value = null;
      }
      if (modeChanged && host.value?.applyAccountForm) {
        const fallbackRealId = savedNodeId.value || vItem.evalRes.validMembers[0]?.nodeId || '';
        const res = await host.value.applyAccountForm({
          nodeId: fallbackRealId,
          mode: selectedMode.value,
          flag: form.value.flag,
          type: protocolFlagToType(form.value.flag),
          form: JSON.parse(JSON.stringify(form.value)),
          formDirty: false,
        });
        if (res && res.ok === false && res.error) {
          errorMsg.value = res.error;
          return;
        }
      } else if (!targetChanged && !memberDraftChanged && !modeChanged) {
        showBanner('info', '当前配置与运行状态一致。');
      }
      userPickedExitLocally = false;
    } catch (e) {
      errorMsg.value = e?.message || '应用虚拟节点主出口失败。';
    } finally {
      applying.value = false;
    }
    return;
  }

  // Case 2: Selected main exit is a Real Node
  if (selectedMode.value === '7' && !shuntSupported.value) {
    errorMsg.value = `当前节点协议（${currentProtocolMeta.value.fullLabel}）暂不支持 Xray 分流模式，请先切换模式或更换节点。`;
    return;
  }

  const check = validateNodeForm(form.value, {
    context: 'account',
    pkgType: pkgType.value,
    forEnable: pluginEnabled.value,
  });
  if (!check.ok) {
    errorMsg.value = check.error;
    return;
  }

  if (!host.value?.applyAccountForm) {
    errorMsg.value = '当前宿主桥未提供帐号保存接口。';
    return;
  }

  applying.value = true;
  try {
    // If previously bound to a Virtual Node, atomically switch back to the chosen real node in one Tier 2 hot-reload.
    const wasVirtual =
      committedMainTarget.value?.kind === 'group' ||
      runningProfiles.value?.main_target?.kind === 'group' ||
      profiles.value.main_target?.kind === 'group';
    if (wasVirtual) {
      const prevMain = profiles.value.main_target
        ? JSON.parse(JSON.stringify(profiles.value.main_target))
        : null;
      const targetRealId = selectedNodeId.value ? String(selectedNodeId.value) : '';
      delete profiles.value.main_target;
      const cleared = await commitProfilesImmediate(targetRealId ? { mainNodeId: targetRealId } : {});
      if (cleared === false) {
        restoreMainTarget(prevMain);
        errorMsg.value = statusBanner.value?.text || '解除虚拟节点主出口失败，请检查配置。';
        return;
      }
    }

    const needHostSave =
      !wasVirtual ||
      formDirty.value ||
      selectedMode.value !== savedMode.value;

    if (needHostSave) {
      const res = await host.value.applyAccountForm({
        nodeId: selectedNodeId.value,
        mode: selectedMode.value,
        flag: form.value.flag,
        type: protocolFlagToType(form.value.flag),
        form: JSON.parse(JSON.stringify(form.value)),
        formDirty: formDirty.value,
        xdriveJson: check.xdriveJson || null,
        socksJson: check.socksJson || null,
        wireguardJson: check.wireguardJson || null,
        wireguardServer: check.wireguardServer || '',
        wireguardPort: check.wireguardPort || '',
        normalizedHy2: check.normalizedHy2 || null,
        normalizedMieru: check.normalizedMieru || null,
      });
      if (res && res.ok === false && res.error) {
        errorMsg.value = res.error;
        return;
      }
    }
    baselineSignature = captureSignature();
    formDirty.value = false;
    userPickedExitLocally = false;
  } catch (e) {
    errorMsg.value = e?.message || '保存应用时发生错误。';
  } finally {
    applying.value = false;
  }
}

function formatNodeOptLabel(n) {
  return formatPhysicalNodeOptionLabel(n, displayIdx(n.id));
}

function formatVNodeOptLabel(item) {
  return formatVirtualNodeOptionLabel(item.group, item.vSeq, item.evalRes.validMembers.length);
}
</script>

<template>
  <div class="fss-adv-shunt fss-acc-page" :data-fss-skin="skin">
    <div v-if="statusBanner" class="fss-banner" :class="`is-${statusBanner.tone}`" role="status">
      <span>{{ statusBanner.text }}</span>
      <button type="button" class="fss-icon-btn" aria-label="关闭提示" @click="store.statusBanner.value = null">×</button>
    </div>

    <div v-if="profileLoadFailed" class="fss-banner is-warn" role="alert">
      <span>
        {{ mainTargetHint && mainTargetHint !== 'main'
          ? `虚拟节点档案加载失败（${loadErrorMsg || '服务正在重启或浏览器缓存了旧脚本'}），当前暂未展示虚拟节点，请点击「重试加载」或按 Ctrl+Shift+R 强刷。`
          : `分流与虚拟节点档案未就绪（${loadErrorMsg || '请稍候重试'}）。` }}
      </span>
      <button type="button" class="fss-btn fss-btn--xs" :disabled="retryingProfile" @click="retryLoadProfiles">
        {{ retryingProfile ? '加载中...' : '重试加载' }}
      </button>
    </div>

    <!-- Initial DBus Hydration Placeholder (prevents empty-node flash during ~15ms parallel boot fetch) -->
    <section v-if="isBootHydrating" class="fss-kv-card fss-acc-card fss-acc-hydrating" aria-busy="true"></section>

    <!-- Empty State -->
    <section v-else-if="totalNodeCount === 0" class="fss-acc-empty">
      <div class="fss-acc-empty-title">还没有配置任何代理节点</div>
      <p>推荐先配置机场订阅（支持 Clash YAML / 通用订阅 / 分享链接与本地文件导入），也可以手动添加单个节点。</p>
      <div class="fss-acc-empty-ops">
        <button type="button" class="fss-btn fss-btn--primary" @click="host?.openSubscribeTab?.()">
          <FssIcon name="sync" size="xs" />
          <span>配置机场订阅</span>
        </button>
        <button type="button" class="fss-btn" @click="openAddNodeModal()">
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

    <!-- Unified Single Account + Protocol / Virtual Node Card -->
    <section v-else class="fss-kv-card fss-acc-card">
      <div class="fss-kv-band">
        <div class="fss-kv-band-left">
          <span>主节点与代理模式</span>
          <template v-if="isVirtualSelected && selectedVNodeItem">
            <span class="fss-badge fss-badge--purple">虚拟节点 · {{ selectedVNodeItem.strategy.label }}</span>
            <span class="fss-badge fss-badge--muted fss-mono">{{ selectedVNodeItem.evalRes.validMembers.length }} 成员</span>
          </template>
          <template v-else-if="!selectedExitKey">
            <span class="fss-badge fss-badge--warn">主节点待选</span>
          </template>
          <template v-else>
            <span class="fss-badge fss-badge--proxy">{{ currentProtocolMeta.fullLabel }}</span>
            <span class="fss-badge fss-badge--muted fss-mono" :title="`序号 ${displayIdx(selectedNodeId)} (内部 ID #${selectedNodeId})`">#{{ displayIdx(selectedNodeId) }}</span>
            <span v-if="formDirty" class="fss-badge fss-badge--warn">参数已改动</span>
          </template>
        </div>
        <div class="fss-kv-band-right">
          <button type="button" class="fss-btn fss-btn--xs fss-btn--ghost" @click="host?.switchToNodesTab?.()">
            <FssIcon name="list" size="xs" />
            <span>节点管理</span>
          </button>
        </div>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="当前主节点" hint-key="main_node" /></div>
        <div class="fss-kv-val">
          <div class="fss-acc-node-line">
            <select
              v-model="selectedExitKey"
              class="fss-select fss-ctrl-auto fss-acc-node-sel"
              aria-label="选择当前主节点"
              @change="onExitDropdownChange"
            >
              <option v-if="!selectedExitKey" value="" disabled>— 主节点待选（请选择节点）—</option>
              <optgroup
                v-if="enabledVirtualNodes.length"
                :label="`虚拟节点 (${enabledVirtualNodes.length})`"
              >
                <option
                  v-for="item in enabledVirtualNodes"
                  :key="`vnode-${item.group.id}`"
                  :value="`${VNODE_PREFIX}${item.group.id}`"
                >
                  {{ formatVNodeOptLabel(item) }}
                </option>
              </optgroup>
              <optgroup v-for="grp in nodeOptionGroups" :key="grp.label" :label="`${grp.label} (${grp.items.length})`">
                <option v-for="n in grp.items" :key="n.id" :value="n.id">{{ formatNodeOptLabel(n) }}</option>
              </optgroup>
            </select>
            <template v-if="isVirtualSelected && selectedVNodeItem">
              <button
                type="button"
                class="fss-btn fss-btn--xs fss-acc-act-btn"
                title="编辑虚拟节点策略与成员"
                aria-label="编辑虚拟节点"
                @click="openEditVirtualNode"
              ><FssIcon name="edit" size="xs" /></button>
            </template>
            <template v-else-if="selectedNodeId">
              <button
                type="button"
                class="fss-btn fss-btn--xs fss-acc-act-btn"
                title="分享链接 / 二维码"
                aria-label="分享二维码"
                @click="handleOpenQr(selectedNodeId)"
              ><FssIcon name="qr" size="xs" /></button>
              <button
                type="button"
                class="fss-btn fss-btn--xs fss-acc-act-btn"
                title="在弹窗中编辑（含别名）"
                aria-label="编辑节点"
                @click="openEditNodeModal(selectedNodeId)"
              ><FssIcon name="edit" size="xs" /></button>
            </template>
          </div>
        </div>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="代理模式" hint-key="mode" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <select v-model="selectedMode" class="fss-select fss-ctrl-auto" aria-label="选择代理模式" @change="onModeDropdownChange">
              <option
                v-for="opt in MAIN_MODE_OPTIONS"
                :key="opt.value"
                :value="opt.value"
                :disabled="opt.value === '7' && !shuntSupported"
              >
                {{ opt.label }}{{ opt.value === '7' && !shuntSupported ? '（当前节点不支持）' : '' }}
              </option>
            </select>
          </div>
        </div>
      </div>

      <!-- Compact Unified Virtual Node Header + Live Member Grid -->
      <template v-if="isVirtualSelected && selectedVNodeItem">
        <div class="fss-kv-band fss-acc-vm-band fss-acc-vnode-band">
          <div class="fss-kv-band-left fss-acc-vm-head-left">
            <button
              type="button"
              class="fss-acc-vm-title-btn"
              title="点击查看成员颜色含义与全部调度策略对比"
              @click="openHintModal('node_group_strategy')"
            >成员节点（{{ selectedVNodeItem.memberRows.length }}）</button>
            <button
              type="button"
              class="fss-badge fss-badge--purple fss-acc-vm-strat-btn"
              :title="`点击查看「${selectedVNodeItem.strategy.label}」策略详细说明`"
              @click="openHintModal(`vnode_strategy_${selectedVNodeItem.group.strategy}`)"
            >{{ selectedVNodeItem.strategy.label }}</button>
            <span
              v-if="selectedVNodeItem.activeMember"
              class="fss-badge fss-badge--direct fss-acc-vm-active-pill"
              :title="`${selectedVNodeItem.activeMember.label}${selectedVNodeItem.activeMember.lat.text && selectedVNodeItem.activeMember.lat.level !== 'na' ? ' · ' + selectedVNodeItem.activeMember.lat.text : ''}`"
            >
              ● {{ selectedVNodeItem.activeMember.label }}
              <template v-if="selectedVNodeItem.activeMember.lat.text && selectedVNodeItem.activeMember.lat.level !== 'na'">
                · {{ selectedVNodeItem.activeMember.lat.text }}
              </template>
            </span>
            <span v-else class="fss-badge fss-badge--muted">待应用生效</span>
            <span v-if="selectedVNodeItem.hasDraft" class="fss-badge fss-badge--warn">
              {{ vnodeDraftChangeSummary }}
            </span>
          </div>
          <div class="fss-kv-band-right">
            <button
              v-if="selectedVNodeItem.hasDraft"
              type="button"
              class="fss-btn fss-btn--xs"
              :disabled="applying || saving"
              @click="vnodeMemberDraft = null"
            >撤销更改</button>
            <button
              v-if="!selectedVNodeItem.isManual && selectedVNodeItem.overrideTag"
              type="button"
              class="fss-btn fss-btn--xs"
              title="解除手动锁定，恢复自动调度"
              :disabled="overridingGroupId === selectedVNodeItem.group.id"
              @click="overrideGroup(selectedVNodeItem.group.id, '')"
            >
              <FssIcon name="unlock" size="xs" />
              <span>解除锁定</span>
            </button>
            <button
              v-if="selectedVNodeItem.activeInRuntime"
              type="button"
              class="fss-btn fss-btn--xs"
              :disabled="probing"
              @click="probeGroups()"
            >
              <FssIcon name="speed" size="xs" />
              <span>{{ probing ? '复测中...' : '立即复测' }}</span>
            </button>
            <button type="button" class="fss-btn fss-btn--xs" @click="openVNodeLogModal">
              <FssIcon name="terminal" size="xs" />
              <span>调度日志</span>
            </button>
            <button type="button" class="fss-btn fss-btn--xs" @click="openEditVirtualNode">
              <FssIcon name="edit" size="xs" />
              <span>编辑策略/成员</span>
            </button>
          </div>
        </div>

        <div class="fss-kv-block fss-acc-vm-block">
          <div ref="vnodeMembersRef" class="fss-acc-vm-grid">
            <div
              v-for="(m, idx) in selectedVNodeItem.memberRows"
              :key="m.nodeId"
              :data-fss-vm-id="m.nodeId"
              class="fss-acc-vm-tile"
              :class="{
                'is-active': m.isActive,
                'is-locked': m.isOverride,
                'is-offline': m.isOffline,
                'is-clickable': selectedVNodeItem.isManual || selectedVNodeItem.activeInRuntime,
              }"
              :title="`#${idx + 1} ${m.label} · ${m.displayLatText}${m.obs && !m.obs.alive && m.obs.last_error ? ' (' + m.obs.last_error + ')' : ''}${m.isActive ? (selectedVNodeItem.isManual ? ' · 已选中' : (m.isOverride ? ' · 已锁定' : ' · 生效中')) : ''}`"
              @click="onVNodeTileClick(selectedVNodeItem, m)"
            >
              <span class="fss-acc-vm-dot" />
              <span class="fss-acc-vm-name">{{ m.label }}</span>
              <span class="fss-acc-vm-meta">
                <FssIcon v-if="m.isOverride" name="lock" size="xs" class="fss-acc-vm-lockpin" />
                <span
                  class="fss-acc-vm-lat fss-mono"
                  :class="[`is-${m.lat.level}`, { 'is-probing': probing && selectedVNodeItem.activeInRuntime }]"
                >{{ m.displayLatText }}</span>
              </span>
              <span class="fss-acc-vm-ops" @click.stop>
                <button
                  v-if="!selectedVNodeItem.isManual && selectedVNodeItem.activeInRuntime"
                  type="button"
                  class="fss-acc-vm-op"
                  :class="{ 'is-locked': m.isOverride }"
                  :disabled="overridingGroupId === selectedVNodeItem.group.id"
                  :title="m.isOverride ? '解除锁定恢复自动调度' : '临时锁定该成员为活跃出口（即时生效）'"
                  :aria-label="m.isOverride ? '解锁成员' : '锁定成员'"
                  @click="overrideGroup(selectedVNodeItem.group.id, m.isOverride ? '' : m.tag)"
                ><FssIcon :name="m.isOverride ? 'unlock' : 'lock'" size="xs" /></button>
                <button
                  type="button"
                  class="fss-acc-vm-op is-del"
                  :disabled="applying || saving"
                  title="移出本虚拟节点（不删除原节点，点击底部「保存&应用」生效）"
                  aria-label="移出成员"
                  @click="stageRemoveVNodeMember(selectedVNodeItem, m)"
                ><FssIcon name="x" size="xs" /></button>
              </span>
            </div>
          </div>

          <!-- Unsaved Staged-Remove Undo Bar (only visible before clicking 保存&应用) -->
          <div
            v-if="selectedVNodeItem.pendingManualRemoved.length"
            class="fss-acc-vm-restore"
          >
            <span class="fss-acc-vm-restore-label">待移出（{{ selectedVNodeItem.pendingManualRemoved.length }}）：</span>
            <button
              v-for="rm in selectedVNodeItem.pendingManualRemoved"
              :key="`rm-${rm.nodeId}`"
              type="button"
              class="fss-acc-vm-rchip is-pending"
              :title="`点击撤销移出「${rm.label}」`"
              @click="stageRestoreManualMember(selectedVNodeItem, rm)"
            >↺ {{ rm.label }}</button>
          </div>
        </div>
      </template>

      <!-- Awaiting Main Node Placeholder -->
      <div v-else-if="!selectedExitKey" class="fss-kv-row">
        <div class="fss-kv-key">主节点状态</div>
        <div class="fss-kv-val">
          <span class="fss-text-muted">当前主节点已清空（主节点待选），请在上方下拉框中选择一个节点或虚拟节点，或前往「节点管理」点选。</span>
        </div>
      </div>

      <!-- Shared 11-Protocol Parameter Form (for real nodes) -->
      <NodeProtocolForm
        v-else
        :form="form"
        context="account"
        :chain-candidates="chainCandidates"
        :chain-latency="selectedNodeLatency"
        :cfg-err="cfgErr"
        @dirty="onFormDirty"
      />

      <div v-if="errorMsg" class="fss-acc-err" role="alert">❌ {{ errorMsg }}</div>

      <!-- Integrated Card Footer Savebar (sticks when dirty) -->
      <footer class="fss-kv-foot" :class="{ 'is-dirty': hasAnyEdit }">
        <div class="fss-acc-save-info">
          <template v-if="hasAnyEdit">
            <span v-if="hasVNodeMemberEdit">⚠️ 虚拟节点成员已调整（{{ vnodeDraftChangeSummary }}），点击右侧「保存&amp;应用」一次性提交生效。</span>
            <span v-else>⚠️ 检测到{{ isVirtualSelected ? '主出口 / 模式' : (formDirty ? '节点参数' : '主节点/模式') }}已变更，点击右侧按钮保存并应用。</span>
          </template>
          <template v-else>
            <span>当前配置与运行状态一致。</span>
          </template>
        </div>
        <div class="fss-acc-save-ops">
          <button v-if="hasAnyEdit" type="button" class="fss-btn fss-btn--sm" :disabled="applying || saving" @click="resetChanges">
            重置更改
          </button>
          <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" :disabled="applying || saving" @click="handleSaveApply">
            {{ applying || saving ? '正在应用...' : '保存&amp;应用' }}
          </button>
        </div>
      </footer>
    </section>

    <GroupEditorModal
      :open="groupModal.open"
      :edit-group="groupModal.group"
      :existing-groups="nodeGroups"
      :nodes="displayNodes"
      :node-sections="nodesHostSnapshot?.sections || []"
      :capabilities="capabilities"
      :limits="limits"
      :saving="saving"
      @close="groupModal.open = false"
      @save="handleSaveVirtualNode"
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
  </div>
</template>

<style scoped>
.fss-acc-page {
  display: flex;
  flex-direction: column;
  gap: 10px;
  padding: 0;
  border: none;
  background: transparent;
}

.fss-banner {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 8px 12px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  font-size: 12px;
  line-height: 1.45;
}
.fss-banner.is-warn { border-color: var(--fss-warn-border); background: var(--fss-warn-soft); color: var(--fss-warn-text); }
.fss-banner.is-info { border-color: var(--fss-proxy-border); background: var(--fss-proxy-soft); color: var(--fss-proxy-text); }
.fss-banner.is-success { border-color: var(--fss-direct-border); background: var(--fss-direct-soft); color: var(--fss-direct-text); }
.fss-banner.is-error { border-color: var(--fss-block-border); background: var(--fss-block-soft); color: var(--fss-block-text); }

.fss-acc-empty {
  padding: 28px 16px;
  text-align: center;
  border-radius: var(--fss-radius);
  border: 1px dashed var(--fss-border-strong);
  background: var(--fss-surface);
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 8px;
}
.fss-acc-empty-title { font-size: 14px; font-weight: 600; }
.fss-acc-empty p { margin: 0; font-size: 12px; color: var(--fss-text-2); max-width: 460px; }
.fss-acc-empty-ops { display: flex; gap: 8px; flex-wrap: wrap; margin-top: 4px; }

.fss-acc-node-line {
  display: flex;
  align-items: center;
  gap: 6px;
  width: 100%;
  min-width: 0;
  flex-wrap: nowrap;
}
.fss-acc-node-sel {
  flex: 0 1 auto;
  min-width: 164px;
  max-width: 100%;
  overflow: hidden;
  text-overflow: ellipsis;
}
.fss-acc-act-btn { flex: none; }

.fss-acc-vnode-band {
  background: linear-gradient(var(--fss-purple-soft), var(--fss-purple-soft)), var(--fss-surface-2);
}
.fss-acc-vm-band {
  border-top: 1px solid var(--fss-kv-hline);
  flex-wrap: nowrap;
  gap: 8px;
}
.fss-acc-vm-head-left {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  flex: 1 1 auto;
  flex-wrap: nowrap;
  min-width: 0;
  overflow: hidden;
}
.fss-acc-vm-title-btn {
  flex: 0 0 auto;
  padding: 0;
  margin: 0;
  border: none;
  background: transparent;
  color: inherit;
  font: inherit;
  font-weight: inherit;
  line-height: inherit;
  white-space: nowrap;
  cursor: pointer;
  border-bottom: 1px dashed transparent;
  transition: border-color 0.14s ease, opacity 0.14s ease;
}
.fss-acc-vm-title-btn:hover {
  border-bottom-color: currentColor;
  opacity: 0.9;
}
.fss-acc-vm-strat-btn {
  flex: 0 0 auto;
  cursor: pointer;
  white-space: nowrap;
  font-family: inherit;
  transition: filter 0.14s ease, border-color 0.14s ease;
}
.fss-acc-vm-strat-btn:hover {
  filter: brightness(1.14);
}
.fss-acc-vm-active-pill {
  flex: 0 1 auto;
  min-width: 0;
  max-width: 195px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.fss-acc-vm-band .fss-kv-band-right {
  flex: 0 0 auto;
  flex-wrap: nowrap;
  gap: 5px;
}
.fss-acc-vm-band .fss-kv-band-right .fss-btn--xs {
  padding: 0 7px;
  white-space: nowrap;
}
.fss-acc-vm-block {
  padding: 9px 12px 10px;
  gap: 7px;
}
.fss-acc-vm-grid {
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
.fss-acc-vm-tile {
  box-sizing: border-box;
  height: var(--vm-row-h);
  padding: 0 7px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  display: flex;
  align-items: center;
  gap: 5px;
  min-width: 0;
  font-size: 11px;
  transition: border-color 0.12s ease, background 0.12s ease;
}
.fss-acc-vm-tile.is-clickable { cursor: pointer; }
.fss-acc-vm-tile:hover {
  border-color: var(--fss-brand-border);
  background: var(--fss-surface-hover);
}
.fss-acc-vm-tile.is-active {
  border-color: var(--fss-direct-border);
  background: var(--fss-direct-soft);
}
.fss-acc-vm-tile.is-offline:not(.is-active) {
  border-color: rgba(239, 68, 68, 0.24);
}
.fss-acc-vm-dot {
  width: 6px;
  height: 6px;
  border-radius: 50%;
  flex: none;
  background: var(--fss-text-3);
  opacity: 0.45;
}
.fss-acc-vm-tile.is-active .fss-acc-vm-dot {
  background: var(--fss-direct);
  opacity: 1;
  box-shadow: 0 0 6px var(--fss-direct);
}
.fss-acc-vm-tile.is-offline:not(.is-active) .fss-acc-vm-dot {
  background: var(--fss-block);
  opacity: 0.85;
}
.fss-acc-vm-name {
  flex: 1;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  font-weight: 500;
  font-size: 11px;
}
.fss-acc-vm-meta {
  display: inline-flex;
  align-items: center;
  gap: 3px;
  flex: none;
}
.fss-acc-vm-lockpin {
  color: var(--fss-direct-text);
  flex: none;
}
.fss-acc-vm-lat {
  font-size: 10.5px;
  text-align: right;
  flex: none;
}
.fss-acc-vm-lat.is-fast { color: var(--fss-direct-text); }
.fss-acc-vm-lat.is-good { color: var(--fss-proxy-text); }
.fss-acc-vm-lat.is-mid { color: var(--fss-warn-text); }
.fss-acc-vm-lat.is-bad { color: var(--fss-block-text); }
.fss-acc-vm-lat.is-na { color: var(--fss-text-3); }
.fss-acc-vm-lat.is-probing { color: var(--fss-text-3) !important; opacity: 0.45; }

.fss-acc-vm-ops {
  display: none;
  align-items: center;
  gap: 3px;
  flex: none;
}
.fss-acc-vm-tile:hover .fss-acc-vm-meta,
.fss-acc-vm-tile:focus-within .fss-acc-vm-meta {
  display: none;
}
.fss-acc-vm-tile:hover .fss-acc-vm-ops,
.fss-acc-vm-tile:focus-within .fss-acc-vm-ops {
  display: inline-flex;
}
.fss-acc-vm-op {
  width: 19px;
  height: 19px;
  padding: 0;
  border-radius: 4px;
  border: 1px solid var(--fss-border);
  background: var(--fss-btn-bg);
  color: var(--fss-text-2);
  cursor: pointer;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex: none;
}
.fss-acc-vm-op:hover:not(:disabled) {
  border-color: var(--fss-brand-border);
  color: var(--fss-brand-text);
  background: var(--fss-brand-soft);
}
.fss-acc-vm-op.is-locked {
  border-color: var(--fss-direct-border);
  background: var(--fss-direct-soft);
  color: var(--fss-direct-text);
}
.fss-acc-vm-op.is-del:hover:not(:disabled) {
  border-color: var(--fss-block-border);
  background: var(--fss-block-soft);
  color: var(--fss-block-text);
}
.fss-acc-vm-op:disabled { opacity: 0.4; cursor: not-allowed; }

.fss-acc-vm-restore {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 5px;
  padding-top: 6px;
  border-top: 1px dashed var(--fss-border);
}
.fss-acc-vm-restore-label {
  font-size: 10.5px;
  color: var(--fss-text-3);
}
.fss-acc-vm-rchip {
  padding: 2px 7px;
  border-radius: 4px;
  border: 1px dashed var(--fss-border-strong);
  background: transparent;
  color: var(--fss-text-2);
  font: inherit;
  font-size: 10.5px;
  cursor: pointer;
}
.fss-acc-vm-rchip.is-pending {
  border-color: var(--fss-warn-border);
  background: var(--fss-warn-soft);
  color: var(--fss-warn-text);
}
.fss-acc-vm-rchip:hover {
  border-color: var(--fss-brand-border);
  color: var(--fss-brand-text);
  background: var(--fss-brand-soft);
}

@media (hover: none) {
  .fss-acc-vm-tile .fss-acc-vm-ops { display: inline-flex; }
  .fss-acc-vm-tile .fss-acc-vm-meta { display: inline-flex; }
}
@container fss-root (max-width: 580px) {
  .fss-acc-vm-band {
    flex-wrap: wrap;
  }
  .fss-acc-vm-grid {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
}

.fss-acc-hydrating {
  min-height: 240px;
}
.fss-acc-err {
  margin: 10px 14px;
  padding: 8px 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-block-border);
  background: var(--fss-block-soft);
  color: var(--fss-block-text);
  font-size: 12px;
}

.fss-acc-save-info { font-size: 12px; color: var(--fss-text-2); }
.fss-acc-save-ops { display: inline-flex; align-items: center; gap: 8px; margin-left: auto; }

@container fss-root (max-width: 580px) {
  .fss-acc-node-line { flex-wrap: wrap; }
  .fss-acc-node-sel { flex: 1 1 100%; width: 100%; min-width: 0; }
}
@media (max-width: 580px) {
  .fss-acc-node-line { flex-wrap: wrap; }
  .fss-acc-node-sel { flex: 1 1 100%; width: 100%; min-width: 0; }
}
</style>
