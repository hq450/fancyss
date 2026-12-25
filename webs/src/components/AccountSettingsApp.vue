<script setup>
import { ref, computed, watch, provide, onMounted, onBeforeUnmount } from 'vue';
import FssIcon from './FssIcon.vue';
import HintLabel from './HintLabel.vue';
import NodeProtocolForm from './NodeProtocolForm.vue';
import GroupEditorModal from './GroupEditorModal.vue';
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
  evaluateGroupMembers,
  formatLatency,
  getGroupStrategyInfo,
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
  statusBanner,
  nodeGroups,
  mainTarget,
  observatory,
  catalogReady,
  saving,
  probing,
  overridingGroupId,
  nodesHostSnapshot,
  accountHostSnapshot,
  nodeDisplayIndexMap,
  syncNodesHost,
  ensureCatalogReady,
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
let baselineSignature = '';
let userPickedExitLocally = false;

let detach = null;
onMounted(() => {
  detach = store.attach();
  syncNodesHost();
  hydrateFromHost(true);
});
onBeforeUnmount(() => {
  if (detach) detach();
});

const accState = computed(() => accountHostSnapshot.value || null);
const pkgType = computed(() => String(accState.value?.pkgType || 'full').toLowerCase());
const pluginEnabled = computed(() => Boolean(accState.value?.enabled));
const savedNodeId = computed(() => String(accState.value?.runningId || ''));
const savedMode = computed(() => String(accState.value?.savedMode || '7'));
const chainCandidates = computed(() => accState.value?.chainCandidates || { relays: [], landings: [] });
const cfgErr = computed(() => accState.value?.cfgErr || null);

const committedMainTarget = computed(() => {
  if (runtimeState.value === 'disabled') {
    return savedProfiles.value?.main_target || null;
  }
  return runningProfiles.value ? (runningProfiles.value.main_target || null) : (mainTarget.value || null);
});

const activeMainGroup = computed(() => {
  if (committedMainTarget.value?.kind !== 'group') return null;
  return nodeGroups.value.find((g) => g.id === committedMainTarget.value.group_id) || null;
});

const savedExitKey = computed(() =>
  activeMainGroup.value ? `${VNODE_PREFIX}${activeMainGroup.value.id}` : savedNodeId.value
);

const evaluatedVirtualNodes = computed(() => {
  const obsMap = observatory.value.byTag;
  const balMap = observatory.value.balancers;
  return (nodeGroups.value || []).map((group) => {
    const evalRes = evaluateGroupMembers(group, displayNodes.value, {
      capabilities: capabilities.value,
      limits: limits.value,
    });
    const strategy = getGroupStrategyInfo(group.strategy);
    const isManual = group.strategy === 'manual';
    const balTag = `bal_${group.id}`;
    const balInfo = !isManual ? (balMap[balTag] || null) : null;
    const overrideTag = balInfo?.override_target || '';
    const principleTags = Array.isArray(balInfo?.principle_targets) ? balInfo.principle_targets : [];
    const firstLivePrinciple = group.strategy === 'round_robin'
      ? (principleTags.find((t) => { const o = obsMap.get(t); return !o || o.alive !== false; }) || principleTags[0] || '')
      : (principleTags[0] || '');
    const activeTag = isManual
      ? (evalRes.selectedMember?.tag || '')
      : (overrideTag || firstLivePrinciple);

    const memberRows = evalRes.validMembers.map((m) => {
      const obs = m.tag ? obsMap.get(m.tag) : null;
      const isOverride = Boolean(!isManual && m.tag && overrideTag && overrideTag === m.tag);
      const isAliveInObs = !obs || obs.alive !== false;
      const isActive = isManual
        ? Boolean(evalRes.selectedMember && evalRes.selectedMember.nodeId === m.nodeId)
        : Boolean(
            m.tag && (
              isOverride ||
              (!overrideTag && principleTags.includes(m.tag) && (group.strategy !== 'round_robin' || isAliveInObs))
            )
          );
      const rttRaw = obs ? (obs.alive ? String(obs.delay_ms) : 'failed') : (m.node?.latency || '');
      return {
        ...m,
        obs,
        isOverride,
        isActive,
        lat: formatLatency(rttRaw),
      };
    });

    const activeMember = activeTag ? (memberRows.find((m) => m.tag === activeTag) || null) : null;
    const activeInRuntime = Boolean(balInfo) && !isManual;
    return {
      group,
      strategy,
      isManual,
      evalRes,
      memberRows,
      overrideTag,
      activeMember,
      activeInRuntime,
    };
  });
});

const enabledVirtualNodes = computed(() =>
  evaluatedVirtualNodes.value.filter((item) => item.evalRes.validMembers.length > 0)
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
const isBootHydrating = computed(() =>
  Boolean(props.productionGuard && !shellState.ready && totalNodeCount.value === 0)
);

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

const hasAnyEdit = computed(() => (!isVirtualSelected.value && formDirty.value) || hasTopLevelChange.value);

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
  () => activeMainGroup.value?.id || '',
  (gid) => {
    if (userPickedExitLocally) return;
    selectedExitKey.value = gid ? `${VNODE_PREFIX}${gid}` : (selectedNodeId.value || savedNodeId.value);
  }
);

function onExitDropdownChange() {
  errorMsg.value = '';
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
  if (!selectedVNodeItem.value) return;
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
  const ok = await commitProfilesImmediate();
  if (ok === false) {
    profiles.value.node_groups = prevGroups;
    restoreMainTarget(prevMain);
    errorMsg.value = statusBanner.value?.text || '保存虚拟节点配置失败，请检查配置。';
  }
}

async function selectManualVNodeMember(item, member) {
  if (!item || !member || !item.isManual || saving.value) return;
  if (item.evalRes.selectedMember?.nodeId === member.nodeId) return;
  const prevSelected = item.group.selected_member
    ? JSON.parse(JSON.stringify(item.group.selected_member))
    : null;
  item.group.selected_member = {
    node_id: String(member.nodeId),
    identity: String(member.identity || ''),
    label_snapshot: String(member.label || ''),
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

  // Case 1: Selected main exit is a Virtual Node
  if (isVirtualSelected.value) {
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
      const modeChanged = selectedMode.value !== savedMode.value;
      if (targetChanged) {
        const prevMain = profiles.value.main_target
          ? JSON.parse(JSON.stringify(profiles.value.main_target))
          : null;
        profiles.value.main_target = {
          kind: 'group',
          group_id: vItem.group.id,
          label_snapshot: vItem.group.name || vItem.group.id,
        };
        const ok = await commitProfilesImmediate();
        if (ok === false) {
          restoreMainTarget(prevMain);
          errorMsg.value = statusBanner.value?.text || '应用虚拟节点主出口失败，请检查配置。';
          return;
        }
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
      } else if (!targetChanged && !modeChanged) {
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
    // If previously bound to a Virtual Node, clear main_target first so real node takes over cleanly
    const wasVirtual =
      committedMainTarget.value?.kind === 'group' ||
      runningProfiles.value?.main_target?.kind === 'group' ||
      profiles.value.main_target?.kind === 'group';
    if (wasVirtual) {
      const prevMain = profiles.value.main_target
        ? JSON.parse(JSON.stringify(profiles.value.main_target))
        : null;
      delete profiles.value.main_target;
      const cleared = await commitProfilesImmediate();
      if (cleared === false) {
        restoreMainTarget(prevMain);
        errorMsg.value = statusBanner.value?.text || '解除虚拟节点主出口失败，请检查配置。';
        return;
      }
    }

    const needHostSave =
      !wasVirtual ||
      formDirty.value ||
      selectedNodeId.value !== savedNodeId.value ||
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
        normalizedHy2: check.normalizedHy2 || null,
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
  const idx = displayIdx(n.id);
  const lat = n.latency && /^\d+$/.test(String(n.latency)) ? ` · ${n.latency}ms` : '';
  return `${idx}. 【${n.typeLabel || '节点'}】${n.name}${lat}`;
}

function formatVNodeOptLabel(item) {
  return `⚡ 【虚拟节点】${item.group.name} · ${item.strategy.label} (${item.evalRes.validMembers.length}节点)`;
}
</script>

<template>
  <div class="fss-adv-shunt fss-acc-page" :data-fss-skin="skin">
    <div v-if="statusBanner" class="fss-banner" :class="`is-${statusBanner.tone}`" role="status">
      <span>{{ statusBanner.text }}</span>
      <button type="button" class="fss-icon-btn" aria-label="关闭提示" @click="store.statusBanner.value = null">×</button>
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
            <template v-else>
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

      <!-- Virtual Node Summary & Live Member Panel (when a Virtual Node is selected) -->
      <template v-if="isVirtualSelected && selectedVNodeItem">
        <div class="fss-kv-band fss-acc-vnode-band">
          <div class="fss-kv-band-left">
            <HintLabel text="虚拟节点出站概览" hint-key="virtual_node_intro" />
          </div>
          <div class="fss-kv-band-right">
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
            <button type="button" class="fss-btn fss-btn--xs" @click="openEditVirtualNode">
              <FssIcon name="edit" size="xs" />
              <span>编辑策略/成员</span>
            </button>
          </div>
        </div>

        <div class="fss-kv-row">
          <div class="fss-kv-key">
            <HintLabel
              text="调度策略"
              :hint-key="`vnode_strategy_${selectedVNodeItem.group.strategy}`"
              :title="`查看「${selectedVNodeItem.strategy.label}」策略详细说明`"
            />
          </div>
          <div class="fss-kv-val">
            <div class="fss-acc-vnode-meta">
              <span class="fss-badge fss-badge--purple">{{ selectedVNodeItem.strategy.label }}</span>
              <span class="fss-badge fss-badge--muted">
                {{ selectedVNodeItem.group.source_mode === 'dynamic' ? '动态正则筛选' : '手动固定列表' }}
              </span>
              <span class="fss-acc-vnode-desc">{{ selectedVNodeItem.strategy.desc }}</span>
            </div>
          </div>
        </div>

        <div class="fss-kv-row">
          <div class="fss-kv-key">{{ selectedVNodeItem.isManual ? '当前指定出口' : '当前活跃成员' }}</div>
          <div class="fss-kv-val">
            <div class="fss-acc-vnode-meta">
              <span v-if="selectedVNodeItem.activeMember" class="fss-badge fss-badge--direct">
                ● {{ selectedVNodeItem.activeMember.label }}
                <template v-if="selectedVNodeItem.activeMember.lat.text && selectedVNodeItem.activeMember.lat.level !== 'na'">
                  · {{ selectedVNodeItem.activeMember.lat.text }}
                </template>
              </span>
              <span v-else class="fss-badge fss-badge--muted">待应用生效</span>
              <button
                v-if="selectedVNodeItem.overrideTag"
                type="button"
                class="fss-btn fss-btn--xs"
                :disabled="overridingGroupId === selectedVNodeItem.group.id"
                @click="overrideGroup(selectedVNodeItem.group.id, '')"
              >
                <FssIcon name="unlock" size="xs" />
                <span>恢复自动调度</span>
              </button>
            </div>
          </div>
        </div>

        <div class="fss-kv-row">
          <div class="fss-kv-key">
            <HintLabel
              :text="`成员节点（${selectedVNodeItem.memberRows.length}）`"
              hint-key="node_group_strategy"
              title="查看成员颜色含义与全部调度策略对比"
            />
          </div>
          <div class="fss-kv-val">
            <div class="fss-acc-vnode-members">
              <div
                v-for="(m, idx) in selectedVNodeItem.memberRows"
                :key="m.nodeId"
                class="fss-acc-vm-row"
                :class="{ 'is-active': m.isActive, 'is-clickable': selectedVNodeItem.isManual }"
                @click="selectedVNodeItem.isManual && selectManualVNodeMember(selectedVNodeItem, m)"
              >
                <span class="fss-acc-vm-idx fss-mono">#{{ idx + 1 }}</span>
                <span class="fss-acc-vm-name" :title="m.label">{{ m.label }}</span>
                <span v-if="m.isActive" class="fss-badge fss-badge--direct fss-acc-vm-tag">
                  {{ selectedVNodeItem.isManual ? '已选中' : (m.isOverride ? '已锁定' : '生效中') }}
                </span>
                <span
                  class="fss-acc-vm-lat fss-mono"
                  :class="[`is-${m.lat.level}`, { 'is-probing': probing && !selectedVNodeItem.isManual }]"
                >{{ m.lat.text || '--' }}</span>
                <button
                  v-if="selectedVNodeItem.isManual && !m.isActive"
                  type="button"
                  class="fss-btn fss-btn--xs"
                  :disabled="saving"
                  @click.stop="selectManualVNodeMember(selectedVNodeItem, m)"
                >切换</button>
                <button
                  v-else-if="!selectedVNodeItem.isManual && selectedVNodeItem.activeInRuntime"
                  type="button"
                  class="fss-btn fss-btn--xs"
                  :disabled="overridingGroupId === selectedVNodeItem.group.id"
                  @click.stop="overrideGroup(selectedVNodeItem.group.id, m.isOverride ? '' : m.tag)"
                >{{ m.isOverride ? '解锁' : '锁定' }}</button>
              </div>
            </div>
          </div>
        </div>
      </template>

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
            <span>⚠️ 检测到{{ isVirtualSelected ? '主出口 / 模式' : (formDirty ? '节点参数' : '主节点/模式') }}已变更，点击右侧按钮保存并应用。</span>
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
      :nodes="displayNodes"
      :capabilities="capabilities"
      :limits="limits"
      :saving="saving"
      @close="groupModal.open = false"
      @save="handleSaveVirtualNode"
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
.fss-acc-vnode-meta {
  display: flex;
  align-items: center;
  gap: 6px;
  flex-wrap: wrap;
}
.fss-acc-vnode-desc {
  font-size: 11.5px;
  color: var(--fss-text-2);
}
.fss-acc-vnode-members {
  display: flex;
  flex-direction: column;
  gap: 5px;
  width: 100%;
  max-height: 260px;
  overflow-y: auto;
}
.fss-acc-vm-row {
  display: flex;
  align-items: center;
  gap: 7px;
  padding: 6px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  font-size: 12px;
}
.fss-acc-vm-row.is-clickable { cursor: pointer; }
.fss-acc-vm-row.is-clickable:hover { border-color: var(--fss-purple-border); background: var(--fss-purple-soft); }
.fss-acc-vm-row.is-active {
  border-color: var(--fss-direct-border);
  background: var(--fss-direct-soft);
}
.fss-acc-vm-idx { font-size: 11px; color: var(--fss-text-3); min-width: 24px; flex: none; }
.fss-acc-vm-name { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-weight: 500; }
.fss-acc-vm-tag { flex: none; }
.fss-acc-vm-lat { font-size: 11.5px; min-width: 44px; text-align: right; flex: none; }
.fss-acc-vm-lat.is-fast { color: var(--fss-direct-text); }
.fss-acc-vm-lat.is-good { color: var(--fss-proxy-text); }
.fss-acc-vm-lat.is-mid { color: var(--fss-warn-text); }
.fss-acc-vm-lat.is-bad { color: var(--fss-block-text); }
.fss-acc-vm-lat.is-na { color: var(--fss-text-3); }
.fss-acc-vm-lat.is-probing { color: var(--fss-text-3) !important; opacity: 0.45; }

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
