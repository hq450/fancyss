<script setup>
import { ref, computed, inject, watch } from 'vue';
import HintLabel from './HintLabel.vue';
import FssIcon from './FssIcon.vue';
import {
  DEFAULT_GROUP_PROBE,
  GROUP_CONNECTIVITY_URL_OPTIONS,
  GROUP_FALLBACK_MODES,
  GROUP_PROBE_URL_OPTIONS,
  GROUP_PROTOCOL_OPTIONS,
  GROUP_STRATEGIES,
  createNodeGroup,
  evaluateGroupMembers,
  fixedNodeProblem,
  getGroupMemberCap,
  getGroupStrategyInfo,
  isNodeEligibleForGroup,
  keyToTarget,
  nodeProtocolKey,
  targetToKey,
} from '../shunt/schema.js';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';

const props = defineProps({
  open: { type: Boolean, default: false },
  editGroup: { type: Object, default: null },
  existingGroups: { type: Array, default: () => [] },
  nodes: { type: Array, default: () => [] },
  nodeSections: { type: Array, default: () => [] },
  currentNode: { type: Object, default: null },
  capabilities: { type: Object, default: null },
  limits: { type: Object, default: null },
  saving: { type: Boolean, default: false },
});

const emit = defineEmits(['close', 'save']);
const skin = inject('fssSkin', ref('ASUSWRT'));

const modalRef = ref(null);
useModalA11y(() => props.open, modalRef, () => emit('close'));

const step = ref(1);
const form = ref(createNodeGroup());
const autoNamed = ref(false);
const fallbackTargetKey = ref('main');
const selectedMemberId = ref('');
// Ephemeral one-shot Step 2 filter controls (never saved into the virtual node profile)
const groupFilter = ref('');
const protoFilter = ref('');
const includeRegex = ref('');
const errorMsg = ref('');

const { modalStyle } = usePluginModalPosition(() => props.open, modalRef, {
  fallbackWidth: 740,
  matchViewportWidth: true,
  verticalAnchor: 'center',
  maxHeightRatio: 0.88,
  fixedHeight: 620,
  watchSources: () => step.value,
});

const isEdit = computed(() => Boolean(props.editGroup?.id));
const maxMembersCap = computed(() => getGroupMemberCap(form.value.strategy, props.limits));

const REGION_PRESETS = [
  { label: '香港', pattern: '香港|HK|Hong\\s*Kong' },
  { label: '新加坡', pattern: '新加坡|狮城|SG|Singapore' },
  { label: '日本', pattern: '日本|东京|大阪|JP|Japan' },
  { label: '美国', pattern: '美国|洛杉矶|硅谷|US|USA|United\\s*States' },
  { label: '台湾', pattern: '台湾|台北|TW|Taiwan' },
  { label: '港台新日', pattern: '香港|台湾|新加坡|日本|HK|TW|SG|JP' },
];

// Unified node list ordered by host sections (本地节点 first, then each airport
// subscription using the user's configured airport alias). Merges full catalog
// metadata from props.nodes with props.nodeSections so all router nodes remain
// selectable even if background catalog hydration is still in flight.
const mergedNodes = computed(() => {
  const sections = Array.isArray(props.nodeSections) ? props.nodeSections : [];
  const catalogList = Array.isArray(props.nodes) ? props.nodes : [];
  if (!sections.length) {
    return catalogList.map((n) => {
      const g = String(n.group || '').trim();
      return {
        ...n,
        sourceKey: g || '__local__',
        sourceLabel: g || '本地节点',
        isSubscribeSource: Boolean(g),
      };
    });
  }
  const byId = new Map(catalogList.map((n) => [String(n.id), n]));
  const out = [];
  const seen = new Set();
  for (const sec of sections) {
    const isSub = Boolean(sec.isSubscribe);
    const sourceKey = isSub ? String(sec.key || `sub:${sec.label || ''}`) : '__local__';
    const sourceLabel = isSub ? String(sec.label || '订阅节点') : '本地节点';
    for (const hn of sec.nodes || []) {
      const nid = String(hn.id || '');
      if (!nid || seen.has(nid)) continue;
      seen.add(nid);
      const cat = byId.get(nid);
      out.push(
        cat
          ? {
              ...cat,
              latency: cat.latency || hn.latency || '',
              sourceKey,
              sourceLabel,
              isSubscribeSource: isSub,
            }
          : {
              id: nid,
              identity: String(hn.identity || ''),
              name: String(hn.name || `节点 #${nid}`),
              type: Number(hn.type),
              typeName: String(hn.typeLabel || ''),
              group: sourceLabel,
              ss_obfs: String(hn.ss_obfs || ''),
              shuntSupported: hn.shuntSupported !== false,
              cfgErr: hn.cfgErr || null,
              latency: hn.latency || '',
              sourceKey,
              sourceLabel,
              isSubscribeSource: isSub,
            }
      );
    }
  }
  for (const n of catalogList) {
    const nid = String(n.id || '');
    if (!nid || seen.has(nid)) continue;
    seen.add(nid);
    const g = String(n.group || '').trim();
    out.push({
      ...n,
      sourceKey: g || '__local__',
      sourceLabel: g || '本地节点',
      isSubscribeSource: Boolean(g),
    });
  }
  return out;
});

const sourceGroupOptions = computed(() => {
  const counts = new Map();
  const labels = new Map();
  const order = [];
  let localCount = 0;
  for (const n of mergedNodes.value) {
    if (n.sourceKey === '__local__') {
      localCount += 1;
    } else {
      if (!counts.has(n.sourceKey)) {
        counts.set(n.sourceKey, 0);
        labels.set(n.sourceKey, n.sourceLabel);
        order.push(n.sourceKey);
      }
      counts.set(n.sourceKey, counts.get(n.sourceKey) + 1);
    }
  }
  const out = order.map((k) => ({ value: k, label: labels.get(k), count: counts.get(k) }));
  if (localCount > 0) out.unshift({ value: '__local__', label: '本地节点', count: localCount });
  return out;
});

const eligibleNodes = computed(() =>
  mergedNodes.value.map((n) => ({
    ...n,
    eligible: isNodeEligibleForGroup(n, props.capabilities),
    problem: isNodeEligibleForGroup(n, props.capabilities) ? '' : (fixedNodeProblem(n) || '暂不支持加入虚拟节点'),
    protoKey: nodeProtocolKey(n),
  }))
);

const availableProtoOptions = computed(() => {
  const present = new Set(eligibleNodes.value.map((n) => n.protoKey));
  return GROUP_PROTOCOL_OPTIONS.filter((po) => present.has(po.value));
});

const includeRegexState = computed(() => {
  const raw = includeRegex.value.trim();
  if (!raw) return { re: null, error: '' };
  try {
    return { re: new RegExp(raw, 'i'), error: '' };
  } catch (e) {
    return { re: null, error: `正则语法错误：${e.message}` };
  }
});

const hasActiveFilter = computed(() => Boolean(groupFilter.value || protoFilter.value || includeRegex.value.trim()));

const filteredNodes = computed(() => {
  if (includeRegexState.value.error) return [];
  const gf = groupFilter.value;
  const pf = protoFilter.value;
  const re = includeRegexState.value.re;
  return eligibleNodes.value.filter((n) => {
    if (gf && n.sourceKey !== gf) return false;
    if (pf && n.protoKey !== pf) return false;
    if (re && !re.test(String(n.name || ''))) return false;
    return true;
  });
});

const selectedMemberIds = computed(() => new Set((form.value.members || []).map((m) => String(m.node_id || ''))));

const filteredEligibleAddList = computed(() =>
  filteredNodes.value.filter((n) => n.eligible && !selectedMemberIds.value.has(String(n.id)))
);

const livePreview = computed(() =>
  evaluateGroupMembers(form.value, mergedNodes.value, {
    capabilities: props.capabilities,
    limits: props.limits || undefined,
  })
);

const isManualStrategy = computed(() => form.value.strategy === 'manual');
const isLeastLoadStrategy = computed(() => form.value.strategy === 'least_load');
const strategyInfo = computed(() => getGroupStrategyInfo(form.value.strategy));
const isCustomProbeUrl = computed(() =>
  Boolean(form.value.probe?.url && !GROUP_PROBE_URL_OPTIONS.some((o) => o.value === form.value.probe.url))
);
const isCustomConnectivityUrl = computed(() =>
  Boolean(form.value.probe?.connectivity && !GROUP_CONNECTIVITY_URL_OPTIONS.some((o) => o.value === form.value.probe.connectivity))
);

watch(
  () => [props.open, props.editGroup],
  () => {
    if (!props.open) return;
    errorMsg.value = '';
    autoNamed.value = false;
    groupFilter.value = '';
    protoFilter.value = '';
    includeRegex.value = '';
    step.value = 1;
    const base = props.editGroup
      ? createNodeGroup(JSON.parse(JSON.stringify(props.editGroup)))
      : createNodeGroup({
          name: '',
          strategy: 'least_load',
          members: [],
          probe: { ...DEFAULT_GROUP_PROBE },
          fallback_mode: 'first_member',
        });
    form.value = base;
    selectedMemberId.value = String(base.selected_member?.node_id || base.members?.[0]?.node_id || '');
    fallbackTargetKey.value = base.fallback_mode === 'node' && base.fallback_target
      ? targetToKey(base.fallback_target)
      : 'main';
  },
  { immediate: true }
);

function generateDefaultGroupName(strategy) {
  const base = getGroupStrategyInfo(strategy).label || '综合优选';
  const curId = isEdit.value ? String(form.value.id || '') : '';
  const used = new Set(
    (props.existingGroups || [])
      .filter((g) => g && (!curId || String(g.id || '') !== curId))
      .map((g) => String(g.name || '').trim())
      .filter(Boolean)
  );
  if (!used.has(base)) return base;
  let seq = 2;
  while (used.has(`${base}-${seq}`)) seq += 1;
  return `${base}-${seq}`;
}

function ensureDefaultGroupName() {
  if (String(form.value.name || '').trim()) return;
  form.value.name = generateDefaultGroupName(form.value.strategy);
  autoNamed.value = true;
}

watch(
  () => form.value.strategy,
  (nextStrategy) => {
    if (autoNamed.value) {
      form.value.name = generateDefaultGroupName(nextStrategy);
    }
    if (form.value.members.length > maxMembersCap.value) {
      errorMsg.value = `当前已选 ${form.value.members.length} 个成员，超出「${strategyInfo.value.label}」成员上限（最多 ${maxMembersCap.value} 个），请在第二步移出多余成员。`;
    } else {
      errorMsg.value = '';
    }
  }
);

function selectStrategy(val) {
  form.value.strategy = val;
}

function toggleMemberNode(n) {
  if (!n.eligible) return;
  errorMsg.value = '';
  const list = form.value.members;
  const idx = list.findIndex((m) => String(m.node_id) === String(n.id));
  if (idx >= 0) {
    list.splice(idx, 1);
    return;
  }
  if (list.length >= maxMembersCap.value) {
    errorMsg.value = form.value.strategy === 'round_robin'
      ? `负载均衡虚拟节点最多包含 ${maxMembersCap.value} 个成员节点（单出口策略最高支持 ${Number(props.limits?.maxGroupMembers || 128)} 个）`
      : `当前策略最多包含 ${maxMembersCap.value} 个成员节点`;
    return;
  }
  list.push({
    node_id: String(n.id),
    identity: String(n.identity || ''),
    label_snapshot: String(n.name || ''),
  });
}

function selectAllFiltered() {
  errorMsg.value = '';
  const candidates = filteredEligibleAddList.value;
  if (!candidates.length) return;
  const cap = maxMembersCap.value;
  const remain = Math.max(0, cap - form.value.members.length);
  if (remain <= 0) {
    errorMsg.value = `已达到「${strategyInfo.value.label}」成员上限（最多 ${cap} 个），无法继续添加。`;
    return;
  }
  const toAdd = candidates.slice(0, remain);
  for (const n of toAdd) {
    form.value.members.push({
      node_id: String(n.id),
      identity: String(n.identity || ''),
      label_snapshot: String(n.name || ''),
    });
  }
  if (candidates.length > remain) {
    const skipped = candidates.length - remain;
    errorMsg.value = `已添加 ${toAdd.length} 个节点，达到「${strategyInfo.value.label}」上限（最多 ${cap} 个），其余 ${skipped} 个匹配节点未加入。`;
  }
}

function clearAllMembers() {
  errorMsg.value = '';
  form.value.members.splice(0, form.value.members.length);
}

function resetFilters() {
  groupFilter.value = '';
  protoFilter.value = '';
  includeRegex.value = '';
}

function applyRegionPreset(p) {
  if (includeRegex.value === p.pattern) {
    includeRegex.value = '';
    return;
  }
  includeRegex.value = p.pattern;
  if (!form.value.name) {
    form.value.name = `${p.label}${strategyInfo.value.shortLabel}`;
  }
}

function moveMember(idx, delta) {
  errorMsg.value = '';
  const list = form.value.members;
  const target = idx + delta;
  if (target < 0 || target >= list.length) return;
  const [item] = list.splice(idx, 1);
  list.splice(target, 0, item);
}

function removeMember(idx) {
  errorMsg.value = '';
  form.value.members.splice(idx, 1);
}

function memberDisplayName(m) {
  const found = mergedNodes.value.find((n) => String(n.id) === String(m.node_id) || (m.identity && n.identity === m.identity));
  return found?.name || m.label_snapshot || `节点 #${m.node_id || '?'}`;
}

function validateStep(s) {
  if (s === 1) {
    ensureDefaultGroupName();
    return '';
  }
  if (s === 2) {
    if (!form.value.members.length) return '请至少选择 1 个成员节点（容灾或优选建议选择 2 个以上）';
    if (form.value.members.length > maxMembersCap.value) {
      return `当前已选 ${form.value.members.length} 个成员，超出「${strategyInfo.value.label}」成员上限（最多 ${maxMembersCap.value} 个），请移出多余成员`;
    }
    if (!livePreview.value.validMembers.length) return '当前已选节点均不可用，请调整成员节点';
    return '';
  }
  const p = form.value.probe;
  if (!String(p.url || '').trim()) return '请选择健康探活 URL';
  if (p.connectivity && !/^https?:\/\//.test(String(p.connectivity).trim())) return '断网预检 URL 须以 http:// 或 https:// 开头';
  if (Number(p.interval_sec) < 15 || Number(p.interval_sec) > 600) return '探测间隔须在 15–600 秒之间';
  if (Number(p.timeout_ms) < 500 || Number(p.timeout_ms) > 15000) return '探测超时须在 500–15000 毫秒之间';
  if (Number(p.sampling) < 1 || Number(p.sampling) > 10) return '采样窗口须在 1–10 之间';
  if (isLeastLoadStrategy.value) {
    const maxRtt = Number(p.max_rtt_ms);
    if (!Number.isInteger(maxRtt) || (maxRtt !== 0 && (maxRtt < 100 || maxRtt > 15000))) {
      return '最大延迟门槛须为 0（不限制）或 100–15000 毫秒的整数';
    }
    const tol = Number(p.tolerance_pct);
    if (!Number.isInteger(tol) || tol < 0 || tol > 100) {
      return '最大失败容忍度须在 0–100% 之间';
    }
  }
  if (!isManualStrategy.value && form.value.fallback_mode === 'node') {
    const t = keyToTarget(fallbackTargetKey.value, mergedNodes.value);
    if (t.kind !== 'node' || !t.node_id) return '请选择一个有效的回退备用节点';
  }
  return '';
}

function goStep(target) {
  errorMsg.value = '';
  if (target > step.value) {
    for (let s = step.value; s < target; s++) {
      const err = validateStep(s);
      if (err) {
        errorMsg.value = err;
        step.value = s;
        return;
      }
    }
  }
  if (target === 3 && isManualStrategy.value) {
    const valid = livePreview.value.validMembers || [];
    if (valid.length && !valid.some((m) => String(m.nodeId) === String(selectedMemberId.value))) {
      selectedMemberId.value = String(valid[0].nodeId);
    }
  }
  step.value = target;
}

function submit() {
  if (props.saving) return;
  for (const s of [1, 2, 3]) {
    const err = validateStep(s);
    if (err) {
      errorMsg.value = err;
      step.value = s;
      return;
    }
  }
  let selectedMember = null;
  if (isManualStrategy.value) {
    const valid = livePreview.value.validMembers || [];
    const hit = valid.find((m) => String(m.nodeId) === String(selectedMemberId.value)) || valid[0] || null;
    if (hit) {
      selectedMember = {
        node_id: String(hit.nodeId),
        identity: String(hit.identity || ''),
        label_snapshot: String(hit.label || ''),
      };
    }
  }
  const payload = createNodeGroup({
    ...form.value,
    name: String(form.value.name || '').trim(),
    selected_member: selectedMember,
    fallback_target: form.value.fallback_mode === 'node' ? keyToTarget(fallbackTargetKey.value, mergedNodes.value) : null,
  });
  emit('save', payload);
}
</script>

<template>
  <Teleport to="body">
    <div v-if="open" class="fss-modal-portal" :data-fss-skin="skin">
      <div class="fss-modal-mask" @click.self="emit('close')">
        <div
          ref="modalRef"
          class="fss-modal fss-ge-modal"
          :style="modalStyle"
          role="dialog"
          aria-modal="true"
          :aria-label="isEdit ? '编辑虚拟节点' : '新建虚拟节点'"
          tabindex="-1"
        >
          <div class="fss-modal-head">
            <span class="fss-head-row">
              <FssIcon name="layers" size="md" />
              <span>{{ isEdit ? `编辑虚拟节点 · ${form.name || form.id}` : '新建虚拟节点' }}</span>
            </span>
            <button type="button" class="fss-icon-btn" aria-label="关闭弹窗" @click="emit('close')">
              <FssIcon name="x" size="sm" />
            </button>
          </div>

          <div class="fss-stepper" role="tablist" aria-label="虚拟节点配置步骤">
            <button type="button" class="fss-step-tab" :class="{ 'is-active': step === 1, done: step > 1 }" @click="goStep(1)">
              <span class="fss-step-num">{{ step > 1 ? '✓' : '1' }}</span>
              <span class="fss-step-text">名称与调度策略</span>
            </button>
            <span class="fss-step-line" :class="{ 'is-done': step > 1 }" aria-hidden="true" />
            <button type="button" class="fss-step-tab" :class="{ 'is-active': step === 2, done: step > 2 }" @click="goStep(2)">
              <span class="fss-step-num">{{ step > 2 ? '✓' : '2' }}</span>
              <span class="fss-step-text">成员选择与筛选</span>
            </button>
            <span class="fss-step-line" :class="{ 'is-done': step > 2 }" aria-hidden="true" />
            <button type="button" class="fss-step-tab" :class="{ 'is-active': step === 3 }" @click="goStep(3)">
              <span class="fss-step-num">3</span>
              <span class="fss-step-text">{{ isManualStrategy ? '默认出口与探活' : '探活与全挂兜底' }}</span>
            </button>
          </div>

          <div class="fss-modal-body" :class="{ 'is-step2': step === 2 }">
            <!-- STEP 1: Name & Strategy Grid -->
            <template v-if="step === 1">
              <div class="fss-kv-band">
                <span class="fss-kv-band-left">基本信息</span>
              </div>

              <div class="fss-kv-row">
                <div class="fss-kv-key">虚拟节点名称</div>
                <div class="fss-kv-val">
                  <input
                    v-model="form.name"
                    class="fss-input fss-ctrl-full"
                    placeholder="留空将自动以策略命名（如：综合优选），也可自定义"
                    maxlength="48"
                    autocomplete="off"
                    data-1p-ignore="true"
                    data-lpignore="true"
                    data-bwignore="true"
                    @input="autoNamed = false; errorMsg = ''"
                  />
                </div>
              </div>

              <div class="fss-kv-band">
                <span class="fss-kv-band-left"><HintLabel text="调度策略" hint-key="node_group_strategy" /></span>
              </div>

              <div class="fss-ge-pad">
                <div class="fss-strat-grid" role="radiogroup" aria-label="虚拟节点调度策略">
                  <div
                    v-for="s in GROUP_STRATEGIES"
                    :key="s.value"
                    role="radio"
                    :aria-checked="form.strategy === s.value"
                    tabindex="0"
                    class="fss-strat-card"
                    :class="{ 'is-active': form.strategy === s.value }"
                    @click="selectStrategy(s.value)"
                    @keydown.enter.prevent="selectStrategy(s.value)"
                    @keydown.space.prevent="selectStrategy(s.value)"
                  >
                    <div class="fss-strat-top">
                      <div class="fss-strat-title-wrap">
                        <strong>{{ s.label }}</strong>
                        <HintLabel
                          text=""
                          :hint-key="`vnode_strategy_${s.value}`"
                          :title="`查看「${s.label}」策略详细说明`"
                        />
                      </div>
                      <span class="fss-badge" :class="form.strategy === s.value ? 'fss-badge--purple' : 'fss-badge--muted'">{{ s.badge }}</span>
                    </div>
                    <p class="fss-strat-desc">{{ s.desc }}</p>
                  </div>
                </div>
              </div>
            </template>

            <!-- STEP 2: Unified Member Picker with Ephemeral Source / Protocol / Include Regex Filters -->
            <div v-else-if="step === 2" class="fss-ge-step2">
              <div class="fss-filter-panel">
                <div class="fss-filter-row">
                  <select
                    v-if="sourceGroupOptions.length"
                    v-model="groupFilter"
                    class="fss-select fss-filter-src"
                    aria-label="按节点来源筛选"
                  >
                    <option value="">全部来源 ({{ mergedNodes.length }})</option>
                    <option v-for="g in sourceGroupOptions" :key="g.value" :value="g.value">{{ g.label }} ({{ g.count }})</option>
                  </select>
                  <select
                    v-if="availableProtoOptions.length"
                    v-model="protoFilter"
                    class="fss-select fss-filter-proto"
                    aria-label="按协议筛选"
                  >
                    <option value="">全部协议</option>
                    <option v-for="po in availableProtoOptions" :key="po.value" :value="po.value">{{ po.label }}</option>
                  </select>
                  <div class="fss-regex-wrap">
                    <div class="fss-regex-field" :class="{ 'is-invalid': Boolean(includeRegexState.error) }">
                      <input
                        v-model="includeRegex"
                        class="fss-input fss-regex-input fss-mono"
                        placeholder="关键词或正则，如：香港|HK（一次性筛选）"
                        autocomplete="off"
                        data-1p-ignore="true"
                        data-lpignore="true"
                        data-bwignore="true"
                      />
                      <button
                        v-if="includeRegex"
                        type="button"
                        class="fss-regex-clear"
                        title="清空搜索与正则"
                        aria-label="清空搜索"
                        @click="includeRegex = ''"
                      >×</button>
                    </div>
                    <HintLabel
                      text=""
                      hint-key="node_group_regex"
                      title="查看快捷正则筛选说明"
                    />
                  </div>
                </div>

                <div class="fss-filter-sub">
                  <div class="fss-filter-quick">
                    <span class="fss-filter-quick-lbl">常用</span>
                    <div class="fss-chip-pool">
                      <button
                        v-for="rp in REGION_PRESETS"
                        :key="rp.label"
                        type="button"
                        class="fss-qchip"
                        :class="{ 'is-active': includeRegex === rp.pattern }"
                        @click="applyRegionPreset(rp)"
                      >{{ rp.label }}</button>
                    </div>
                  </div>
                  <div class="fss-filter-actions">
                    <button
                      v-if="hasActiveFilter"
                      type="button"
                      class="fss-btn fss-btn--xs fss-btn--ghost"
                      title="重置全部筛选条件"
                      @click="resetFilters"
                    >重置</button>
                    <button
                      type="button"
                      class="fss-btn fss-btn--xs fss-btn--primary"
                      :disabled="!filteredEligibleAddList.length"
                      :title="filteredEligibleAddList.length ? `将当前筛选出的 ${filteredEligibleAddList.length} 个未选可用节点全部加入右侧` : '当前筛选结果均已加入或无可用节点'"
                      @click="selectAllFiltered"
                    >全选筛选{{ filteredEligibleAddList.length ? ` (+${filteredEligibleAddList.length})` : '' }}</button>
                  </div>
                </div>

                <div v-if="includeRegexState.error" class="fss-regex-err-row" role="alert">
                  <FssIcon name="warn" size="xs" />
                  <span>{{ includeRegexState.error }}</span>
                </div>
              </div>

              <div class="fss-manual-grid">
                <div class="fss-manual-col">
                  <div class="fss-manual-head">
                    <span>候选节点（{{ hasActiveFilter ? `匹配 ${filteredNodes.length} / 共 ${mergedNodes.length}` : `共 ${filteredNodes.length} 个` }}）</span>
                    <span class="fss-manual-hint">点击勾选或取消加入右侧</span>
                  </div>
                  <div class="fss-node-pick-list">
                    <button
                      v-for="n in filteredNodes"
                      :key="n.id"
                      type="button"
                      class="fss-pick-row"
                      :class="{ selected: selectedMemberIds.has(String(n.id)), disabled: !n.eligible }"
                      :disabled="!n.eligible"
                      :title="n.problem || `[${n.sourceLabel}] ${n.name} (${n.typeName || n.protoKey})`"
                      @click="toggleMemberNode(n)"
                    >
                      <span class="fss-pick-check">{{ selectedMemberIds.has(String(n.id)) ? '✓' : '+' }}</span>
                      <span class="fss-pick-name">{{ n.name }}</span>
                      <span class="fss-pick-meta">
                        <span v-if="!groupFilter && sourceGroupOptions.length > 1" class="fss-pick-src" :title="n.sourceLabel">{{ n.sourceLabel }}</span>
                        <span class="fss-pick-proto">{{ n.typeName || n.protoKey }}</span>
                        <span v-if="n.latency && /^\d+$/.test(String(n.latency))" class="fss-mono">{{ n.latency }}ms</span>
                      </span>
                    </button>
                    <div v-if="!filteredNodes.length" class="fss-pick-empty">
                      {{ includeRegexState.error ? '包含正则语法有误，请修正后查看匹配节点' : '没有符合筛选条件的节点' }}
                    </div>
                  </div>
                </div>

                <div class="fss-manual-col">
                  <div class="fss-manual-head">
                    <HintLabel
                      :text="`已选成员（${form.members.length} / ${maxMembersCap}）`"
                      hint-key="node_group_member_cap"
                      title="查看成员上限与订阅自动映射说明"
                    />
                    <div class="fss-sel-head-right">
                      <button
                        v-if="form.members.length"
                        type="button"
                        class="fss-link-clear"
                        @click="clearAllMembers"
                      >清空</button>
                    </div>
                  </div>
                  <div class="fss-sel-subhint">
                    {{ form.strategy === 'failover'
                      ? '按 1→2→3 顺位主备，#1 存活优先走 #1，恢复自动切回'
                      : (form.strategy === 'manual'
                        ? '支持实时探活测速，点选成员毫秒级热切，永不自动跳走'
                        : '全部已选成员参与实时探活与自动调度') }}
                  </div>
                  <div class="fss-sel-list">
                    <div v-for="(m, idx) in form.members" :key="`${m.node_id}-${idx}`" class="fss-sel-row">
                      <span class="fss-sel-idx fss-mono">{{ idx + 1 }}</span>
                      <span class="fss-sel-name" :title="memberDisplayName(m)">{{ memberDisplayName(m) }}</span>
                      <div class="fss-sel-ops">
                        <button type="button" class="fss-mini-btn" :disabled="idx === 0" title="上移" @click="moveMember(idx, -1)">↑</button>
                        <button type="button" class="fss-mini-btn" :disabled="idx === form.members.length - 1" title="下移" @click="moveMember(idx, 1)">↓</button>
                        <button type="button" class="fss-mini-btn is-del" title="移出" @click="removeMember(idx)">×</button>
                      </div>
                    </div>
                    <div v-if="!form.members.length" class="fss-pick-empty">
                      请从左侧点击节点或使用上方「全选当前筛选」加入成员；容灾与优选建议选 2 个以上。
                    </div>
                  </div>
                </div>
              </div>
            </div>

            <!-- STEP 3: Probe & Fallback -->
            <template v-else>
              <template v-if="isManualStrategy">
                <div class="fss-kv-band">
                  <span class="fss-kv-band-left">手动选择出站设置</span>
                </div>

                <div class="fss-kv-row">
                  <div class="fss-kv-key">默认生效成员</div>
                  <div class="fss-kv-val">
                    <select v-model="selectedMemberId" class="fss-select fss-ctrl-full" aria-label="选择默认生效成员节点">
                      <option v-for="(m, idx) in livePreview.validMembers" :key="m.nodeId" :value="m.nodeId">
                        #{{ idx + 1 }} {{ m.label }}
                      </option>
                    </select>
                  </div>
                </div>
              </template>

              <div class="fss-kv-band">
                <span class="fss-kv-band-left">{{ isManualStrategy ? '实时探活参数（仅测速展示，绝不自动切换）' : '健康探活参数' }}</span>
              </div>

              <div class="fss-kv-row">
                <div class="fss-kv-key">
                  <HintLabel text="健康探活 URL" hint-key="node_group_probe" />
                </div>
                <div class="fss-kv-val">
                  <select v-model="form.probe.url" class="fss-select fss-ctrl-full" aria-label="健康探活 URL">
                    <option v-if="isCustomProbeUrl" :value="form.probe.url">当前自定义 — {{ form.probe.url }}</option>
                    <option v-for="opt in GROUP_PROBE_URL_OPTIONS" :key="opt.value" :value="opt.value">
                      {{ opt.label }}
                    </option>
                  </select>
                </div>
              </div>

              <div class="fss-kv-row">
                <div class="fss-kv-key">
                  <HintLabel text="断网预检 URL" hint-key="node_group_connectivity" />
                </div>
                <div class="fss-kv-val">
                  <select v-model="form.probe.connectivity" class="fss-select fss-ctrl-full" aria-label="断网预检 URL">
                    <option v-if="isCustomConnectivityUrl" :value="form.probe.connectivity">当前自定义 — {{ form.probe.connectivity }}</option>
                    <option v-for="opt in GROUP_CONNECTIVITY_URL_OPTIONS" :key="opt.value || '__off__'" :value="opt.value">
                      {{ opt.label }}
                    </option>
                  </select>
                </div>
              </div>

              <div class="fss-ge-probe-note-wrap">
                <div class="fss-ge-probe-note">
                  <FssIcon name="info" size="xs" class="fss-ge-probe-note-ico" />
                  <span>此处的国外健康探活与国内断网预检均由 <strong>Xray-core</strong> 内核直接执行，检测结果会实时输出到对应已启用虚拟节点的各成员卡片中。此处配置与顶部「主节点状态检测」及「节点延迟测试」相互独立、互不冲突，建议三处选用相同的国外 204 网址以保证延迟观感一致。</span>
                </div>
              </div>

              <div class="fss-kv-row">
                <div class="fss-kv-key">探测间隔（秒）</div>
                <div class="fss-kv-val">
                  <input
                    v-model.number="form.probe.interval_sec"
                    type="number"
                    min="15"
                    max="600"
                    class="fss-input fss-ctrl-full fss-mono"
                    placeholder="推荐 60（范围 15–600）"
                  />
                </div>
              </div>

              <div class="fss-kv-row">
                <div class="fss-kv-key">超时时间（毫秒）</div>
                <div class="fss-kv-val">
                  <input
                    v-model.number="form.probe.timeout_ms"
                    type="number"
                    min="500"
                    max="15000"
                    step="500"
                    class="fss-input fss-ctrl-full fss-mono"
                    placeholder="推荐 3000（范围 500–15000）"
                  />
                </div>
              </div>

              <div class="fss-kv-row">
                <div class="fss-kv-key">采样窗口（次）</div>
                <div class="fss-kv-val">
                  <input
                    v-model.number="form.probe.sampling"
                    type="number"
                    min="1"
                    max="10"
                    class="fss-input fss-ctrl-full fss-mono"
                    placeholder="推荐 3（范围 1–10）"
                  />
                </div>
              </div>

              <template v-if="isLeastLoadStrategy">
                <div class="fss-kv-band">
                  <span class="fss-kv-band-left">
                    <HintLabel text="综合优选筛选门槛（leastLoad）" hint-key="node_group_least_load_tune" />
                  </span>
                </div>

                <div class="fss-kv-row">
                  <div class="fss-kv-key">最大延迟门槛（毫秒）</div>
                  <div class="fss-kv-val">
                    <input
                      v-model.number="form.probe.max_rtt_ms"
                      type="number"
                      min="0"
                      max="15000"
                      step="100"
                      class="fss-input fss-ctrl-full fss-mono"
                      placeholder="默认 3000（0 表示不限制，否则 100–15000）"
                    />
                  </div>
                </div>

                <div class="fss-kv-row">
                  <div class="fss-kv-key">最大失败容忍度（%）</div>
                  <div class="fss-kv-val">
                    <input
                      v-model.number="form.probe.tolerance_pct"
                      type="number"
                      min="0"
                      max="100"
                      step="5"
                      class="fss-input fss-ctrl-full fss-mono"
                      placeholder="默认 25（范围 0–100%，对应 0.00–1.00）"
                    />
                  </div>
                </div>
              </template>

              <template v-if="!isManualStrategy">
                <div class="fss-kv-band">
                  <span class="fss-kv-band-left">全挂兜底策略</span>
                </div>

                <div class="fss-kv-row">
                  <div class="fss-kv-key">
                    <HintLabel text="全挂兜底方式" hint-key="node_group_fallback" />
                  </div>
                  <div class="fss-kv-val">
                    <select v-model="form.fallback_mode" class="fss-select fss-ctrl-full" aria-label="全组成员不可用时的兜底策略">
                      <option v-for="fb in GROUP_FALLBACK_MODES" :key="fb.value" :value="fb.value">{{ fb.label }}</option>
                    </select>
                  </div>
                </div>

                <div v-if="form.fallback_mode === 'node'" class="fss-kv-row">
                  <div class="fss-kv-key">指定备用节点</div>
                  <div class="fss-kv-val">
                    <select v-model="fallbackTargetKey" class="fss-select fss-ctrl-full" aria-label="回退备用节点">
                      <option
                        v-for="n in eligibleNodes.filter(x => x.eligible)"
                        :key="n.id"
                        :value="n.identity ? `node:${n.id}@${n.identity}` : `node:${n.id}`"
                      >
                        {{ n.name }} [{{ n.typeName }}]
                      </option>
                    </select>
                  </div>
                </div>
              </template>

              <div class="fss-ge-pad">
                <div class="fss-summary-box">
                  <div class="fss-summary-line">
                    <span>虚拟节点：</span><strong>{{ form.name }}</strong>
                    <span class="fss-badge fss-badge--purple">{{ strategyInfo.label }}</span>
                    <HintLabel
                      text=""
                      :hint-key="`vnode_strategy_${form.strategy}`"
                      :title="`查看「${strategyInfo.label}」策略详细说明`"
                    />
                  </div>
                  <div class="fss-summary-line">
                    <span>成员数量：</span>
                    <strong>共 {{ livePreview.validMembers.length }} 个有效节点</strong>
                    <span class="fss-summary-sub">（机场订阅更新后按节点身份自动同步参数，后续可随时增删成员）</span>
                  </div>
                  <div class="fss-summary-note">
                    <FssIcon name="info" size="xs" />
                    <span v-if="isManualStrategy">「手动选择」固定走所选成员节点，开启落地延迟观测与「立即复测」但绝不自动切走出口；展开卡片点选即可毫秒级无感热切。</span>
                    <span v-else-if="livePreview.validMembers.length <= 1">当前仅 1 个成员，系统自动跳过后台周期探活；后续点击卡片上的「+」添加第 2 个成员后自动开启容灾与优选。</span>
                    <span v-else>多个虚拟节点共享同一个 Xray 底层探活池（自动去重），相同成员节点不会重复发包探测；确定后立即保存生效。</span>
                  </div>
                </div>
              </div>
            </template>

            <div v-if="errorMsg" class="fss-ge-err-wrap">
              <div class="fss-err-bar" role="alert">
                <FssIcon name="warn" size="xs" />
                <span>{{ errorMsg }}</span>
              </div>
            </div>
          </div>

          <div class="fss-modal-foot">
            <button type="button" class="fss-btn fss-btn--sm" :disabled="saving" @click="emit('close')">取消</button>
            <div class="fss-foot-spacer" />
            <button v-if="step > 1" type="button" class="fss-btn fss-btn--sm" :disabled="saving" @click="goStep(step - 1)">← 上一步</button>
            <button v-if="isEdit && step < 3" type="button" class="fss-btn fss-btn--sm" :disabled="saving" @click="submit">{{ saving ? '保存中...' : '直接保存' }}</button>
            <button v-if="step < 3" type="button" class="fss-btn fss-btn--primary fss-btn--sm" :disabled="saving" @click="goStep(step + 1)">下一步 →</button>
            <button v-else type="button" class="fss-btn fss-btn--primary fss-btn--sm" :disabled="saving" @click="submit">
              <FssIcon name="check" size="xs" />
              <span>{{ saving ? '正在保存...' : (isEdit ? '保存并生效' : '确定创建虚拟节点') }}</span>
            </button>
          </div>
        </div>
      </div>
    </div>
  </Teleport>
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
.fss-ge-modal {
  position: fixed;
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
  font-size: 13.5px;
  font-weight: 600;
}
.fss-head-row {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  min-width: 0;
}
.fss-stepper {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 0;
  padding: 11px 22px;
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
  flex: 1 1 36px;
  min-width: 18px;
  max-width: 56px;
  height: 2px;
  margin: 0 8px;
  border-radius: 2px;
  background: var(--fss-border);
  transition: background 0.18s ease;
}
.fss-step-line.is-done {
  background: var(--fss-direct-text);
  opacity: 0.65;
}

.fss-modal-body {
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
}
.fss-modal-body.is-step2 {
  overflow: hidden;
}
.fss-ge-pad {
  padding: 10px 14px;
}
.fss-ge-err-wrap {
  flex-shrink: 0;
  padding: 0 14px 10px;
}
.fss-flex-1 { flex: 1; min-width: 120px; }

.fss-strat-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 8px;
}
.fss-strat-card:last-child:nth-child(odd) {
  grid-column: 1 / -1;
}
.fss-strat-card {
  display: flex;
  flex-direction: column;
  gap: 5px;
  padding: 10px 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text);
  text-align: left;
  font: inherit;
  cursor: pointer;
  transition: border-color 0.14s ease, background 0.14s ease;
}
.fss-strat-card:hover { border-color: var(--fss-border-strong); background: var(--fss-surface-hover); }
.fss-strat-card.is-active {
  border-color: var(--fss-purple);
  background: var(--fss-purple-soft);
}
.fss-strat-top {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
}
.fss-strat-title-wrap {
  display: inline-flex;
  align-items: center;
  gap: 3px;
  min-width: 0;
}
.fss-strat-card:focus-visible {
  outline: 2px solid var(--fss-brand);
  outline-offset: 1px;
}
.fss-strat-desc {
  margin: 0;
  font-size: 11.5px;
  color: var(--fss-text-2);
  line-height: 1.45;
}

.fss-ge-step2 {
  flex: 1;
  min-height: 0;
  display: flex;
  flex-direction: column;
  gap: 8px;
  padding: 10px 14px;
}
.fss-filter-panel {
  flex-shrink: 0;
  display: flex;
  flex-direction: column;
  gap: 8px;
  padding: 9px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}
.fss-filter-row {
  display: flex;
  align-items: center;
  gap: 8px;
  min-width: 0;
}
.fss-filter-src {
  flex: 0 0 162px;
  width: 162px;
  min-width: 0;
  height: 30px;
}
.fss-filter-proto {
  flex: 0 0 108px;
  width: 108px;
  min-width: 0;
  height: 30px;
}
.fss-regex-wrap {
  flex: 1 1 0;
  min-width: 160px;
  display: flex;
  align-items: center;
  gap: 5px;
}
.fss-regex-field {
  position: relative;
  flex: 1 1 auto;
  min-width: 0;
  display: flex;
  align-items: center;
}
.fss-regex-input {
  width: 100%;
  height: 30px;
  padding-right: 24px;
  font-size: 12px;
}
.fss-regex-field.is-invalid .fss-regex-input {
  border-color: var(--fss-block-border);
}
.fss-regex-clear {
  position: absolute;
  right: 5px;
  width: 18px;
  height: 18px;
  border: 0;
  border-radius: 50%;
  background: rgba(255, 255, 255, 0.08);
  color: var(--fss-text-3);
  font-size: 13px;
  line-height: 1;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  cursor: pointer;
}
.fss-regex-clear:hover {
  background: rgba(255, 255, 255, 0.16);
  color: var(--fss-text);
}
.fss-filter-sub {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding-top: 7px;
  border-top: 1px dashed var(--fss-border);
}
.fss-filter-quick {
  display: flex;
  align-items: center;
  gap: 6px;
  min-width: 0;
  flex-wrap: wrap;
}
.fss-filter-quick-lbl {
  font-size: 11px;
  color: var(--fss-text-3);
  flex: none;
  white-space: nowrap;
}
.fss-chip-pool {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 5px;
}
.fss-qchip {
  height: 23px;
  padding: 0 8px;
  border-radius: var(--fss-radius-pill);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  color: var(--fss-text-2);
  font: inherit;
  font-size: 11px;
  line-height: 1;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  cursor: pointer;
  white-space: nowrap;
  transition: border-color 0.12s ease, background 0.12s ease, color 0.12s ease;
}
.fss-qchip:hover {
  border-color: var(--fss-border-strong);
  background: var(--fss-surface-hover);
  color: var(--fss-text);
}
.fss-qchip.is-active {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
}
.fss-filter-actions {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  flex: none;
  margin-left: auto;
  white-space: nowrap;
}
.fss-regex-err-row {
  display: flex;
  align-items: center;
  gap: 5px;
  font-size: 11px;
  color: var(--fss-block-text);
  line-height: 1.35;
}

.fss-manual-grid {
  flex: 1;
  min-height: 0;
  display: grid;
  grid-template-columns: minmax(0, 1.15fr) minmax(0, 0.85fr);
  gap: 10px;
}
.fss-manual-col {
  display: flex;
  flex-direction: column;
  gap: 5px;
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  padding: 8px;
  min-width: 0;
  min-height: 0;
}
.fss-manual-head {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  font-size: 11.5px;
  font-weight: 600;
  color: var(--fss-text-2);
}
.fss-manual-hint { font-size: 10.5px; font-weight: 400; color: var(--fss-text-3); }
.fss-sel-head-right {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}
.fss-link-clear {
  border: 0;
  background: transparent;
  padding: 0 2px;
  color: var(--fss-text-3);
  font: inherit;
  font-size: 11px;
  font-weight: 400;
  cursor: pointer;
}
.fss-link-clear:hover { color: var(--fss-block-text); text-decoration: underline; }
.fss-sel-subhint {
  flex-shrink: 0;
  font-size: 10.5px;
  color: var(--fss-text-3);
  line-height: 1.35;
}
.fss-node-pick-list,
.fss-sel-list {
  flex: 1;
  min-height: 0;
  display: flex;
  flex-direction: column;
  gap: 4px;
  overflow-y: auto;
}
.fss-pick-row {
  display: flex;
  align-items: center;
  gap: 7px;
  padding: 5px 8px;
  border-radius: 5px;
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  color: var(--fss-text);
  font: inherit;
  font-size: 12px;
  text-align: left;
  cursor: pointer;
}
.fss-pick-row:hover:not(:disabled) { border-color: var(--fss-border-strong); background: var(--fss-surface-hover); }
.fss-pick-row.selected { border-color: var(--fss-purple-border); background: var(--fss-purple-soft); }
.fss-pick-row.disabled { opacity: 0.45; cursor: not-allowed; }
.fss-pick-check {
  width: 16px;
  height: 16px;
  border-radius: 4px;
  background: rgba(255, 255, 255, 0.08);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  font-size: 11px;
  flex: none;
}
.fss-pick-row.selected .fss-pick-check { background: var(--fss-purple); color: #120b24; font-weight: 700; }
.fss-pick-name { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.fss-pick-meta { display: inline-flex; align-items: center; gap: 4px; font-size: 10.5px; color: var(--fss-text-3); flex: none; }
.fss-pick-src {
  max-width: 72px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  padding: 0 4px;
  border-radius: 3px;
  background: rgba(255, 255, 255, 0.04);
  border: 1px solid var(--fss-border);
  color: var(--fss-text-3);
  font-size: 10px;
}
.fss-pick-proto { padding: 0 4px; border-radius: 3px; background: rgba(255, 255, 255, 0.06); }
.fss-sel-row {
  display: flex;
  align-items: center;
  gap: 6px;
  padding: 4px 7px;
  border-radius: 5px;
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  font-size: 12px;
}
.fss-sel-idx {
  width: 18px;
  height: 18px;
  border-radius: 50%;
  background: var(--fss-purple-soft);
  color: var(--fss-purple);
  font-size: 10.5px;
  font-weight: 700;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex: none;
}
.fss-sel-name { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.fss-sel-ops { display: inline-flex; gap: 2px; flex: none; }
.fss-mini-btn {
  width: 22px;
  height: 22px;
  border: 1px solid var(--fss-border);
  border-radius: 4px;
  background: transparent;
  color: var(--fss-text-2);
  font-size: 11px;
  cursor: pointer;
}
.fss-mini-btn:hover:not(:disabled) { background: var(--fss-surface-hover); color: var(--fss-text); }
.fss-mini-btn:disabled { opacity: 0.3; cursor: not-allowed; }
.fss-mini-btn.is-del:hover { background: var(--fss-block-soft); color: var(--fss-block-text); border-color: var(--fss-block-border); }
.fss-pick-empty { padding: 18px 10px; text-align: center; font-size: 11.5px; color: var(--fss-text-3); }

.fss-btn.is-active-chip {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
}

.fss-ge-probe-note-wrap {
  padding: 8px 14px;
  border-bottom: 1px solid var(--fss-kv-hline);
}
.fss-ge-probe-note {
  display: flex;
  align-items: flex-start;
  gap: 7px;
  padding: 8px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-text-2);
  font-size: 11.5px;
  line-height: 1.5;
}
.fss-ge-probe-note-ico {
  margin-top: 2px;
  flex: none;
  color: var(--fss-brand-text);
}
.fss-ge-probe-note strong {
  color: var(--fss-text);
}

.fss-summary-box {
  padding: 10px 12px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  display: flex;
  flex-direction: column;
  gap: 5px;
  font-size: 12px;
}
.fss-summary-line { display: flex; align-items: center; gap: 6px; flex-wrap: wrap; }
.fss-summary-sub { font-size: 11px; color: var(--fss-text-3); }
.fss-summary-note {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 11px;
  color: var(--fss-text-3);
  margin-top: 2px;
}

.fss-err-bar {
  display: flex;
  align-items: center;
  gap: 6px;
  padding: 7px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-block-border);
  background: var(--fss-block-soft);
  color: var(--fss-block-text);
  font-size: 12px;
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

@media (max-width: 600px) {
  .fss-strat-grid,
  .fss-manual-grid {
    grid-template-columns: 1fr;
  }
  .fss-filter-row,
  .fss-filter-sub {
    flex-wrap: wrap;
  }
  .fss-filter-src,
  .fss-filter-proto {
    flex: 1 1 130px;
    width: auto;
  }
  .fss-modal-body.is-step2 {
    overflow-y: auto;
  }
}
</style>
