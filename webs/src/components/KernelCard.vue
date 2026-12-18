<script setup>
import { ref, computed } from 'vue';
import {
  MATCH_MODE_LABELS,
  MODE_LABELS,
  PORT_PRESETS,
  describeGateShort,
} from '../shunt/schema.js';

const props = defineProps({
  card: { type: Object, required: true },
  index: { type: Number, default: 0 },
  total: { type: Number, default: 1 },
  mainMode: { type: Number, default: 7 },
  isDefaultRemaining: { type: Boolean, default: false },
  highlighted: { type: Boolean, default: false },
});

const emit = defineEmits(['edit', 'delete', 'toggle', 'move', 'update-default']);

const expanded = ref(false);

const targetDisplay = computed(() => {
  if (props.isDefaultRemaining) return '未命中上方规则的其余主机';
  if (props.card.match_mode === 'mac') return props.card.mac || '未设 MAC';
  if (props.card.match_mode === 'ip_mac') return `${props.card.ip || '-'} · ${props.card.mac || '-'}`;
  return props.card.ip || '未设 IP';
});

const modeLabel = computed(() => {
  const m = Number(props.card.mode);
  return MODE_LABELS[m] || `模式 ${m}`;
});

const modeBadgeClass = computed(() => {
  const m = Number(props.card.mode);
  if (m === 0) return 'fss-badge--direct';
  if (m === 7) return 'fss-badge--proxy';
  return 'fss-badge--kernel';
});

const gateChips = computed(() => {
  if (Number(props.card.mode) === 0) return ['不进代理内核'];
  return describeGateShort({
    ports: props.card.ports,
    custom_ports: props.card.custom_ports,
    udp: props.card.udp,
    quic_block: props.card.quic_block,
  });
});

const availableModes = computed(() => {
  const list = [
    { value: 0, label: '不通过代理（直连）' },
    { value: 1, label: 'GFWList 模式' },
    { value: 2, label: '大陆白名单模式' },
    { value: 3, label: '游戏模式' },
    { value: 5, label: '全局模式' },
    { value: 6, label: '回国模式' },
  ];
  if (props.mainMode === 7) {
    list.push({ value: 7, label: 'Xray 分流模式' });
  }
  return list;
});

function updateDefaultField(field, value) {
  emit('update-default', { [field]: value });
}
</script>

<template>
  <div
    class="fss-kcard"
    :class="{
      'is-paused': !isDefaultRemaining && card.enabled === false,
      'is-default': isDefaultRemaining,
      'is-highlighted': highlighted,
    }"
  >
    <div class="fss-kcard-bar" @click="expanded = !expanded">
      <div class="fss-kcard-left">
        <span class="fss-caret" :class="{ open: expanded }">▸</span>
        <span class="fss-badge fss-badge--kernel">
          {{ isDefaultRemaining ? '默认入口' : (MATCH_MODE_LABELS[card.match_mode] || '仅 IP') }}
        </span>
        <span class="fss-kcard-title">
          {{ isDefaultRemaining ? '剩余主机（默认内核规则）' : (card.name || targetDisplay) }}
        </span>
        <span v-if="!isDefaultRemaining && card.name" class="fss-kcard-target fss-mono">
          {{ targetDisplay }}
        </span>
        <span v-if="!isDefaultRemaining && card.enabled === false" class="fss-badge fss-badge--muted">已暂停</span>
      </div>

      <div class="fss-kcard-right">
        <span class="fss-badge" :class="modeBadgeClass">{{ modeLabel }}</span>
        <span
          v-if="!isDefaultRemaining && mainMode === 7 && Number(card.mode) === 7 && card.outbound_policy === 'pin_main' && card.match_mode !== 'mac'"
          class="fss-badge fss-badge--purple"
        >固定主节点</span>
        <span v-for="(chip, i) in gateChips" :key="i" class="fss-kchip">{{ chip }}</span>

        <div v-if="!isDefaultRemaining" class="fss-kcard-ops" @click.stop>
          <button
            type="button"
            class="fss-icon-btn"
            :title="card.enabled === false ? '恢复规则' : '暂停规则'"
            @click="emit('toggle', card.id)"
          >
            <svg v-if="card.enabled === false" viewBox="0 0 12 12" width="11" height="11"><path d="M3 2l7 4-7 4z" fill="currentColor" /></svg>
            <svg v-else viewBox="0 0 12 12" width="11" height="11"><rect x="2.5" y="2" width="2.4" height="8" rx="0.6" fill="currentColor" /><rect x="7.1" y="2" width="2.4" height="8" rx="0.6" fill="currentColor" /></svg>
          </button>
          <button type="button" class="fss-icon-btn" title="上移" :disabled="index === 0" @click="emit('move', { from: index, to: index - 1 })">▲</button>
          <button type="button" class="fss-icon-btn" title="下移" :disabled="index === total - 1" @click="emit('move', { from: index, to: index + 1 })">▼</button>
          <button type="button" class="fss-icon-btn" title="编辑设备规则" @click="emit('edit', card)">✎</button>
          <button type="button" class="fss-icon-btn fss-icon-btn--danger" title="删除设备规则" @click="emit('delete', card.id)">×</button>
        </div>
      </div>
    </div>

    <div v-if="expanded" class="fss-kcard-body">
      <template v-if="isDefaultRemaining">
        <div class="fss-kcard-grid">
          <label class="fss-kfield">
            <span>默认模式</span>
            <select
              class="fss-select"
              :value="card.mode"
              @change="updateDefaultField('mode', Number($event.target.value))"
            >
              <option v-for="m in availableModes" :key="m.value" :value="m.value">{{ m.label }}</option>
            </select>
          </label>
          <label class="fss-kfield">
            <span>代理 TCP 端口</span>
            <select
              class="fss-select"
              :value="card.ports"
              @change="updateDefaultField('ports', $event.target.value)"
            >
              <option v-for="p in PORT_PRESETS" :key="p.value" :value="p.value">{{ p.label }}</option>
            </select>
          </label>
          <label class="fss-kcheck">
            <input type="checkbox" :checked="card.udp" @change="updateDefaultField('udp', $event.target.checked)" />
            <span>放行 UDP 代理</span>
          </label>
          <label class="fss-kcheck">
            <input type="checkbox" :checked="card.quic_block" @change="updateDefaultField('quic_block', $event.target.checked)" />
            <span>屏蔽 QUIC (UDP 443)</span>
          </label>
        </div>
      </template>

      <template v-else>
        <div class="fss-kflow-preview">
          <span class="fss-kflow-node">{{ card.name || '指定设备' }} <em class="fss-mono">{{ targetDisplay }}</em></span>
          <span class="fss-kflow-arrow">──▶</span>
          <span class="fss-kflow-node fss-kflow-node--kern">iptables 内核链（优先级高于 Xray）</span>
          <span class="fss-kflow-arrow">──▶</span>
          <span class="fss-kflow-node" :class="Number(card.mode) === 0 ? 'fss-kflow-node--direct' : 'fss-kflow-node--proxy'">
            {{ Number(card.mode) === 0 ? '直接放行（不进代理）' : modeLabel }}
          </span>
        </div>
        <div class="fss-kcard-foot">
          <span class="fss-kcard-note">
            <template v-if="card.match_mode === 'mac'">仅 MAC 匹配同时作用于 IPv4 与 IPv6 流量。</template>
            <template v-else-if="card.match_mode === 'ip_mac'">IP + MAC 双重绑定仅对 IPv4 生效，避免设备换 IP 误命中。</template>
            <template v-else>仅 IP 匹配对 IPv4 生效（支持 CIDR 网段），性能开销最低。</template>
          </span>
          <button type="button" class="fss-btn fss-btn--sm" @click="emit('edit', card)">编辑内核直控规则</button>
        </div>
      </template>
    </div>
  </div>
</template>

<style scoped>
.fss-kcard {
  border: 1px solid var(--fss-border);
  border-left: 3px solid var(--fss-kernel-accent);
  border-radius: var(--fss-radius);
  background: var(--fss-surface);
  transition: border-color 0.15s ease, box-shadow 0.15s ease, opacity 0.15s ease;
}

.fss-kcard.is-paused {
  opacity: 0.6;
  border-style: dashed;
  border-left-style: solid;
}

.fss-kcard.is-default {
  border-left-color: var(--fss-accent);
  border-style: dashed;
  border-left-style: solid;
}

.fss-kcard.is-highlighted {
  border-color: var(--fss-kernel-accent);
  box-shadow: 0 0 0 2px var(--fss-kernel-soft);
}

.fss-kcard-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 7px 10px;
  cursor: pointer;
  flex-wrap: wrap;
}

.fss-kcard-bar:hover {
  background: rgba(255, 255, 255, 0.025);
}

.fss-kcard-left {
  display: flex;
  align-items: center;
  gap: 6px;
  min-width: 0;
  flex-wrap: wrap;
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

.fss-kcard-title {
  font-size: 12.5px;
  font-weight: 600;
  color: var(--fss-text);
}

.fss-kcard-target {
  font-size: 11px;
  color: var(--fss-text-3);
}

.fss-kcard-right {
  display: flex;
  align-items: center;
  gap: 5px;
  flex-wrap: wrap;
  margin-left: auto;
}

.fss-kchip {
  padding: 1px 6px;
  border-radius: 4px;
  font-size: 10px;
  background: rgba(255, 255, 255, 0.05);
  color: var(--fss-text-2);
  border: 1px solid var(--fss-border);
}

.fss-kcard-ops {
  display: inline-flex;
  align-items: center;
  gap: 1px;
  margin-left: 4px;
}

.fss-kcard-body {
  padding: 9px 12px 10px;
  border-top: 1px solid var(--fss-border);
  background: rgba(0, 0, 0, 0.14);
}

.fss-kcard-grid {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 10px 16px;
}

.fss-kfield {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 11.5px;
  color: var(--fss-text-2);
}

.fss-kcheck {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 11.5px;
  color: var(--fss-text);
  cursor: pointer;
}

.fss-kflow-preview {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px;
  margin-bottom: 8px;
}

.fss-kflow-node {
  padding: 4px 8px;
  border-radius: 5px;
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  font-size: 11px;
  color: var(--fss-text);
}
.fss-kflow-node em {
  font-style: normal;
  color: var(--fss-text-3);
  margin-left: 4px;
}
.fss-kflow-node--kern {
  border-color: var(--fss-kernel-border);
  background: var(--fss-kernel-soft);
  color: #fbbf24;
}
.fss-kflow-node--direct {
  border-color: var(--fss-direct-border);
  background: var(--fss-direct-soft);
  color: var(--fss-direct);
}
.fss-kflow-node--proxy {
  border-color: var(--fss-proxy-border);
  background: var(--fss-proxy-soft);
  color: var(--fss-accent-text);
}
.fss-kflow-arrow {
  color: var(--fss-text-3);
  font-size: 11px;
}

.fss-kcard-foot {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
}

.fss-kcard-note {
  font-size: 11px;
  color: var(--fss-text-3);
}
</style>
