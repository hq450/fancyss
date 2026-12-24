<script setup>
import { ref, computed, watch } from 'vue';
import HintLabel from './HintLabel.vue';
import FssIcon from './FssIcon.vue';
import {
  DEFAULT_GROUP_PROBE,
  GROUP_FALLBACK_MODES,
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
  nodes: { type: Array, default: () => [] },
  currentNode: { type: Object, default: null },
  capabilities: { type: Object, default: null },
  limits: { type: Object, default: null },
  saving: { type: Boolean, default: false },
});

const emit = defineEmits(['close', 'save']);

const modalRef = ref(null);
useModalA11y(() => props.open, modalRef, () => emit('close'));

const step = ref(1);
const form = ref(createNodeGroup());
const fallbackTargetKey = ref('main');
const selectedMemberId = ref('');
const nodeSearch = ref('');
const groupFilter = ref('');
const pinSearch = ref('');
const showPinnedBox = ref(false);
const errorMsg = ref('');

const { modalStyle } = usePluginModalPosition(() => props.open, modalRef, {
  fallbackWidth: 740,
  matchViewportWidth: true,
  verticalAnchor: 'top',
  topOffset: 20,
  maxTopRatio: 0.12,
  maxHeightRatio: 0.88,
  watchSources: () => `${step.value}:${form.value.source_mode}`,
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

const EXCLUDE_PRESETS = [
  { label: '排除到期/流量/官网', pattern: '剩余|到期|过期|套餐|官网|网址|重置|Traffic|Expire' },
  { label: '排除高倍率/测试', pattern: '倍率|[2-9]x|10x|测试|Test|维护|失效' },
];

const PROBE_URL_PRESETS = [
  { label: 'Google Gstatic 204（默认·明文）', url: 'http://www.gstatic.com/generate_204' },
  { label: 'Google 204（明文）', url: 'http://www.google.com/generate_204' },
  { label: 'Cloudflare 204（明文）', url: 'http://cp.cloudflare.com/generate_204' },
  { label: 'Google 204（HTTPS）', url: 'https://www.gstatic.com/generate_204' },
];

const subscriptionGroups = computed(() => {
  const set = new Set();
  for (const n of props.nodes || []) {
    if (n.group) set.add(String(n.group));
  }
  return [...set];
});

const eligibleNodes = computed(() =>
  (props.nodes || []).map((n) => ({
    ...n,
    eligible: isNodeEligibleForGroup(n, props.capabilities),
    problem: isNodeEligibleForGroup(n, props.capabilities) ? '' : (fixedNodeProblem(n) || '暂不支持加入分组'),
    protoKey: nodeProtocolKey(n),
  }))
);

const filteredManualNodes = computed(() => {
  const q = nodeSearch.value.trim().toLowerCase();
  const g = groupFilter.value;
  return eligibleNodes.value.filter((n) => {
    if (g && (n.group || '') !== g) return false;
    if (!q) return true;
    return (
      String(n.name || '').toLowerCase().includes(q) ||
      String(n.group || '').toLowerCase().includes(q) ||
      String(n.typeName || '').toLowerCase().includes(q) ||
      String(n.id || '').includes(q)
    );
  });
});

const filteredPinNodes = computed(() => {
  const q = pinSearch.value.trim().toLowerCase();
  return eligibleNodes.value.filter((n) => {
    if (!n.eligible) return false;
    if (!q) return true;
    return String(n.name || '').toLowerCase().includes(q) || String(n.group || '').toLowerCase().includes(q);
  }).slice(0, 30);
});

const selectedManualIds = computed(() => new Set((form.value.members || []).map((m) => String(m.node_id || ''))));
const selectedPinIds = computed(() => new Set((form.value.pinned_members || []).map((m) => String(m.node_id || ''))));

const livePreview = computed(() =>
  evaluateGroupMembers(form.value, props.nodes, {
    capabilities: props.capabilities,
    limits: props.limits || undefined,
  })
);

const isManualStrategy = computed(() => form.value.strategy === 'manual');
const strategyInfo = computed(() => getGroupStrategyInfo(form.value.strategy));

watch(
  () => [props.open, props.editGroup],
  () => {
    if (!props.open) return;
    errorMsg.value = '';
    nodeSearch.value = '';
    groupFilter.value = '';
    pinSearch.value = '';
    step.value = 1;
    const base = props.editGroup
      ? createNodeGroup(JSON.parse(JSON.stringify(props.editGroup)))
      : createNodeGroup({
          name: '',
          strategy: 'failover',
          source_mode: 'manual',
          selector: { groups: [], include_regex: '', exclude_regex: '剩余|到期|官网|测试', protocols: [], max_members: Math.min(32, getGroupMemberCap('failover', props.limits)) },
          probe: { ...DEFAULT_GROUP_PROBE },
          fallback_mode: 'first_member',
        });
    form.value = base;
    showPinnedBox.value = (base.pinned_members || []).length > 0;
    selectedMemberId.value = String(base.selected_member?.node_id || base.members?.[0]?.node_id || '');
    fallbackTargetKey.value = base.fallback_mode === 'node' && base.fallback_target
      ? targetToKey(base.fallback_target)
      : 'main';
  },
  { immediate: true }
);

watch(form, () => { errorMsg.value = ''; }, { deep: true });
watch(
  () => form.value.strategy,
  () => {
    const cap = maxMembersCap.value;
    if (form.value.selector && Number(form.value.selector.max_members || 0) > cap) {
      form.value.selector.max_members = cap;
    }
  }
);

function toggleManualNode(n) {
  if (!n.eligible) return;
  const list = form.value.members;
  const idx = list.findIndex((m) => String(m.node_id) === String(n.id));
  if (idx >= 0) {
    list.splice(idx, 1);
    return;
  }
  if (list.length >= maxMembersCap.value) {
    errorMsg.value = form.value.strategy === 'round_robin'
      ? `负载均衡虚拟节点最多包含 ${maxMembersCap.value} 个成员节点（单出口策略最高支持 ${Number(props.limits?.maxGroupMembers || 128)} 个）`
      : `单个虚拟节点最多包含 ${maxMembersCap.value} 个成员节点`;
    return;
  }
  list.push({
    node_id: String(n.id),
    identity: String(n.identity || ''),
    label_snapshot: String(n.name || ''),
  });
}

function moveManualMember(idx, delta) {
  const list = form.value.members;
  const target = idx + delta;
  if (target < 0 || target >= list.length) return;
  const [item] = list.splice(idx, 1);
  list.splice(target, 0, item);
}

function removeManualMember(idx) {
  form.value.members.splice(idx, 1);
}

function togglePinNode(n) {
  const list = form.value.pinned_members;
  const idx = list.findIndex((m) => String(m.node_id) === String(n.id));
  if (idx >= 0) {
    list.splice(idx, 1);
    return;
  }
  if (list.length >= maxMembersCap.value) return;
  list.push({
    node_id: String(n.id),
    identity: String(n.identity || ''),
    label_snapshot: String(n.name || ''),
  });
}

function toggleSelectorGroup(grpName) {
  const arr = form.value.selector.groups;
  const idx = arr.indexOf(grpName);
  if (idx >= 0) arr.splice(idx, 1);
  else arr.push(grpName);
}

function toggleSelectorProto(proto) {
  const arr = form.value.selector.protocols;
  const idx = arr.indexOf(proto);
  if (idx >= 0) arr.splice(idx, 1);
  else arr.push(proto);
}

function applyRegionPreset(p) {
  form.value.selector.include_regex = p.pattern;
  if (!form.value.name) {
    form.value.name = `${p.label}${strategyInfo.value.shortLabel}`;
  }
}

function appendExcludePreset(p) {
  const cur = String(form.value.selector.exclude_regex || '').trim();
  if (!cur) form.value.selector.exclude_regex = p.pattern;
  else if (!cur.includes(p.pattern)) form.value.selector.exclude_regex = `${cur}|${p.pattern}`;
}

function memberDisplayName(m) {
  const found = (props.nodes || []).find((n) => String(n.id) === String(m.node_id) || (m.identity && n.identity === m.identity));
  return found?.name || m.label_snapshot || `节点 #${m.node_id || '?'}`;
}

function validateStep(s) {
  if (s === 1) {
    if (!String(form.value.name || '').trim()) return '请填写虚拟节点名称（如：香港优选 / 美国 AI 手选）';
    return '';
  }
  if (s === 2) {
    if (form.value.source_mode === 'manual') {
      if (!form.value.members.length) return '请至少选择 1 个成员节点（容灾或优选建议选择 2 个以上）';
      if (!livePreview.value.validMembers.length) return '当前已选节点均不可用，请调整成员节点';
    } else {
      if (livePreview.value.regexError) return livePreview.value.regexError;
      if (!livePreview.value.validMembers.length) return '当前筛选条件未命中任何可用节点，请放宽条件或添加置顶节点';
    }
    return '';
  }
  if (!isManualStrategy.value) {
    const p = form.value.probe;
    if (!String(p.url || '').trim()) return '请填写健康探活 URL';
    if (Number(p.interval_sec) < 15 || Number(p.interval_sec) > 600) return '探测间隔须在 15–600 秒之间';
    if (Number(p.timeout_ms) < 500 || Number(p.timeout_ms) > 15000) return '探测超时须在 500–15000 毫秒之间';
    if (Number(p.sampling) < 1 || Number(p.sampling) > 10) return '采样窗口须在 1–10 之间';
    if (form.value.fallback_mode === 'node') {
      const t = keyToTarget(fallbackTargetKey.value, props.nodes);
      if (t.kind !== 'node' || !t.node_id) return '请选择一个有效的回退备用节点';
    }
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
    fallback_target: form.value.fallback_mode === 'node' ? keyToTarget(fallbackTargetKey.value, props.nodes) : null,
  });
  emit('save', payload);
}
</script>

<template>
  <div v-if="open" class="fss-modal-mask" @click.self="emit('close')">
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
          <span class="fss-step-num">1</span>
          <span>名称与调度策略</span>
        </button>
        <span class="fss-step-arr">›</span>
        <button type="button" class="fss-step-tab" :class="{ 'is-active': step === 2, done: step > 2 }" @click="goStep(2)">
          <span class="fss-step-num">2</span>
          <span>成员选择与筛选</span>
        </button>
        <span class="fss-step-arr">›</span>
        <button type="button" class="fss-step-tab" :class="{ 'is-active': step === 3 }" @click="goStep(3)">
          <span class="fss-step-num">3</span>
          <span>{{ isManualStrategy ? '默认出口与确认' : '探活与全挂兜底' }}</span>
        </button>
      </div>

      <div class="fss-modal-body">
        <!-- STEP 1: Form-B KV Rows + Strategy Grid -->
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
                placeholder="如：香港优选 / 美国 AI 手选 / 主备容灾"
                maxlength="48"
                autocomplete="off"
                data-1p-ignore="true"
                data-lpignore="true"
                data-bwignore="true"
              />
            </div>
          </div>

          <div class="fss-kv-row">
            <div class="fss-kv-key">启用状态</div>
            <div class="fss-kv-val">
              <label class="fss-pause-toggle">
                <input v-model="form.enabled" type="checkbox" />
                <span>启用此虚拟节点（暂停后不参与探活与出站调度）</span>
              </label>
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
                @click="form.strategy = s.value"
                @keydown.enter.prevent="form.strategy = s.value"
                @keydown.space.prevent="form.strategy = s.value"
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

        <!-- STEP 2: Manual Picker / Dynamic Regex KV Form -->
        <template v-else-if="step === 2">
          <div class="fss-ge-pad fss-ge-source-wrap">
            <div class="fss-source-tabs">
              <button
                type="button"
                class="fss-seg-btn"
                :class="{ 'is-active': form.source_mode === 'manual' }"
                @click="form.source_mode = 'manual'"
              >
                手动挑选节点（固定顺序）
              </button>
              <button
                type="button"
                class="fss-seg-btn"
                :class="{ 'is-active': form.source_mode === 'dynamic' }"
                @click="form.source_mode = 'dynamic'"
              >
                正则动态筛选（订阅更新自动同步）
              </button>
            </div>
          </div>

          <!-- MANUAL MODE -->
          <div v-if="form.source_mode === 'manual'" class="fss-ge-pad">
            <div class="fss-manual-grid">
              <div class="fss-manual-col">
                <div class="fss-manual-bar">
                  <input
                    v-model="nodeSearch"
                    class="fss-input fss-flex-1"
                    placeholder="搜索节点名称 / 协议 / 编号..."
                    autocomplete="off"
                    data-1p-ignore="true"
                    data-lpignore="true"
                    data-bwignore="true"
                  />
                  <select v-if="subscriptionGroups.length" v-model="groupFilter" class="fss-select">
                    <option value="">全部订阅</option>
                    <option v-for="g in subscriptionGroups" :key="g" :value="g">{{ g }}</option>
                  </select>
                </div>
                <div class="fss-node-pick-list">
                  <button
                    v-for="n in filteredManualNodes"
                    :key="n.id"
                    type="button"
                    class="fss-pick-row"
                    :class="{ selected: selectedManualIds.has(String(n.id)), disabled: !n.eligible }"
                    :disabled="!n.eligible"
                    :title="n.problem || `${n.name} (${n.typeName})`"
                    @click="toggleManualNode(n)"
                  >
                    <span class="fss-pick-check">{{ selectedManualIds.has(String(n.id)) ? '✓' : '+' }}</span>
                    <span class="fss-pick-name">{{ n.name }}</span>
                    <span class="fss-pick-meta">
                      <span class="fss-pick-proto">{{ n.typeName || n.protoKey }}</span>
                      <span v-if="n.latency" class="fss-mono">{{ n.latency }}ms</span>
                    </span>
                  </button>
                  <div v-if="!filteredManualNodes.length" class="fss-pick-empty">没有符合筛选条件的节点</div>
                </div>
              </div>

              <div class="fss-manual-col">
                <div class="fss-manual-head">
                  <span>已选成员（{{ form.members.length }} / {{ maxMembersCap }}）</span>
                  <span class="fss-manual-hint">{{ form.strategy === 'failover' ? '按先后顺序作为主/备优先级' : '参与实时探活与调度' }}</span>
                </div>
                <div class="fss-sel-list">
                  <div v-for="(m, idx) in form.members" :key="`${m.node_id}-${idx}`" class="fss-sel-row">
                    <span class="fss-sel-idx fss-mono">{{ idx + 1 }}</span>
                    <span class="fss-sel-name" :title="memberDisplayName(m)">{{ memberDisplayName(m) }}</span>
                    <div class="fss-sel-ops">
                      <button type="button" class="fss-mini-btn" :disabled="idx === 0" title="上移" @click="moveManualMember(idx, -1)">↑</button>
                      <button type="button" class="fss-mini-btn" :disabled="idx === form.members.length - 1" title="下移" @click="moveManualMember(idx, 1)">↓</button>
                      <button type="button" class="fss-mini-btn is-del" title="移出" @click="removeManualMember(idx)">×</button>
                    </div>
                  </div>
                  <div v-if="!form.members.length" class="fss-pick-empty">
                    请从左侧点击节点加入分组；主备容灾建议选 2~4 个节点，第 1 个为主节点。
                  </div>
                </div>
              </div>
            </div>
          </div>

          <!-- DYNAMIC REGEX MODE (Form-B KV Layout) -->
          <div v-else class="fss-dyn-kv">
            <div v-if="subscriptionGroups.length" class="fss-kv-row">
              <div class="fss-kv-key">限定订阅分组</div>
              <div class="fss-kv-val">
                <div class="fss-chip-pool">
                  <button
                    v-for="g in subscriptionGroups"
                    :key="g"
                    type="button"
                    class="fss-chip-btn"
                    :class="{ 'is-active': form.selector.groups.includes(g) }"
                    @click="toggleSelectorGroup(g)"
                  >{{ g }}</button>
                </div>
              </div>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">包含节点名正则</div>
              <div class="fss-kv-val fss-kv-stack">
                <input
                  v-model="form.selector.include_regex"
                  class="fss-input fss-ctrl-full fss-mono"
                  placeholder="忽略大小写，留空不限，例如：香港|HK|台湾|TW"
                  autocomplete="off"
                  data-1p-ignore="true"
                  data-lpignore="true"
                  data-bwignore="true"
                />
                <div class="fss-chip-pool">
                  <button
                    v-for="rp in REGION_PRESETS"
                    :key="rp.label"
                    type="button"
                    class="fss-btn fss-btn--xs"
                    @click="applyRegionPreset(rp)"
                  >{{ rp.label }}</button>
                </div>
              </div>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">排除节点名正则</div>
              <div class="fss-kv-val fss-kv-stack">
                <input
                  v-model="form.selector.exclude_regex"
                  class="fss-input fss-ctrl-full fss-mono"
                  placeholder="例如：剩余|到期|测试|倍率"
                  autocomplete="off"
                  data-1p-ignore="true"
                  data-lpignore="true"
                  data-bwignore="true"
                />
                <div class="fss-chip-pool">
                  <button
                    v-for="ep in EXCLUDE_PRESETS"
                    :key="ep.label"
                    type="button"
                    class="fss-btn fss-btn--xs"
                    @click="appendExcludePreset(ep)"
                  >+ {{ ep.label }}</button>
                </div>
              </div>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">限定协议（可选）</div>
              <div class="fss-kv-val">
                <div class="fss-chip-pool">
                  <button
                    v-for="po in GROUP_PROTOCOL_OPTIONS"
                    :key="po.value"
                    type="button"
                    class="fss-chip-btn"
                    :class="{ 'is-active': form.selector.protocols.includes(po.value) }"
                    @click="toggleSelectorProto(po.value)"
                  >{{ po.label }}</button>
                </div>
              </div>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">最大成员上限</div>
              <div class="fss-kv-val fss-cap-input">
                <input
                  v-model.number="form.selector.max_members"
                  type="number"
                  min="1"
                  :max="maxMembersCap"
                  class="fss-input fss-mono fss-cap-num"
                />
                <span class="fss-cap-max">/ {{ maxMembersCap }} 个节点</span>
              </div>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">置顶常驻节点</div>
              <div class="fss-kv-val fss-kv-stack">
                <button type="button" class="fss-pin-toggle" @click="showPinnedBox = !showPinnedBox">
                  <FssIcon :name="showPinnedBox ? 'chevron-down' : 'chevron-right'" size="xs" />
                  <span>已置顶 {{ form.pinned_members.length }} 个（可选，优先排在动态筛选结果之前）</span>
                </button>
                <div v-if="showPinnedBox" class="fss-pin-box">
                  <input
                    v-model="pinSearch"
                    class="fss-input fss-ctrl-full"
                    placeholder="搜索要置顶的节点..."
                    autocomplete="off"
                    data-1p-ignore="true"
                    data-lpignore="true"
                    data-bwignore="true"
                  />
                  <div class="fss-chip-pool">
                    <button
                      v-for="n in filteredPinNodes"
                      :key="n.id"
                      type="button"
                      class="fss-chip-btn"
                      :class="{ 'is-active': selectedPinIds.has(String(n.id)) }"
                      @click="togglePinNode(n)"
                    >
                      <FssIcon v-if="selectedPinIds.has(String(n.id))" name="pin" size="xs" />
                      <span v-else>+</span>
                      <span>{{ n.name }}</span>
                    </button>
                  </div>
                </div>
              </div>
            </div>

            <div class="fss-ge-pad">
              <div class="fss-preview-box" :class="{ 'is-err': Boolean(livePreview.regexError), 'is-empty': !livePreview.validMembers.length }">
                <div class="fss-preview-head">
                  <strong>实时匹配预览</strong>
                  <span v-if="livePreview.regexError" class="fss-preview-err">{{ livePreview.regexError }}</span>
                  <span v-else class="fss-badge" :class="livePreview.validMembers.length ? 'fss-badge--direct' : 'fss-badge--warn'">
                    命中 {{ livePreview.validMembers.length }} 个可用节点
                  </span>
                </div>
                <div v-if="livePreview.validMembers.length" class="fss-preview-chips">
                  <span v-for="(m, i) in livePreview.validMembers" :key="m.nodeId" class="fss-preview-node">
                    <em class="fss-mono">
                      <FssIcon v-if="m.pinned" name="pin" size="xs" />
                      <template v-else>#{{ i + 1 }}</template>
                    </em>
                    <span>{{ m.label }}</span>
                  </span>
                </div>
                <div v-else-if="!livePreview.regexError" class="fss-preview-empty">
                  当前筛选条件未命中任何可用节点，请修改正则或取消部分过滤条件。
                </div>
              </div>
            </div>
          </div>
        </template>

        <!-- STEP 3: Form-B KV Rows -->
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

          <template v-else>
            <div class="fss-kv-band">
              <span class="fss-kv-band-left">健康探活参数</span>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">
                <HintLabel text="健康探活 URL" hint-key="node_group_probe" />
              </div>
              <div class="fss-kv-val fss-kv-stack">
                <input
                  v-model="form.probe.url"
                  class="fss-input fss-ctrl-full fss-mono"
                  placeholder="http://www.gstatic.com/generate_204"
                  autocomplete="off"
                  data-1p-ignore="true"
                  data-lpignore="true"
                  data-bwignore="true"
                />
                <div class="fss-chip-pool">
                  <button
                    v-for="pu in PROBE_URL_PRESETS"
                    :key="pu.url"
                    type="button"
                    class="fss-btn fss-btn--xs"
                    :class="{ 'is-active-chip': form.probe.url === pu.url }"
                    @click="form.probe.url = pu.url"
                  >{{ pu.label }}</button>
                </div>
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
                <span>成员来源：</span>
                <strong>{{ form.source_mode === 'dynamic' ? '正则动态筛选' : '手动固定顺序' }}</strong>
                <span>（当前有效 {{ livePreview.validMembers.length }} 个节点）</span>
              </div>
              <div class="fss-summary-note">
                <FssIcon name="info" size="xs" />
                <span v-if="isManualStrategy">「手动选择」固定走所选成员节点，不启动后台探活（零额外 CPU / 流量开销），保存后在节点管理展开卡片即可一键热切。</span>
                <span v-else-if="livePreview.validMembers.length <= 1">当前仅 1 个成员，系统自动跳过后台周期探活；后续点击卡片上的「+」添加第 2 个成员后自动开启容灾与优选。</span>
                <span v-else>多个虚拟节点共享同一个 Xray 底层探活池（自动去重），相同成员节点不会重复发包探测；确定后立即保存生效。</span>
              </div>
            </div>
          </div>
        </template>

        <div v-if="errorMsg" class="fss-ge-pad">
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
  overflow-y: auto;
  display: flex;
  flex-direction: column;
}
.fss-ge-pad {
  padding: 10px 14px;
}
.fss-ge-source-wrap {
  padding-bottom: 6px;
  border-bottom: 1px solid var(--fss-border);
}
.fss-kv-stack {
  display: flex;
  flex-direction: column;
  gap: 7px;
  width: 100%;
}
.fss-flex-1 { flex: 1; min-width: 120px; }
.fss-pause-toggle {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 12px;
  color: var(--fss-text-2);
  cursor: pointer;
}
.fss-pause-toggle input { accent-color: var(--fss-brand); }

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

.fss-source-tabs {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 6px;
  padding: 3px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
}
.fss-seg-btn {
  padding: 6px 8px;
  border-radius: 5px;
  border: 1px solid transparent;
  background: transparent;
  color: var(--fss-text-2);
  font: inherit;
  font-size: 12px;
  cursor: pointer;
}
.fss-seg-btn.is-active {
  background: var(--fss-brand-soft);
  border-color: var(--fss-brand-border);
  color: var(--fss-brand-text);
  font-weight: 600;
}

.fss-manual-grid {
  display: grid;
  grid-template-columns: minmax(0, 1.15fr) minmax(0, 0.85fr);
  gap: 10px;
  min-height: 270px;
}
.fss-manual-col {
  display: flex;
  flex-direction: column;
  gap: 6px;
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  padding: 8px;
  min-width: 0;
}
.fss-manual-bar { display: flex; gap: 6px; }
.fss-manual-head {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: 6px;
  font-size: 11.5px;
  font-weight: 600;
  color: var(--fss-text-2);
}
.fss-manual-hint { font-size: 10.5px; font-weight: 400; color: var(--fss-text-3); }
.fss-node-pick-list,
.fss-sel-list {
  display: flex;
  flex-direction: column;
  gap: 4px;
  max-height: 260px;
  overflow-y: auto;
}
.fss-pick-row {
  display: flex;
  align-items: center;
  gap: 7px;
  padding: 6px 8px;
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
.fss-pick-meta { display: inline-flex; align-items: center; gap: 5px; font-size: 10.5px; color: var(--fss-text-3); flex: none; }
.fss-pick-proto { padding: 0 4px; border-radius: 3px; background: rgba(255, 255, 255, 0.06); }
.fss-sel-row {
  display: flex;
  align-items: center;
  gap: 6px;
  padding: 5px 7px;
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

.fss-dyn-kv { display: flex; flex-direction: column; }
.fss-cap-input {
  display: flex;
  flex-direction: row;
  align-items: center;
  justify-content: flex-start;
  gap: 8px;
}
.fss-cap-num { width: 88px; text-align: center; }
.fss-cap-max { font-size: 11.5px; color: var(--fss-text-3); }

.fss-chip-pool { display: flex; flex-wrap: wrap; gap: 5px; }
.fss-chip-btn {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  padding: 3px 8px;
  border-radius: var(--fss-radius-pill);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  color: var(--fss-text-2);
  font: inherit;
  font-size: 11px;
  cursor: pointer;
}
.fss-chip-btn:hover { border-color: var(--fss-border-strong); color: var(--fss-text); }
.fss-chip-btn.is-active {
  border-color: var(--fss-purple-border);
  background: var(--fss-purple-soft);
  color: var(--fss-purple);
  font-weight: 600;
}

.fss-pin-toggle {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  border: 0;
  padding: 2px 0;
  background: transparent;
  color: var(--fss-text-2);
  font: inherit;
  font-size: 12px;
  cursor: pointer;
  text-align: left;
}
.fss-pin-toggle:hover { color: var(--fss-text); }
.fss-pin-box {
  display: flex;
  flex-direction: column;
  gap: 7px;
  padding: 8px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}

.fss-preview-box {
  padding: 9px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-direct-border);
  background: rgba(52, 211, 153, 0.06);
  display: flex;
  flex-direction: column;
  gap: 7px;
}
.fss-preview-box.is-empty { border-color: var(--fss-warn-border); background: var(--fss-warn-soft); }
.fss-preview-box.is-err { border-color: var(--fss-block-border); background: var(--fss-block-soft); }
.fss-preview-head { display: flex; align-items: center; justify-content: space-between; gap: 8px; font-size: 12px; }
.fss-preview-err { color: var(--fss-block-text); font-size: 11.5px; }
.fss-preview-chips { display: flex; flex-wrap: wrap; gap: 5px; max-height: 110px; overflow-y: auto; }
.fss-preview-node {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  padding: 2px 7px;
  border-radius: 4px;
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  font-size: 11px;
}
.fss-preview-node em { display: inline-flex; align-items: center; font-style: normal; color: var(--fss-purple); font-size: 10px; }
.fss-preview-empty { font-size: 11.5px; color: var(--fss-warn-text); }

.fss-btn.is-active-chip {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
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
}
</style>
