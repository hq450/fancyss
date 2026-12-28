<script setup>
import { ref, computed } from 'vue';
import FssIcon from './FssIcon.vue';
import {
  MATCH_MODE_LABELS,
  cardDisplayName,
  createMember,
  formatMemberTarget,
  isValidIpv4,
  isValidIpv4OrCidr,
  validateMac,
} from '../shunt/schema.js';

const props = defineProps({
  modelValue: { type: Array, default: () => [] },
  lanDevices: { type: Array, default: () => [] },
  lanDevicesLoading: { type: Boolean, default: false },
  tailscalePeers: { type: Array, default: () => [] },
  tailscalePeersLoaded: { type: Boolean, default: true },
  tailscalePeersLoading: { type: Boolean, default: false },
  otherDevices: { type: Array, default: () => [] },
  proxyIpv6: { type: Boolean, default: false },
  fillHeight: { type: Boolean, default: false },
  minMembers: { type: Number, default: 0 },
});

const emit = defineEmits(['update:modelValue', 'refresh-lan', 'refresh-tailscale', 'min-members-blocked']);

const tab = ref('lan'); // 'lan' | 'tailscale' | 'manual'
const showOffline = ref(false);
const offlineNotice = ref('');
const search = ref('');
const manualMode = ref('ip_mac');
const manualLabel = ref('');
const manualIp = ref('');
const manualMac = ref('');
const manualErr = ref('');

const selectedList = computed(() => (Array.isArray(props.modelValue) ? props.modelValue : []));

function emitMembers(next) {
  emit('update:modelValue', next);
}

const lanOnlineCount = computed(() =>
  (props.lanDevices || []).filter((d) => d.online !== false).length
);

const lanOfflineCount = computed(() =>
  (props.lanDevices || []).filter((d) => d.online === false).length
);

const lanVisiblePoolCount = computed(() =>
  showOffline.value ? (props.lanDevices || []).length : lanOnlineCount.value
);

const filteredLan = computed(() => {
  const q = search.value.trim().toLowerCase();
  return (props.lanDevices || []).filter((d) => {
    const isOnline = d.online !== false;
    if (!showOffline.value && !isOnline) return false;
    if (!q) return true;
    return (
      (d.name || '').toLowerCase().includes(q) ||
      (d.customName || '').toLowerCase().includes(q) ||
      (d.hostname || '').toLowerCase().includes(q) ||
      (d.vendor || '').toLowerCase().includes(q) ||
      (d.ip || '').toLowerCase().includes(q) ||
      (d.mac || '').toLowerCase().includes(q)
    );
  });
});

function lanSubHost(d) {
  const cn = String(d.customName || '').trim();
  const hn = String(d.hostname || '').trim();
  if (cn && hn && cn.toLowerCase() !== hn.toLowerCase()) return hn;
  return '';
}

function lanTooltip(d) {
  const parts = [];
  if (d.customName) parts.push(`备注：${d.customName}`);
  if (d.hostname && d.hostname !== d.customName) parts.push(`主机名：${d.hostname}`);
  if (d.vendor) parts.push(`厂商：${d.vendor}`);
  if (d.ip) parts.push(`IP：${d.ip}`);
  if (d.mac) parts.push(`MAC：${d.mac}`);
  parts.push(d.online === false ? '状态：离线' : '状态：在线');
  return parts.join('\n');
}

const filteredTailscale = computed(() => {
  const q = search.value.trim().toLowerCase();
  if (!q) return props.tailscalePeers;
  return props.tailscalePeers.filter((d) =>
    (d.name || '').toLowerCase().includes(q) ||
    (d.hostName || '').toLowerCase().includes(q) ||
    (d.ip || '').toLowerCase().includes(q) ||
    (d.os || '').toLowerCase().includes(q)
  );
});

function tsSubHost(p) {
  const nm = String(p.name || '').trim();
  const hn = String(p.hostName || '').trim();
  if (!nm || !hn) return '';
  const norm = (s) => s.toLowerCase().replace(/[_-]+/g, '-');
  return norm(nm) !== norm(hn) ? hn : '';
}

function memberMatchesCandidate(m, ip, mac) {
  const cleanIp = String(ip || '').trim();
  const cleanMac = String(mac || '').trim().toUpperCase();
  if (cleanIp && m.match_mode !== 'mac' && m.ip === cleanIp) return true;
  if (cleanMac && m.match_mode !== 'ip' && String(m.mac || '').toUpperCase() === cleanMac) return true;
  return false;
}

function isPicked(ip, mac) {
  return selectedList.value.some((m) => memberMatchesCandidate(m, ip, mac));
}

function findOwnerCard(ip, mac) {
  for (const card of props.otherDevices || []) {
    if ((card.members || []).some((m) => memberMatchesCandidate(m, ip, mac))) {
      return card;
    }
  }
  return null;
}

function toggleLanDevice(dev, ev) {
  const ip = String(dev.ip || '').trim();
  const mac = String(dev.mac || '').trim().toUpperCase();
  const idx = selectedList.value.findIndex((m) => memberMatchesCandidate(m, ip, mac));
  if (idx >= 0) {
    if (props.minMembers > 0 && selectedList.value.length <= props.minMembers) {
      if (ev?.target) ev.target.checked = true;
      emit('min-members-blocked');
      return;
    }
    const next = [...selectedList.value];
    next.splice(idx, 1);
    emitMembers(next);
    return;
  }
  const isOffline = dev.online === false;
  const hasIp = isValidIpv4(ip);
  const hasMac = validateMac(mac).ok;
  // Offline devices without a bound static IP have no reliable active IP; default to MAC-only matching.
  const forceMacOnly = isOffline && hasMac && (!hasIp || !dev.isStatic);
  const match_mode = forceMacOnly ? 'mac' : (hasIp && hasMac ? 'ip_mac' : hasMac ? 'mac' : 'ip');
  const dispName = dev.name || dev.hostname || ip || mac;
  if (isOffline && match_mode === 'mac') {
    offlineNotice.value = `已选离线设备「${dispName}」：离线设备当前没有可用 IP，因此暂时自动使用「仅 MAC」匹配（设备上线后自动生效，不受 DHCP 换 IP 影响）。`;
  } else {
    offlineNotice.value = '';
  }
  emitMembers([
    ...selectedList.value,
    createMember({
      label: dispName,
      enabled: true,
      match_mode,
      ip: match_mode === 'mac' ? '' : ip,
      mac: match_mode === 'ip' ? '' : mac,
      mac_hint: hasMac ? mac : '',
      ipv6_mode: match_mode === 'ip' ? 'skip' : 'mac',
    }),
  ]);
}

function toggleTailscalePeer(peer, ev) {
  const ip = String(peer.ip || '').trim();
  const idx = selectedList.value.findIndex((m) => m.match_mode !== 'mac' && m.ip === ip);
  if (idx >= 0) {
    if (props.minMembers > 0 && selectedList.value.length <= props.minMembers) {
      if (ev?.target) ev.target.checked = true;
      emit('min-members-blocked');
      return;
    }
    const next = [...selectedList.value];
    next.splice(idx, 1);
    emitMembers(next);
    return;
  }
  emitMembers([
    ...selectedList.value,
    createMember({
      label: peer.name ? `${peer.name} (Tailscale)` : ip,
      enabled: true,
      match_mode: 'ip',
      ip,
      mac: '',
      ipv6_mode: 'skip',
    }),
  ]);
}

function addManualMember() {
  manualErr.value = '';
  const mm = manualMode.value;
  const ip = manualIp.value.trim();
  const mac = manualMac.value.trim().toUpperCase();
  if (mm === 'ip' && !isValidIpv4OrCidr(ip)) {
    manualErr.value = '请输入有效的 IPv4 地址或 CIDR 网段（如 192.168.3.22 或 100.70.172.84）';
    return;
  }
  if (mm === 'ip_mac') {
    if (!isValidIpv4(ip)) {
      manualErr.value = 'IP + MAC 联合匹配需要单个 IPv4 地址（不能包含 /CIDR）';
      return;
    }
    const mv = validateMac(mac);
    if (!mv.ok) {
      manualErr.value = mv.reason;
      return;
    }
  }
  if (mm === 'mac') {
    const mv = validateMac(mac);
    if (!mv.ok) {
      manualErr.value = mv.reason;
      return;
    }
  }
  if (isPicked(mm === 'mac' ? '' : ip, mm === 'ip' ? '' : mac)) {
    manualErr.value = '该设备地址已在下方的已选列表中';
    return;
  }
  emitMembers([
    ...selectedList.value,
    createMember({
      label: manualLabel.value.trim() || (mm === 'mac' ? mac : ip),
      enabled: true,
      match_mode: mm,
      ip: mm === 'mac' ? '' : ip,
      mac: mm === 'ip' ? '' : mac,
      mac_hint: mm !== 'ip' ? mac : '',
      ipv6_mode: mm === 'ip' ? 'skip' : 'mac',
    }),
  ]);
  manualLabel.value = '';
  manualIp.value = '';
  manualMac.value = '';
}

function canSwitchMemberMode(m, targetMode) {
  if (targetMode === 'ip') return Boolean(m.ip && isValidIpv4OrCidr(m.ip));
  if (targetMode === 'mac') return Boolean((m.mac || m.mac_hint) && validateMac(m.mac || m.mac_hint).ok);
  return Boolean(m.ip && isValidIpv4(m.ip) && (m.mac || m.mac_hint) && validateMac(m.mac || m.mac_hint).ok);
}

function updateMemberMode(idx, targetMode) {
  const m = selectedList.value[idx];
  if (!m || m.match_mode === targetMode) return;
  const macVal = m.mac || m.mac_hint || '';
  if (!canSwitchMemberMode(m, targetMode)) return;
  const next = [...selectedList.value];
  next[idx] = createMember({
    ...m,
    match_mode: targetMode,
    ip: targetMode === 'mac' ? '' : m.ip,
    mac: targetMode === 'ip' ? '' : macVal,
    mac_hint: macVal || m.mac_hint || '',
    ipv6_mode: targetMode === 'ip' ? 'skip' : 'mac',
  });
  emitMembers(next);
}

function updateMemberLabel(idx, label) {
  const next = [...selectedList.value];
  next[idx] = { ...next[idx], label };
  emitMembers(next);
}

function toggleMemberEnabled(idx) {
  const next = [...selectedList.value];
  next[idx] = { ...next[idx], enabled: next[idx].enabled === false };
  emitMembers(next);
}

function removeMember(idx) {
  if (props.minMembers > 0 && selectedList.value.length <= props.minMembers) {
    emit('min-members-blocked');
    return;
  }
  const next = [...selectedList.value];
  next.splice(idx, 1);
  emitMembers(next);
}
</script>

<template>
  <div class="fss-pool" :class="{ 'is-fill': fillHeight }">
    <!-- Source Tabs -->
    <div class="fss-pool-tabs" role="tablist">
      <button
        type="button"
        role="tab"
        class="fss-pool-tab"
        :class="{ 'is-active': tab === 'lan' }"
        :aria-selected="tab === 'lan'"
        @click="tab = 'lan'; search = ''"
      >
        局域网设备 <span class="fss-pool-cnt">{{ lanVisiblePoolCount }}</span>
      </button>
      <button
        type="button"
        role="tab"
        class="fss-pool-tab"
        :class="{ 'is-active': tab === 'tailscale' }"
        :aria-selected="tab === 'tailscale'"
        @click="tab = 'tailscale'; search = ''"
      >
        Tailscale 节点
        <span v-if="tailscalePeersLoaded" class="fss-pool-cnt">{{ tailscalePeers.length }}</span>
      </button>
      <button
        type="button"
        role="tab"
        class="fss-pool-tab"
        :class="{ 'is-active': tab === 'manual' }"
        :aria-selected="tab === 'manual'"
        @click="tab = 'manual'; manualErr = ''"
      >
        手动输入
      </button>
    </div>

    <!-- LAN Tab -->
    <div v-if="tab === 'lan'" class="fss-pool-pane">
      <div class="fss-pool-search-row">
        <input
          v-model="search"
          class="fss-input fss-pool-search"
          placeholder="搜索设备备注 / 主机名 / IP / MAC..."
          autocomplete="off"
          data-1p-ignore="true"
          data-lpignore="true"
          data-bwignore="true"
        />
        <label class="fss-lan-off-toggle" title="默认仅显示在线设备；勾选后同时显示离线设备">
          <input v-model="showOffline" type="checkbox" />
          <span>显示离线</span>
          <span v-if="lanOfflineCount > 0" class="fss-lan-off-cnt">({{ lanOfflineCount }})</span>
        </label>
        <button
          type="button"
          class="fss-btn fss-btn--xs fss-pool-refresh-btn"
          :disabled="lanDevicesLoading"
          title="强制重新扫描路由器局域网设备（含自定义备注、DHCP 租约、静态绑定与离线历史）"
          @click="emit('refresh-lan')"
        >
          <FssIcon name="refresh" size="xs" :class="{ 'is-spin': lanDevicesLoading }" />
          <span>{{ lanDevicesLoading ? '刷新中...' : '刷新' }}</span>
        </button>
      </div>
      <div class="fss-pool-list">
        <label
          v-for="d in filteredLan"
          :key="(d.mac || '') + '|' + (d.ip || '')"
          class="fss-pool-row"
          :class="{ 'is-picked': isPicked(d.ip, d.mac), 'is-offline': d.online === false }"
          :title="lanTooltip(d)"
        >
          <input
            type="checkbox"
            :checked="isPicked(d.ip, d.mac)"
            @change="toggleLanDevice(d, $event)"
          />
          <span class="fss-ts-dot" :class="{ online: d.online !== false }" :title="d.online === false ? '离线' : '在线'" />
          <span class="fss-pool-name">
            <span class="fss-pool-name-main">{{ d.name || d.hostname || d.ip || '未知设备' }}</span>
            <span v-if="lanSubHost(d)" class="fss-pool-subhost">({{ lanSubHost(d) }})</span>
          </span>
          <span v-if="d.isStatic" class="fss-pool-tag is-static">静态</span>
          <span v-if="d.online === false" class="fss-pool-tag is-off">离线</span>
          <span v-if="findOwnerCard(d.ip, d.mac)" class="fss-pool-owner" :title="'已存在于策略：' + cardDisplayName(findOwnerCard(d.ip, d.mac))">
            已在 {{ cardDisplayName(findOwnerCard(d.ip, d.mac)) }}
          </span>
          <span v-if="d.ip && (d.online !== false || d.isStatic)" class="fss-pool-ip fss-mono">{{ d.ip }}</span>
          <span v-else class="fss-pool-noip">仅 MAC</span>
          <span class="fss-pool-mac fss-mono">{{ d.mac }}</span>
        </label>
        <div v-if="!filteredLan.length" class="fss-pool-empty">
          {{ lanDevicesLoading && !lanDevices.length
            ? '正在扫描局域网设备列表...'
            : (!showOffline && lanOfflineCount > 0
              ? `未找到匹配的在线设备（另有 ${lanOfflineCount} 台离线设备，可勾选右上角「显示离线」查看）`
              : (lanDevices.length ? '未找到匹配的局域网设备，可清空搜索词或切至「手动输入」' : '未发现局域网设备，可点击「刷新」或切至「手动输入」添加 IP / CIDR / MAC')) }}
        </div>
      </div>
      <div v-if="offlineNotice" class="fss-pool-offline-tip" role="status">
        <FssIcon name="info" size="xs" class="fss-pool-offline-tip-ico" />
        <span class="fss-pool-offline-tip-txt">{{ offlineNotice }}</span>
        <button type="button" class="fss-pool-offline-tip-close" aria-label="关闭提示" @click="offlineNotice = ''">×</button>
      </div>
    </div>

    <!-- Tailscale Tab -->
    <div v-else-if="tab === 'tailscale'" class="fss-pool-pane">
      <div class="fss-pool-search-row">
        <input
          v-model="search"
          class="fss-input fss-pool-search"
          placeholder="搜索 Tailscale 设备名 / 100.x IP..."
          autocomplete="off"
          data-1p-ignore="true"
          data-lpignore="true"
          data-bwignore="true"
        />
        <button
          type="button"
          class="fss-btn fss-btn--xs fss-pool-refresh-btn"
          :disabled="tailscalePeersLoading"
          title="强制重新拉取最新 Tailscale 节点列表（跳过 1 小时缓存）"
          @click="emit('refresh-tailscale')"
        >
          <FssIcon name="refresh" size="xs" :class="{ 'is-spin': tailscalePeersLoading }" />
          <span>{{ tailscalePeersLoading ? '刷新中...' : '强制刷新' }}</span>
        </button>
      </div>
      <div class="fss-pool-list">
        <label
          v-for="p in filteredTailscale"
          :key="p.ip"
          class="fss-pool-row"
          :class="{ 'is-picked': isPicked(p.ip, '') }"
        >
          <input
            type="checkbox"
            :checked="isPicked(p.ip, '')"
            @change="toggleTailscalePeer(p, $event)"
          />
          <span class="fss-ts-dot" :class="{ online: p.online }" :title="p.online ? '在线' : '离线'" />
          <span class="fss-pool-name" :title="tsSubHost(p) ? `${p.name}（原主机名：${p.hostName}）` : (p.name || p.ip)">
            <span class="fss-pool-name-main">{{ p.name || p.ip }}</span>
            <span v-if="tsSubHost(p)" class="fss-pool-subhost">({{ tsSubHost(p) }})</span>
          </span>
          <span v-if="p.os" class="fss-pool-os">{{ p.os }}</span>
          <span v-if="findOwnerCard(p.ip, '')" class="fss-pool-owner">
            已在 {{ cardDisplayName(findOwnerCard(p.ip, '')) }}
          </span>
          <span class="fss-pool-ip fss-mono">{{ p.ip }}</span>
        </label>
        <div v-if="!filteredTailscale.length" class="fss-pool-empty">
          {{ tailscalePeersLoading && !tailscalePeers.length
            ? '正在获取 Tailscale 节点列表...'
            : (tailscalePeers.length ? '无匹配的 Tailscale 设备' : '未检测到运行中的 Tailscale 节点，可在「手动输入」中直接填写 100.x.x.x 地址') }}
        </div>
      </div>
    </div>

    <!-- Manual Entry Tab -->
    <div v-else class="fss-pool-pane fss-pool-manual">
      <div class="fss-manual-modes">
        <button type="button" class="fss-seg-btn" :class="{ 'is-active': manualMode === 'ip_mac' }" @click="manualMode = 'ip_mac'; manualErr = ''">IP + MAC</button>
        <button type="button" class="fss-seg-btn" :class="{ 'is-active': manualMode === 'mac' }" @click="manualMode = 'mac'; manualErr = ''">仅 MAC</button>
        <button type="button" class="fss-seg-btn" :class="{ 'is-active': manualMode === 'ip' }" @click="manualMode = 'ip'; manualErr = ''">IPv4 / CIDR</button>
      </div>
      <div class="fss-manual-grid">
        <input
          v-model="manualLabel"
          class="fss-input"
          placeholder="设备备注（可选，如：手机 Tailscale）"
          autocomplete="off"
          data-1p-ignore="true"
          data-lpignore="true"
          data-bwignore="true"
        />
        <input
          v-if="manualMode !== 'mac'"
          v-model="manualIp"
          class="fss-input fss-mono"
          :placeholder="manualMode === 'ip_mac' ? '单 IPv4，如 192.168.7.131' : 'IPv4 或 CIDR，如 100.70.172.84'"
          autocomplete="off"
          data-1p-ignore="true"
          data-lpignore="true"
          data-bwignore="true"
          @keydown.enter.prevent="addManualMember"
        />
        <input
          v-if="manualMode !== 'ip'"
          v-model="manualMac"
          class="fss-input fss-mono"
          placeholder="MAC 地址，如 AA:BB:CC:DD:EE:FF"
          autocomplete="off"
          data-1p-ignore="true"
          data-lpignore="true"
          data-bwignore="true"
          @keydown.enter.prevent="addManualMember"
        />
        <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="addManualMember">+ 加入列表</button>
      </div>
      <div v-if="manualErr" class="fss-manual-err">{{ manualErr }}</div>
      <div class="fss-manual-tip">
        <template v-if="manualMode === 'ip'">仅 IPv4 / CIDR 模式适用于固定 IP、网段或 Tailscale（100.64.0.0/10）客户端。</template>
        <template v-else-if="manualMode === 'mac'">仅 MAC 模式自动覆盖该终端的 IPv4 与 IPv6 流量，不受 DHCP 换 IP 影响。</template>
        <template v-else>IP + MAC 联合匹配：IPv4 同时校验 IP 和 MAC，开启 IPv6 代理时按 MAC 自动接管 IPv6。</template>
      </div>
    </div>

    <!-- Selected Members Roster -->
    <div class="fss-selected-box">
      <div class="fss-selected-head">
        <span>已选适用设备（<strong>{{ selectedList.length }}</strong> 台）</span>
        <span v-if="!selectedList.length" class="fss-selected-standby">
          {{ minMembers > 0 ? `至少保留 ${minMembers} 台设备` : '请至少选择 1 台设备' }}
        </span>
      </div>
      <div v-if="selectedList.length" class="fss-selected-list">
        <div
          v-for="(m, idx) in selectedList"
          :key="m.id"
          class="fss-sel-item"
          :class="{ 'is-disabled': m.enabled === false }"
        >
          <div class="fss-sel-top">
            <input
              class="fss-sel-label"
              :value="m.label"
              placeholder="备注名"
              aria-label="成员备注名"
              autocomplete="off"
              data-1p-ignore="true"
              data-lpignore="true"
              data-bwignore="true"
              @input="updateMemberLabel(idx, $event.target.value)"
            />
            <span class="fss-sel-target fss-mono">{{ formatMemberTarget(m) }}</span>
            <div class="fss-sel-modes" role="group" aria-label="匹配方式">
              <button
                v-for="mm in ['ip_mac', 'mac', 'ip']"
                :key="mm"
                type="button"
                class="fss-mini-mode"
                :class="{ 'is-active': m.match_mode === mm }"
                :disabled="m.match_mode !== mm && !canSwitchMemberMode(m, mm)"
                :title="MATCH_MODE_LABELS[mm]"
                @click="updateMemberMode(idx, mm)"
              >{{ mm === 'ip_mac' ? 'IP+MAC' : mm === 'mac' ? 'MAC' : 'IP' }}</button>
            </div>
            <button
              type="button"
              class="fss-icon-btn"
              :title="m.enabled === false ? '启用此设备' : '暂停此设备'"
              @click="toggleMemberEnabled(idx)"
            >{{ m.enabled === false ? '▶' : '⏸' }}</button>
            <button
              type="button"
              class="fss-icon-btn fss-icon-btn--danger"
              title="移出策略"
              @click="removeMember(idx)"
            >×</button>
          </div>
          <div v-if="m.match_mode === 'ip_mac' && m.mac" class="fss-sel-sub fss-mono">
            MAC: {{ m.mac }}{{ proxyIpv6 ? (m.ipv6_mode === 'mac' ? ' · IPv4+IPv6' : ' · 仅 IPv4') : '' }}
          </div>
        </div>
      </div>
    </div>
  </div>
</template>

<style scoped>
.fss-pool {
  display: flex;
  flex-direction: column;
  gap: 8px;
}
.fss-pool.is-fill {
  flex: 1 1 0%;
  min-height: 260px;
}
.fss-pool-tabs {
  flex: none;
  display: flex;
  gap: 4px;
  border-bottom: 1px solid var(--fss-border);
  padding-bottom: 6px;
  flex-wrap: wrap;
}
.fss-pool-tab {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  height: 27px;
  padding: 0 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text-2);
  font-family: inherit;
  font-size: 11.5px;
  cursor: pointer;
}
.fss-pool-tab.is-active {
  border-color: var(--fss-brand);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
}
.fss-pool-cnt {
  padding: 0 5px;
  border-radius: var(--fss-radius-pill);
  background: rgba(255, 255, 255, 0.08);
  font-size: 10px;
}

.fss-pool-pane {
  display: flex;
  flex-direction: column;
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  overflow: hidden;
}
.fss-pool.is-fill .fss-pool-pane {
  flex: 1 1 0%;
  min-height: 150px;
}
.fss-pool-search-row {
  flex: none;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 6px 9px;
  border-bottom: 1px solid var(--fss-border);
  flex-wrap: wrap;
}
.fss-pool-search {
  flex: 1;
  min-width: 150px;
  height: 25px;
  font-size: 11.5px;
}
.fss-pool-hint {
  font-size: 10.5px;
  color: var(--fss-text-3);
}
.fss-pool-list {
  max-height: 240px;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
}
.fss-pool.is-fill .fss-pool-list {
  flex: 1 1 0%;
  min-height: 0;
  max-height: none;
}
.fss-pool-row {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  gap: 7px;
  padding: 6px 9px;
  border-bottom: 1px solid rgba(255, 255, 255, 0.04);
  font-size: 11.5px;
  color: var(--fss-text);
  cursor: pointer;
}
.fss-pool-row:hover {
  background: var(--fss-brand-soft);
}
.fss-pool-row.is-picked {
  background: rgba(56, 189, 248, 0.09);
}
.fss-pool-row.is-offline {
  color: var(--fss-text-3);
}
.fss-pool-row.is-offline .fss-pool-ip {
  color: var(--fss-text-3);
}
.fss-lan-off-toggle {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 11.5px;
  color: var(--fss-text-2);
  cursor: pointer;
  user-select: none;
  white-space: nowrap;
  flex: none;
  padding: 0 4px;
}
.fss-lan-off-toggle input {
  margin: 0;
  cursor: pointer;
}
.fss-lan-off-cnt {
  font-size: 10.5px;
  color: var(--fss-text-3);
}
.fss-pool-name {
  flex: 1;
  min-width: 0;
  display: inline-flex;
  align-items: center;
  gap: 4px;
  overflow: hidden;
  white-space: nowrap;
}
.fss-pool-name-main {
  overflow: hidden;
  text-overflow: ellipsis;
}
.fss-pool-subhost {
  font-size: 10.5px;
  color: var(--fss-text-3);
  overflow: hidden;
  text-overflow: ellipsis;
  flex-shrink: 2;
}
.fss-pool-tag {
  font-size: 10px;
  padding: 0 5px;
  border-radius: 3px;
  flex: none;
}
.fss-pool-tag.is-static {
  background: rgba(56, 189, 248, 0.12);
  color: var(--fss-proxy-text);
}
.fss-pool-tag.is-off {
  background: rgba(148, 163, 184, 0.14);
  border: 1px solid rgba(148, 163, 184, 0.25);
  color: var(--fss-text-3);
}
.fss-pool-noip {
  font-size: 10px;
  color: var(--fss-text-3);
  font-style: italic;
  flex: none;
}
.fss-pool-offline-tip {
  display: flex;
  align-items: flex-start;
  gap: 6px;
  padding: 6px 9px;
  border-top: 1px solid var(--fss-border);
  background: color-mix(in srgb, var(--fss-warn) 9%, var(--fss-surface-2));
  color: var(--fss-text-2);
  font-size: 11px;
  line-height: 1.45;
}
.fss-pool-offline-tip-ico {
  flex: none;
  margin-top: 2px;
  color: var(--fss-warn);
}
.fss-pool-offline-tip-txt {
  flex: 1;
}
.fss-pool-offline-tip-close {
  flex: none;
  border: none;
  background: transparent;
  color: var(--fss-text-3);
  cursor: pointer;
  font-size: 13px;
  line-height: 1;
  padding: 0 2px;
}
.fss-pool-offline-tip-close:hover {
  color: var(--fss-text);
}
.fss-ts-dot {
  width: 7px;
  height: 7px;
  border-radius: 50%;
  background: var(--fss-text-3);
  flex: none;
}
.fss-ts-dot.online {
  background: var(--fss-direct);
}
.fss-pool-os {
  font-size: 10px;
  padding: 0 5px;
  border-radius: 3px;
  background: rgba(255, 255, 255, 0.07);
  color: var(--fss-text-2);
  flex: none;
}
.fss-pool-owner {
  font-size: 10px;
  padding: 0 5px;
  border-radius: 3px;
  background: var(--fss-warn-soft);
  border: 1px solid var(--fss-warn-border);
  color: var(--fss-warn-text);
  flex: none;
  max-width: 110px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.fss-pool-ip {
  font-size: 11px;
  color: var(--fss-proxy-text);
  flex: none;
}
.fss-pool-mac {
  font-size: 10px;
  color: var(--fss-text-3);
  flex: none;
}
.fss-pool-empty {
  padding: 14px 10px;
  text-align: center;
  font-size: 11px;
  color: var(--fss-text-3);
}
.fss-pool-refresh-btn {
  flex: none;
  display: inline-flex;
  align-items: center;
  gap: 4px;
}
.fss-pool-refresh-btn :deep(.is-spin) {
  animation: fssPoolSpin 0.9s linear infinite;
}
@keyframes fssPoolSpin {
  from { transform: rotate(0deg); }
  to { transform: rotate(360deg); }
}

.fss-pool-manual {
  flex: none;
  padding: 9px;
  display: flex;
  flex-direction: column;
  gap: 8px;
}
.fss-manual-modes {
  display: flex;
  gap: 4px;
  flex-wrap: wrap;
}
.fss-seg-btn {
  height: 25px;
  padding: 0 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  color: var(--fss-text-2);
  font-family: inherit;
  font-size: 11px;
  cursor: pointer;
}
.fss-seg-btn.is-active {
  border-color: var(--fss-brand);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
}
.fss-manual-grid {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
  align-items: center;
}
.fss-manual-grid .fss-input {
  flex: 1 1 140px;
  min-width: 120px;
  height: 27px;
  font-size: 11.5px;
}
.fss-manual-err {
  font-size: 11px;
  color: var(--fss-block-text);
}
.fss-manual-tip {
  font-size: 10.5px;
  color: var(--fss-text-3);
  line-height: 1.45;
}

.fss-selected-box {
  flex: none;
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface);
  padding: 7px 9px;
  display: flex;
  flex-direction: column;
  gap: 6px;
}
.fss-selected-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  font-size: 11.5px;
  color: var(--fss-text-2);
  flex-wrap: wrap;
}
.fss-selected-standby {
  font-size: 10.5px;
  color: var(--fss-text-3);
}
.fss-selected-list {
  display: flex;
  flex-direction: column;
  gap: 5px;
  max-height: 136px;
  overflow-y: auto;
}
.fss-pool.is-fill .fss-selected-list {
  max-height: 172px;
}
.fss-sel-item {
  padding: 5px 7px;
  border-radius: 5px;
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  display: flex;
  flex-direction: column;
  gap: 3px;
}
.fss-sel-item.is-disabled {
  opacity: 0.55;
  border-style: dashed;
}
.fss-sel-top {
  display: flex;
  align-items: center;
  gap: 6px;
  flex-wrap: wrap;
}
.fss-sel-label {
  flex: 1 1 110px;
  min-width: 90px;
  height: 23px;
  padding: 0 6px;
  border-radius: 4px;
  border: 1px solid transparent;
  background: transparent;
  color: var(--fss-text);
  font-family: inherit;
  font-size: 11.5px;
  font-weight: 500;
}
.fss-sel-label:hover,
.fss-sel-label:focus {
  border-color: var(--fss-border);
  background: var(--fss-surface);
  outline: none;
}
.fss-sel-target {
  font-size: 11px;
  color: var(--fss-proxy-text);
  flex: none;
}
.fss-sel-modes {
  display: inline-flex;
  gap: 2px;
  flex: none;
}
.fss-mini-mode {
  height: 20px;
  padding: 0 5px;
  border-radius: 3px;
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  color: var(--fss-text-3);
  font-family: inherit;
  font-size: 9.5px;
  cursor: pointer;
}
.fss-mini-mode.is-active {
  border-color: var(--fss-brand);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
}
.fss-mini-mode:disabled {
  opacity: 0.32;
  cursor: not-allowed;
}
.fss-sel-sub {
  font-size: 10px;
  color: var(--fss-text-3);
  padding-left: 6px;
}

@media (max-width: 520px) {
  .fss-pool-mac {
    display: none;
  }
}
</style>
