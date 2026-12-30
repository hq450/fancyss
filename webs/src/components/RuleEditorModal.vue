<script setup>
import { ref, computed, watch } from 'vue';
import {
  buildXrayPhysicalRules,
  createRule,
  keyToTarget,
  presetChoices,
  preservedNodeOption,
  resolveNodeTarget,
  sanitizeSingleLineText,
  targetToKey,
  validResolution,
  validatePortExpr,
} from '../shunt/schema.js';
import FssIcon from './FssIcon.vue';
import OutboundTargetPicker from './OutboundTargetPicker.vue';
import RuleBuilderSteps from './RuleBuilderSteps.vue';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';

const props = defineProps({
  open: { type: Boolean, default: false },
  treeActive: { type: Boolean, default: true },
  mode: { type: String, default: 'rule' }, // 'rule' | 'default' | 'outbound'
  rule: { type: Object, default: null },
  defaultTarget: { type: Object, default: null },
  outboundMeta: { type: Object, default: null },
  cardTitle: { type: String, default: '' },
  inboundTag: { type: String, default: '' },
  cardGate: { type: Object, default: null },
  nodes: { type: Array, default: () => [] },
  nodeSections: { type: Array, default: () => [] },
  nodeGroups: { type: Array, default: () => [] },
  mainTarget: { type: Object, default: null },
  currentNode: { type: Object, default: null },
  presets: { type: Array, default: () => [] },
  presetMeta: { type: Object, default: () => ({}) },
});

const emit = defineEmits(['close', 'save-rule', 'save-default', 'save-outbound']);

const modalRef = ref(null);
useModalA11y(() => props.open, modalRef, () => emit('close'));

const step = ref(1);
const { modalStyle } = usePluginModalPosition(() => props.open, modalRef, {
  fallbackWidth: () => (props.mode === 'rule' ? 760 : 580),
  matchViewportWidth: false,
  verticalAnchor: 'center',
  maxHeightRatio: 0.88,
  fixedHeight: () => (props.mode === 'rule' ? 640 : 0),
  watchSources: () => `${props.mode}:${step.value}`,
});

const form = ref(createRule());
const targetKey = ref('main');
const origTarget = ref(null);
const errorMsg = ref('');
const showJsonPreview = ref(false);
const copied = ref(false);

const isEditRule = computed(() => props.mode === 'rule' && Boolean(props.rule));
const choices = computed(() => presetChoices(props.presets));

const preservedTargetOption = computed(() =>
  preservedNodeOption(targetKey.value, origTarget.value, props.nodes, props.nodeGroups)
);

watch(
  () => [props.open, props.rule, props.defaultTarget, props.outboundMeta, props.mode],
  () => {
    if (!props.open) return;
    errorMsg.value = '';
    showJsonPreview.value = false;
    copied.value = false;
    step.value = 1;
    if (props.mode === 'default' || props.mode === 'outbound') {
      origTarget.value = JSON.parse(JSON.stringify(props.defaultTarget || { kind: 'main' }));
      targetKey.value = targetToKey(origTarget.value);
      return;
    }
    const src = props.rule
      ? JSON.parse(JSON.stringify(props.rule))
      : createRule({ name: '', preset_id: '', target: { kind: 'main' } });
    form.value = src;
    origTarget.value = props.rule ? JSON.parse(JSON.stringify(src.target)) : null;
    targetKey.value = targetToKey(src.target);
  },
  { immediate: true }
);

watch([form, targetKey], () => {
  errorMsg.value = '';
  copied.value = false;
}, { deep: true });

const portValidation = computed(() => validatePortExpr(form.value.port, { required: false }));

function buildDraftRule() {
  return {
    ...form.value,
    name: sanitizeSingleLineText(form.value.name || '').trim(),
    port: String(form.value.port || '').trim(),
    target: keyToTarget(targetKey.value, props.nodes, origTarget.value, props.nodeGroups),
  };
}

const physicalPreviewRules = computed(() => {
  if (props.mode === 'default') {
    const t = keyToTarget(targetKey.value, props.nodes, origTarget.value, props.nodeGroups);
    const resolved = resolveNodeTarget(t, props.nodes, props.currentNode, [], props.nodeGroups, props.mainTarget);
    const out = { type: 'field' };
    if (props.inboundTag) out.inboundTag = [props.inboundTag];
    out.network = 'tcp,udp';
    if (!validResolution(resolved)) return [];
    if (resolved.balancerTag) out.balancerTag = resolved.balancerTag;
    else out.outboundTag = resolved.outboundTag;
    return [out];
  }
  const draft = buildDraftRule();
  return buildXrayPhysicalRules(draft, {
    inboundTag: props.inboundTag,
    presets: props.presets,
    nodes: props.nodes,
    currentNode: props.currentNode,
    nodeGroups: props.nodeGroups,
    mainTarget: props.mainTarget,
  });
});

const previewJson = computed(() =>
  JSON.stringify(
    physicalPreviewRules.value.length === 1 ? physicalPreviewRules.value[0] : physicalPreviewRules.value,
    null,
    2
  )
);

async function copyPreviewJson() {
  try {
    await navigator.clipboard?.writeText(previewJson.value);
    copied.value = true;
    setTimeout(() => { copied.value = false; }, 1800);
  } catch {
    copied.value = false;
  }
}

function validateStep1() {
  const draft = buildDraftRule();
  if (draft.match_type === 'preset' && !draft.preset_id) {
    return '请先在左侧选择一个规则合集';
  }
  if (draft.match_type === 'preset' && draft.enabled && props.treeActive !== false) {
    const preset = choices.value.find((p) => p.id === draft.preset_id);
    if (preset?.status !== 'exact') return preset?.problem || '规则集已删除，请重新选择或暂停此规则。';
  }
  if (draft.match_type === 'protocol' && !draft.protocol.length) {
    return '请至少勾选一个嗅探协议';
  }
  if (!draft.name) {
    if (draft.match_type === 'any') form.value.name = draft.port ? `端口 ${draft.port}` : '任意流量';
    else return '请填写规则显示名称';
  }
  return '';
}

function goStep(target) {
  errorMsg.value = '';
  if (target > 1 && step.value === 1) {
    const err = validateStep1();
    if (err) { errorMsg.value = err; return; }
  }
  if (target > 2 && !portValidation.value.ok) {
    errorMsg.value = `目标端口错误：${portValidation.value.reason}`;
    return;
  }
  step.value = target;
}

function submit() {
  errorMsg.value = '';
  const target = keyToTarget(targetKey.value, props.nodes, origTarget.value, props.nodeGroups);
  if (props.treeActive !== false && (props.mode === 'default' || props.mode === 'outbound' || form.value.enabled !== false)) {
    const resolved = resolveNodeTarget(target, props.nodes, props.currentNode, [], props.nodeGroups, props.mainTarget);
    if (!validResolution(resolved)) {
      errorMsg.value = resolved.reason || resolved.node?.cfgErr || '出站节点或分组不可用，请重新选择';
      return;
    }
  }
  if (props.mode === 'default') {
    emit('save-default', target);
    return;
  }
  if (props.mode === 'outbound') {
    emit('save-outbound', { oldKey: props.outboundMeta?.key || '', target });
    return;
  }
  const s1Err = validateStep1();
  if (s1Err) {
    errorMsg.value = s1Err;
    step.value = 1;
    return;
  }
  if (!portValidation.value.ok) {
    errorMsg.value = `目标端口错误：${portValidation.value.reason}`;
    step.value = 2;
    return;
  }
  emit('save-rule', buildDraftRule());
}
</script>

<template>
  <div v-if="open" class="fss-modal-mask" @click.self="emit('close')">
    <div
      ref="modalRef"
      class="fss-modal"
      :class="{ 'is-wide': mode === 'rule' }"
      :style="modalStyle"
      role="dialog"
      aria-modal="true"
      :aria-label="mode === 'outbound' ? `更换 ${cardTitle} 出站节点` : (mode === 'default' ? `修改 ${cardTitle} 兜底出站` : (rule ? '编辑分流规则' : '添加分流规则'))"
      tabindex="-1"
    >
      <div class="fss-modal-head">
        <span>
          {{ mode === 'outbound' ? `更换【${cardTitle}】出站节点` : (mode === 'default' ? `修改【${cardTitle}】兜底出站` : (rule ? `编辑规则 · ${cardTitle}` : `添加分流规则 · ${cardTitle}`)) }}
        </span>
        <button type="button" class="fss-icon-btn" aria-label="关闭弹窗" @click="emit('close')">
          <FssIcon name="x" size="sm" />
        </button>
      </div>

      <!-- 3-Step Indicator for Rule Mode (steps 1-3, unified with Policy Wizard steps 3-5) -->
      <div v-if="mode === 'rule'" class="fss-stepper" role="tablist" aria-label="分流规则配置步骤">
        <button type="button" class="fss-step-tab" :class="{ 'is-active': step === 1, done: step > 1 }" @click="goStep(1)">
          <span class="fss-step-num">{{ step > 1 ? '✓' : '1' }}</span>
          <span class="fss-step-text">选择匹配目标</span>
        </button>
        <span class="fss-step-line" :class="{ 'is-done': step > 1 }" aria-hidden="true" />
        <button type="button" class="fss-step-tab" :class="{ 'is-active': step === 2, done: step > 2 }" @click="goStep(2)">
          <span class="fss-step-num">{{ step > 2 ? '✓' : '2' }}</span>
          <span class="fss-step-text">协议与端口</span>
        </button>
        <span class="fss-step-line" :class="{ 'is-done': step > 2 }" aria-hidden="true" />
        <button type="button" class="fss-step-tab" :class="{ 'is-active': step === 3 }" @click="goStep(3)">
          <span class="fss-step-num">3</span>
          <span class="fss-step-text">目标出口与预览</span>
        </button>
      </div>

      <div class="fss-modal-body">
        <!-- Fallback Default Target / Batch Outbound Replacement Mode -->
        <template v-if="mode === 'default' || mode === 'outbound'">
          <div v-if="mode === 'outbound' && outboundMeta" class="fss-outbound-scope" :class="{ 'is-err': Boolean(outboundMeta.cfgErr) }">
            <div class="fss-outbound-scope-title">
              <span>{{ outboundMeta.cfgErr ? '⚠️' : '⇄' }}</span>
              <span>原出站：<strong>{{ outboundMeta.label }}</strong></span>
              <span v-if="outboundMeta.cfgErr" class="fss-outbound-scope-err">（{{ outboundMeta.cfgErr }}）</span>
            </div>
            <div class="fss-outbound-scope-desc">
              将统一替换本策略卡内 <strong>{{ outboundMeta.count || 0 }}</strong> 处分流指向：{{ (outboundMeta.affectedLabels || []).join('、') || '无' }}
            </div>
          </div>

          <OutboundTargetPicker
            v-model="targetKey"
            :nodes="nodes"
            :node-sections="nodeSections"
            :node-groups="nodeGroups"
            :main-target="mainTarget"
            :current-node="currentNode"
            :preserved-option="preservedTargetOption"
            :action-label="mode === 'outbound' ? '替换动作' : '兜底动作'"
            :node-label="mode === 'outbound' ? '目标节点' : '兜底节点'"
          />

          <div v-if="mode === 'default'" class="fss-json-preview">
            <div class="fss-json-head">
              <button type="button" class="fss-json-toggle" :aria-expanded="showJsonPreview" @click="showJsonPreview = !showJsonPreview">
                <span>{{ showJsonPreview ? '▾' : '▸' }}</span>
                <span>查看实际生成的 Xray 兜底规则（示意）</span>
              </button>
              <button v-if="showJsonPreview" type="button" class="fss-btn fss-btn--xs" @click="copyPreviewJson">{{ copied ? '已复制' : '复制 JSON' }}</button>
            </div>
            <pre v-if="showJsonPreview" class="fss-mono">{{ previewJson }}</pre>
          </div>
        </template>

        <!-- Unified 3-Step Rule Builder -->
        <RuleBuilderSteps
          v-else
          :step="step"
          :rule="form"
          :target-key="targetKey"
          :orig-target="origTarget"
          :is-edit-rule="isEditRule"
          :card-gate="cardGate"
          :nodes="nodes"
          :node-sections="nodeSections"
          :node-groups="nodeGroups"
          :main-target="mainTarget"
          :current-node="currentNode"
          :presets="presets"
          :preset-meta="presetMeta"
          :physical-preview-rules="physicalPreviewRules"
          @update:target-key="targetKey = $event"
        />

        <div v-if="errorMsg" class="fss-err-bar" role="alert">⚠️ {{ errorMsg }}</div>
      </div>

      <div class="fss-modal-foot">
        <button type="button" class="fss-btn" @click="emit('close')">取消</button>
        <div class="fss-foot-spacer" />
        <template v-if="mode === 'rule'">
          <button v-if="step > 1" type="button" class="fss-btn" @click="goStep(step - 1)">← 上一步</button>
          <button v-if="isEditRule && step < 3" type="button" class="fss-btn" @click="submit">直接保存</button>
          <button v-if="step < 3" type="button" class="fss-btn fss-btn--primary" @click="goStep(step + 1)">下一步 →</button>
          <button v-else type="button" class="fss-btn fss-btn--primary" @click="submit">
            {{ isEditRule ? '保存修改' : '确定添加' }}
          </button>
        </template>
        <button v-else type="button" class="fss-btn fss-btn--primary" @click="submit">{{ mode === 'outbound' ? '统一更换' : '确定保存' }}</button>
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
  width: min(580px, calc(100vw - 24px));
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
.fss-modal.is-wide { width: min(760px, calc(100vw - 24px)); }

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

.fss-stepper {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 0;
  padding: 10px 18px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  overflow-x: auto;
}
.fss-step-tab {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  padding: 5px 12px 5px 8px;
  border-radius: var(--fss-radius-pill);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  color: var(--fss-text-3);
  font-family: inherit;
  font-size: 12px;
  font-weight: 500;
  cursor: pointer;
  white-space: nowrap;
  flex-shrink: 0;
  transition: border-color 0.15s ease, background 0.15s ease, color 0.15s ease, box-shadow 0.15s ease;
}
.fss-step-tab:hover {
  border-color: var(--fss-border-strong);
  color: var(--fss-text-2);
}
.fss-step-tab.is-active {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
  box-shadow: 0 0 0 2px rgba(var(--fss-brand-rgb, 56, 189, 248), 0.12);
}
.fss-step-tab.done {
  border-color: var(--fss-direct-border, var(--fss-border));
  background: var(--fss-surface);
  color: var(--fss-text-2);
}
.fss-step-num {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 20px;
  height: 20px;
  border-radius: 50%;
  background: rgba(255, 255, 255, 0.08);
  border: 1px solid var(--fss-border);
  font-size: 11px;
  font-weight: 700;
  line-height: 1;
  flex: none;
}
.fss-step-tab.is-active .fss-step-num {
  background: var(--fss-primary-bg);
  border-color: transparent;
  color: var(--fss-primary-fg);
}
.fss-step-tab.done .fss-step-num {
  background: var(--fss-direct-soft);
  border-color: transparent;
  color: var(--fss-direct-text);
}
.fss-step-line {
  flex: 1 1 32px;
  min-width: 16px;
  max-width: 56px;
  height: 2px;
  margin: 0 6px;
  border-radius: 2px;
  background: var(--fss-border);
  transition: background 0.18s ease;
}
.fss-step-line.is-done {
  background: var(--fss-direct-border, var(--fss-brand-border));
}

.fss-modal-body {
  flex: 1 1 auto;
  min-height: 0;
  padding: 12px 14px;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 10px;
}
.fss-modal-foot {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 10px 14px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}
.fss-foot-spacer { flex: 1; }

.fss-outbound-scope {
  padding: 10px 12px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-brand-border);
  background: var(--fss-brand-soft);
  display: flex;
  flex-direction: column;
  gap: 4px;
}
.fss-outbound-scope.is-err {
  border-color: var(--fss-danger-border);
  background: var(--fss-danger-soft);
}
.fss-outbound-scope-title {
  display: flex;
  align-items: center;
  gap: 6px;
  flex-wrap: wrap;
  font-size: 12.5px;
  color: var(--fss-text);
}
.fss-outbound-scope-err {
  font-size: 11.5px;
  color: var(--fss-danger-text);
}
.fss-outbound-scope-desc {
  font-size: 11.5px;
  color: var(--fss-text-2);
  line-height: 1.5;
}

.fss-json-preview {
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  overflow: hidden;
}
.fss-json-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 7px 10px;
}
.fss-json-toggle {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  border: none;
  background: transparent;
  color: var(--fss-text-2);
  font-family: inherit;
  font-size: 11.5px;
  cursor: pointer;
}
.fss-json-preview pre {
  margin: 0;
  padding: 10px 12px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-code-bg);
  color: var(--fss-text);
  font-size: 11px;
  line-height: 1.5;
  overflow-x: auto;
  max-height: 200px;
}

.fss-err-bar {
  padding: 8px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-danger-border);
  background: var(--fss-danger-soft);
  color: var(--fss-danger-text);
  font-size: 12px;
}
.fss-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 4px;
  height: 30px;
  padding: 0 12px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text);
  font-family: inherit;
  font-size: 12px;
  font-weight: 500;
  cursor: pointer;
}
.fss-btn:hover { background: var(--fss-surface-hover); }
.fss-btn--xs { height: 24px; padding: 0 8px; font-size: 11px; }
.fss-btn--primary {
  background: var(--fss-primary-bg);
  border-color: var(--fss-primary-bg);
  color: var(--fss-primary-fg);
  font-weight: 600;
}
.fss-btn--primary:hover { filter: brightness(1.06); }
.fss-icon-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 26px;
  height: 26px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid transparent;
  background: transparent;
  color: var(--fss-text-2);
  cursor: pointer;
}
.fss-icon-btn:hover {
  background: var(--fss-surface-hover);
  color: var(--fss-text);
}
.fss-mono {
  font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
}
</style>
