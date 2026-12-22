<script setup>
import { ref, computed, nextTick, onMounted, onBeforeUnmount } from 'vue';
import PresetManager from './PresetManager.vue';
import DeviceCard from './DeviceCard.vue';
import RuleEditorModal from './RuleEditorModal.vue';
import DeviceEditorModal from './DeviceEditorModal.vue';
import TrafficTracer from './TrafficTracer.vue';
import IngressGuideModal from './IngressGuideModal.vue';
import ApplyPreviewModal from './ApplyPreviewModal.vue';
import DiagnosticsModal from './DiagnosticsModal.vue';
import ReferenceModal from './ReferenceModal.vue';
import {
  DEFAULT_LIMITS,
  MODE_LABELS,
  cloneDevice,
  cloneRule,
  computeApplyPlan,
  createCnDirectRule,
  createDefaultProfiles,
  formatBytes,
  hasCnDirectProtection,
  globalRiskKey,
  globalAcknowledged,
  normalizeDefaultAclMode,
  normalizeIngressMode,
  normalizeTarget,
  normalizeTrafficStats,
  queryEntityReferences,
  referenceChoices,
  resolveDefaultKernelMode,
  resolveNodeTarget,
  runRuleDiagnostics,
  validateProfileStructure,
  uid,
} from '../shunt/schema.js';
import {
  bridgeReady, isRevision, planContextKey, planMatches, profileContent, readLoadedProfiles, runningContextReady, snapshot, validReceipt,
} from '../shunt/transaction.js';
import { useModalA11y } from '../shunt/useModalA11y.js';

const props = defineProps({
  bridge: { type: Object, default: null },
  productionGuard: { type: Boolean, default: false },
});

const skin = ref('ASUSWRT');
const mainMode = ref(7);
const ipv6Requested = ref(false);
const currentNode = ref(null);
const nodes = ref([]);
const nodeLatencies = ref({});
const catalogReady = ref(true);
let catalogPromise = null;
const displayNodes = computed(() => {
  const lat = nodeLatencies.value;
  if (!lat || !Object.keys(lat).length) return nodes.value;
  return nodes.value.map(n => {
    const v = lat[String(n.id)];
    return v != null && v !== '' ? { ...n, latency: v } : n;
  });
});
const displayCurrentNode = computed(() => {
  const cur = currentNode.value;
  if (!cur) return null;
  const v = nodeLatencies.value?.[String(cur.id)];
  return v != null && v !== '' ? { ...cur, latency: v } : cur;
});
const presets = ref([]);
const libraryOpen = ref(false);
function openLibrary() {
  if (unsaved.value || saving.value || unresolved.value) {
    showBanner('warn','请先暂存当前页面的修改或核对上次应用结果。');
    return;
  }
  libraryOpen.value = true;
}
async function libraryUpdated(status) {
  libraryOpen.value = false;
  await reloadFromBridge();
  if (!isReadOnlyBlocked.value) showBanner('info', status === 'noop' ? '规则内容没有改变。' : '定制规则已暂存，请预览并应用。');
}
const catalogRev = ref('');
const rulesetRev = ref('');
const lanDevices = ref([]);
const rawTrafficStats = ref({});
const capabilities = ref(null);
const limits = ref({ ...DEFAULT_LIMITS });
const slots = ref();
const occupiedPorts = ref();
const proxyIpv6 = computed(() => ipv6Requested.value && capabilities.value?.ipv6Ready === true &&
  !capabilities.value?.ipv6Deferred && capabilities.value?.ipsetV6 !== false &&
  capabilities.value?.ip6tables !== false && capabilities.value?.redirectV6 !== false && capabilities.value?.tproxyV6 !== false &&
  capabilities.value?.policyRoutingV6 !== false);
const deviceIpv6 = computed(() => proxyIpv6.value && capabilities.value?.xtMacV6 !== false);
const ipv6Label = computed(() => proxyIpv6.value
  ? (capabilities.value?.xtMacV6 === false ? 'IPv6 已启用 · 无 MAC 匹配' : 'IPv6 代理已就绪')
  : capabilities.value?.ipv6Deferred ? 'IPv6 等待线路就绪' : 'IPv6 暂不可用');

const profiles = ref(createDefaultProfiles());
const savedProfiles = ref(null);
const runningProfiles = ref(null);
const runningContext = ref({});
const savedRev = ref(0);
const appliedRev = ref(0);
const runtimeState = ref('loading');
const loadState = ref('loading');
const loadErrorMsg = ref('');
const diagnosticRaw = ref(null);
const editGen = ref(0);
const saving = ref(false);
const planning = ref(false);
const unresolved = ref(null);
let loadSeq = 0;
let previewSeq = 0;
const lastAffectedServices = ref([]);
const context = computed(() => ({
  mainMode: mainMode.value, proxyIpv6: proxyIpv6.value, currentNode: currentNode.value,
  nodes: nodes.value, presets: presets.value, limits: limits.value, capabilities: capabilities.value,
  catalogRev: catalogRev.value, rulesetRev: rulesetRev.value,
  slots: slots.value, occupiedPorts: occupiedPorts.value,
}));

// Typed status banner + Delete Undo toast
const statusBanner = ref(null); // { tone: 'success'|'warn'|'error'|'info', text, detail?, retryable? }
const undoState = ref(null);

// UI utility & filter states
const showTracer = ref(false);
const searchQuery = ref('');
const filterOnlyModified = ref(false);
const filterOnlyIssues = ref(false);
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
const deviceModal = ref({ open: false, copy: false, card: null });
const guideModal = ref({ open: false, tab: 'overview' });
const previewModal = ref({ open: false, plan: null });
const diagModal = ref({ open: false, tab: 'issues' });
const refModal = ref({ open: false, key: '' });
const globalConfirmModal = ref({
  open: false,
  cardKey: '',
  cardTitle: '',
  isRemaining: false,
  hasCnDirect: false,
});
const globalConfirmRef = ref(null);
useModalA11y(() => globalConfirmModal.value.open, globalConfirmRef, () => {
  globalConfirmModal.value.open = false;
});

const ruleModal = ref({
  open: false,
  mode: 'rule',
  cardTarget: '',
  rule: null,
  defaultTarget: null,
  cardTitle: '',
  inboundTag: '',
});

const isShuntMode = computed(() => mainMode.value === 7);
const usesXray = computed(() => isShuntMode.value || profiles.value.devices.some(c => c.enabled && c.mode === 7));
const isReadOnlyBlocked = computed(() => loadState.value !== 'ok' || Boolean(profiles.value?.__futureSchema));

const lastExecution = ref([]);
const statsNorm = computed(() => normalizeTrafficStats(rawTrafficStats.value));

const diagnostics = computed(() => runRuleDiagnostics(profiles.value, context.value));

const conflictMap = computed(() => diagnostics.value.conflicts || new Map());

const livePlan = computed(() => computeApplyPlan(runningProfiles.value || profiles.value, profiles.value, {
  ...context.value, runningMainMode: runningContext.value.mainMode, runningProxyIpv6: runningContext.value.proxyIpv6,
  runningNodes: runningContext.value.nodes, runningCurrentNode: runningContext.value.currentNode,
  runningPresets: runningContext.value.presets, runningCapabilities: runningContext.value.capabilities,
  runningRulesetRev: runningContext.value.rulesetRev,
  runningSlots: runningContext.value.slots, runningOccupiedPorts: runningContext.value.occupiedPorts,
}));

const modifiedCardIds = computed(() => new Set(livePlan.value.affectedDevices.map((d) => d.id)));
const issueCardIds = computed(() => {
  const s = new Set();
  for (const iss of diagnostics.value.issues) {
    if ((iss.severity === 'error' || iss.severity === 'warn') && iss.cardId) s.add(iss.cardId);
  }
  return s;
});

const unsaved = computed(() => !isReadOnlyBlocked.value && profileContent(profiles.value) !== profileContent(savedProfiles.value));
const draftPending = computed(() => !isReadOnlyBlocked.value && savedRev.value !== appliedRev.value);
const dirty = computed(() => unsaved.value || draftPending.value);

const editorTreeActive = computed(() => {
  const key = ruleModal.value.cardTarget;
  if (key === 'remaining') return usesRemainingTree.value;
  return profiles.value.devices.some(card => card.id === key && card.enabled && card.mode === 7);
});

const activeHighlight = computed(() => traceHighlight.value || locateHighlight.value);

const remainingDirect = computed(() => resolveDefaultKernelMode(profiles.value, mainMode.value) === 0);
const sharesRemainingTree = computed(() => isShuntMode.value && profiles.value.devices.some(c =>
  c.enabled && c.mode !== 0 && c.mode !== 7 && c.outbound_policy === 'follow_shunt'
));
const usesRemainingTree = computed(() => isShuntMode.value && (!remainingDirect.value || sharesRemainingTree.value));
const remainingCard = computed(() => ({
  ...profiles.value.remaining_xray,
  id: isShuntMode.value ? 'remaining_xray' : 'default_kernel',
  enabled: true,
  name: profiles.value.devices.length ? '剩余主机' : '全部主机',
  mode: resolveDefaultKernelMode(profiles.value, mainMode.value),
  gate: profiles.value.default_gate,
}));

const hasRemainingGlobalRisk = computed(() => {
  if (!isShuntMode.value || remainingDirect.value) return false;
  const rem = profiles.value.remaining_xray;
  const ingress = normalizeIngressMode(profiles.value.default_gate?.ingress_mode);
  const defKind = normalizeTarget(rem.default_target).kind;
  return ingress === 'all' && defKind !== 'direct' && !hasCnDirectProtection(rem.rules, presets.value) &&
    !globalAcknowledged(profiles.value, rem, profiles.value.default_gate, context.value);
});

// Topbar live status chip
const headerStatusChip = computed(() => {
  if (loadState.value === 'loading') return { tone: 'muted', text: '正在加载...' };
  if (isReadOnlyBlocked.value) return { tone: 'error', text: '只读保护' };
  if (runningContext.value?.awaitingNode) return { tone: 'muted', text: '请先选择主节点' };
  if (saving.value || runtimeState.value === 'applying') return { tone: 'proxy', text: '正在应用...' };
  if (unresolved.value) return { tone: 'warn', text: '应用结果待确认' };
  if (runtimeState.value === 'rollback_failed') return { tone: 'error', text: '回滚异常' };
  if (runtimeState.value === 'failed') return { tone: 'error', text: '应用失败' };
  if (runtimeState.value === 'rolled_back') return { tone: 'error', text: '应用失败·已回滚' };
  if (runtimeState.value === 'conflict') return { tone: 'warn', text: '存在并发冲突' };
  if (runtimeState.value === 'disabled') {
    if (unsaved.value) {
      const cnt = livePlan.value.affectedDevices.length || 1;
      return { tone: 'warn', text: `插件已停用 · ${cnt} 项未暂存` };
    }
    if (draftPending.value) return { tone: 'warn', text: '插件已停用 · 有暂存草稿' };
    return { tone: 'muted', text: '插件已停用' };
  }
  if (draftPending.value && !unsaved.value) return { tone: 'warn', text: '有暂存草稿' };
  if (dirty.value) {
    const cnt = livePlan.value.affectedDevices.length || 1;
    return { tone: 'warn', text: `${cnt} 项待应用` };
  }
  if (runtimeState.value === 'draft_pending') return { tone: 'warn', text: '有暂存草稿' };
  return { tone: 'direct', text: `已应用 #${appliedRev.value}` };
});

// Search / filter matching helpers
function cardMatchesFilter(card) {
  if (filterOnlyModified.value && !modifiedCardIds.value.has(card.id)) return false;
  if (filterOnlyIssues.value && !issueCardIds.value.has(card.id)) return false;
  const q = searchQuery.value.trim().toLowerCase();
  if (!q) return true;
  const hay = [card.name, card.ip, card.mac, card.mac_hint];
  if (card.mode === 7) {
    for (const r of card.rules || []) {
      hay.push(r.name, r.preset_id);
      const tRes = resolveNodeTarget(r.target, nodes.value, currentNode.value);
      hay.push(tRes.label);
    }
    const defRes = resolveNodeTarget(card.default_target, nodes.value, currentNode.value);
    hay.push(defRes.label);
  }
  return hay.some((s) => String(s || '').toLowerCase().includes(q));
}

const firstOpenId = computed(() => {
  if (!profiles.value.devices.length) return remainingCard.value.id;
  if (usesXray.value) {
    return profiles.value.devices.find(c => c.enabled && c.mode === 7)?.id ||
      profiles.value.devices.find(c => c.enabled)?.id ||
      remainingCard.value.id;
  }
  return profiles.value.devices.find(c => c.enabled)?.id || remainingCard.value.id;
});
function pickInitialOpenCard() {
  const saved = readStoredOpenCard();
  if (saved) {
    if (saved === remainingCard.value.id || profiles.value.devices.some(c => c.id === saved)) {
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
  const rows = profiles.value.devices
    .map((card, index) => ({ card, index, key: card.id, pinned: false }))
    .filter(({ card }) => cardMatchesFilter(card));
  if (!hasActiveFilters.value || cardMatchesFilter(remainingCard.value)) {
    rows.push({ card: remainingCard.value, index: profiles.value.devices.length, key: 'remaining', pinned: true });
  }
  return rows;
});

const hasActiveFilters = computed(
  () => Boolean(searchQuery.value.trim()) || filterOnlyModified.value || filterOnlyIssues.value
);

function clearFilters() {
  searchQuery.value = '';
  filterOnlyModified.value = false;
  filterOnlyIssues.value = false;
}

// Timers & banners
let bannerTimer = 0;
let undoTimer = 0;
let locateTimer = 0;

function showBanner(tone, text, opts = {}) {
  statusBanner.value = { tone, text, detail: opts.detail || '', retryable: Boolean(opts.retryable) };
  if (bannerTimer) clearTimeout(bannerTimer);
  if (!opts.sticky && tone !== 'error') {
    bannerTimer = setTimeout(() => {
      statusBanner.value = null;
    }, opts.duration || 3600);
  }
}

function pushUndo(label, kind, item, index, cardKey = '') {
  undoState.value = { label, kind, item: snapshot(item), index, cardKey };
  if (undoTimer) clearTimeout(undoTimer);
  undoTimer = setTimeout(() => { undoState.value = null; }, 6000);
}

function performUndo() {
  if (!undoState.value || isReadOnlyBlocked.value) return;
  const { label, kind, item, index, cardKey } = undoState.value;
  const list = kind === 'rules' ? getXrayContainer(cardKey)?.rules : profiles.value[kind];
  if (!list || list.some(c => c.id === item.id)) {
    showBanner('warn', '原位置已不存在或编号已被使用，无法撤销删除。');
    return;
  }
  list.splice(Math.min(index, list.length), 0, item);
  undoState.value = null;
  clearTimeout(undoTimer);
  markDirty();
  showBanner('info', `已撤销删除：${label}`);
}

function syncFromBridge() {
  const b = props.bridge;
  skin.value = b.getSkin?.() || 'ASUSWRT';
  const rawMode = b.getMainMode?.();
  if (rawMode !== undefined && rawMode !== null && rawMode !== '') {
    const parsedMode = Number(rawMode);
    if (Number.isFinite(parsedMode)) mainMode.value = parsedMode;
  }
  ipv6Requested.value = Boolean(b.getProxyIpv6?.());
  const current = b.getCurrentNode?.();
  nodes.value = b.getNodes();
  currentNode.value = resolveNodeTarget({ kind: 'main' }, nodes.value, current).node || null;
  presets.value = b.getPresets();
  slots.value = b.getSlots?.();
  occupiedPorts.value = b.getOccupiedPorts?.();
  catalogRev.value = b.getCatalogRev?.() ?? catalogRev.value;
  rulesetRev.value = b.getRulesetRev?.() ?? rulesetRev.value;
  lanDevices.value = b.getLanDevices?.() || [];
  if (loadState.value !== 'ok' || !b.bindEditor) rawTrafficStats.value = b.getTrafficStats?.() || {};
  capabilities.value = b.getCapabilities?.() || null;
  limits.value = b.getLimits?.() || { ...DEFAULT_LIMITS };
  if (loadState.value === 'ok') invalidateAcknowledgements();
  if (previewModal.value.open && !saving.value && !previewCurrent()) invalidatePreview();
}

async function hydrateCatalogInBackground(seq, expectedCatalogRev) {
  if (typeof props.bridge?.loadCatalog !== 'function') {
    catalogReady.value = true;
    return;
  }
  try {
    const cat = await props.bridge.loadCatalog();
    if (seq !== loadSeq) return;
    if (expectedCatalogRev && cat.catalogRev && cat.catalogRev !== expectedCatalogRev) {
      catalogReady.value = true;
      await reloadFromBridge();
      return;
    }
    if (Array.isArray(cat.nodes)) nodes.value = cat.nodes;
    if (Array.isArray(cat.lanDevices)) lanDevices.value = cat.lanDevices;
    if (runningContext.value && typeof runningContext.value === 'object') {
      const rNodes = Array.isArray(cat.runningNodes) ? cat.runningNodes : cat.nodes;
      if (Array.isArray(rNodes)) runningContext.value = { ...runningContext.value, nodes: snapshot(rNodes) };
    }
    catalogReady.value = true;
  } catch {
    if (seq === loadSeq) catalogReady.value = true;
  }
}

async function ensureCatalogReady() {
  if (catalogReady.value || !catalogPromise) return;
  try { await catalogPromise; } catch {}
}

async function reloadFromBridge() {
  if (saving.value) return;
  const seq = ++loadSeq;
  previewSeq++;
  previewModal.value.open = false;
  planning.value = false;
  catalogPromise = null;
  catalogReady.value = true;
  loadState.value = 'loading';
  loadErrorMsg.value = '';
  diagnosticRaw.value = null;
  if (!bridgeReady(props.bridge, props.productionGuard)) {
    loadState.value = 'no_bridge';
    loadErrorMsg.value = '当前宿主不支持统一设备配置，请升级插件后刷新页面。';
    return;
  }
  try {
    syncFromBridge();
    if (!unsub && typeof props.bridge.onUpdate === 'function') {
      unsub = props.bridge.onUpdate(syncFromBridge);
    }
    const useFast = typeof props.bridge.loadCatalog === 'function';
    const res = await props.bridge.loadProfiles(useFast ? { stage: 'fast' } : undefined);
    if (seq !== loadSeq) return;
    diagnosticRaw.value = res?.profiles ?? res ?? null;
    const result = readLoadedProfiles(res);
    if (result.error) {
      loadState.value = result.error;
      loadErrorMsg.value = result.message;
      return;
    }
    if (!runningContextReady(res.runningContext)) {
      loadState.value = 'error';
      loadErrorMsg.value = '缺少有效的运行上下文，无法核对变更，请刷新后重试。';
      return;
    }
    diagnosticRaw.value = null;
    profiles.value = snapshot(result.saved);
    catalogRev.value = res.catalogRev ?? catalogRev.value;
    rulesetRev.value = res.rulesetRev ?? rulesetRev.value;
    savedProfiles.value = result.saved;
    runningProfiles.value = result.running;
    runningContext.value = snapshot(res.runningContext);
    savedRev.value = res.savedRev;
    appliedRev.value = res.appliedRev;
    runtimeState.value = res.runtimeState;
    const initLat = props.bridge.getLatencies?.();
    if (initLat && typeof initLat === 'object' && Object.keys(initLat).length) {
      nodeLatencies.value = { ...initLat };
    }
    setExpandedCard(pickInitialOpenCard(), false);
    undoState.value = null;
    statusBanner.value = null;
    unresolved.value = null;
    editGen.value++;
    loadState.value = 'ok';
    props.bridge.onReady?.();
    if (res.partialCatalog && typeof props.bridge.loadCatalog === 'function') {
      catalogReady.value = false;
      catalogPromise = hydrateCatalogInBackground(seq, res.catalogRev);
    }
  } catch (err) {
    if (seq !== loadSeq) return;
    loadState.value = 'error';
    loadErrorMsg.value = `加载配置异常：${err?.message || String(err)}`;
  }
}

let unsub = null;
onMounted(async () => {
  props.bridge?.bindEditor?.({
    locate: locateTarget,
    unsaved: () => unsaved.value,
    pending: () => !!(saving.value || planning.value || unresolved.value),
    stats: data => { rawTrafficStats.value = data; },
    latencies: map => { if (map && typeof map === 'object') nodeLatencies.value = { ...map }; },
    preview() {
      if (unresolved.value) return checkApplyStatus();
      if (isReadOnlyBlocked.value) return;
      if (!dirty.value) return showBanner('info', '未检测到分流更改，已跳过重载。');
      return openApplyPreview();
    },
  });
  return reloadFromBridge();
});

onBeforeUnmount(() => {
  loadSeq++;
  previewSeq++;
  if (unsub) unsub();
  if (bannerTimer) clearTimeout(bannerTimer);
  if (undoTimer) clearTimeout(undoTimer);
  if (locateTimer) clearTimeout(locateTimer);
});

function setGlobalAck(card, gate, enabled) {
  card.global_ack = enabled;
  card.global_ack_digest = enabled ? globalRiskKey(profiles.value, card, gate, context.value) : '';
}

function invalidateAcknowledgements() {
  const check = (card, gate) => {
    if (!card.global_ack) return;
    if (!globalAcknowledged(profiles.value, card, gate, context.value) ||
        hasCnDirectProtection(card.rules, presets.value)) setGlobalAck(card, gate, false);
  };
  for (const card of profiles.value.devices) check(card, card.gate);
  check(profiles.value.remaining_xray, profiles.value.default_gate);
}

function markDirty() {
  invalidateAcknowledgements();
  editGen.value += 1;
  profiles.value.updated_at = Math.floor(Date.now() / 1000);
  if (previewModal.value.open && !saving.value) invalidatePreview();
}

// ==================== Locate & Expand Helper ====================
async function locateTarget({ cardId, ruleId = '' }) {
  if (!cardId) return;
  if (cardId !== 'remaining_xray' && cardId !== 'default_kernel' &&
      !profiles.value.devices.some(c => c.id === cardId)) {
    showBanner('warn', '该设备仅存在于运行版，当前草稿中无法定位。');
    return;
  }
  if (hasActiveFilters.value) clearFilters();
  // Mount newly created or previously filtered rows before signaling expansion.
  await nextTick();
  setExpandedCard(cardId, true);
  locateHighlight.value = { cardId, ruleId };
  if (locateTimer) clearTimeout(locateTimer);
  locateTimer = setTimeout(() => {
    locateHighlight.value = null;
  }, 4500);
  await nextTick();
  const el = document.getElementById(`fss-card-${cardId}`);
  if (el && typeof el.scrollIntoView === 'function') {
    el.scrollIntoView({ behavior: 'smooth', block: el.offsetHeight > window.innerHeight * .8 ? 'start' : 'center' });
  }
}

function collapseCurrentCard() {
  expandedCardId.value = '';
}

// Each identity owns one position, one gate and one rule set, including while dormant.
async function openAddDevice() {
  if (!catalogReady.value && catalogPromise) await ensureCatalogReady();
  deviceModal.value = { open: true, copy: false, card: null };
}
async function openEditDevice(card) {
  if (!catalogReady.value && catalogPromise) await ensureCatalogReady();
  deviceModal.value = { open: true, copy: false, card };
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
  pushUndo(`设备【${target.name || target.ip || target.mac}】`, 'devices', target, index);
  list.splice(index, 1);
  if (expandedCardId.value === id) setExpandedCard(firstOpenId.value, true);
  markDirty();
}
function duplicateDevice(card) {
  deviceModal.value = { open: true, copy: true, card: cloneDevice(card) };
}
function toggleDevice(id) {
  const card = profiles.value.devices.find(c => c.id === id);
  if (!card) return;
  card.enabled = !card.enabled;
  markDirty();
}
function moveDevice({ from, to }) {
  const list = profiles.value.devices;
  if (hasActiveFilters.value || from < 0 || from >= list.length || to < 0 || to >= list.length || from === to) return;
  list.splice(to, 0, list.splice(from, 1)[0]);
  markDirty();
}
function updateDeviceMode(id, mode) {
  if (id === 'remaining') return updateDefaultKernel({ mode });
  const card = profiles.value.devices.find(c => c.id === id);
  if (!card || mode === card.mode) return;
  // Never replace the card or reconstruct its Xray fields when switching modes.
  card.mode = mode;
  card.outbound_policy = 'pin_main';
  markDirty();
}
function useMain(id) {
  const card = profiles.value.devices.find(c => c.id === id);
  if (!card) return;
  card.outbound_policy = 'pin_main';
  markDirty();
}
function pauseConflictCard({ id }) {
  const card = profiles.value.devices.find(c => c.id === id);
  if (!card?.enabled) return;
  toggleDevice(id);
  showBanner('info', `已暂停上方设备【${card.name || card.ip || card.mac}】，请核对新的匹配顺序。`);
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
    setGate: (g) => { c.gate = g; },
    getGate: () => c.gate,
    setGlobalAck: (v) => setGlobalAck(c, c.gate, v),
    defaultTarget: c.default_target,
    title: c.name || c.ip || c.mac || '设备卡片',
    inboundTag: `in_${c.id}`,
    isRemaining: false,
  };
}

async function openAddRule(cardKey) {
  if (!catalogReady.value && catalogPromise) await ensureCatalogReady();
  const box = getXrayContainer(cardKey);
  if (!box) return;
  ruleModal.value = {
    open: true,
    mode: 'rule',
    cardTarget: cardKey,
    rule: null,
    defaultTarget: null,
    cardTitle: box.title,
    inboundTag: box.inboundTag,
  };
}
async function openEditRule(cardKey, rule) {
  if (!catalogReady.value && catalogPromise) await ensureCatalogReady();
  const box = getXrayContainer(cardKey);
  if (!box) return;
  ruleModal.value = {
    open: true,
    mode: 'rule',
    cardTarget: cardKey,
    rule,
    defaultTarget: null,
    cardTitle: box.title,
    inboundTag: box.inboundTag,
  };
}
async function openEditDefault(cardKey) {
  if (!catalogReady.value && catalogPromise) await ensureCatalogReady();
  const box = getXrayContainer(cardKey);
  if (!box) return;
  ruleModal.value = {
    open: true,
    mode: 'default',
    cardTarget: cardKey,
    rule: null,
    defaultTarget: box.defaultTarget,
    cardTitle: box.title,
    inboundTag: box.inboundTag,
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
  box.setOrder(nextOrder);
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
async function openDiagnostics(tab = 'issues') {
  if (!catalogReady.value && catalogPromise) await ensureCatalogReady();
  diagModal.value = { open: true, tab };
}
async function toggleTracer() {
  if (!showTracer.value && !catalogReady.value && catalogPromise) await ensureCatalogReady();
  showTracer.value = !showTracer.value;
}
const refRunning = ref(false);
const refSource = computed(() => refRunning.value ? {
  profiles:runningProfiles.value, ...runningContext.value,
} : {profiles:profiles.value,nodes:nodes.value,currentNode:currentNode.value,presets:presets.value,mainMode:mainMode.value});
const refChoices = computed(() => {
  if (!refModal.value.open) return [];
  // Preserve the selected identity across both snapshots, including a
  // newly introduced or completely removed reference.
  const selected = refSource.value;
  const items = referenceChoices(selected.profiles, selected.nodes, selected.currentNode, selected.presets, selected.mainMode);
  const other = refRunning.value ? {profiles:profiles.value,nodes:nodes.value,currentNode:currentNode.value,presets:presets.value,mainMode:mainMode.value} :
    {profiles:runningProfiles.value,...runningContext.value};
  const choices = new Map(items.map(item => [item.key,item]));
  for (const row of referenceChoices(other.profiles, other.nodes, other.currentNode, other.presets, other.mainMode)) {
    if (!choices.has(row.key)) choices.set(row.key,row);
  }
  return [...choices.values()];
});
const refHits = computed(() => {
  const query = refChoices.value.find(c => c.key === refModal.value.key);
  const c = refSource.value;
  return query ? queryEntityReferences(c.profiles, query, c.nodes, c.currentNode, c.mainMode, c.sourceNodes) : [];
});
async function handleQueryRef(key = '') {
  if (!catalogReady.value && catalogPromise) await ensureCatalogReady();
  if (!refModal.value.open) refRunning.value = false;
  refModal.value = { open: true, key };
  if (!key) refModal.value.key = refChoices.value[0]?.key || '';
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

// ==================== Pre-Apply Preview, Draft Save & Apply ====================
function invalidatePreview() {
  previewModal.value = { open: false, plan: null };
  showBanner('warn', '配置或节点目录已变化，请重新预览。', { sticky: true });
}

function previewCurrent(p = previewModal.value) {
  return p.gen === editGen.value && p.baseRev === savedRev.value && p.appliedRev === appliedRev.value &&
    p.contextKey === planContextKey(context.value) && JSON.stringify(p.profiles) === JSON.stringify(profiles.value);
}

async function openApplyPreview() {
  if (isReadOnlyBlocked.value || unresolved.value || saving.value) return;
  if (!catalogReady.value && catalogPromise) await ensureCatalogReady();
  syncFromBridge();
  const seq = ++previewSeq;
  // An unfinished inline edit can still open the diagnostics, but the
  // invalid candidate must never reach the host or authorize a transaction.
  if (!validateProfileStructure(profiles.value).ok) {
    planning.value = false;
    previewModal.value = { open: true, plan: livePlan.value };
    return;
  }
  planning.value = true;
  const tx = {
    gen: editGen.value, profiles: snapshot(profiles.value), contextKey: planContextKey(context.value),
    baseRev: savedRev.value, appliedRev: appliedRev.value, context: snapshot(context.value),
  };
  try {
    const plan = await props.bridge.planChanges({ baseRev: tx.baseRev, profiles: snapshot(tx.profiles) });
    if (seq !== previewSeq) return;
    if (!previewCurrent(tx)) return invalidatePreview();
    if (plan?.conflict) {
      runtimeState.value = 'conflict';
      showBanner('warn', plan.message || '配置已更新，请重新载入后核对。', { sticky: true });
      return;
    }
    if (!planMatches(plan, tx)) throw new Error('未收到有效的预览计划，请核对宿主版本。');
    previewModal.value = { ...tx, open: true, plan: snapshot(plan) };
  } catch (err) {
    if (seq === previewSeq) showBanner('error', `预览失败，未提交。 ${err.message || err}`);
  } finally {
    if (seq === previewSeq) planning.value = false;
  }
}

async function handleInsertCnInPreview() {
  if (saving.value) return;
  previewModal.value.open = false;
  if (insertCnDirectRule('remaining', true)) await openApplyPreview();
}

function takePreview(draft = false) {
  if (!saving.value) syncFromBridge();
  const p = previewModal.value;
  if (!p.open || saving.value || unresolved.value || isReadOnlyBlocked.value) return null;
  if (!validateProfileStructure(p.profiles).ok || !validateProfileStructure(profiles.value).ok) return null;
  if (!previewCurrent(p)) {
    invalidatePreview();
    return null;
  }
  if (!planMatches(p.plan, p)) return null;
  if ((p.plan.ok !== true || p.plan.errors.length) && !(draft && p.plan.canSaveDraft === true)) return null;
  return {
    requestId: uid('req'), gen: p.gen, context: snapshot(p.context),
    profiles: snapshot(p.profiles), baseRev: p.baseRev, appliedRev: p.appliedRev,
    candidateDigest: p.plan.candidateDigest, planId: p.plan.planId,
  };
}

function toRequest(tx) {
  const { requestId, baseRev, planId, candidateDigest, profiles } = tx;
  return { requestId, baseRev, planId, candidateDigest, profiles: snapshot(profiles) };
}

async function handleSaveDraft() {
  const tx = takePreview(true);
  if (!tx) return;
  saving.value = true;
  try {
    const res = await props.bridge.saveProfiles(toRequest(tx));
    if (res?.conflict) {
      runtimeState.value = 'conflict';
      showBanner('warn', res.message || '检测到并发编辑冲突，您的本地修改已保留。', { sticky: true });
    } else if (res?.ok === true && isRevision(res.savedRev) && res.savedRev > tx.baseRev &&
      (!res.requestId || res.requestId === tx.requestId) &&
      res.baseRev === tx.baseRev && res.candidateDigest === tx.candidateDigest && res.planId === tx.planId) {
      savedRev.value = res.savedRev;
      savedProfiles.value = { ...tx.profiles, rev: res.savedRev };
      profiles.value.rev = res.savedRev;
      if (runtimeState.value !== 'disabled') runtimeState.value = 'draft_pending';
      showBanner('info', editGen.value === tx.gen ? res.message || '草稿已暂存' : '已暂存预览版本，后续编辑尚未保存。');
    } else {
      showBanner('error', res?.ok === false && res.message || '未确认草稿保存结果，请核对配置版本。');
    }
  } catch (err) {
    showBanner('error', `暂存未确认，已保留本地修改。 ${err.message || err}`);
  } finally {
    previewModal.value.open = false;
    saving.value = false;
  }
}

async function discardDraft() {
  if (isReadOnlyBlocked.value || saving.value || unresolved.value || !draftPending.value) return;
  if (!window.confirm('放弃暂存草稿以及尚未保存的本地修改，恢复当前运行版？')) return;
  const gen = editGen.value;
  const baseRev = savedRev.value;
  saving.value = true;
  try {
    const res = await props.bridge.discardDraft({ baseRev });
    if (res?.ok !== true || !isRevision(res.savedRev) || res.savedRev <= baseRev || res.savedRev !== res.appliedRev) {
      throw new Error(res?.message || '未确认放弃草稿，请检查修订号。');
    }
    savedRev.value = appliedRev.value = res.savedRev;
    runningProfiles.value.rev = res.savedRev;
    savedProfiles.value = snapshot(runningProfiles.value);
    if (gen === editGen.value) profiles.value = snapshot(runningProfiles.value);
    profiles.value.rev = res.savedRev;
    undoState.value = null;
    if (runtimeState.value !== 'disabled') runtimeState.value = 'applied';
    showBanner('info', gen === editGen.value ? '已放弃草稿，继续使用当前运行版。' : '已放弃暂存草稿，后续编辑仍保留在本地。');
  } catch (err) {
    showBanner('error', err.message || '放弃草稿失败。');
  } finally {
    saving.value = false;
  }
}

function acceptReceipt(tx, res) {
  if (!validReceipt(res, tx)) return false;
  unresolved.value = null;
  if (res.ok) {
    savedRev.value = res.savedRev;
    appliedRev.value = res.appliedRev;
    savedProfiles.value = { ...snapshot(tx.profiles), rev: res.savedRev };
    runningProfiles.value = snapshot(savedProfiles.value);
    runningContext.value = snapshot(tx.context);
    profiles.value.rev = res.savedRev;
    runtimeState.value = 'applied';
    lastExecution.value = Array.isArray(res.execution) ? res.execution.map(({step, ms}) => ({
      name: ({prepare:'准备候选', cron:'更新定时任务', static:'切换地址集合', firewall:'更新设备入口', dns:'重载 DNS', routing:'载入 Xray 规则', restart:'受控重启 Xray、DNS 和防火墙'})[step],
      ms,
    })).filter(r => r.name && Number.isFinite(r.ms)) : [];
    if (editGen.value === tx.gen) showBanner('success', res.message || '配置已保存并生效',
      { detail: res.tier === 4 ? '已完成受控重启，请在运行日志中核对。' :
        res.tier > 0 ? '已热重载，运行修订 #' + res.appliedRev : '运行修订 #' + res.appliedRev });
    else showBanner('warn', '预览版本已生效，提交期间的编辑仍待应用。', { sticky: true });
  } else if (res.status === 'conflict') {
    runtimeState.value = 'conflict';
    showBanner('warn', res.message || '检测到并发编辑冲突，您的本地草稿已保留。', { sticky: true, retryable: true });
  } else if (res.status === 'failed_rollback_error') {
    runtimeState.value = 'rollback_failed';
    lastAffectedServices.value = res.affectedServices || [];
    showBanner('error', res.message || '回滚异常，请检查路由器日志。', {
      sticky: true, retryable: true,
      detail: lastAffectedServices.value.length ? `受影响服务：${lastAffectedServices.value.join('、')}` : '',
    });
  } else {
    const restored = res.status === 'failed_rolled_back';
    runtimeState.value = restored ? 'rolled_back' : 'failed';
    showBanner('error', res.message || (restored ? '应用失败，已恢复上一版配置。' : '应用失败，已保留本地修改。'), {
      sticky: true, retryable: true,
    });
  }
  return true;
}

async function checkApplyStatus() {
  const tx = unresolved.value;
  if (!tx || saving.value) return;
  saving.value = true;
  try {
    const status = await props.bridge.getApplyStatus?.(tx.requestId);
    if (status?.done === true && acceptReceipt(tx, status.result)) return;
  } catch {
    // A failed status read cannot prove that the router rolled back.
  } finally {
    saving.value = false;
  }
  showBanner('warn', '应用结果仍未确认，请查询原请求状态，暂勿重复提交。', { sticky: true, detail: tx.requestId });
}

async function handleConfirmApply() {
  const tx = takePreview();
  if (!tx) return;
  saving.value = true;
  runtimeState.value = 'applying';
  lastAffectedServices.value = [];
  try {
    const res = await props.bridge.applyChanges(toRequest(tx));
    if (acceptReceipt(tx, res)) return;
  } catch {
    // A request can time out after the backend already committed it.
  } finally {
    previewModal.value.open = false;
    saving.value = false;
  }
  unresolved.value = tx;
  runtimeState.value = 'unknown';
  await checkApplyStatus();
}

function downloadDiagnosticJson() {
  const blob = new Blob([JSON.stringify(diagnosticRaw.value, null, 2)], { type: 'application/json' });
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = `shunt_profiles_diag_${Date.now()}.json`;
  a.click();
  URL.revokeObjectURL(url);
}
</script>

<template>
  <div class="fss-adv-shunt" :data-fss-skin="skin">
    <!-- Clean, High-Signal Desktop & Mobile Topbar -->
    <header class="fss-topbar">
      <div class="fss-topbar-left">
        <div class="fss-topbar-title">
          <h2 class="fss-title-text">高级分流</h2>
          <span v-if="!isReadOnlyBlocked || Number.isFinite(mainMode)" class="fss-badge" :class="isShuntMode ? 'fss-badge--proxy' : 'fss-badge--kernel'">
            {{ MODE_LABELS[mainMode] || (Number.isFinite(mainMode) ? `模式 ${mainMode}` : '未知模式') }}
          </span>
          <span class="fss-status-pill" :class="`is-${headerStatusChip.tone}`">
            <span class="fss-status-dot" />
            <span>{{ headerStatusChip.text }}</span>
          </span>
        </div>

        <div v-if="usesXray && !isReadOnlyBlocked" class="fss-topbar-meta">
          <span v-if="statsNorm.ready && Number.isFinite(statsNorm.summary.total_traffic)" class="fss-meta-stat fss-mono" title="按实际代理出站归总，共享节点只计一次，不含直连、拒绝和管理流量">
            节点总计 {{ formatBytes(statsNorm.summary.total_traffic) }}
          </span>
          <span v-else class="fss-meta-stat">{{ ({paused:'统计已暂停',stale:'统计已过期',disabled:'服务已停用',error:'统计读取失败'})[statsNorm.status] || '等待节点流量数据' }}</span>
          <span v-if="statsNorm.summary.uptime_text" class="fss-meta-stat">运行 {{ statsNorm.summary.uptime_text }}</span>
          <span v-if="statsNorm.summary.memory_text" class="fss-meta-stat fss-mono">
            Xray 内存 {{ statsNorm.summary.memory_text }}
          </span>
          <span v-if="ipv6Requested" class="fss-meta-stat">{{ ipv6Label }}</span>
        </div>
        <div v-else-if="!usesXray && !isReadOnlyBlocked" class="fss-nonshunt-tip">
          当前主模式为 <strong>{{ MODE_LABELS[mainMode] || `模式 ${mainMode}` }}</strong>（纯内核直控），可为任意设备单独切换为「Xray 分流」启用精细规则。
        </div>
      </div>

      <PresetManager v-if="libraryOpen" :presets="presets" :bridge="bridge" :rev="savedRev"
        :saved="savedProfiles" :running="runningProfiles" @close="libraryOpen=false" @updated="libraryUpdated" />
      <div v-if="!isReadOnlyBlocked" class="fss-topbar-actions">
        <button v-if="bridge?.savePreset" type="button" class="fss-btn fss-btn--sm" @click="openLibrary">定制规则</button>
        <button type="button" class="fss-btn fss-btn--sm" @click="openIngressGuide('overview')">
          引流说明
        </button>
        <button type="button" class="fss-btn fss-btn--sm" :class="{ 'is-active-btn': showTracer }" @click="toggleTracer">
          {{ showTracer ? '收起试算' : '试算路径' }}
        </button>
        <button
          type="button"
          class="fss-btn fss-btn--sm"
          :class="{ 'is-err-btn': diagnostics.errors.length, 'is-warn-btn': !diagnostics.errors.length && diagnostics.warnings.length }"
          @click="openDiagnostics('issues')"
        >
          体检
          <span v-if="diagnostics.errors.length" class="fss-btn-cnt is-err">{{ diagnostics.errors.length }}</span>
          <span v-else-if="diagnostics.warnings.length" class="fss-btn-cnt is-warn">{{ diagnostics.warnings.length }}</span>
        </button>
        <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="openAddDevice()">
          + 添加设备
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
      <details v-if="lastExecution.length" class="fss-execution" :open="lastExecution.some(r=>r.name.startsWith('受控重启'))">
        <summary>应用记录 · 修订 #{{ appliedRev }}</summary>
        <div v-for="r in lastExecution" :key="r.name">{{ r.name }} · {{ r.ms }} ms</div>
        <div>运行核验通过，已更新应用版本。</div>
      </details>
      <!-- Compact Search, Filter & Batch Collapse Utility Strip -->
      <div class="fss-util-bar">
        <input
          v-model="searchQuery"
          class="fss-input fss-util-search"
          placeholder="搜索设备名 / IP / MAC / 节点..."
          aria-label="搜索分流卡片"
        />
        <div class="fss-util-pills">
          <button
            type="button"
            class="fss-util-pill"
            :class="{ active: filterOnlyModified }"
            @click="filterOnlyModified = !filterOnlyModified"
          >
            仅改动<template v-if="modifiedCardIds.size"> ({{ modifiedCardIds.size }})</template>
          </button>
          <button
            type="button"
            class="fss-util-pill"
            :class="{ active: filterOnlyIssues }"
            @click="filterOnlyIssues = !filterOnlyIssues"
          >
            仅异常<template v-if="issueCardIds.size"> ({{ issueCardIds.size }})</template>
          </button>
          <button v-if="hasActiveFilters" type="button" class="fss-util-pill" @click="clearFilters">清除筛选</button>
        </div>
        <div class="fss-util-right">
          <button v-if="expandedCardId" type="button" class="fss-btn fss-btn--xs" @click="collapseCurrentCard">收起当前</button>
          <button type="button" class="fss-btn fss-btn--xs" @click="openDiagnostics('quota')">配额与能力</button>
          <button type="button" class="fss-btn fss-btn--xs" @click="handleQueryRef()">引用反查</button>
        </div>
      </div>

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
            <span class="fss-badge fss-badge--muted">{{ profiles.devices.length }} 台</span>
          </div>
          <div class="fss-section-right">
            <span class="fss-section-sub">{{ hasActiveFilters ? '清除筛选后可调整顺序' : '从上到下首次匹配 · 拖动设备调整顺序' }}</span>
          </div>
        </div>
        <div class="fss-card-stack">
          <div v-if="!displayedCards.length" class="fss-empty-hint">当前筛选条件下没有匹配的设备。</div>
          <DeviceCard
            v-for="item in displayedCards"
            :key="item.key"
            :card="item.card"
            :index="item.index"
            :total="profiles.devices.length"
            :filtered="hasActiveFilters"
            :is-remaining="item.pinned"
            :default-mode="profiles.default_acl_mode"
            :shared-only="item.pinned && remainingDirect && sharesRemainingTree"
            :main-mode="mainMode"
            :nodes="displayNodes"
            :current-node="displayCurrentNode"
            :presets="presets"
            :traffic-stats="rawTrafficStats"
            :proxy-ipv6="item.pinned ? proxyIpv6 : deviceIpv6"
            :blacklist-policy="profiles.blacklist_policy"
            :global-confirmed="globalAcknowledged(profiles, item.card, item.card.gate, context)"
            :conflict="conflictMap.get(item.card.id) || null"
            :is-modified="modifiedCardIds.has(item.card.id)"
            :expanded="expandedCardId === item.card.id"
            :highlighted-card="activeHighlight?.cardId === item.card.id"
            :highlighted-rule-id="activeHighlight?.cardId === item.card.id ? (activeHighlight?.ruleId || '') : ''"
            @toggle-expand="toggleExpandCard"
            @add-rule="openAddRule(item.key)"
            @edit-rule="openEditRule(item.key, $event)"
            @duplicate-rule="handleDuplicateRule(item.key, $event)"
            @delete-rule="handleDeleteRule(item.key, $event)"
            @toggle-rule="handleToggleRule(item.key, $event)"
            @move-rule="handleMoveRule(item.key, $event)"
            @edit-default="openEditDefault(item.key)"
            @move-outbound="handleMoveOutbound(item.key, $event)"
            @update-gate="handleUpdateGate(item.key, $event)"
            @update-mode="updateDeviceMode(item.key, $event)"
            @use-main="useMain(item.key)"
            @request-switch-global="requestSwitchGlobal(item.key)"
            @insert-cn-direct="insertCnDirectRule(item.key)"
            @ack-global="handleAckGlobal(item.key)"
            @open-guide="openIngressGuide($event)"
            @edit-device="openEditDevice"
            @duplicate-device="duplicateDevice"
            @delete-device="deleteDevice"
            @toggle-device="toggleDevice"
            @move-device="moveDevice"
            @pause-conflict-card="pauseConflictCard"
            @open-node-editor="bridge?.openNodeEditor?.($event)"
            @query-ref="handleQueryRef"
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
              有 <strong>{{ livePlan.affectedDevices.length || 1 }}</strong> 项未应用更改 · 预计执行：{{ livePlan.tierLabel }}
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
            v-if="draftPending && !unresolved && bridge?.discardDraft"
            type="button" class="fss-btn fss-btn--sm" :disabled="saving || planning"
            @click="discardDraft"
          >放弃草稿</button>
          <button v-if="unresolved" type="button" class="fss-btn fss-btn--sm" :disabled="saving" @click="checkApplyStatus">查询结果</button>
          <button
            v-else-if="dirty"
            type="button"
            class="fss-btn fss-btn--primary fss-btn--sm"
            :disabled="saving || planning"
            @click="openApplyPreview"
          >
            {{ planning ? '正在预览...' : saving ? '正在提交...' : (statusBanner?.retryable ? '重试预览应用' : '预览并应用') }}
          </button>
        </div>
      </div>
    </template>

    <!-- Modals (teleported to body so container-type: inline-size never traps position: fixed) -->
    <Teleport to="body">
      <div class="fss-modal-portal" :data-fss-skin="skin">
        <DeviceEditorModal
          :open="deviceModal.open"
          :copy="deviceModal.copy"
          :edit-card="deviceModal.card"
          :main-mode="mainMode"
          :proxy-ipv6="proxyIpv6"
          :lan-devices="lanDevices"
          :devices="profiles.devices"
          :nodes="displayNodes"
          :current-node="displayCurrentNode"
          @close="deviceModal.open = false"
          @save="saveDevice"
          @open-guide="openIngressGuide($event)"
          @switch-edit="openEditDevice"
        />

        <RuleEditorModal
          :open="ruleModal.open"
          :mode="ruleModal.mode"
          :tree-active="editorTreeActive"
          :rule="ruleModal.rule"
          :default-target="ruleModal.defaultTarget"
          :card-title="ruleModal.cardTitle"
          :inbound-tag="ruleModal.inboundTag"
          :nodes="displayNodes"
          :current-node="displayCurrentNode"
          :presets="presets"
          @close="ruleModal.open = false"
          @save-rule="handleSaveRule"
          @save-default="handleSaveDefault"
        />

        <IngressGuideModal
          :open="guideModal.open"
          :initial-tab="guideModal.tab"
          @close="guideModal.open = false"
        />

        <ApplyPreviewModal
          :open="previewModal.open"
          :plan="previewModal.plan"
          :saving="saving"
          :has-remaining-global-risk="hasRemainingGlobalRisk"
          @close="previewModal.open = false"
          @confirm-apply="handleConfirmApply"
          @save-draft="handleSaveDraft"
          @insert-cn-remaining="handleInsertCnInPreview"
          @locate="(loc) => { previewModal.open = false; locateTarget(loc); }"
        />

        <DiagnosticsModal
          :open="diagModal.open"
          :initial-tab="diagModal.tab"
          :diagnostics="diagnostics"
          :capabilities="capabilities"
          @close="diagModal.open = false"
          @locate="locateTarget"
        />

        <ReferenceModal
          :open="refModal.open"
          :choices="refChoices"
          :selected="refModal.key"
          :hits="refHits"
          :running="refRunning"
          @source="refRunning = $event; handleQueryRef(refChoices.some(c => c.key === refModal.key) ? refModal.key : '')"
          @select="handleQueryRef"
          @close="refModal.open = false"
          @locate="locateTarget"
        />

        <!-- Global Ingress Switch Confirmation Modal -->
        <div v-if="globalConfirmModal.open" class="fss-confirm-mask" @click.self="globalConfirmModal.open = false">
          <div
            ref="globalConfirmRef"
            class="fss-confirm-modal"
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

.fss-execution { margin:8px 0; border-left:3px solid var(--fss-proxy); padding:10px 14px; color:var(--fss-text-2); background:var(--fss-surface); line-height:1.75; }
.fss-execution summary { cursor:pointer; color:var(--fss-text); font-weight:600; }
.fss-adv-shunt {
  display: flex;
  flex-direction: column;
  gap: 10px;
  padding: 10px;
  border-radius: var(--fss-radius);
  background: var(--fss-bg);
  border: 1px solid var(--fss-border);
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
  border-radius: 999px;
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
.is-err-btn {
  border-color: var(--fss-block-border);
  color: var(--fss-block-text);
}
.is-warn-btn {
  border-color: var(--fss-warn-border);
  color: var(--fss-warn-text);
}
.fss-btn-cnt {
  padding: 0 5px;
  border-radius: 999px;
  font-size: 10px;
  font-weight: 700;
}
.fss-btn-cnt.is-err {
  background: var(--fss-block);
  color: #fff;
}
.fss-btn-cnt.is-warn {
  background: var(--fss-warn);
  color: #181308;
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

/* Compact Utility Bar */
.fss-util-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 7px;
  flex-wrap: wrap;
}
.fss-util-search {
  height: 26px;
  font-size: 11px;
  width: 210px;
  flex: 1 1 160px;
  max-width: 280px;
}
.fss-util-pills {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  flex-wrap: wrap;
}
.fss-util-pill {
  height: 24px;
  padding: 0 8px;
  border-radius: 999px;
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text-2);
  font-family: inherit;
  font-size: 10.5px;
  cursor: pointer;
}
.fss-util-pill.active {
  border-color: var(--fss-brand);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
}
.fss-util-right {
  display: inline-flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 5px;
  margin-left: auto;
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
.fss-section-right {
  display: flex;
  align-items: center;
  gap: 8px;
}
.fss-section-sub {
  font-size: 10.5px;
  color: var(--fss-text-3);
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
  background: var(--fss-surface);
  box-shadow: var(--fss-shadow);
}
.fss-savebar.is-success {
  border-color: var(--fss-direct-border);
}
.fss-savebar.is-error {
  border-color: var(--fss-block-border);
  background: var(--fss-surface);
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
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 14px;
}
.fss-confirm-modal {
  width: 100%;
  max-width: 490px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-warn-border);
  background: var(--fss-bg);
  box-shadow: var(--fss-shadow);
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
  background: var(--fss-surface);
  flex-wrap: wrap;
}

@container fss-root (max-width: 560px) {
  .fss-adv-shunt {
    padding: 7px;
    gap: 8px;
  }
  .fss-section-sub {
    display: none;
  }
  .fss-util-search {
    max-width: none;
    flex-basis: 100%;
  }
  .fss-util-right {
    margin-left: 0;
  }
}
</style>
