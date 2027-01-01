// Shared reactive state store bridging AdvancedShuntApp (#tablet_6) and
// NodeGroupsApp (#tablet_2) onto ONE bridge, ONE shunt_profiles.json transaction,
// and ONE live shunt-monitor WebSocket stream.
import { ref, computed } from 'vue';
import {
  DEFAULT_LIMITS,
  computeApplyPlan,
  createDefaultProfiles,
  evaluateGroupMembers,
  getMainTarget,
  getNodeGroups,
  globalAcknowledged,
  globalRiskKey,
  groupUsageReferences,
  hasCnDirectProtection,
  isDeviceActive,
  isServerGlobalDigest,
  normalizeTrafficStats,
  resolveNodeTarget,
  runRuleDiagnostics,
  uid,
  validateProfileStructure,
} from '../shunt/schema.js';
import {
  bridgeReady,
  isRevision,
  planContextKey,
  planMatches,
  profileContent,
  readLoadedProfiles,
  runningContextReady,
  snapshot,
  validReceipt,
} from '../shunt/transaction.js';

const storeByBridge = new WeakMap();

function createShuntStore(bridge, productionGuard = false) {
  const skin = ref('ASUSWRT');
  const mainMode = ref(7);
  const ipv6Requested = ref(false);
  const currentNode = ref(null);
  const nodes = ref([]);
  const nodeLatencies = ref({});
  const catalogReady = ref(true);
  const partialCatalog = ref(false);
  let catalogPromise = null;

  const displayNodes = computed(() => {
    const lat = nodeLatencies.value;
    if (!lat || !Object.keys(lat).length) return nodes.value;
    return nodes.value.map((n) => {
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
  const catalogRev = ref('');
  const rulesetRev = ref('');
  const lanDevices = ref([]);
  const lanDevicesLoading = ref(false);
  let lanDevicesPromise = null;
  const tailscalePeers = ref([]);
  const tailscalePeersLoaded = ref(Boolean(bridge?.isMock));
  const tailscalePeersLoading = ref(false);
  let tailscalePeersPromise = null;
  const presetMeta = ref({});
  const BOOT_VNODE_KEY = 'fancyss.vnode.boot.v2';

  function readBootVNodeCache() {
    try {
      if (typeof sessionStorage === 'undefined') return null;
      const raw = sessionStorage.getItem(BOOT_VNODE_KEY);
      if (!raw) return null;
      const obj = JSON.parse(raw);
      if (!obj || typeof obj !== 'object' || !Array.isArray(obj.nodeGroups)) return null;
      return obj;
    } catch {
      return null;
    }
  }
  const bootVNodeCache = ref(readBootVNodeCache());

  function persistBootVNodeCache() {
    try {
      if (typeof sessionStorage === 'undefined') return;
      const effProfiles = runtimeState.value === 'disabled'
        ? (savedProfiles.value || profiles.value)
        : (runningProfiles.value || profiles.value);
      const mt = effProfiles?.main_target || null;
      const mainGroupId = mt?.kind === 'group' && mt.group_id ? String(mt.group_id) : 'main';
      const payload = {
        mainGroupId,
        mainTarget: mt ? snapshot(mt) : null,
        nodeGroups: snapshot(effProfiles?.node_groups || profiles.value?.node_groups || []),
        observatory: liveObservatory.value ? snapshot(liveObservatory.value) : null,
        at: Date.now(),
      };
      bootVNodeCache.value = payload;
      sessionStorage.setItem(BOOT_VNODE_KEY, JSON.stringify(payload));
    } catch {
      // ignore storage errors
    }
  }

  async function loadLanDevices({ force = false } = {}) {
    if (bridge?.isMock) {
      lanDevices.value = bridge.getLanDevices?.() || lanDevices.value;
      return lanDevices.value;
    }
    const readJsonView = bridge?.pagesHost?.readJsonView;
    if (typeof readJsonView !== 'function') {
      return lanDevices.value;
    }
    if (!force && lanDevicesPromise) return lanDevicesPromise;
    lanDevicesLoading.value = true;
    const req = (async () => {
      try {
        const res = await readJsonView(force ? 'lan-clients-refresh' : 'lan-clients');
        if (Array.isArray(res?.devices)) {
          lanDevices.value = res.devices;
        } else if (Array.isArray(res)) {
          lanDevices.value = res;
        }
      } catch {
        // preserve existing lanDevices if refresh fails
      } finally {
        lanDevicesLoading.value = false;
        if (lanDevicesPromise === req) lanDevicesPromise = null;
      }
      return lanDevices.value;
    })();
    lanDevicesPromise = req;
    return req;
  }

  async function loadTailscalePeers({ force = false } = {}) {
    if (bridge?.isMock) {
      tailscalePeersLoaded.value = true;
      return tailscalePeers.value;
    }
    const readJsonView = bridge?.pagesHost?.readJsonView;
    if (typeof readJsonView !== 'function') {
      tailscalePeersLoaded.value = true;
      return tailscalePeers.value;
    }
    if (!force && tailscalePeersPromise) return tailscalePeersPromise;
    tailscalePeersLoading.value = true;
    const req = (async () => {
      try {
        const res = await readJsonView(force ? 'tailscale-peers-refresh' : 'tailscale-peers');
        if (Array.isArray(res?.peers)) {
          tailscalePeers.value = res.peers;
        } else if (Array.isArray(res)) {
          tailscalePeers.value = res;
        }
        tailscalePeersLoaded.value = true;
      } catch {
        // keep previous peers if any; mark loaded so UI is not stuck
        tailscalePeersLoaded.value = true;
      } finally {
        tailscalePeersLoading.value = false;
        if (tailscalePeersPromise === req) tailscalePeersPromise = null;
      }
      return tailscalePeers.value;
    })();
    tailscalePeersPromise = req;
    return req;
  }
  const rawTrafficStats = ref({});
  const liveObservatory = ref(null);
  const capabilities = ref(null);
  const limits = ref({ ...DEFAULT_LIMITS });
  const slots = ref();
  const occupiedPorts = ref();
  const nodesHostSnapshot = ref(null);
  const accountHostSnapshot = ref(null);
  const nodeEditorState = ref({ open: false, mode: 'add', nodeId: '' });
  const qrModalState = ref({ open: false, nodeId: '' });
  const hintModalState = ref({ open: false, key: '' });
  const xrayUpdateModalOpen = ref(false);
  const subLogModalState = ref({
    open: false,
    title: '订阅更新日志',
    status: '等待日志输出...',
    text: '',
    running: false,
    done: false,
    autoCloseSec: 0,
    onClose: null,
  });
  const dnsCacheModalState = ref({ open: false, mode: 'chinadns' });
  const rulesDetailModalState = ref({ open: false, initialTab: 'site', summary: null });
  const pagesRefreshTick = ref(0);

  // Continuous user-facing display index (1..N) in exact logical display order.
  // Keeps internal DBus IDs stable (zero cache flush / shunt rebind churn) while
  // always showing contiguous 1, 2, 3, ..., N across add/delete/subscribe/reorder.
  const nodeDisplayIndexMap = computed(() => {
    const map = new Map();
    let seq = 0;
    const snap = nodesHostSnapshot.value;
    if (snap && Array.isArray(snap.sections) && snap.sections.length) {
      for (const sec of snap.sections) {
        for (const n of sec.nodes || []) {
          const id = String(n.id || '');
          if (id && !map.has(id)) map.set(id, ++seq);
        }
      }
      return map;
    }
    for (const n of displayNodes.value || []) {
      const id = String(n.id || '');
      if (id && !map.has(id)) map.set(id, ++seq);
    }
    return map;
  });

  const nodeReferenceMap = computed(() => {
    const map = new Map();
    const ensure = (id) => {
      const k = String(id || '');
      if (!k) return null;
      if (!map.has(k)) map.set(k, { groups: [], groupDetails: [], rules: [], isMain: false });
      return map.get(k);
    };
    const pushUnique = (arr, label) => { if (label && !arr.includes(label)) arr.push(label); };
    const doc = profiles.value || {};
    const nodeList = displayNodes.value || [];
    const resolveId = (refObj) => {
      if (!refObj) return '';
      if (refObj.node_id) return String(refObj.node_id);
      if (refObj.identity) {
        const hit = nodeList.find((n) => n.identity && n.identity === refObj.identity);
        if (hit) return String(hit.id);
      }
      return '';
    };
    if (currentNode.value?.id) {
      const e = ensure(currentNode.value.id);
      if (e) e.isMain = true;
    }
    const effectiveProfiles = runningProfiles.value || doc;
    for (const g of doc.node_groups || []) {
      const gLabel = g.name || g.id;
      const evalRes = evaluateGroupMembers(g, nodeList, {
        capabilities: capabilities.value,
        limits: limits.value,
      });
      const usages = groupUsageReferences(doc, g.id, mainMode.value);
      const runUsages = effectiveProfiles !== doc
        ? groupUsageReferences(effectiveProfiles, g.id, mainMode.value)
        : usages;
      const isGroupUsed = usages.length > 0 || runUsages.length > 0;
      const validCount = evalRes.validMembers.length;
      const memberIds = new Set((g.members || []).map((m) => resolveId(m)).filter(Boolean));
      const selectedId = g.strategy === 'manual'
        ? String(evalRes.selectedMember?.nodeId || resolveId(g.selected_member) || '')
        : '';
      const fallbackId = g.fallback_mode === 'node' && g.fallback_target ? resolveId(g.fallback_target) : '';
      const matchedIds = new Set(evalRes.validMembers.map((m) => String(m.nodeId || '')).filter(Boolean));
      const allGroupNodeIds = new Set([...memberIds, ...matchedIds]);
      if (selectedId) allGroupNodeIds.add(selectedId);
      if (fallbackId) allGroupNodeIds.add(fallbackId);

      for (const nid of allGroupNodeIds) {
        const e = ensure(nid);
        if (!e) continue;
        const isMember = memberIds.has(nid) || matchedIds.has(nid);
        const isSelectedManual = Boolean(selectedId && selectedId === nid);
        const isFallback = Boolean(fallbackId && fallbackId === nid);
        const label = isFallback && !isMember
          ? `${gLabel} (兜底)`
          : gLabel;
        pushUnique(e.groups, label);
        e.groupDetails.push({
          groupId: g.id,
          groupName: gLabel,
          strategy: g.strategy || 'failover',
          isMember,
          isSelectedManual,
          isFallback,
          isGroupUsed,
          validCount,
        });
      }
    }
    const scanTree = (cardLabel, tree) => {
      if (!tree) return;
      if (tree.default_target?.kind === 'node') {
        const e = ensure(resolveId(tree.default_target));
        if (e) pushUnique(e.rules, `${cardLabel} · 兜底`);
      }
      for (const r of tree.rules || []) {
        if (r.target?.kind === 'node') {
          const e = ensure(resolveId(r.target));
          if (e) pushUnique(e.rules, `${cardLabel} · ${r.name || r.id}`);
        }
      }
    };
    for (const d of doc.devices || []) scanTree(d.name || d.id, d);
    scanTree('剩余主机', doc.remaining_xray);
    return map;
  });

  function syncNodesHost() {
    const snap = bridge?.nodesHost?.getSnapshot?.() || null;
    nodesHostSnapshot.value = snap;
    accountHostSnapshot.value = bridge?.nodesHost?.getAccountSnapshot?.() || null;
    if (snap && Array.isArray(snap.sections)) {
      const nextLat = { ...nodeLatencies.value };
      let changed = false;
      const liveById = new Map();
      for (const sec of snap.sections) {
        for (const n of sec.nodes || []) {
          const k = String(n.id || '');
          if (!k) continue;
          liveById.set(k, n);
          const v = n.latency != null ? String(n.latency) : '';
          if (v && nextLat[k] !== v) {
            nextLat[k] = v;
            changed = true;
          } else if (!v && nextLat[k]) {
            delete nextLat[k];
            changed = true;
          }
        }
      }
      if (changed) nodeLatencies.value = nextLat;

      // Immediately reconcile store currentNode & pruned deleted nodes against live host snapshot
      // so deleting/switching main node updates Advanced Shunt in 0ms before silent bridge reload lands.
      if (loadState.value === 'ok') {
        if (nodes.value.length && liveById.size < nodes.value.length) {
          const pruned = nodes.value.filter((n) => liveById.has(String(n.id)));
          if (pruned.length !== nodes.value.length) nodes.value = pruned;
        }
        const liveRunId = String(snap.runningId || '');
        if (!liveRunId) {
          if (currentNode.value !== null) currentNode.value = null;
        } else if (String(currentNode.value?.id || '') !== liveRunId) {
          const inCatalog = nodes.value.find((n) => String(n.id) === liveRunId);
          const liveNode = liveById.get(liveRunId);
          if (inCatalog) {
            currentNode.value = inCatalog;
          } else if (liveNode) {
            currentNode.value = {
              id: liveRunId,
              identity: String(liveNode.identity || ''),
              type: Number(liveNode.type || 0),
              name: String(liveNode.name || `节点 #${liveRunId}`),
              typeName: String(liveNode.typeLabel || ''),
              group: String(liveNode.group || ''),
              latency: liveNode.latency || '',
            };
          }
        }
      }
    }
    return snap;
  }

  function openAddNodeModal() {
    nodeEditorState.value = { open: true, mode: 'add', nodeId: '' };
  }

  function openEditNodeModal(nodeId) {
    const id = String(nodeId || '').trim();
    if (!id) return;
    nodeEditorState.value = { open: true, mode: 'edit', nodeId: id };
  }

  function closeNodeEditorModal() {
    nodeEditorState.value = { open: false, mode: 'add', nodeId: '' };
  }

  function openQrModal(nodeId) {
    const id = String(nodeId || '').trim();
    if (!id) return;
    qrModalState.value = { open: true, nodeId: id };
  }

  function closeQrModal() {
    qrModalState.value = { open: false, nodeId: '' };
  }

  function openHintModal(key) {
    const k = String(key || '').trim();
    if (!k) return;
    hintModalState.value = { open: true, key: k };
  }

  function closeHintModal() {
    hintModalState.value = { open: false, key: '' };
  }

  function openXrayUpdateModal() {
    xrayUpdateModalOpen.value = true;
  }

  function closeXrayUpdateModal() {
    xrayUpdateModalOpen.value = false;
  }

  function openSubLogModal(opts = {}) {
    subLogModalState.value = {
      open: true,
      title: String(opts.title || '订阅更新日志'),
      status: String(opts.status || '等待日志输出...'),
      text: String(opts.text || ''),
      running: opts.running !== false,
      done: Boolean(opts.done),
      autoCloseSec: Number(opts.autoCloseSec || 0),
      onClose: typeof opts.onClose === 'function' ? opts.onClose : null,
    };
  }

  function patchSubLogModal(patch = {}) {
    subLogModalState.value = { ...subLogModalState.value, ...patch };
  }

  function closeSubLogModal() {
    const cb = subLogModalState.value.onClose;
    subLogModalState.value = {
      open: false,
      title: '订阅更新日志',
      status: '',
      text: '',
      running: false,
      done: false,
      autoCloseSec: 0,
      onClose: null,
    };
    if (typeof cb === 'function') {
      try { cb(); } catch { /* ignore */ }
    }
  }

  function openDnsCacheModal(mode = 'chinadns') {
    dnsCacheModalState.value = { open: true, mode: mode === 'smartdns' ? 'smartdns' : 'chinadns' };
  }

  function closeDnsCacheModal() {
    dnsCacheModalState.value = { ...dnsCacheModalState.value, open: false };
  }

  function openRulesDetailModal(initialTab = 'site', summary = null) {
    rulesDetailModalState.value = {
      open: true,
      initialTab: initialTab === 'ip' ? 'ip' : 'site',
      summary: summary || rulesDetailModalState.value.summary || null,
    };
  }

  function closeRulesDetailModal() {
    rulesDetailModalState.value = { ...rulesDetailModalState.value, open: false };
  }

  function bumpPagesRefresh() {
    pagesRefreshTick.value += 1;
  }

  const proxyIpv6 = computed(() => ipv6Requested.value && capabilities.value?.ipv6Ready === true &&
    !capabilities.value?.ipv6Deferred && capabilities.value?.ipsetV6 !== false &&
    capabilities.value?.ip6tables !== false && capabilities.value?.redirectV6 !== false);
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
  const checkingStatus = ref(false);
  const syncingStatus = ref(false);
  const planning = ref(false);
  const probing = ref(false);
  const lastProbedAt = ref(0);
  const overridingGroupId = ref('');
  const unresolved = ref(null);
  const lastAffectedServices = ref([]);
  let loadSeq = 0;
  let previewSeq = 0;
  let initialized = false;
  let unsubBridge = null;
  let mountedRefs = 0;
  const locateHandlers = new Set();

  const statusBanner = ref(null);
  const undoState = ref(null);
  const applyFeedback = ref({ open: false, kind: 'toast', running: false, title: '', detail: '', lines: [] });
  // Maps cardId -> { jsKey, serverDigest } for server-issued SHA-256 global_ack_digest values
  // returned by node-tool shunt-preview / loaded from archive, without mutating planContextKey.
  const serverGlobalAcks = ref({});
  let bannerTimer = 0;
  let undoTimer = 0;
  let feedbackTimer = 0;

  const context = computed(() => ({
    mainMode: mainMode.value,
    proxyIpv6: proxyIpv6.value,
    currentNode: currentNode.value,
    nodes: nodes.value,
    presets: presets.value,
    limits: limits.value,
    capabilities: capabilities.value,
    catalogRev: catalogRev.value,
    rulesetRev: rulesetRev.value,
    slots: slots.value,
    occupiedPorts: occupiedPorts.value,
    serverGlobalAcks: serverGlobalAcks.value,
  }));

  const nodeGroups = computed(() => getNodeGroups(profiles.value));
  const mainTarget = computed(() => getMainTarget(profiles.value));
  const isShuntMode = computed(() => mainMode.value === 7);
  const usesXray = computed(() =>
    isShuntMode.value ||
    profiles.value.devices.some((c) => isDeviceActive(c, mainMode.value) && c.mode === 7) ||
    mainTarget.value.kind === 'group'
  );
  const isReadOnlyBlocked = computed(() => loadState.value !== 'ok' || Boolean(profiles.value?.__futureSchema));

  const statsNorm = computed(() => normalizeTrafficStats(rawTrafficStats.value));
  const observatory = computed(() => {
    const obs = liveObservatory.value || rawTrafficStats.value?.observatory || null;
    if (!obs || typeof obs !== 'object') return { outbounds: [], byTag: new Map(), balancers: {} };
    const list = Array.isArray(obs.outbounds) ? obs.outbounds : [];
    const byTag = new Map();
    for (const item of list) {
      if (item?.tag) byTag.set(item.tag, item);
    }
    return {
      outbounds: list,
      byTag,
      balancers: (obs.balancers && typeof obs.balancers === 'object') ? obs.balancers : {},
    };
  });

  const diagnostics = computed(() => runRuleDiagnostics(profiles.value, context.value));
  const conflictMap = computed(() => diagnostics.value.conflicts || new Map());
  const livePlan = computed(() => computeApplyPlan(runningProfiles.value || profiles.value, profiles.value, {
    ...context.value,
    runningMainMode: runningContext.value.mainMode,
    runningProxyIpv6: runningContext.value.proxyIpv6,
    runningNodes: runningContext.value.nodes,
    runningCurrentNode: runningContext.value.currentNode,
    runningPresets: runningContext.value.presets,
    runningCapabilities: runningContext.value.capabilities,
    runningRulesetRev: runningContext.value.rulesetRev,
    runningSlots: runningContext.value.slots,
    runningOccupiedPorts: runningContext.value.occupiedPorts,
  }));

  const modifiedCardIds = computed(() => new Set(livePlan.value.affectedDevices.map((d) => d.id)));
  const unsaved = computed(() => !isReadOnlyBlocked.value && profileContent(profiles.value) !== profileContent(savedProfiles.value));
  const draftPending = computed(() => !isReadOnlyBlocked.value && savedRev.value !== appliedRev.value);
  const dirty = computed(() => unsaved.value || draftPending.value);

  const headerStatusChip = computed(() => {
    if (loadState.value === 'loading') return { tone: 'muted', text: '正在加载...' };
    if (isReadOnlyBlocked.value) return { tone: 'error', text: '只读保护' };
    const awaitingMain = mainTarget.value?.kind !== 'group' &&
      !displayCurrentNode.value &&
      (Boolean(runningContext.value?.awaitingNode) || nodesHostSnapshot.value?.runningId === '');
    if (awaitingMain) return { tone: 'warn', text: runtimeState.value === 'disabled' ? '插件已停用 · 主节点待选' : '主节点待选' };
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

  function nowClockStr() {
    const d = new Date();
    const pad = (n) => String(n).padStart(2, '0');
    return `${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`;
  }

  function showBanner(tone, text, opts = {}) {
    statusBanner.value = {
      tone,
      text,
      detail: opts.detail || '',
      retryable: Boolean(opts.retryable),
      locate: opts.locate || null,
    };
    if (bannerTimer) clearTimeout(bannerTimer);
    if (!opts.sticky && tone !== 'error') {
      bannerTimer = setTimeout(() => { statusBanner.value = null; }, opts.duration || 3600);
    }
  }

  function pushUndo(label, kind, item, index, cardKey = '') {
    undoState.value = { label, kind, item: snapshot(item), index, cardKey };
    if (undoTimer) clearTimeout(undoTimer);
    undoTimer = setTimeout(() => { undoState.value = null; }, 6000);
  }

  function bindLoadedServerGlobalAcks(doc, ctx = context.value) {
    const next = {};
    const bind = (card, gate) => {
      if (!card || card.global_ack !== true || !isServerGlobalDigest(card.global_ack_digest)) return;
      const id = card.id || 'remaining_xray';
      next[id] = {
        jsKey: globalRiskKey(doc, card, gate, ctx),
        serverDigest: card.global_ack_digest,
      };
    };
    for (const card of doc?.devices || []) bind(card, card.gate);
    bind(doc?.remaining_xray, doc?.default_gate);
    serverGlobalAcks.value = next;
  }

  function captureAckJsKeys(doc, ctx = context.value) {
    const keys = {};
    const snap = (card, gate) => {
      if (!card || card.global_ack !== true) return;
      const id = card.id || 'remaining_xray';
      keys[id] = globalRiskKey(doc, card, gate, ctx);
    };
    for (const card of doc?.devices || []) snap(card, card.gate);
    snap(doc?.remaining_xray, doc?.default_gate);
    return keys;
  }

  function rebindAcksAfterCatalogHydration(prevKeys) {
    if (!prevKeys || !Object.keys(prevKeys).length) return;
    const nextMap = { ...serverGlobalAcks.value };
    let mapChanged = false;
    const rebind = (card, gate) => {
      if (!card || card.global_ack !== true) return;
      const id = card.id || 'remaining_xray';
      const oldJsKey = prevKeys[id];
      if (!oldJsKey) return;
      const newJsKey = globalRiskKey(profiles.value, card, gate, context.value);
      if (newJsKey === oldJsKey) return;
      const bound = nextMap[id];
      if (bound && bound.serverDigest === card.global_ack_digest && bound.jsKey === oldJsKey) {
        nextMap[id] = { jsKey: newJsKey, serverDigest: bound.serverDigest };
        mapChanged = true;
      } else if (card.global_ack_digest === oldJsKey) {
        card.global_ack_digest = newJsKey;
      }
    };
    for (const card of profiles.value.devices || []) rebind(card, card.gate);
    rebind(profiles.value.remaining_xray, profiles.value.default_gate);
    if (mapChanged) serverGlobalAcks.value = nextMap;
  }

  function setGlobalAck(card, gate, enabled) {
    const id = card?.id || 'remaining_xray';
    card.global_ack = enabled;
    card.global_ack_digest = enabled ? globalRiskKey(profiles.value, card, gate, context.value) : '';
    if (serverGlobalAcks.value[id]) {
      const next = { ...serverGlobalAcks.value };
      delete next[id];
      serverGlobalAcks.value = next;
    }
  }

  function invalidateAcknowledgements() {
    const check = (card, gate) => {
      if (!card?.global_ack) return;
      if (!globalAcknowledged(profiles.value, card, gate, context.value) ||
          hasCnDirectProtection(card.rules, presets.value)) setGlobalAck(card, gate, false);
    };
    for (const card of profiles.value.devices || []) check(card, card.gate);
    check(profiles.value.remaining_xray, profiles.value.default_gate);
  }

  function markDirty() {
    invalidateAcknowledgements();
    editGen.value += 1;
    profiles.value.updated_at = Math.floor(Date.now() / 1000);
  }

  function performUndo(getXrayContainer) {
    if (!undoState.value || isReadOnlyBlocked.value) return;
    const { label, kind, item, index, cardKey } = undoState.value;
    let list = null;
    if (kind === 'rules') {
      list = getXrayContainer ? getXrayContainer(cardKey)?.rules : null;
    } else if (kind === 'node_groups') {
      if (!Array.isArray(profiles.value.node_groups)) profiles.value.node_groups = [];
      list = profiles.value.node_groups;
    } else {
      list = profiles.value[kind];
    }
    if (!list || list.some((c) => c.id === item.id)) {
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
    if (!bridge) return;
    skin.value = bridge.getSkin?.() || 'ASUSWRT';
    const rawMode = bridge.getMainMode?.();
    if (rawMode !== undefined && rawMode !== null && rawMode !== '') {
      const parsedMode = Number(rawMode);
      if (Number.isFinite(parsedMode)) mainMode.value = parsedMode;
    }
    ipv6Requested.value = Boolean(bridge.getProxyIpv6?.());
    const current = bridge.getCurrentNode?.();
    nodes.value = bridge.getNodes();
    currentNode.value = resolveNodeTarget({ kind: 'main' }, nodes.value, current).node || null;
    presets.value = bridge.getPresets();
    slots.value = bridge.getSlots?.();
    occupiedPorts.value = bridge.getOccupiedPorts?.();
    catalogRev.value = bridge.getCatalogRev?.() ?? catalogRev.value;
    rulesetRev.value = bridge.getRulesetRev?.() ?? rulesetRev.value;
    lanDevices.value = bridge.getLanDevices?.() || [];
    const bridgeTs = bridge.getTailscalePeers?.() || [];
    if (bridge.isMock || bridgeTs.length) {
      tailscalePeers.value = bridgeTs;
      tailscalePeersLoaded.value = true;
    }
    presetMeta.value = bridge.getPresetMeta?.() || {};
    const bridgeStats = bridge.getTrafficStats?.() || {};
    if ((loadState.value !== 'ok' || !bridge.bindEditor) && Object.keys(bridgeStats).length) {
      rawTrafficStats.value = bridgeStats;
      if (bridgeStats.observatory) liveObservatory.value = bridgeStats.observatory;
    }
    capabilities.value = bridge.getCapabilities?.() || null;
    limits.value = bridge.getLimits?.() || { ...DEFAULT_LIMITS };
    if (loadState.value === 'ok') invalidateAcknowledgements();
    syncNodesHost();
  }

  async function hydrateCatalogInBackground(seq, expectedCatalogRev) {
    if (typeof bridge?.loadCatalog !== 'function') {
      partialCatalog.value = false;
      catalogReady.value = true;
      return;
    }
    try {
      const cat = await bridge.loadCatalog();
      if (seq !== loadSeq) return;
      if (expectedCatalogRev && cat.catalogRev && cat.catalogRev !== expectedCatalogRev) {
        partialCatalog.value = false;
        catalogReady.value = true;
        await reloadFromBridge();
        return;
      }
      if (Array.isArray(cat.nodes)) {
        const prevAckKeys = captureAckJsKeys(profiles.value, context.value);
        nodes.value = cat.nodes;
        partialCatalog.value = false;
        rebindAcksAfterCatalogHydration(prevAckKeys);
      }
      if (Array.isArray(cat.lanDevices)) lanDevices.value = cat.lanDevices;
      if (Array.isArray(cat.tailscalePeers) && cat.tailscalePeers.length) {
        tailscalePeers.value = cat.tailscalePeers;
        tailscalePeersLoaded.value = true;
      }
      if (cat.presetMeta && typeof cat.presetMeta === 'object') presetMeta.value = cat.presetMeta;
      if (runningContext.value && typeof runningContext.value === 'object') {
        const rNodes = Array.isArray(cat.runningNodes) ? cat.runningNodes : cat.nodes;
        if (Array.isArray(rNodes)) runningContext.value = { ...runningContext.value, nodes: snapshot(rNodes) };
      }
      catalogReady.value = !partialCatalog.value;
    } catch {
      if (seq === loadSeq) {
        catalogPromise = null;
        catalogReady.value = !partialCatalog.value;
      }
    }
  }

  async function ensureCatalogReady() {
    if (catalogReady.value && !partialCatalog.value) return;
    if (catalogPromise) {
      try { await catalogPromise; } catch {}
    }
    if (!partialCatalog.value) {
      catalogReady.value = true;
      return;
    }
    const seq = loadSeq;
    if (typeof bridge?.loadCatalog === 'function') {
      catalogPromise = hydrateCatalogInBackground(seq, catalogRev.value);
      try { await catalogPromise; } catch {}
    }
    if (!partialCatalog.value) return;
    // Last-resort fallback: full non-fast loadProfiles returns the complete node catalog.
    if (typeof bridge?.loadProfiles === 'function') {
      try {
        const full = await bridge.loadProfiles({ usePrefetch: false });
        if (seq !== loadSeq) return;
        if (Array.isArray(full?.context?.nodes)) {
          const prevAckKeys = captureAckJsKeys(profiles.value, context.value);
          nodes.value = full.context.nodes;
          partialCatalog.value = false;
          catalogReady.value = true;
          rebindAcksAfterCatalogHydration(prevAckKeys);
        }
        if (Array.isArray(full?.context?.lanDevices)) lanDevices.value = full.context.lanDevices;
        if (full?.context?.presetMeta && typeof full.context.presetMeta === 'object') {
          presetMeta.value = full.context.presetMeta;
        }
        if (runningContext.value && Array.isArray(full?.runningContext?.nodes)) {
          runningContext.value = { ...runningContext.value, nodes: snapshot(full.runningContext.nodes) };
        }
      } catch {
        // leave partialCatalog = true so subsequent clicks can retry
      }
    }
  }

  function pushStats(data) {
    rawTrafficStats.value = data || {};
    if (!probing.value && data && typeof data === 'object' && data.observatory && typeof data.observatory === 'object') {
      liveObservatory.value = data.observatory;
      if (loadState.value === 'ok' && bootVNodeCache.value?.mainGroupId && bootVNodeCache.value.mainGroupId !== 'main') {
        persistBootVNodeCache();
      }
    }
  }

  function pushLatencies(map) {
    if (map && typeof map === 'object') nodeLatencies.value = { ...map };
  }

  function emitLocate(target) {
    for (const fn of locateHandlers) fn(target);
  }

  async function reloadFromBridge(opts = {}) {
    if (saving.value) return;
    const silent = Boolean(opts && opts.silent && loadState.value === 'ok');
    const seq = ++loadSeq;
    previewSeq++;
    planning.value = false;
    catalogPromise = null;
    if (!silent) {
      partialCatalog.value = false;
      catalogReady.value = true;
      loadState.value = 'loading';
      loadErrorMsg.value = '';
      diagnosticRaw.value = null;
    }
    const prevFullNodes = (!partialCatalog.value && nodes.value.length > 0) ? nodes.value : null;
    const prevCatalogRev = catalogRev.value;
    if (!bridgeReady(bridge, productionGuard)) {
      loadState.value = 'no_bridge';
      loadErrorMsg.value = '当前宿主不支持统一设备配置，请升级插件后刷新页面。';
      return;
    }
    try {
      syncFromBridge();
      if (!unsubBridge && typeof bridge.onUpdate === 'function') {
        unsubBridge = bridge.onUpdate(syncFromBridge);
      }
      const useFast = typeof bridge.loadCatalog === 'function';
      const res = await bridge.loadProfiles(useFast ? { stage: 'fast', usePrefetch: !silent && !opts._retried } : undefined);
      if (seq !== loadSeq) return;
      diagnosticRaw.value = res?.profiles ?? res ?? null;
      const result = readLoadedProfiles(res);
      if (result.error) {
        if (!silent) {
          loadState.value = result.error;
          loadErrorMsg.value = result.message;
        }
        return;
      }
      if (!runningContextReady(res.runningContext)) {
        if (!silent && !opts._retried && !bridge?.isMock) {
          await new Promise((r) => setTimeout(r, 900));
          if (seq === loadSeq) return reloadFromBridge({ ...opts, _retried: true });
          return;
        }
        if (!silent) {
          loadState.value = 'error';
          loadErrorMsg.value = '缺少有效的运行上下文，无法核对变更，请刷新后重试。';
        }
        return;
      }
      const preserveLocalDraft = silent && unsaved.value;
      diagnosticRaw.value = null;
      if (!preserveLocalDraft) {
        profiles.value = snapshot(result.saved);
      }
      catalogRev.value = res.catalogRev ?? catalogRev.value;
      rulesetRev.value = res.rulesetRev ?? rulesetRev.value;
      savedProfiles.value = result.saved;
      runningProfiles.value = result.running;
      runningContext.value = snapshot(res.runningContext);
      savedRev.value = res.savedRev;
      appliedRev.value = res.appliedRev;
      runtimeState.value = res.runtimeState;
      if (!preserveLocalDraft) {
        bindLoadedServerGlobalAcks(profiles.value, context.value);
      }
      const initLat = bridge.getLatencies?.();
      if (initLat && typeof initLat === 'object' && Object.keys(initLat).length) {
        nodeLatencies.value = { ...initLat };
      }
      if (!silent) {
        undoState.value = null;
        statusBanner.value = null;
        unresolved.value = null;
        editGen.value++;
      } else if (!preserveLocalDraft) {
        editGen.value++;
      }
      loadState.value = 'ok';
      persistBootVNodeCache();
      bridge.onReady?.();
      if (res.partialCatalog && typeof bridge.loadCatalog === 'function') {
        const canReuseFullNodes = Boolean(
          prevFullNodes && prevCatalogRev && res.catalogRev === prevCatalogRev &&
          prevFullNodes.length > nodes.value.length
        );
        if (canReuseFullNodes) {
          const prevAckKeys = captureAckJsKeys(profiles.value, context.value);
          nodes.value = prevFullNodes;
          if (runningContext.value && typeof runningContext.value === 'object') {
            runningContext.value = { ...runningContext.value, nodes: snapshot(prevFullNodes) };
          }
          partialCatalog.value = false;
          catalogReady.value = true;
          rebindAcksAfterCatalogHydration(prevAckKeys);
        } else {
          partialCatalog.value = true;
          catalogReady.value = false;
        }
        catalogPromise = hydrateCatalogInBackground(seq, res.catalogRev);
      } else {
        partialCatalog.value = false;
        catalogReady.value = true;
      }
    } catch (err) {
      if (seq !== loadSeq) return;
      if (!silent && !opts._retried && !bridge?.isMock) {
        await new Promise((r) => setTimeout(r, 900));
        if (seq === loadSeq) return reloadFromBridge({ ...opts, _retried: true });
        return;
      }
      if (!silent) {
        loadState.value = 'error';
        loadErrorMsg.value = `加载配置异常：${err?.message || String(err)}`;
      }
    }
  }

  function snapshotCurrent(tx) {
    return tx.gen === editGen.value && tx.baseRev === savedRev.value && tx.appliedRev === appliedRev.value &&
      tx.contextKey === planContextKey(context.value) && JSON.stringify(tx.profiles) === JSON.stringify(profiles.value);
  }

  function toRequest(tx) {
    const { requestId, baseRev, planId, candidateDigest, profiles: doc, mainNodeId } = tx;
    const req = { requestId, baseRev, planId, candidateDigest, profiles: snapshot(doc) };
    if (mainNodeId) req.mainNodeId = String(mainNodeId);
    return req;
  }

  function showFallbackFeedback(next) {
    if (feedbackTimer) { clearTimeout(feedbackTimer); feedbackTimer = 0; }
    applyFeedback.value = next;
    if (next.open && next.kind === 'toast' && !next.running) {
      feedbackTimer = setTimeout(() => { applyFeedback.value.open = false; }, 3800);
    }
  }

  function tierTitles(tier) {
    if (tier === 0) return { busy: '正在更新配置档案', done: '配置档案已更新' };
    if (tier === 1) return { busy: '正在热更新分流与节点分组', done: '分流与节点分组已热更新' };
    if (tier === 2) return { busy: '正在热更新分流、分组与防火墙', done: '配置已热更新' };
    return { busy: '正在热重载分流与 DNS', done: '分流与 DNS 已热更新' };
  }

  const QUOTA_FIELD_LABELS = {
    maxDevices: '设备卡数量',
    maxKernelCards: '内核设备卡数量',
    maxXrayCards: 'Xray 分流卡数量',
    maxRules: '启用规则总数',
    maxPhysicalRules: '物理规则总数',
    maxTargets: '并发引用出站节点数',
    maxGroups: '虚拟节点数量',
    maxGroupMembers: '单个虚拟节点成员数',
    maxRoundRobinMembers: '负载均衡虚拟节点成员数',
    maxSidecars: '旁路协议节点数（AnyTLS/TUIC/SSR）',
    maxSidecarProcesses: '旁路进程数',
    maxTuic: 'TUIC 旁路节点数',
    maxSsr: 'SSR 旁路节点数',
    maxAnytls: 'AnyTLS 旁路节点数',
    maxListenerFds: '监听端口描述符数',
    dnsGroupsMax: 'DNS 自定义组配额',
  };

  function remainingCardDomId() {
    return isShuntMode.value ? 'remaining_xray' : 'default_kernel';
  }

  function formatNodeRef(nodeId) {
    const id = String(nodeId || '').trim();
    if (!id) return '';
    const found = (nodes.value || []).find((n) => String(n?.id || '') === id) ||
      (displayNodes.value || []).find((n) => String(n?.id || '') === id);
    return found?.name ? `节点 #${id}「${found.name}」` : `节点 #${id}`;
  }

  function describeRuleLocation(rawCardId, rawRuleId = '') {
    const cid = String(rawCardId || '').trim();
    const rid = String(rawRuleId || '').trim();
    const doc = profiles.value || {};
    const groups = Array.isArray(doc.node_groups) ? doc.node_groups : [];
    const matchedGroup = cid ? groups.find((g) => g.id === cid) : null;
    if (matchedGroup || cid.startsWith('grp_')) {
      const gLabel = matchedGroup?.name || cid;
      return {
        isGroup: true,
        cardLabel: `虚拟节点「${gLabel}」`,
        ruleLabel: '',
        where: `虚拟节点「${gLabel}」`,
        locate: null,
      };
    }
    if (!cid || cid === '__main__' || cid === '__group__') {
      if (cid === '__group__' && rid) {
        const g = groups.find((x) => x.id === rid);
        const gLabel = g?.name || rid;
        return {
          isGroup: true,
          cardLabel: `虚拟节点「${gLabel}」`,
          ruleLabel: '',
          where: `虚拟节点「${gLabel}」`,
          locate: null,
        };
      }
      return { isGroup: false, cardLabel: '', ruleLabel: '', where: '', locate: null };
    }
    const isRemaining = cid === 'remaining_xray' || cid === 'remaining' || cid === '__remaining__' || cid === 'default_kernel';
    const devices = Array.isArray(doc.devices) ? doc.devices : [];
    const card = isRemaining ? doc.remaining_xray : devices.find((d) => d.id === cid);
    const cardLabel = isRemaining
      ? (devices.length ? '剩余主机' : '全部主机')
      : (card?.name ? `设备「${card.name}」` : cid);
    const locateCardId = isRemaining ? remainingCardDomId() : (card ? card.id : '');
    let ruleLabel = '';
    let locateRuleId = '';
    if (rid === '__default__') {
      ruleLabel = '兜底默认出口';
      locateRuleId = '__default__';
    } else if (rid) {
      const rules = Array.isArray(card?.rules) ? card.rules : [];
      const rIdx = rules.findIndex((r) => r.id === rid);
      if (rIdx >= 0) {
        const r = rules[rIdx];
        const rName = r?.name || r?.preset_id || rid;
        ruleLabel = `规则 #${rIdx + 1}「${rName}」`;
        locateRuleId = r.id;
      } else {
        ruleLabel = `规则「${rid}」`;
      }
    }
    const where = ruleLabel ? `${cardLabel} · ${ruleLabel}` : cardLabel;
    return {
      isGroup: false,
      cardLabel,
      ruleLabel,
      where,
      locate: locateCardId ? { cardId: locateCardId, ruleId: locateRuleId } : null,
    };
  }

  function findReferencesForNode(nodeId) {
    const id = String(nodeId || '').trim();
    if (!id) return { summary: '', locate: null };
    const doc = profiles.value || {};
    const hits = [];
    const matchTarget = (t) => t && t.kind === 'node' && String(t.node_id || '') === id;
    const scanCard = (cardId, card) => {
      if (!card) return;
      const rules = Array.isArray(card.rules) ? card.rules : [];
      for (const r of rules) {
        if (r && r.enabled !== false && matchTarget(r.target)) {
          const loc = describeRuleLocation(cardId, r.id);
          hits.push({ where: loc.where, locate: loc.locate });
        }
      }
      if (matchTarget(card.default_target)) {
        const loc = describeRuleLocation(cardId, '__default__');
        hits.push({ where: loc.where, locate: loc.locate });
      }
    };
    for (const d of doc.devices || []) {
      if (d && d.enabled !== false && d.mode === 7) scanCard(d.id, d);
    }
    scanCard('remaining_xray', doc.remaining_xray);
    for (const g of doc.node_groups || []) {
      const hasMember = Array.isArray(g?.members) && g.members.some((m) => String(m?.node_id || '') === id);
      const isFallback = String(g?.fallback_target?.node_id || '') === id;
      const isSelected = String(g?.selected_member?.node_id || '') === id;
      if (hasMember || isFallback || isSelected) {
        hits.push({ where: `虚拟节点「${g.name || g.id}」`, locate: null });
      }
    }
    if (!hits.length) return { summary: '', locate: null };
    const summary = hits.length === 1
      ? `引用位置：${hits[0].where}`
      : `引用位置：${hits[0].where} 等 ${hits.length} 处`;
    return { summary, locate: hits.find((h) => h.locate)?.locate || null };
  }

  function describeMissingLocation(err) {
    if (!err || typeof err !== 'object') return '';
    const cid = String(err.cardId || err.deviceId || 'remaining_xray');
    const loc = describeRuleLocation(cid, err.ruleId || '');
    const where = loc.where || '剩余主机';
    const nodeHint = err.nodeId ? `（${formatNodeRef(err.nodeId)}）` : '';
    return `高级分流「${where}」${nodeHint}`;
  }

  const SUMMARY_PLAN_ERROR_CODES = new Set(['routing_unresolved', 'running_blocked']);

  function formatPlanError(err) {
    if (!err) return { text: '配置校验未通过，未应用更改。', locate: null };
    if (typeof err === 'string') return { text: err, locate: null };
    const cid = String(err.cardId || err.deviceId || '');
    const rid = String(err.ruleId || '');
    const loc = cid ? describeRuleLocation(cid, rid) : { isGroup: false, where: '', locate: null };
    const nodeLabel = err.nodeId ? formatNodeRef(err.nodeId) : '';
    const nodeRefs = (!loc.where && err.nodeId) ? findReferencesForNode(err.nodeId) : { summary: '', locate: null };
    const locate = loc.locate || nodeRefs.locate || null;
    const prefix = loc.where ? `【${loc.where}】` : '';
    const refHint = nodeRefs.summary ? `（${nodeRefs.summary}）` : '';

    if (err.code === 'quota_exceeded' && err.field && err.used != null && err.limit != null) {
      const label = QUOTA_FIELD_LABELS[err.field] || err.field;
      return {
        text: `${prefix}${label}超限（已用 ${err.used} / 上限 ${err.limit}）：${err.message || '请精简虚拟节点成员或规则引用后重试。'}`,
        locate,
      };
    }
    if (err.code === 'missing') {
      const where = loc.where || '高级分流';
      const nPart = nodeLabel ? `引用的${nodeLabel} ` : '引用的节点';
      return {
        text: `【${where}】${nPart}已失效（可能已被删除），请重新指定该出口后再保存。`,
        locate,
      };
    }
    if (err.code === 'ambiguous') {
      const where = loc.where || '高级分流';
      const nPart = nodeLabel ? `引用的${nodeLabel} ` : '引用的节点';
      return {
        text: `【${where}】${nPart}存在多个同身份候选，请重新明确选择目标节点后再保存。`,
        locate,
      };
    }
    if (err.code === 'unresolved_preset') {
      const where = loc.where || '高级分流';
      const presetHint = err.field ? `「${err.field}」` : '';
      return {
        text: `【${where}】引用的规则集${presetHint}缺失、重名或内容为空，请更换规则集或检查「定制规则」。`,
        locate,
      };
    }
    if (err.code === 'global_risk') {
      const where = loc.where || '全局引流策略';
      return {
        text: `【${where}】开启了全局引流但尚未确认纯全局风险：${err.message || '请添加国内直连保护或确认纯全局。'}`,
        locate,
      };
    }
    if (err.code === 'group_empty') {
      const gLabel = loc.where || `虚拟节点「${cid}」`;
      return {
        text: `${gLabel}没有可用的成员节点，请编辑该虚拟节点添加有效成员后再保存。`,
        locate: null,
      };
    }
    if (err.code === 'group_fallback_missing') {
      const gLabel = loc.where || `虚拟节点「${cid}」`;
      return {
        text: `${gLabel}指定的兜底备用节点已失效，请编辑该虚拟节点重新选择兜底节点。`,
        locate: null,
      };
    }
    if (err.code === 'main_group_missing') {
      const gLabel = loc.where || (cid ? `虚拟节点「${cid}」` : '主虚拟节点');
      return {
        text: `全局主出口绑定的${gLabel}不存在，请在「账号设置」重新选择主节点。`,
        locate: null,
      };
    }
    if (err.code === 'unsupported' || err.code === 'unsupported_node') {
      const nPart = nodeLabel ? `${nodeLabel}` : '所选节点';
      return {
        text: `${prefix}${nPart}${refHint}不受当前固件能力或协议配置支持：${err.message || '请更换其他节点。'}`,
        locate,
      };
    }
    if (['invalid_chain', 'chain_endpoint', 'chain_same_source', 'chain_same_server', 'chain_host_unverified'].includes(err.code)) {
      const nPart = nodeLabel ? `链式${nodeLabel}` : '链式节点';
      return {
        text: `${prefix}${nPart}${refHint}校验未通过：${err.message || '请检查链式中继与落地配置。'}`,
        locate,
      };
    }
    if (err.code === 'udp_unsupported') {
      const nPart = nodeLabel ? `主${nodeLabel}` : '当前主节点';
      return {
        text: `${prefix}${nPart}不支持已开启的 UDP 转发，请关闭 UDP 代理或更换支持 UDP 的节点。`,
        locate,
      };
    }
    if (err.code === 'sidecar_unavailable') {
      const nPart = nodeLabel || '目标节点';
      const proto = err.field ? `（${err.field}）` : '';
      return {
        text: `${prefix}${nPart}${refHint}所需的旁路协议组件${proto}不可用：${err.message || '请更换节点或安装完整版插件。'}`,
        locate,
      };
    }
    if (err.code === 'slot_exhausted') {
      const quota = (err.used != null && err.limit != null) ? `（已用 ${err.used}/${err.limit}）` : '';
      return {
        text: `${prefix}专属透明代理端口槽位已满${quota}，请暂停或精简部分设备分流卡。`,
        locate,
      };
    }
    if (err.code === 'xt_mac_v4') {
      return {
        text: `${prefix}固件内核缺少 IPv4 MAC 匹配模块（xt_mac），请将该设备改为按 IP 匹配。`,
        locate,
      };
    }
    if (err.code === 'udp_route_unavailable' || err.code === 'udp6_route_unavailable') {
      return {
        text: `${prefix}${err.message || '当前固件缺少所需的 UDP 透明路由支持，请关闭 UDP 代理后重试。'}`,
        locate,
      };
    }
    if (err.code === 'listener_busy') {
      const portHint = err.used ? `（端口 ${err.used}）` : '';
      return {
        text: `透明代理监听端口被占用${portHint}：${err.message || '请检查端口冲突后重试。'}`,
        locate,
      };
    }
    if (err.code === 'main_unavailable') {
      return {
        text: '尚未选择有效主节点，请先在「账号设置」选择主节点后再应用分流配置。',
        locate: null,
      };
    }
    const baseMsg = err.message || '配置校验未通过，未应用更改。';
    const nodeSuffix = (!prefix && nodeLabel) ? `${nodeLabel}${refHint}：` : (prefix && nodeLabel ? `（${nodeLabel}）` : '');
    return {
      text: `${prefix}${nodeSuffix}${baseMsg}`,
      locate,
    };
  }

  function formatPlanErrors(errors) {
    const list = Array.isArray(errors) ? errors.filter(Boolean) : [];
    if (!list.length) return { text: '配置校验未通过，未应用更改。', detail: '', locate: null };
    const concrete = list.filter((e) => !SUMMARY_PLAN_ERROR_CODES.has(e?.code));
    const ordered = concrete.length
      ? [...concrete, ...list.filter((e) => e?.code === 'running_blocked')]
      : list;
    const formatted = [];
    const seen = new Set();
    for (const item of ordered) {
      const res = formatPlanError(item);
      if (res.text && !seen.has(res.text)) {
        seen.add(res.text);
        formatted.push(res);
      }
    }
    if (!formatted.length) return { text: '配置校验未通过，未应用更改。', detail: '', locate: null };
    const primary = formatted[0];
    const rest = formatted.slice(1);
    let detail = '';
    if (rest.length) {
      const shown = rest.slice(0, 4).map((item, i) => `${i + 2}. ${item.text}`);
      if (rest.length > 4) shown.push(`…另有 ${rest.length - 4} 项（共 ${formatted.length} 项校验问题）`);
      detail = `同时检测到其他校验问题：\n${shown.join('\n')}`;
    }
    return {
      text: primary.text,
      detail,
      locate: primary.locate || formatted.find((x) => x.locate)?.locate || null,
    };
  }

  function formatStructureError(issue, fallbackText = '') {
    if (!issue || typeof issue !== 'object') {
      return {
        text: (typeof fallbackText === 'string' && fallbackText.trim())
          ? fallbackText.trim()
          : '配置存在无效字段，请检查后重试。',
        locate: null,
      };
    }
    const path = String(issue.path || '');
    const msg = String(issue.message || '字段无效');
    const doc = profiles.value || {};
    const leaf = path.split('.').pop() || '';
    const fieldLabels = {
      custom_ports: '自定义端口',
      label_snapshot: '节点名称快照',
      name: '名称',
      interval_sec: '探测间隔',
      timeout_ms: '探测超时',
      sampling: '采样窗口',
      max_rtt_ms: '最大延迟',
      tolerance_pct: '最大失败率',
      switch_tolerance_ms: '切换容差',
      switch_cooldown_sec: '切换冷却',
      connectivity: '断网预检 URL',
      url: '健康探活 URL',
      fallback_target: '兜底备用节点',
      selected_member: '默认生效成员',
      outbound_order: '出站排序',
      port: '目标端口',
      ip: '匹配 IP',
      mac: '匹配 MAC',
      custom_domains: '自定义域名',
      custom_ips: '自定义 IP/CIDR',
      protocol: '嗅探协议',
      preset_id: '规则集',
      target: '目标出站',
      default_target: '兜底出站',
      members: '适用设备成员',
    };
    const leafBase = leaf.replace(/\[\d+\]$/, '');
    const fieldHint = fieldLabels[leafBase] ? `「${fieldLabels[leafBase]}」` : (path ? `（${path}）` : '');

    if (issue.group_id || path.startsWith('node_groups')) {
      const grpIdxMatch = /^node_groups\[(\d+)\]/.exec(path);
      const grp = issue.group_id
        ? (doc.node_groups || []).find((g) => g.id === issue.group_id)
        : (grpIdxMatch ? (doc.node_groups || [])[Number(grpIdxMatch[1])] : null);
      const gLabel = grp?.name || issue.group_id || '虚拟节点';
      return { text: `虚拟节点「${gLabel}」${fieldHint}校验失败：${msg}`, locate: null };
    }
    if (path.startsWith('main_target')) {
      return { text: `全局主出口${fieldHint}校验失败：${msg}`, locate: null };
    }
    if (issue.device_id || path.startsWith('devices')) {
      const devIdxMatch = /^devices\[(\d+)\]/.exec(path);
      const ruleIdxMatch = /\.rules\[(\d+)\]/.exec(path);
      const card = issue.device_id
        ? (doc.devices || []).find((d) => d.id === issue.device_id)
        : (devIdxMatch ? (doc.devices || [])[Number(devIdxMatch[1])] : null);
      const cardId = card?.id || issue.device_id || '';
      const ruleObj = issue.rule_id
        ? (card?.rules || []).find((r) => r.id === issue.rule_id)
        : (ruleIdxMatch ? (card?.rules || [])[Number(ruleIdxMatch[1])] : null);
      const ruleId = ruleObj?.id || issue.rule_id || (path.includes('.default_target') ? '__default__' : '');
      const loc = cardId ? describeRuleLocation(cardId, ruleId) : { where: '设备分流', locate: null };
      return {
        text: `高级分流【${loc.where || '设备分流'}】${fieldHint}校验失败：${msg}`,
        locate: loc.locate,
      };
    }
    if (path.startsWith('default_gate') || path.startsWith('remaining_xray')) {
      const ruleIdxMatch = /\.rules\[(\d+)\]/.exec(path);
      const ruleObj = issue.rule_id
        ? (doc.remaining_xray?.rules || []).find((r) => r.id === issue.rule_id)
        : (ruleIdxMatch ? (doc.remaining_xray?.rules || [])[Number(ruleIdxMatch[1])] : null);
      const ruleId = ruleObj?.id || issue.rule_id || (path.includes('.default_target') ? '__default__' : '');
      const loc = describeRuleLocation('remaining_xray', ruleId);
      return {
        text: `高级分流【${loc.where}】${fieldHint}校验失败：${msg}`,
        locate: loc.locate,
      };
    }
    return { text: path ? `配置字段「${path}」校验失败：${msg}` : msg, locate: null };
  }

  function formatStructureErrors(issues, fallbackErrors = []) {
    const list = Array.isArray(issues) ? issues.filter(Boolean) : [];
    if (!list.length) {
      const fb = Array.isArray(fallbackErrors) ? fallbackErrors[0] : fallbackErrors;
      return { text: formatStructureError(null, fb).text, detail: '', locate: null };
    }
    const formatted = [];
    const seen = new Set();
    for (let i = 0; i < list.length; i++) {
      const res = formatStructureError(list[i], Array.isArray(fallbackErrors) ? fallbackErrors[i] : '');
      if (res.text && !seen.has(res.text)) {
        seen.add(res.text);
        formatted.push(res);
      }
    }
    const primary = formatted[0];
    const rest = formatted.slice(1);
    let detail = '';
    if (rest.length) {
      const shown = rest.slice(0, 4).map((item, i) => `${i + 2}. ${item.text}`);
      if (rest.length > 4) shown.push(`…另有 ${rest.length - 4} 项（共 ${formatted.length} 项字段问题）`);
      detail = `同时存在其他字段问题：\n${shown.join('\n')}`;
    }
    return {
      text: primary.text,
      detail,
      locate: primary.locate || formatted.find((x) => x.locate)?.locate || null,
    };
  }

  // Bridge local UI global-ingress acknowledgements (JS preview tokens or prior server SHA-256)
  // to the authoritative SHA-256 risk digest returned by Zig `node-tool shunt-preview`.
  // Only cards the user has explicitly confirmed for this exact snapshot are ever upgraded.
  function adoptAuthoritativeGlobalRisks(tx, plan) {
    if (!plan || plan.ok === true || plan.conflict) return false;
    const errs = Array.isArray(plan.errors) ? plan.errors : [];
    const risks = Array.isArray(plan.risks) ? plan.risks : [];
    if (!errs.length || !risks.length) return false;
    const riskByDevice = new Map();
    for (const r of risks) {
      if (r && typeof r.deviceId === 'string' && r.protected === false && r.acknowledged === false &&
          isServerGlobalDigest(r.digest)) {
        riskByDevice.set(r.deviceId, r.digest);
      }
    }
    if (!riskByDevice.size) return false;
    let upgraded = false;
    const nextAcks = { ...serverGlobalAcks.value };
    const tryUpgrade = (card, gate, liveCard) => {
      if (!card || card.global_ack !== true) return;
      const id = card.id || 'remaining_xray';
      const srvDigest = riskByDevice.get(id);
      if (!srvDigest || card.global_ack_digest === srvDigest) return;
      const ackedForTx = globalAcknowledged(tx.profiles, card, gate, tx.context);
      const ackedBeforeMainSwitch = Boolean(tx.mainNodeId) && liveCard &&
        globalAcknowledged(profiles.value, liveCard, id === 'remaining_xray' ? profiles.value.default_gate : liveCard.gate, context.value);
      if (!ackedForTx && !ackedBeforeMainSwitch) return;
      const jsKey = globalRiskKey(tx.profiles, card, gate, tx.context);
      card.global_ack_digest = srvDigest;
      nextAcks[id] = { jsKey, serverDigest: srvDigest };
      if (liveCard && liveCard.global_ack === true) {
        liveCard.global_ack_digest = srvDigest;
      }
      upgraded = true;
    };
    const liveDevices = profiles.value?.devices || [];
    for (const card of tx.profiles.devices || []) {
      const liveCard = liveDevices.find((d) => d.id === card.id) || null;
      tryUpgrade(card, card.gate, liveCard);
    }
    tryUpgrade(tx.profiles.remaining_xray, tx.profiles.default_gate, profiles.value?.remaining_xray || null);
    if (upgraded) {
      serverGlobalAcks.value = nextAcks;
      tx.context = { ...tx.context, serverGlobalAcks: snapshot(nextAcks) };
    }
    return upgraded;
  }

  async function prepareTransaction(draft = false, opts = {}) {
    if (isReadOnlyBlocked.value || unresolved.value || saving.value) return null;
    if (!catalogReady.value && catalogPromise) await ensureCatalogReady();
    syncFromBridge();
    const struct = validateProfileStructure(profiles.value);
    if (!struct.ok) {
      const summary = formatStructureErrors(struct.issues, struct.errors);
      showBanner('error', summary.text, { sticky: true, detail: summary.detail, locate: summary.locate });
      if (summary.locate?.cardId) emitLocate({ ...summary.locate, silent: true });
      return null;
    }
    const seq = ++previewSeq;
    planning.value = true;
    const mainNodeId = opts.mainNodeId ? String(opts.mainNodeId) : '';
    const txContext = snapshot(context.value);
    if (mainNodeId) {
      const targetNode = (nodes.value || []).find((n) => String(n?.id || '') === mainNodeId) || null;
      if (targetNode) txContext.currentNode = snapshot(targetNode);
    }
    const tx = {
      gen: editGen.value,
      profiles: snapshot(profiles.value),
      contextKey: planContextKey(context.value),
      baseRev: savedRev.value,
      appliedRev: appliedRev.value,
      context: txContext,
      mainNodeId,
    };
    try {
      const makePlanReq = () => (mainNodeId
        ? { baseRev: tx.baseRev, profiles: snapshot(tx.profiles), mainNodeId }
        : { baseRev: tx.baseRev, profiles: snapshot(tx.profiles) });
      let plan = await bridge.planChanges(makePlanReq());
      if (seq !== previewSeq) return null;
      if (!snapshotCurrent(tx)) {
        showBanner('warn', '配置或节点目录已变化，请重新操作。', { sticky: true });
        return null;
      }
      if (plan?.conflict) {
        runtimeState.value = 'conflict';
        showBanner('warn', plan.message || '配置已更新，请重新载入后核对。', { sticky: true });
        return null;
      }
      if (!planMatches(plan, tx)) throw new Error('未收到有效的执行计划，请核对宿主版本。');
      if (adoptAuthoritativeGlobalRisks(tx, plan)) {
        plan = await bridge.planChanges(makePlanReq());
        if (seq !== previewSeq) return null;
        if (!snapshotCurrent(tx)) {
          showBanner('warn', '配置或节点目录已变化，请重新操作。', { sticky: true });
          return null;
        }
        if (plan?.conflict) {
          runtimeState.value = 'conflict';
          showBanner('warn', plan.message || '配置已更新，请重新载入后核对。', { sticky: true });
          return null;
        }
        if (!planMatches(plan, tx)) throw new Error('未收到有效的执行计划，请核对宿主版本。');
      }
      const vnodeDraftAllowed = Boolean(plan.vnodeDraftOnly === true && plan.canSaveDraft === true && (draft || opts.allowVnodeDraftFallback));
      const partialDraftAllowed = Boolean(
        plan.canSaveDraft === true &&
        (plan.partialDraftOnly === true || plan.vnodeDraftOnly === true) &&
        (draft || opts.allowVnodeDraftFallback)
      );
      if ((plan.ok !== true || plan.errors.length) && !(draft && plan.canSaveDraft === true) && !vnodeDraftAllowed && !partialDraftAllowed) {
        const summary = formatPlanErrors(plan.errors);
        showBanner('error', summary.text, { sticky: true, detail: summary.detail, locate: summary.locate });
        if (summary.locate?.cardId) emitLocate({ ...summary.locate, silent: true });
        return null;
      }
      const firstMissing = (plan.errors || []).find((e) => e?.code === 'missing');
      const partialSummary = (partialDraftAllowed && (plan.errors || []).length)
        ? formatPlanErrors(plan.errors)
        : null;
      return {
        requestId: uid('req'),
        gen: tx.gen,
        context: tx.context,
        profiles: tx.profiles,
        baseRev: tx.baseRev,
        appliedRev: tx.appliedRev,
        mainNodeId: tx.mainNodeId,
        candidateDigest: plan.candidateDigest,
        planId: plan.planId,
        tier: plan.tier,
        needsRestart: Boolean(plan.needsRestart || plan.tier === 4),
        vnodeDraftOnly: vnodeDraftAllowed,
        partialDraftOnly: partialDraftAllowed,
        partialSummary,
        vnodeBlockedHint: firstMissing ? describeMissingLocation(firstMissing) : '',
      };
    } catch (err) {
      if (seq === previewSeq) showBanner('error', `校验失败，未提交。 ${err.message || err}`);
      return null;
    } finally {
      if (seq === previewSeq) planning.value = false;
    }
  }

  function isPreparedTx(v) {
    return Boolean(v && typeof v === 'object' && typeof v.requestId === 'string' && v.profiles && typeof v.profiles === 'object');
  }

  async function handleSaveDraft(preTx = null, opts = {}) {
    const tx = isPreparedTx(preTx) ? preTx : await prepareTransaction(true, opts);
    if (!tx) return false;
    saving.value = true;
    try {
      const res = await bridge.saveProfiles(toRequest(tx));
      if (res?.conflict) {
        runtimeState.value = 'conflict';
        showBanner('warn', res.message || '检测到并发编辑冲突，您的本地修改已保留。', { sticky: true });
        return false;
      } else if (res?.ok === true && isRevision(res.savedRev) && res.savedRev > tx.baseRev &&
        (!res.requestId || res.requestId === tx.requestId) &&
        res.baseRev === tx.baseRev && res.candidateDigest === tx.candidateDigest && res.planId === tx.planId) {
        savedRev.value = res.savedRev;
        savedProfiles.value = { ...tx.profiles, rev: res.savedRev };
        profiles.value.rev = res.savedRev;
        if (res.appliedFullSynced === true) {
          if (isRevision(res.appliedRev)) appliedRev.value = res.appliedRev;
          runningProfiles.value = snapshot(savedProfiles.value);
        } else if (res.appliedMainSynced === true) {
          if (isRevision(res.appliedRev)) appliedRev.value = res.appliedRev;
          if (runningProfiles.value) {
            const nextRunning = snapshot(runningProfiles.value);
            const newGroups = snapshot(tx.profiles.node_groups || []);
            const newIds = new Set(newGroups.map((g) => g.id));
            const apRefs = new Set();
            const collectRef = (t) => { if (t?.kind === 'group' && t.group_id) apRefs.add(t.group_id); };
            collectRef(nextRunning.remaining_xray?.default_target);
            (nextRunning.remaining_xray?.rules || []).forEach((r) => collectRef(r?.target));
            (nextRunning.devices || []).forEach((d) => {
              collectRef(d?.default_target);
              (d?.rules || []).forEach((r) => collectRef(r?.target));
            });
            const keptOld = (nextRunning.node_groups || []).filter((g) => apRefs.has(g.id) && !newIds.has(g.id));
            nextRunning.node_groups = [...newGroups, ...keptOld];
            if (tx.profiles.main_target?.kind === 'group') {
              nextRunning.main_target = snapshot(tx.profiles.main_target);
            } else {
              delete nextRunning.main_target;
            }
            if (isRevision(res.appliedRev)) nextRunning.rev = res.appliedRev;
            runningProfiles.value = nextRunning;
          }
        }
        if (runtimeState.value !== 'disabled') runtimeState.value = 'draft_pending';
        if (tx.mainNodeId && runtimeState.value === 'disabled') {
          if (tx.context?.currentNode) currentNode.value = snapshot(tx.context.currentNode);
          bridge?.nodesHost?.syncCurrentMainNode?.(tx.mainNodeId);
          syncNodesHost();
        }
        persistBootVNodeCache();
        if (tx.vnodeDraftOnly || res.vnodeDraftOnly) {
          const hint = tx.vnodeBlockedHint
            ? `${tx.vnodeBlockedHint}引用的节点已失效，请前往「高级分流」重新指定该出口后再启用或应用。`
            : (tx.partialSummary?.text
              ? `${tx.partialSummary.text}，请全部修复后再应用或启用。`
              : '高级分流或其它虚拟节点仍有失效引用，请全部修复后再启用或应用。');
          showBanner('warn', `虚拟节点已保存！提示：${hint}`, {
            sticky: true,
            detail: tx.partialSummary?.detail || '',
            locate: tx.partialSummary?.locate || null,
          });
        } else if (tx.partialDraftOnly || res.partialDraftOnly) {
          const hint = tx.partialSummary?.text || '配置中仍有已失效的节点或虚拟节点引用';
          showBanner('warn', `修改已暂存为草稿！仍有未修复项：${hint}，全部修复后再点「应用」或启用插件。`, {
            sticky: true,
            detail: tx.partialSummary?.detail || '',
            locate: tx.partialSummary?.locate || null,
          });
        } else {
          showBanner('info', editGen.value === tx.gen ? res.message || (res.appliedFullSynced ? '分流与虚拟节点配置已修复并保存，启用插件后将直接生效。' : (res.appliedMainSynced ? '主出口与虚拟节点设置已保存，启用插件后将直接生效。' : '草稿已暂存')) : '已暂存提交前版本，后续编辑尚未保存。');
        }
        return true;
      } else {
        showBanner('error', res?.ok === false && res.message || '未确认草稿保存结果，请核对配置版本。');
        return false;
      }
    } catch (err) {
      showBanner('error', `暂存未确认，已保留本地修改。 ${err.message || err}`);
      return false;
    } finally {
      saving.value = false;
    }
  }

  async function discardDraft() {
    if (isReadOnlyBlocked.value || saving.value || unresolved.value || !draftPending.value) return;
    if (typeof window !== 'undefined' && typeof window.confirm === 'function' && !window.confirm('放弃暂存草稿以及尚未保存的本地修改，恢复当前运行版？')) return;
    const gen = editGen.value;
    const baseRev = savedRev.value;
    saving.value = true;
    try {
      const res = await bridge.discardDraft({ baseRev });
      if (res?.ok !== true || !isRevision(res.savedRev) || res.savedRev <= baseRev || res.savedRev !== res.appliedRev) {
        throw new Error(res?.message || '未确认放弃草稿，请检查修订号。');
      }
      savedRev.value = appliedRev.value = res.savedRev;
      runningProfiles.value.rev = res.savedRev;
      savedProfiles.value = snapshot(runningProfiles.value);
      if (gen === editGen.value) {
        profiles.value = snapshot(runningProfiles.value);
        bindLoadedServerGlobalAcks(profiles.value, context.value);
      }
      profiles.value.rev = res.savedRev;
      undoState.value = null;
      if (runtimeState.value !== 'disabled') runtimeState.value = 'applied';
      persistBootVNodeCache();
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
      if (tx.mainNodeId) {
        if (tx.context?.currentNode) currentNode.value = snapshot(tx.context.currentNode);
        bridge?.nodesHost?.syncCurrentMainNode?.(tx.mainNodeId);
        syncNodesHost();
      }
      profiles.value.rev = res.savedRev;
      runtimeState.value = 'applied';
      bindLoadedServerGlobalAcks(profiles.value, context.value);
      persistBootVNodeCache();
      if (editGen.value === tx.gen) {
        showBanner('success', res.message || '配置已保存并生效', {
          detail: res.tier === 4 ? '已完成受控重启，运行修订 #' + res.appliedRev
            : res.tier > 0 ? '已热重载，运行修订 #' + res.appliedRev : '运行修订 #' + res.appliedRev,
        });
      } else {
        showBanner('warn', '已生效本次提交，应用期间的后续编辑仍待应用。', { sticky: true });
      }
    } else if (res.status === 'conflict') {
      runtimeState.value = 'conflict';
      showBanner('warn', res.message || '检测到并发编辑冲突，您的本地草稿已保留。', { sticky: true, retryable: true });
    } else if (res.status === 'failed_rollback_error') {
      runtimeState.value = 'rollback_failed';
      lastAffectedServices.value = res.affectedServices || [];
      showBanner('error', res.message || '回滚异常，请检查路由器日志。', {
        sticky: true,
        retryable: true,
        detail: lastAffectedServices.value.length ? `受影响服务：${lastAffectedServices.value.join('、')}` : '',
      });
    } else {
      const restored = res.status === 'failed_rolled_back';
      if (isRevision(res.savedRev) && res.savedRev > savedRev.value) {
        savedRev.value = res.savedRev;
        savedProfiles.value = { ...snapshot(tx.profiles), rev: res.savedRev };
        profiles.value.rev = res.savedRev;
      }
      if (isRevision(res.appliedRev)) appliedRev.value = res.appliedRev;
      runtimeState.value = restored ? 'rolled_back' : 'failed';
      showBanner('error', res.message || (restored ? '应用失败，已恢复上一版配置。' : '应用失败，已保留本地修改。'), {
        sticky: true,
        retryable: true,
      });
    }
    return true;
  }

  async function checkApplyStatus() {
    const tx = unresolved.value;
    if (!tx || saving.value) return;
    saving.value = true;
    checkingStatus.value = true;
    const at = nowClockStr();
    try {
      const status = await bridge.getApplyStatus?.(tx.requestId);
      if (status?.done === true) {
        if (acceptReceipt(tx, status.result)) return;
        if (status.result?.ok === false) {
          unresolved.value = null;
          runtimeState.value = status.result.status === 'conflict' ? 'conflict' : 'failed';
          showBanner('error', status.result.message || '原应用请求执行失败，已保留本地草稿。', {
            sticky: true,
            retryable: true,
            detail: `请求 ${tx.requestId} · 查询于 ${at}`,
          });
          return;
        }
        showBanner('warn', '路由器返回了无法核验的回执，请点击「刷新状态」与路由器同步。', {
          sticky: true,
          detail: `请求 ${tx.requestId} · 查询于 ${at}`,
        });
        return;
      }
      if (status?.stage === 'applying') {
        const step = status.stageDetail ? `（${status.stageDetail}）` : '';
        showBanner('warn', `路由器仍在应用配置${step}，请稍候再点「查询结果」，暂勿重复提交。`, {
          sticky: true,
          detail: `请求 ${tx.requestId} · 查询于 ${at}`,
        });
        return;
      }
      if (status?.stage === 'not_found') {
        const reason = status.message || '路由器未找到该应用请求记录。';
        const errNote = tx.lastError ? `（中断原因：${tx.lastError}）` : '';
        showBanner('warn', `${reason}${errNote} 请点击「刷新状态」核对当前运行配置并解锁。`, {
          sticky: true,
          detail: `请求 ${tx.requestId} · 查询于 ${at}`,
        });
        return;
      }
      if (status && status.ok === false) {
        showBanner('warn', `${status.message || '无法核对原请求状态。'} 请点击「刷新状态」核对当前运行配置。`, {
          sticky: true,
          detail: `请求 ${tx.requestId} · 查询于 ${at}`,
        });
        return;
      }
      const errNote = tx.lastError ? `（${tx.lastError}）` : '';
      showBanner('warn', `应用结果仍未确认${errNote}，请稍后再次「查询结果」或点击「刷新状态」，暂勿重复提交。`, {
        sticky: true,
        detail: `请求 ${tx.requestId} · 查询于 ${at}`,
      });
    } catch (err) {
      showBanner('warn', `查询原请求状态失败：${err?.message || err}。可重试「查询结果」或点击「刷新状态」。`, {
        sticky: true,
        detail: `请求 ${tx.requestId} · 查询于 ${at}`,
      });
    } finally {
      saving.value = false;
      checkingStatus.value = false;
    }
  }

  async function syncAfterUnresolved() {
    const tx = unresolved.value;
    if (!tx || saving.value) return;
    saving.value = true;
    syncingStatus.value = true;
    const at = nowClockStr();
    const prevAppliedRev = tx.appliedRev ?? appliedRev.value;
    try {
      const useFast = typeof bridge?.loadCatalog === 'function';
      const res = await bridge.loadProfiles(useFast ? { stage: 'fast', usePrefetch: false } : undefined);
      const parsed = readLoadedProfiles(res);
      if (parsed.error || !runningContextReady(res?.runningContext)) {
        showBanner('error', `刷新路由器状态失败：${parsed.message || '未能取得有效运行上下文'}`, {
          sticky: true,
          detail: `尝试于 ${at}`,
        });
        return;
      }
      unresolved.value = null;
      catalogRev.value = res.catalogRev ?? catalogRev.value;
      rulesetRev.value = res.rulesetRev ?? rulesetRev.value;
      savedProfiles.value = parsed.saved;
      runningProfiles.value = parsed.running;
      runningContext.value = snapshot(res.runningContext);
      savedRev.value = res.savedRev;
      appliedRev.value = res.appliedRev;

      const appliedMatchesTx = res.appliedRev > prevAppliedRev &&
        profileContent(parsed.running) === profileContent(tx.profiles);
      if (appliedMatchesTx) {
        runtimeState.value = res.runtimeState;
        if (editGen.value === tx.gen) {
          profiles.value = snapshot(parsed.saved);
          bindLoadedServerGlobalAcks(profiles.value, context.value);
          showBanner('success', `已与路由器同步：上次提交已生效（运行修订 #${res.appliedRev}）。`, {
            detail: `同步于 ${at}`,
          });
        } else {
          profiles.value.rev = res.savedRev;
          showBanner('warn', `已与路由器同步：上次提交已生效（运行修订 #${res.appliedRev}），您之后的本地修改仍待应用。`, {
            sticky: true,
            detail: `同步于 ${at}`,
          });
        }
      } else if (res.appliedRev > prevAppliedRev) {
        runtimeState.value = 'conflict';
        profiles.value.rev = res.savedRev;
        showBanner('warn', `已与路由器同步：路由器运行配置已变更为修订 #${res.appliedRev}。您的本地草稿已保留，核对后可重新点击「应用」。`, {
          sticky: true,
          retryable: true,
          detail: `同步于 ${at}`,
        });
      } else {
        runtimeState.value = res.runtimeState;
        profiles.value.rev = res.savedRev;
        showBanner('info', `已与路由器同步（当前运行修订 #${res.appliedRev}）：上次提交未生效，您的本地修改已保留，可直接重新点击「应用」。`, {
          sticky: true,
          retryable: true,
          detail: `同步于 ${at}`,
        });
      }
      persistBootVNodeCache();
      if (res.partialCatalog && typeof bridge?.loadCatalog === 'function') {
        catalogPromise = hydrateCatalogInBackground(loadSeq, res.catalogRev);
      }
    } catch (err) {
      showBanner('error', `刷新路由器状态失败：${err?.message || err}`, {
        sticky: true,
        detail: `尝试于 ${at}`,
      });
    } finally {
      saving.value = false;
      syncingStatus.value = false;
    }
  }

  function openEarlyApplyUi(ui, opts = {}) {
    if (!ui || runtimeState.value === 'disabled') return null;
    let plan = livePlan.value;
    const overrideMainId = opts?.mainNodeId ? String(opts.mainNodeId) : '';
    if (overrideMainId) {
      const targetNode = (nodes.value || []).find((n) => String(n?.id || '') === overrideMainId) || null;
      if (targetNode) {
        plan = computeApplyPlan(runningProfiles.value || profiles.value, profiles.value, {
          ...context.value,
          currentNode: targetNode,
          runningMainMode: runningContext.value.mainMode,
          runningProxyIpv6: runningContext.value.proxyIpv6,
          runningNodes: runningContext.value.nodes,
          runningCurrentNode: runningContext.value.currentNode,
          runningPresets: runningContext.value.presets,
          runningCapabilities: runningContext.value.capabilities,
          runningRulesetRev: runningContext.value.rulesetRev,
          runningSlots: runningContext.value.slots,
          runningOccupiedPorts: runningContext.value.occupiedPorts,
        });
      }
    }
    const estTier = Number(plan?.tier ?? 0);
    const estRestart = Boolean(plan?.needsRestart || estTier === 4);
    if (estRestart && ui.openRestartLog) {
      ui.openRestartLog(mainMode.value, '正在核验分流与节点配置（需要受控重启服务）…');
      return 'log';
    }
    if (ui.showHotToast) {
      const t = tierTitles(estTier);
      ui.showHotToast({ running: true, tier: estTier, title: t.busy, step: '正在核验配置并生成变更计划…' });
      return 'toast';
    }
    return null;
  }

  function closeEarlyApplyUi(ui, kind) {
    if (!ui || !kind) return;
    if (kind === 'toast' && ui.hideHotToast) ui.hideHotToast();
    else if (kind === 'log') {
      if (typeof window !== 'undefined' && window.FssUi && typeof window.FssUi.closeLogModal === 'function') {
        window.FssUi.closeLogModal(false);
      } else if (ui.finishRestartLog) {
        ui.finishRestartLog(false, '');
      }
    }
  }

  async function handleDirectApply(preTx = null, earlyUiKind = null) {
    const ui = bridge?.ui;
    const prePrepared = isPreparedTx(preTx);
    const openedEarly = prePrepared ? earlyUiKind : openEarlyApplyUi(ui);
    const tx = prePrepared ? preTx : await prepareTransaction(false);
    if (!tx) {
      closeEarlyApplyUi(ui, openedEarly);
      return false;
    }
    const prevRuntimeState = runtimeState.value;
    const useLogWindow = tx.needsRestart || tx.tier === 4;
    const titles = tierTitles(tx.tier);
    saving.value = true;
    runtimeState.value = 'applying';
    lastAffectedServices.value = [];
    if (useLogWindow) {
      if (openedEarly === 'toast') closeEarlyApplyUi(ui, 'toast');
      if (ui?.openRestartLog) {
        if (openedEarly !== 'log') {
          ui.openRestartLog(mainMode.value, '✓ 校验通过（受控重启），正在提交至路由器执行…');
        } else if (ui.updateRestartLogStage) {
          ui.updateRestartLogStage('正在核验分流与节点配置…\n✓ 校验通过（Tier 4 受控重启），正在提交至路由器执行…');
        }
      } else {
        showFallbackFeedback({ open: true, kind: 'log', running: true, title: '正在受控重启服务', detail: '', lines: ['正在生成并应用运行配置，服务将短时重启…'] });
      }
    } else {
      if (openedEarly === 'log') closeEarlyApplyUi(ui, 'log');
      if (ui?.showHotToast) {
        if (openedEarly !== 'toast') {
          ui.showHotToast({ running: true, tier: tx.tier, title: titles.busy, step: '正在应用候选配置并核验运行状态' });
        } else if (typeof window !== 'undefined' && window.FssUi && typeof window.FssUi.updateHotToastStep === 'function') {
          window.FssUi.updateHotToastStep('正在应用候选配置并核验运行状态');
        }
      } else {
        showFallbackFeedback({ open: true, kind: 'toast', running: true, title: titles.busy, detail: '正在应用候选配置并核验运行状态', lines: [] });
      }
    }
    let applyErr = null;
    let rejectedRes = null;
    try {
      const res = await bridge.applyChanges(toRequest(tx));
      if (acceptReceipt(tx, res)) {
        if (useLogWindow) {
          const note = res.ok ? '' : (res.message || '应用失败，请检查上方日志。');
          if (ui?.finishRestartLog) ui.finishRestartLog(Boolean(res.ok), note);
          else showFallbackFeedback({
            open: true,
            kind: 'log',
            running: false,
            title: res.ok ? '受控重启已完成' : '受控重启未成功',
            detail: note,
            lines: res.ok
              ? ['生成并校验 Xray、防火墙与分流运行配置…', '已重启核心与防火墙并完成连通性核验。', `运行修订 #${res.appliedRev} 已生效。`]
              : ['生成或校验运行配置未通过，已执行回滚。', note || '请检查配置后重试。'],
          });
        } else if (res.ok) {
          const detail = res.tier > 0 ? `Xray 进程保持不变 · 运行修订 #${res.appliedRev}` : `运行修订 #${res.appliedRev}`;
          if (ui?.showHotToast) ui.showHotToast({ running: false, tier: tx.tier, title: titles.done, detail });
          else showFallbackFeedback({ open: true, kind: 'toast', running: false, title: titles.done, detail, lines: [] });
        } else {
          if (ui?.hideHotToast) ui.hideHotToast();
          else applyFeedback.value.open = false;
        }
        return Boolean(res.ok);
      }
      if (res && res.ok === false) rejectedRes = res;
    } catch (err) {
      applyErr = err;
    } finally {
      saving.value = false;
    }
    const closeApplyOverlay = (logNote) => {
      if (useLogWindow) {
        if (ui?.finishRestartLog) ui.finishRestartLog(false, logNote);
        else applyFeedback.value.open = false;
      } else {
        if (ui?.hideHotToast) ui.hideHotToast();
        else applyFeedback.value.open = false;
      }
    };
    if (applyErr?._preAdmission === true) {
      const msg = applyErr.message || '请求未送达路由器，请重试。';
      closeApplyOverlay(`应用未提交：${msg}`);
      runtimeState.value = prevRuntimeState === 'applying'
        ? (draftPending.value ? 'draft_pending' : 'applied')
        : prevRuntimeState;
      showBanner('error', `应用未提交：${msg}`, { sticky: true, retryable: true });
      return false;
    }
    if (rejectedRes) {
      const msg = rejectedRes.message || '应用失败，路由器拒绝了本次请求。';
      closeApplyOverlay(msg);
      runtimeState.value = rejectedRes.status === 'conflict' ? 'conflict' : 'failed';
      showBanner('error', msg, {
        sticky: true,
        retryable: true,
        detail: rejectedRes.status ? `状态：${rejectedRes.status} · 请求 ${tx.requestId}` : `请求 ${tx.requestId}`,
      });
      return false;
    }
    closeApplyOverlay('连接中断或未收到回执，正在查询原请求结果…');
    tx.lastError = applyErr?.message || (rejectedRes ? '' : '连接中断或未收到匹配回执');
    unresolved.value = tx;
    runtimeState.value = 'unknown';
    await checkApplyStatus();
    return runtimeState.value === 'applied' && !unresolved.value;
  }

  async function commitProfilesImmediate(opts = {}) {
    if (unresolved.value) {
      await checkApplyStatus();
      return runtimeState.value === 'applied' && !unresolved.value;
    }
    if (isReadOnlyBlocked.value) {
      showBanner('warn', '当前分流档案处于只读状态，无法保存虚拟节点。');
      return false;
    }
    markDirty();
    const txOpts = { allowVnodeDraftFallback: true };
    if (opts && opts.mainNodeId) txOpts.mainNodeId = String(opts.mainNodeId);
    if (runtimeState.value === 'disabled') {
      return await handleSaveDraft(null, txOpts);
    }
    const ui = bridge?.ui;
    const openedEarly = openEarlyApplyUi(ui, txOpts);
    const tx = await prepareTransaction(false, txOpts);
    if (!tx) {
      closeEarlyApplyUi(ui, openedEarly);
      return false;
    }
    if (tx.vnodeDraftOnly || tx.partialDraftOnly) {
      closeEarlyApplyUi(ui, openedEarly);
      return await handleSaveDraft(tx);
    }
    return await handleDirectApply(tx, openedEarly);
  }

  function triggerEditorApply() {
    if (unresolved.value) return checkApplyStatus();
    if (isReadOnlyBlocked.value) return;
    if (!dirty.value) return showBanner('info', '未检测到配置更改，已跳过重载。');
    if (runtimeState.value === 'disabled') return handleSaveDraft();
    return handleDirectApply();
  }

  async function overrideGroup(groupId, targetTag = '') {
    if (!bridge?.overrideGroup || overridingGroupId.value) return null;
    overridingGroupId.value = groupId;
    try {
      const res = await bridge.overrideGroup(groupId, targetTag);
      if (res?.ok) {
        if (res.observatory) liveObservatory.value = res.observatory;
        if (res.persisted && res.selectedMember) {
          const syncSelected = (doc) => {
            const g = Array.isArray(doc?.node_groups)
              ? doc.node_groups.find((x) => x.id === groupId && x.strategy === 'manual')
              : null;
            if (g) g.selected_member = { ...res.selectedMember };
          };
          syncSelected(profiles.value);
          syncSelected(runningProfiles.value);
          if (typeof res.savedRev === 'number') savedRev.value = res.savedRev;
          if (typeof res.appliedRev === 'number') appliedRev.value = res.appliedRev;
          const lbl = res.selectedMember.label_snapshot || targetTag;
          showBanner('success', `已切换出口：${lbl}（即时生效并已保存）`);
        } else if (res.observatory) {
          showBanner('success', targetTag ? '已临时锁定出口（立即生效，无需重启）' : '已恢复自动优选调度');
        }
        return res;
      } else {
        showBanner('error', res?.message || '操作失败，请确认该分组已应用生效。');
        return res || { ok: false };
      }
    } catch (err) {
      showBanner('error', `切换出口失败：${err?.message || err}`);
      return { ok: false, message: err?.message || String(err) };
    } finally {
      overridingGroupId.value = '';
    }
  }

  async function probeGroups() {
    if (!bridge?.probeGroups || probing.value) return;
    probing.value = true;
    try {
      const res = await bridge.probeGroups();
      if (res?.ok && res.observatory) {
        liveObservatory.value = res.observatory;
        lastProbedAt.value = Date.now();
        showBanner('success', '已完成全组并行探活并更新最新延迟');
      } else {
        showBanner('warn', res?.message || '当前没有已生效的探活分组，请先应用配置。');
      }
    } catch (err) {
      showBanner('error', `立即复测失败：${err?.message || err}`);
    } finally {
      probing.value = false;
    }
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

  let initialLoadPromise = null;
  function attach(onLocate) {
    mountedRefs++;
    if (onLocate) locateHandlers.add(onLocate);
    if (!initialized) {
      initialized = true;
      bridge?.bindEditor?.({
        locate: emitLocate,
        unsaved: () => unsaved.value,
        pending: () => !!(saving.value || planning.value || unresolved.value),
        stats: pushStats,
        latencies: pushLatencies,
        syncNodes: syncNodesHost,
        reload: (opts) => reloadFromBridge(opts),
        getVirtualMainFallbackNodeId: () => {
          const mt = (runtimeState.value === 'disabled' ? savedProfiles.value?.main_target : runningProfiles.value?.main_target) || mainTarget.value;
          if (mt?.kind !== 'group' || !mt.group_id) return '';
          const grp = (nodeGroups.value || []).find((g) => g.id === mt.group_id);
          if (!grp) return '';
          const ev = evaluateGroupMembers(grp, displayNodes.value, { capabilities: capabilities.value, limits: limits.value });
          return String(ev.selectedMember?.nodeId || ev.validMembers?.[0]?.nodeId || '');
        },
        openNodeModal: (id) => (id ? openEditNodeModal(id) : openAddNodeModal()),
        openQrModal: (id) => openQrModal(id),
        openXrayUpdateModal,
        openSubLogModal,
        patchSubLogModal,
        closeSubLogModal,
        openDnsCacheModal,
        openRulesDetailModal,
        bumpPagesRefresh,
        apply: triggerEditorApply,
        preview: triggerEditorApply,
      });
      syncNodesHost();
      initialLoadPromise = reloadFromBridge();
    }
    const detach = () => {
      if (onLocate) locateHandlers.delete(onLocate);
      mountedRefs = Math.max(0, mountedRefs - 1);
      if (mountedRefs === 0) {
        loadSeq++;
        previewSeq++;
        if (unsubBridge) { unsubBridge(); unsubBridge = null; }
        if (bannerTimer) clearTimeout(bannerTimer);
        if (undoTimer) clearTimeout(undoTimer);
        if (feedbackTimer) clearTimeout(feedbackTimer);
        initialized = false;
        initialLoadPromise = null;
      }
    };
    detach.ready = initialLoadPromise || Promise.resolve();
    return detach;
  }

  return {
    bridge,
    skin,
    mainMode,
    ipv6Requested,
    currentNode,
    nodes,
    displayNodes,
    displayCurrentNode,
    nodeLatencies,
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
    bootVNodeCache,
    presetMeta,
    rawTrafficStats,
    statsNorm,
    observatory,
    capabilities,
    limits,
    slots,
    occupiedPorts,
    nodesHostSnapshot,
    accountHostSnapshot,
    nodeEditorState,
    qrModalState,
    hintModalState,
    xrayUpdateModalOpen,
    subLogModalState,
    dnsCacheModalState,
    rulesDetailModalState,
    pagesRefreshTick,
    nodeDisplayIndexMap,
    nodeReferenceMap,
    syncNodesHost,
    openAddNodeModal,
    openEditNodeModal,
    closeNodeEditorModal,
    openQrModal,
    closeQrModal,
    openHintModal,
    closeHintModal,
    openXrayUpdateModal,
    closeXrayUpdateModal,
    openSubLogModal,
    patchSubLogModal,
    closeSubLogModal,
    openDnsCacheModal,
    closeDnsCacheModal,
    openRulesDetailModal,
    closeRulesDetailModal,
    bumpPagesRefresh,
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
    probing,
    lastProbedAt,
    overridingGroupId,
    unresolved,
    lastAffectedServices,
    context,
    isShuntMode,
    usesXray,
    isReadOnlyBlocked,
    diagnostics,
    conflictMap,
    livePlan,
    modifiedCardIds,
    unsaved,
    draftPending,
    dirty,
    headerStatusChip,
    statusBanner,
    undoState,
    applyFeedback,
    attach,
    syncFromBridge,
    ensureCatalogReady,
    reloadFromBridge,
    showBanner,
    pushUndo,
    performUndo,
    setGlobalAck,
    invalidateAcknowledgements,
    markDirty,
    prepareTransaction,
    handleDirectApply,
    handleSaveDraft,
    commitProfilesImmediate,
    discardDraft,
    checkApplyStatus,
    syncAfterUnresolved,
    formatPlanError,
    formatPlanErrors,
    formatStructureError,
    formatStructureErrors,
    triggerEditorApply,
    overrideGroup,
    probeGroups,
    downloadDiagnosticJson,
  };
}

export function useShuntStore(bridge, productionGuard = false) {
  if (!bridge) return createShuntStore(null, productionGuard);
  let store = storeByBridge.get(bridge);
  if (!store) {
    store = createShuntStore(bridge, productionGuard);
    storeByBridge.set(bridge, store);
  }
  return store;
}
