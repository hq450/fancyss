<script setup>
import { ref, computed, watch, nextTick, provide, onMounted, onBeforeUnmount } from 'vue';
import PresetManager from './PresetManager.vue';
import DeviceCard from './DeviceCard.vue';
import RuleEditorModal from './RuleEditorModal.vue';
import DeviceEditorModal from './DeviceEditorModal.vue';
import TemplateModal from './TemplateModal.vue';
import TrafficTracer from './TrafficTracer.vue';
import IngressGuideModal from './IngressGuideModal.vue';
import WblistInspectModal from './WblistInspectModal.vue';
import {
  MODE_LABELS,
  cardDisplayName,
  cloneDevice,
  cloneRule,
  createCnDirectRule,
  formatBytes,
  hasCnDirectProtection,
  globalAcknowledged,
  isDeviceActive,
  normalizeDefaultAclMode,
  normalizeIngressMode,
  normalizeTarget,
  resolveDefaultKernelMode,
  resolveNodeTarget,
  resolveOutboundKey,
  targetToKey,
} from '../shunt/schema.js';
import { planContextKey } from '../shunt/transaction.js';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';
import { useShuntStore } from '../shared/useShuntStore.js';

const props = defineProps({
  bridge: { type: Object, default: null },
  productionGuard: { type: Boolean, default: false },
});

const store = useShuntStore(props.bridge, props.productionGuard);
const {
  skin,
  mainMode,
  ipv6Requested,
  displayNodes,
  displayCurrentNode,
  catalogReady,
  presets,
  catalogRev,
  rulesetRev,
  lanDevices,
  lanDevicesLoading,
  loadLanDevices,
  tailscalePeers,
  tailscalePeersLoaded,
  tailscalePeersLoading,
  loadTailscalePeers,
  presetMeta,
  rawTrafficStats,
  observatory,
  probing,
  capabilities,
  proxyIpv6,
  deviceIpv6,
  ipv6Label,
  profiles,
  nodeGroups,
  mainTarget,
  savedProfiles,
  runningProfiles,
  runningContext,
  savedRev,
  appliedRev,
  runtimeState,
  loadState,
  loadErrorMsg,
  diagnosticRaw,
  editGen,
  saving,
  checkingStatus,
  syncingStatus,
  planning,
  unresolved,
  context,
  statusBanner,
  undoState,
  isShuntMode,
  usesXray,
  isReadOnlyBlocked,
  statsNorm,
  conflictMap,
  livePlan,
  modifiedCardIds,
  unsaved,
  draftPending,
  dirty,
  headerStatusChip,
  applyFeedback,
  showBanner,
  pushUndo,
  ensureCatalogReady,
  syncFromBridge,
  reloadFromBridge,
  setGlobalAck,
  markDirty,
  prepareTransaction,
  handleDirectApply,
  handleSaveDraft,
  discardDraft,
  checkApplyStatus,
  syncAfterUnresolved,
  downloadDiagnosticJson,
  nodesHostSnapshot,
  nodeDisplayIndexMap,
  openHintModal,
} = store;

provide('fssOpenHint', openHintModal);
provide('fssDisplayIndexMap', nodeDisplayIndexMap);

const nodeSections = computed(() => nodesHostSnapshot.value?.sections || []);
const wblistCounts = computed(() => nodesHostSnapshot.value?.wblistCounts || null);
const showActionableStatusChip = computed(() =>
  Boolean(headerStatusChip.value && headerStatusChip.value.tone !== 'direct')
);

const libraryOpen = ref(false);
function openLibrary() {
  if (unsaved.value || saving.value || unresolved.value) {
    showBanner('warn', '请先暂存当前页面的修改或核对上次应用结果。');
    return;
  }
  libraryOpen.value = true;
}
async function libraryUpdated(status) {
  libraryOpen.value = false;
  await reloadFromBridge();
  if (!isReadOnlyBlocked.value) showBanner('info', status === 'noop' ? '规则内容没有改变。' : '定制规则已暂存，请点击应用生效。');
}

// UI utility states
const showTracer = ref(false);
const expandedCardId = ref('');
const openCardStorageKey = `fancyss:shunt:openCard:${typeof location !== 'undefined' && location.host ? location.host : 'local'}`;
function readStoredOpenCard() {
  try {
    return typeof localStorage !== 'undefined' ? (localStorage.getItem(openCardStorageKey) || '') : '';
  } catch { return ''; }
}
function writeStoredOpenCard(id) {
  try {
    if (typeof localStorage !== 'undefined' && id) localStorage.setItem(openCardStorageKey, id);
  } catch {}
}

const traceHighlight = ref(null);
const locateHighlight = ref(null);
// Modals
const deviceModal = ref({ open: false, mode: 'create', copy: false, card: null });
const templateModal = ref({ open: false, mode: 'export', card: null });
const guideModal = ref({ open: false, tab: 'overview' });
const wblistModal = ref({ open: false, kind: 'black', snapshot: null });
function openWblistInspect(kind) {
  const snap = props.bridge?.pagesHost?.getWblistSnapshot?.() || null;
  wblistModal.value = {
    open: true,
    kind: kind === 'white' ? 'white' : 'black',
    snapshot: snap,
  };
}
function jumpToWblistTab() {
  wblistModal.value.open = false;
  if (typeof props.bridge?.pagesHost?.openWblistTab === 'function') {
    props.bridge.pagesHost.openWblistTab();
  } else if (typeof window !== 'undefined' && typeof window.fssSwitchTab === 'function') {
    window.fssSwitchTab(4);
  }
}
const scopeModal = ref({ open: false, allHosts: false });
const scopeModalRef = ref(null);
useModalA11y(() => scopeModal.value.open, scopeModalRef, () => {
  scopeModal.value.open = false;
});
const { modalStyle: scopeModalStyle } = usePluginModalPosition(
  () => scopeModal.value.open,
  scopeModalRef,
  {
    fallbackWidth: 480,
    matchViewportWidth: false,
    verticalAnchor: 'center',
    maxHeightRatio: 0.82,
  }
);
function openScopeModal({ allHosts = false } = {}) {
  scopeModal.value = { open: true, allHosts: Boolean(allHosts) };
}
function openAddDeviceFromScope() {
  scopeModal.value.open = false;
  openAddDevice();
}

const globalConfirmModal = ref({
  open: false,
  cardKey: '',
  cardTitle: '',
  isRemaining: false,
  hasCnDirect: false,
});
const globalConfirmRef = ref(null);
const feedbackModalRef = ref(null);
useModalA11y(() => globalConfirmModal.value.open, globalConfirmRef, () => {
  globalConfirmModal.value.open = false;
});
const { modalStyle: globalConfirmStyle } = usePluginModalPosition(
  () => globalConfirmModal.value.open,
  globalConfirmRef,
  {
    fallbackWidth: 490,
    matchViewportWidth: false,
    verticalAnchor: 'center',
    maxHeightRatio: 0.86,
  }
);
const { modalStyle: feedbackModalStyle } = usePluginModalPosition(
  () => Boolean(applyFeedback.value.open && !props.bridge?.ui),
  feedbackModalRef,
  {
    fallbackWidth: 490,
    matchViewportWidth: false,
    verticalAnchor: 'center',
    maxHeightRatio: 0.86,
    watchSources: () => applyFeedback.value.lines?.length || 0,
  }
);

const ruleModal = ref({
  open: false,
  mode: 'rule',
  cardTarget: '',
  rule: null,
  defaultTarget: null,
  outboundMeta: null,
  cardTitle: '',
  inboundTag: '',
  cardGate: null,
});

const editorTreeActive = computed(() => {
  const key = ruleModal.value.cardTarget;
  if (key === 'remaining') return usesRemainingTree.value;
  return profiles.value.devices.some((card) => card.id === key && card.enabled && card.mode === 7);
});

const activeMainDisplay = computed(() => {
  if (mainTarget.value?.kind === 'group' && mainTarget.value.group_id) {
    const grp = (nodeGroups.value || []).find((g) => g.id === mainTarget.value.group_id);
    return {
      isVirtual: true,
      isEmpty: false,
      label: grp?.name || mainTarget.value.label_snapshot || mainTarget.value.group_id,
    };
  }
  if (displayCurrentNode.value?.name) {
    return { isVirtual: false, isEmpty: false, label: displayCurrentNode.value.name };
  }
  return { isVirtual: false, isEmpty: true, label: '主节点待选' };
});

const activeHighlight = computed(() => traceHighlight.value || locateHighlight.value);

const remainingDirect = computed(() => resolveDefaultKernelMode(profiles.value, mainMode.value) === 0);
const usesRemainingTree = computed(() => isShuntMode.value && !remainingDirect.value);
const remainingCard = computed(() => ({
  ...profiles.value.remaining_xray,
  id: isShuntMode.value ? 'remaining_xray' : 'default_kernel',
  enabled: true,
  name: profiles.value.devices.length ? '剩余主机' : '全部主机',
  mode: resolveDefaultKernelMode(profiles.value, mainMode.value),
  gate: profiles.value.default_gate,
}));

const firstOpenId = computed(() => {
  if (!profiles.value.devices.length) return remainingCard.value.id;
  if (usesXray.value) {
    return profiles.value.devices.find((c) => c.enabled && c.mode === 7)?.id ||
      profiles.value.devices.find((c) => c.enabled)?.id ||
      remainingCard.value.id;
  }
  return profiles.value.devices.find((c) => c.enabled)?.id || remainingCard.value.id;
});
function pickInitialOpenCard() {
  const saved = readStoredOpenCard();
  if (saved) {
    if (saved === remainingCard.value.id || profiles.value.devices.some((c) => c.id === saved)) {
      return saved;
    }
  }
  return firstOpenId.value;
}
function setExpandedCard(id, persist = true) {
  expandedCardId.value = id || '';
  if (persist && id) writeStoredOpenCard(id);
}
function toggleExpandCard(id) {
  if (expandedCardId.value === id) {
    expandedCardId.value = '';
  } else {
    setExpandedCard(id, true);
  }
}
const displayedCards = computed(() => {
  const rows = profiles.value.devices.map((card, index) => ({ card, index, key: card.id, pinned: false }));
  rows.push({ card: remainingCard.value, index: profiles.value.devices.length, key: 'remaining', pinned: true });
  return rows;
});

let locateTimer = 0;

function performUndo() {
  store.performUndo(getXrayContainer);
}

let detachStore = null;
onMounted(async () => {
  detachStore = store.attach(locateTarget);
  await detachStore.ready;
  if (loadState.value === 'ok' && !expandedCardId.value) {
    setExpandedCard(pickInitialOpenCard(), false);
  }
});

watch(loadState, (val) => {
  if (val === 'ok' && !expandedCardId.value) {
    setExpandedCard(pickInitialOpenCard(), false);
  }
});

onBeforeUnmount(() => {
  if (detachStore) detachStore();
  if (locateTimer) clearTimeout(locateTimer);
});

// ==================== Locate & Expand Helper ====================
async function locateTarget({ cardId, ruleId = '', silent = false }) {
  if (!cardId) return;
  let targetCardId = String(cardId);
  if (targetCardId === 'remaining' || targetCardId === '__remaining__' ||
      targetCardId === 'remaining_xray' || targetCardId === 'default_kernel') {
    targetCardId = remainingCard.value.id;
  }
  if (targetCardId !== remainingCard.value.id &&
      !profiles.value.devices.some(c => c.id === targetCardId)) {
    if (!silent) showBanner('warn', '该设备仅存在于运行版，当前草稿中无法定位。');
    return;
  }
  await nextTick();
  setExpandedCard(targetCardId, true);
  locateHighlight.value = { cardId: targetCardId, ruleId };
  if (locateTimer) clearTimeout(locateTimer);
  locateTimer = setTimeout(() => {
    locateHighlight.value = null;
  }, 5500);
  await nextTick();
  const cardEl = document.getElementById(`fss-card-${targetCardId}`);
  if (!cardEl) return;
  let focusEl = null;
  if (ruleId) {
    const escaped = typeof CSS !== 'undefined' && typeof CSS.escape === 'function'
      ? CSS.escape(ruleId)
      : String(ruleId).replace(/["\\]/g, '\\$&');
    focusEl = cardEl.querySelector(`[data-rule-id="${escaped}"]`);
  }
  const scrollEl = focusEl || cardEl;
  if (scrollEl && typeof scrollEl.scrollIntoView === 'function') {
    scrollEl.scrollIntoView({ behavior: 'smooth', block: scrollEl.offsetHeight > window.innerHeight * .8 ? 'start' : 'center' });
  }
}

watch(showTracer, (on) => {
  if (on) loadLanDevices();
  if (on && !tailscalePeersLoaded.value) loadTailscalePeers();
});

// Each policy card owns one position, one gate, 0..N device members and one rule set.
async function openAddDevice() {
  if (!catalogReady.value) await ensureCatalogReady();
  deviceModal.value = { open: true, mode: 'create', copy: false, card: null };
  loadLanDevices();
  loadTailscalePeers();
}
async function openEditDevice(card) {
  if (!catalogReady.value) await ensureCatalogReady();
  deviceModal.value = { open: true, mode: 'edit', copy: false, card };
  loadLanDevices();
  loadTailscalePeers();
}
async function openManageMembers(card) {
  if (!catalogReady.value) await ensureCatalogReady();
  deviceModal.value = { open: true, mode: 'members', copy: false, card };
  loadLanDevices();
  loadTailscalePeers();
}
async function openExportTemplate(card) {
  if (!catalogReady.value) await ensureCatalogReady();
  templateModal.value = { open: true, mode: 'export', card };
}
async function openImportTemplate() {
  if (!catalogReady.value) await ensureCatalogReady();
  templateModal.value = { open: true, mode: 'import', card: null };
  loadLanDevices();
  loadTailscalePeers();
}
function handleImportCard(card) {
  profiles.value.devices.push(card);
  templateModal.value.open = false;
  markDirty();
  showBanner('success', `已导入策略【${cardDisplayName(card)}】`);
  if (typeof document !== 'undefined') locateTarget({ cardId: card.id });
}
function saveDevice(card) {
  const list = profiles.value.devices;
  const idx = list.findIndex(c => c.id === card.id);
  if (idx >= 0) list.splice(idx, 1, card);
  else list.push(card);
  deviceModal.value.open = false;
  markDirty();
  if (idx < 0 && typeof document !== 'undefined') locateTarget({ cardId: card.id });
}
function deleteDevice(id) {
  const list = profiles.value.devices;
  const index = list.findIndex(c => c.id === id);
  if (index < 0) return;
  const target = list[index];
  pushUndo(`策略【${cardDisplayName(target)}】`, 'devices', target, index);
  list.splice(index, 1);
  if (expandedCardId.value === id) setExpandedCard(firstOpenId.value, true);
  markDirty();
}
function duplicateDevice(card) {
  deviceModal.value = { open: true, mode: 'create', copy: true, card: cloneDevice(card) };
  loadLanDevices();
  loadTailscalePeers();
}
function toggleDevice(id) {
  const card = profiles.value.devices.find(c => c.id === id);
  if (!card) return;
  card.enabled = !card.enabled;
  markDirty();
}
function moveDevice({ from, to }) {
  const list = profiles.value.devices;
  if (from < 0 || from >= list.length || to < 0 || to >= list.length || from === to) return;
  list.splice(to, 0, list.splice(from, 1)[0]);
  markDirty();
}
function updateDeviceMode(id, mode) {
  if (id === 'remaining') return updateDefaultKernel({ mode });
  const card = profiles.value.devices.find(c => c.id === id);
  if (!card || mode === card.mode) return;
  // Never replace the card or reconstruct its Xray fields when switching modes.
  card.mode = mode;
  markDirty();
}
function pauseConflictCard({ id }) {
  const card = profiles.value.devices.find(c => c.id === id);
  if (!card?.enabled) return;
  toggleDevice(id);
  showBanner('info', `已暂停上方策略【${cardDisplayName(card)}】，请核对新的匹配顺序。`);
}
function updateDefaultKernel(patch) {
  if ('mode' in patch) profiles.value.default_acl_mode = normalizeDefaultAclMode(patch.mode);
  if ('ports' in patch) profiles.value.default_gate.ports = patch.ports;
  if ('custom_ports' in patch) profiles.value.default_gate.custom_ports = patch.custom_ports;
  if ('udp' in patch) profiles.value.default_gate.udp = patch.udp;
  if ('quic_block' in patch) profiles.value.default_gate.quic_block = patch.quic_block;
  markDirty();
}

function getXrayContainer(cardKey) {
  if (cardKey === 'remaining') {
    return {
      rules: profiles.value.remaining_xray.rules,
      setDefault: (t) => { profiles.value.remaining_xray.default_target = t; },
      setOrder: (o) => { profiles.value.remaining_xray.outbound_order = o; },
      getOrder: () => profiles.value.remaining_xray.outbound_order || [],
      setGate: (g) => { profiles.value.default_gate = g; },
      getGate: () => profiles.value.default_gate,
      setGlobalAck: (v) => setGlobalAck(profiles.value.remaining_xray, profiles.value.default_gate, v),
      defaultTarget: profiles.value.remaining_xray.default_target,
      title: remainingCard.value.name,
      inboundTag: 'tproxy-in',
      isRemaining: true,
    };
  }
  const c = profiles.value.devices.find((x) => x.id === cardKey);
  if (!c) return null;
  return {
    rules: c.rules,
    setDefault: (t) => { c.default_target = t; },
    setOrder: (o) => { c.outbound_order = o; },
    getOrder: () => c.outbound_order || [],
    setGate: (g) => { c.gate = g; },
    getGate: () => c.gate,
    setGlobalAck: (v) => setGlobalAck(c, c.gate, v),
    defaultTarget: c.default_target,
    title: cardDisplayName(c),
    inboundTag: `in_${c.id}`,
    isRemaining: false,
  };
}

async function openAddRule(cardKey) {
  if (!catalogReady.value) await ensureCatalogReady();
  const box = getXrayContainer(cardKey);
  if (!box) return;
  ruleModal.value = {
    open: true,
    mode: 'rule',
    cardTarget: cardKey,
    rule: null,
    defaultTarget: null,
    outboundMeta: null,
    cardTitle: box.title,
    inboundTag: box.inboundTag,
    cardGate: box.getGate(),
  };
}
async function openEditRule(cardKey, rule) {
  if (!catalogReady.value) await ensureCatalogReady();
  const box = getXrayContainer(cardKey);
  if (!box) return;
  ruleModal.value = {
    open: true,
    mode: 'rule',
    cardTarget: cardKey,
    rule,
    defaultTarget: null,
    outboundMeta: null,
    cardTitle: box.title,
    inboundTag: box.inboundTag,
    cardGate: box.getGate(),
  };
}
async function openEditDefault(cardKey) {
  if (!catalogReady.value) await ensureCatalogReady();
  const box = getXrayContainer(cardKey);
  if (!box) return;
  ruleModal.value = {
    open: true,
    mode: 'default',
    cardTarget: cardKey,
    rule: null,
    defaultTarget: box.defaultTarget,
    outboundMeta: null,
    cardTitle: box.title,
    inboundTag: box.inboundTag,
    cardGate: box.getGate(),
  };
}
async function openReplaceOutbound(cardKey, ob) {
  if (!ob || ob.systemOnly) return;
  if (!catalogReady.value) await ensureCatalogReady();
  const box = getXrayContainer(cardKey);
  if (!box) return;
  const affectedLabels = [];
  for (const r of box.rules) {
    if (resolveOutboundKey(r.target, displayNodes.value, displayCurrentNode.value, nodeGroups.value) === ob.key) {
      const name = r.name || r.preset_id || '未命名规则';
      affectedLabels.push(r.enabled === false ? `${name}（已暂停）` : name);
    }
  }
  const isOnDemand = normalizeIngressMode(box.getGate()?.ingress_mode) === 'on_demand';
  if (!isOnDemand && resolveOutboundKey(box.defaultTarget, displayNodes.value, displayCurrentNode.value, nodeGroups.value) === ob.key) {
    affectedLabels.push('兜底出站（剩余流量）');
  }
  if (!affectedLabels.length) return;
  ruleModal.value = {
    open: true,
    mode: 'outbound',
    cardTarget: cardKey,
    rule: null,
    defaultTarget: ob.target,
    outboundMeta: {
      key: ob.key,
      orderKey: ob.orderKey || '',
      label: ob.label || '未知出站',
      cfgErr: ob.cfgErr || '',
      affectedLabels,
      count: affectedLabels.length,
    },
    cardTitle: box.title,
    inboundTag: box.inboundTag,
    cardGate: box.getGate(),
  };
}
function handleSaveRule(rule) {
  const box = getXrayContainer(ruleModal.value.cardTarget);
  if (!box) return;
  const idx = box.rules.findIndex((r) => r.id === rule.id);
  if (idx >= 0) box.rules.splice(idx, 1, rule);
  else box.rules.push(rule);
  ruleModal.value.open = false;
  markDirty();
}
function handleSaveDefault(target) {
  const box = getXrayContainer(ruleModal.value.cardTarget);
  if (!box) return;
  box.setDefault(target);
  ruleModal.value.open = false;
  markDirty();
}
function handleSaveOutbound({ oldKey, target }) {
  const box = getXrayContainer(ruleModal.value.cardTarget);
  const meta = ruleModal.value.outboundMeta;
  ruleModal.value.open = false;
  if (!box || !oldKey || !target) return;
  const newKey = resolveOutboundKey(target, displayNodes.value, displayCurrentNode.value, nodeGroups.value);
  if (newKey === oldKey) return;
  const cloneTarget = () => JSON.parse(JSON.stringify(target));
  let changed = 0;
  for (const r of box.rules) {
    if (resolveOutboundKey(r.target, displayNodes.value, displayCurrentNode.value, nodeGroups.value) === oldKey) {
      r.target = cloneTarget();
      changed++;
    }
  }
  const isOnDemand = normalizeIngressMode(box.getGate()?.ingress_mode) === 'on_demand';
  if (!isOnDemand && resolveOutboundKey(box.defaultTarget, displayNodes.value, displayCurrentNode.value, nodeGroups.value) === oldKey) {
    box.setDefault(cloneTarget());
    changed++;
  }
  const isValidOrderKey = (k) =>
    typeof k === 'string' && /^(?:main|direct|block|group:[A-Za-z0-9_-]{1,64}|node:[1-9][0-9]*(?:@(?=.*\S).+)?)$/.test(k);
  const curOrder = Array.isArray(box.getOrder()) ? [...box.getOrder()] : [];
  if (curOrder.length) {
    const resolvedForOrder = resolveNodeTarget(target, displayNodes.value, displayCurrentNode.value, [], nodeGroups.value, mainTarget.value);
    const nextOrderKey = target.kind === 'node' && !target.node_id && resolvedForOrder.node?.id
      ? targetToKey({ ...target, node_id: String(resolvedForOrder.node.id) })
      : targetToKey(target);
    const oldOrderKey = meta?.orderKey || oldKey;
    const mapped = [];
    for (const k of curOrder) {
      const rep = (k === oldKey || k === oldOrderKey) ? nextOrderKey : k;
      if (isValidOrderKey(rep) && !mapped.includes(rep)) mapped.push(rep);
    }
    box.setOrder(mapped);
  }
  if (changed > 0) {
    const resolved = resolveNodeTarget(target, displayNodes.value, displayCurrentNode.value, [], nodeGroups.value, mainTarget.value);
    const newLabel = resolved.kind === 'main'
      ? `主节点（${resolved.label}）`
      : (resolved.label || '新出站');
    markDirty();
    showBanner('info', `已将【${box.title}】内 ${changed} 处「${meta?.label || '原出站'}」统一更换为「${newLabel}」`);
  }
}
function handleDeleteRule(cardKey, ruleId) {
  const box = getXrayContainer(cardKey);
  if (!box) return;
  const idx = box.rules.findIndex((r) => r.id === ruleId);
  if (idx >= 0) {
    const r = box.rules[idx];
    pushUndo(`规则「${r.name || '未命名'}」`, 'rules', r, idx, cardKey);
    box.rules.splice(idx, 1);
    markDirty();
  }
}
function handleDuplicateRule(cardKey, rule) {
  const box = getXrayContainer(cardKey);
  if (!box) return;
  const copy = cloneRule(rule);
  const idx = box.rules.findIndex((r) => r.id === rule.id);
  box.rules.splice(idx >= 0 ? idx + 1 : box.rules.length, 0, copy);
  markDirty();
  showBanner('info', `已复制规则「${rule.name}」`);
}
function handleToggleRule(cardKey, ruleId) {
  const box = getXrayContainer(cardKey);
  if (!box) return;
  const r = box.rules.find((x) => x.id === ruleId);
  if (r) {
    r.enabled = r.enabled === false;
    markDirty();
  }
}
function handleMoveRule(cardKey, { from, to }) {
  const box = getXrayContainer(cardKey);
  if (!box) return;
  if (to < 0 || to >= box.rules.length) return;
  const [item] = box.rules.splice(from, 1);
  box.rules.splice(to, 0, item);
  markDirty();
}
function handleMoveOutbound(cardKey, nextOrder) {
  const box = getXrayContainer(cardKey);
  if (!box) return;
  const validKey = (k) =>
    typeof k === 'string' && /^(?:main|direct|block|group:[A-Za-z0-9_-]{1,64}|node:[1-9][0-9]*(?:@(?=.*\S).+)?)$/.test(k);
  const cleaned = [];
  for (const k of Array.isArray(nextOrder) ? nextOrder : []) {
    if (validKey(k) && !cleaned.includes(k)) cleaned.push(k);
  }
  box.setOrder(cleaned);
  markDirty();
}
function handleUpdateGate(cardKey, gate) {
  const box = getXrayContainer(cardKey);
  if (!box) return;
  box.setGate(gate);
  if (normalizeIngressMode(gate?.ingress_mode) !== 'all') {
    box.setGlobalAck(false);
  }
  markDirty();
}

function openIngressGuide(tab = 'overview') {
  guideModal.value = { open: true, tab: tab || 'overview' };
}
async function toggleTracer() {
  if (!showTracer.value && !catalogReady.value) await ensureCatalogReady();
  showTracer.value = !showTracer.value;
}

function requestSwitchGlobal(cardKey) {
  const box = getXrayContainer(cardKey);
  if (!box) return;
  globalConfirmModal.value = {
    open: true,
    cardKey,
    cardTitle: box.title,
    isRemaining: box.isRemaining,
    editGen: editGen.value, contextKey: planContextKey(context.value),
    hasCnDirect: hasCnDirectProtection(box.rules, presets.value),
  };
}

function insertCnDirectRule(cardKey, silent = false, switchToGlobal = false) {
  const box = getXrayContainer(cardKey);
  if (!box) return false;
  const cnRule = createCnDirectRule(presets.value);
  if (!cnRule) {
    showBanner('error', '当前规则库没有有效的「国内常见 (chnlist)」预设，未修改引流模式或规则。');
    return false;
  }
  const rules = [...box.rules];
  // Preserve limited rules and the existing full rule's stable ID.
  const index = rules.findIndex(r => r.match_type === 'preset' && r.preset_id === 'chnlist' &&
    normalizeTarget(r.target).kind === 'direct' && r.port === '' && r.network === 'tcp,udp');
  const full = index >= 0 ? rules.splice(index, 1)[0] : cnRule;
  rules.unshift({ ...full, enabled: true });
  if (!hasCnDirectProtection(rules, presets.value)) {
    showBanner('error', '未能确认国内直连保护，原配置已保留。');
    return false;
  }
  box.rules.splice(0, box.rules.length, ...rules);
  if (switchToGlobal) box.setGate({ ...box.getGate(), ingress_mode: 'all' });
  box.setGlobalAck(false);
  markDirty();
  if (!silent) showBanner('success', `已为【${box.title}】添加「国内常见 (chnlist) → Xray直连」规则`);
  return true;
}

function confirmSwitchGlobal(withCnDirect) {
  const { cardKey, editGen: openedAt, contextKey } = globalConfirmModal.value;
  globalConfirmModal.value.open = false;
  if (openedAt !== editGen.value || contextKey !== planContextKey(context.value)) {
    showBanner('warn', '配置或节点目录已变化，请重新确认全局引流。');
    return;
  }
  const box = getXrayContainer(cardKey);
  if (!box) return;
  if (withCnDirect) {
    const ok = insertCnDirectRule(cardKey, true, true);
    if (ok) showBanner('success', `【${box.title}】已切为全局引流，并自动添加「国内常见 (chnlist) → 直连」规则`);
  } else {
    box.setGate({ ...box.getGate(), ingress_mode: 'all' });
    box.setGlobalAck(true);
    markDirty();
    showBanner('warn', `【${box.title}】已切为全局引流（纯全局模式）`);
  }
}

function handleAckGlobal(cardKey) {
  const box = getXrayContainer(cardKey);
  if (!box) return;
  box.setGlobalAck(true);
  markDirty();
  showBanner('info', `已确认【${box.title}】采用纯全局代理`);
}
</script>

<template>
  <div class="fss-adv-shunt" :data-fss-skin="skin">
    <!-- Minimal, High-Signal Topbar -->
    <header class="fss-topbar">
      <div class="fss-topbar-left">
        <div class="fss-topbar-meta">
          <span v-if="showActionableStatusChip" class="fss-status-pill" :class="`is-${headerStatusChip.tone}`">
            <span class="fss-status-dot" />
            <span>{{ headerStatusChip.text }}</span>
          </span>
          <template v-if="usesXray && !isReadOnlyBlocked">
            <span v-if="statsNorm.ready && Number.isFinite(statsNorm.summary.total_traffic)" class="fss-meta-stat fss-mono" title="按实际代理出站归总，共享节点只计一次，不含直连、拒绝和管理流量">
              流量总计 {{ formatBytes(statsNorm.summary.total_traffic) }}
            </span>
            <span v-else class="fss-meta-stat">{{ ({paused:'统计已暂停',stale:'统计已过期',disabled:'服务已停用',error:'统计读取失败'})[statsNorm.status] || '等待流量数据' }}</span>
            <span v-if="statsNorm.summary.memory_text" class="fss-meta-stat fss-mono">
              Xray 内存 {{ statsNorm.summary.memory_text }}
            </span>
            <span v-if="ipv6Requested" class="fss-meta-stat">{{ ipv6Label }}</span>
          </template>
          <span v-else-if="!usesXray && !isReadOnlyBlocked" class="fss-nonshunt-tip">
            当前为主模式纯内核直控，可为任意设备单独切换为「Xray 分流」启用精细规则
          </span>
        </div>
      </div>

      <div v-if="!isReadOnlyBlocked" class="fss-topbar-actions">
        <button v-if="bridge?.savePreset" type="button" class="fss-btn fss-btn--sm" @click="openLibrary">定制规则</button>
        <button type="button" class="fss-btn fss-btn--sm" @click="openIngressGuide('overview')">
          引流说明
        </button>
        <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="openAddDevice()">
          + 新建设备分流
        </button>
      </div>
    </header>

    <!-- Read-Only Recovery Screen (Load Failure / Corrupted JSON / Future Schema / Missing Production Bridge) -->
    <section v-if="isReadOnlyBlocked" class="fss-recovery-panel" role="alert">
      <div class="fss-recovery-head">
        <span>🛡️</span>
        <strong>
          {{
            loadState === 'loading'
              ? '正在读取高级分流配置...'
              : loadState === 'future_schema'
                ? '检测到较新版本配置 · 只读保护已激活'
                : loadState === 'no_bridge'
                  ? '宿主通信桥接未就绪 · 已拒绝回退模拟'
                  : '配置加载异常 · 已阻止空白模板覆盖'
          }}
        </strong>
      </div>
      <p v-if="loadErrorMsg" class="fss-recovery-msg">{{ loadErrorMsg }}</p>
      <div v-if="loadState !== 'loading'" class="fss-recovery-actions">
        <button v-if="bridge" type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="reloadFromBridge">
          重试加载
        </button>
        <button
          v-if="diagnosticRaw"
          type="button"
          class="fss-btn fss-btn--sm"
          @click="downloadDiagnosticJson"
        >
          下载原始 JSON
        </button>
      </div>
    </section>

    <template v-else>
      <!-- Optional Upgraded Traffic Tracer -->
      <TrafficTracer
        v-if="showTracer"
        :profiles="profiles"
        :running-profiles="runningProfiles"
        :running-context="runningContext"
        :ruleset-rev="rulesetRev"
        :catalog-rev="catalogRev"
        :capabilities="capabilities"
        :dirty="dirty"
        :main-mode="mainMode"
        :proxy-ipv6="proxyIpv6"
        :lan-devices="lanDevices"
        :tailscale-peers="tailscalePeers"
        :presets="presets"
        :nodes="displayNodes"
        :current-node="displayCurrentNode"
        @trace-result="traceHighlight = $event"
        @clear="traceHighlight = null"
        @locate="locateTarget"
      />

      <section class="fss-section">
        <div class="fss-section-head">
          <div class="fss-section-title">
            <span class="fss-sec-dot" />
            <span>设备分流</span>
            <span class="fss-badge fss-badge--muted">{{ profiles.devices.length }} 组</span>
          </div>
        </div>
        <div class="fss-card-stack">
          <DeviceCard
            v-for="item in displayedCards"
            :key="item.key"
            :card="item.card"
            :index="item.index"
            :total="profiles.devices.length"
            :is-remaining="item.pinned"
            :default-mode="profiles.default_acl_mode"
            :main-mode="mainMode"
            :nodes="displayNodes"
            :node-groups="nodeGroups"
            :main-target="mainTarget"
            :observatory="observatory"
            :probing="probing"
            :current-node="displayCurrentNode"
            :presets="presets"
            :traffic-stats="rawTrafficStats"
            :proxy-ipv6="item.pinned ? proxyIpv6 : deviceIpv6"
            :global-confirmed="globalAcknowledged(profiles, item.card, item.card.gate, context)"
            :conflict="conflictMap.get(item.card.id) || null"
            :is-modified="modifiedCardIds.has(item.card.id)"
            :expanded="expandedCardId === item.card.id"
            :highlighted-card="activeHighlight?.cardId === item.card.id"
            :highlighted-rule-id="activeHighlight?.cardId === item.card.id ? (activeHighlight?.ruleId || '') : ''"
            :wblist-counts="wblistCounts"
            @toggle-expand="toggleExpandCard"
            @add-rule="openAddRule(item.key)"
            @edit-rule="openEditRule(item.key, $event)"
            @duplicate-rule="handleDuplicateRule(item.key, $event)"
            @delete-rule="handleDeleteRule(item.key, $event)"
            @toggle-rule="handleToggleRule(item.key, $event)"
            @move-rule="handleMoveRule(item.key, $event)"
            @edit-default="openEditDefault(item.key)"
            @move-outbound="handleMoveOutbound(item.key, $event)"
            @replace-outbound="openReplaceOutbound(item.key, $event)"
            @update-gate="handleUpdateGate(item.key, $event)"
            @update-mode="updateDeviceMode(item.key, $event)"
            @request-switch-global="requestSwitchGlobal(item.key)"
            @insert-cn-direct="insertCnDirectRule(item.key)"
            @ack-global="handleAckGlobal(item.key)"
            @open-guide="openIngressGuide($event)"
            @edit-device="openEditDevice"
            @manage-members="openManageMembers"
            @inspect-scope="openScopeModal"
            @export-template="openExportTemplate"
            @duplicate-device="duplicateDevice"
            @delete-device="deleteDevice"
            @toggle-device="toggleDevice"
            @move-device="moveDevice"
            @pause-conflict-card="pauseConflictCard"
            @open-node-editor="bridge?.openNodeEditor?.($event)"
            @inspect-wblist="openWblistInspect"
          />
        </div>
      </section>

      <!-- Typed Sticky Status / Undo / Apply Bar -->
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
              <template v-if="runtimeState === 'disabled'">
                有 <strong>{{ livePlan.affectedDevices.length || 1 }}</strong> 项未保存更改 · 插件当前未启用，保存后开启插件生效
              </template>
              <template v-else>
                有 <strong>{{ livePlan.affectedDevices.length || 1 }}</strong> 项未应用更改 · 预计执行：{{ livePlan.tierLabel }}
              </template>
            </div>
          </template>
        </div>

        <div class="fss-savebar-actions">
          <button v-if="undoState" type="button" class="fss-btn fss-btn--sm" @click="performUndo">撤销删除</button>
          <button
            v-if="statusBanner && !dirty"
            type="button"
            class="fss-icon-btn"
            aria-label="关闭提示"
            @click="statusBanner = null"
          >×</button>
          <button
            v-if="statusBanner?.locate?.cardId"
            type="button"
            class="fss-btn fss-btn--sm"
            @click="locateTarget({ ...statusBanner.locate, silent: true })"
          >定位问题</button>
          <button
            v-if="draftPending && !unresolved && bridge?.discardDraft"
            type="button" class="fss-btn fss-btn--sm" :disabled="saving || planning"
            @click="discardDraft"
          >放弃草稿</button>
          <template v-if="unresolved">
            <button type="button" class="fss-btn fss-btn--sm" :disabled="saving" @click="checkApplyStatus">
              {{ checkingStatus ? '查询中...' : '查询结果' }}
            </button>
            <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" :disabled="saving" @click="syncAfterUnresolved">
              {{ syncingStatus ? '刷新中...' : '刷新状态' }}
            </button>
          </template>
          <button
            v-else-if="dirty && runtimeState === 'disabled'"
            type="button"
            class="fss-btn fss-btn--primary fss-btn--sm"
            :disabled="saving || planning"
            title="插件当前未启用，保存配置档案后开启插件开关即可生效"
            @click="handleSaveDraft()"
          >
            {{ planning ? '正在校验...' : saving ? '正在保存...' : '保存配置' }}
          </button>
          <button
            v-else-if="dirty"
            type="button"
            class="fss-btn fss-btn--primary fss-btn--sm"
            :disabled="saving || planning"
            @click="handleDirectApply()"
          >
            {{ planning ? '正在校验...' : saving ? '正在应用...' : (statusBanner?.retryable ? '重试应用' : '应用') }}
          </button>
        </div>
      </div>
    </template>

    <!-- Modals (teleported to body so container-type: inline-size never traps position: fixed) -->
    <Teleport to="body">
      <div class="fss-modal-portal" :data-fss-skin="skin">
        <PresetManager
          v-if="libraryOpen"
          :presets="presets"
          :bridge="bridge"
          :rev="savedRev"
          :saved="savedProfiles"
          :running="runningProfiles"
          @close="libraryOpen = false"
          @updated="libraryUpdated"
        />

        <DeviceEditorModal
          :open="deviceModal.open"
          :mode="deviceModal.mode"
          :copy="deviceModal.copy"
          :edit-card="deviceModal.card"
          :main-mode="mainMode"
          :proxy-ipv6="proxyIpv6"
          :lan-devices="lanDevices"
          :lan-devices-loading="lanDevicesLoading"
          :tailscale-peers="tailscalePeers"
          :tailscale-peers-loaded="tailscalePeersLoaded"
          :tailscale-peers-loading="tailscalePeersLoading"
          :devices="profiles.devices"
          :nodes="displayNodes"
          :node-sections="nodeSections"
          :node-groups="nodeGroups"
          :main-target="mainTarget"
          :current-node="displayCurrentNode"
          :presets="presets"
          :preset-meta="presetMeta"
          @close="deviceModal.open = false"
          @save="saveDevice"
          @open-guide="openIngressGuide($event)"
          @open-import="openImportTemplate()"
          @refresh-lan="loadLanDevices({ force: true })"
          @refresh-tailscale="loadTailscalePeers({ force: true })"
        />

        <TemplateModal
          :open="templateModal.open"
          :mode="templateModal.mode"
          :card="templateModal.card"
          :nodes="displayNodes"
          :node-sections="nodeSections"
          :node-groups="nodeGroups"
          :main-target="mainTarget"
          :current-node="displayCurrentNode"
          :presets="presets"
          :lan-devices="lanDevices"
          :lan-devices-loading="lanDevicesLoading"
          :tailscale-peers="tailscalePeers"
          :tailscale-peers-loaded="tailscalePeersLoaded"
          :tailscale-peers-loading="tailscalePeersLoading"
          :other-devices="profiles.devices"
          :proxy-ipv6="proxyIpv6"
          @close="templateModal.open = false"
          @import-card="handleImportCard"
          @refresh-lan="loadLanDevices({ force: true })"
          @refresh-tailscale="loadTailscalePeers({ force: true })"
        />

        <RuleEditorModal
          :open="ruleModal.open"
          :mode="ruleModal.mode"
          :tree-active="editorTreeActive"
          :rule="ruleModal.rule"
          :default-target="ruleModal.defaultTarget"
          :outbound-meta="ruleModal.outboundMeta"
          :card-title="ruleModal.cardTitle"
          :inbound-tag="ruleModal.inboundTag"
          :card-gate="ruleModal.cardGate"
          :nodes="displayNodes"
          :node-sections="nodeSections"
          :node-groups="nodeGroups"
          :main-target="mainTarget"
          :current-node="displayCurrentNode"
          :presets="presets"
          :preset-meta="presetMeta"
          @close="ruleModal.open = false"
          @save-rule="handleSaveRule"
          @save-default="handleSaveDefault"
          @save-outbound="handleSaveOutbound"
        />

        <IngressGuideModal
          :open="guideModal.open"
          :initial-tab="guideModal.tab"
          @close="guideModal.open = false"
        />

        <WblistInspectModal
          :open="wblistModal.open"
          :kind="wblistModal.kind"
          :snapshot="wblistModal.snapshot"
          :can-jump="Boolean(bridge?.pagesHost?.openWblistTab)"
          @close="wblistModal.open = false"
          @jump-edit="jumpToWblistTab"
        />

        <!-- Standalone Apply Feedback Overlay (used only when host bridge.ui is absent) -->
        <div v-if="applyFeedback.open && !bridge?.ui" class="fss-confirm-mask" @click.self="!applyFeedback.running && (applyFeedback.open = false)">
          <div ref="feedbackModalRef" class="fss-confirm-modal fss-feedback-modal" :style="feedbackModalStyle" role="status" aria-live="polite">
            <div class="fss-confirm-head">
              <span>{{ applyFeedback.running ? '⏳' : '✅' }} {{ applyFeedback.title }}</span>
              <button v-if="!applyFeedback.running" type="button" class="fss-icon-btn" aria-label="关闭" @click="applyFeedback.open = false">×</button>
            </div>
            <div class="fss-confirm-body">
              <p v-if="applyFeedback.detail">{{ applyFeedback.detail }}</p>
              <pre v-if="applyFeedback.kind === 'log' && applyFeedback.lines.length" class="fss-feedback-log">{{ applyFeedback.lines.join('\n') }}</pre>
            </div>
            <div v-if="!applyFeedback.running && applyFeedback.kind === 'log'" class="fss-confirm-foot">
              <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="applyFeedback.open = false">关闭</button>
            </div>
          </div>
        </div>

        <!-- Request Scope Explanation Modal (全部请求 / 剩余请求) -->
        <div v-if="scopeModal.open" class="fss-confirm-mask" @click.self="scopeModal.open = false">
          <div
            ref="scopeModalRef"
            class="fss-confirm-modal"
            :style="scopeModalStyle"
            role="dialog"
            aria-modal="true"
            :aria-label="scopeModal.allHosts ? '全部请求范围说明' : '剩余请求范围说明'"
            tabindex="-1"
          >
            <div class="fss-confirm-head">
              <span>{{ scopeModal.allHosts ? '全部请求 · 生效设备说明' : '剩余请求 · 生效设备说明' }}</span>
              <button type="button" class="fss-icon-btn" aria-label="关闭" @click="scopeModal.open = false">×</button>
            </div>
            <div class="fss-confirm-body">
              <template v-if="scopeModal.allHosts">
                <p>当前未配置自定义设备分流，本策略直接覆盖<strong>本路由器局域网下的全部设备</strong>（开启 IPv6 代理时同步覆盖局域网 IPv6 终端）。</p>
                <ul class="fss-confirm-list">
                  <li>不包含 Tailscale 等远程 VPN 终端（<code>100.64.0.0/10</code>）。</li>
                  <li>如需为单台/多台局域网设备或 Tailscale 节点设置独立分流规则，可点击「新建设备分流」单独编排。</li>
                </ul>
              </template>
              <template v-else>
                <p>本策略作为默认兜底规则，覆盖<strong>除上方已启用的设备分流外，本路由器局域网下其余全部设备</strong>。</p>
                <div v-if="profiles.devices.length" class="fss-scope-groups">
                  <div class="fss-scope-groups-lbl">上方已配置的设备分流（优先匹配）：</div>
                  <div class="fss-scope-chips">
                    <span
                      v-for="d in profiles.devices"
                      :key="d.id"
                      class="fss-scope-chip"
                      :class="{ 'is-paused': d.enabled === false }"
                    >
                      <span>{{ cardDisplayName(d) }}</span>
                      <span class="fss-scope-cnt">{{ (d.members || []).filter(m => m.enabled !== false).length }} 台</span>
                      <span v-if="d.enabled === false" class="fss-scope-state">已暂停</span>
                    </span>
                  </div>
                </div>
                <ul class="fss-confirm-list">
                  <li>流量按设备策略顺序「首次命中即停止」；若上方某条设备分流被暂停，其对应局域网设备的流量将自动回落到本「剩余请求」处理。</li>
                  <li>不包含 Tailscale 等远程 VPN 终端（需在自定义设备分流中按需勾选）。</li>
                </ul>
              </template>
            </div>
            <div class="fss-confirm-foot">
              <button v-if="scopeModal.allHosts" type="button" class="fss-btn fss-btn--sm" @click="openAddDeviceFromScope">
                + 新建设备分流
              </button>
              <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="scopeModal.open = false">知道了</button>
            </div>
          </div>
        </div>

        <!-- Global Ingress Switch Confirmation Modal -->
        <div v-if="globalConfirmModal.open" class="fss-confirm-mask" @click.self="globalConfirmModal.open = false">
          <div
            ref="globalConfirmRef"
            class="fss-confirm-modal"
            :style="globalConfirmStyle"
            role="dialog"
            aria-modal="true"
            aria-label="切换为全局引流提醒"
            tabindex="-1"
          >
            <div class="fss-confirm-head">
              <span>⚠️ 切换为「全局引流」提醒</span>
              <button type="button" class="fss-icon-btn" aria-label="关闭" @click="globalConfirmModal.open = false">×</button>
            </div>
            <div class="fss-confirm-body">
              <p>
                您正在将 <strong>【{{ globalConfirmModal.cardTitle }}】</strong>
                <span v-if="globalConfirmModal.isRemaining" class="fss-warn-em">（默认兜底全屋其余设备）</span>
                切换为<strong>全局引流</strong>。
              </p>
              <ul class="fss-confirm-list">
                <li>除局域网私有 IP 与全局白名单外，该设备的<strong>全部国内与海外流量</strong>都将进入 Xray 处理（路由器 CPU 开销明显升高）。</li>
                <li>若未配置生效的「国内常见 (chnlist) → 直连」规则，所有国内网站与大流量也会按兜底走代理节点。</li>
              </ul>
              <button type="button" class="fss-confirm-guide" @click="openIngressGuide('all')">
                📖 查看三种引流模式技术详解 →
              </button>
            </div>
            <div class="fss-confirm-foot">
              <button type="button" class="fss-btn fss-btn--sm" @click="globalConfirmModal.open = false">取消</button>
              <template v-if="!globalConfirmModal.hasCnDirect">
                <button type="button" class="fss-btn fss-btn--sm" @click="confirmSwitchGlobal(false)">
                  确认纯全局
                </button>
                <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="confirmSwitchGlobal(true)">
                  切换并补加「国内直连」
                </button>
              </template>
              <button v-else type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="confirmSwitchGlobal(false)">
                确认切换为全局引流
              </button>
            </div>
          </div>
        </div>
      </div>
    </Teleport>
  </div>
</template>

<style scoped>
.fss-adv-shunt {
  display: flex;
  flex-direction: column;
  gap: 10px;
  padding: 0;
  background: transparent;
  border: none;
}

.fss-topbar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 9px 11px;
  border-radius: var(--fss-radius);
  background: var(--fss-surface);
  border: 1px solid var(--fss-border);
  flex-wrap: wrap;
}
.fss-topbar-left {
  display: flex;
  flex-direction: column;
  gap: 4px;
  flex: 1;
  min-width: 210px;
}
.fss-topbar-title {
  display: flex;
  align-items: center;
  gap: 7px;
  flex-wrap: wrap;
}
.fss-title-text {
  margin: 0;
  font-size: 14.5px;
  font-weight: 700;
  color: var(--fss-text);
}

.fss-status-pill {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 1px 7px;
  border-radius: var(--fss-radius-pill);
  font-size: 10.5px;
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text-2);
}
.fss-status-dot {
  width: 6px;
  height: 6px;
  border-radius: 50%;
  background: currentColor;
}
.fss-status-pill.is-direct {
  border-color: var(--fss-direct-border);
  background: var(--fss-direct-soft);
  color: var(--fss-direct-text);
}
.fss-status-pill.is-warn {
  border-color: var(--fss-warn-border);
  background: var(--fss-warn-soft);
  color: var(--fss-warn-text);
}
.fss-status-pill.is-error {
  border-color: var(--fss-block-border);
  background: var(--fss-block-soft);
  color: var(--fss-block-text);
}
.fss-status-pill.is-proxy {
  border-color: var(--fss-proxy-border);
  background: var(--fss-proxy-soft);
  color: var(--fss-proxy-text);
}

.fss-topbar-meta {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
  font-size: 10.5px;
  color: var(--fss-text-3);
}
.fss-meta-stat {
  white-space: nowrap;
}
.fss-meta-main {
  max-width: 210px;
  overflow: hidden;
  text-overflow: ellipsis;
  color: var(--fss-text-2);
}
.fss-meta-main.is-virtual {
  color: var(--fss-purple-text);
  font-weight: 500;
}
.fss-meta-main.is-empty {
  color: var(--fss-warn-text, #f59e0b);
  font-weight: 500;
}
.fss-nonshunt-tip {
  font-size: 11px;
  color: var(--fss-text-2);
  line-height: 1.45;
}

.fss-topbar-actions {
  display: flex;
  align-items: center;
  gap: 6px;
  flex-wrap: wrap;
}
.is-active-btn {
  border-color: var(--fss-brand);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
}

/* Recovery Panel */
.fss-recovery-panel {
  padding: 16px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-block-border);
  background: var(--fss-block-soft);
  display: flex;
  flex-direction: column;
  gap: 8px;
}
.fss-recovery-head {
  display: flex;
  align-items: center;
  gap: 7px;
  font-size: 13px;
  color: var(--fss-text);
}
.fss-recovery-msg {
  margin: 0;
  font-size: 12px;
  color: var(--fss-text-2);
  line-height: 1.5;
}
.fss-recovery-actions {
  display: flex;
  gap: 8px;
  flex-wrap: wrap;
}

.fss-section {
  display: flex;
  flex-direction: column;
  gap: 7px;
}
.fss-section-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
  padding: 0 2px;
}
.fss-section-title {
  display: flex;
  align-items: center;
  gap: 6px;
  font-size: 12.5px;
  font-weight: 600;
  color: var(--fss-text);
}
.fss-sec-dot {
  width: 7px;
  height: 7px;
  border-radius: 50%;
  background: var(--fss-brand);
}

.fss-card-stack {
  display: flex;
  flex-direction: column;
  gap: 7px;
}
.fss-empty-hint {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  flex-wrap: wrap;
  padding: 10px 12px;
  border-radius: var(--fss-radius-sm);
  border: 1px dashed var(--fss-border);
  background: rgba(0, 0, 0, 0.12);
  color: var(--fss-text-3);
  font-size: 11.5px;
}

/* Sticky Status / Apply Bar */
.fss-savebar {
  position: sticky;
  bottom: 6px;
  z-index: 30;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  flex-wrap: wrap;
  padding: 8px 12px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border-strong);
  background: var(--fss-modal-bg);
  box-shadow: var(--fss-shadow);
}
.fss-savebar.is-success {
  border-color: var(--fss-direct-border);
}
.fss-savebar.is-error {
  border-color: var(--fss-block-border);
  background: var(--fss-modal-bg);
}
.fss-savebar.is-warn,
.fss-savebar.is-dirty {
  border-color: var(--fss-warn-border);
}

.fss-savebar-left {
  display: flex;
  align-items: center;
  gap: 7px;
  min-width: 0;
  flex: 1;
}
.fss-savebar-ico {
  font-size: 13px;
  flex: none;
}
.fss-savebar-txt {
  font-size: 12px;
  color: var(--fss-text);
  line-height: 1.4;
}
.fss-savebar-detail {
  font-size: 10.5px;
  color: var(--fss-text-2);
  white-space: pre-line;
  margin-top: 2px;
  line-height: 1.45;
}
.fss-savebar.is-error .fss-savebar-detail {
  color: var(--fss-block-text);
}
.fss-savebar-actions {
  display: flex;
  align-items: center;
  gap: 6px;
  flex: none;
}

/* Global Confirm Dialog */
.fss-confirm-mask {
  position: fixed;
  inset: 0;
  z-index: 10005;
  background: var(--fss-mask);
  backdrop-filter: blur(4px);
}
.fss-confirm-modal {
  position: fixed;
  width: min(490px, calc(100vw - 24px));
  max-height: 86vh;
  display: flex;
  flex-direction: column;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-modal-border, var(--fss-warn-border));
  background: var(--fss-modal-bg);
  box-shadow: var(--fss-modal-shadow);
  overflow: hidden;
  color: var(--fss-text);
}
.fss-confirm-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 10px 13px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-warn-soft);
  font-size: 12.5px;
  font-weight: 600;
}
.fss-confirm-body {
  padding: 12px 14px;
  font-size: 11.5px;
  color: var(--fss-text-2);
  line-height: 1.55;
  display: flex;
  flex-direction: column;
  gap: 8px;
}
.fss-confirm-body p { margin: 0; }
.fss-confirm-body strong { color: var(--fss-text); }
.fss-warn-em { color: var(--fss-warn-text); font-weight: 600; }
.fss-confirm-list {
  margin: 0;
  padding-left: 16px;
  display: flex;
  flex-direction: column;
  gap: 4px;
}
.fss-confirm-body code {
  padding: 0 4px;
  border-radius: 3px;
  background: var(--fss-surface-2);
  font-family: var(--fss-mono);
  font-size: 11px;
}
.fss-scope-groups {
  display: flex;
  flex-direction: column;
  gap: 5px;
  padding: 7px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}
.fss-scope-groups-lbl {
  font-size: 11px;
  color: var(--fss-text-3);
}
.fss-scope-chips {
  display: flex;
  flex-wrap: wrap;
  gap: 5px;
}
.fss-scope-chip {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 2px 7px;
  border-radius: 4px;
  border: 1px solid var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-size: 11.5px;
}
.fss-scope-chip.is-paused {
  border-color: var(--fss-border);
  background: transparent;
  color: var(--fss-text-3);
  border-style: dashed;
}
.fss-scope-cnt {
  font-size: 10.5px;
  opacity: 0.85;
}
.fss-scope-state {
  font-size: 10px;
  padding: 0 4px;
  border-radius: 3px;
  background: rgba(255, 255, 255, 0.08);
}
.fss-confirm-guide {
  align-self: flex-start;
  padding: 0;
  border: none;
  background: transparent;
  color: var(--fss-brand-text);
  font-family: inherit;
  font-size: 11px;
  cursor: pointer;
  text-decoration: underline;
  text-underline-offset: 2px;
}
.fss-confirm-foot {
  display: flex;
  align-items: center;
  justify-content: flex-end;
  gap: 6px;
  padding: 9px 13px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  flex-wrap: wrap;
}

.fss-feedback-modal {
  border-color: var(--fss-modal-border, var(--fss-border-strong));
}
.fss-feedback-modal .fss-confirm-head {
  background: var(--fss-surface-2);
}
.fss-feedback-log {
  margin: 0;
  padding: 8px 10px;
  border-radius: var(--fss-radius-sm);
  background: rgba(0, 0, 0, 0.35);
  color: var(--fss-text);
  font-family: var(--fss-mono);
  font-size: 11px;
  line-height: 1.5;
  white-space: pre-wrap;
  max-height: 260px;
  overflow: auto;
}

@container fss-root (max-width: 560px) {
  .fss-adv-shunt {
    padding: 0;
    gap: 8px;
  }
}
</style>
