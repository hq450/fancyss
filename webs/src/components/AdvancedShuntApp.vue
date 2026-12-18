<script setup>
import { ref, computed, onMounted, onBeforeUnmount } from 'vue';
import KernelCard from './KernelCard.vue';
import XrayDeviceCard from './XrayDeviceCard.vue';
import RuleEditorModal from './RuleEditorModal.vue';
import DeviceEditorModal from './DeviceEditorModal.vue';
import TrafficTracer from './TrafficTracer.vue';
import {
  MODE_LABELS,
  createDefaultProfiles,
  formatBytes,
  normalizeProfiles,
} from '../shunt/schema.js';

const props = defineProps({
  bridge: { type: Object, required: true },
});

const skin = ref(props.bridge.getSkin() || 'ASUSWRT');
const mainMode = ref(Number(props.bridge.getMainMode() || 7));
const currentNode = ref(props.bridge.getCurrentNode() || null);
const nodes = ref(props.bridge.getNodes() || []);
const presets = ref(props.bridge.getPresets() || []);
const lanDevices = ref(props.bridge.getLanDevices() || []);
const trafficStats = ref(props.bridge.getTrafficStats() || {});

const profiles = ref(createDefaultProfiles());
const loading = ref(true);
const dirty = ref(false);
const saving = ref(false);
const toastMsg = ref('');
const showTracer = ref(false);
const traceHighlight = ref(null);

// Modal states
const deviceModal = ref({ open: false, engine: '', card: null });
const ruleModal = ref({
  open: false,
  mode: 'rule', // 'rule' | 'default'
  cardTarget: '', // 'remaining' or xray_card.id
  rule: null,
  defaultTarget: null,
  cardTitle: '',
  sourceIp: '',
});

const isShuntMode = computed(() => mainMode.value === 7);

const remainingXrayAsCard = computed(() => ({
  id: 'remaining_xray',
  enabled: true,
  name: profiles.value.xray_cards.length ? '剩余主机' : '全部主机',
  icon: 'globe',
  ip: '',
  gate: profiles.value.default_gate,
  rules: profiles.value.remaining_xray.rules,
  default_target: profiles.value.remaining_xray.default_target,
  outbound_order: profiles.value.remaining_xray.outbound_order,
}));

const defaultKernelRemainingCard = computed(() => ({
  id: 'default_kernel',
  enabled: true,
  name: '剩余主机',
  match_mode: 'default',
  mode: mainMode.value,
  ports: profiles.value.default_gate.ports,
  custom_ports: profiles.value.default_gate.custom_ports,
  udp: profiles.value.default_gate.udp,
  quic_block: profiles.value.default_gate.quic_block,
}));

let toastTimer = 0;
function showToast(msg) {
  toastMsg.value = msg;
  if (toastTimer) clearTimeout(toastTimer);
  toastTimer = setTimeout(() => {
    toastMsg.value = '';
  }, 3000);
}

function syncFromBridge() {
  skin.value = props.bridge.getSkin() || 'ASUSWRT';
  mainMode.value = Number(props.bridge.getMainMode() || 7);
  currentNode.value = props.bridge.getCurrentNode() || null;
  nodes.value = props.bridge.getNodes() || [];
  presets.value = props.bridge.getPresets() || [];
  lanDevices.value = props.bridge.getLanDevices() || [];
  trafficStats.value = props.bridge.getTrafficStats() || {};
}

let unsub = null;
onMounted(async () => {
  syncFromBridge();
  if (typeof props.bridge.onUpdate === 'function') {
    unsub = props.bridge.onUpdate(syncFromBridge);
  }
  try {
    const loaded = await props.bridge.loadProfiles();
    profiles.value = normalizeProfiles(loaded);
  } finally {
    loading.value = false;
  }
});

onBeforeUnmount(() => {
  if (unsub) unsub();
  if (toastTimer) clearTimeout(toastTimer);
});

function markDirty() {
  dirty.value = true;
  profiles.value.updated_at = Math.floor(Date.now() / 1000);
}

// Kernel card mutations
function openAddDevice(preferEngine = '') {
  deviceModal.value = { open: true, engine: preferEngine, card: null };
}
function openEditKernel(card) {
  deviceModal.value = { open: true, engine: 'kernel', card };
}
function openEditXray(card) {
  deviceModal.value = { open: true, engine: 'xray', card };
}
function saveKernelCard(card) {
  const list = profiles.value.kernel_cards;
  const idx = list.findIndex((c) => c.id === card.id);
  if (idx >= 0) list.splice(idx, 1, card);
  else list.push(card);
  deviceModal.value.open = false;
  markDirty();
}
function deleteKernelCard(id) {
  profiles.value.kernel_cards = profiles.value.kernel_cards.filter((c) => c.id !== id);
  markDirty();
}
function toggleKernelCard(id) {
  const c = profiles.value.kernel_cards.find((x) => x.id === id);
  if (c) {
    c.enabled = c.enabled === false;
    markDirty();
  }
}
function moveKernelCard({ from, to }) {
  const list = profiles.value.kernel_cards;
  if (to < 0 || to >= list.length) return;
  const [item] = list.splice(from, 1);
  list.splice(to, 0, item);
  markDirty();
}
function updateDefaultKernel(patch) {
  if ('mode' in patch) profiles.value.default_acl_mode = patch.mode;
  if ('ports' in patch) profiles.value.default_gate.ports = patch.ports;
  if ('custom_ports' in patch) profiles.value.default_gate.custom_ports = patch.custom_ports;
  if ('udp' in patch) profiles.value.default_gate.udp = patch.udp;
  if ('quic_block' in patch) profiles.value.default_gate.quic_block = patch.quic_block;
  markDirty();
}

// Xray device card mutations
function saveXrayCard(card) {
  const list = profiles.value.xray_cards;
  const idx = list.findIndex((c) => c.id === card.id);
  if (idx >= 0) list.splice(idx, 1, card);
  else list.unshift(card);
  deviceModal.value.open = false;
  markDirty();
}
function deleteXrayCard(id) {
  profiles.value.xray_cards = profiles.value.xray_cards.filter((c) => c.id !== id);
  markDirty();
}
function toggleXrayCard(id) {
  const c = profiles.value.xray_cards.find((x) => x.id === id);
  if (c) {
    c.enabled = c.enabled === false;
    markDirty();
  }
}
function moveXrayCard({ from, to }) {
  const list = profiles.value.xray_cards;
  if (to < 0 || to >= list.length) return;
  const [item] = list.splice(from, 1);
  list.splice(to, 0, item);
  markDirty();
}

function getXrayContainer(cardKey) {
  if (cardKey === 'remaining') {
    return {
      rules: profiles.value.remaining_xray.rules,
      setDefault: (t) => { profiles.value.remaining_xray.default_target = t; },
      setOrder: (o) => { profiles.value.remaining_xray.outbound_order = o; },
      setGate: (g) => { profiles.value.default_gate = g; },
      defaultTarget: profiles.value.remaining_xray.default_target,
      title: profiles.value.xray_cards.length ? '剩余主机' : '全部主机',
      sourceIp: '',
    };
  }
  const c = profiles.value.xray_cards.find((x) => x.id === cardKey);
  if (!c) return null;
  return {
    rules: c.rules,
    setDefault: (t) => { c.default_target = t; },
    setOrder: (o) => { c.outbound_order = o; },
    setGate: (g) => { c.gate = g; },
    defaultTarget: c.default_target,
    title: c.name || c.ip || '设备卡片',
    sourceIp: c.ip || '',
  };
}

function openAddRule(cardKey) {
  const box = getXrayContainer(cardKey);
  if (!box) return;
  ruleModal.value = {
    open: true,
    mode: 'rule',
    cardTarget: cardKey,
    rule: null,
    defaultTarget: null,
    cardTitle: box.title,
    sourceIp: box.sourceIp,
  };
}
function openEditRule(cardKey, rule) {
  const box = getXrayContainer(cardKey);
  if (!box) return;
  ruleModal.value = {
    open: true,
    mode: 'rule',
    cardTarget: cardKey,
    rule,
    defaultTarget: null,
    cardTitle: box.title,
    sourceIp: box.sourceIp,
  };
}
function openEditDefault(cardKey) {
  const box = getXrayContainer(cardKey);
  if (!box) return;
  ruleModal.value = {
    open: true,
    mode: 'default',
    cardTarget: cardKey,
    rule: null,
    defaultTarget: box.defaultTarget,
    cardTitle: box.title,
    sourceIp: box.sourceIp,
  };
}
function handleSaveRule(rule) {
  const box = getXrayContainer(ruleModal.value.cardTarget);
  if (!box) return;
  const idx = box.rules.findIndex((r) => r.id === rule.id);
  if (idx >= 0) box.rules.splice(idx, 1, rule);
  else box.rules.push(rule);
  ruleModal.value.open = false;
  markDirty();
}
function handleSaveDefault(target) {
  const box = getXrayContainer(ruleModal.value.cardTarget);
  if (!box) return;
  box.setDefault(target);
  ruleModal.value.open = false;
  markDirty();
}
function handleDeleteRule(cardKey, ruleId) {
  const box = getXrayContainer(cardKey);
  if (!box) return;
  const idx = box.rules.findIndex((r) => r.id === ruleId);
  if (idx >= 0) {
    box.rules.splice(idx, 1);
    markDirty();
  }
}
function handleToggleRule(cardKey, ruleId) {
  const box = getXrayContainer(cardKey);
  if (!box) return;
  const r = box.rules.find((x) => x.id === ruleId);
  if (r) {
    r.enabled = r.enabled === false;
    markDirty();
  }
}
function handleMoveRule(cardKey, { from, to }) {
  const box = getXrayContainer(cardKey);
  if (!box) return;
  if (to < 0 || to >= box.rules.length) return;
  const [item] = box.rules.splice(from, 1);
  box.rules.splice(to, 0, item);
  markDirty();
}
function handleMoveOutbound(cardKey, nextOrder) {
  const box = getXrayContainer(cardKey);
  if (!box) return;
  box.setOrder(nextOrder);
  markDirty();
}
function handleUpdateGate(cardKey, gate) {
  const box = getXrayContainer(cardKey);
  if (!box) return;
  box.setGate(gate);
  markDirty();
}

async function applyNow() {
  saving.value = true;
  try {
    const res = await props.bridge.applyChanges(JSON.parse(JSON.stringify(profiles.value)));
    if (res?.ok) {
      dirty.value = false;
      showToast(res.message || '配置已保存并生效');
    } else {
      showToast(res?.message || '应用失败，请检查配置');
    }
  } finally {
    saving.value = false;
  }
}
</script>

<template>
  <div class="fss-adv-shunt" :data-fss-skin="skin">
    <!-- Top Header / Mode & Runtime Summary Bar -->
    <div class="fss-topbar">
      <div class="fss-topbar-left">
        <div class="fss-topbar-title">
          <span>高级分流</span>
          <span class="fss-badge" :class="isShuntMode ? 'fss-badge--proxy' : 'fss-badge--kernel'">
            {{ MODE_LABELS[mainMode] || `模式 ${mainMode}` }}
          </span>
        </div>
        <div v-if="isShuntMode" class="fss-topbar-meta">
          <label class="fss-ingress-wrap">
            <span>引流入口</span>
            <select
              class="fss-select fss-select--mini"
              :value="profiles.ingress_mode"
              @change="profiles.ingress_mode = $event.target.value; markDirty()"
            >
              <option value="chnroute">大陆白名单引流（推荐）</option>
              <option value="all">全量引流进 Xray</option>
            </select>
          </label>
          <span v-if="trafficStats?.summary?.total_traffic" class="fss-runtime-chip fss-mono">
            累计代理 {{ formatBytes(trafficStats.summary.total_traffic) }}
          </span>
          <span v-if="trafficStats?.summary?.memory_text" class="fss-runtime-chip fss-mono">
            内存 {{ trafficStats.summary.memory_text }}
          </span>
        </div>
        <div v-else class="fss-nonshunt-tip">
          当前主模式为 <b>{{ MODE_LABELS[mainMode] || `模式 ${mainMode}` }}</b>，仅显示内核直控分流；切换至「Xray 分流模式」后自动解锁主机级精细分流与可视化流向。
        </div>
      </div>

      <div class="fss-topbar-actions">
        <button type="button" class="fss-btn fss-btn--sm" @click="showTracer = !showTracer">
          🔍 {{ showTracer ? '收起试算' : '流量试算' }}
        </button>
        <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="openAddDevice('')">
          + 添加设备分流
        </button>
      </div>
    </div>

    <!-- Optional Traffic Tracer -->
    <TrafficTracer
      v-if="showTracer"
      :profiles="profiles"
      :main-mode="mainMode"
      :lan-devices="lanDevices"
      :presets="presets"
      :nodes="nodes"
      :current-node="currentNode"
      @trace-result="traceHighlight = $event"
      @clear="traceHighlight = null"
    />

    <!-- SECTION 1 (ALWAYS ON TOP): Kernel-Direct iptables Cards -->
    <section class="fss-section">
      <div class="fss-section-head">
        <div class="fss-section-title">
          <span class="fss-sec-dot fss-sec-dot--kernel" />
          <span>内核直控分流（iptables · 优先匹配）</span>
          <span class="fss-badge fss-badge--kernel">{{ profiles.kernel_cards.length }} 台设备</span>
        </div>
        <div class="fss-section-right">
          <span class="fss-section-sub">支持 仅IP / IP+MAC / 仅MAC · 直连设备不进 Xray 零开销</span>
          <button type="button" class="fss-btn fss-btn--xs" @click="openAddDevice('kernel')">+ 内核设备</button>
        </div>
      </div>

      <div class="fss-card-stack">
        <KernelCard
          v-for="(kc, idx) in profiles.kernel_cards"
          :key="kc.id"
          :card="kc"
          :index="idx"
          :total="profiles.kernel_cards.length"
          :main-mode="mainMode"
          :highlighted="traceHighlight?.cardId === kc.id"
          @edit="openEditKernel"
          @delete="deleteKernelCard"
          @toggle="toggleKernelCard"
          @move="moveKernelCard"
        />

        <div v-if="!profiles.kernel_cards.length && isShuntMode" class="fss-empty-hint">
          暂无内核直控设备。IoT 设备、游戏机或完全不走代理的主机可在此添加，由内核直接处理。
        </div>

        <!-- In non-Xray modes, show bottom Default Remaining Hosts kernel card -->
        <KernelCard
          v-if="!isShuntMode"
          :card="defaultKernelRemainingCard"
          :main-mode="mainMode"
          :is-default-remaining="true"
          :highlighted="traceHighlight?.cardId === 'default_kernel'"
          @update-default="updateDefaultKernel"
        />
      </div>
    </section>

    <!-- SECTION 2 (ONLY IN MODE 7, BELOW KERNEL CARDS): Xray Fine-Grained Visual Flow Cards -->
    <section v-if="isShuntMode" class="fss-section">
      <div class="fss-section-head">
        <div class="fss-section-title">
          <span class="fss-sec-dot fss-sec-dot--xray" />
          <span>Xray 精细分流（可视化流向）</span>
          <span class="fss-badge fss-badge--proxy">{{ profiles.xray_cards.length }} 台专属 + 1 兜底</span>
        </div>
        <div class="fss-section-right">
          <span class="fss-section-sub">左侧规则可拖拽调序与暂停 · 右侧出口可拖拽调序并实时显示累计流量</span>
          <button type="button" class="fss-btn fss-btn--xs" @click="openAddDevice('xray')">+ Xray 设备</button>
        </div>
      </div>

      <div class="fss-card-stack">
        <XrayDeviceCard
          v-for="(xc, idx) in profiles.xray_cards"
          :key="xc.id"
          :card="xc"
          :index="idx"
          :total="profiles.xray_cards.length"
          :nodes="nodes"
          :current-node="currentNode"
          :presets="presets"
          :traffic-stats="trafficStats"
          :ingress-mode="profiles.ingress_mode"
          :default-open="idx === 0"
          :highlighted-card="traceHighlight?.cardId === xc.id"
          :highlighted-rule-id="traceHighlight?.ruleId || ''"
          @add-rule="openAddRule(xc.id)"
          @edit-rule="openEditRule(xc.id, $event)"
          @delete-rule="handleDeleteRule(xc.id, $event)"
          @toggle-rule="handleToggleRule(xc.id, $event)"
          @move-rule="handleMoveRule(xc.id, $event)"
          @edit-default="openEditDefault(xc.id)"
          @move-outbound="handleMoveOutbound(xc.id, $event)"
          @update-gate="handleUpdateGate(xc.id, $event)"
          @edit-device="openEditXray"
          @delete-device="deleteXrayCard"
          @toggle-device="toggleXrayCard"
          @move-device="moveXrayCard"
          @open-node-editor="bridge.openNodeEditor($event)"
        />

        <!-- Bottom Remaining / All Hosts Card -->
        <XrayDeviceCard
          :card="remainingXrayAsCard"
          :is-remaining="true"
          :has-specific-xray-cards="profiles.xray_cards.length > 0"
          :has-kernel-cards="profiles.kernel_cards.length > 0"
          :nodes="nodes"
          :current-node="currentNode"
          :presets="presets"
          :traffic-stats="trafficStats"
          :ingress-mode="profiles.ingress_mode"
          :default-open="profiles.xray_cards.length === 0"
          :highlighted-card="traceHighlight?.cardId === 'remaining_xray'"
          :highlighted-rule-id="traceHighlight?.ruleId || ''"
          @add-rule="openAddRule('remaining')"
          @edit-rule="openEditRule('remaining', $event)"
          @delete-rule="handleDeleteRule('remaining', $event)"
          @toggle-rule="handleToggleRule('remaining', $event)"
          @move-rule="handleMoveRule('remaining', $event)"
          @edit-default="openEditDefault('remaining')"
          @move-outbound="handleMoveOutbound('remaining', $event)"
          @update-gate="handleUpdateGate('remaining', $event)"
          @open-node-editor="bridge.openNodeEditor($event)"
        />
      </div>
    </section>

    <!-- Sticky Save & Apply Bar when modified -->
    <div v-if="dirty || toastMsg" class="fss-savebar">
      <span class="fss-savebar-msg">
        <template v-if="toastMsg">✅ {{ toastMsg }}</template>
        <template v-else>⚠️ 高级分流配置有未应用更改（点击立即热生效）</template>
      </span>
      <button v-if="dirty" type="button" class="fss-btn fss-btn--primary" :disabled="saving" @click="applyNow">
        {{ saving ? '正在应用...' : '保存并应用' }}
      </button>
    </div>

    <!-- Modals -->
    <DeviceEditorModal
      :open="deviceModal.open"
      :edit-engine="deviceModal.engine"
      :edit-card="deviceModal.card"
      :main-mode="mainMode"
      :lan-devices="lanDevices"
      :nodes="nodes"
      :current-node="currentNode"
      @close="deviceModal.open = false"
      @save-kernel="saveKernelCard"
      @save-xray="saveXrayCard"
    />

    <RuleEditorModal
      :open="ruleModal.open"
      :mode="ruleModal.mode"
      :rule="ruleModal.rule"
      :default-target="ruleModal.defaultTarget"
      :card-title="ruleModal.cardTitle"
      :source-ip="ruleModal.sourceIp"
      :nodes="nodes"
      :current-node="currentNode"
      :presets="presets"
      @close="ruleModal.open = false"
      @save-rule="handleSaveRule"
      @save-default="handleSaveDefault"
    />
  </div>
</template>

<style scoped>
.fss-adv-shunt {
  display: flex;
  flex-direction: column;
  gap: 12px;
  padding: 10px;
  border-radius: var(--fss-radius);
  background: var(--fss-bg);
  border: 1px solid var(--fss-border);
}

.fss-topbar {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 10px;
  padding: 9px 11px;
  border-radius: var(--fss-radius);
  background: var(--fss-surface);
  border: 1px solid var(--fss-border);
  flex-wrap: wrap;
}

.fss-topbar-left {
  display: flex;
  flex-direction: column;
  gap: 6px;
  flex: 1;
  min-width: 220px;
}

.fss-topbar-title {
  display: flex;
  align-items: center;
  gap: 8px;
  font-size: 14px;
  font-weight: 700;
  color: var(--fss-text);
}

.fss-topbar-meta {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}

.fss-ingress-wrap {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 11px;
  color: var(--fss-text-2);
}

.fss-select--mini {
  height: 23px;
  font-size: 11px;
  padding: 0 6px;
}

.fss-runtime-chip {
  padding: 1px 7px;
  border-radius: 4px;
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
  font-size: 10.5px;
  color: var(--fss-text-2);
}

.fss-nonshunt-tip {
  font-size: 11.5px;
  color: var(--fss-text-2);
  line-height: 1.45;
}

.fss-topbar-actions {
  display: flex;
  align-items: center;
  gap: 6px;
  flex-wrap: wrap;
}

.fss-section {
  display: flex;
  flex-direction: column;
  gap: 7px;
}

.fss-section-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
  padding: 0 2px;
}

.fss-section-title {
  display: flex;
  align-items: center;
  gap: 6px;
  font-size: 12.5px;
  font-weight: 600;
  color: var(--fss-text);
}

.fss-sec-dot {
  width: 8px;
  height: 8px;
  border-radius: 50%;
}
.fss-sec-dot--kernel {
  background: var(--fss-kernel-accent);
}
.fss-sec-dot--xray {
  background: var(--fss-accent);
}

.fss-section-right {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}

.fss-section-sub {
  font-size: 10.5px;
  color: var(--fss-text-3);
}

.fss-card-stack {
  display: flex;
  flex-direction: column;
  gap: 7px;
}

.fss-empty-hint {
  padding: 10px 12px;
  border-radius: var(--fss-radius-sm);
  border: 1px dashed var(--fss-border);
  background: rgba(0, 0, 0, 0.12);
  color: var(--fss-text-3);
  font-size: 11.5px;
}

.fss-savebar {
  position: sticky;
  bottom: 6px;
  z-index: 20;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 8px 12px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border-strong);
  background: var(--fss-surface);
  box-shadow: 0 8px 24px rgba(0, 0, 0, 0.4);
}

.fss-savebar-msg {
  font-size: 12px;
  color: var(--fss-text);
}

@media (max-width: 560px) {
  .fss-adv-shunt {
    padding: 6px;
    gap: 9px;
  }
  .fss-section-sub {
    display: none;
  }
}
</style>
