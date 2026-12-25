<script setup>
import { ref, computed, watch } from 'vue';
import {
  NETWORK_OPTIONS,
  PROTOCOL_OPTIONS,
  RULE_PORT_PRESETS,
  buildXrayPhysicalRules,
  createRule,
  fixedNodeProblem,
  getGroupStrategyInfo,
  keyToTarget,
  presetChoices,
  preservedNodeOption,
  resolveMainTargetInfo,
  resolveNodeTarget,
  shuntNodeProblem,
  targetToKey,
  validResolution,
  validatePortExpr,
} from '../shunt/schema.js';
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
const sourceTab = ref('builtin'); // 'builtin' | 'custom' | 'proto'
const { modalStyle } = usePluginModalPosition(() => props.open, modalRef, {
  fallbackWidth: () => (props.mode === 'rule' ? 680 : 560),
  matchViewportWidth: false,
  verticalAnchor: () => (props.mode === 'rule' ? 'top' : 'center'),
  topOffset: 20,
  maxTopRatio: 0.10,
  maxHeightRatio: 0.88,
  fixedHeight: () => (props.mode === 'rule' ? 620 : 0),
  watchSources: () => `${props.mode}:${step.value}:${sourceTab.value}`,
});
const presetSearch = ref('');
const form = ref(createRule());
const targetKey = ref('main');
const origTarget = ref(null);
const errorMsg = ref('');
const showJsonPreview = ref(false);
const copied = ref(false);

const mainInfo = computed(() =>
  resolveMainTargetInfo(props.mainTarget, props.nodes, props.currentNode, props.nodeGroups)
);

const isEditRule = computed(() => props.mode === 'rule' && Boolean(props.rule));
const choices = computed(() => presetChoices(props.presets));
const metaItems = computed(() => props.presetMeta?.items || {});
const metaDate = computed(() => props.presetMeta?.date || '');

function isCustomPreset(p) {
  return Boolean(p.custom || p.customPreset || p.extra);
}

const builtinPresets = computed(() => choices.value.filter((p) => !isCustomPreset(p)));
const customPresets = computed(() => choices.value.filter((p) => isCustomPreset(p)));

function metaFor(id) {
  return metaItems.value[id] || null;
}

function presetDisplayName(p) {
  if (!p) return '';
  const m = metaFor(p.id);
  if (m?.label) return m.label;
  if (p.name && p.name !== p.id) return p.name;
  if (p.label && p.label !== p.id) return p.label;
  return p.name || p.label || p.id || '';
}

function formatRuleCount(p) {
  const m = metaFor(p.id);
  if (m) {
    const parts = [];
    if (m.siteCount) parts.push(`${m.siteCount} 域名`);
    if (m.ipCount) parts.push(`${m.ipCount} IP`);
    return parts.join(' · ') || '内置规则';
  }
  const dCnt = Array.isArray(p.domains) ? p.domains.length : 0;
  const iCnt = Array.isArray(p.ips) ? p.ips.length : 0;
  if (dCnt || iCnt) {
    const parts = [];
    if (dCnt) parts.push(`${dCnt} 域名`);
    if (iCnt) parts.push(`${iCnt} IP`);
    return parts.join(' · ');
  }
  return isCustomPreset(p) ? '定制集合' : '';
}

const filteredPresetList = computed(() => {
  const src = sourceTab.value === 'custom' ? customPresets.value : builtinPresets.value;
  const q = presetSearch.value.trim().toLowerCase();
  if (!q) return src;
  return src.filter((p) => {
    const m = metaFor(p.id);
    return (
      presetDisplayName(p).toLowerCase().includes(q) ||
      (p.name || '').toLowerCase().includes(q) ||
      (p.id || '').toLowerCase().includes(q) ||
      (p.group || '').toLowerCase().includes(q) ||
      (m?.description || '').toLowerCase().includes(q)
    );
  });
});

const selectedPresetInfo = computed(() => {
  if (form.value.match_type !== 'preset' || !form.value.preset_id) return null;
  const item = choices.value.find((p) => p.id === form.value.preset_id) || null;
  const m = metaFor(form.value.preset_id);
  return {
    id: form.value.preset_id,
    missing: !item,
    name: presetDisplayName(item || { id: form.value.preset_id }),
    policy: m?.policy || item?.policy || 'proxy',
    description: m?.description || (item && isCustomPreset(item) ? '用户自定义编译的定制规则集（可在顶部「定制规则」维护域名和 IP）。' : '内置分流规则合集。'),
    siteCount: m?.siteCount ?? (Array.isArray(item?.domains) ? item.domains.length : 0),
    ipCount: m?.ipCount ?? (Array.isArray(item?.ips) ? item.ips.length : 0),
    sources: Array.isArray(m?.sources) ? m.sources : [],
    problem: item?.problem || '',
  };
});

function shortUrl(url) {
  try {
    const u = new URL(url);
    const p = u.pathname.length > 42 ? `${u.pathname.slice(0, 22)}…${u.pathname.slice(-16)}` : u.pathname;
    return `${u.hostname}${p}`;
  } catch {
    return url;
  }
}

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
    presetSearch.value = '';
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
    if (src.match_type === 'protocol' || src.match_type === 'any') {
      sourceTab.value = 'proto';
    } else if (src.match_type === 'preset' && src.preset_id && customPresets.value.some((p) => p.id === src.preset_id)) {
      sourceTab.value = 'custom';
    } else {
      sourceTab.value = 'builtin';
    }
  },
  { immediate: true }
);

watch([form, targetKey], () => {
  errorMsg.value = '';
  copied.value = false;
}, { deep: true });

function switchSourceTab(next) {
  sourceTab.value = next;
  presetSearch.value = '';
  if (next === 'builtin' || next === 'custom') {
    if (form.value.match_type !== 'preset') form.value.match_type = 'preset';
  } else {
    if (form.value.match_type !== 'protocol' && form.value.match_type !== 'any') {
      form.value.match_type = 'protocol';
    }
  }
}

function selectPreset(p) {
  if (p.problem) return;
  form.value.match_type = 'preset';
  form.value.preset_id = p.id;
  const nextName = presetDisplayName(p);
  const matchesExistingAuto = !form.value.name || choices.value.some((x) => {
    const lbl = presetDisplayName(x);
    return form.value.name === lbl || form.value.name === x.name || form.value.name === x.label || form.value.name === x.id;
  });
  if (matchesExistingAuto) {
    form.value.name = nextName;
  }
  const m = metaFor(p.id);
  if (!isEditRule.value && (p.policy === 'direct' || m?.policy === 'direct')) {
    targetKey.value = 'direct';
  }
}

function toggleProtocol(val) {
  form.value.match_type = 'protocol';
  const list = Array.isArray(form.value.protocol) ? [...form.value.protocol] : [];
  const idx = list.indexOf(val);
  if (idx >= 0) list.splice(idx, 1);
  else list.push(val);
  form.value.protocol = list;
  if (!form.value.name && list.length) {
    form.value.name = list.map((x) => x.toUpperCase()).join('/');
  }
}

const portValidation = computed(() => validatePortExpr(form.value.port, { required: false }));

function buildDraftRule() {
  return {
    ...form.value,
    name: String(form.value.name || '').trim(),
    port: String(form.value.port || '').trim(),
    target: keyToTarget(targetKey.value, props.nodes, origTarget.value, props.nodeGroups),
  };
}

const flowSummary = computed(() => {
  const draft = buildDraftRule();
  const netLabel = NETWORK_OPTIONS.find((n) => n.value === draft.network)?.label || draft.network;
  const portLabel = draft.port ? `端口 ${draft.port}` : '全部端口';
  let matchLabel = draft.name || '未命名规则';
  if (draft.match_type === 'preset' && selectedPresetInfo.value) {
    const cnt = formatRuleCount({ id: draft.preset_id });
    matchLabel = `${draft.name || selectedPresetInfo.value.name}${cnt ? `（${cnt}）` : ''}`;
  } else if (draft.match_type === 'protocol') {
    matchLabel = `嗅探协议 ${(draft.protocol || []).map((x) => x.toUpperCase()).join('/') || '未选'}`;
  } else if (draft.match_type === 'any') {
    matchLabel = '任意目标流量';
  }
  const resolved = resolveNodeTarget(draft.target, props.nodes, props.currentNode, [], props.nodeGroups, props.mainTarget);
  const outLabel = resolved.kind === 'main'
    ? (resolved.isVirtualMain ? `主节点（⚡ ${resolved.label}）` : `主节点（${resolved.label}）`)
    : resolved.kind === 'group' ? `⚡ ${resolved.label}` : resolved.label;
  return { matchLabel, scope: `${netLabel} · ${portLabel}`, outLabel };
});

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
        <button type="button" class="fss-icon-btn" aria-label="关闭弹窗" @click="emit('close')">×</button>
      </div>

      <!-- 3-Step Indicator for Rule Mode -->
      <div v-if="mode === 'rule'" class="fss-stepper" role="tablist" aria-label="分流规则配置步骤">
        <button type="button" class="fss-step-tab" :class="{ 'is-active': step === 1, done: step > 1 }" @click="goStep(1)">
          <span class="fss-step-num">1</span>
          <span>选择匹配目标</span>
        </button>
        <span class="fss-step-arr">›</span>
        <button type="button" class="fss-step-tab" :class="{ 'is-active': step === 2, done: step > 2 }" @click="goStep(2)">
          <span class="fss-step-num">2</span>
          <span>协议与端口</span>
        </button>
        <span class="fss-step-arr">›</span>
        <button type="button" class="fss-step-tab" :class="{ 'is-active': step === 3 }" @click="goStep(3)">
          <span class="fss-step-num">3</span>
          <span>目标出口与预览</span>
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
          <div class="fss-form-row">
            <label class="fss-form-label">{{ mode === 'outbound' ? '新目标出站' : '兜底出站' }}</label>
            <select v-model="targetKey" class="fss-select fss-flex-1">
              <option v-if="preservedTargetOption" :value="preservedTargetOption.key">{{ preservedTargetOption.label }}</option>
              <optgroup label="基础策略">
                <option value="main" :disabled="Boolean(mainInfo.problem)">⭐ 当前主节点 ({{ mainInfo.optionLabel }})</option>
                <option value="direct">🟢 Xray直连 (DIRECT)</option>
                <option value="block">🔴 Xray屏蔽 (REJECT)</option>
              </optgroup>
              <optgroup v-if="nodeGroups.length" label="⚡ 虚拟节点（自动容灾 / 优选 / 手动选择）">
                <option
                  v-for="g in nodeGroups"
                  :key="g.id"
                  :value="`group:${g.id}`"
                >
                  ⚡ {{ g.name || g.id }} [{{ getGroupStrategyInfo(g.strategy).shortLabel }}]
                </option>
              </optgroup>
              <optgroup label="指定代理节点">
                <option
                  v-for="n in nodes"
                  :key="n.id"
                  :value="n.identity ? `node:${n.id}@${n.identity}` : `node:${n.id}`"
                  :disabled="Boolean(fixedNodeProblem(n))"
                >
                  {{ n.name }} [{{ n.typeName }}]{{ n.latency ? ` · ${n.latency}ms` : '' }}{{ fixedNodeProblem(n) ? ' · ' + fixedNodeProblem(n) : '' }}
                </option>
              </optgroup>
            </select>
          </div>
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

        <!-- Rule Step 1: Match Target + Dual-Pane Rule Encyclopedia -->
        <template v-else-if="step === 1">
          <div class="fss-source-tabs">
            <button type="button" class="fss-seg-btn" :class="{ 'is-active': sourceTab === 'builtin' }" @click="switchSourceTab('builtin')">
              内置规则集 ({{ builtinPresets.length }})
            </button>
            <button type="button" class="fss-seg-btn" :class="{ 'is-active': sourceTab === 'custom' }" @click="switchSourceTab('custom')">
              定制规则集 ({{ customPresets.length }})
            </button>
            <button type="button" class="fss-seg-btn" :class="{ 'is-active': sourceTab === 'proto' }" @click="switchSourceTab('proto')">
              协议嗅探 / 任意流量
            </button>
          </div>

          <!-- Dual-Pane Rule Encyclopedia -->
          <div v-if="sourceTab === 'builtin' || sourceTab === 'custom'" class="fss-ency">
            <div class="fss-ency-left">
              <input
                v-model="presetSearch"
                class="fss-input fss-ency-search"
                placeholder="搜索规则名 / ID / 用途..."
                aria-label="搜索规则集"
              />
              <div class="fss-ency-list" role="listbox" aria-label="规则合集列表">
                <button
                  v-for="p in filteredPresetList"
                  :key="p.id"
                  type="button"
                  role="option"
                  class="fss-ency-item"
                  :class="{ 'is-active': form.match_type === 'preset' && form.preset_id === p.id, disabled: Boolean(p.problem) }"
                  :aria-selected="form.match_type === 'preset' && form.preset_id === p.id"
                  :disabled="Boolean(p.problem)"
                  @click="selectPreset(p)"
                >
                  <div class="fss-ency-item-top">
                    <span class="fss-ency-name">{{ presetDisplayName(p) }}</span>
                    <span class="fss-policy-dot" :class="(metaFor(p.id)?.policy || p.policy) === 'direct' ? 'is-direct' : 'is-proxy'">
                      {{ (metaFor(p.id)?.policy || p.policy) === 'direct' ? '推荐直连' : '代理' }}
                    </span>
                  </div>
                  <div class="fss-ency-item-sub">
                    <span class="fss-mono">{{ p.id }}</span>
                    <span v-if="formatRuleCount(p)">{{ formatRuleCount(p) }}</span>
                  </div>
                </button>
                <div v-if="!filteredPresetList.length" class="fss-ency-empty">
                  {{ sourceTab === 'custom' ? '暂无定制规则集，请先在顶部「定制规则」中创建' : '未找到匹配的内置规则集' }}
                </div>
              </div>
            </div>

            <div class="fss-ency-right">
              <template v-if="selectedPresetInfo">
                <div class="fss-detail-head">
                  <strong>{{ selectedPresetInfo.name }}</strong>
                  <span class="fss-mono fss-detail-id">{{ selectedPresetInfo.id }}</span>
                  <span class="fss-badge" :class="selectedPresetInfo.policy === 'direct' ? 'fss-badge--direct' : 'fss-badge--proxy'">
                    {{ selectedPresetInfo.policy === 'direct' ? '直连推荐' : '代理规则' }}
                  </span>
                </div>
                <div v-if="selectedPresetInfo.missing" class="fss-warn-inline">
                  ⚠️ 当前规则库中找不到此规则集，请从左侧重新选择。
                </div>
                <p class="fss-detail-desc">{{ selectedPresetInfo.description }}</p>
                <div class="fss-detail-stats">
                  <span class="fss-stat-chip">域名规则：<strong>{{ selectedPresetInfo.siteCount }}</strong> 条</span>
                  <span class="fss-stat-chip">IP 段规则：<strong>{{ selectedPresetInfo.ipCount }}</strong> 条</span>
                  <span v-if="metaDate" class="fss-stat-chip">更新：{{ metaDate }}</span>
                </div>
                <div v-if="selectedPresetInfo.sources.length" class="fss-detail-sources">
                  <div class="fss-src-title">上游规则来源（点击可核验）：</div>
                  <a
                    v-for="u in selectedPresetInfo.sources"
                    :key="u"
                    class="fss-src-link fss-mono"
                    :href="u"
                    target="_blank"
                    rel="noopener noreferrer"
                    :title="u"
                  >
                    ↗ {{ shortUrl(u) }}
                  </a>
                </div>
              </template>
              <div v-else class="fss-detail-placeholder">
                <div class="fss-detail-ph-ico">📚</div>
                <div>请从左侧选择一个规则合集</div>
                <span>右侧将展示该规则集的功能说明、域名/IP 条数及上游来源链接</span>
              </div>
            </div>
          </div>

          <!-- Protocol Sniff / Any Traffic Tab -->
          <div v-else class="fss-proto-pane">
            <div class="fss-seg">
              <button type="button" class="fss-seg-btn" :class="{ 'is-active': form.match_type === 'protocol' }" @click="form.match_type = 'protocol'">
                按 Xray 嗅探协议匹配
              </button>
              <button type="button" class="fss-seg-btn" :class="{ 'is-active': form.match_type === 'any' }" @click="form.match_type = 'any'">
                任意目标（配合端口/TCP·UDP 使用）
              </button>
            </div>
            <div v-if="form.match_type === 'protocol'" class="fss-check-wrap">
              <label v-for="po in PROTOCOL_OPTIONS" :key="po.value" class="fss-check-pill">
                <input type="checkbox" :checked="form.protocol.includes(po.value)" @change="toggleProtocol(po.value)" />
                <span>{{ po.label }}</span>
              </label>
            </div>
            <div v-else-if="form.match_type === 'any'" class="fss-tip-inline">
              匹配进入该策略 Xray 入站的任意目标流量，常与下一步中的「仅 UDP」或「特定端口段」组合使用。
            </div>
            <div v-else-if="form.match_type === 'custom'" class="fss-tip-inline">
              已保留该规则原有的内联自定义域名/IP 内容。新规则推荐在「定制规则」统一管理。
            </div>
          </div>

          <div class="fss-form-row">
            <label class="fss-form-label">规则名称</label>
            <input v-model="form.name" class="fss-input fss-flex-1" placeholder="如：AI 服务 / YouTube / BitTorrent" />
            <label class="fss-pause-toggle">
              <input v-model="form.enabled" type="checkbox" />
              <span>启用匹配</span>
            </label>
          </div>
        </template>

        <!-- Rule Step 2: Network & Port Scope -->
        <template v-else-if="step === 2">
          <div class="fss-step-lead">限定此规则生效的传输层协议与目标端口（默认全放行，适合绝大多数域名分流）：</div>

          <div class="fss-sub-block">
            <div class="fss-sub-title">传输层协议</div>
            <div class="fss-net-grid">
              <button
                v-for="no in NETWORK_OPTIONS"
                :key="no.value"
                type="button"
                class="fss-net-card"
                :class="{ 'is-active': form.network === no.value }"
                @click="form.network = no.value"
              >
                <strong>{{ no.label }}</strong>
                <span>{{ no.value === 'tcp,udp' ? '默认推荐，同时覆盖网页与视频/QUIC/BT' : no.value === 'tcp' ? '仅限 TCP 连接（HTTP/HTTPS/SSH）' : '仅限 UDP 数据报（游戏/语音/QUIC）' }}</span>
              </button>
            </div>
            <div v-if="cardGate?.udp === false && form.network === 'udp'" class="fss-warn-inline">
              ⚠️ 提示：当前策略卡的入口闸门已关闭「UDP 代理」，仅 UDP 规则不会收到外部 UDP 流量。
            </div>
          </div>

          <div class="fss-sub-block">
            <div class="fss-sub-title">目标端口</div>
            <input
              v-model="form.port"
              class="fss-input fss-mono"
              :class="{ 'is-invalid': !portValidation.ok }"
              placeholder="留空表示全部端口，例如 443、80,443 或 50000-65535"
            />
            <div v-if="!portValidation.ok" class="fss-field-err">{{ portValidation.reason }}</div>
            <div class="fss-port-quick">
              <button
                v-for="pp in RULE_PORT_PRESETS"
                :key="pp.label"
                type="button"
                class="fss-btn fss-btn--xs"
                :class="{ 'is-active-chip': form.port === pp.value }"
                @click="form.port = pp.value"
              >{{ pp.label }}</button>
            </div>
          </div>
        </template>

        <!-- Rule Step 3: Target Outbound & Live Flow Preview -->
        <template v-else>
          <div class="fss-flow-preview">
            <span class="fss-fp-tag">命中条件</span>
            <strong>{{ flowSummary.matchLabel }}</strong>
            <span class="fss-fp-scope">({{ flowSummary.scope }})</span>
            <span class="fss-fp-arr">──►</span>
            <span class="fss-fp-out">{{ flowSummary.outLabel }}</span>
          </div>

          <div class="fss-form-row">
            <label class="fss-form-label">目标出站</label>
            <select v-model="targetKey" class="fss-select fss-flex-1">
              <option v-if="preservedTargetOption" :value="preservedTargetOption.key">{{ preservedTargetOption.label }}</option>
              <optgroup label="基础策略">
                <option value="main" :disabled="Boolean(mainInfo.problem)">⭐ 当前主节点 ({{ mainInfo.optionLabel }})</option>
                <option value="direct">🟢 Xray直连 (DIRECT)</option>
                <option value="block">🔴 Xray屏蔽 (REJECT)</option>
              </optgroup>
              <optgroup v-if="nodeGroups.length" label="⚡ 虚拟节点（自动容灾 / 优选 / 手动选择）">
                <option
                  v-for="g in nodeGroups"
                  :key="g.id"
                  :value="`group:${g.id}`"
                >
                  ⚡ {{ g.name || g.id }} [{{ getGroupStrategyInfo(g.strategy).shortLabel }}]
                </option>
              </optgroup>
              <optgroup label="指定代理节点">
                <option
                  v-for="n in nodes"
                  :key="n.id"
                  :value="n.identity ? `node:${n.id}@${n.identity}` : `node:${n.id}`"
                  :disabled="Boolean(fixedNodeProblem(n))"
                >
                  {{ n.name }} [{{ n.typeName }}]{{ n.latency ? ` · ${n.latency}ms` : '' }}{{ fixedNodeProblem(n) ? ' · ' + fixedNodeProblem(n) : '' }}
                </option>
              </optgroup>
            </select>
          </div>

          <div class="fss-json-preview">
            <div class="fss-json-head">
              <button type="button" class="fss-json-toggle" :aria-expanded="showJsonPreview" @click="showJsonPreview = !showJsonPreview">
                <span>{{ showJsonPreview ? '▾' : '▸' }}</span>
                <span>查看实际生成的 {{ physicalPreviewRules.length }} 条 Xray 物理规则（示意）</span>
              </button>
              <button v-if="showJsonPreview" type="button" class="fss-btn fss-btn--xs" @click="copyPreviewJson">{{ copied ? '已复制' : '复制 JSON' }}</button>
            </div>
            <pre v-if="showJsonPreview" class="fss-mono">{{ previewJson }}</pre>
          </div>
        </template>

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
  backdrop-filter: blur(4px);
}
.fss-modal {
  position: fixed;
  width: min(560px, calc(100vw - 24px));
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
.fss-modal.is-wide { width: min(680px, calc(100vw - 24px)); }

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
  gap: 6px;
  padding: 8px 14px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  overflow-x: auto;
}
.fss-step-tab {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 4px 9px;
  border-radius: var(--fss-radius-pill);
  border: 1px solid transparent;
  background: transparent;
  color: var(--fss-text-3);
  font-family: inherit;
  font-size: 11.5px;
  cursor: pointer;
  white-space: nowrap;
}
.fss-step-tab.is-active {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
}
.fss-step-tab.done { color: var(--fss-text-2); }
.fss-step-num {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 17px;
  height: 17px;
  border-radius: 50%;
  background: rgba(255, 255, 255, 0.08);
  font-size: 10.5px;
  font-weight: 700;
}
.fss-step-tab.is-active .fss-step-num { background: var(--fss-primary-bg); color: var(--fss-primary-fg); }
.fss-step-tab.done .fss-step-num { background: var(--fss-direct-soft); color: var(--fss-direct-text); }
.fss-step-arr { color: var(--fss-text-3); font-size: 13px; }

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

.fss-source-tabs { display: flex; gap: 5px; flex-wrap: wrap; }
.fss-seg { display: inline-flex; gap: 5px; flex-wrap: wrap; }
.fss-seg-btn {
  height: 27px;
  padding: 0 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text-2);
  font-family: inherit;
  font-size: 11.5px;
  cursor: pointer;
}
.fss-seg-btn.is-active {
  border-color: var(--fss-brand);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
}

/* Dual-Pane Rule Encyclopedia */
.fss-ency {
  display: grid;
  grid-template-columns: 248px minmax(0, 1fr);
  gap: 9px;
  min-height: 248px;
}
.fss-ency-left {
  display: flex;
  flex-direction: column;
  gap: 6px;
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  padding: 6px;
  min-height: 0;
}
.fss-ency-search { height: 26px; font-size: 11.5px; width: 100%; }
.fss-ency-list {
  height: 224px;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 3px;
}
.fss-ency-item {
  flex-shrink: 0;
  text-align: left;
  padding: 6px 8px;
  border-radius: 5px;
  border: 1px solid transparent;
  background: transparent;
  color: var(--fss-text);
  font-family: inherit;
  cursor: pointer;
  display: flex;
  flex-direction: column;
  gap: 2px;
}
.fss-ency-item:hover:not(:disabled) { background: var(--fss-surface-hover); }
.fss-ency-item.is-active {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
}
.fss-ency-item.disabled { opacity: 0.45; cursor: not-allowed; }
.fss-ency-item-top {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 5px;
  font-size: 12px;
  font-weight: 500;
}
.fss-ency-name { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.fss-policy-dot {
  flex: none;
  font-size: 9.5px;
  padding: 0 5px;
  border-radius: var(--fss-radius-pill);
}
.fss-policy-dot.is-direct { background: var(--fss-direct-soft); color: var(--fss-direct-text); }
.fss-policy-dot.is-proxy { background: var(--fss-proxy-soft); color: var(--fss-proxy-text); }
.fss-ency-item-sub {
  display: flex;
  justify-content: space-between;
  gap: 6px;
  font-size: 10px;
  color: var(--fss-text-3);
}
.fss-ency-empty {
  padding: 18px 8px;
  text-align: center;
  font-size: 11px;
  color: var(--fss-text-3);
}

.fss-ency-right {
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface);
  padding: 11px 12px;
  display: flex;
  flex-direction: column;
  gap: 9px;
  overflow-y: auto;
  max-height: 266px;
}
.fss-detail-head {
  display: flex;
  align-items: center;
  gap: 7px;
  flex-wrap: wrap;
  font-size: 13.5px;
}
.fss-detail-id {
  font-size: 11px;
  color: var(--fss-text-3);
  padding: 1px 6px;
  border-radius: 4px;
  background: var(--fss-surface-2);
}
.fss-detail-desc {
  margin: 0;
  font-size: 12px;
  color: var(--fss-text-2);
  line-height: 1.55;
}
.fss-detail-stats {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}
.fss-stat-chip {
  padding: 3px 8px;
  border-radius: 5px;
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  font-size: 11px;
  color: var(--fss-text-2);
}
.fss-detail-sources {
  display: flex;
  flex-direction: column;
  gap: 4px;
  padding-top: 4px;
  border-top: 1px dashed var(--fss-border);
}
.fss-src-title { font-size: 11px; color: var(--fss-text-3); }
.fss-src-link {
  font-size: 11px;
  color: var(--fss-brand-text);
  text-decoration: none;
  word-break: break-all;
}
.fss-src-link:hover { text-decoration: underline; }
.fss-detail-placeholder {
  margin: auto;
  text-align: center;
  color: var(--fss-text-3);
  display: flex;
  flex-direction: column;
  gap: 5px;
  font-size: 12px;
}
.fss-detail-ph-ico { font-size: 24px; }
.fss-detail-placeholder span { font-size: 11px; }

.fss-proto-pane {
  padding: 10px;
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  display: flex;
  flex-direction: column;
  gap: 9px;
}
.fss-check-wrap { display: flex; flex-wrap: wrap; gap: 6px; }
.fss-check-pill {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 5px 9px;
  border-radius: 5px;
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  font-size: 11.5px;
  cursor: pointer;
}
.fss-tip-inline { font-size: 11.5px; color: var(--fss-text-2); line-height: 1.5; }
.fss-warn-inline {
  padding: 6px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-warn-border);
  background: var(--fss-warn-soft);
  font-size: 11px;
}

.fss-step-lead { font-size: 11.5px; color: var(--fss-text-2); }
.fss-sub-block {
  display: flex;
  flex-direction: column;
  gap: 7px;
  padding: 10px;
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
}
.fss-sub-title { font-size: 12px; font-weight: 600; color: var(--fss-text); }
.fss-net-grid {
  display: grid;
  grid-template-columns: repeat(3, 1fr);
  gap: 6px;
}
.fss-net-card {
  text-align: left;
  padding: 8px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  color: var(--fss-text);
  font-family: inherit;
  cursor: pointer;
  display: flex;
  flex-direction: column;
  gap: 3px;
  font-size: 11.5px;
}
.fss-net-card span { font-size: 10.5px; color: var(--fss-text-3); line-height: 1.38; }
.fss-net-card.is-active {
  border-color: var(--fss-brand);
  background: var(--fss-brand-soft);
}
.fss-port-quick { display: flex; flex-wrap: wrap; gap: 5px; }
.is-active-chip {
  border-color: var(--fss-brand);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
}

.fss-flow-preview {
  display: flex;
  align-items: center;
  gap: 7px;
  flex-wrap: wrap;
  padding: 9px 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-brand-border);
  background: var(--fss-brand-soft);
  font-size: 12px;
}
.fss-fp-tag {
  font-size: 10px;
  padding: 1px 6px;
  border-radius: 4px;
  background: var(--fss-surface);
  color: var(--fss-text-2);
}
.fss-fp-scope { font-size: 11px; color: var(--fss-text-2); }
.fss-fp-arr { color: var(--fss-brand-text); font-weight: 700; }
.fss-fp-out { font-weight: 600; color: var(--fss-brand-text); }

.fss-form-row {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
}
.fss-form-label { width: 68px; flex: none; font-size: 12px; color: var(--fss-text-2); }
.fss-flex-1 { flex: 1; min-width: 160px; }
.fss-pause-toggle {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 11.5px;
  color: var(--fss-text);
  cursor: pointer;
}
.fss-field-err { font-size: 10.5px; color: var(--fss-block-text); }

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
.fss-json-toggle:hover { color: var(--fss-text); }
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
.fss-outbound-scope {
  display: flex;
  flex-direction: column;
  gap: 4px;
  padding: 8px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-brand-border);
  background: var(--fss-brand-soft);
  font-size: 11.5px;
  line-height: 1.45;
  color: var(--fss-text);
}
.fss-outbound-scope.is-err {
  border-color: var(--fss-warn-border);
  background: var(--fss-warn-soft);
}
.fss-outbound-scope-title {
  display: flex;
  align-items: center;
  gap: 5px;
  flex-wrap: wrap;
}
.fss-outbound-scope-err {
  color: var(--fss-warn-text);
  font-size: 11px;
}
.fss-outbound-scope-desc {
  color: var(--fss-text-2);
  font-size: 11px;
}
.fss-modal-foot {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 9px 14px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}
.fss-foot-spacer { flex: 1; }

@media (max-width: 580px) {
  .fss-ency { grid-template-columns: 1fr; }
  .fss-ency-list { height: 150px; }
  .fss-net-grid { grid-template-columns: 1fr; }
  .fss-form-label { width: 100%; }
}
</style>
