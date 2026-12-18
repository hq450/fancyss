<script setup>
import { ref, computed, watch, nextTick, onMounted, onBeforeUnmount } from 'vue';
import {
  buildOrderedOutbounds,
  describeRuleCondition,
  formatBytes,
  targetToKey,
} from '../shunt/schema.js';

const props = defineProps({
  rules: { type: Array, required: true },
  defaultTarget: { type: Object, required: true },
  outboundOrder: { type: Array, default: () => [] },
  nodes: { type: Array, default: () => [] },
  currentNode: { type: Object, default: null },
  presets: { type: Array, default: () => [] },
  trafficStats: { type: Object, default: () => ({}) },
  ingressMode: { type: String, default: 'chnroute' },
  gateUdp: { type: Boolean, default: true },
  highlightedRuleId: { type: String, default: '' },
});

const emit = defineEmits([
  'edit-rule',
  'delete-rule',
  'toggle-rule',
  'move-rule',
  'edit-default',
  'move-outbound',
  'open-node-editor',
]);

const boardRef = ref(null);
const ruleEls = new Map();
const outboundEls = new Map();
const svgSize = ref({ w: 120, h: 200 });
const lines = ref([]);

const hoverRuleId = ref('');
const hoverOutboundKey = ref('');
const showSystemPre = ref(false);

// Drag state for left rules and right outbounds
const dragRuleIdx = ref(-1);
const dragOverRuleIdx = ref(-1);
const dragOutIdx = ref(-1);
const dragOverOutIdx = ref(-1);

const outbounds = computed(() =>
  buildOrderedOutbounds(
    props.rules,
    props.defaultTarget,
    props.outboundOrder,
    props.nodes,
    props.currentNode
  )
);

const outboundByKey = computed(() => {
  const m = new Map();
  for (const ob of outbounds.value) m.set(ob.key, ob);
  return m;
});

const maxOutboundTraffic = computed(() => {
  const map = props.trafficStats?.stats || {};
  let max = 0;
  for (const ob of outbounds.value) {
    const t = Number(map[ob.statsTag]?.total || 0);
    if (t > max) max = t;
  }
  return max;
});

function getOutboundStat(ob) {
  const ready = Number(props.trafficStats?.traffic_ready || 0) === 1;
  const entry = props.trafficStats?.stats?.[ob.statsTag];
  if (ob.kind === 'block') {
    const total = Number(entry?.total || 0);
    return { ready, total, uplink: 0, downlink: 0, ratio: 0, isBlock: true };
  }
  if (!ready || !entry) {
    return { ready: false, total: 0, uplink: 0, downlink: 0, ratio: 0, isBlock: false };
  }
  const total = Number(entry.total || 0);
  const uplink = Number(entry.uplink || 0);
  const downlink = Number(entry.downlink || 0);
  const ratio = maxOutboundTraffic.value > 0 ? Math.min(100, Math.round((total / maxOutboundTraffic.value) * 100)) : 0;
  return { ready: true, total, uplink, downlink, ratio, isBlock: false };
}

function setRuleRef(id, el) {
  if (el) ruleEls.set(id, el);
  else ruleEls.delete(id);
}

function setOutboundRef(key, el) {
  if (el) outboundEls.set(key, el);
  else outboundEls.delete(key);
}

function isUdpWarning(rule) {
  return !props.gateUdp && (rule.network === 'udp' || (rule.match_type === 'protocol' && rule.protocol?.includes('bittorrent')));
}

function isRuleHighlighted(ruleId, targetKey) {
  if (props.highlightedRuleId) return props.highlightedRuleId === ruleId;
  if (hoverRuleId.value) return hoverRuleId.value === ruleId;
  if (hoverOutboundKey.value) return hoverOutboundKey.value === targetKey;
  return false;
}

function isRuleDimmed(ruleId, targetKey) {
  const anyActive = Boolean(props.highlightedRuleId || hoverRuleId.value || hoverOutboundKey.value);
  return anyActive && !isRuleHighlighted(ruleId, targetKey);
}

function isOutboundHighlighted(key) {
  if (props.highlightedRuleId) {
    if (props.highlightedRuleId === '__default__') return targetToKey(props.defaultTarget) === key;
    const r = props.rules.find((x) => x.id === props.highlightedRuleId);
    return r ? targetToKey(r.target) === key : false;
  }
  if (hoverOutboundKey.value) return hoverOutboundKey.value === key;
  if (hoverRuleId.value) {
    if (hoverRuleId.value === '__default__') return targetToKey(props.defaultTarget) === key;
    const r = props.rules.find((x) => x.id === hoverRuleId.value);
    return r ? targetToKey(r.target) === key : false;
  }
  return false;
}

function isOutboundDimmed(key) {
  const anyActive = Boolean(props.highlightedRuleId || hoverRuleId.value || hoverOutboundKey.value);
  return anyActive && !isOutboundHighlighted(key);
}

let rafId = 0;
function scheduleRedraw() {
  if (rafId) cancelAnimationFrame(rafId);
  rafId = requestAnimationFrame(() => {
    rafId = 0;
    computeLines();
  });
}

function computeLines() {
  const board = boardRef.value;
  if (!board) return;
  const svgEl = board.querySelector('.fss-flow-svg-col');
  if (!svgEl) return;
  const sRect = svgEl.getBoundingClientRect();
  if (sRect.width <= 0 || sRect.height <= 0) return;

  svgSize.value = { w: Math.max(40, Math.round(sRect.width)), h: Math.max(60, Math.round(sRect.height)) };

  const nextLines = [];
  const addCurve = (ruleId, target, enabled, isDefault) => {
    const rEl = ruleEls.get(ruleId);
    const key = targetToKey(target);
    const oEl = outboundEls.get(key);
    if (!rEl || !oEl) return;
    const rRect = rEl.getBoundingClientRect();
    const oRect = oEl.getBoundingClientRect();
    const y1 = rRect.top + rRect.height / 2 - sRect.top;
    const y2 = oRect.top + oRect.height / 2 - sRect.top;
    const x1 = 3;
    const x2 = sRect.width - 3;
    const dx = Math.max(20, x2 - x1);
    const cx1 = x1 + dx * 0.46;
    const cx2 = x2 - dx * 0.46;
    const ob = outboundByKey.value.get(key);
    nextLines.push({
      id: `${ruleId}->${key}`,
      ruleId,
      targetKey: key,
      enabled,
      isDefault,
      x1,
      y1,
      x2,
      y2,
      d: `M ${x1.toFixed(1)} ${y1.toFixed(1)} C ${cx1.toFixed(1)} ${y1.toFixed(1)}, ${cx2.toFixed(1)} ${y2.toFixed(1)}, ${x2.toFixed(1)} ${y2.toFixed(1)}`,
      stroke: ob?.color?.stroke || '#38bdf8',
    });
  };

  for (const r of props.rules) {
    addCurve(r.id, r.target, r.enabled !== false, false);
  }
  addCurve('__default__', props.defaultTarget, true, true);
  lines.value = nextLines;
}

// Left rule drag handlers
function onRuleDragStart(idx, e) {
  dragRuleIdx.value = idx;
  if (e.dataTransfer) {
    e.dataTransfer.effectAllowed = 'move';
    e.dataTransfer.setData('text/plain', `rule:${idx}`);
  }
}
function onRuleDragOver(idx, e) {
  if (dragRuleIdx.value === -1) return;
  e.preventDefault();
  dragOverRuleIdx.value = idx;
}
function onRuleDrop(idx, e) {
  e.preventDefault();
  if (dragRuleIdx.value !== -1 && dragRuleIdx.value !== idx) {
    emit('move-rule', { from: dragRuleIdx.value, to: idx });
  }
  dragRuleIdx.value = -1;
  dragOverRuleIdx.value = -1;
}
function onRuleDragEnd() {
  dragRuleIdx.value = -1;
  dragOverRuleIdx.value = -1;
}

// Right outbound drag handlers
function onOutDragStart(idx, e) {
  dragOutIdx.value = idx;
  if (e.dataTransfer) {
    e.dataTransfer.effectAllowed = 'move';
    e.dataTransfer.setData('text/plain', `outbound:${idx}`);
  }
}
function onOutDragOver(idx, e) {
  if (dragOutIdx.value === -1) return;
  e.preventDefault();
  dragOverOutIdx.value = idx;
}
function onOutDrop(idx, e) {
  e.preventDefault();
  if (dragOutIdx.value !== -1 && dragOutIdx.value !== idx) {
    const keys = outbounds.value.map((o) => o.key);
    const [moved] = keys.splice(dragOutIdx.value, 1);
    keys.splice(idx, 0, moved);
    emit('move-outbound', keys);
  }
  dragOutIdx.value = -1;
  dragOverOutIdx.value = -1;
}
function onOutDragEnd() {
  dragOutIdx.value = -1;
  dragOverOutIdx.value = -1;
}

function nudgeOutbound(idx, delta) {
  const targetIdx = idx + delta;
  if (targetIdx < 0 || targetIdx >= outbounds.value.length) return;
  const keys = outbounds.value.map((o) => o.key);
  const [moved] = keys.splice(idx, 1);
  keys.splice(targetIdx, 0, moved);
  emit('move-outbound', keys);
}

let ro = null;
onMounted(() => {
  nextTick(scheduleRedraw);
  if (typeof ResizeObserver !== 'undefined' && boardRef.value) {
    ro = new ResizeObserver(scheduleRedraw);
    ro.observe(boardRef.value);
  }
  window.addEventListener('resize', scheduleRedraw);
});

onBeforeUnmount(() => {
  if (rafId) cancelAnimationFrame(rafId);
  if (ro) ro.disconnect();
  window.removeEventListener('resize', scheduleRedraw);
});

watch(
  [() => props.rules, () => props.defaultTarget, () => props.outboundOrder, () => props.trafficStats, showSystemPre],
  () => nextTick(scheduleRedraw),
  { deep: true }
);
</script>

<template>
  <div ref="boardRef" class="fss-flow-wrap">
    <!-- Collapsible System Built-in Pre-rules Bar -->
    <div class="fss-syspre">
      <button type="button" class="fss-syspre-toggle" @click="showSystemPre = !showSystemPre">
        <span class="fss-syspre-caret" :class="{ open: showSystemPre }">▸</span>
        <span class="fss-syspre-title">系统内置前置规则</span>
        <span class="fss-badge fss-badge--muted">私网 · {{ ingressMode === 'chnroute' ? '大陆IP' : '全量引流' }} · 全局黑白名单</span>
        <span class="fss-syspre-hint">{{ showSystemPre ? '收起' : '展开查看' }}</span>
      </button>
      <div v-if="showSystemPre" class="fss-syspre-list">
        <div class="fss-syspre-item">
          <span class="fss-badge fss-badge--kernel">内核直通</span>
          <span>局域网 / 私有 IP (ignlist)</span>
          <span class="fss-syspre-arrow">→</span>
          <span class="fss-badge fss-badge--direct">直连</span>
        </div>
        <div v-if="ingressMode === 'chnroute'" class="fss-syspre-item">
          <span class="fss-badge fss-badge--kernel">内核直通</span>
          <span>大陆 IP 段 (chnroute)</span>
          <span class="fss-syspre-arrow">→</span>
          <span class="fss-badge fss-badge--direct">直连</span>
        </div>
        <div class="fss-syspre-item">
          <span class="fss-badge fss-badge--muted">全局内置</span>
          <span>全局白名单 (white_list)</span>
          <span class="fss-syspre-arrow">→</span>
          <span class="fss-badge fss-badge--direct">直连</span>
        </div>
        <div class="fss-syspre-item">
          <span class="fss-badge fss-badge--muted">全局内置</span>
          <span>全局黑名单 (black_list)</span>
          <span class="fss-syspre-arrow">→</span>
          <span class="fss-badge fss-badge--proxy">主节点</span>
        </div>
      </div>
    </div>

    <!-- Three-column Flow Board (preserved on both desktop & narrow mobile!) -->
    <div class="fss-flow-grid">
      <!-- Column 1: Narrower Left Rule Cards (non-bold smaller title, draggable, pausable) -->
      <div class="fss-flow-col fss-flow-col--rules">
        <div class="fss-col-head">
          <span>匹配规则（自上而下）</span>
          <span class="fss-col-sub">可拖拽调序 / 暂停</span>
        </div>

        <div
          v-for="(rule, idx) in rules"
          :key="rule.id"
          :ref="(el) => setRuleRef(rule.id, el)"
          class="fss-rule-card"
          :class="{
            'is-paused': rule.enabled === false,
            'is-highlighted': isRuleHighlighted(rule.id, targetToKey(rule.target)),
            'is-dimmed': isRuleDimmed(rule.id, targetToKey(rule.target)),
            'is-dragover': dragOverRuleIdx === idx && dragRuleIdx !== idx,
          }"
          draggable="true"
          @dragstart="onRuleDragStart(idx, $event)"
          @dragover="onRuleDragOver(idx, $event)"
          @drop="onRuleDrop(idx, $event)"
          @dragend="onRuleDragEnd"
          @mouseenter="hoverRuleId = rule.id"
          @mouseleave="hoverRuleId = ''"
        >
          <div class="fss-rule-top">
            <span class="fss-drag-grip" title="拖动调整优先级">⋮⋮</span>
            <span class="fss-rule-idx">{{ idx + 1 }}</span>
            <button
              type="button"
              class="fss-rule-name"
              :title="rule.name || '未命名规则'"
              @click="emit('edit-rule', rule)"
            >
              {{ rule.name || '未命名规则' }}
            </button>
            <div class="fss-rule-actions">
              <button
                type="button"
                class="fss-mini-btn"
                :title="rule.enabled === false ? '恢复匹配' : '暂停此规则'"
                :class="{ 'is-paused-btn': rule.enabled === false }"
                @click.stop="emit('toggle-rule', rule.id)"
              >
                <svg v-if="rule.enabled === false" viewBox="0 0 12 12" width="10" height="10"><path d="M3 2l7 4-7 4z" fill="currentColor" /></svg>
                <svg v-else viewBox="0 0 12 12" width="10" height="10"><rect x="2.5" y="2" width="2.4" height="8" rx="0.6" fill="currentColor" /><rect x="7.1" y="2" width="2.4" height="8" rx="0.6" fill="currentColor" /></svg>
              </button>
              <button
                type="button"
                class="fss-mini-btn"
                title="上移"
                :disabled="idx === 0"
                @click.stop="emit('move-rule', { from: idx, to: idx - 1 })"
              >▲</button>
              <button
                type="button"
                class="fss-mini-btn"
                title="下移"
                :disabled="idx === rules.length - 1"
                @click.stop="emit('move-rule', { from: idx, to: idx + 1 })"
              >▼</button>
              <button
                type="button"
                class="fss-mini-btn fss-mini-btn--del"
                title="删除规则"
                @click.stop="emit('delete-rule', rule.id)"
              >×</button>
            </div>
          </div>

          <div
            v-if="rule.enabled === false || describeRuleCondition(rule, presets).length || isUdpWarning(rule)"
            class="fss-rule-meta"
            @click="emit('edit-rule', rule)"
          >
            <span v-if="rule.enabled === false" class="fss-chip fss-chip--paused">已暂停</span>
            <span
              v-for="(chip, cidx) in describeRuleCondition(rule, presets)"
              :key="cidx"
              class="fss-chip"
            >{{ chip }}</span>
            <span v-if="isUdpWarning(rule)" class="fss-chip fss-chip--warn" title="入口闸门未开启 UDP 进入 Xray">UDP未进</span>
          </div>

          <span
            class="fss-anchor fss-anchor--right"
            :style="{
              background: rule.enabled === false ? 'var(--fss-text-3)' : (outboundByKey.get(targetToKey(rule.target))?.color?.stroke || '#38bdf8')
            }"
          />
        </div>

        <!-- Pinned Catch-all Rule -->
        <div
          :ref="(el) => setRuleRef('__default__', el)"
          class="fss-rule-card fss-rule-card--default"
          :class="{
            'is-highlighted': isRuleHighlighted('__default__', targetToKey(defaultTarget)),
            'is-dimmed': isRuleDimmed('__default__', targetToKey(defaultTarget)),
          }"
          @mouseenter="hoverRuleId = '__default__'"
          @mouseleave="hoverRuleId = ''"
          @click="emit('edit-default')"
        >
          <div class="fss-rule-top">
            <span class="fss-rule-idx fss-rule-idx--def">兜</span>
            <span class="fss-rule-name fss-rule-name--default">剩余流量</span>
            <span class="fss-rule-def-edit">改出站</span>
          </div>
          <span
            class="fss-anchor fss-anchor--right"
            :style="{ background: outboundByKey.get(targetToKey(defaultTarget))?.color?.stroke || '#34d399' }"
          />
        </div>
      </div>

      <!-- Column 2: Wider Middle SVG Bezier Flow Canvas -->
      <div class="fss-flow-svg-col">
        <svg
          class="fss-flow-svg"
          :viewBox="`0 0 ${svgSize.w} ${svgSize.h}`"
          preserveAspectRatio="none"
        >
          <g v-for="ln in lines" :key="ln.id">
            <!-- Soft glow line when highlighted -->
            <path
              v-if="ln.enabled && isRuleHighlighted(ln.ruleId, ln.targetKey)"
              :d="ln.d"
              fill="none"
              :stroke="ln.stroke"
              stroke-width="6"
              stroke-opacity="0.24"
              stroke-linecap="round"
            />
            <!-- Main Bezier curve -->
            <path
              :d="ln.d"
              fill="none"
              :stroke="ln.enabled ? ln.stroke : '#64748b'"
              :stroke-width="isRuleHighlighted(ln.ruleId, ln.targetKey) ? 2.6 : (ln.isDefault ? 1.8 : 1.75)"
              :stroke-dasharray="!ln.enabled ? '3 4' : (ln.isDefault ? '5 3' : 'none')"
              :stroke-opacity="!ln.enabled ? 0.34 : (isRuleDimmed(ln.ruleId, ln.targetKey) ? 0.16 : (isRuleHighlighted(ln.ruleId, ln.targetKey) ? 0.98 : 0.72))"
              stroke-linecap="round"
              class="fss-flow-path"
            />
            <!-- Target arrow chevron -->
            <circle
              :cx="ln.x2"
              :cy="ln.y2"
              :r="isRuleHighlighted(ln.ruleId, ln.targetKey) ? 3.2 : 2.3"
              :fill="ln.enabled ? ln.stroke : '#64748b'"
              :fill-opacity="!ln.enabled ? 0.35 : (isRuleDimmed(ln.ruleId, ln.targetKey) ? 0.2 : 0.92)"
            />
          </g>
        </svg>
      </div>

      <!-- Column 3: Wider Right Outbound Cards (Direct -> Block -> Proxy, draggable, cumulative traffic) -->
      <div class="fss-flow-col fss-flow-col--outbounds">
        <div class="fss-col-head">
          <span>出站节点 / 累计流量</span>
          <span class="fss-col-sub">可拖拽调序</span>
        </div>

        <div
          v-for="(ob, idx) in outbounds"
          :key="ob.key"
          :ref="(el) => setOutboundRef(ob.key, el)"
          class="fss-out-card"
          :class="{
            'is-highlighted': isOutboundHighlighted(ob.key),
            'is-dimmed': isOutboundDimmed(ob.key),
            'is-dragover': dragOverOutIdx === idx && dragOutIdx !== idx,
            'has-err': Boolean(ob.cfgErr),
          }"
          :style="{ '--ob-stroke': ob.color.stroke, '--ob-soft': ob.color.soft, '--ob-border': ob.color.border, '--ob-text': ob.color.text }"
          draggable="true"
          @dragstart="onOutDragStart(idx, $event)"
          @dragover="onOutDragOver(idx, $event)"
          @drop="onOutDrop(idx, $event)"
          @dragend="onOutDragEnd"
          @mouseenter="hoverOutboundKey = ob.key"
          @mouseleave="hoverOutboundKey = ''"
        >
          <span class="fss-anchor fss-anchor--left" :style="{ background: ob.color.stroke }" />

          <div class="fss-out-head">
            <span class="fss-drag-grip" title="拖动调整出口卡片顺序">⋮⋮</span>
            <span class="fss-out-dot" :style="{ background: ob.color.stroke }" />
            <span class="fss-out-name" :title="ob.label">{{ ob.label }}</span>
            <div class="fss-out-move">
              <button
                type="button"
                class="fss-mini-btn"
                title="上移出口卡"
                :disabled="idx === 0"
                @click.stop="nudgeOutbound(idx, -1)"
              >▲</button>
              <button
                type="button"
                class="fss-mini-btn"
                title="下移出口卡"
                :disabled="idx === outbounds.length - 1"
                @click.stop="nudgeOutbound(idx, 1)"
              >▼</button>
            </div>
          </div>

          <div class="fss-out-sub">
            <span class="fss-out-tag">{{ ob.subLabel }}</span>
            <span class="fss-out-refs">
              {{ ob.activeRuleIds.length }} 条生效<template v-if="ob.pausedRuleIds.length"> · {{ ob.pausedRuleIds.length }} 暂停</template><template v-if="ob.isDefault"> · 兜底</template>
            </span>
          </div>

          <!-- Cumulative Traffic Row -->
          <div class="fss-out-traffic" :title="ob.kind === 'block' ? '拦截出站不产生外部转发流量' : '该出站自本次启动以来的累计流量'">
            <template v-if="getOutboundStat(ob).isBlock">
              <span class="fss-traffic-total fss-mono">已拦截</span>
              <span class="fss-traffic-split fss-mono">BLACKHOLE</span>
            </template>
            <template v-else-if="getOutboundStat(ob).ready">
              <span class="fss-traffic-total fss-mono">{{ formatBytes(getOutboundStat(ob).total) }}</span>
              <span class="fss-traffic-split fss-mono">
                ↑{{ formatBytes(getOutboundStat(ob).uplink) }} · ↓{{ formatBytes(getOutboundStat(ob).downlink) }}
              </span>
            </template>
            <template v-else>
              <span class="fss-traffic-total fss-mono fss-traffic-na">--</span>
              <span class="fss-traffic-split">等待 Xray 统计</span>
            </template>
          </div>

          <div v-if="ob.cfgErr" class="fss-out-err">
            <span>⚠️ {{ ob.cfgErr }}</span>
            <button v-if="ob.kind === 'node'" type="button" class="fss-link-btn" @click.stop="emit('open-node-editor', ob.target.node_id)">去修复</button>
          </div>

          <div class="fss-out-bar">
            <div
              class="fss-out-bar-fill"
              :style="{ width: `${getOutboundStat(ob).ratio}%`, background: ob.color.stroke }"
            />
          </div>
        </div>
      </div>
    </div>
  </div>
</template>

<style scoped>
.fss-flow-wrap {
  display: flex;
  flex-direction: column;
  gap: 8px;
  container-type: inline-size;
}

.fss-syspre {
  border: 1px dashed var(--fss-border);
  border-radius: var(--fss-radius-sm);
  background: rgba(0, 0, 0, 0.14);
}

.fss-syspre-toggle {
  display: flex;
  align-items: center;
  gap: 6px;
  width: 100%;
  padding: 5px 8px;
  background: transparent;
  border: 0;
  color: var(--fss-text-2);
  font-family: inherit;
  font-size: 11px;
  cursor: pointer;
  text-align: left;
  flex-wrap: wrap;
}

.fss-syspre-caret {
  display: inline-block;
  transition: transform 0.16s ease;
  color: var(--fss-text-3);
}
.fss-syspre-caret.open {
  transform: rotate(90deg);
}

.fss-syspre-title {
  color: var(--fss-text);
  font-weight: 500;
}

.fss-syspre-hint {
  margin-left: auto;
  font-size: 10.5px;
  color: var(--fss-text-3);
}

.fss-syspre-list {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(220px, 1fr));
  gap: 5px 10px;
  padding: 4px 10px 8px;
  border-top: 1px dashed var(--fss-border);
}

.fss-syspre-item {
  display: flex;
  align-items: center;
  gap: 6px;
  font-size: 11px;
  color: var(--fss-text-2);
}

.fss-syspre-arrow {
  color: var(--fss-text-3);
  margin-left: auto;
}

/* Three-column visual flow layout:
 * Narrower left rule column, wider middle SVG Bezier area, wider right outbound cards.
 */
.fss-flow-grid {
  display: grid;
  grid-template-columns: minmax(156px, 27%) minmax(108px, 31%) minmax(210px, 42%);
  align-items: stretch;
  gap: 0;
  width: 100%;
  position: relative;
}

.fss-flow-col {
  display: flex;
  flex-direction: column;
  gap: 6px;
  min-width: 0;
}

.fss-col-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 4px;
  padding: 0 2px 2px;
  font-size: 10.5px;
  color: var(--fss-text-3);
}

.fss-col-sub {
  font-size: 10px;
  opacity: 0.85;
}

/* Left Rule Card: compact, smaller non-bold rule name */
.fss-rule-card {
  position: relative;
  display: flex;
  flex-direction: column;
  gap: 3px;
  padding: 5px 7px 5px 6px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  transition: border-color 0.15s ease, background 0.15s ease, opacity 0.15s ease, transform 0.12s ease;
  cursor: grab;
  min-width: 0;
}

.fss-rule-card:hover,
.fss-rule-card.is-highlighted {
  border-color: var(--fss-border-strong);
  background: var(--fss-surface-hover);
}

.fss-rule-card.is-paused {
  opacity: 0.56;
  border-style: dashed;
  background: rgba(0, 0, 0, 0.18);
}

.fss-rule-card.is-dimmed {
  opacity: 0.34;
}

.fss-rule-card.is-dragover {
  border-color: var(--fss-accent);
  box-shadow: 0 -2px 0 0 var(--fss-accent);
}

.fss-rule-card--default {
  border-style: dashed;
  border-color: rgba(148, 184, 206, 0.34);
  cursor: pointer;
}

.fss-rule-top {
  display: flex;
  align-items: center;
  gap: 4px;
  min-width: 0;
}

.fss-drag-grip {
  flex: none;
  font-size: 10px;
  line-height: 1;
  color: var(--fss-text-3);
  cursor: grab;
  user-select: none;
  letter-spacing: -1px;
}

.fss-rule-idx {
  flex: none;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  min-width: 15px;
  height: 15px;
  padding: 0 3px;
  border-radius: 3px;
  background: rgba(255, 255, 255, 0.06);
  color: var(--fss-text-3);
  font-size: 9.5px;
  font-family: var(--fss-mono);
}

.fss-rule-idx--def {
  background: var(--fss-direct-soft);
  color: var(--fss-direct);
}

/* Explicitly smaller, non-bold rule title per user A1 */
.fss-rule-name {
  flex: 1;
  min-width: 0;
  padding: 0;
  border: 0;
  background: transparent;
  color: var(--fss-text);
  font-family: inherit;
  font-size: 11.5px;
  font-weight: 400;
  text-align: left;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  cursor: pointer;
}

.fss-rule-name--default {
  color: var(--fss-text-2);
}

.fss-rule-def-edit {
  flex: none;
  font-size: 10px;
  color: var(--fss-accent-text);
  opacity: 0.85;
}

.fss-rule-actions {
  flex: none;
  display: inline-flex;
  align-items: center;
  gap: 1px;
}

.fss-mini-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 16px;
  height: 16px;
  padding: 0;
  border: 0;
  border-radius: 3px;
  background: transparent;
  color: var(--fss-text-3);
  font-size: 8.5px;
  cursor: pointer;
  transition: background 0.12s ease, color 0.12s ease;
}

.fss-mini-btn:hover:not(:disabled) {
  background: rgba(255, 255, 255, 0.12);
  color: var(--fss-text);
}

.fss-mini-btn:disabled {
  opacity: 0.22;
  cursor: not-allowed;
}

.fss-mini-btn.is-paused-btn {
  color: var(--fss-warn);
  background: var(--fss-warn-soft);
}

.fss-mini-btn--del:hover:not(:disabled) {
  color: var(--fss-block);
  background: var(--fss-block-soft);
}

.fss-rule-meta {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 3px;
  padding-left: 19px;
  cursor: pointer;
}

.fss-chip {
  display: inline-flex;
  align-items: center;
  padding: 0 4px;
  border-radius: 3px;
  font-size: 9.5px;
  line-height: 1.45;
  background: rgba(255, 255, 255, 0.06);
  color: var(--fss-text-3);
  font-family: var(--fss-mono);
}

.fss-chip--paused {
  background: var(--fss-warn-soft);
  color: var(--fss-warn);
  font-family: var(--fss-font);
}

.fss-chip--warn {
  background: var(--fss-block-soft);
  color: var(--fss-block);
  font-family: var(--fss-font);
}

/* Anchors */
.fss-anchor {
  position: absolute;
  top: 50%;
  width: 7px;
  height: 7px;
  border-radius: 50%;
  transform: translateY(-50%);
  box-shadow: 0 0 0 2px var(--fss-surface);
  pointer-events: none;
}

.fss-anchor--right {
  right: -4px;
}

.fss-anchor--left {
  left: -4px;
}

/* Middle SVG Bezier Flow Canvas */
.fss-flow-svg-col {
  position: relative;
  min-height: 80px;
  width: 100%;
  overflow: visible;
}

.fss-flow-svg {
  position: absolute;
  inset: 0;
  width: 100%;
  height: 100%;
  overflow: visible;
  pointer-events: none;
}

.fss-flow-path {
  transition: stroke-opacity 0.16s ease, stroke-width 0.16s ease;
}

/* Right Outbound Cards: wider, draggable, cumulative traffic */
.fss-out-card {
  position: relative;
  display: flex;
  flex-direction: column;
  gap: 4px;
  padding: 7px 10px 8px 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--ob-border, var(--fss-border));
  background: linear-gradient(135deg, var(--ob-soft, rgba(56, 189, 248, 0.08)), var(--fss-surface-2) 68%);
  transition: border-color 0.15s ease, transform 0.12s ease, opacity 0.15s ease, box-shadow 0.15s ease;
  cursor: grab;
  overflow: hidden;
  min-width: 0;
}

.fss-out-card:hover,
.fss-out-card.is-highlighted {
  border-color: var(--ob-stroke, var(--fss-accent));
  box-shadow: 0 2px 12px rgba(0, 0, 0, 0.24);
}

.fss-out-card.is-dimmed {
  opacity: 0.34;
}

.fss-out-card.is-dragover {
  border-color: var(--fss-accent);
  box-shadow: 0 -2px 0 0 var(--fss-accent);
}

.fss-out-head {
  display: flex;
  align-items: center;
  gap: 5px;
  min-width: 0;
}

.fss-out-dot {
  flex: none;
  width: 7px;
  height: 7px;
  border-radius: 50%;
}

.fss-out-name {
  flex: 1;
  min-width: 0;
  font-size: 12px;
  font-weight: 600;
  color: var(--fss-text);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.fss-out-move {
  flex: none;
  display: inline-flex;
  align-items: center;
  gap: 1px;
}

.fss-out-sub {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  font-size: 10.5px;
  color: var(--fss-text-3);
}

.fss-out-tag {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  color: var(--ob-text, var(--fss-text-2));
}

.fss-out-refs {
  flex: none;
  white-space: nowrap;
}

.fss-out-traffic {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: 6px;
  padding: 3px 6px;
  border-radius: 4px;
  background: rgba(0, 0, 0, 0.22);
  font-variant-numeric: tabular-nums;
}

.fss-traffic-total {
  font-size: 11.5px;
  font-weight: 600;
  color: var(--fss-text);
  white-space: nowrap;
}

.fss-traffic-na {
  color: var(--fss-text-3);
}

.fss-traffic-split {
  font-size: 10px;
  color: var(--fss-text-3);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.fss-out-err {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 4px;
  font-size: 10.5px;
  color: var(--fss-block);
}

.fss-link-btn {
  border: 0;
  background: transparent;
  color: var(--fss-accent-text);
  font-size: 10.5px;
  cursor: pointer;
  text-decoration: underline;
  padding: 0;
}

.fss-out-bar {
  position: absolute;
  left: 0;
  right: 0;
  bottom: 0;
  height: 2.5px;
  background: rgba(255, 255, 255, 0.05);
}

.fss-out-bar-fill {
  height: 100%;
  transition: width 0.3s ease;
  opacity: 0.78;
}

/* Mobile / narrow screens: KEEP the 3-column visual flow side-by-side! */
@media (max-width: 560px) {
  .fss-flow-grid {
    grid-template-columns: minmax(104px, 30%) minmax(54px, 24%) minmax(136px, 46%);
  }
  .fss-col-sub { display: none; }
  .fss-rule-card { padding: 4px 5px; gap: 2px; }
  .fss-rule-name { font-size: 10.5px; }
  .fss-rule-idx { display: none; }
  .fss-mini-btn { width: 14px; height: 14px; font-size: 8px; }
  .fss-rule-meta { padding-left: 10px; }
  .fss-out-card { padding: 5px 6px 6px 7px; gap: 3px; }
  .fss-out-name { font-size: 11px; }
  .fss-out-sub { font-size: 9.5px; }
  .fss-out-traffic { flex-direction: column; align-items: flex-start; gap: 1px; padding: 2px 5px; }
  .fss-traffic-total { font-size: 10.5px; }
  .fss-traffic-split { font-size: 9px; }
}

@container (max-width: 520px) {
  .fss-flow-grid {
    grid-template-columns: minmax(104px, 30%) minmax(54px, 24%) minmax(136px, 46%);
  }
  .fss-col-sub { display: none; }
  .fss-rule-card { padding: 4px 5px; gap: 2px; }
  .fss-rule-name { font-size: 10.5px; }
  .fss-rule-idx { display: none; }
  .fss-mini-btn { width: 14px; height: 14px; font-size: 8px; }
  .fss-rule-meta { padding-left: 10px; }
  .fss-out-card { padding: 5px 6px 6px 7px; gap: 3px; }
  .fss-out-name { font-size: 11px; }
  .fss-out-sub { font-size: 9.5px; }
  .fss-out-traffic { flex-direction: column; align-items: flex-start; gap: 1px; padding: 2px 5px; }
  .fss-traffic-total { font-size: 10.5px; }
  .fss-traffic-split { font-size: 9px; }
}
</style>
