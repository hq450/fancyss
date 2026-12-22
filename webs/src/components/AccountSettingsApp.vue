<script setup>
import { ref, computed, watch, provide, onMounted, onBeforeUnmount } from 'vue';
import FssIcon from './FssIcon.vue';
import HintLabel from './HintLabel.vue';
import NodeProtocolForm from './NodeProtocolForm.vue';
import {
  MAIN_MODE_OPTIONS,
  PROTOCOL_TABS,
  createEmptyNodeForm,
  isProtocolShuntSupported,
  normalizeNodeForEditor,
  protocolFlagToType,
  validateNodeForm,
} from '../shunt/node-form-schema.js';
import { useShuntStore } from '../shared/useShuntStore.js';

const props = defineProps({
  bridge: { type: Object, default: null },
  productionGuard: { type: Boolean, default: false },
});

const store = useShuntStore(props.bridge, props.productionGuard);
const {
  skin,
  nodeGroups,
  mainTarget,
  nodesHostSnapshot,
  accountHostSnapshot,
  nodeDisplayIndexMap,
  syncNodesHost,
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

const selectedNodeId = ref('');
const selectedMode = ref('7');
const form = ref(createEmptyNodeForm('shadowsocks'));
const formDirty = ref(false);
const nodeFilter = ref('');
const errorMsg = ref('');
const applying = ref(false);
let baselineSignature = '';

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

const activeMainGroup = computed(() => {
  if (mainTarget.value?.kind !== 'group') return null;
  return nodeGroups.value.find((g) => g.id === mainTarget.value.group_id) || null;
});

// Grouped node options built from live nodesHostSnapshot (0 extra requests)
const nodeOptionGroups = computed(() => {
  const sections = nodesHostSnapshot.value?.sections || [];
  const q = nodeFilter.value.trim().toLowerCase();
  const out = [];
  for (const sec of sections) {
    const items = (sec.nodes || []).filter((n) => {
      if (!q) return true;
      return `${n.name} ${n.typeLabel} ${sec.label} #${n.id}`.toLowerCase().includes(q);
    });
    if (items.length) out.push({ label: sec.label, items });
  }
  return out;
});

const totalNodeCount = computed(() =>
  (nodesHostSnapshot.value?.sections || []).reduce((acc, s) => acc + (s.nodes?.length || 0), 0)
);

const currentProtocolMeta = computed(() =>
  PROTOCOL_TABS.find((p) => p.flag === form.value.flag) || PROTOCOL_TABS[0]
);

const shuntSupported = computed(() =>
  isProtocolShuntSupported(form.value.flag, form.value.ss_obfs, pkgType.value)
);

const hasTopLevelChange = computed(() =>
  (selectedNodeId.value && selectedNodeId.value !== savedNodeId.value) ||
  (selectedMode.value && selectedMode.value !== savedMode.value)
);

const hasAnyEdit = computed(() => formDirty.value || hasTopLevelChange.value);

function captureSignature() {
  return JSON.stringify(form.value);
}

function hydrateFromHost(force = false) {
  const st = accState.value;
  if (!st) return;
  const hostNodeId = String(st.selectedId || st.runningId || '');
  const hostMode = String(st.mode || st.savedMode || '7');
  if (!force && formDirty.value && hostNodeId === selectedNodeId.value) return;

  selectedNodeId.value = hostNodeId;
  selectedMode.value = hostMode;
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

function onNodeDropdownChange() {
  errorMsg.value = '';
  const nid = String(selectedNodeId.value || '');
  if (!nid) return;
  host.value?.selectAccountNode?.(nid);
  syncNodesHost();
  hydrateFromHost(true);
}

function onModeDropdownChange() {
  errorMsg.value = '';
  host.value?.selectAccountMode?.(String(selectedMode.value || '7'));
}

function onFormDirty() {
  errorMsg.value = '';
  formDirty.value = captureSignature() !== baselineSignature;
}

function resetChanges() {
  if (savedNodeId.value && savedNodeId.value !== selectedNodeId.value) {
    host.value?.selectAccountNode?.(savedNodeId.value);
  }
  if (savedMode.value && savedMode.value !== selectedMode.value) {
    host.value?.selectAccountMode?.(savedMode.value);
  }
  syncNodesHost();
  hydrateFromHost(true);
}

async function handleSaveApply() {
  if (applying.value) return;
  errorMsg.value = '';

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
    baselineSignature = captureSignature();
    formDirty.value = false;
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
</script>

<template>
  <div class="fss-adv-shunt fss-acc-page" :data-fss-skin="skin">
    <!-- Top Header -->
    <header class="fss-topbar">
      <div class="fss-topbar-left">
        <div class="fss-topbar-title">
          <h2 class="fss-title-text">帐号设置</h2>
          <span v-if="totalNodeCount > 0" class="fss-badge fss-badge--proxy">{{ currentProtocolMeta.fullLabel }}</span>
          <span class="fss-status-pill" :class="pluginEnabled ? 'is-direct' : 'is-muted'">
            <span class="fss-status-dot" />
            <span>{{ pluginEnabled ? '服务已开启' : '插件已停用' }}</span>
          </span>
        </div>
        <div class="fss-topbar-meta">
          <span>快捷切换主节点与代理模式，并在下方直接微调当前节点参数</span>
        </div>
      </div>

      <div class="fss-topbar-actions">
        <button type="button" class="fss-btn fss-btn--sm" @click="host?.switchToNodesTab?.()">
          <FssIcon name="list" size="sm" />
          <span>节点管理</span>
        </button>
        <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="openAddNodeModal()">
          <FssIcon name="plus" size="sm" />
          <span>添加节点</span>
        </button>
      </div>
    </header>

    <!-- Node Group Main-Exit Takeover Banner -->
    <div v-if="activeMainGroup" class="fss-acc-grp-banner">
      <div>
        <strong>⚡ 全局主出口已接入节点分组「{{ activeMainGroup.name }}」</strong>
        <span>主节点容灾与优选由节点分组自动接管；若需改回单节点，请前往节点分组调整。</span>
      </div>
      <button type="button" class="fss-btn fss-btn--xs fss-btn--purple" @click="host?.switchToGroupsTab?.()">管理分组</button>
    </div>

    <!-- Empty State -->
    <section v-if="totalNodeCount === 0" class="fss-acc-empty">
      <div class="fss-acc-empty-title">还没有配置任何节点</div>
      <p>点击下方按钮添加一个节点（支持粘贴分享链接自动解析），或前往「更新管理」导入机场订阅。</p>
      <div class="fss-acc-empty-ops">
        <button type="button" class="fss-btn fss-btn--primary" @click="openAddNodeModal()">+ 添加第一个节点</button>
        <button type="button" class="fss-btn" @click="host?.openSubscribeTab?.()">📡 配置机场订阅</button>
      </div>
    </section>

    <template v-else>
      <!-- Core Node & Mode Selection Card -->
      <section class="fss-acc-card">
        <div class="fss-acc-core-grid">
          <div class="fss-acc-field">
            <div class="fss-acc-lbl-row">
              <span class="fss-acc-lbl">当前主节点</span>
              <input
                v-if="totalNodeCount > 12"
                v-model="nodeFilter"
                type="text"
                class="fss-input fss-acc-filter"
                placeholder="快速过滤下拉列表..."
                autocomplete="off"
                data-1p-ignore="true"
                data-lpignore="true"
                aria-label="过滤节点"
              />
            </div>
            <div class="fss-acc-node-row">
              <select v-model="selectedNodeId" class="fss-select fss-acc-node-sel" aria-label="选择当前主节点" @change="onNodeDropdownChange">
                <optgroup v-for="grp in nodeOptionGroups" :key="grp.label" :label="`${grp.label} (${grp.items.length})`">
                  <option v-for="n in grp.items" :key="n.id" :value="n.id">{{ formatNodeOptLabel(n) }}</option>
                </optgroup>
              </select>
              <button
                type="button"
                class="fss-btn fss-btn--xs"
                title="分享链接 / 二维码"
                aria-label="分享二维码"
                @click="handleOpenQr(selectedNodeId)"
              ><FssIcon name="qr" size="xs" /></button>
              <button
                type="button"
                class="fss-btn fss-btn--xs"
                title="在弹窗中编辑（含别名）"
                aria-label="编辑节点"
                @click="openEditNodeModal(selectedNodeId)"
              ><FssIcon name="edit" size="xs" /></button>
            </div>
          </div>

          <div class="fss-acc-field">
            <span class="fss-acc-lbl"><HintLabel text="代理模式" hint-key="mode" /></span>
            <select v-model="selectedMode" class="fss-select" aria-label="选择代理模式" @change="onModeDropdownChange">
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
      </section>

      <!-- Shared Protocol Form Card -->
      <section class="fss-acc-card">
        <div class="fss-acc-card-head">
          <div class="fss-acc-card-title">
            <span class="fss-acc-dot" />
            <strong>{{ form.name || `节点 #${displayIdx(selectedNodeId)}` }}</strong>
            <span class="fss-badge fss-badge--muted fss-mono" :title="`序号 ${displayIdx(selectedNodeId)} (内部 ID #${selectedNodeId})`">#{{ displayIdx(selectedNodeId) }}</span>
            <span v-if="formDirty" class="fss-badge fss-badge--warn">参数已改动</span>
          </div>
        </div>

        <NodeProtocolForm
          :form="form"
          context="account"
          :chain-candidates="chainCandidates"
          :cfg-err="cfgErr"
          :can-update-xray="Boolean(host?.updateXrayBinary)"
          @dirty="onFormDirty"
          @update-xray="host?.updateXrayBinary?.()"
        />
      </section>

      <div v-if="errorMsg" class="fss-acc-err" role="alert">❌ {{ errorMsg }}</div>

      <!-- Sticky Apply Footer -->
      <div class="fss-acc-savebar" :class="{ 'is-dirty': hasAnyEdit }">
        <div class="fss-acc-save-info">
          <template v-if="hasAnyEdit">
            <span>⚠️ 检测到{{ formDirty ? '节点参数' : '主节点/模式' }}已变更，点击右侧按钮保存并应用（支持秒级零重启热切）。</span>
          </template>
          <template v-else>
            <span>当前配置与运行状态一致。</span>
          </template>
        </div>
        <div class="fss-acc-save-ops">
          <button v-if="hasAnyEdit" type="button" class="fss-btn fss-btn--sm" :disabled="applying" @click="resetChanges">
            重置更改
          </button>
          <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" :disabled="applying" @click="handleSaveApply">
            {{ applying ? '正在应用...' : '保存&amp;应用' }}
          </button>
        </div>
      </div>
    </template>
  </div>
</template>

<style scoped>
.fss-acc-page {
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
.fss-topbar-meta { font-size: 11.5px; color: var(--fss-text-3); }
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
  background: var(--fss-surface-2);
  color: var(--fss-text-3);
}
.fss-status-pill.is-direct { border-color: var(--fss-direct-border); background: var(--fss-direct-soft); color: var(--fss-direct-text); }
.fss-status-dot { width: 6px; height: 6px; border-radius: 50%; background: currentColor; }

.fss-acc-grp-banner {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  flex-wrap: wrap;
  padding: 9px 12px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-purple-border);
  background: var(--fss-purple-soft);
  font-size: 12px;
}
.fss-acc-grp-banner > div { display: flex; flex-direction: column; gap: 2px; }
.fss-acc-grp-banner span { font-size: 11.5px; color: var(--fss-text-2); }
.fss-btn--purple { border-color: var(--fss-purple-border); background: var(--fss-surface); color: var(--fss-purple); }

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

.fss-acc-card {
  padding: 12px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  display: flex;
  flex-direction: column;
  gap: 10px;
}
.fss-acc-core-grid {
  display: grid;
  grid-template-columns: 1.6fr 1fr;
  gap: 10px 14px;
  align-items: end;
}
.fss-acc-field { display: flex; flex-direction: column; gap: 5px; min-width: 0; }
.fss-acc-field .fss-select { width: 100%; }
.fss-acc-lbl-row { display: flex; align-items: center; justify-content: space-between; gap: 8px; }
.fss-acc-lbl { font-size: 11.5px; font-weight: 600; color: var(--fss-text-2); }
.fss-acc-filter { height: 24px !important; max-width: 170px; font-size: 11px !important; }
.fss-acc-node-row { display: flex; align-items: center; gap: 5px; min-width: 0; }
.fss-acc-node-sel { flex: 1; min-width: 0; }

.fss-acc-card-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding-bottom: 8px;
  border-bottom: 1px solid var(--fss-border);
}
.fss-acc-card-title { display: flex; align-items: center; gap: 7px; flex-wrap: wrap; font-size: 13px; }
.fss-acc-dot { width: 8px; height: 8px; border-radius: 50%; background: var(--fss-brand); }

.fss-acc-err {
  padding: 8px 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-block-border);
  background: var(--fss-block-soft);
  color: var(--fss-block-text);
  font-size: 12px;
}

.fss-acc-savebar {
  position: sticky;
  bottom: 8px;
  z-index: 30;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  flex-wrap: wrap;
  padding: 9px 12px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border-strong);
  background: var(--fss-modal-bg);
  box-shadow: var(--fss-shadow);
}
.fss-acc-savebar.is-dirty { border-color: var(--fss-warn-border); }
.fss-acc-save-info { font-size: 12px; color: var(--fss-text-2); }
.fss-acc-save-ops { display: inline-flex; align-items: center; gap: 8px; margin-left: auto; }

@container fss-root (max-width: 560px) {
  .fss-acc-core-grid { grid-template-columns: minmax(0, 1fr); }
}
</style>
