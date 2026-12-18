<script setup>
import { ref, computed, watch } from 'vue';
import {
  PORT_PRESETS,
  createKernelCard,
  createXrayCard,
  isValidIpv4OrCidr,
  isValidMac,
  keyToTarget,
  targetToKey,
} from '../shunt/schema.js';

const props = defineProps({
  open: { type: Boolean, default: false },
  editEngine: { type: String, default: '' }, // '' = new, 'kernel' | 'xray'
  editCard: { type: Object, default: null },
  mainMode: { type: Number, default: 7 },
  lanDevices: { type: Array, default: () => [] },
  nodes: { type: Array, default: () => [] },
  currentNode: { type: Object, default: null },
});

const emit = defineEmits(['close', 'save-kernel', 'save-xray']);

const engine = ref('xray');
const lanSearch = ref('');
const errorMsg = ref('');

const kForm = ref(createKernelCard());
const xForm = ref(createXrayCard());
const xDefaultKey = ref('direct');

const isEdit = computed(() => Boolean(props.editCard));
const canUseXray = computed(() => props.mainMode === 7);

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

const availableKernelModes = computed(() => {
  const list = [
    { value: 0, label: '不通过代理（内核直通）' },
    { value: 1, label: 'GFWList 模式' },
    { value: 2, label: '大陆白名单模式' },
    { value: 3, label: '游戏模式' },
    { value: 5, label: '全局模式' },
    { value: 6, label: '回国模式' },
  ];
  if (props.mainMode === 7) list.push({ value: 7, label: 'Xray 分流模式' });
  return list;
});

watch(
  () => [props.open, props.editCard, props.editEngine, props.mainMode],
  () => {
    if (!props.open) return;
    errorMsg.value = '';
    lanSearch.value = '';
    if (props.editCard && props.editEngine === 'kernel') {
      engine.value = 'kernel';
      kForm.value = JSON.parse(JSON.stringify(props.editCard));
    } else if (props.editCard && props.editEngine === 'xray') {
      engine.value = 'xray';
      xForm.value = JSON.parse(JSON.stringify(props.editCard));
      xDefaultKey.value = targetToKey(xForm.value.default_target);
    } else {
      engine.value = props.editEngine || (props.mainMode === 7 ? 'xray' : 'kernel');
      if (engine.value === 'xray' && props.mainMode !== 7) engine.value = 'kernel';
      kForm.value = createKernelCard();
      xForm.value = createXrayCard();
      xDefaultKey.value = 'direct';
    }
  },
  { immediate: true }
);

function pickLanDevice(dev) {
  if (engine.value === 'kernel') {
    kForm.value.name = dev.name || kForm.value.name;
    kForm.value.ip = dev.ip || '';
    kForm.value.mac = (dev.mac || '').toUpperCase();
  } else {
    xForm.value.name = dev.name || xForm.value.name;
    xForm.value.ip = dev.ip || '';
    xForm.value.mac_hint = (dev.mac || '').toUpperCase();
  }
}

function submit() {
  errorMsg.value = '';
  if (engine.value === 'kernel') {
    const f = { ...kForm.value };
    f.ip = String(f.ip || '').trim();
    f.mac = String(f.mac || '').trim().toUpperCase();
    if ((f.match_mode === 'ip' || f.match_mode === 'ip_mac') && !isValidIpv4OrCidr(f.ip)) {
      errorMsg.value = '请输入有效的 IPv4 地址或 CIDR 网段（如 192.168.3.55）';
      return;
    }
    if ((f.match_mode === 'mac' || f.match_mode === 'ip_mac') && !isValidMac(f.mac)) {
      errorMsg.value = '请输入有效的 MAC 地址（如 AA:BB:CC:DD:EE:FF）';
      return;
    }
    if (f.match_mode === 'mac') f.outbound_policy = 'follow_shunt';
    emit('save-kernel', f);
  } else {
    const f = { ...xForm.value, default_target: keyToTarget(xDefaultKey.value, props.nodes) };
    f.ip = String(f.ip || '').trim();
    if (!isValidIpv4OrCidr(f.ip)) {
      errorMsg.value = 'Xray 精细分流按源 IP 路由，请输入有效的 IPv4 地址或 CIDR 网段';
      return;
    }
    emit('save-xray', f);
  }
}
</script>

<template>
  <div v-if="open" class="fss-modal-mask" @click.self="emit('close')">
    <div class="fss-modal">
      <div class="fss-modal-head">
        <span>{{ isEdit ? '编辑设备分流卡片' : '添加设备分流卡片' }}</span>
        <button type="button" class="fss-icon-btn" @click="emit('close')">×</button>
      </div>

      <div class="fss-modal-body">
        <!-- Engine Selector (shown on new card) -->
        <div v-if="!isEdit" class="fss-engine-grid">
          <button
            type="button"
            class="fss-engine-opt"
            :class="{ active: engine === 'kernel' }"
            @click="engine = 'kernel'"
          >
            <div class="fss-engine-title">🛡️ 内核直控分流 (iptables)</div>
            <div class="fss-engine-desc">置顶优先执行 · 支持 仅IP / IP+MAC / 仅MAC · 适合 IoT、直连放行或单模式主机</div>
          </button>
          <button
            type="button"
            class="fss-engine-opt"
            :class="{ active: engine === 'xray' }"
            :disabled="!canUseXray"
            @click="canUseXray && (engine = 'xray')"
          >
            <div class="fss-engine-title">🔀 Xray 精细分流 (可视化流向)</div>
            <div class="fss-engine-desc">
              {{ canUseXray ? '按 IP 为单台设备定义多条规则→不同节点 + 独立兜底出站（电视 / PC / NAS）' : '仅在 Xray 分流模式（Mode 7）下可用' }}
            </div>
          </button>
        </div>

        <!-- LAN Online Devices Quick Picker -->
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
              <span class="fss-lan-ip fss-mono">{{ d.ip }}</span>
              <span class="fss-lan-mac fss-mono">{{ d.mac }}</span>
            </button>
            <div v-if="!filteredLan.length" class="fss-lan-empty">未找到匹配的在线设备，可在下方手动填写</div>
          </div>
        </div>

        <!-- Kernel Card Form -->
        <template v-if="engine === 'kernel'">
          <div class="fss-form-row">
            <label class="fss-form-label">匹配方式</label>
            <div class="fss-seg">
              <button type="button" class="fss-seg-btn" :class="{ active: kForm.match_mode === 'ip' }" @click="kForm.match_mode = 'ip'">仅 IP</button>
              <button type="button" class="fss-seg-btn" :class="{ active: kForm.match_mode === 'ip_mac' }" @click="kForm.match_mode = 'ip_mac'">IP + MAC</button>
              <button type="button" class="fss-seg-btn" :class="{ active: kForm.match_mode === 'mac' }" @click="kForm.match_mode = 'mac'">仅 MAC</button>
            </div>
          </div>
          <div class="fss-form-row">
            <label class="fss-form-label">设备别名</label>
            <input v-model="kForm.name" class="fss-input fss-flex-1" placeholder="如：小米扫地机器人 / 游戏机" />
          </div>
          <div v-if="kForm.match_mode !== 'mac'" class="fss-form-row">
            <label class="fss-form-label">IP / CIDR</label>
            <input v-model="kForm.ip" class="fss-input fss-flex-1 fss-mono" placeholder="192.168.3.55 或 192.168.3.0/28" />
          </div>
          <div v-if="kForm.match_mode !== 'ip'" class="fss-form-row">
            <label class="fss-form-label">MAC 地址</label>
            <input v-model="kForm.mac" class="fss-input fss-flex-1 fss-mono" placeholder="AA:BB:CC:DD:EE:FF" />
          </div>
          <div class="fss-form-row">
            <label class="fss-form-label">控制模式</label>
            <select v-model.number="kForm.mode" class="fss-select fss-flex-1">
              <option v-for="m in availableKernelModes" :key="m.value" :value="m.value">{{ m.label }}</option>
            </select>
          </div>
          <template v-if="kForm.mode !== 0">
            <div class="fss-form-row">
              <label class="fss-form-label">TCP 端口</label>
              <select v-model="kForm.ports" class="fss-select fss-flex-1">
                <option v-for="p in PORT_PRESETS" :key="p.value" :value="p.value">{{ p.label }}</option>
              </select>
            </div>
            <div class="fss-form-row">
              <label class="fss-form-label">UDP / QUIC</label>
              <label class="fss-kcheck"><input v-model="kForm.udp" type="checkbox" /> <span>放行 UDP 代理</span></label>
              <label class="fss-kcheck"><input v-model="kForm.quic_block" type="checkbox" /> <span>屏蔽 QUIC (UDP 443)</span></label>
            </div>
            <div v-if="mainMode === 7 && kForm.mode === 7" class="fss-form-row">
              <label class="fss-form-label">代理出站</label>
              <div class="fss-seg">
                <button type="button" class="fss-seg-btn" :class="{ active: kForm.outbound_policy !== 'pin_main' }" @click="kForm.outbound_policy = 'follow_shunt'">跟随剩余主机分流</button>
                <button
                  type="button"
                  class="fss-seg-btn"
                  :class="{ active: kForm.outbound_policy === 'pin_main' }"
                  :disabled="kForm.match_mode === 'mac'"
                  :title="kForm.match_mode === 'mac' ? '仅 MAC 匹配不支持 Xray 固定主节点' : ''"
                  @click="kForm.match_mode !== 'mac' && (kForm.outbound_policy = 'pin_main')"
                >固定走主节点</button>
              </div>
            </div>
          </template>
        </template>

        <!-- Xray Card Form -->
        <template v-else>
          <div class="fss-form-row">
            <label class="fss-form-label">设备图标</label>
            <div class="fss-seg">
              <button v-for="ic in [['pc','🖥️ PC'],['tv','📺 电视'],['nas','💾 NAS'],['phone','📱 手机'],['game','🎮 游戏机'],['device','💻 其它']]" :key="ic[0]" type="button" class="fss-seg-btn" :class="{ active: xForm.icon === ic[0] }" @click="xForm.icon = ic[0]">{{ ic[1] }}</button>
            </div>
          </div>
          <div class="fss-form-row">
            <label class="fss-form-label">设备别名</label>
            <input v-model="xForm.name" class="fss-input fss-flex-1" placeholder="如：客厅 Apple TV / 书房主力 PC" />
          </div>
          <div class="fss-form-row">
            <label class="fss-form-label">源 IP/CIDR</label>
            <input v-model="xForm.ip" class="fss-input fss-flex-1 fss-mono" placeholder="192.168.3.22" />
          </div>
          <div class="fss-tip-line">💡 Xray 路由按源 IP 匹配，建议在路由器「DHCP 静态分配」中为该设备固定 IP。</div>
          <div class="fss-form-row">
            <label class="fss-form-label">卡片兜底</label>
            <select v-model="xDefaultKey" class="fss-select fss-flex-1">
              <option value="direct">🟢 直连 (DIRECT)</option>
              <option value="block">🔴 屏蔽 (BLOCK)</option>
              <option value="main">⭐ 当前主节点 ({{ currentNode?.name || '主节点' }})</option>
              <option v-for="n in nodes" :key="n.id" :value="`node:${n.id}`">{{ n.name }} [{{ n.typeName }}]</option>
            </select>
          </div>
        </template>

        <div v-if="errorMsg" class="fss-err-bar">⚠️ {{ errorMsg }}</div>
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
  background: rgba(0, 0, 0, 0.58);
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 12px;
}

.fss-modal {
  width: 100%;
  max-width: 580px;
  max-height: 90vh;
  display: flex;
  flex-direction: column;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border-strong);
  background: var(--fss-bg);
  box-shadow: 0 18px 48px rgba(0, 0, 0, 0.52);
  overflow: hidden;
}

.fss-modal-head {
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
  padding: 12px 14px;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 10px;
}

.fss-engine-grid {
  display: grid;
  grid-template-columns: 1fr 1fr;
  gap: 8px;
}

.fss-engine-opt {
  text-align: left;
  padding: 9px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text);
  cursor: pointer;
  font-family: inherit;
}

.fss-engine-opt.active {
  border-color: var(--fss-accent);
  background: var(--fss-accent-soft);
}

.fss-engine-opt:disabled {
  opacity: 0.45;
  cursor: not-allowed;
}

.fss-engine-title {
  font-size: 12px;
  font-weight: 600;
  margin-bottom: 3px;
}

.fss-engine-desc {
  font-size: 10.5px;
  color: var(--fss-text-3);
  line-height: 1.4;
}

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
}

.fss-lan-search {
  width: 180px;
  height: 23px;
  font-size: 11px;
}

.fss-lan-list {
  max-height: 110px;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
}

.fss-lan-item {
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 5px 9px;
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
  background: var(--fss-accent-soft);
}

.fss-lan-name {
  flex: 1;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.fss-lan-ip {
  font-size: 11px;
  color: var(--fss-accent-text);
}
.fss-lan-mac {
  font-size: 10.5px;
  color: var(--fss-text-3);
}
.fss-lan-empty {
  padding: 10px;
  text-align: center;
  font-size: 11px;
  color: var(--fss-text-3);
}

.fss-form-row {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
}
.fss-form-label {
  width: 68px;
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
  height: 25px;
  padding: 0 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text-2);
  font-family: inherit;
  font-size: 11px;
  cursor: pointer;
}
.fss-seg-btn.active {
  border-color: var(--fss-accent);
  background: var(--fss-accent-soft);
  color: var(--fss-accent-text);
  font-weight: 600;
}
.fss-seg-btn:disabled {
  opacity: 0.4;
  cursor: not-allowed;
}

.fss-kcheck {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 11.5px;
  cursor: pointer;
}

.fss-tip-line {
  padding-left: 78px;
  font-size: 11px;
  color: var(--fss-text-3);
}

.fss-err-bar {
  padding: 6px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-block-border);
  background: var(--fss-block-soft);
  color: var(--fss-block);
  font-size: 11.5px;
}

.fss-modal-foot {
  display: flex;
  justify-content: flex-end;
  gap: 8px;
  padding: 9px 14px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface);
}
</style>
