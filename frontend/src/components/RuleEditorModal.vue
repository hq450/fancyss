<script setup>
import { ref, computed, watch } from 'vue';
import {
  NETWORK_OPTIONS,
  PROTOCOL_OPTIONS,
  RULE_PORT_PRESETS,
  buildXrayRulePreview,
  createRule,
  isValidPortExpr,
  keyToTarget,
  targetToKey,
} from '../shunt/schema.js';

const props = defineProps({
  open: { type: Boolean, default: false },
  mode: { type: String, default: 'rule' }, // 'rule' | 'default'
  rule: { type: Object, default: null },
  defaultTarget: { type: Object, default: null },
  cardTitle: { type: String, default: '' },
  sourceIp: { type: String, default: '' },
  nodes: { type: Array, default: () => [] },
  currentNode: { type: Object, default: null },
  presets: { type: Array, default: () => [] },
});

const emit = defineEmits(['close', 'save-rule', 'save-default']);

const form = ref(createRule());
const targetKey = ref('direct');
const customDomainsText = ref('');
const customIpsText = ref('');
const errorMsg = ref('');

const groupedPresets = computed(() => {
  const map = new Map();
  for (const p of props.presets) {
    const g = p.group || '其它规则';
    if (!map.has(g)) map.set(g, []);
    map.get(g).push(p);
  }
  return Array.from(map.entries());
});

watch(
  () => [props.open, props.rule, props.defaultTarget, props.mode],
  () => {
    if (!props.open) return;
    errorMsg.value = '';
    if (props.mode === 'default') {
      targetKey.value = targetToKey(props.defaultTarget || { kind: 'direct' });
      return;
    }
    const src = props.rule ? JSON.parse(JSON.stringify(props.rule)) : createRule({ preset_id: props.presets[0]?.id || '', name: props.presets[0]?.name || '' });
    form.value = src;
    targetKey.value = targetToKey(src.target);
    customDomainsText.value = (src.custom_domains || []).join('\n');
    customIpsText.value = (src.custom_ips || []).join('\n');
  },
  { immediate: true }
);

function onPresetChange(presetId) {
  form.value.preset_id = presetId;
  const found = props.presets.find((p) => p.id === presetId);
  if (found && (!form.value.name || props.presets.some((p) => p.name === form.value.name))) {
    form.value.name = found.name;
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

const previewJson = computed(() => {
  if (props.mode === 'default') {
    const t = keyToTarget(targetKey.value, props.nodes);
    const out = { type: 'field' };
    if (props.sourceIp) out.source = [props.sourceIp];
    out.network = 'tcp,udp';
    out.outboundTag = t.kind === 'direct' ? 'direct' : t.kind === 'block' ? 'block' : t.kind === 'main' ? (props.currentNode?.id ? `proxy${props.currentNode.id}` : 'proxy') : `proxy${t.node_id}`;
    return JSON.stringify(out, null, 2);
  }
  const draft = buildDraftRule();
  return JSON.stringify(buildXrayRulePreview(draft, props.sourceIp, props.currentNode), null, 2);
});

function buildDraftRule() {
  const domains = customDomainsText.value
    .split(/[\n,;]+/)
    .map((s) => s.trim())
    .filter(Boolean);
  const ips = customIpsText.value
    .split(/[\n,;]+/)
    .map((s) => s.trim())
    .filter(Boolean);
  return {
    ...form.value,
    custom_domains: domains,
    custom_ips: ips,
    target: keyToTarget(targetKey.value, props.nodes),
  };
}

function submit() {
  errorMsg.value = '';
  if (props.mode === 'default') {
    emit('save-default', keyToTarget(targetKey.value, props.nodes));
    return;
  }
  const draft = buildDraftRule();
  if (!draft.name.trim()) {
    errorMsg.value = '请填写规则名称';
    return;
  }
  if (draft.match_type === 'preset' && !draft.preset_id) {
    errorMsg.value = '请选择一个规则合集';
    return;
  }
  if (draft.match_type === 'protocol' && !draft.protocol.length) {
    errorMsg.value = '请至少勾选一个嗅探协议';
    return;
  }
  if (draft.match_type === 'custom' && !draft.custom_domains.length && !draft.custom_ips.length) {
    errorMsg.value = '请至少填写一条自定义域名或 IP/CIDR';
    return;
  }
  if (!isValidPortExpr(draft.port)) {
    errorMsg.value = '目标端口格式不正确（示例：443 或 80,443 或 50000-65535）';
    return;
  }
  emit('save-rule', draft);
}
</script>

<template>
  <div v-if="open" class="fss-modal-mask" @click.self="emit('close')">
    <div class="fss-modal">
      <div class="fss-modal-head">
        <span>
          {{ mode === 'default' ? `修改【${cardTitle}】兜底出站` : (rule ? `编辑规则 · ${cardTitle}` : `添加分流规则 · ${cardTitle}`) }}
        </span>
        <button type="button" class="fss-icon-btn" @click="emit('close')">×</button>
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
              <optgroup v-for="[grp, items] in groupedPresets" :key="grp" :label="grp">
                <option v-for="p in items" :key="p.id" :value="p.id">{{ p.name }} ({{ p.id }})</option>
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
              <label class="fss-sub-label">域名列表（每行一个，支持 domain:/full:/regexp: 前缀）</label>
              <textarea v-model="customDomainsText" class="fss-textarea" rows="3" placeholder="example.com&#10;full:api.example.org" />
            </div>
            <div>
              <label class="fss-sub-label">IP / CIDR 列表（每行一个）</label>
              <textarea v-model="customIpsText" class="fss-textarea" rows="2" placeholder="1.1.1.1&#10;198.51.100.0/24" />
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
            <optgroup label="基础策略">
              <option value="direct">🟢 直连 (DIRECT)</option>
              <option value="block">🔴 屏蔽 (BLOCK)</option>
              <option value="main">⭐ 当前主节点 ({{ currentNode?.name || '跟随主节点' }})</option>
            </optgroup>
            <optgroup label="指定代理节点">
              <option
                v-for="n in nodes"
                :key="n.id"
                :value="`node:${n.id}`"
                :disabled="n.shuntSupported === false"
              >
                {{ n.name }} [{{ n.typeName }}]{{ n.cfgErr ? ` ⚠️${n.cfgErr}` : '' }}
              </option>
            </optgroup>
          </select>
        </div>

        <div class="fss-json-preview">
          <div class="fss-json-head">实时 Xray Routing 规则预览</div>
          <pre class="fss-mono">{{ previewJson }}</pre>
        </div>

        <div v-if="errorMsg" class="fss-err-bar">⚠️ {{ errorMsg }}</div>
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
  background: rgba(0, 0, 0, 0.58);
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 12px;
}

.fss-modal {
  width: 100%;
  max-width: 560px;
  max-height: 90vh;
  display: flex;
  flex-direction: column;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border-strong);
  background: var(--fss-bg);
  box-shadow: 0 18px 48px rgba(0, 0, 0, 0.52);
  overflow: hidden;
}

.fss-modal-head {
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
  padding: 12px 14px;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 10px;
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
  border-color: var(--fss-accent);
  background: var(--fss-accent-soft);
  color: var(--fss-accent-text);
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
  padding: 4px 9px;
  font-size: 10.5px;
  color: var(--fss-text-3);
  border-bottom: 1px solid var(--fss-border);
  background: rgba(255, 255, 255, 0.03);
}

.fss-json-preview pre {
  margin: 0;
  padding: 7px 9px;
  font-size: 10.5px;
  color: var(--fss-accent-text);
  overflow-x: auto;
  max-height: 120px;
}

.fss-err-bar {
  padding: 6px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-block-border);
  background: var(--fss-block-soft);
  color: var(--fss-block);
  font-size: 11.5px;
}

.fss-modal-foot {
  display: flex;
  justify-content: flex-end;
  gap: 8px;
  padding: 9px 14px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface);
}
</style>
