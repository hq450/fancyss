<script setup>
import { ref, computed, watch } from 'vue';
import {
  NETWORK_OPTIONS,
  PROTOCOL_OPTIONS,
  RULE_PORT_PRESETS,
  buildXrayPhysicalRules,
  createRule,
  keyToTarget,
  fixedNodeProblem,
  presetChoices,
  preservedNodeOption,
  shuntNodeProblem,
  validResolution,
  resolveNodeTarget,
  targetToKey,
  validateCustomDomainLines,
  validateCustomIpLines,
  validatePortExpr,
} from '../shunt/schema.js';
import { useModalA11y } from '../shunt/useModalA11y.js';

const props = defineProps({
  open: { type: Boolean, default: false },
  treeActive: { type: Boolean, default: true },
  mode: { type: String, default: 'rule' }, // 'rule' | 'default'
  rule: { type: Object, default: null },
  defaultTarget: { type: Object, default: null },
  cardTitle: { type: String, default: '' },
  inboundTag: { type: String, default: '' },
  nodes: { type: Array, default: () => [] },
  currentNode: { type: Object, default: null },
  presets: { type: Array, default: () => [] },
});

const emit = defineEmits(['close', 'save-rule', 'save-default']);

const modalRef = ref(null);
useModalA11y(() => props.open, modalRef, () => emit('close'));

const form = ref(createRule());
const targetKey = ref('main');
const origTarget = ref(null);
const customDomainsText = ref('');
const customIpsText = ref('');
const errorMsg = ref('');
const showJsonPreview = ref(false);
const copied = ref(false);

const choices = computed(() => presetChoices(props.presets));
const groupedPresets = computed(() => {
  const map = new Map();
  for (const p of choices.value) {
    const g = p.group || '其它规则';
    if (!map.has(g)) map.set(g, []);
    map.get(g).push(p);
  }
  return Array.from(map.entries());
});

const preservedTargetOption = computed(() =>
  preservedNodeOption(targetKey.value, origTarget.value, props.nodes)
);

const missingPresetOption = computed(() => {
  if (form.value.match_type !== 'preset' || !form.value.preset_id) return null;
  const exists = props.presets.some((p) => p.id === form.value.preset_id);
  return exists ? null : form.value.preset_id;
});

watch(
  () => [props.open, props.rule, props.defaultTarget, props.mode],
  () => {
    if (!props.open) return;
    errorMsg.value = '';
    showJsonPreview.value = false;
    copied.value = false;
    if (props.mode === 'default') {
      origTarget.value = JSON.parse(JSON.stringify(props.defaultTarget || { kind: 'main' }));
      targetKey.value = targetToKey(origTarget.value);
      return;
    }
    // New rules start blank (never prefill "AI 服务 → 直连"!)
    const src = props.rule
      ? JSON.parse(JSON.stringify(props.rule))
      : createRule({ name: '', preset_id: '', target: { kind: 'main' } });
    form.value = src;
    origTarget.value = props.rule ? JSON.parse(JSON.stringify(src.target)) : null;
    targetKey.value = targetToKey(src.target);
    customDomainsText.value = (src.custom_domains || []).join('\n');
    customIpsText.value = (src.custom_ips || []).join('\n');
  },
  { immediate: true }
);

watch([form, targetKey, customDomainsText, customIpsText], () => {
  errorMsg.value = '';
  copied.value = false;
}, { deep: true });

function onPresetChange(presetId) {
  form.value.preset_id = presetId;
  const found = choices.value.find((p) => p.id === presetId);
  if (found && (!form.value.name || props.presets.some((p) => p.name === form.value.name || p.label === form.value.name))) {
    form.value.name = found.name || found.label;
  }
}

function toggleProtocol(val) {
  const list = Array.isArray(form.value.protocol) ? [...form.value.protocol] : [];
  const idx = list.indexOf(val);
  if (idx >= 0) list.splice(idx, 1);
  else list.push(val);
  form.value.protocol = list;
  if (!form.value.name && list.length) {
    form.value.name = list.map((x) => x.toUpperCase()).join('/');
  }
}

const domainValidation = computed(() => validateCustomDomainLines(customDomainsText.value));
const ipValidation = computed(() => validateCustomIpLines(customIpsText.value));
const portValidation = computed(() => validatePortExpr(form.value.port, { required: false }));

function buildDraftRule() {
  return {
    ...form.value,
    name: String(form.value.name || '').trim(),
    custom_domains: domainValidation.value.items,
    custom_ips: ipValidation.value.items,
    port: String(form.value.port || '').trim(),
    target: keyToTarget(targetKey.value, props.nodes, origTarget.value),
  };
}

const physicalPreviewRules = computed(() => {
  if (props.mode === 'default') {
    const t = keyToTarget(targetKey.value, props.nodes, origTarget.value);
    const resolved = resolveNodeTarget(t, props.nodes, props.currentNode);
    const out = { type: 'field' };
    if (props.inboundTag) out.inboundTag = [props.inboundTag];
    out.network = 'tcp,udp';
    if (!validResolution(resolved)) return [];
    out.outboundTag = resolved.outboundTag;
    return [out];
  }
  const draft = buildDraftRule();
  return buildXrayPhysicalRules(draft, {
    inboundTag: props.inboundTag,
    presets: props.presets,
    nodes: props.nodes,
    currentNode: props.currentNode,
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
    setTimeout(() => {
      copied.value = false;
    }, 1800);
  } catch {
    copied.value = false;
  }
}

function submit() {
  errorMsg.value = '';
  const target = keyToTarget(targetKey.value, props.nodes, origTarget.value);
  if (props.treeActive !== false && (props.mode === 'default' || form.value.enabled !== false)) {
    const resolved = resolveNodeTarget(target, props.nodes, props.currentNode);
    if (!validResolution(resolved)) {
      errorMsg.value = resolved.reason || resolved.node?.cfgErr || '出站节点已变化，请重新选择';
      return;
    }
  }
  if (props.mode === 'default') {
    emit('save-default', target);
    return;
  }
  const draft = buildDraftRule();
  if (!draft.name) {
    errorMsg.value = '请填写规则名称';
    return;
  }
  if (draft.match_type === 'preset' && !draft.preset_id) {
    errorMsg.value = '请选择一个规则合集';
    return;
  }
  if (draft.match_type === 'preset' && draft.enabled && props.treeActive !== false) {
    const preset = choices.value.find(p => p.id === draft.preset_id);
    if (preset?.status !== 'exact') {
      errorMsg.value = preset?.problem || '规则集已删除，请重新选择或暂停此规则。';
      return;
    }
  }
  if (draft.match_type === 'protocol' && !draft.protocol.length) {
    errorMsg.value = '请至少勾选一个嗅探协议';
    return;
  }
  if (draft.match_type === 'custom') {
    if (!domainValidation.value.ok) {
      const e = domainValidation.value.errors[0];
      errorMsg.value = `域名第 ${e.line} 行格式有误：${e.reason}`;
      return;
    }
    if (!ipValidation.value.ok) {
      const e = ipValidation.value.errors[0];
      errorMsg.value = `IP/CIDR 第 ${e.line} 行格式有误：${e.reason}`;
      return;
    }
    if (!draft.custom_domains.length && !draft.custom_ips.length) {
      errorMsg.value = '请至少填写一条自定义域名或 IP/CIDR';
      return;
    }
  }
  if (!portValidation.value.ok) {
    errorMsg.value = `目标端口错误：${portValidation.value.reason}`;
    return;
  }
  emit('save-rule', draft);
}
</script>

<template>
  <div v-if="open" class="fss-modal-mask" @click.self="emit('close')">
    <div
      ref="modalRef"
      class="fss-modal"
      role="dialog"
      aria-modal="true"
      :aria-label="mode === 'default' ? `修改 ${cardTitle} 兜底出站` : (rule ? '编辑分流规则' : '添加分流规则')"
      tabindex="-1"
    >
      <div class="fss-modal-head">
        <span>
          {{ mode === 'default' ? `修改【${cardTitle}】兜底出站` : (rule ? `编辑规则 · ${cardTitle}` : `添加分流规则 · ${cardTitle}`) }}
        </span>
        <button type="button" class="fss-icon-btn" aria-label="关闭弹窗" @click="emit('close')">×</button>
      </div>

      <div class="fss-modal-body">
        <template v-if="mode === 'rule'">
          <div class="fss-form-row">
            <label class="fss-form-label">规则名称</label>
            <input v-model="form.name" class="fss-input fss-flex-1" placeholder="如：AI 服务 / YouTube / BitTorrent" />
            <label class="fss-pause-toggle">
              <input v-model="form.enabled" type="checkbox" />
              <span>启用匹配</span>
            </label>
          </div>

          <div class="fss-form-row">
            <label class="fss-form-label">匹配方式</label>
            <div class="fss-seg">
              <button type="button" class="fss-seg-btn" :class="{ active: form.match_type === 'preset' }" @click="form.match_type = 'preset'">规则合集</button>
              <button type="button" class="fss-seg-btn" :class="{ active: form.match_type === 'protocol' }" @click="form.match_type = 'protocol'">协议嗅探</button>
              <button type="button" class="fss-seg-btn" :class="{ active: form.match_type === 'custom' }" @click="form.match_type = 'custom'">自定义域/IP</button>
              <button type="button" class="fss-seg-btn" :class="{ active: form.match_type === 'any' }" @click="form.match_type = 'any'">纯条件(端口/协议)</button>
            </div>
          </div>

          <div v-if="form.match_type === 'preset'" class="fss-form-row">
            <label class="fss-form-label">规则合集</label>
            <select class="fss-select fss-flex-1" :value="form.preset_id" @change="onPresetChange($event.target.value)">
              <option value="">请选择内置或自定义规则合集</option>
              <option v-if="missingPresetOption" :value="missingPresetOption">
                ⚠️ 缺失的规则集 ({{ missingPresetOption }})
              </option>
              <optgroup v-for="[grp, items] in groupedPresets" :key="grp" :label="grp">
                <option v-for="p in items" :key="p.id" :value="p.id" :disabled="Boolean(p.problem)">
                  {{ p.name }} ({{ p.id }}){{ p.problem ? ' · ' + p.problem : '' }}
                </option>
              </optgroup>
            </select>
          </div>

          <div v-else-if="form.match_type === 'protocol'" class="fss-form-row">
            <label class="fss-form-label">嗅探协议</label>
            <div class="fss-check-wrap">
              <label v-for="po in PROTOCOL_OPTIONS" :key="po.value" class="fss-check-pill">
                <input type="checkbox" :checked="form.protocol.includes(po.value)" @change="toggleProtocol(po.value)" />
                <span>{{ po.label }}</span>
              </label>
            </div>
          </div>

          <div v-else-if="form.match_type === 'custom'" class="fss-custom-box">
            <div>
              <label class="fss-sub-label">域名列表（严格按行分隔，支持 domain: / full: / keyword: / regexp:，# 开头为注释）</label>
              <textarea
                v-model="customDomainsText"
                class="fss-textarea fss-mono"
                rows="3"
                placeholder="example.com&#10;full:api.example.org&#10;regexp:^[a-z]{2,4}\.cdn\.example\.com$"
              />
              <div v-if="!domainValidation.ok" class="fss-field-err">
                第 {{ domainValidation.errors[0].line }} 行：{{ domainValidation.errors[0].reason }}
              </div>
            </div>
            <div>
              <label class="fss-sub-label">IP / CIDR 列表（每行一个 IPv4 / IPv6 / CIDR / geoip: 标签；与上方域名为“或”关系，将编译为独立物理规则）</label>
              <textarea
                v-model="customIpsText"
                class="fss-textarea fss-mono"
                rows="2"
                placeholder="1.1.1.1&#10;198.51.100.0/24&#10;2001:db8::/32"
              />
              <div v-if="!ipValidation.ok" class="fss-field-err">
                第 {{ ipValidation.errors[0].line }} 行：{{ ipValidation.errors[0].reason }}
              </div>
            </div>
          </div>

          <div class="fss-form-row">
            <label class="fss-form-label">传输协议</label>
            <div class="fss-seg">
              <button
                v-for="no in NETWORK_OPTIONS"
                :key="no.value"
                type="button"
                class="fss-seg-btn"
                :class="{ active: form.network === no.value }"
                @click="form.network = no.value"
              >{{ no.label }}</button>
            </div>
          </div>

          <div class="fss-form-row">
            <label class="fss-form-label">目标端口</label>
            <div class="fss-port-box">
              <input v-model="form.port" class="fss-input fss-mono" placeholder="留空表示全部端口，如 443 或 50000-65535" />
              <div v-if="!portValidation.ok" class="fss-field-err">{{ portValidation.reason }}</div>
              <div class="fss-port-quick">
                <button
                  v-for="pp in RULE_PORT_PRESETS"
                  :key="pp.label"
                  type="button"
                  class="fss-btn fss-btn--xs"
                  @click="form.port = pp.value"
                >{{ pp.label }}</button>
              </div>
            </div>
          </div>
        </template>

        <div class="fss-form-row">
          <label class="fss-form-label">{{ mode === 'default' ? '兜底出站' : '目标出站' }}</label>
          <select v-model="targetKey" class="fss-select fss-flex-1">
            <option v-if="preservedTargetOption" :value="preservedTargetOption.key">
              {{ preservedTargetOption.label }}
            </option>
            <optgroup label="基础策略">
              <option value="main" :disabled="Boolean(shuntNodeProblem(currentNode))">⭐ 当前主节点 ({{ currentNode?.name || '跟随主节点' }})</option>
              <option value="direct">🟢 Xray直连 (DIRECT)</option>
              <option value="block">🔴 Xray屏蔽 (REJECT)</option>
            </optgroup>
            <optgroup label="指定代理节点">
              <option
                v-for="n in nodes"
                :key="n.id"
                :value="n.identity ? `node:${n.id}@${n.identity}` : `node:${n.id}`"
                :disabled="Boolean(fixedNodeProblem(n))"
              >
                {{ n.name }} [{{ n.typeName }}]{{ fixedNodeProblem(n) ? ' · ' + fixedNodeProblem(n) : '' }}
              </option>
            </optgroup>
          </select>
        </div>

        <!-- Collapsible Accurate Xray Physical Rule Preview -->
        <div class="fss-json-preview">
          <div class="fss-json-head">
            <button
              type="button"
              class="fss-json-toggle"
              :aria-expanded="showJsonPreview"
              @click="showJsonPreview = !showJsonPreview"
            >
              <span>{{ showJsonPreview ? '▾' : '▸' }}</span>
              <span>查看实际生成的 {{ physicalPreviewRules.length }} 条 Xray 物理规则（示意）</span>
            </button>
            <button
              v-if="showJsonPreview"
              type="button"
              class="fss-btn fss-btn--xs"
              @click="copyPreviewJson"
            >
              {{ copied ? '已复制' : '复制 JSON' }}
            </button>
          </div>
          <pre v-if="showJsonPreview" class="fss-mono">{{ previewJson }}</pre>
        </div>

        <div v-if="errorMsg" class="fss-err-bar" role="alert">⚠️ {{ errorMsg }}</div>
      </div>

      <div class="fss-modal-foot">
        <button type="button" class="fss-btn" @click="emit('close')">取消</button>
        <button type="button" class="fss-btn fss-btn--primary" @click="submit">确定保存</button>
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
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 12px;
}

.fss-modal {
  width: 100%;
  max-width: 560px;
  max-height: min(90dvh, 740px);
  display: flex;
  flex-direction: column;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border-strong);
  background: var(--fss-bg);
  box-shadow: var(--fss-shadow);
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
  background: var(--fss-surface);
  font-size: 13px;
  font-weight: 600;
  color: var(--fss-text);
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
.fss-modal-body > * {
  flex-shrink: 0;
}

.fss-form-row {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
}
.fss-form-label {
  width: 68px;
  flex: none;
  font-size: 12px;
  color: var(--fss-text-2);
}
.fss-flex-1 {
  flex: 1;
  min-width: 160px;
}

.fss-pause-toggle {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 11.5px;
  color: var(--fss-text);
  cursor: pointer;
}

.fss-seg {
  display: inline-flex;
  gap: 4px;
  flex-wrap: wrap;
}
.fss-seg-btn {
  height: 26px;
  padding: 0 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text-2);
  font-family: inherit;
  font-size: 11.5px;
  cursor: pointer;
}
.fss-seg-btn.active {
  border-color: var(--fss-brand);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
}

.fss-check-wrap {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}
.fss-check-pill {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 4px 8px;
  border-radius: 5px;
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  font-size: 11.5px;
  cursor: pointer;
}

.fss-custom-box {
  display: flex;
  flex-direction: column;
  gap: 8px;
  padding-left: 78px;
}
.fss-sub-label {
  display: block;
  margin-bottom: 4px;
  font-size: 11px;
  color: var(--fss-text-3);
}
.fss-field-err {
  margin-top: 3px;
  font-size: 10.5px;
  color: var(--fss-block-text);
}

.fss-port-box {
  flex: 1;
  display: flex;
  flex-direction: column;
  gap: 5px;
  min-width: 200px;
}
.fss-port-quick {
  display: flex;
  flex-wrap: wrap;
  gap: 4px;
}

.fss-json-preview {
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  overflow: hidden;
}
.fss-json-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  padding: 5px 9px;
  background: rgba(255, 255, 255, 0.03);
}
.fss-json-toggle {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  border: none;
  background: transparent;
  color: var(--fss-text-2);
  font-size: 11px;
  font-family: inherit;
  cursor: pointer;
  padding: 0;
}
.fss-json-toggle:hover {
  color: var(--fss-text);
}
.fss-json-preview pre {
  margin: 0;
  padding: 8px 9px;
  border-top: 1px solid var(--fss-border);
  font-size: 10.5px;
  color: var(--fss-proxy-text);
  overflow-x: auto;
  max-height: 150px;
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
  background: var(--fss-surface);
}

@media (max-width: 520px) {
  .fss-form-label {
    width: 100%;
  }
  .fss-custom-box {
    padding-left: 0;
  }
}
</style>
