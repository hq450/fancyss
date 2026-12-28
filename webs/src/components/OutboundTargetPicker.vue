<script setup>
import { ref, computed, inject, watch } from 'vue';
import {
  buildGroupedNodeOptions,
  evaluateGroupMembers,
  fixedNodeProblem,
  formatPhysicalNodeOptionLabel,
  formatVirtualNodeOptionLabel,
  resolveMainTargetInfo,
} from '../shunt/schema.js';

const props = defineProps({
  modelValue: { type: String, default: 'main' },
  nodes: { type: Array, default: () => [] },
  nodeSections: { type: Array, default: () => [] },
  nodeGroups: { type: Array, default: () => [] },
  mainTarget: { type: Object, default: null },
  currentNode: { type: Object, default: null },
  preservedOption: { type: Object, default: null },
  actionLabel: { type: String, default: '处理动作' },
  nodeLabel: { type: String, default: '出站节点' },
  compact: { type: Boolean, default: false },
});

const emit = defineEmits(['update:modelValue']);

const displayIndexMap = inject('fssDisplayIndexMap', null);
const mainInfo = computed(() =>
  resolveMainTargetInfo(props.mainTarget, props.nodes, props.currentNode, props.nodeGroups)
);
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
      vSeq: idx + 1,
      label: formatVirtualNodeOptionLabel(g, idx + 1, cnt),
    };
  })
);

const action = computed(() => {
  if (props.modelValue === 'direct') return 'direct';
  if (props.modelValue === 'block') return 'block';
  return 'proxy';
});

const lastProxyKey = ref(props.modelValue && props.modelValue !== 'direct' && props.modelValue !== 'block' ? props.modelValue : 'main');

watch(
  () => props.modelValue,
  (val) => {
    if (val && val !== 'direct' && val !== 'block') {
      lastProxyKey.value = val;
    }
  },
  { immediate: true }
);

const proxyPreservedOption = computed(() => {
  const opt = props.preservedOption;
  if (!opt || opt.key === 'direct' || opt.key === 'block') return null;
  return opt;
});

function selectAction(next) {
  if (next === 'direct') {
    emit('update:modelValue', 'direct');
  } else if (next === 'block') {
    emit('update:modelValue', 'block');
  } else {
    emit('update:modelValue', lastProxyKey.value || 'main');
  }
}

function onSelectNode(e) {
  const val = String(e.target.value || 'main');
  lastProxyKey.value = val;
  emit('update:modelValue', val);
}
</script>

<template>
  <div class="fss-target-picker" :class="{ 'is-compact': compact }">
    <div class="fss-tp-row">
      <label class="fss-tp-label">{{ actionLabel }}</label>
      <div class="fss-tp-actions" role="group" :aria-label="actionLabel">
        <button
          type="button"
          class="fss-action-btn"
          data-action="proxy"
          :class="{ 'is-active': action === 'proxy' }"
          :aria-pressed="action === 'proxy'"
          @click="selectAction('proxy')"
        >
          <span class="fss-act-dot is-proxy" aria-hidden="true" />
          <span>节点</span>
        </button>
        <button
          type="button"
          class="fss-action-btn"
          data-action="direct"
          :class="{ 'is-active': action === 'direct' }"
          :aria-pressed="action === 'direct'"
          @click="selectAction('direct')"
        >
          <span class="fss-act-dot is-direct" aria-hidden="true" />
          <span>直连</span>
        </button>
        <button
          type="button"
          class="fss-action-btn"
          data-action="block"
          :class="{ 'is-active': action === 'block' }"
          :aria-pressed="action === 'block'"
          @click="selectAction('block')"
        >
          <span class="fss-act-dot is-block" aria-hidden="true" />
          <span>屏蔽</span>
        </button>
      </div>
    </div>

    <div v-if="action === 'proxy'" class="fss-tp-row">
      <label class="fss-tp-label">{{ nodeLabel }}</label>
      <select :value="modelValue" class="fss-select fss-tp-select" @change="onSelectNode">
        <option v-if="proxyPreservedOption" :value="proxyPreservedOption.key">
          {{ proxyPreservedOption.label }}
        </option>
        <option value="main" :disabled="Boolean(mainInfo.problem)">
          ⭐ 当前主节点 ({{ mainInfo.optionLabel }})
        </option>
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

    <div v-else-if="action === 'direct'" class="fss-tp-row">
      <span class="fss-tp-label" aria-hidden="true" />
      <div class="fss-tp-mode-note is-direct">
        <strong>Xray 直连（DIRECT）</strong> · 命中后直接放行，不经过代理节点
      </div>
    </div>

    <div v-else class="fss-tp-row">
      <span class="fss-tp-label" aria-hidden="true" />
      <div class="fss-tp-mode-note is-block">
        <strong>Xray 屏蔽（REJECT）</strong> · 命中后直接拒绝并丢弃连接
      </div>
    </div>
  </div>
</template>

<style scoped>
.fss-target-picker {
  display: flex;
  flex-direction: column;
  gap: 8px;
}
.fss-target-picker.is-compact {
  gap: 6px;
}
.fss-tp-row {
  display: flex;
  align-items: center;
  gap: 8px;
}
.fss-tp-label {
  flex: 0 0 64px;
  font-size: 12px;
  color: var(--fss-text-2);
  font-weight: 500;
}
.fss-tp-actions {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
  flex: 1;
}
.fss-action-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 6px;
  min-width: 82px;
  height: 31px;
  padding: 0 14px;
  border-radius: var(--fss-radius-pill);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text-2);
  font-family: inherit;
  font-size: 12px;
  font-weight: 600;
  cursor: pointer;
  transition: border-color 0.16s ease, background 0.16s ease, color 0.16s ease, box-shadow 0.16s ease;
}
.fss-action-btn:hover {
  border-color: var(--fss-border-strong);
  color: var(--fss-text);
  background: var(--fss-surface-hover);
}
.fss-action-btn.is-active {
  color: #fff;
  box-shadow: 0 4px 12px rgba(0, 0, 0, 0.2);
}
.fss-action-btn[data-action='proxy'].is-active {
  background: linear-gradient(135deg, #1678f3, #37b4ff);
  border-color: rgba(70, 160, 255, 0.55);
}
.fss-action-btn[data-action='direct'].is-active {
  background: linear-gradient(135deg, #0f9d67, #22c55e);
  border-color: rgba(52, 211, 153, 0.55);
}
.fss-action-btn[data-action='block'].is-active {
  background: linear-gradient(135deg, #d74444, #f97316);
  border-color: rgba(248, 113, 113, 0.55);
}
.fss-act-dot {
  width: 7px;
  height: 7px;
  border-radius: 50%;
  flex: none;
}
.fss-act-dot.is-proxy { background: #38bdf8; }
.fss-act-dot.is-direct { background: #34d399; }
.fss-act-dot.is-block { background: #f87171; }
.fss-action-btn.is-active .fss-act-dot {
  background: #fff;
}

.fss-tp-select {
  flex: 1;
  min-width: 0;
  height: 31px;
  padding: 0 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-input-bg);
  color: var(--fss-text);
  font-family: inherit;
  font-size: 12px;
  outline: none;
  box-sizing: border-box;
}
.fss-tp-select:focus {
  border-color: var(--fss-brand-border);
}

.fss-tp-mode-note {
  flex: 1;
  padding: 6px 10px;
  border-radius: var(--fss-radius-sm);
  font-size: 11.5px;
  line-height: 1.45;
  border: 1px solid var(--fss-border);
}
.fss-tp-mode-note.is-direct {
  border-color: var(--fss-direct-border);
  background: var(--fss-direct-soft);
  color: var(--fss-direct-text);
}
.fss-tp-mode-note.is-block {
  border-color: var(--fss-block-border);
  background: var(--fss-block-soft);
  color: var(--fss-block-text);
}
</style>
