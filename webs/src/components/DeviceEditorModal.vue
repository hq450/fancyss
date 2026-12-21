<script setup>
import { ref, computed, watch } from 'vue';
import {
  createDevice,
  isValidIpv4,
  isValidIpv4OrCidr,
  keyToTarget,
  fixedNodeProblem,
  preservedNodeOption,
  shuntNodeProblem,
  validResolution,
  resolveNodeTarget,
  targetToKey,
  validateMac,
  validatePortExpr,
} from '../shunt/schema.js';
import DeviceIcon from './DeviceIcon.vue';
import DeviceGate from './DeviceGate.vue';
import { useModalA11y } from '../shunt/useModalA11y.js';

const props = defineProps({
  open: { type: Boolean, default: false },
  copy: Boolean,
  editCard: { type: Object, default: null },
  mainMode: { type: Number, default: 7 },
  proxyIpv6: { type: Boolean, default: false },
  lanDevices: { type: Array, default: () => [] },
  devices: { type: Array, default: () => [] },
  nodes: { type: Array, default: () => [] },
  currentNode: { type: Object, default: null },
});

const emit = defineEmits(['close', 'save', 'open-guide', 'switch-edit']);

const modalRef = ref(null);
useModalA11y(() => props.open, modalRef, () => emit('close'));

const lanSearch = ref('');
const errorMsg = ref('');
const pickedMacSuggestion = ref('');

const iconNames = { pc: 'PC', tv: '电视', nas: 'NAS', phone: '手机', game: '游戏机', chip: 'IoT', device: '其它' };
const form = ref(createDevice());
const xDefaultKey = ref('main');
const origDefaultTarget = ref(null);
const isEdit = computed(() => Boolean(props.editCard) && !props.copy);
const fine = computed(() => form.value.mode === 7 && props.mainMode === 7);

const filteredLan = computed(() => {
  const q = lanSearch.value.trim().toLowerCase();
  if (!q) return props.lanDevices;
  return props.lanDevices.filter(
    (d) =>
      (d.name || '').toLowerCase().includes(q) ||
      (d.ip || '').toLowerCase().includes(q) ||
      (d.mac || '').toLowerCase().includes(q)
  );
});

function findExistingCardForDevice(ip, mac) {
  const cleanIp = String(ip || '').trim();
  const cleanMac = String(mac || '').trim().toUpperCase();
  return props.devices.find(c => c.id !== props.editCard?.id && (
    (cleanIp && c.ip === cleanIp && c.match_mode !== 'mac') ||
    (cleanMac && c.match_mode !== 'ip' && (c.mac || '').toUpperCase() === cleanMac)
  ));
}
const currentExistingHit = computed(() => findExistingCardForDevice(form.value.ip, form.value.mac));

const preservedDefaultOption = computed(() =>
  preservedNodeOption(xDefaultKey.value, origDefaultTarget.value, props.nodes)
);

watch(
  () => [props.open, props.editCard],
  () => {
    if (!props.open) return;
    errorMsg.value = '';
    lanSearch.value = '';
    pickedMacSuggestion.value = '';
    form.value = createDevice(props.editCard
      ? JSON.parse(JSON.stringify(props.editCard))
      : { match_mode: 'ip_mac', ipv6_mode: 'mac' });
    origDefaultTarget.value = JSON.parse(JSON.stringify(form.value.default_target));
    xDefaultKey.value = targetToKey(origDefaultTarget.value);
  },
  { immediate: true }
);

watch([form, xDefaultKey], () => { errorMsg.value = ''; }, { deep: true });
function selectMode(mode) {
  form.value.mode = mode;
  form.value.outbound_policy = 'pin_main';
}

function setMatchMode(formObj, mm) {
  // Preserve the scope of imported IP+MAC rules on unrelated edits.
  if (formObj.match_mode === mm) return;
  formObj.match_mode = mm;
  formObj.ipv6_mode = mm === 'ip' ? 'skip' : 'mac';
  pickedMacSuggestion.value = '';
}

function pickLanDevice(dev) {
  pickedMacSuggestion.value = '';
  const macUpper = String(dev.mac || '').toUpperCase();
  const f = form.value;
  f.name = dev.name || f.name;
  f.ip = dev.ip || '';
  f.mac = macUpper;
  f.mac_hint = macUpper;
  if (f.match_mode === 'ip' && dev.ip && macUpper) pickedMacSuggestion.value = macUpper;
}

function acceptIpMacSuggestion() {
  const f = form.value;
  f.match_mode = 'ip_mac';
  f.ipv6_mode = 'mac';
  if (!f.mac && pickedMacSuggestion.value) f.mac = pickedMacSuggestion.value;
  pickedMacSuggestion.value = '';
}

function submit() {
  errorMsg.value = '';
  // Remember an explicit fallback selection even if the user subsequently
  // switches to a mode in which that control is hidden.
  const keepDefault = xDefaultKey.value === targetToKey(origDefaultTarget.value) &&
    resolveNodeTarget(origDefaultTarget.value, props.nodes, props.currentNode).status !== 'rebound';
  const nextDefault = keepDefault ? form.value.default_target : keyToTarget(xDefaultKey.value, props.nodes, origDefaultTarget.value);
  const f = { ...form.value, default_target: nextDefault };
  f.name = String(f.name || '').trim();
  f.ip = String(f.ip || '').trim();
  f.mac = String(f.mac || '').trim().toUpperCase();
  if (f.match_mode === 'ip') {
    f.ipv6_mode = 'skip';
    if (!isValidIpv4OrCidr(f.ip)) {
      errorMsg.value = '请输入有效的 IPv4 地址或 CIDR 网段（如 192.168.3.22 或 192.168.3.0/28）';
      return;
    }
  } else if (f.match_mode === 'ip_mac') {
    if (!isValidIpv4(f.ip)) {
      errorMsg.value = 'IP + MAC 联合匹配仅支持单个 IPv4 地址（不能包含 /CIDR 掩码）';
      return;
    }
    const mv = validateMac(f.mac);
    if (!mv.ok) {
      errorMsg.value = mv.reason;
      return;
    }
  } else {
    f.ipv6_mode = 'mac';
    const mv = validateMac(f.mac);
    if (!mv.ok) {
      errorMsg.value = mv.reason;
      return;
    }
  }
  if (f.gate?.ports === 'custom') {
    const pv = validatePortExpr(f.gate.custom_ports, { required: true, maxSlots: 15 });
    if (!pv.ok) {
      errorMsg.value = pv.reason;
      return;
    }
  }
  if (fine.value && f.enabled !== false && f.gate?.ingress_mode !== 'on_demand') {
    const resolved = resolveNodeTarget(nextDefault, props.nodes, props.currentNode);
    if (!validResolution(resolved)) {
      errorMsg.value = resolved.reason || resolved.node?.cfgErr || '兜底节点已变化，请重新选择';
      return;
    }
  }
  emit('save', f);
}
</script>

<template>
  <div v-if="open" class="fss-modal-mask" @click.self="emit('close')">
    <div
      ref="modalRef"
      class="fss-modal"
      role="dialog"
      aria-modal="true"
      :aria-label="isEdit ? '编辑设备分流卡片' : '添加设备分流卡片'"
      tabindex="-1"
    >
      <div class="fss-modal-head">
        <span>{{ isEdit ? '编辑设备分流卡片' : '添加设备分流卡片' }}</span>
        <button type="button" class="fss-icon-btn" aria-label="关闭弹窗" @click="emit('close')">×</button>
      </div>

      <div class="fss-modal-body">
        <!-- LAN Online Devices Quick Picker (protected against flex collapse!) -->
        <div class="fss-lan-box">
          <div class="fss-lan-head">
            <span>局域网在线设备快选</span>
            <input v-model="lanSearch" class="fss-input fss-lan-search" placeholder="搜索设备名 / IP / MAC..." />
          </div>
          <div class="fss-lan-list">
            <button
              v-for="d in filteredLan"
              :key="d.ip + d.mac"
              type="button"
              class="fss-lan-item"
              @click="pickLanDevice(d)"
            >
              <span class="fss-lan-name">{{ d.name || '未知设备' }}</span>
              <span v-if="findExistingCardForDevice(d.ip, d.mac)" class="fss-lan-exist">已有卡片</span>
              <span class="fss-lan-ip fss-mono">{{ d.ip }}</span>
              <span class="fss-lan-mac fss-mono">{{ d.mac }}</span>
            </button>
            <div v-if="!filteredLan.length" class="fss-lan-empty">未找到匹配的在线设备，可在下方手动填写</div>
          </div>
        </div>

        <!-- Existing device quick jump -->
        <div v-if="currentExistingHit" class="fss-exist-banner">
          <span>
            已有设备
            <strong>【{{ currentExistingHit.name || currentExistingHit.ip || currentExistingHit.mac }}】</strong>
          </span>
          <button
            type="button"
            class="fss-btn fss-btn--xs"
            @click="emit('switch-edit', currentExistingHit)"
          >
            直接编辑已有卡片
          </button>
        </div>

        <!-- Optional IP+MAC upgrade suggestion when user stayed on IP-only -->
        <div v-if="pickedMacSuggestion" class="fss-suggest-banner">
          <span>已检测到该设备 MAC（<code class="fss-mono">{{ pickedMacSuggestion }}</code>），已保留原 IPv4 匹配范围。</span>
          <button type="button" class="fss-btn fss-btn--xs" @click="acceptIpMacSuggestion">改用 IP + MAC</button>
        </div>

        <div v-if="form.mac_hint && !form.mac" class="fss-suggest-banner">
          历史 MAC 提示：{{ form.mac_hint }}（仅供核对，不参与匹配）
        </div>
        <div v-if="copy" class="fss-suggest-banner">已复制配置，请填写新设备的 IP 或 MAC。</div>
        <div class="fss-form-row">
          <label class="fss-form-label">设备图标</label>
          <div class="fss-seg">
            <button v-for="(text, name) in iconNames" :key="name" type="button" class="fss-seg-btn"
              :class="{ active: form.icon === name }" :aria-pressed="form.icon === name" @click="form.icon = name">
              <DeviceIcon :name="name" />{{ text }}
            </button>
          </div>
        </div>
        <div class="fss-form-row">
          <label class="fss-form-label">匹配方式</label>
          <div class="fss-seg fss-match-mode">
            <button type="button" class="fss-seg-btn" :class="{ active: form.match_mode === 'ip_mac' }" @click="setMatchMode(form, 'ip_mac')">IP + MAC</button>
            <button type="button" class="fss-seg-btn" :class="{ active: form.match_mode === 'mac' }" @click="setMatchMode(form, 'mac')">仅 MAC</button>
            <button type="button" class="fss-seg-btn" :class="{ active: form.match_mode === 'ip' }" @click="setMatchMode(form, 'ip')">IPv4 / CIDR</button>
          </div>
        </div>
        <div class="fss-form-row">
          <label class="fss-form-label">设备别名</label>
          <input v-model="form.name" class="fss-input fss-flex-1" placeholder="如：客厅 Apple TV / 书房主力 PC" />
        </div>
        <div v-if="form.match_mode !== 'mac'" class="fss-form-row">
          <label class="fss-form-label">{{ form.match_mode === 'ip_mac' ? 'IPv4 地址' : 'IP / CIDR' }}</label>
          <input
            v-model="form.ip"
            class="fss-input fss-flex-1 fss-mono"
            :placeholder="form.match_mode === 'ip_mac' ? '单 IPv4，如 192.168.3.22' : '192.168.3.22 或 192.168.3.0/28'"
          />
        </div>
        <div v-if="form.match_mode !== 'ip'" class="fss-form-row">
          <label class="fss-form-label">MAC 地址</label>
          <input v-model="form.mac" class="fss-input fss-flex-1 fss-mono" placeholder="AA:BB:CC:DD:EE:FF" />
        </div>
        <div v-if="form.match_mode === 'ip_mac' && form.ipv6_mode === 'skip'" class="fss-suggest-banner">
          <span>旧配置仅匹配 IPv4。改用双栈后，IPv6 将按 MAC 使用同一规则。</span>
          <button type="button" class="fss-btn fss-btn--xs" @click="acceptIpMacSuggestion">改用双栈匹配</button>
        </div>
        <div v-else class="fss-tip-line">
          <template v-if="form.match_mode === 'ip'">仅匹配 IPv4。IPv6 继续匹配后续规则，双栈设备建议选择 IP + MAC。</template>
          <template v-else-if="form.match_mode === 'mac'">开启全局 IPv6 代理后，IPv4 和 IPv6 均按 MAC 匹配，使用同一套分流规则。</template>
          <template v-else>IPv4 校验 IP 和 MAC。开启全局 IPv6 代理后，IPv6 按 MAC 使用同一套规则。共享 MAC 的设备无法单独区分 IPv6。</template>
        </div>
        <div class="fss-editor-gate">
          <DeviceGate
            :card="form"
            :main-mode="mainMode"
            editor
            @mode="selectMode"
            @patch="Object.assign(form.gate, $event)"
            @use-main="form.outbound_policy = 'pin_main'"
            @guide="emit('open-guide', $event)"
          />
          <div v-if="mainMode === 7" class="fss-editor-hint">
            <span>{{ fine ? '保存后可在设备卡中编排分流规则。' : '选择 Xray 分流后，可为此设备设置专属规则。' }}</span>
            <button type="button" class="fss-link-mini" @click="emit('open-guide', fine ? form.gate.ingress_mode : 'overview')">引流说明</button>
          </div>
        </div>
        <template v-if="fine">
          <div v-if="form.gate.ingress_mode === 'on_demand'" class="fss-tip-line fss-tip-line--info">
            按需引流无需设置兜底出站：仅黑名单与共享按需候选集导入 Xray，未命中本卡规则的流量经内核直连或 Xray 尾部隐式直连。
          </div>
          <template v-else>
            <div v-if="form.gate.ingress_mode === 'all'" class="fss-tip-line fss-tip-line--warn">
              ⚠️ 全局引流会将含国内在内的全部流量导入 Xray。若不需要纯全局代理，创建后请在卡片内添加「国内常见 (chnlist) → 直连」规则。
            </div>
            <div class="fss-form-row">
              <label class="fss-form-label">卡片兜底</label>
              <select v-model="xDefaultKey" class="fss-select fss-flex-1">
                <option v-if="preservedDefaultOption" :value="preservedDefaultOption.key">
                  {{ preservedDefaultOption.label }}
                </option>
                <option value="main" :disabled="Boolean(shuntNodeProblem(currentNode))">当前主节点 ({{ currentNode?.name || '主节点' }})</option>
                <option value="direct">Xray 直连 (DIRECT)</option>
                <option value="block">Xray 屏蔽 (REJECT)</option>
                <option
                  v-for="n in nodes"
                  :key="n.id"
                  :value="n.identity ? `node:${n.id}@${n.identity}` : `node:${n.id}`"
                  :disabled="Boolean(fixedNodeProblem(n))"
                >
                  {{ n.name }} [{{ n.typeName }}]{{ fixedNodeProblem(n) ? ' · ' + fixedNodeProblem(n) : '' }}
                </option>
              </select>
            </div>
          </template>
        </template>

        <div v-if="errorMsg" class="fss-err-bar" role="alert">⚠️ {{ errorMsg }}</div>
      </div>

      <div class="fss-modal-foot">
        <button type="button" class="fss-btn" @click="emit('close')">取消</button>
        <button type="button" class="fss-btn fss-btn--primary" @click="submit">{{ isEdit ? '保存修改' : '创建卡片' }}</button>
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
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 12px;
}

.fss-modal {
  width: 100%;
  max-width: 580px;
  max-height: min(90dvh, 760px);
  display: flex;
  flex-direction: column;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border-strong);
  background: var(--fss-bg);
  box-shadow: var(--fss-shadow);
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
  background: var(--fss-surface);
  font-size: 13px;
  font-weight: 600;
}

.fss-modal-body {
  flex: 1;
  min-height: 0;
  padding: 12px 14px;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 10px;
}

/* Prevent flex children (like LAN picker!) from collapsing to 0 height on laptops & phones */
.fss-modal-body > * {
  flex-shrink: 0;
}

.fss-editor-gate {
  border: 1px solid var(--fss-border);
  padding: 9px;
  border-radius: var(--fss-radius);
  background: var(--fss-surface-2);
}
.fss-editor-hint {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  margin-top: 6px;
  font-size: 11.5px;
  color: var(--fss-text-2);
}
.fss-editor-hint button { flex: none; }
.fss-lan-box {
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  overflow: hidden;
}
.fss-lan-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 6px 9px;
  border-bottom: 1px solid var(--fss-border);
  font-size: 11px;
  color: var(--fss-text-2);
  flex-wrap: wrap;
}
.fss-lan-search {
  width: 180px;
  max-width: 100%;
  height: 24px;
  font-size: 11px;
}
.fss-lan-list {
  min-height: 72px;
  max-height: 132px;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
}
.fss-lan-item {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  gap: 7px;
  padding: 6px 9px;
  border: 0;
  border-bottom: 1px solid rgba(255, 255, 255, 0.04);
  background: transparent;
  color: var(--fss-text);
  font-family: inherit;
  font-size: 11.5px;
  cursor: pointer;
  text-align: left;
}
.fss-lan-item:hover {
  background: var(--fss-brand-soft);
}
.fss-lan-name {
  flex: 1;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.fss-lan-exist {
  font-size: 9.5px;
  padding: 0 5px;
  border-radius: 3px;
  background: var(--fss-warn-soft);
  border: 1px solid var(--fss-warn-border);
  color: var(--fss-warn-text);
  flex: none;
}
.fss-lan-ip {
  font-size: 11px;
  color: var(--fss-proxy-text);
  flex: none;
}
.fss-lan-mac {
  font-size: 10px;
  color: var(--fss-text-3);
  flex: none;
}
.fss-lan-empty {
  padding: 12px;
  text-align: center;
  font-size: 11px;
  color: var(--fss-text-3);
}

.fss-exist-banner,
.fss-suggest-banner {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
  padding: 6px 9px;
  border-radius: var(--fss-radius-sm);
  font-size: 11px;
}
.fss-exist-banner {
  border: 1px solid var(--fss-warn-border);
  background: var(--fss-warn-soft);
  color: var(--fss-text);
}
.fss-suggest-banner {
  border: 1px solid var(--fss-proxy-border);
  background: var(--fss-proxy-soft);
  color: var(--fss-text);
}

.fss-form-row {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
}
.fss-form-label {
  width: 72px;
  flex: none;
  font-size: 12px;
  color: var(--fss-text-2);
}
.fss-flex-1 {
  flex: 1;
  min-width: 160px;
}

.fss-seg {
  display: inline-flex;
  gap: 4px;
  flex-wrap: wrap;
}
.fss-seg-btn {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  height: 26px;
  padding: 0 7px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text-2);
  font-family: inherit;
  font-size: 11px;
  cursor: pointer;
}
.fss-seg-btn.active {
  border-color: var(--fss-brand);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
}

.fss-tip-line {
  padding-left: 82px;
  font-size: 11px;
  color: var(--fss-text-3);
  line-height: 1.48;
}
.fss-tip-line--info {
  margin-left: 82px;
  padding: 6px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-direct-border);
  background: var(--fss-direct-soft);
  color: var(--fss-text);
}
.fss-tip-line--warn {
  margin-left: 82px;
  padding: 6px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-warn-border);
  background: var(--fss-warn-soft);
  color: var(--fss-text);
}

.fss-form-row--top {
  align-items: flex-start;
}
.fss-form-row--top .fss-form-label {
  display: flex;
  flex-direction: column;
  gap: 3px;
  padding-top: 3px;
}
.fss-link-mini {
  align-self: flex-start;
  padding: 0;
  border: none;
  background: transparent;
  color: var(--fss-brand-text);
  font-size: 10.5px;
  font-family: inherit;
  cursor: pointer;
  text-decoration: underline;
  text-underline-offset: 2px;
}

.fss-err-bar {
  padding: 6px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-block-border);
  background: var(--fss-block-soft);
  color: var(--fss-block-text);
  font-size: 11.5px;
}

.fss-modal-foot {
  flex-shrink: 0;
  display: flex;
  justify-content: flex-end;
  gap: 8px;
  padding: 9px 14px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface);
}

@media (max-width: 520px) {
  .fss-lan-mac {
    display: none;
  }
  .fss-form-label {
    width: 100%;
  }
  .fss-tip-line,
  .fss-tip-line--info,
  .fss-tip-line--warn {
    padding-left: 0;
    margin-left: 0;
  }
  .fss-tip-line--info,
  .fss-tip-line--warn {
    padding: 6px 9px;
  }
}
</style>
