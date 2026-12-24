<script setup>
import { ref, computed, watch, provide, onMounted, onBeforeUnmount } from 'vue';
import FssIcon from './FssIcon.vue';
import HintLabel from './HintLabel.vue';
import NodeProtocolForm from './NodeProtocolForm.vue';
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

const recommendAirportUrl = computed(() => {
  if (!shellState.notices?.enabled) return '';
  return String(shellState.notices?.adsUrl1 || '').trim();
});
const recommendAirportDesc = computed(() => String(shellState.notices?.adsDes1 || '').trim());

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

    <!-- Unified Single Account + Protocol Settings Card (Scheme B: Left-aligned, Hairline V-Line, Subtle Dark Left Tint, Brand Section Bands) -->
    <section v-else class="fss-kv-card fss-acc-card">
      <div class="fss-kv-band">
        <div class="fss-kv-band-left">
          <span>主节点与代理模式</span>
          <span class="fss-badge fss-badge--proxy">{{ currentProtocolMeta.fullLabel }}</span>
          <span class="fss-badge fss-badge--muted fss-mono" :title="`序号 ${displayIdx(selectedNodeId)} (内部 ID #${selectedNodeId})`">#{{ displayIdx(selectedNodeId) }}</span>
          <span v-if="formDirty" class="fss-badge fss-badge--warn">参数已改动</span>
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
              v-model="selectedNodeId"
              class="fss-select fss-ctrl-auto fss-acc-node-sel"
              aria-label="选择当前主节点"
              @change="onNodeDropdownChange"
            >
              <optgroup v-for="grp in nodeOptionGroups" :key="grp.label" :label="`${grp.label} (${grp.items.length})`">
                <option v-for="n in grp.items" :key="n.id" :value="n.id">{{ formatNodeOptLabel(n) }}</option>
              </optgroup>
            </select>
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

      <!-- Shared 11-Protocol Parameter Form (seamlessly shares vertical key-value rail) -->
      <NodeProtocolForm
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
      </footer>
    </section>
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
