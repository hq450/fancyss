// Shared reactive state store bridging AdvancedShuntApp (#tablet_6) and
// NodeGroupsApp (#tablet_2) onto ONE bridge, ONE shunt_profiles.json transaction,
// and ONE live shunt-monitor WebSocket stream.
import { ref, computed } from 'vue';
import {
  DEFAULT_LIMITS,
  computeApplyPlan,
  createDefaultProfiles,
  getMainTarget,
  getNodeGroups,
  globalAcknowledged,
  globalRiskKey,
  hasCnDirectProtection,
  isDeviceActive,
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
  const tailscalePeers = ref([]);
  const presetMeta = ref({});
  const rawTrafficStats = ref({});
  const liveObservatory = ref(null);
  const capabilities = ref(null);
  const limits = ref({ ...DEFAULT_LIMITS });
  const slots = ref();
  const occupiedPorts = ref();
  const legacyFailover = ref(null);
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
  const pendingGroupDraft = ref(null);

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
      if (!map.has(k)) map.set(k, { groups: [], rules: [], isMain: false });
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
    for (const g of doc.node_groups || []) {
      const gLabel = g.name || g.id;
      for (const m of [...(g.members || []), ...(g.pinned_members || []), ...(g.selected_member ? [g.selected_member] : [])]) {
        const e = ensure(resolveId(m));
        if (e) pushUnique(e.groups, gLabel);
      }
      if (g.fallback_mode === 'node' && g.fallback_target) {
        const e = ensure(resolveId(g.fallback_target));
        if (e) pushUnique(e.groups, `${gLabel} (兜底)`);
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
      for (const sec of snap.sections) {
        for (const n of sec.nodes || []) {
          const k = String(n.id || '');
          if (!k) continue;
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

  function openGroupCreatorWithDraft(draft) {
    pendingGroupDraft.value = draft ? snapshot(draft) : null;
    bridge?.nodesHost?.switchToNodesTab?.();
  }

  function consumePendingGroupDraft() {
    const d = pendingGroupDraft.value;
    pendingGroupDraft.value = null;
    return d;
  }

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

  function showBanner(tone, text, opts = {}) {
    statusBanner.value = { tone, text, detail: opts.detail || '', retryable: Boolean(opts.retryable) };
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

  function setGlobalAck(card, gate, enabled) {
    card.global_ack = enabled;
    card.global_ack_digest = enabled ? globalRiskKey(profiles.value, card, gate, context.value) : '';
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
    tailscalePeers.value = bridge.getTailscalePeers?.() || [];
    presetMeta.value = bridge.getPresetMeta?.() || {};
    legacyFailover.value = bridge.getLegacyFailover?.() || null;
    if (loadState.value !== 'ok' || !bridge.bindEditor) {
      rawTrafficStats.value = bridge.getTrafficStats?.() || {};
      if (rawTrafficStats.value?.observatory) liveObservatory.value = rawTrafficStats.value.observatory;
    }
    capabilities.value = bridge.getCapabilities?.() || null;
    limits.value = bridge.getLimits?.() || { ...DEFAULT_LIMITS };
    if (loadState.value === 'ok') invalidateAcknowledgements();
    syncNodesHost();
  }

  async function hydrateCatalogInBackground(seq, expectedCatalogRev) {
    if (typeof bridge?.loadCatalog !== 'function') {
      catalogReady.value = true;
      return;
    }
    try {
      const cat = await bridge.loadCatalog();
      if (seq !== loadSeq) return;
      if (expectedCatalogRev && cat.catalogRev && cat.catalogRev !== expectedCatalogRev) {
        catalogReady.value = true;
        await reloadFromBridge();
        return;
      }
      if (Array.isArray(cat.nodes)) nodes.value = cat.nodes;
      if (Array.isArray(cat.lanDevices)) lanDevices.value = cat.lanDevices;
      if (Array.isArray(cat.tailscalePeers)) tailscalePeers.value = cat.tailscalePeers;
      if (cat.presetMeta && typeof cat.presetMeta === 'object') presetMeta.value = cat.presetMeta;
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

  function pushStats(data) {
    rawTrafficStats.value = data || {};
    if (!probing.value && data && typeof data === 'object' && data.observatory && typeof data.observatory === 'object') {
      liveObservatory.value = data.observatory;
    }
  }

  function pushLatencies(map) {
    if (map && typeof map === 'object') nodeLatencies.value = { ...map };
  }

  function emitLocate(target) {
    for (const fn of locateHandlers) fn(target);
  }

  async function reloadFromBridge() {
    if (saving.value) return;
    const seq = ++loadSeq;
    previewSeq++;
    planning.value = false;
    catalogPromise = null;
    catalogReady.value = true;
    loadState.value = 'loading';
    loadErrorMsg.value = '';
    diagnosticRaw.value = null;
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
      const res = await bridge.loadProfiles(useFast ? { stage: 'fast' } : undefined);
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
      const initLat = bridge.getLatencies?.();
      if (initLat && typeof initLat === 'object' && Object.keys(initLat).length) {
        nodeLatencies.value = { ...initLat };
      }
      undoState.value = null;
      statusBanner.value = null;
      unresolved.value = null;
      editGen.value++;
      loadState.value = 'ok';
      bridge.onReady?.();
      if (res.partialCatalog && typeof bridge.loadCatalog === 'function') {
        catalogReady.value = false;
        catalogPromise = hydrateCatalogInBackground(seq, res.catalogRev);
      }
    } catch (err) {
      if (seq !== loadSeq) return;
      loadState.value = 'error';
      loadErrorMsg.value = `加载配置异常：${err?.message || String(err)}`;
    }
  }

  function snapshotCurrent(tx) {
    return tx.gen === editGen.value && tx.baseRev === savedRev.value && tx.appliedRev === appliedRev.value &&
      tx.contextKey === planContextKey(context.value) && JSON.stringify(tx.profiles) === JSON.stringify(profiles.value);
  }

  function toRequest(tx) {
    const { requestId, baseRev, planId, candidateDigest, profiles: doc } = tx;
    return { requestId, baseRev, planId, candidateDigest, profiles: snapshot(doc) };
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

  function describeMissingLocation(err) {
    if (!err || typeof err !== 'object') return '';
    const cid = String(err.cardId || err.deviceId || '');
    const rid = String(err.ruleId || '');
    const doc = profiles.value || {};
    const isRemaining = !cid || cid === 'remaining_xray' || cid === '__remaining__';
    const card = isRemaining ? doc.remaining_xray : (doc.devices || []).find((d) => d.id === cid);
    const cardLabel = isRemaining ? '其余设备' : (card?.name || cid);
    let ruleLabel = '';
    if (rid === '__default__') {
      ruleLabel = '默认出口';
    } else if (rid) {
      const rule = (card?.rules || []).find((r) => r.id === rid);
      ruleLabel = rule?.name || rule?.preset_id || rid;
    }
    const where = ruleLabel ? `${cardLabel} · ${ruleLabel}` : cardLabel;
    const nodeHint = err.nodeId ? `（节点 #${err.nodeId}）` : '';
    return `高级分流「${where}」${nodeHint}`;
  }

  function formatPlanError(err) {
    if (!err) return '配置校验未通过，未应用更改。';
    if (typeof err === 'string') return err;
    if (err.code === 'quota_exceeded' && err.field && err.used != null && err.limit != null) {
      const label = QUOTA_FIELD_LABELS[err.field] || err.field;
      return `${label}超限（已用 ${err.used} / 上限 ${err.limit}）：${err.message || '请精简虚拟节点成员或规则引用后重试。'}`;
    }
    if (err.code === 'missing') {
      return `${describeMissingLocation(err)}引用的节点已失效（可能已被删除），请先在「高级分流」中重新指定该出口后再保存。`;
    }
    return err.message || '配置校验未通过，未应用更改。';
  }

  async function prepareTransaction(draft = false, opts = {}) {
    if (isReadOnlyBlocked.value || unresolved.value || saving.value) return null;
    if (!catalogReady.value && catalogPromise) await ensureCatalogReady();
    syncFromBridge();
    const struct = validateProfileStructure(profiles.value);
    if (!struct.ok) {
      const first = struct.errors?.[0];
      showBanner('error', first?.message || '配置存在无效字段，请检查后重试。', { sticky: true });
      if (first?.cardId) emitLocate({ cardId: first.cardId, ruleId: first.ruleId || '' });
      return null;
    }
    const seq = ++previewSeq;
    planning.value = true;
    const tx = {
      gen: editGen.value,
      profiles: snapshot(profiles.value),
      contextKey: planContextKey(context.value),
      baseRev: savedRev.value,
      appliedRev: appliedRev.value,
      context: snapshot(context.value),
    };
    try {
      const plan = await bridge.planChanges({ baseRev: tx.baseRev, profiles: snapshot(tx.profiles) });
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
      const vnodeDraftAllowed = Boolean(plan.vnodeDraftOnly === true && plan.canSaveDraft === true && (draft || opts.allowVnodeDraftFallback));
      if ((plan.ok !== true || plan.errors.length) && !(draft && plan.canSaveDraft === true) && !vnodeDraftAllowed) {
        const first = plan.errors?.[0];
        showBanner('error', formatPlanError(first), { sticky: true });
        const locCard = first?.cardId || first?.deviceId || '';
        if (locCard) emitLocate({ cardId: locCard, ruleId: first.ruleId || '' });
        return null;
      }
      const firstMissing = (plan.errors || []).find((e) => e?.code === 'missing');
      return {
        requestId: uid('req'),
        gen: tx.gen,
        context: tx.context,
        profiles: tx.profiles,
        baseRev: tx.baseRev,
        appliedRev: tx.appliedRev,
        candidateDigest: plan.candidateDigest,
        planId: plan.planId,
        tier: plan.tier,
        needsRestart: Boolean(plan.needsRestart || plan.tier === 4),
        vnodeDraftOnly: vnodeDraftAllowed,
        vnodeBlockedHint: firstMissing ? describeMissingLocation(firstMissing) : '',
      };
    } catch (err) {
      if (seq === previewSeq) showBanner('error', `校验失败，未提交。 ${err.message || err}`);
      return null;
    } finally {
      if (seq === previewSeq) planning.value = false;
    }
  }

  async function handleSaveDraft(preTx = null) {
    const tx = preTx || await prepareTransaction(true);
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
        if (tx.vnodeDraftOnly || res.vnodeDraftOnly) {
          const hint = tx.vnodeBlockedHint || '高级分流存在已失效节点';
          showBanner('warn', `虚拟节点已保存！提示：${hint}引用的节点已失效，请前往「高级分流」重新指定该出口后再启用或应用。`, { sticky: true });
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
    try {
      const status = await bridge.getApplyStatus?.(tx.requestId);
      if (status?.done === true && acceptReceipt(tx, status.result)) return;
    } catch {
      // ignore
    } finally {
      saving.value = false;
    }
    showBanner('warn', '应用结果仍未确认，请查询原请求状态，暂勿重复提交。', { sticky: true, detail: tx.requestId });
  }

  async function handleDirectApply(preTx = null) {
    const tx = preTx || await prepareTransaction(false);
    if (!tx) return false;
    const ui = bridge?.ui;
    const useLogWindow = tx.needsRestart || tx.tier === 4;
    const titles = tierTitles(tx.tier);
    saving.value = true;
    runtimeState.value = 'applying';
    lastAffectedServices.value = [];
    if (useLogWindow) {
      if (ui?.openRestartLog) ui.openRestartLog(mainMode.value);
      else showFallbackFeedback({ open: true, kind: 'log', running: true, title: '正在受控重启服务', detail: '', lines: ['正在生成并应用运行配置，服务将短时重启…'] });
    } else {
      if (ui?.showHotToast) ui.showHotToast({ running: true, tier: tx.tier, title: titles.busy, step: '正在应用候选配置并核验运行状态' });
      else showFallbackFeedback({ open: true, kind: 'toast', running: true, title: titles.busy, detail: '正在应用候选配置并核验运行状态', lines: [] });
    }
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
    } catch {
      // fall through to unresolved check
    } finally {
      saving.value = false;
    }
    if (useLogWindow) {
      if (ui?.finishRestartLog) ui.finishRestartLog(false, '连接中断或未收到回执，正在查询原请求结果…');
      else applyFeedback.value.open = false;
    } else {
      if (ui?.hideHotToast) ui.hideHotToast();
      else applyFeedback.value.open = false;
    }
    unresolved.value = tx;
    runtimeState.value = 'unknown';
    await checkApplyStatus();
    return runtimeState.value === 'applied' && !unresolved.value;
  }

  async function commitProfilesImmediate() {
    if (unresolved.value) {
      await checkApplyStatus();
      return runtimeState.value === 'applied' && !unresolved.value;
    }
    if (isReadOnlyBlocked.value) {
      showBanner('warn', '当前分流档案处于只读状态，无法保存虚拟节点。');
      return false;
    }
    markDirty();
    if (runtimeState.value === 'disabled') {
      return await handleSaveDraft();
    }
    const tx = await prepareTransaction(false, { allowVnodeDraftFallback: true });
    if (!tx) return false;
    if (tx.vnodeDraftOnly) {
      return await handleSaveDraft(tx);
    }
    return await handleDirectApply(tx);
  }

  function triggerEditorApply() {
    if (unresolved.value) return checkApplyStatus();
    if (isReadOnlyBlocked.value) return;
    if (!dirty.value) return showBanner('info', '未检测到配置更改，已跳过重载。');
    if (runtimeState.value === 'disabled') return handleSaveDraft();
    return handleDirectApply();
  }

  async function overrideGroup(groupId, targetTag = '') {
    if (!bridge?.overrideGroup || overridingGroupId.value) return;
    overridingGroupId.value = groupId;
    try {
      const res = await bridge.overrideGroup(groupId, targetTag);
      if (res?.ok && res.observatory) {
        liveObservatory.value = res.observatory;
        showBanner('success', targetTag ? '已临时锁定出口（立即生效，无需重启）' : '已恢复自动优选调度');
      } else {
        showBanner('error', res?.message || '操作失败，请确认该分组已应用生效。');
      }
    } catch (err) {
      showBanner('error', `临时锁定失败：${err?.message || err}`);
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
    tailscalePeers,
    presetMeta,
    rawTrafficStats,
    statsNorm,
    observatory,
    capabilities,
    limits,
    slots,
    occupiedPorts,
    legacyFailover,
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
    pendingGroupDraft,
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
    openGroupCreatorWithDraft,
    consumePendingGroupDraft,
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
