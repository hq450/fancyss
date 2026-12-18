<script setup>
import { ref, computed } from 'vue';
import { traceTraffic } from '../shunt/schema.js';

const props = defineProps({
  profiles: { type: Object, required: true },
  mainMode: { type: Number, default: 7 },
  lanDevices: { type: Array, default: () => [] },
  presets: { type: Array, default: () => [] },
  nodes: { type: Array, default: () => [] },
  currentNode: { type: Object, default: null },
});

const emit = defineEmits(['trace-result', 'clear']);

const selectedDeviceKey = ref('');
const targetDomain = ref('chatgpt.com');
const protocol = ref('');
const network = ref('tcp');
const port = ref('443');
const result = ref(null);

const deviceChoices = computed(() => {
  const list = [];
  const seen = new Set();
  for (const kc of props.profiles.kernel_cards) {
    const key = `${kc.ip || ''}|${kc.mac || ''}`;
    if (!seen.has(key)) {
      seen.add(key);
      list.push({ key, label: `${kc.name || kc.ip || kc.mac} (${kc.ip || kc.mac})`, ip: kc.ip, mac: kc.mac });
    }
  }
  for (const xc of props.profiles.xray_cards) {
    const key = `${xc.ip || ''}|${xc.mac_hint || ''}`;
    if (!seen.has(key)) {
      seen.add(key);
      list.push({ key, label: `${xc.name || xc.ip} (${xc.ip})`, ip: xc.ip, mac: xc.mac_hint || '' });
    }
  }
  for (const d of props.lanDevices) {
    const key = `${d.ip || ''}|${d.mac || ''}`;
    if (!seen.has(key)) {
      seen.add(key);
      list.push({ key, label: `${d.name || d.ip} (${d.ip})`, ip: d.ip, mac: d.mac });
    }
  }
  return list;
});

function runTrace() {
  const dev = deviceChoices.value.find((d) => d.key === selectedDeviceKey.value);
  const res = traceTraffic(
    props.profiles,
    {
      ip: dev?.ip || '192.168.3.199',
      mac: dev?.mac || '',
      domain: targetDomain.value,
      protocol: protocol.value,
      network: network.value,
      port: Number(port.value || 443),
    },
    {
      mainMode: props.mainMode,
      presets: props.presets,
      nodes: props.nodes,
      currentNode: props.currentNode,
    }
  );
  result.value = res;
  emit('trace-result', res);
}

function resetTrace() {
  result.value = null;
  emit('clear');
}
</script>

<template>
  <div class="fss-tracer">
    <div class="fss-tracer-row">
      <span class="fss-tracer-tag">🔍 流量试算</span>
      <select v-model="selectedDeviceKey" class="fss-select fss-tracer-sel">
        <option value="">其它未指定主机 (192.168.3.199)</option>
        <option v-for="d in deviceChoices" :key="d.key" :value="d.key">{{ d.label }}</option>
      </select>
      <input v-model="targetDomain" class="fss-input fss-tracer-dom fss-mono" placeholder="域名如 chatgpt.com" />
      <select v-model="protocol" class="fss-select fss-tracer-sm">
        <option value="">按域名</option>
        <option value="bittorrent">BitTorrent</option>
        <option value="quic">QUIC</option>
      </select>
      <select v-model="network" class="fss-select fss-tracer-xs">
        <option value="tcp">TCP</option>
        <option value="udp">UDP</option>
      </select>
      <input v-model="port" class="fss-input fss-tracer-port fss-mono" placeholder="443" />
      <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="runTrace">试算命中</button>
      <button v-if="result" type="button" class="fss-btn fss-btn--sm" @click="resetTrace">清除</button>
    </div>

    <div v-if="result" class="fss-tracer-res">
      <div class="fss-tracer-steps">
        <span v-for="(s, i) in result.steps" :key="i" class="fss-tracer-step">
          <span v-if="i > 0" class="fss-tracer-sep">→</span>{{ s }}
        </span>
      </div>
      <span class="fss-badge fss-badge--direct">最终去向：{{ result.outboundLabel }}</span>
    </div>
  </div>
</template>

<style scoped>
.fss-tracer {
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius);
  background: var(--fss-surface-2);
  padding: 7px 9px;
  display: flex;
  flex-direction: column;
  gap: 7px;
}

.fss-tracer-row {
  display: flex;
  align-items: center;
  gap: 6px;
  flex-wrap: wrap;
}

.fss-tracer-tag {
  font-size: 11.5px;
  font-weight: 600;
  color: var(--fss-accent-text);
  white-space: nowrap;
}

.fss-tracer-sel {
  height: 24px;
  font-size: 11px;
  max-width: 195px;
}
.fss-tracer-dom {
  height: 24px;
  font-size: 11px;
  width: 140px;
}
.fss-tracer-sm {
  height: 24px;
  font-size: 11px;
  width: 86px;
}
.fss-tracer-xs {
  height: 24px;
  font-size: 11px;
  width: 62px;
}
.fss-tracer-port {
  height: 24px;
  font-size: 11px;
  width: 54px;
}

.fss-tracer-res {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
  padding-top: 6px;
  border-top: 1px dashed var(--fss-border);
  font-size: 11px;
  color: var(--fss-text-2);
}

.fss-tracer-steps {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 4px;
}

.fss-tracer-sep {
  color: var(--fss-accent);
  margin: 0 3px;
}
</style>
