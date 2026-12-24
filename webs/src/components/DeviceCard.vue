<script setup>
import { vReorder } from '../shunt/reorder.js';
import { ref, computed, watch } from 'vue';
import DeviceStrip from './DeviceStrip.vue';
import DeviceGate from './DeviceGate.vue';
import FlowBoard from './FlowBoard.vue';
import {
  MODE_LABELS,
  MATCH_MODE_LABELS,
  cardDisplayName,
  describeGateShort,
  formatCardMembersSummary,
  formatMemberTarget,
  getIngressModeInfo,
  getDeviceIpStackStatus,
  hasActiveProxyOrBlockRule,
  hasCnDirectProtection,
  isCardStandby,
  normalizeIngressMode,
  normalizeTarget,
  resolveNodeTarget,
} from '../shunt/schema.js';

const props = defineProps({
  card: { type: Object, required: true },
  isRemaining: { type: Boolean, default: false },
  mainMode: { type: Number, required: true },
  defaultMode: { type: [String, Number], default: 'follow' },
  sharedOnly: Boolean,
  globalConfirmed: Boolean,
  filtered: Boolean,
  index: { type: Number, default: 0 },
  total: { type: Number, default: 1 },
  nodes: { type: Array, default: () => [] },
  nodeGroups: { type: Array, default: () => [] },
  mainTarget: { type: Object, default: null },
  observatory: { type: Object, default: null },
  probing: { type: Boolean, default: false },
  currentNode: { type: Object, default: null },
  presets: { type: Array, default: () => [] },
  trafficStats: { type: Object, default: () => ({}) },
  proxyIpv6: { type: Boolean, default: false },
  blacklistPolicy: { type: String, default: 'after_user_rules' },
  conflict: { type: Object, default: null },
  isModified: { type: Boolean, default: false },
  expanded: { type: Boolean, default: null },
  defaultOpen: { type: Boolean, default: false },
  expandAllTick: { type: Number, default: 0 },
  collapseAllTick: { type: Number, default: 0 },
  focusCardTick: { type: Number, default: 0 },
  highlightedRuleId: { type: String, default: '' },
  highlightedCard: { type: Boolean, default: false },
});

const emit = defineEmits([
  'toggle-expand',
  'add-rule',
  'edit-rule',
  'duplicate-rule',
  'delete-rule',
  'toggle-rule',
  'move-rule',
  'edit-default',
  'move-outbound',
  'update-gate',
  'update-mode',
  'use-main',
  'request-switch-global',
  'insert-cn-direct',
  'ack-global',
  'open-guide',
  'edit-device',
  'manage-members',
  'toggle-member',
  'remove-member',
  'export-template',
  'duplicate-device',
  'delete-device',
  'toggle-device',
  'move-device',
  'pause-conflict-card',
  'open-node-editor',
]);

const noRules = Object.freeze([]);
const localExpanded = ref(props.defaultOpen);
const isExpanded = computed(() => (props.expanded !== null ? props.expanded : localExpanded.value));
function toggleExpand() {
  if (props.expanded !== null) {
    emit('toggle-expand', props.card.id);
  } else {
    localExpanded.value = !localExpanded.value;
  }
}
const gateRef = ref(null);
const dormant = computed(() => false);
const standby = computed(() => !props.isRemaining && isCardStandby(props.card));
const cardMembers = computed(() => (Array.isArray(props.card.members) ? props.card.members : []));
const fine = computed(() => props.card.mode === 7 || props.sharedOnly);
const portLabel = computed(() => {
  if (props.card.mode === 0 || dormant.value) return '';
  return { common: '常用端口', all: '全端口', web: '80 / 443', 443: '仅 443', custom: '自定义' }[props.card.gate.ports];
});

watch(() => props.expandAllTick, (v) => { if (v > 0 && props.expanded === null) localExpanded.value = true; });
watch(() => props.collapseAllTick, (v) => { if (v > 0 && props.expanded === null) localExpanded.value = false; });
watch(() => props.focusCardTick, (v) => { if (v > 0 && props.expanded === null) localExpanded.value = true; });

const cardIngressMode = computed(() => normalizeIngressMode(props.card.gate?.ingress_mode));
const ingressInfo = computed(() => getIngressModeInfo(cardIngressMode.value));
const isOnDemand = computed(() => cardIngressMode.value === 'on_demand');
const ipStack = computed(() =>
  getDeviceIpStackStatus(props.card, { isRemaining: props.isRemaining, proxyIpv6: props.proxyIpv6 })
);

const cardAddrDisplay = computed(() => {
  if (props.isRemaining) return '';
  return formatCardMembersSummary(props.card);
});

const cardAddrTooltip = computed(() => {
  if (props.isRemaining) return '';
  if (!cardMembers.value.length) return '待命模板（0 台设备）';
  return cardMembers.value.map((m) => {
    const label = MATCH_MODE_LABELS[m.match_mode] || '仅 IP';
    const target = m.match_mode === 'ip_mac' ? `${m.ip} · ${m.mac}` : formatMemberTarget(m);
    const state = m.enabled === false ? ' [已暂停]' : '';
    return `${m.label || target}（${label}: ${target}）${state}`;
  }).join('；');
});

const cardTitle = computed(() => props.isRemaining ? (props.card.name || '剩余主机') : cardDisplayName(props.card));
const helpTooltipText = computed(() => {
  if (props.isRemaining) return '仅接管未匹配上方启用策略的流量。';
  if (standby.value) return '当前未启用任何适用设备，处于待命模板状态，不占用防火墙和 Xray 端口。';
  return [`适用设备：${cardAddrTooltip.value}`, ipStack.value.tip, '匹配后即停止，不再尝试下方策略。'].join(' · ');
});

const canDrag = computed(() => !props.filtered && !props.isRemaining && props.total > 1);
const activeRuleCount = computed(() => props.card.rules.filter((r) => r.enabled !== false).length);
const pausedRuleCount = computed(() => props.card.rules.filter((r) => r.enabled === false).length);
const defaultTargetKind = computed(() => normalizeTarget(props.card.default_target).kind);

const fallbackShortLabel = computed(() => {
  if (dormant.value) return '暂不匹配';
  if (props.card.mode === 0) return '直连';
  if (!fine.value) {
    if (props.mainMode === 7 && props.card.outbound_policy === 'follow_shunt') return '跟随剩余主机';
    if (props.mainTarget?.kind === 'group') {
      const grp = (props.nodeGroups || []).find((g) => g.id === props.mainTarget.group_id);
      return `主·⚡${grp?.name || props.mainTarget.label_snapshot || '虚拟节点'}`;
    }
    return '主节点';
  }
  if (isOnDemand.value) return '直连';
  const r = resolveNodeTarget(props.card.default_target, props.nodes, props.currentNode, [], props.nodeGroups, props.mainTarget);
  if (r.kind === 'direct') return '直连';
  if (r.kind === 'block') return '屏蔽';
  if (r.kind === 'main') return r.isVirtualMain ? `主·⚡${r.label}` : '主节点';
  if (r.kind === 'group') return `⚡ ${r.label}`;
  const clean = String(r.label || '').replace(/^[\u{1F1E6}-\u{1F1FF}\u{1F6E1}\u{FE0F}\s]+/gu, '').trim();
  return clean || '节点';
});

const warning = computed(() => {
  if (standby.value) return '待命模板';
  if (props.conflict) return props.conflict.badge;
  if (isGlobalPureProxyUnacked.value) return '纯全局';
  return ipStack.value.warn ? ipStack.value.shortLabel : '';
});
const compactRuleSummary = computed(() => {
  if (props.card.mode === 0) return '不通过代理，全部流量直连';
  if (!fine.value) return [MODE_LABELS[props.card.mode], ...describeGateShort(props.card.gate), fallbackShortLabel.value].join(' · ');
  const parts = [`${activeRuleCount.value} 条生效`];
  if (pausedRuleCount.value > 0) parts.push(`${pausedRuleCount.value} 暂停`);
  return [ingressInfo.value.label, ...parts, (isOnDemand.value ? '其余' : '兜底') + fallbackShortLabel.value].join(' · ');
});

const hasGenuineCnDirect = computed(() => hasCnDirectProtection(props.card.rules, props.presets));

const isGlobalPureProxyUnacked = computed(
  () =>
    fine.value && !props.sharedOnly && !standby.value && cardIngressMode.value === 'all' &&
    defaultTargetKind.value !== 'direct' &&
    !hasGenuineCnDirect.value &&
    props.card.enabled && !props.globalConfirmed
);

const isGlobalPureProxyAcked = computed(
  () =>
    fine.value && !props.sharedOnly && !standby.value && cardIngressMode.value === 'all' &&
    defaultTargetKind.value !== 'direct' &&
    !hasGenuineCnDirect.value &&
    props.card.enabled && props.globalConfirmed
);

const healthBanner = computed(() => {
  if (!props.isRemaining && props.conflict && !isGlobalPureProxyUnacked.value) {
    return {
      tone: props.conflict.level === 'full_shadow' ? 'warn' : 'info',
      kind: 'conflict',
      icon: props.conflict.level === 'full_shadow' ? '⚠️' : 'ℹ️',
      title: props.conflict.badge.replace(/^⚠\s*|^ℹ\s*/, ''),
      text: props.conflict.summary,
    };
  }
  if (!fine.value || props.sharedOnly) return null;
  if (cardIngressMode.value === 'on_demand' && activeRuleCount.value === 0) {
    return {
      tone: 'info',
      kind: 'ondemand_empty',
      icon: 'ℹ️',
      title: '按需引流待配置',
      text: '当前尚未启用任何规则：除全局黑名单外，该设备所有流量均直接内核直连。',
    };
  }
  if (isGlobalPureProxyUnacked.value) {
    return {
      tone: 'warn',
      kind: 'global_no_direct',
      icon: '⚠️',
      title: '全局代理提醒',
      text: '尚未确认完整的国内直连保护，国内流量可能走代理或被拦截。请补充规则或确认纯全局。',
    };
  }
  if (
    fine.value && !props.sharedOnly && cardIngressMode.value === 'all' &&
    defaultTargetKind.value === 'direct' &&
    !hasActiveProxyOrBlockRule(props.card.rules)
  ) {
    return {
      tone: 'tip',
      kind: 'global_all_direct',
      icon: '💡',
      title: '性能建议',
      text: '当前全量流量均进入 Xray 后最终直连，会额外消耗路由器 CPU；建议切为「按需引流」或添加代理规则。',
    };
  }
  return null;
});

function moveCard(change) {
  emit('move-device', change);
}

function updateGate(patch) {
  emit('update-gate', { ...props.card.gate, ...patch });
}
</script>

<template>
  <div
    :id="`fss-card-${card.id}`"
    class="fss-device-card"
    v-reorder="{ group: 'device', bar: '.fss-strip', index, disabled: !canDrag, move: moveCard }"
    :class="{
      'is-remaining': isRemaining,
      'is-paused': !isRemaining && card.enabled === false,
      'is-standby': standby,
      'is-expanded': isExpanded,
      'is-highlighted': highlightedCard,
      'is-modified': isModified,
    }"
  >
    <DeviceStrip
      :filtered="filtered"
      :card="card"
      :index="index"
      :total="total"
      :pinned="isRemaining"
      :expanded="isExpanded"
      :modified="isModified"
      :name="cardTitle"
      :address="isRemaining ? '' : cardAddrDisplay"
      :description="helpTooltipText"
      :mode="MODE_LABELS[card.mode]"
      :metric="fine && !sharedOnly ? (pausedRuleCount ? '启用 ' + activeRuleCount + ' 条' : activeRuleCount + ' 条规则') : portLabel"
      :route-label="fine && !sharedOnly ? (isOnDemand ? '其余' : '兜底') : ''"
      :route="card.mode === 0 ? '' : fallbackShortLabel"
      :summary="compactRuleSummary"
      :warning="warning"
      :warning-tip="standby ? helpTooltipText : conflict?.summary || (isGlobalPureProxyUnacked ? '全局引流缺少国内直连保护' : ipStack.tip)"
      @expand="toggleExpand"
      @edit="emit('edit-device', card)"
      @manage-members="emit('manage-members', card)"
      @export-template="emit('export-template', card)"
      @duplicate="emit('duplicate-device', card)"
      @toggle="emit('toggle-device', card.id)"
      @delete="emit('delete-device', card.id)"
      @move="moveCard"
    />

    <!-- Expanded Body -->
    <div v-if="isExpanded" :id="`fss-body-${card.id}`" class="fss-device-card-body">
      <DeviceGate
        ref="gateRef"
        :card="card"
        :main-mode="mainMode"
        :remaining="isRemaining"
        :default-mode="defaultMode"
        @mode="emit('update-mode', $event)"
        @patch="updateGate"
        @edit="emit('edit-device', card)"
        @guide="emit('open-guide', $event)"
        @request-global="emit('request-switch-global')"
        @use-main="emit('use-main')"
      />

      <!-- Policy Card Members Bar (0..N devices sharing one firewall chain & Xray inbound) -->
      <div v-if="!isRemaining" class="fss-member-bar">
        <div class="fss-member-head">
          <span class="fss-member-title">
            适用设备
            <span class="fss-member-cnt">{{ cardMembers.filter(m => m.enabled !== false).length }}/{{ cardMembers.length }}</span>
          </span>
          <div class="fss-member-ops">
            <button type="button" class="fss-btn fss-btn--xs" @click="emit('export-template', card)">导出模板</button>
            <button type="button" class="fss-btn fss-btn--xs fss-btn--primary" @click="emit('manage-members', card)">+ 添加/管理设备</button>
          </div>
        </div>
        <div v-if="cardMembers.length" class="fss-member-chips">
          <div
            v-for="m in cardMembers"
            :key="m.id"
            class="fss-member-chip"
            :class="{
              'is-paused': m.enabled === false,
              'is-conflict': Boolean(conflict?.memberConflicts?.[m.id]),
            }"
            :title="conflict?.memberConflicts?.[m.id]?.summary || `${m.label || formatMemberTarget(m)} · ${MATCH_MODE_LABELS[m.match_mode]}`"
          >
            <span class="fss-mc-name">{{ m.label || formatMemberTarget(m) }}</span>
            <span v-if="m.label && m.label !== formatMemberTarget(m)" class="fss-mc-addr fss-mono">{{ formatMemberTarget(m) }}</span>
            <span class="fss-mc-mode">{{ m.match_mode === 'ip_mac' ? 'IP+MAC' : m.match_mode === 'mac' ? 'MAC' : 'IP' }}</span>
            <span v-if="conflict?.memberConflicts?.[m.id]" class="fss-mc-warn">{{ conflict.memberConflicts[m.id].badge }}</span>
            <button
              type="button"
              class="fss-mc-btn"
              :title="m.enabled === false ? '启用此设备' : '暂停此设备'"
              @click="emit('toggle-member', { cardId: card.id, memberId: m.id })"
            >{{ m.enabled === false ? '▶' : '⏸' }}</button>
            <button
              type="button"
              class="fss-mc-btn is-del"
              title="从策略中移出"
              @click="emit('remove-member', { cardId: card.id, memberId: m.id })"
            >×</button>
          </div>
        </div>
        <div v-else class="fss-member-empty">
          当前策略未绑定设备，处于<strong>待命模板</strong>状态（不占用防火墙与 Xray 入站）；点击右上角「+ 添加/管理设备」后立即生效。
        </div>
      </div>
      <div v-if="sharedOnly" class="fss-health-banner is-info">
        未匹配设备直连。以下规则仅供沿用旧设置、跟随剩余主机分流的设备使用。
      </div>
      <div v-if="isGlobalPureProxyAcked" class="fss-health-banner is-warn">已确认全局引流，国内流量也可能经代理转发。</div>
      <div v-if="healthBanner" class="fss-health-banner" :class="`is-${healthBanner.tone}`">
        <div class="fss-health-text">
          <span>{{ healthBanner.icon }}</span>
          <strong>{{ healthBanner.title }}：</strong>
          <span>{{ healthBanner.text }}</span>
        </div>
        <div class="fss-health-actions">
          <template v-if="healthBanner.kind === 'conflict' && conflict?.canSafePauseUpstream">
            <button
              type="button"
              class="fss-btn fss-btn--xs fss-btn--primary"
              @click="emit('pause-conflict-card', { cardType: conflict.primaryUpstream.cardType, id: conflict.primaryUpstream.id })"
            >暂停冲突卡</button>
          </template>
          <template v-else-if="healthBanner.kind === 'ondemand_empty'">
            <button type="button" class="fss-btn fss-btn--xs fss-btn--primary" @click="emit('add-rule')">+ 添加首条规则</button>
            <button type="button" class="fss-btn fss-btn--xs" @click="emit('open-guide', 'on_demand')">引流说明</button>
          </template>
          <template v-else-if="healthBanner.kind === 'global_no_direct'">
            <button type="button" class="fss-btn fss-btn--xs fss-btn--primary" @click="emit('insert-cn-direct')">一键添加「国内常见直连」</button>
            <button type="button" class="fss-btn fss-btn--xs" @click="emit('ack-global')">知晓，就是要纯全局</button>
            <button type="button" class="fss-btn fss-btn--xs" @click="emit('open-guide', 'all')">说明</button>
          </template>
          <template v-else-if="healthBanner.kind === 'global_all_direct'">
            <button type="button" class="fss-btn fss-btn--xs fss-btn--primary" @click="updateGate({ ingress_mode: 'on_demand' })">改用按需引流</button>
            <button type="button" class="fss-btn fss-btn--xs" @click="emit('add-rule')">+ 添加规则</button>
          </template>
        </div>
      </div>

      <FlowBoard
        v-if="!dormant"
        :mode="card.mode"
        :main-mode="mainMode"
        :shared-only="sharedOnly"
        :outbound-policy="card.outbound_policy || 'pin_main'"
        :rules="fine ? card.rules : noRules"
        :default-target="card.default_target"
        :outbound-order="card.outbound_order"
        :nodes="nodes"
        :node-groups="nodeGroups"
        :main-target="mainTarget"
        :observatory="observatory"
        :probing="probing"
        :current-node="currentNode"
        :presets="presets"
        :traffic-stats="trafficStats"
        :ingress-mode="cardIngressMode"
        :blacklist-policy="blacklistPolicy"
        :gate="card.gate"
        :ip-stack-label="ipStack.label"
        :inbound-tag="isRemaining ? 'tproxy-in' : `in_${card.id}`"
        :gate-el="gateRef?.gateLabel"
        :highlighted-rule-id="highlightedCard ? highlightedRuleId : ''"
        @add-rule="emit('add-rule')"
        @edit-rule="emit('edit-rule', $event)"
        @duplicate-rule="emit('duplicate-rule', $event)"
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
.fss-device-card {
  border: 1px solid var(--fss-border);
  border-left: 3px solid var(--fss-brand-border);
  border-radius: var(--fss-radius);
  background: var(--fss-surface);
  transition: border-color 0.16s ease, opacity 0.16s ease;
}
.fss-device-card.is-remaining {
  border-left-color: var(--fss-border);
}
.fss-device-card.is-paused {
  opacity: 0.58;
  border-style: dashed;
  border-left-style: solid;
}
.fss-device-card.is-standby {
  border-left-color: var(--fss-text-3);
}
.fss-member-bar {
  display: flex;
  flex-direction: column;
  gap: 6px;
  padding: 7px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}
.fss-member-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
}
.fss-member-title {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 11.5px;
  font-weight: 600;
  color: var(--fss-text-2);
}
.fss-member-cnt {
  padding: 0 5px;
  border-radius: var(--fss-radius-pill);
  background: rgba(255, 255, 255, 0.08);
  font-size: 10px;
  font-weight: 500;
}
.fss-member-ops {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  flex-wrap: wrap;
}
.fss-member-chips {
  display: flex;
  flex-wrap: wrap;
  gap: 5px;
}
.fss-member-chip {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 3px 6px 3px 8px;
  border-radius: 5px;
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  font-size: 11px;
  color: var(--fss-text);
  max-width: 100%;
}
.fss-member-chip.is-paused {
  opacity: 0.52;
  border-style: dashed;
}
.fss-member-chip.is-conflict {
  border-color: var(--fss-warn-border);
  background: var(--fss-warn-soft);
}
.fss-mc-name {
  font-weight: 500;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  max-width: 150px;
}
.fss-mc-addr {
  font-size: 10.5px;
  color: var(--fss-proxy-text);
}
.fss-mc-mode {
  font-size: 9.5px;
  padding: 0 4px;
  border-radius: 3px;
  background: rgba(255, 255, 255, 0.07);
  color: var(--fss-text-3);
}
.fss-mc-warn {
  font-size: 9.5px;
  color: var(--fss-warn-text);
  font-weight: 600;
}
.fss-mc-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 18px;
  height: 18px;
  padding: 0;
  border: 0;
  border-radius: 3px;
  background: transparent;
  color: var(--fss-text-3);
  font-size: 10.5px;
  cursor: pointer;
}
.fss-mc-btn:hover {
  background: rgba(255, 255, 255, 0.1);
  color: var(--fss-text);
}
.fss-mc-btn.is-del:hover {
  background: var(--fss-block-soft);
  color: var(--fss-block-text);
}
.fss-member-empty {
  font-size: 11px;
  color: var(--fss-text-3);
  line-height: 1.45;
}
.fss-device-card.is-expanded {
  border-color: var(--fss-border-strong);
}
.fss-device-card.is-highlighted {
  border-color: var(--fss-brand);
  box-shadow: 0 0 0 2px var(--fss-brand-soft);
}

.fss-device-card-body {
  padding: 9px 10px 11px;
  border-top: 1px solid var(--fss-border);
  background: rgba(0, 0, 0, 0.14);
  display: flex;
  flex-direction: column;
  gap: 9px;
}

.fss-health-banner {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 7px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  font-size: 11.5px;
  line-height: 1.45;
  flex-wrap: wrap;
}
.fss-health-banner.is-info {
  background: rgba(52, 211, 153, 0.08);
  border-color: var(--fss-direct-border);
}
.fss-health-banner.is-warn {
  background: var(--fss-warn-soft);
  border-color: var(--fss-warn-border);
}
.fss-health-banner.is-tip {
  background: var(--fss-proxy-soft);
  border-color: var(--fss-proxy-border);
}
.fss-health-text {
  display: flex;
  align-items: baseline;
  gap: 4px;
  flex: 1;
  min-width: 200px;
  flex-wrap: wrap;
}
.fss-health-actions {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  flex-wrap: wrap;
}

@container fss-root (max-width: 519px) {
  .fss-device-card-body { padding: 8px 7px 9px; }
}
</style>
