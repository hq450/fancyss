<script setup>
import { ref, computed, inject, watch } from 'vue';
import {
  MODE_LABELS,
  buildGroupedNodeOptions,
  evaluateGroupMembers,
  exportPolicyTemplate,
  fixedNodeProblem,
  formatPhysicalNodeOptionLabel,
  formatVirtualNodeOptionLabel,
  instantiatePolicyTemplate,
  parsePolicyTemplate,
  resolveMainTargetInfo,
  shuntNodeProblem,
} from '../shunt/schema.js';
import DevicePoolPicker from './DevicePoolPicker.vue';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';

const props = defineProps({
  open: { type: Boolean, default: false },
  mode: { type: String, default: 'export' }, // 'export' | 'import'
  card: { type: Object, default: null },
  nodes: { type: Array, default: () => [] },
  nodeSections: { type: Array, default: () => [] },
  nodeGroups: { type: Array, default: () => [] },
  mainTarget: { type: Object, default: null },
  currentNode: { type: Object, default: null },
  presets: { type: Array, default: () => [] },
  lanDevices: { type: Array, default: () => [] },
  lanDevicesLoading: { type: Boolean, default: false },
  tailscalePeers: { type: Array, default: () => [] },
  tailscalePeersLoaded: { type: Boolean, default: true },
  tailscalePeersLoading: { type: Boolean, default: false },
  otherDevices: { type: Array, default: () => [] },
  proxyIpv6: { type: Boolean, default: false },
});

const emit = defineEmits(['close', 'import-card', 'refresh-lan', 'refresh-tailscale']);

const modalRef = ref(null);
useModalA11y(() => props.open, modalRef, () => emit('close'));

const mainInfo = computed(() =>
  resolveMainTargetInfo(props.mainTarget, props.nodes, props.currentNode, props.nodeGroups)
);

const copied = ref(false);
const importStep = ref(1);
const { modalStyle } = usePluginModalPosition(() => props.open, modalRef, {
  fallbackWidth: 620,
  matchViewportWidth: false,
  verticalAnchor: 'center',
  maxHeightRatio: 0.88,
  fixedHeight: 580,
  watchSources: () => `${props.mode}:${importStep.value}`,
});
const displayIndexMap = inject('fssDisplayIndexMap', null);
const groupedNodeOptions = computed(() => buildGroupedNodeOptions(props.nodes, props.nodeSections));
const fallbackIndexMap = computed(() => {
  const m = new Map();
  let seq = 0;
  for (const grp of groupedNodeOptions.value) {
    for (const n of grp.nodes || []) {
      const id = String(n.id || '');
      if (id && !m.has(id)) m.set(id, ++seq);
    }
  }
  return m;
});
function displayIdx(id) {
  const key = String(id || '');
  return displayIndexMap?.value?.get?.(key) || fallbackIndexMap.value.get(key) || key;
}
const virtualNodeOptions = computed(() =>
  (props.nodeGroups || []).map((g, idx) => {
    const cnt = props.nodes?.length
      ? evaluateGroupMembers(g, props.nodes).validMembers.length
      : (Array.isArray(g.members) ? g.members.length : 0);
    return {
      group: g,
      label: formatVirtualNodeOptionLabel(g, idx + 1, cnt),
    };
  })
);
const rawInput = ref('');
const parseError = ref('');
const parsedTemplate = ref(null);
const importName = ref('');
const slotBindings = ref({});
const importMembers = ref([]);

const exportedObj = computed(() => {
  if (!props.open || props.mode !== 'export' || !props.card) return null;
  return exportPolicyTemplate(props.card, props.nodes, props.presets);
});
const exportedJson = computed(() => (exportedObj.value ? JSON.stringify(exportedObj.value, null, 2) : ''));

const missingCustomPresets = computed(() => {
  if (!parsedTemplate.value?.required_custom_presets?.length) return [];
  const existing = new Set((props.presets || []).map((p) => p.id));
  return parsedTemplate.value.required_custom_presets.filter((id) => !existing.has(id));
});

watch(
  () => [props.open, props.mode, props.card],
  () => {
    if (!props.open) return;
    copied.value = false;
    importStep.value = 1;
    rawInput.value = '';
    parseError.value = '';
    parsedTemplate.value = null;
    importName.value = '';
    slotBindings.value = {};
    importMembers.value = [];
  },
  { immediate: true }
);

async function copyJson() {
  try {
    await navigator.clipboard?.writeText(exportedJson.value);
    copied.value = true;
    setTimeout(() => { copied.value = false; }, 1800);
  } catch {
    copied.value = false;
  }
}

function downloadJson() {
  const name = (exportedObj.value?.strategy?.name || 'fancyss-template').replace(/[^\w\u4e00-\u9fa5-]+/g, '_');
  const blob = new Blob([exportedJson.value], { type: 'application/json' });
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = `${name}.fancyss-template.json`;
  a.click();
  URL.revokeObjectURL(url);
}

function onFileUpload(event) {
  const file = event.target?.files?.[0];
  if (!file) return;
  const reader = new FileReader();
  reader.onload = () => {
    rawInput.value = String(reader.result || '');
    parseError.value = '';
  };
  reader.readAsText(file);
}

function nextImportStep() {
  parseError.value = '';
  const res = parsePolicyTemplate(rawInput.value);
  if (!res.ok) {
    parseError.value = res.error;
    return;
  }
  parsedTemplate.value = res.template;
  importName.value = res.template.strategy.name;
  const nextBindings = {};
  for (const sl of res.template.slots || []) {
    nextBindings[sl.id] = 'main';
  }
  slotBindings.value = nextBindings;
  importStep.value = 2;
}

function confirmImport() {
  if (!parsedTemplate.value) return;
  const card = instantiatePolicyTemplate(parsedTemplate.value, {
    slotBindings: slotBindings.value,
    members: importMembers.value,
    name: importName.value,
    nodes: props.nodes,
    nodeGroups: props.nodeGroups,
  });
  emit('import-card', card);
}
</script>

<template>
  <div v-if="open" class="fss-modal-mask" @click.self="emit('close')">
    <div
      ref="modalRef"
      class="fss-modal"
      :style="modalStyle"
      role="dialog"
      aria-modal="true"
      :aria-label="mode === 'export' ? '导出共享策略模板' : '导入共享策略模板'"
      tabindex="-1"
    >
      <div class="fss-modal-head">
        <span>{{ mode === 'export' ? '📤 导出共享策略模板' : '📥 导入共享策略模板' }}</span>
        <button type="button" class="fss-icon-btn" aria-label="关闭弹窗" @click="emit('close')">×</button>
      </div>

      <!-- Export View -->
      <div v-if="mode === 'export' && exportedObj" class="fss-modal-body">
        <div class="fss-tpl-safe">
          🛡️ <strong>隐私脱敏已完成：</strong>已自动剥离所有设备 IP、MAC 及节点服务器/密钥信息；具体代理节点已抽象为
          <strong>{{ exportedObj.slots.length }}</strong> 个可映射出口槽位，可安全分享给他人或跨路由器导入。
        </div>
        <div class="fss-tpl-meta">
          <span>策略名：<strong>{{ exportedObj.strategy.name }}</strong></span>
          <span>模式：<strong>{{ MODE_LABELS[exportedObj.strategy.mode] }}</strong></span>
          <span>规则数：<strong>{{ exportedObj.strategy.rules.length }}</strong> 条</span>
        </div>
        <div v-if="exportedObj.slots.length" class="fss-slot-pills">
          <span class="fss-slot-cap">抽象出口槽位：</span>
          <span v-for="sl in exportedObj.slots" :key="sl.id" class="fss-badge fss-badge--proxy">
            {{ sl.id }} · {{ sl.label }}
          </span>
        </div>
        <textarea class="fss-textarea fss-tpl-code" readonly rows="10" :value="exportedJson" />
      </div>

      <!-- Import View -->
      <div v-else class="fss-modal-body">
        <template v-if="importStep === 1">
          <div class="fss-tpl-hint">
            粘贴他人分享的 <code class="fss-mono">fancyss-shunt-template</code> JSON，或直接选择本地模板文件：
          </div>
          <div class="fss-file-row">
            <label class="fss-btn fss-btn--sm">
              选择 .json 文件
              <input type="file" accept=".json,application/json" style="display:none" @change="onFileUpload" />
            </label>
          </div>
          <textarea
            v-model="rawInput"
            class="fss-textarea fss-tpl-code"
            rows="9"
            placeholder='{"format":"fancyss-shunt-template","version":1,...}'
          />
          <div v-if="parseError" class="fss-err-bar" role="alert">⚠️ {{ parseError }}</div>
        </template>

        <template v-else-if="parsedTemplate">
          <div class="fss-tpl-meta">
            <span>模式：<strong>{{ MODE_LABELS[parsedTemplate.strategy.mode] }}</strong></span>
            <span>包含规则：<strong>{{ parsedTemplate.strategy.rules.length }}</strong> 条</span>
            <span>出口槽位：<strong>{{ parsedTemplate.slots.length }}</strong> 个</span>
          </div>

          <div v-if="missingCustomPresets.length" class="fss-warn-bar">
            ⚠️ 模板引用了本机尚未创建的定制规则集：<strong>{{ missingCustomPresets.join('、') }}</strong>，导入后请在「定制规则」补充或修改对应规则。
          </div>

          <div class="fss-form-row">
            <label class="fss-form-label">策略名称</label>
            <input
              v-model="importName"
              class="fss-input fss-flex-1"
              placeholder="为导入的策略命名"
              autocomplete="off"
              data-1p-ignore="true"
              data-lpignore="true"
              data-bwignore="true"
            />
          </div>

          <div v-if="parsedTemplate.slots.length" class="fss-slot-map">
            <div class="fss-sub-head">步骤 1：将模板中的出口槽位绑定到本机节点</div>
            <div v-for="sl in parsedTemplate.slots" :key="sl.id" class="fss-slot-row">
              <div class="fss-slot-desc">
                <strong>{{ sl.label }}</strong>
                <span v-if="sl.hint" class="fss-slot-hint">原备注：{{ sl.hint }}</span>
              </div>
              <select v-model="slotBindings[sl.id]" class="fss-select fss-slot-sel">
                <option value="main" :disabled="Boolean(mainInfo.problem)">⭐ 当前主节点 ({{ mainInfo.optionLabel }})</option>
                <option value="direct">🟢 Xray直连 (DIRECT)</option>
                <option value="block">🔴 Xray屏蔽 (REJECT)</option>
                <optgroup v-if="virtualNodeOptions.length" :label="`虚拟节点 (${virtualNodeOptions.length})`">
                  <option
                    v-for="v in virtualNodeOptions"
                    :key="v.group.id"
                    :value="`group:${v.group.id}`"
                  >
                    {{ v.label }}
                  </option>
                </optgroup>
                <optgroup v-for="grp in groupedNodeOptions" :key="grp.key" :label="`${grp.label} (${grp.nodes.length})`">
                  <option
                    v-for="n in grp.nodes"
                    :key="n.id"
                    :value="n.identity ? `node:${n.id}@${n.identity}` : `node:${n.id}`"
                    :disabled="Boolean(fixedNodeProblem(n))"
                  >
                    {{ formatPhysicalNodeOptionLabel(n, displayIdx(n.id), fixedNodeProblem(n)) }}
                  </option>
                </optgroup>
              </select>
            </div>
          </div>

          <div class="fss-sub-head">步骤 2：选择适用此策略的设备（可选，留空将作为待命模板导入）</div>
          <DevicePoolPicker
            v-model="importMembers"
            :lan-devices="lanDevices"
            :lan-devices-loading="lanDevicesLoading"
            :tailscale-peers="tailscalePeers"
            :tailscale-peers-loaded="tailscalePeersLoaded"
            :tailscale-peers-loading="tailscalePeersLoading"
            :other-devices="otherDevices"
            :proxy-ipv6="proxyIpv6"
            @refresh-lan="emit('refresh-lan')"
            @refresh-tailscale="emit('refresh-tailscale')"
          />
        </template>
      </div>

      <div class="fss-modal-foot">
        <template v-if="mode === 'export'">
          <button type="button" class="fss-btn" @click="emit('close')">关闭</button>
          <button type="button" class="fss-btn" @click="downloadJson">下载 .json</button>
          <button type="button" class="fss-btn fss-btn--primary" @click="copyJson">
            {{ copied ? '✅ 已复制到剪贴板' : '复制模板 JSON' }}
          </button>
        </template>
        <template v-else-if="importStep === 1">
          <button type="button" class="fss-btn" @click="emit('close')">取消</button>
          <button type="button" class="fss-btn fss-btn--primary" :disabled="!rawInput.trim()" @click="nextImportStep">
            解析模板 →
          </button>
        </template>
        <template v-else>
          <button type="button" class="fss-btn" @click="importStep = 1">← 返回粘贴</button>
          <button type="button" class="fss-btn fss-btn--primary" @click="confirmImport">确认导入策略</button>
        </template>
      </div>
    </div>
  </div>
</template>

<style scoped>
.fss-modal-mask {
  position: fixed;
  inset: 0;
  z-index: 9999;
  background: var(--fss-mask);
  backdrop-filter: blur(5px);
  -webkit-backdrop-filter: blur(5px);
}
.fss-modal {
  position: fixed;
  width: min(620px, calc(100vw - 24px));
  max-height: min(88dvh, 760px);
  display: flex;
  flex-direction: column;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-modal-border, var(--fss-brand-border));
  background: var(--fss-modal-bg);
  box-shadow: var(--fss-modal-shadow);
  overflow: hidden;
  color: var(--fss-text);
}
.fss-modal-head {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 10px 14px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  font-size: 13px;
  font-weight: 600;
}
.fss-modal-body {
  flex: 1;
  min-height: 0;
  padding: 12px 14px;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 10px;
}
.fss-modal-body > * { flex-shrink: 0; }
.fss-tpl-safe {
  padding: 8px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-direct-border);
  background: var(--fss-direct-soft);
  font-size: 11.5px;
  line-height: 1.5;
}
.fss-tpl-meta {
  display: flex;
  flex-wrap: wrap;
  gap: 12px;
  font-size: 11.5px;
  color: var(--fss-text-2);
}
.fss-slot-pills {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 5px;
  font-size: 11px;
}
.fss-slot-cap { color: var(--fss-text-2); }
.fss-tpl-code {
  font-size: 11px;
  min-height: 160px;
}
.fss-tpl-hint { font-size: 11.5px; color: var(--fss-text-2); }
.fss-file-row { display: flex; gap: 8px; }
.fss-form-row {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
}
.fss-form-label { width: 68px; flex: none; font-size: 12px; color: var(--fss-text-2); }
.fss-flex-1 { flex: 1; min-width: 160px; }
.fss-sub-head {
  font-size: 12px;
  font-weight: 600;
  color: var(--fss-text);
  padding-top: 2px;
}
.fss-slot-map {
  display: flex;
  flex-direction: column;
  gap: 7px;
  padding: 9px;
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
}
.fss-slot-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
}
.fss-slot-desc {
  display: flex;
  flex-direction: column;
  gap: 1px;
  font-size: 11.5px;
  min-width: 130px;
}
.fss-slot-hint { font-size: 10.5px; color: var(--fss-text-3); }
.fss-slot-sel { flex: 1 1 200px; min-width: 170px; }
.fss-warn-bar {
  padding: 7px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-warn-border);
  background: var(--fss-warn-soft);
  font-size: 11.5px;
}
.fss-err-bar {
  padding: 6px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-block-border);
  background: var(--fss-block-soft);
  color: var(--fss-block-text);
  font-size: 11.5px;
}
.fss-modal-foot {
  flex-shrink: 0;
  display: flex;
  justify-content: flex-end;
  gap: 8px;
  padding: 9px 14px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}
</style>
