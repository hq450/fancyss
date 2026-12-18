<script setup>
import { ref, computed } from 'vue';
import FlowBoard from './FlowBoard.vue';
import {
  PORT_PRESETS,
  buildOrderedOutbounds,
  describeGateShort,
  targetToKey,
} from '../shunt/schema.js';

const props = defineProps({
  card: { type: Object, required: true },
  isRemaining: { type: Boolean, default: false },
  hasSpecificXrayCards: { type: Boolean, default: false },
  hasKernelCards: { type: Boolean, default: false },
  index: { type: Number, default: 0 },
  total: { type: Number, default: 1 },
  nodes: { type: Array, default: () => [] },
  currentNode: { type: Object, default: null },
  presets: { type: Array, default: () => [] },
  trafficStats: { type: Object, default: () => ({}) },
  ingressMode: { type: String, default: 'chnroute' },
  defaultOpen: { type: Boolean, default: false },
  highlightedRuleId: { type: String, default: '' },
  highlightedCard: { type: Boolean, default: false },
});

const emit = defineEmits([
  'add-rule',
  'edit-rule',
  'delete-rule',
  'toggle-rule',
  'move-rule',
  'edit-default',
  'move-outbound',
  'update-gate',
  'edit-device',
  'delete-device',
  'toggle-device',
  'move-device',
  'open-node-editor',
]);

const expanded = ref(props.defaultOpen);
const showHelpTip = ref(false);

const cardTitle = computed(() => {
  if (!props.isRemaining) return props.card.name || props.card.ip || '未命名设备';
  return props.hasSpecificXrayCards ? '剩余主机' : '全部主机';
});

const helpTooltipText = computed(() => {
  if (!props.isRemaining) {
    return `仅匹配源 IP 为 ${props.card.ip} 的主机流量；卡片内规则按自上而下顺序匹配，未命中则走本卡片兜底出站，不会落入下方剩余主机。建议在路由器 DHCP 静态分配中固定该设备 IP。`;
  }
  if (props.hasSpecificXrayCards) {
    return '匹配未命中上方专属设备分流卡片（及内核直控卡）的其余所有局域网主机流量。';
  }
  if (props.hasKernelCards) {
    return '匹配未命中上方内核直控卡片的全部局域网主机流量。';
  }
  return '当前卡片内的规则匹配所有进入 Xray 分流引擎的局域网主机。';
});

const outbounds = computed(() =>
  buildOrderedOutbounds(
    props.card.rules,
    props.card.default_target,
    props.card.outbound_order,
    props.nodes,
    props.currentNode
  )
);

const outboundLabelMap = computed(() => {
  const m = new Map();
  for (const o of outbounds.value) m.set(o.key, o);
  return m;
});

const activeRuleCount = computed(() => props.card.rules.filter((r) => r.enabled !== false).length);
const pausedRuleCount = computed(() => props.card.rules.filter((r) => r.enabled === false).length);

// Compact Demo B collapsed rule->node capsules (max 4 visible + overflow badge)
const collapsedPills = computed(() => {
  const active = props.card.rules.filter((r) => r.enabled !== false);
  const items = active.slice(0, 4).map((r) => {
    const ob = outboundLabelMap.value.get(targetToKey(r.target));
    return {
      id: r.id,
      ruleName: r.name || '规则',
      targetName: ob?.label || '节点',
      stroke: ob?.color?.stroke || '#38bdf8',
      soft: ob?.color?.soft || 'rgba(56,189,248,0.14)',
      border: ob?.color?.border || 'rgba(56,189,248,0.4)',
    };
  });
  return { items, extra: Math.max(0, active.length - 4) };
});

const defaultOutboundInfo = computed(() => outboundLabelMap.value.get(targetToKey(props.card.default_target)));
const gateChips = computed(() => describeGateShort(props.card.gate));

function iconGlyph(icon) {
  switch (icon) {
    case 'tv': return '📺';
    case 'pc': return '🖥️';
    case 'nas': return '💾';
    case 'phone': return '📱';
    case 'game': return '🎮';
    default: return props.isRemaining ? '🌐' : '💻';
  }
}

function updateGate(patch) {
  emit('update-gate', { ...props.card.gate, ...patch });
}
</script>

<template>
  <div
    class="fss-xcard"
    :class="{
      'is-remaining': isRemaining,
      'is-paused': !isRemaining && card.enabled === false,
      'is-expanded': expanded,
      'is-highlighted': highlightedCard,
    }"
  >
    <!-- Collapsed Summary Strip (Demo B Style) -->
    <div class="fss-xcard-bar" @click="expanded = !expanded">
      <div class="fss-xcard-ident">
        <span class="fss-caret" :class="{ open: expanded }">▸</span>
        <span class="fss-xcard-ico">{{ iconGlyph(card.icon) }}</span>
        <span class="fss-xcard-title">{{ cardTitle }}</span>
        <button
          type="button"
          class="fss-qmark"
          title="查看此卡片匹配范围说明"
          @click.stop="showHelpTip = !showHelpTip"
        >?</button>
        <span v-if="!isRemaining && card.ip" class="fss-xcard-ip fss-mono">{{ card.ip }}</span>
        <span v-if="!isRemaining && card.enabled === false" class="fss-badge fss-badge--muted">已暂停</span>
      </div>

      <!-- Collapsed Rule->Node Capsules -->
      <div v-if="!expanded" class="fss-xcard-pills">
        <span
          v-for="p in collapsedPills.items"
          :key="p.id"
          class="fss-mini-flow-pill"
          :style="{ background: p.soft, borderColor: p.border }"
        >
          <span class="fss-pill-rule">{{ p.ruleName }}</span>
          <span class="fss-pill-arrow" :style="{ color: p.stroke }">→</span>
          <span class="fss-pill-target">{{ p.targetName }}</span>
        </span>
        <span v-if="collapsedPills.extra > 0" class="fss-badge fss-badge--muted">+{{ collapsedPills.extra }}</span>
        <span
          v-if="defaultOutboundInfo"
          class="fss-mini-flow-pill fss-mini-flow-pill--def"
          :style="{ borderColor: defaultOutboundInfo.color.border }"
        >
          <span class="fss-pill-rule">兜底</span>
          <span class="fss-pill-arrow" :style="{ color: defaultOutboundInfo.color.stroke }">→</span>
          <span class="fss-pill-target">{{ defaultOutboundInfo.label }}</span>
        </span>
      </div>

      <!-- Summary Counters & Quick Actions -->
      <div class="fss-xcard-right">
        <span class="fss-badge fss-badge--proxy">{{ activeRuleCount }} 条规则</span>
        <span v-if="pausedRuleCount > 0" class="fss-badge fss-badge--muted">{{ pausedRuleCount }} 暂停</span>
        <span class="fss-badge">{{ outbounds.length }} 出口</span>

        <div v-if="!isRemaining" class="fss-xcard-ops" @click.stop>
          <button
            type="button"
            class="fss-icon-btn"
            :title="card.enabled === false ? '恢复此设备卡片' : '暂停此设备卡片'"
            @click="emit('toggle-device', card.id)"
          >
            <svg v-if="card.enabled === false" viewBox="0 0 12 12" width="11" height="11"><path d="M3 2l7 4-7 4z" fill="currentColor" /></svg>
            <svg v-else viewBox="0 0 12 12" width="11" height="11"><rect x="2.5" y="2" width="2.4" height="8" rx="0.6" fill="currentColor" /><rect x="7.1" y="2" width="2.4" height="8" rx="0.6" fill="currentColor" /></svg>
          </button>
          <button type="button" class="fss-icon-btn" title="上移设备卡" :disabled="index === 0" @click="emit('move-device', { from: index, to: index - 1 })">▲</button>
          <button type="button" class="fss-icon-btn" title="下移设备卡" :disabled="index === total - 1" @click="emit('move-device', { from: index, to: index + 1 })">▼</button>
          <button type="button" class="fss-icon-btn" title="编辑设备信息" @click="emit('edit-device', card)">✎</button>
          <button type="button" class="fss-icon-btn fss-icon-btn--danger" title="删除设备卡" @click="emit('delete-device', card.id)">×</button>
        </div>
      </div>
    </div>

    <div v-if="showHelpTip" class="fss-help-banner">
      <span>ℹ️ {{ helpTooltipText }}</span>
      <button type="button" class="fss-icon-btn" @click="showHelpTip = false">×</button>
    </div>

    <!-- Expanded Body: Entry Gate + Visual Flow Board -->
    <div v-if="expanded" class="fss-xcard-body">
      <div class="fss-xcard-toolbar">
        <div class="fss-gate-row">
          <span class="fss-gate-label">入口闸门</span>
          <select
            class="fss-select fss-select--compact"
            :value="card.gate.ports"
            title="允许进入 Xray 的 TCP 端口"
            @change="updateGate({ ports: $event.target.value })"
          >
            <option v-for="p in PORT_PRESETS" :key="p.value" :value="p.value">{{ p.label }}</option>
          </select>
          <label class="fss-gate-toggle" title="放行 UDP 流量进入 Xray（用于 BT、游戏语音及 UDP 规则）">
            <input type="checkbox" :checked="card.gate.udp" @change="updateGate({ udp: $event.target.checked })" />
            <span>UDP 进 Xray</span>
          </label>
          <label class="fss-gate-toggle" title="在 iptables 层拦截 UDP 443，促使浏览器回退 TCP 以精准嗅探域名">
            <input type="checkbox" :checked="card.gate.quic_block" @change="updateGate({ quic_block: $event.target.checked })" />
            <span>屏蔽 QUIC</span>
          </label>
        </div>

        <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="emit('add-rule')">
          + 添加规则
        </button>
      </div>

      <FlowBoard
        :rules="card.rules"
        :default-target="card.default_target"
        :outbound-order="card.outbound_order"
        :nodes="nodes"
        :current-node="currentNode"
        :presets="presets"
        :traffic-stats="trafficStats"
        :ingress-mode="ingressMode"
        :gate-udp="card.gate.udp"
        :highlighted-rule-id="highlightedCard ? highlightedRuleId : ''"
        @edit-rule="emit('edit-rule', $event)"
        @delete-rule="emit('delete-rule', $event)"
        @toggle-rule="emit('toggle-rule', $event)"
        @move-rule="emit('move-rule', $event)"
        @edit-default="emit('edit-default')"
        @move-outbound="emit('move-outbound', $event)"
        @open-node-editor="emit('open-node-editor', $event)"
      />
    </div>
  </div>
</template>

<style scoped>
.fss-xcard {
  border: 1px solid var(--fss-border);
  border-left: 3px solid var(--fss-accent);
  border-radius: var(--fss-radius);
  background: var(--fss-surface);
  transition: border-color 0.16s ease, box-shadow 0.16s ease, opacity 0.16s ease;
}

.fss-xcard.is-remaining {
  border-left-color: var(--fss-direct);
}

.fss-xcard.is-paused {
  opacity: 0.58;
  border-style: dashed;
  border-left-style: solid;
}

.fss-xcard.is-expanded {
  box-shadow: var(--fss-shadow);
  border-color: var(--fss-border-strong);
}

.fss-xcard.is-highlighted {
  border-color: var(--fss-accent);
  box-shadow: 0 0 0 2px var(--fss-accent-soft);
}

.fss-xcard-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 8px 10px;
  cursor: pointer;
  flex-wrap: wrap;
}

.fss-xcard-bar:hover {
  background: rgba(255, 255, 255, 0.025);
}

.fss-xcard-ident {
  display: flex;
  align-items: center;
  gap: 6px;
  min-width: 0;
}

.fss-caret {
  display: inline-block;
  color: var(--fss-text-3);
  transition: transform 0.16s ease;
  font-size: 11px;
}
.fss-caret.open {
  transform: rotate(90deg);
}

.fss-xcard-ico {
  font-size: 13px;
  line-height: 1;
}

.fss-xcard-title {
  font-size: 12.5px;
  font-weight: 600;
  color: var(--fss-text);
  white-space: nowrap;
}

.fss-qmark {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 15px;
  height: 15px;
  padding: 0;
  border-radius: 50%;
  border: 1px solid var(--fss-border);
  background: rgba(255, 255, 255, 0.05);
  color: var(--fss-text-2);
  font-size: 10px;
  cursor: pointer;
}
.fss-qmark:hover {
  border-color: var(--fss-accent);
  color: var(--fss-accent-text);
}

.fss-xcard-ip {
  font-size: 11px;
  color: var(--fss-text-3);
  padding: 1px 6px;
  border-radius: 4px;
  background: rgba(0, 0, 0, 0.22);
}

.fss-xcard-pills {
  display: flex;
  align-items: center;
  gap: 4px;
  flex-wrap: wrap;
  flex: 1;
  min-width: 160px;
}

.fss-mini-flow-pill {
  display: inline-flex;
  align-items: center;
  gap: 3px;
  padding: 1px 6px;
  border-radius: 999px;
  border: 1px solid var(--fss-border);
  font-size: 10.5px;
  max-width: 170px;
}

.fss-mini-flow-pill--def {
  background: rgba(255, 255, 255, 0.04);
  border-style: dashed;
}

.fss-pill-rule {
  color: var(--fss-text-2);
  font-weight: 400;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.fss-pill-arrow {
  flex: none;
  font-size: 10px;
}

.fss-pill-target {
  color: var(--fss-text);
  font-weight: 500;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.fss-xcard-right {
  display: flex;
  align-items: center;
  gap: 5px;
  margin-left: auto;
  flex-wrap: wrap;
}

.fss-xcard-ops {
  display: inline-flex;
  align-items: center;
  gap: 1px;
  margin-left: 3px;
}

.fss-help-banner {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 6px 10px;
  border-top: 1px dashed var(--fss-border);
  background: var(--fss-accent-soft);
  color: var(--fss-text-2);
  font-size: 11px;
}

.fss-xcard-body {
  padding: 9px 10px 11px;
  border-top: 1px solid var(--fss-border);
  background: rgba(0, 0, 0, 0.14);
  display: flex;
  flex-direction: column;
  gap: 9px;
}

.fss-xcard-toolbar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
}

.fss-gate-row {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}

.fss-gate-label {
  font-size: 11px;
  font-weight: 600;
  color: var(--fss-accent-text);
  padding: 2px 6px;
  border-radius: 4px;
  background: var(--fss-accent-soft);
}

.fss-select--compact {
  height: 24px;
  font-size: 11px;
  padding: 0 6px;
}

.fss-gate-toggle {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  font-size: 11px;
  color: var(--fss-text-2);
  cursor: pointer;
}

@media (max-width: 560px) {
  .fss-xcard-bar {
    padding: 7px 8px;
  }
  .fss-xcard-body {
    padding: 7px 6px 9px;
  }
  .fss-xcard-pills {
    min-width: 100%;
    order: 3;
  }
}
</style>
