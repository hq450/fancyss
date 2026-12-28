<script setup>
import { computed, ref } from 'vue';
import ModePicker from './ModePicker.vue';
import HintLabel from './HintLabel.vue';
import { INGRESS_MODES, PORT_PRESETS, kernelModeOptions, validatePortExpr } from '../shunt/schema.js';

const props = defineProps({
  card: { type: Object, required: true },
  mainMode: { type: Number, required: true },
  remaining: Boolean,
  allHosts: Boolean,
  memberCount: { type: Number, default: 0 },
  defaultMode: { type: [String, Number], default: 'follow' },
  editor: Boolean,
});
const emit = defineEmits(['mode', 'patch', 'edit', 'guide', 'request-global', 'inspect-source']);
const gateLabel = ref(null);
defineExpose({ gateLabel });

const sourceLabel = computed(() => {
  if (!props.remaining) return '设备请求';
  return props.allHosts ? '全部请求' : '剩余请求';
});
const sourceTitle = computed(() => {
  if (!props.remaining) return `点击查看与管理本组适用设备（当前 ${props.memberCount} 台）`;
  return props.allHosts ? '点击查看「全部请求」生效范围说明' : '点击查看「剩余请求」生效范围说明';
});

const gate = computed(() => props.card.gate);
const options = computed(() => kernelModeOptions(props.mainMode, { remaining: props.remaining }));
const fine = computed(() => props.card.mode === 7);
const inactive = computed(() => props.card.mode === 0);
const custom = computed(() => gate.value.ports === 'custom');
// A retained invalid value can be fixed without re-enabling the device.
// Keep the input mounted while typing after the first valid digit.
const editingPorts = ref(false);
const validation = computed(() => custom.value
  ? validatePortExpr(gate.value.custom_ports, { required: true, maxSlots: 15 })
  : { ok: true });

function selectIngress(value) {
  if (value === 'all' && !props.editor) emit('request-global');
  else emit('patch', { ingress_mode: value });
}
</script>

<template>
  <div class="fss-device-gate" role="group" :aria-label="sourceLabel">
    <div class="fss-gate-row" :class="{ 'has-ingress': fine, 'has-edit': !remaining && !editor }">
      <button
        v-if="!editor"
        ref="gateLabel"
        type="button"
        class="fss-gate-label is-clickable"
        :title="sourceTitle"
        @click="emit('inspect-source')"
      ><span class="fss-gate-dot" />{{ sourceLabel }}</button>
      <span v-else ref="gateLabel" class="fss-gate-label"><span class="fss-gate-dot" />{{ sourceLabel }}</span>
      <ModePicker
        class="fss-gate-mode"
        :label="remaining ? 'iptables 分流模式 · 其余设备' : 'iptables 分流模式'"
        :model-value="remaining ? defaultMode : card.mode"
        :options="options"
        @update:model-value="emit('mode', $event)"
      />
      <ModePicker
        v-if="fine"
        class="fss-gate-ingress"
        label="Xray 引流模式"
        :model-value="gate.ingress_mode"
        :options="INGRESS_MODES"
        guide
        @update:model-value="selectIngress"
        @guide="emit('guide', gate.ingress_mode)"
      />
      <select
        class="fss-select fss-gate-ports"
        aria-label="代理 TCP 端口"
        :disabled="inactive"
        :value="gate.ports"
        :title="PORT_PRESETS.find(p => p.value === gate.ports)?.label"
        @change="emit('patch', { ports: $event.target.value })"
      >
        <option v-for="p in PORT_PRESETS" :key="p.value" :value="p.value" :title="p.label">{{ p.shortLabel }}</option>
      </select>
      <div class="fss-gate-checks" :class="{ 'is-disabled': inactive }">
        <label title="将待代理目标的 UDP 流量交给代理核心">
          <input type="checkbox" :disabled="inactive" :checked="gate.udp" @change="emit('patch', { udp: $event.target.checked })" />
          UDP 代理
        </label>
        <label title="独立拦截待代理目标的 UDP 443（常用于 QUIC），促使支持回退的应用改用 TCP">
          <input type="checkbox" :disabled="inactive" :checked="gate.quic_block" @change="emit('patch', { quic_block: $event.target.checked })" />
          拦截 UDP 443
        </label>
        <HintLabel text="" hint-key="shunt_udp_quic" title="查看 UDP 代理与拦截 UDP 443（QUIC）详细说明" />
      </div>
      <button v-if="!remaining && !editor" type="button" class="fss-btn fss-btn--sm fss-gate-edit" @click="emit('edit')">策略设置</button>
    </div>
    <label v-if="custom && (!inactive || !validation.ok || editingPorts)" class="fss-custom-row">
      <HintLabel :text="inactive ? '修复保留的 TCP 端口' : '自定义 TCP 端口'" hint-key="shunt_ports" />
      <input
        class="fss-input fss-mono"
        :class="{ 'is-invalid': !validation.ok }"
        :aria-invalid="!validation.ok"
        :value="gate.custom_ports"
        placeholder="80,443,8080-8090"
        title="最多 15 个槽位，单端口占 1 个，端口范围占 2 个"
        @focus="editingPorts = true"
        @blur="editingPorts = false"
        @input="emit('patch', { custom_ports: $event.target.value })"
      />
    </label>
    <div v-if="!validation.ok" class="fss-inline-err" role="alert">{{ validation.reason }}</div>
    <small v-if="!remaining && !fine && card.rules.length" class="fss-gate-hint">
      已保留 {{ card.rules.length }} 条规则，切回 Xray 分流后恢复。
    </small>
  </div>
</template>

<style scoped>
.fss-device-gate {
  container: device-gate / inline-size;
  display: grid;
  grid-template-columns: minmax(0, 1fr);
  gap: 7px;
  min-width: 0;
  font-size: 11.5px;
  color: var(--fss-text-2);
}
.fss-gate-row, .fss-custom-row, .fss-gate-checks, .fss-gate-checks label, .fss-gate-label {
  display: flex;
  align-items: center;
  gap: 7px;
}
.fss-gate-row, .fss-custom-row { flex-wrap: wrap; }
.fss-gate-label {
  grid-area: label;
  justify-self: start;
  box-sizing: border-box;
  height: var(--fss-mode-height, 26px);
  gap: 5px;
  font-family: inherit;
  font-size: inherit;
  font-weight: 600;
  color: var(--fss-brand-text);
  padding: 0 8px;
  border: 1px solid var(--fss-brand-border);
  border-radius: var(--fss-radius-sm);
  background: var(--fss-brand-soft);
  white-space: nowrap;
}
.fss-gate-label.is-clickable {
  cursor: pointer;
  transition: border-color 0.15s ease, background 0.15s ease, filter 0.15s ease, transform 0.1s ease;
}
.fss-gate-label.is-clickable:hover {
  border-color: var(--fss-brand);
  filter: brightness(1.14);
}
.fss-gate-label.is-clickable:active {
  transform: translateY(0.5px);
}
.fss-gate-dot { width: 5px; height: 5px; border-radius: 50%; background: currentColor; }
.fss-device-gate .fss-select, .fss-device-gate .fss-input {
  height: 26px;
  min-width: 0;
  max-width: 100%;
  padding: 0 6px;
  font-size: inherit;
}
.fss-device-gate select.fss-select {
  padding: 0 22px 0 6px;
}
.fss-gate-mode { grid-area: mode; width: 110px; }
.fss-gate-ingress { grid-area: ingress; width: 104px; }
.fss-gate-ports { grid-area: ports; width: 132px; }
.fss-gate-checks { grid-area: checks; }
.fss-gate-checks label { gap: 4px; white-space: nowrap; cursor: pointer; }
.fss-gate-checks input { margin: 0; }
.fss-gate-checks.is-disabled, .fss-gate-ports:disabled { opacity: .55; }
.fss-gate-checks.is-disabled label, .fss-gate-ports:disabled { cursor: not-allowed; }
.fss-gate-edit {
  grid-area: edit;
  margin-left: auto;
  height: var(--fss-mode-height, 26px);
  box-sizing: border-box;
}
.fss-custom-row .fss-input { flex: 1 1 150px; max-width: 320px; }
.fss-gate-hint { color: var(--fss-text-2); font-size: inherit; }
.fss-inline-err {
  padding: 5px 8px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-block-border);
  background: var(--fss-block-soft);
  color: var(--fss-block-text);
  overflow-wrap: anywhere;
}
@container device-gate (max-width: 709px) {
  .fss-gate-row { gap: 4px; }
  .fss-gate-label { padding: 0 6px; }
  .fss-gate-dot { display: none; }
  .fss-gate-row .fss-gate-edit { padding: 0 5px; }
  .fss-gate-checks { gap: 5px; }
  .fss-gate-checks label { gap: 3px; }
  .fss-gate-row .fss-select { padding: 0 20px 0 5px; }
  .fss-gate-mode { width: 101px; }
  .fss-gate-ingress { width: 101px; }
  .fss-gate-ports { width: 125px; }
}
@container device-gate (max-width: 631px) {
  .fss-gate-row {
    --fss-mode-height: 30px;
    display: grid;
    grid-template-columns: auto minmax(104px, 1fr) minmax(120px, 1fr) auto;
    grid-template-areas: "label mode ports edit" "checks checks checks checks";
    gap: 7px;
  }
  .fss-gate-row.has-ingress {
    grid-template-columns: auto minmax(105px, 1fr) minmax(105px, 1fr) auto;
    grid-template-areas: "label mode ingress edit" "ports ports checks checks";
  }
  .fss-gate-row .fss-select, .fss-gate-row .fss-gate-edit { height: 30px; }
  .fss-gate-row .fss-ingress-picker, .fss-gate-row .fss-select { width: 100%; }
  .fss-gate-checks { min-height: 30px; }
  .has-ingress .fss-gate-checks { justify-self: end; }
  .fss-gate-row:not(.has-edit) { grid-template-columns: auto 1fr minmax(170px, 1fr) 0; column-gap: 5px; }
}
@container device-gate (max-width: 385px) {
  .fss-gate-row, .fss-gate-row.has-ingress, .fss-gate-row:not(.has-edit) {
    grid-template-columns: auto 1fr auto;
    grid-template-areas: "label mode edit" "ports ports ports" "checks checks checks";
    gap: 5px;
  }
  .fss-gate-row.has-ingress {
    grid-template-columns: minmax(0, 1fr) minmax(0, 1fr);
    grid-template-areas: "label edit" "mode ingress" "ports ports" "checks checks";
  }
  .has-ingress .fss-gate-checks { justify-self: start; }
}
@container device-gate (min-width: 309px) and (max-width: 385px) {
  .fss-gate-row, .fss-gate-row.has-ingress {
    grid-template-columns: 1fr auto;
    grid-template-areas: "label edit" "mode mode" "ports checks";
    gap: 7px;
  }
  .fss-gate-row.has-ingress { grid-template-areas: "label edit" "mode ingress" "ports checks"; }
}
</style>
