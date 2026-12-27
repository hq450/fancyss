<script setup>
import { ref, computed, watch } from 'vue';
import { compareTraceResults, isValidIpv4, isValidIpv6, isValidMac, traceTraffic, validateCustomDomainLine, planContextKey } from '../shunt/schema.js';

const props = defineProps({
  profiles: { type: Object, required: true },
  runningContext: { type: Object, default: null },
  rulesetRev: { type: [String, Number], default: '' },
  catalogRev: { type: [String, Number], default: '' },
  runningProfiles: { type: Object, default: null },
  dirty: { type: Boolean, default: false },
  mainMode: { type: Number, default: 7 },
  proxyIpv6: { type: Boolean, default: false },
  capabilities: { type: Object, default: null },
  lanDevices: { type: Array, default: () => [] },
  tailscalePeers: { type: Array, default: () => [] },
  presets: { type: Array, default: () => [] },
  nodes: { type: Array, default: () => [] },
  currentNode: { type: Object, default: null },
});

const emit = defineEmits(['trace-result', 'clear', 'locate']);

const selectedDeviceKey = ref('__unmatched__');
const family = ref('ipv4');
const srcIp = ref('');
const srcMac = ref('');
const targetType = ref('domain'); // 'domain' | 'ip'
const targetValue = ref('chatgpt.com');
const protocol = ref('');
const network = ref('tcp');
const port = ref('443');
const compareMode = ref(false);

const draftResult = ref(null);
const runningResult = ref(null);
const isStale = ref(false);
const showMisses = ref(false);
const inputError = ref('');

// Reconcile LAN and card records by address. A shared MAC alone does not
// identify a host when a bridge and one of its guests use different IPs.
const deviceChoices = computed(() => {
  const list = [];
  const seenKeys = new Set();
  const online = props.lanDevices.filter((d) => isValidIpv4(d.ip));
  const add = (name, ip, mac, tag) => {
    let cleanIp = String(ip || '').trim();
    let cleanMac = String(mac || '').trim().toUpperCase();
    if (cleanIp.includes('/')) return;
    if (!cleanIp && !cleanMac) return;
    if (!cleanMac || !cleanIp) {
      const matches = online.filter((d) => cleanIp ? d.ip === cleanIp : d.mac?.toUpperCase() === cleanMac);
      if (matches.length === 1) {
        cleanIp ||= matches[0].ip;
        cleanMac ||= matches[0].mac?.toUpperCase() || '';
      }
    }
    const key = cleanIp + '|' + cleanMac;
    if (seenKeys.has(key)) return;
    seenKeys.add(key);
    list.push({
      key,
      label: `${name || cleanIp || cleanMac} (${cleanIp || cleanMac}) · ${tag}`,
      ip: cleanIp,
      mac: cleanMac,
    });
  };
  for (const card of props.profiles.devices || []) {
    const cardName = card.name || '策略卡';
    for (const member of card.members || []) {
      add(member.label || cardName, member.ip, member.mac, cardName);
    }
  }
  for (const d of props.lanDevices || []) {
    add(d.name, d.ip, d.mac, '在线设备');
  }
  for (const p of props.tailscalePeers || []) {
    add(p.name, p.ip, '', 'Tailscale');
  }
  return list;
});

function onSelectDevice() {
  const hit = deviceChoices.value.find((d) => d.key === selectedDeviceKey.value);
  srcIp.value = family.value === 'ipv4' ? hit?.ip || '' : '';
  srcMac.value = hit?.mac || '';
}

watch(family, () => {
  if (selectedDeviceKey.value === '__custom__') srcIp.value = '';
  else onSelectDevice();
});

function invalidateTrace() {
  inputError.value = '';
  if (!draftResult.value) return;
  isStale.value = true;
  draftResult.value = null;
  runningResult.value = null;
  showMisses.value = false;
  emit('clear');
}

watch([selectedDeviceKey, family, srcIp, srcMac, targetType, targetValue, protocol, network, port, compareMode], invalidateTrace);
watch(() => [props.profiles, props.runningProfiles], invalidateTrace, { deep: true });
watch(() => JSON.stringify([
  props.runningContext && planContextKey(props.runningContext), planContextKey(props),
  props.currentNode?.name, props.profiles?.main_target?.group_id || '', props.runningProfiles?.main_target?.group_id || '',
  props.nodes.map(n => n.name),
]), invalidateTrace);

watch(
  () => props.dirty,
  (isDirty) => {
    if (isDirty && props.runningProfiles) {
      compareMode.value = true;
    } else if (!isDirty) {
      compareMode.value = false;
    }
  },
  { immediate: true }
);

const diffSummary = computed(() =>
  compareMode.value && runningResult.value && draftResult.value
    ? compareTraceResults(runningResult.value, draftResult.value)
    : null
);

function certaintyBadge(cert) {
  if (cert === 'certain') return { cls: 'is-certain', text: '确定命中' };
  if (cert === 'insufficient') return { cls: 'is-insuff', text: '信息不足' };
  return { cls: 'is-cond', text: '条件命中（需 DNS/ipset/嗅探）' };
}

function runTrace() {
  inputError.value = '';
  const portNum = Number(port.value);
  if (!/^\d+$/.test(port.value.trim()) || portNum < 1 || portNum > 65535) {
    inputError.value = '目标端口必须为 1–65535 之间的整数';
    return;
  }
  const q = {
    skipDeviceMatch: selectedDeviceKey.value === '__unmatched__',
    family: family.value,
    ip: srcIp.value.trim(),
    mac: srcMac.value.trim().toUpperCase(),
    targetType: targetType.value,
    domain: targetType.value === 'domain' ? targetValue.value.trim() : '',
    destIp: targetType.value === 'ip' ? targetValue.value.trim() : '',
    protocol: protocol.value,
    network: network.value,
    port: portNum,
  };
  const validIp = q.family === 'ipv6' ? isValidIpv6 : isValidIpv4;
  if (q.ip && !validIp(q.ip)) {
    inputError.value = '请填写与地址族一致的来源 IP';
    return;
  }
  if (q.mac && !isValidMac(q.mac)) {
    inputError.value = '来源 MAC 格式无效';
    return;
  }
  if (q.targetType === 'ip' && !validIp(q.destIp)) {
    inputError.value = '请填写与地址族一致的目标 IP';
    return;
  }
  if (q.targetType === 'domain') {
    q.domain = q.domain.replace(/\.$/, '');
    if (isValidIpv4(q.domain) || validateCustomDomainLine(q.domain).kind !== 'domain' || q.domain.includes(':')) {
      inputError.value = '请填写完整目标域名，例如 chatgpt.com';
      return;
    }
  }
  const ctx = {
    mainMode: props.mainMode,
    proxyIpv6: props.proxyIpv6,
    capabilities: props.capabilities,
    presets: props.presets,
    nodes: props.nodes,
    currentNode: props.currentNode,
  };
  const dRes = traceTraffic(props.profiles, q, ctx);
  draftResult.value = dRes;
  if (compareMode.value && props.runningProfiles) {
    runningResult.value = traceTraffic(props.runningProfiles, q, { ...ctx, ...props.runningContext });
  } else {
    runningResult.value = null;
  }
  isStale.value = false;
  showMisses.value = false;
  emit('trace-result', dRes);
}

function resetTrace() {
  draftResult.value = null;
  runningResult.value = null;
  isStale.value = false;
  inputError.value = '';
  emit('clear');
}

function onStepClick(step) {
  if (step?.cardId) {
    emit('locate', { cardType: step.cardType || 'device', cardId: step.cardId, ruleId: step.ruleId || '' });
  }
}

function locateResult(res) {
  if (!res?.cardId) return;
  emit('locate', { cardType: res.cardType || 'device', cardId: res.cardId, ruleId: res.ruleId || '' });
}
</script>

<template>
  <div class="fss-tracer" role="region" aria-label="流量路径模拟试算器">
    <div class="fss-tracer-head">
      <div class="fss-tracer-title-wrap">
        <span class="fss-tracer-tag">🔍 流量路径试算</span>
        <span class="fss-badge fss-badge--muted">模拟试算</span>
      </div>
      <label v-if="dirty && runningProfiles" class="fss-tracer-cmp-toggle">
        <input v-model="compareMode" type="checkbox" />
        <span>对比运行版与当前草稿</span>
      </label>
    </div>

    <div class="fss-tracer-grid">
      <select v-model="selectedDeviceKey" class="fss-select fss-t-dev" aria-label="快速选择来源设备" @change="onSelectDevice">
        <option value="__custom__">自定义来源 IP / MAC</option>
        <option value="__unmatched__">跳过设备匹配，仅查默认策略</option>
        <option v-for="d in deviceChoices" :key="d.key" :value="d.key">{{ d.label }}</option>
      </select>

      <div class="fss-t-seg" role="group" aria-label="地址族">
        <button type="button" class="fss-t-seg-btn" :class="{ 'is-active': family === 'ipv4' }" @click="family = 'ipv4'">IPv4</button>
        <button type="button" class="fss-t-seg-btn" :class="{ 'is-active': family === 'ipv6' }" @click="family = 'ipv6'">IPv6</button>
      </div>

      <input
        v-model="srcIp"
        @input="selectedDeviceKey = '__custom__'"
        class="fss-input fss-t-ip fss-mono"
        :placeholder="family === 'ipv6' ? '来源 IP (可选)' : '来源 IPv4'"
        aria-label="来源 IP"
        autocomplete="off"
        data-1p-ignore="true"
        data-lpignore="true"
        data-bwignore="true"
      />
      <input
        v-model="srcMac"
        @input="selectedDeviceKey = '__custom__'"
        class="fss-input fss-t-mac fss-mono"
        placeholder="来源 MAC (可选)"
        aria-label="来源 MAC"
        autocomplete="off"
        data-1p-ignore="true"
        data-lpignore="true"
        data-bwignore="true"
      />
    </div>

    <div class="fss-tracer-grid">
      <div class="fss-t-seg" role="group" aria-label="目标类型">
        <button type="button" class="fss-t-seg-btn" :class="{ 'is-active': targetType === 'domain' }" @click="targetType = 'domain'">域名</button>
        <button type="button" class="fss-t-seg-btn" :class="{ 'is-active': targetType === 'ip' }" @click="targetType = 'ip'">目标 IP</button>
      </div>

      <input
        v-model="targetValue"
        class="fss-input fss-t-target fss-mono"
        :placeholder="targetType === 'domain' ? '域名如 chatgpt.com / baidu.com' : '目标 IPv4 / IPv6 如 1.1.1.1'"
        aria-label="目标域名或 IP"
        autocomplete="off"
        data-1p-ignore="true"
        data-lpignore="true"
        data-bwignore="true"
        @keydown.enter="runTrace"
      />

      <select v-model="protocol" class="fss-select fss-t-sm" aria-label="嗅探协议">
        <option value="">无特定协议</option>
        <option value="http">HTTP</option>
        <option value="tls">TLS</option>
        <option value="quic">QUIC</option>
        <option value="bittorrent">BitTorrent</option>
      </select>

      <select v-model="network" class="fss-select fss-t-xs" aria-label="传输层协议">
        <option value="tcp">TCP</option>
        <option value="udp">UDP</option>
      </select>

      <input
        v-model="port"
        class="fss-input fss-t-port fss-mono"
        placeholder="443"
        aria-label="目标端口"
        autocomplete="off"
        data-1p-ignore="true"
        data-lpignore="true"
        data-bwignore="true"
        @keydown.enter="runTrace"
      />

      <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="runTrace">
        {{ compareMode ? '对比试算' : '试算命中' }}
      </button>
      <button v-if="draftResult" type="button" class="fss-btn fss-btn--sm" @click="resetTrace">清除</button>
    </div>

    <div v-if="inputError" class="fss-tracer-err">⚠️ {{ inputError }}</div>

    <!-- Stale banner after rules/cards changed -->
    <div v-if="isStale" class="fss-tracer-stale">
      <span>输入或配置已变化，原试算结果已失效。</span>
      <button type="button" class="fss-btn fss-btn--primary fss-btn--xs" @click="runTrace">重新试算</button>
    </div>

    <!-- Results Area -->
    <div v-if="draftResult" class="fss-tracer-result-wrap">
      <!-- Running vs Draft Diff Header -->
      <div v-if="diffSummary" class="fss-diff-bar" :class="diffSummary.changed ? 'is-changed' : 'is-same'">
        <span class="fss-diff-title">
          {{ diffSummary.changed ? '运行版与草稿试算有差异' : '运行版与草稿试算结果一致' }}
        </span>
        <span class="fss-diff-vals">
          运行版：<strong>{{ diffSummary.runningOutbound }}</strong>
          <span class="fss-diff-arr">→</span>
          当前草稿：<strong>{{ diffSummary.draftOutbound }}</strong>
        </span>
      </div>

      <!-- Comparison Side-by-Side OR Single Draft Result -->
      <div class="fss-trace-cols" :class="{ 'is-compare': Boolean(runningResult) }">
        <div v-if="runningResult" class="fss-trace-box is-running">
          <div class="fss-trace-box-head">
            <span class="fss-trace-ver">当前运行版</span>
            <span class="fss-cert-pill" :class="certaintyBadge(runningResult.certainty).cls">
              {{ certaintyBadge(runningResult.certainty).text }}
            </span>
          </div>
          <div class="fss-tracer-steps">
            <span
              v-for="(s, i) in runningResult.steps"
              :key="i"
              class="fss-tracer-step"
              :class="{ 'is-diverge': diffSummary && diffSummary.divergeIndex === i }"
            >
              <span v-if="i > 0" class="fss-tracer-sep">→</span>
              <span>{{ s.label }}</span>
            </span>
          </div>
          <div class="fss-trace-out-row">
            <span class="fss-badge fss-badge--muted">{{ runningResult.certainty === 'certain' ? '去向' : '可能去向' }} · {{ runningResult.outboundLabel }}</span>
          </div>
        </div>

        <div class="fss-trace-box is-draft">
          <div class="fss-trace-box-head">
            <span class="fss-trace-ver">{{ runningResult ? '待应用草稿' : '试算链路（点击步骤可定位卡片）' }}</span>
            <span class="fss-cert-pill" :class="certaintyBadge(draftResult.certainty).cls">
              {{ certaintyBadge(draftResult.certainty).text }}
            </span>
          </div>
          <div class="fss-tracer-steps">
            <template v-for="(s, i) in draftResult.steps" :key="i">
              <span v-if="i > 0" class="fss-tracer-sep">→</span>
              <button
                v-if="s.cardId"
                type="button"
                class="fss-step-link"
                :class="{ 'is-diverge': diffSummary && diffSummary.divergeIndex === i }"
                title="点击自动展开并高亮对应卡片与规则"
                @click="onStepClick(s)"
              >
                {{ s.label }}
              </button>
              <span v-else class="fss-tracer-step" :class="{ 'is-diverge': diffSummary && diffSummary.divergeIndex === i }">
                {{ s.label }}
              </span>
            </template>
          </div>
          <div class="fss-trace-out-row">
            <span class="fss-badge" :class="draftResult.certainty === 'certain' ? 'fss-badge--direct' : 'fss-badge--muted'">
              {{ draftResult.certainty === 'certain' ? '去向' : '可能去向' }} · {{ draftResult.outboundLabel }}
            </span>
            <button
              v-if="draftResult.cardId"
              type="button"
              class="fss-btn fss-btn--xs"
              @click="locateResult(draftResult)"
            >
              定位命中位置 →
            </button>
            <button
              v-if="draftResult.misses?.length"
              type="button"
              class="fss-btn fss-btn--xs"
              @click="showMisses = !showMisses"
            >
              {{ showMisses ? '收起未命中原因' : `未命中说明 (${draftResult.misses.length})` }}
            </button>
          </div>

          <ul v-if="draftResult.notes?.length" class="fss-trace-notes">
            <li v-for="(n, idx) in draftResult.notes" :key="idx">ℹ️ {{ n }}</li>
          </ul>

          <div v-if="showMisses && draftResult.misses?.length" class="fss-trace-misses">
            <div v-for="m in draftResult.misses" :key="m.ruleId" class="fss-miss-row">
              <span class="fss-miss-name">{{ m.name }}</span>
              <span class="fss-miss-reason">{{ m.reason }}</span>
            </div>
          </div>
        </div>
      </div>
    </div>
  </div>
</template>

<style scoped>
.fss-tracer {
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius);
  background: var(--fss-surface-2);
  padding: 9px 11px;
  display: flex;
  flex-direction: column;
  gap: 8px;
}

.fss-tracer-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
}
.fss-tracer-title-wrap {
  display: flex;
  align-items: center;
  gap: 6px;
}
.fss-tracer-tag {
  font-size: 12px;
  font-weight: 600;
  color: var(--fss-brand-text);
}
.fss-tracer-cmp-toggle {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 11px;
  color: var(--fss-text-2);
  cursor: pointer;
}

.fss-tracer-grid {
  display: flex;
  align-items: center;
  gap: 6px;
  flex-wrap: wrap;
}

.fss-t-dev {
  height: 26px;
  font-size: 11px;
  min-width: 170px;
  max-width: 240px;
  flex: 1 1 170px;
}
.fss-t-ip {
  height: 26px;
  font-size: 11px;
  width: 125px;
  flex: 0 1 125px;
}
.fss-t-mac {
  height: 26px;
  font-size: 11px;
  width: 145px;
  flex: 0 1 145px;
}
.fss-t-target {
  height: 26px;
  font-size: 11px;
  min-width: 150px;
  flex: 1 1 160px;
}
.fss-t-sm {
  height: 26px;
  font-size: 11px;
  width: 96px;
}
.fss-t-xs {
  height: 26px;
  font-size: 11px;
  width: 64px;
}
.fss-t-port {
  height: 26px;
  font-size: 11px;
  width: 60px;
}

.fss-t-seg {
  display: inline-flex;
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  overflow: hidden;
  flex: none;
}
.fss-t-seg-btn {
  height: 24px;
  padding: 0 8px;
  border: 0;
  background: var(--fss-surface);
  color: var(--fss-text-3);
  font-family: inherit;
  font-size: 10.5px;
  cursor: pointer;
}
.fss-t-seg-btn.is-active {
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
}

.fss-tracer-err {
  font-size: 11px;
  color: var(--fss-block-text);
}

.fss-tracer-stale {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
  padding: 5px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-warn-border);
  background: var(--fss-warn-soft);
  color: var(--fss-text);
  font-size: 11px;
}

.fss-tracer-result-wrap {
  display: flex;
  flex-direction: column;
  gap: 7px;
  padding-top: 6px;
  border-top: 1px dashed var(--fss-border);
}

.fss-diff-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
  padding: 5px 9px;
  border-radius: var(--fss-radius-sm);
  font-size: 11px;
}
.fss-diff-bar.is-changed {
  border: 1px solid var(--fss-warn-border);
  background: var(--fss-warn-soft);
}
.fss-diff-bar.is-same {
  border: 1px solid var(--fss-direct-border);
  background: var(--fss-direct-soft);
}
.fss-diff-title {
  font-weight: 600;
}
.fss-diff-arr {
  margin: 0 5px;
  color: var(--fss-text-3);
}

.fss-trace-cols {
  display: grid;
  grid-template-columns: 1fr;
  gap: 8px;
}
.fss-trace-cols.is-compare {
  grid-template-columns: 1fr 1fr;
}

.fss-trace-box {
  padding: 8px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  display: flex;
  flex-direction: column;
  gap: 6px;
}
.fss-trace-box.is-draft {
  border-color: var(--fss-border-strong);
}

.fss-trace-box-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  flex-wrap: wrap;
}
.fss-trace-ver {
  font-size: 10.5px;
  font-weight: 600;
  color: var(--fss-text-2);
}

.fss-cert-pill {
  padding: 1px 6px;
  border-radius: var(--fss-radius-pill);
  font-size: 9.5px;
  border: 1px solid transparent;
}
.fss-cert-pill.is-certain {
  background: var(--fss-direct-soft);
  border-color: var(--fss-direct-border);
  color: var(--fss-direct-text);
}
.fss-cert-pill.is-cond {
  background: var(--fss-warn-soft);
  border-color: var(--fss-warn-border);
  color: var(--fss-warn-text);
}
.fss-cert-pill.is-insuff {
  background: var(--fss-block-soft);
  border-color: var(--fss-block-border);
  color: var(--fss-block-text);
}

.fss-tracer-steps {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 4px;
  font-size: 11px;
  color: var(--fss-text-2);
}
.fss-tracer-sep {
  color: var(--fss-brand);
  margin: 0 2px;
}
.fss-step-link {
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text);
  border-radius: 4px;
  padding: 1px 6px;
  font-family: inherit;
  font-size: 11px;
  cursor: pointer;
  text-align: left;
}
.fss-step-link:hover {
  border-color: var(--fss-brand);
  color: var(--fss-brand-text);
}
.is-diverge {
  outline: 1px solid var(--fss-warn);
  background: var(--fss-warn-soft);
}

.fss-trace-out-row {
  display: flex;
  align-items: center;
  gap: 6px;
  flex-wrap: wrap;
}

.fss-trace-notes {
  margin: 0;
  padding: 0;
  list-style: none;
  display: flex;
  flex-direction: column;
  gap: 3px;
  font-size: 10.5px;
  color: var(--fss-text-3);
  line-height: 1.42;
}

.fss-trace-misses {
  border-top: 1px solid var(--fss-border);
  padding-top: 5px;
  display: flex;
  flex-direction: column;
  gap: 3px;
}
.fss-miss-row {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: 8px;
  font-size: 10.5px;
}
.fss-miss-name {
  color: var(--fss-text-2);
  font-weight: 500;
}
.fss-miss-reason {
  color: var(--fss-text-3);
  text-align: right;
}

@container fss-root (max-width: 620px) {
  .fss-trace-cols.is-compare {
    grid-template-columns: 1fr;
  }
}
</style>
