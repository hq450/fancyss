<script setup>
import { computed, onBeforeUnmount, onMounted, provide, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import HintLabel from './HintLabel.vue';
import SmartDnsCustomModal from './SmartDnsCustomModal.vue';
import DnsTestModal from './DnsTestModal.vue';
import { useShuntStore } from '../shared/useShuntStore.js';
import {
  DIG_DOMAIN_GROUPS,
  DNS_PLAN_OPTIONS,
  DNS_STRATEGY_OPTIONS,
  DNS_TEST_ACTIONS,
  SMARTDNS_GROUP_LIMIT,
  SMARTDNS_PROTO_LIST,
  SMARTDNS_PROTO_META,
  WAN_DNS_SLOTS,
  buildSmartDnsPayload,
  formatCacheSummary,
  formatSmartDnsChipLabel,
  formatSmartDnsChipTip,
  formatSmartDnsDisplayAddr,
  normalizeSmartDnsItem,
} from '../shunt/pages-utils.js';

const props = defineProps({
  bridge: { type: Object, default: null },
  productionGuard: { type: Boolean, default: false },
});

const store = useShuntStore(props.bridge, props.productionGuard);
const { skin, openHintModal, openDnsCacheModal, pagesRefreshTick } = store;
provide('fssSkin', skin);
provide('fssOpenHint', openHintModal);

const pagesHost = computed(() => props.bridge?.pagesHost || null);

const enabled = ref(false);
const ipv6ServiceEnabled = ref(false);
const dnsPlan = ref('1');
const chngStrategy = ref('3');
const smrtStrategy = ref('3');
const chinaSlots = ref([]);
const trustSlots = ref([]);
const ipv6DropDirect = ref(false);
const ipv6DropProxy = ref(true);
const blockResov = ref(false);
const dnsServerx = ref(false);
const dnsHijack = ref(true);
const digOpt = ref('www.google.com');
const digUsr = ref('');
const customDnsmasq = ref('');
const wanDns = ref({});
const chinaDnsData = ref({});
const trustDnsData = ref({});
const smrtChnSelected = ref([]);
const smrtGfwSelected = ref([]);
const smrtCustomChn = ref([]);
const smrtCustomGfw = ref([]);
const chngCacheCfg = ref(null);
const chngNocache = ref('');
const smrtCacheCfg = ref(null);
const smrtNocache = ref('');
const airportConflicts = ref(null);

const dirty = ref(false);
const applying = ref(false);
const restartingDnsmasq = ref(false);
const statusNotice = ref({ tone: '', text: '' });
let baselineJson = '';
let noticeTimer = null;

// SmartDNS inline picker state
const openPickerGroup = ref(''); // '' | 'chn' | 'gfw'
const pickerSearch = ref('');
const pickerProto = ref('all');

// SmartDNS Custom modal
const customModalOpen = ref(false);
const customModalGroup = ref('chn');

// DNS Test modal
const dnsTestModal = ref({ open: false, title: '', notes: [], output: '', running: false, canDownload: false });
let activeTestHandle = null;

function flashNotice(tone, text) {
  if (noticeTimer) clearTimeout(noticeTimer);
  statusNotice.value = { tone, text };
  if (text) {
    noticeTimer = setTimeout(() => { statusNotice.value = { tone: '', text: '' }; }, 3800);
  }
}

function captureSnapshotPayload() {
  return {
    dnsPlan: dnsPlan.value,
    chngStrategy: chngStrategy.value,
    smrtStrategy: smrtStrategy.value,
    chinaSlots: chinaSlots.value.map((s) => ({ ...s })),
    trustSlots: trustSlots.value.map((s) => ({ ...s })),
    ipv6DropDirect: ipv6DropDirect.value,
    ipv6DropProxy: ipv6DropProxy.value,
    blockResov: blockResov.value,
    dnsServerx: dnsServerx.value,
    dnsHijack: dnsHijack.value,
    digOpt: digOpt.value,
    digUsr: digUsr.value,
    customDnsmasq: customDnsmasq.value,
    smrtChnSelected: smrtChnSelected.value.map((x) => ({ ...x })),
    smrtGfwSelected: smrtGfwSelected.value.map((x) => ({ ...x })),
    smrtCustomChn: smrtCustomChn.value.map((x) => ({ ...x })),
    smrtCustomGfw: smrtCustomGfw.value.map((x) => ({ ...x })),
  };
}

function recomputeDirty() {
  dirty.value = JSON.stringify(captureSnapshotPayload()) !== baselineJson;
}

function hydrateFromHost(force = false) {
  const snap = pagesHost.value?.getDnsSnapshot?.();
  if (!snap) return;
  enabled.value = Boolean(snap.enabled);
  ipv6ServiceEnabled.value = Boolean(snap.ipv6ServiceEnabled);
  wanDns.value = { ...(snap.wanDns || {}) };
  chinaDnsData.value = snap.chinaDnsData || {};
  trustDnsData.value = snap.trustDnsData || {};
  chngCacheCfg.value = snap.chngCacheCfg || null;
  chngNocache.value = String(snap.chngNocache ?? '');
  smrtCacheCfg.value = snap.smrtCacheCfg || null;
  smrtNocache.value = String(snap.smrtNocache ?? '');
  airportConflicts.value = snap.airportConflicts || null;

  if (!force && dirty.value) return;

  dnsPlan.value = String(snap.dnsPlan || '1');
  chngStrategy.value = String(snap.chngStrategy || '3');
  smrtStrategy.value = String(snap.smrtStrategy || '3');
  chinaSlots.value = (snap.chinaSlots || []).map((s) => ({ ...s }));
  trustSlots.value = (snap.trustSlots || []).map((s) => ({ ...s }));
  ipv6DropDirect.value = Boolean(snap.ipv6DropDirect);
  ipv6DropProxy.value = Boolean(snap.ipv6DropProxy);
  blockResov.value = Boolean(snap.blockResov);
  dnsServerx.value = Boolean(snap.dnsServerx);
  dnsHijack.value = Boolean(snap.dnsHijack);
  digOpt.value = String(snap.digOpt || 'www.google.com');
  digUsr.value = String(snap.digUsr || '');
  customDnsmasq.value = String(snap.customDnsmasq || '');
  smrtChnSelected.value = (snap.smrtChnSelected || []).map((x) => ({ ...x }));
  smrtGfwSelected.value = (snap.smrtGfwSelected || []).map((x) => ({ ...x }));
  smrtCustomChn.value = (snap.smrtCustomChn || []).map((x) => ({ ...x }));
  smrtCustomGfw.value = (snap.smrtCustomGfw || []).map((x) => ({ ...x }));

  baselineJson = JSON.stringify(captureSnapshotPayload());
  dirty.value = false;
}

let detachStore = null;
onMounted(async () => {
  detachStore = store.attach();
  hydrateFromHost(true);
  if (pagesHost.value?.refreshWanDns) {
    try {
      const freshWan = await pagesHost.value.refreshWanDns();
      if (freshWan && typeof freshWan === 'object') wanDns.value = { ...freshWan };
    } catch { /* ignore */ }
  }
});

onBeforeUnmount(() => {
  if (detachStore) detachStore();
  if (activeTestHandle?.cancel) activeTestHandle.cancel();
  if (noticeTimer) clearTimeout(noticeTimer);
});

watch(pagesRefreshTick, () => {
  hydrateFromHost(false);
});

// Sync skin when preview updates
watch(() => props.bridge?.getSkin?.(), () => {
  if (props.bridge?.getSkin) skin.value = props.bridge.getSkin();
});

const chngCacheSummary = computed(() => formatCacheSummary('chinadns', chngCacheCfg.value, chngNocache.value));
const smrtCacheSummary = computed(() => formatCacheSummary('smartdns', smrtCacheCfg.value, smrtNocache.value));

// ---------- ChinaDNS-NG Preset Options Builder ----------
const protocolMatch = {
  udp: (t) => t === 1 || t === 3,
  tcp: (t) => t === 2 || t === 3,
  dot: (t) => t === 4,
};

function buildChinaDnsOptGroups(isChina, proto, currentValue) {
  const groups = [];
  if (isChina && proto === 'udp') {
    const ispOpts = [];
    for (const s of WAN_DNS_SLOTS) {
      const val = `isp_udp_${s.slot}`;
      const addr = wanDns.value[s.slot] || '';
      if (!addr && val !== currentValue) continue;
      ispOpts.push({ value: val, label: addr ? `${s.label} (${addr})` : '自动 DNS（当前设置）' });
    }
    if (ispOpts.length) groups.push({ label: '运营商 WAN DNS', options: ispOpts });
  }
  const source = isChina ? chinaDnsData.value : trustDnsData.value;
  for (const [provider, servers] of Object.entries(source || {})) {
    const opts = [];
    for (const srv of servers || []) {
      if (!protocolMatch[proto]?.(srv.type)) continue;
      if (!ipv6ServiceEnabled.value && srv.net === 'ipv6') continue;
      const desc = [srv.addr, srv.description].filter(Boolean).join(' - ');
      opts.push({ value: srv.addr, label: desc });
    }
    if (opts.length) groups.push({ label: provider, options: opts });
  }
  groups.push({ label: '自定义 DNS', options: [{ value: '99', label: '自定义 DNS' }] });
  // Preserve older saved literal DNS addresses (e.g. previous ISP IP) so the select never displays blank
  if (currentValue) {
    const exists = groups.some((g) => g.options.some((o) => o.value === currentValue));
    if (!exists) {
      groups.unshift({
        label: '已保存配置',
        options: [{ value: currentValue, label: `${currentValue}（已保存）` }],
      });
    }
  }
  return groups;
}

function getSlotOptVal(slot) {
  if (slot.typ === 'tcp') return slot.tcpOpt;
  if (slot.typ === 'dot') return slot.dotOpt;
  return slot.udpOpt;
}

function setSlotOptVal(slot, val) {
  if (slot.typ === 'tcp') slot.tcpOpt = val;
  else if (slot.typ === 'dot') slot.dotOpt = val;
  else slot.udpOpt = val;
  recomputeDirty();
}

function getSlotUsrVal(slot) {
  if (slot.typ === 'tcp') return slot.tcpUsr;
  if (slot.typ === 'dot') return slot.dotUsr;
  return slot.udpUsr;
}

function setSlotUsrVal(slot, val) {
  if (slot.typ === 'tcp') slot.tcpUsr = val;
  else if (slot.typ === 'dot') slot.dotUsr = val;
  else slot.udpUsr = val;
  recomputeDirty();
}

// ---------- SmartDNS Catalog & Picker ----------
function buildSmartDnsCatalog(groupKey) {
  const list = [];
  const seen = new Set();
  const push = (raw) => {
    const norm = normalizeSmartDnsItem(raw);
    if (!norm || !norm.id || seen.has(norm.id)) return;
    seen.add(norm.id);
    list.push(norm);
  };
  const custom = groupKey === 'gfw' ? smrtCustomGfw.value : smrtCustomChn.value;
  for (const item of custom) push(item);

  if (groupKey === 'chn') {
    for (const s of WAN_DNS_SLOTS) {
      const addr = wanDns.value[s.slot] || '';
      if (!addr && !smrtChnSelected.value.some((x) => x.id === `isp_udp_${s.slot}`)) continue;
      push({
        id: `isp_udp_${s.slot}`,
        proto: 'udp',
        provider: s.label,
        description: addr || '自动获取',
        kind: 'isp',
        slot: s.slot,
        isp: 1,
        net: s.slot.startsWith('v6_') || addr.includes(':') ? 'ipv6' : 'ipv4',
      });
    }
  }

  const data = groupKey === 'gfw' ? trustDnsData.value : chinaDnsData.value;
  for (const [provider, servers] of Object.entries(data || {})) {
    for (const srv of servers || []) {
      if (!ipv6ServiceEnabled.value && srv.net === 'ipv6') continue;
      const desc = String(srv.description || '');
      const hasAt = String(srv.addr || '').includes('@');
      if (!hasAt && (srv.type === 1 || srv.type === 3)) {
        push({ proto: 'udp', provider, description: desc, kind: 'preset', addr: srv.addr, port: 53, net: srv.net });
      }
      if (!hasAt && (srv.type === 2 || srv.type === 3)) {
        push({ proto: 'tcp', provider, description: desc, kind: 'preset', addr: srv.addr, port: 53, net: srv.net });
      }
      if (srv.type === 4 || hasAt) {
        const parts = String(srv.addr || '').split('@');
        if (parts.length >= 2) {
          push({ proto: 'dot', provider, description: desc, kind: 'preset', host: parts[0], host_ip: parts.slice(1).join('@'), port: 853, net: srv.net });
        }
      }
    }
  }
  return list;
}

const pickerCatalog = computed(() => {
  if (!openPickerGroup.value) return [];
  const all = buildSmartDnsCatalog(openPickerGroup.value);
  const q = pickerSearch.value.trim().toLowerCase();
  const pf = pickerProto.value;
  return all.filter((item) => {
    if (pf !== 'all' && item.proto !== pf) return false;
    if (q) {
      const hay = `${item.provider || ''} ${item.description || ''} ${formatSmartDnsDisplayAddr(item, wanDns.value)} ${item.proto}`.toLowerCase();
      if (!hay.includes(q)) return false;
    }
    return true;
  });
});

function getSelectedRef(groupKey) {
  return groupKey === 'gfw' ? smrtGfwSelected : smrtChnSelected;
}

function toggleSmartDnsItem(groupKey, item) {
  const listRef = getSelectedRef(groupKey);
  const idx = listRef.value.findIndex((x) => x.id === item.id);
  if (idx >= 0) {
    if (listRef.value.length <= 1) {
      flashNotice('warn', `SmartDNS ${groupKey} 组至少需要保留 1 个上游 DNS`);
      return;
    }
    listRef.value = listRef.value.filter((x) => x.id !== item.id);
  } else {
    if (listRef.value.length >= SMARTDNS_GROUP_LIMIT) {
      flashNotice('warn', `SmartDNS 每组最多选择 ${SMARTDNS_GROUP_LIMIT} 个上游 DNS`);
      return;
    }
    listRef.value = [...listRef.value, { ...item }];
  }
  recomputeDirty();
}

function removeSmartDnsChip(groupKey, itemId) {
  const listRef = getSelectedRef(groupKey);
  if (listRef.value.length <= 1) {
    flashNotice('warn', `SmartDNS ${groupKey} 组至少需要保留 1 个上游 DNS`);
    return;
  }
  listRef.value = listRef.value.filter((x) => x.id !== itemId);
  recomputeDirty();
}

function togglePicker(groupKey) {
  if (openPickerGroup.value === groupKey) {
    openPickerGroup.value = '';
    return;
  }
  openPickerGroup.value = groupKey;
  pickerSearch.value = '';
  pickerProto.value = 'all';
}

function openCustomModal(groupKey) {
  openPickerGroup.value = '';
  customModalGroup.value = groupKey;
  customModalOpen.value = true;
}

async function handleCustomPoolsUpdate({ groupKey, customPool, selectedItems, note }) {
  if (groupKey === 'gfw') {
    smrtCustomGfw.value = customPool;
    smrtGfwSelected.value = selectedItems;
  } else {
    smrtCustomChn.value = customPool;
    smrtChnSelected.value = selectedItems;
  }
  recomputeDirty();
  if (pagesHost.value?.saveSmartDnsCustomPools) {
    try {
      await pagesHost.value.saveSmartDnsCustomPools(smrtCustomChn.value, smrtCustomGfw.value, smrtChnSelected.value, smrtGfwSelected.value);
    } catch { /* ignore */ }
  }
  if (note) flashNotice('success', note);
}

// ---------- Actions ----------
async function handleRestartDnsmasq() {
  if (restartingDnsmasq.value) return;
  restartingDnsmasq.value = true;
  try {
    await pagesHost.value?.restartDnsmasq?.();
    flashNotice('success', '已发送重启 dnsmasq 指令');
  } catch (e) {
    flashNotice('error', e?.message || '重启 dnsmasq 失败');
  } finally {
    restartingDnsmasq.value = false;
  }
}

function runDnsTest(testId) {
  if (testId === 6 && digOpt.value === '99' && !digUsr.value.trim()) {
    flashNotice('warn', '请输入要测试的自定义域名');
    return;
  }
  if (activeTestHandle?.cancel) activeTestHandle.cancel();
  const meta = DNS_TEST_ACTIONS.find((a) => a.id === testId) || DNS_TEST_ACTIONS[0];
  dnsTestModal.value = {
    open: true,
    title: testId === 6
      ? `Dig 诊断：${digOpt.value === '99' ? digUsr.value.trim() : digOpt.value}`
      : `DNS 解析测试 · ${meta.label}`,
    notes: meta.notes,
    output: '',
    running: true,
    canDownload: true,
  };
  activeTestHandle = pagesHost.value?.startDnsTest?.(testId, digOpt.value, digUsr.value.trim(), (text, done) => {
    dnsTestModal.value.output = text;
    if (done) dnsTestModal.value.running = false;
  }) || null;
}

function closeDnsTestModal() {
  if (activeTestHandle?.cancel) activeTestHandle.cancel();
  activeTestHandle = null;
  dnsTestModal.value.open = false;
}

function downloadDnsTestLog() {
  activeTestHandle?.download?.();
}

function resetForm() {
  hydrateFromHost(true);
  flashNotice('info', '已还原未保存的更改');
}

async function handleSaveApply() {
  if (applying.value) return;
  if (dnsPlan.value === '2') {
    const chnOk = buildSmartDnsPayload(smrtChnSelected.value, SMARTDNS_GROUP_LIMIT).items.length > 0;
    const gfwOk = buildSmartDnsPayload(smrtGfwSelected.value, SMARTDNS_GROUP_LIMIT).items.length > 0;
    if (!chnOk || !gfwOk) {
      flashNotice('error', 'SmartDNS 的国内 chn 组和海外 gfw 组都至少需要保留 1 个上游 DNS');
      return;
    }
  }
  applying.value = true;
  try {
    const payload = captureSnapshotPayload();
    const res = await pagesHost.value?.applyDns?.(payload);
    if (res && res.ok === false) {
      flashNotice('error', res.message || '保存失败');
      return;
    }
    baselineJson = JSON.stringify(payload);
    dirty.value = false;
    if (res?.message) flashNotice('success', res.message);
  } catch (e) {
    flashNotice('error', e?.message || '保存应用时发生错误');
  } finally {
    applying.value = false;
  }
}
</script>

<template>
  <div class="fss-adv-shunt fss-dns-page" :data-fss-skin="skin">
    <!-- Top Header -->
    <header class="fss-topbar">
      <div class="fss-topbar-left">
        <div class="fss-topbar-title">
          <h2 class="fss-title-text">DNS 设定</h2>
          <span class="fss-badge fss-badge--proxy">{{ dnsPlan === '2' ? 'SmartDNS' : 'ChinaDNS-NG' }}</span>
          <span class="fss-status-pill" :class="enabled ? 'is-direct' : 'is-muted'">
            <span class="fss-status-dot" />
            <span>{{ enabled ? '服务已开启' : '插件已停用' }}</span>
          </span>
        </div>
        <div class="fss-topbar-meta">
          <span>配置防污染国内外分流 DNS 引擎、缓存策略与本地解析诊断工具</span>
        </div>
      </div>

      <div class="fss-topbar-actions">
        <button type="button" class="fss-btn fss-btn--sm" @click="openDnsCacheModal(dnsPlan === '2' ? 'smartdns' : 'chinadns')">
          <FssIcon name="database" size="sm" />
          <span>缓存管理</span>
        </button>
        <button type="button" class="fss-btn fss-btn--sm" :disabled="restartingDnsmasq" @click="handleRestartDnsmasq">
          <FssIcon name="sync" size="sm" />
          <span>{{ restartingDnsmasq ? '重启中…' : '重启 dnsmasq' }}</span>
        </button>
      </div>
    </header>

    <!-- Airport DNS Conflict Warning -->
    <div v-if="airportConflicts?.count" class="fss-dns-conflict">
      <div class="fss-dns-conflict-head">
        <FssIcon name="alert" size="sm" />
        <strong>检测到 {{ airportConflicts.count }} 个节点域名同时归属多个不同 DNS 上游来源</strong>
      </div>
      <div class="fss-dns-conflict-desc">
        同一 DNS 解析器无法按节点来源区分同名域名，解析时可能命中非预期上游（当前保持既有配置，仅作提示）。
      </div>
      <div class="fss-dns-conflict-list fss-mono">
        {{ (airportConflicts.items || []).slice(0, 6).map((x) => `${x.domain}${x.sources?.length ? `（${x.sources.join(' / ')}）` : ''}`).join('；') }}
      </div>
    </div>

    <div v-if="statusNotice.text" class="fss-inline-notice" :class="`is-${statusNotice.tone || 'info'}`">
      {{ statusNotice.text }}
    </div>

    <!-- Card 1: Engine & Strategy -->
    <section class="fss-page-card">
      <div class="fss-card-head">
        <div class="fss-card-title">
          <FssIcon name="dns" size="sm" />
          <strong><HintLabel text="DNS 主方案与分流策略" hint-key="dns_plan" /></strong>
        </div>
        <span class="fss-badge" :class="(dnsPlan === '2' ? smrtCacheSummary.off : chngCacheSummary.off) ? 'fss-badge--muted' : 'fss-badge--direct'">
          {{ dnsPlan === '2' ? smrtCacheSummary.text : chngCacheSummary.text }}
        </span>
      </div>

      <div class="fss-plan-grid">
        <button
          v-for="opt in DNS_PLAN_OPTIONS"
          :key="opt.value"
          type="button"
          class="fss-plan-tile"
          :class="{ 'is-active': dnsPlan === opt.value }"
          @click="dnsPlan = opt.value; openPickerGroup = ''; recomputeDirty()"
        >
          <div class="fss-plan-tile-top">
            <strong>{{ opt.label }}</strong>
            <span v-if="dnsPlan === opt.value" class="fss-badge fss-badge--proxy">当前选用</span>
          </div>
          <p>{{ opt.desc }}</p>
        </button>
      </div>

      <div class="fss-strategy-row">
        <div class="fss-strategy-field">
          <span class="fss-lbl"><HintLabel :text="dnsPlan === '2' ? 'SmartDNS 分流策略' : 'ChinaDNS-NG 分流策略'" hint-key="dns_strategy" /></span>
          <select
            v-if="dnsPlan === '1'"
            v-model="chngStrategy"
            class="fss-select"
            @change="recomputeDirty"
          >
            <option v-for="s in DNS_STRATEGY_OPTIONS" :key="s.value" :value="s.value">{{ s.label }}</option>
          </select>
          <select
            v-else
            v-model="smrtStrategy"
            class="fss-select"
            @change="recomputeDirty"
          >
            <option v-for="s in DNS_STRATEGY_OPTIONS" :key="s.value" :value="s.value">{{ s.label }}</option>
          </select>
        </div>
        <div class="fss-strategy-cache-box">
          <button type="button" class="fss-btn fss-btn--sm" @click="openDnsCacheModal(dnsPlan === '2' ? 'smartdns' : 'chinadns')">
            <FssIcon name="database" size="sm" />
            <span>打开{{ dnsPlan === '2' ? ' SmartDNS ' : ' ChinaDNS-NG ' }}缓存管理</span>
          </button>
        </div>
      </div>
    </section>

    <!-- Card 2A: ChinaDNS-NG Upstreams -->
    <section v-if="dnsPlan === '1'" class="fss-page-card">
      <div class="fss-card-head">
        <div class="fss-card-title">
          <FssIcon name="server" size="sm" />
          <strong>ChinaDNS-NG 上游服务器</strong>
        </div>
        <span class="fss-badge fss-badge--muted">国内直连 + 海外代理双路</span>
      </div>

      <div class="fss-upstream-block">
        <div class="fss-subhead-lbl is-direct">
          <HintLabel text="中国 DNS（直连 · 国内 CDN）" hint-key="dns_china_upstream" />
        </div>
        <div v-for="(slot, idx) in chinaSlots" :key="`ch_${idx}`" class="fss-slot-row" :class="{ 'is-off': !slot.chk }">
          <label class="fss-slot-chk">
            <input v-model="slot.chk" type="checkbox" @change="recomputeDirty" />
            <span>中国 DNS-{{ idx + 1 }}</span>
          </label>
          <select v-model="slot.typ" class="fss-select fss-slot-proto" :disabled="!slot.chk" @change="recomputeDirty">
            <option value="udp">UDP</option>
            <option value="tcp">TCP</option>
            <option value="dot">DoT</option>
          </select>
          <select
            :value="getSlotOptVal(slot)"
            class="fss-select fss-slot-opt"
            :disabled="!slot.chk"
            @change="setSlotOptVal(slot, $event.target.value)"
          >
            <optgroup v-for="grp in buildChinaDnsOptGroups(true, slot.typ, getSlotOptVal(slot))" :key="grp.label" :label="grp.label">
              <option v-for="o in grp.options" :key="o.value" :value="o.value">{{ o.label }}</option>
            </optgroup>
          </select>
          <input
            v-if="slot.chk && getSlotOptVal(slot) === '99'"
            :value="getSlotUsrVal(slot)"
            type="text"
            class="fss-input fss-mono fss-slot-usr"
            :placeholder="slot.typ === 'dot' ? 'dot.pub@1.12.12.21' : '114.114.114.114'"
            autocomplete="off"
            data-1p-ignore="true"
            data-lpignore="true"
            @input="setSlotUsrVal(slot, $event.target.value)"
          />
        </div>
      </div>

      <div class="fss-upstream-block" style="margin-top: 12px;">
        <div class="fss-subhead-lbl is-proxy">
          <HintLabel text="可信 DNS（代理 · 海外防污染）" hint-key="dns_trust_upstream" />
        </div>
        <div v-for="(slot, idx) in trustSlots" :key="`tr_${idx}`" class="fss-slot-row" :class="{ 'is-off': !slot.chk }">
          <label class="fss-slot-chk">
            <input v-model="slot.chk" type="checkbox" @change="recomputeDirty" />
            <span>可信 DNS-{{ idx + 1 }}</span>
          </label>
          <select v-model="slot.typ" class="fss-select fss-slot-proto" :disabled="!slot.chk" @change="recomputeDirty">
            <option value="udp">UDP</option>
            <option value="tcp">TCP</option>
            <option value="dot">DoT</option>
          </select>
          <select
            :value="getSlotOptVal(slot)"
            class="fss-select fss-slot-opt"
            :disabled="!slot.chk"
            @change="setSlotOptVal(slot, $event.target.value)"
          >
            <optgroup v-for="grp in buildChinaDnsOptGroups(false, slot.typ, getSlotOptVal(slot))" :key="grp.label" :label="grp.label">
              <option v-for="o in grp.options" :key="o.value" :value="o.value">{{ o.label }}</option>
            </optgroup>
          </select>
          <input
            v-if="slot.chk && getSlotOptVal(slot) === '99'"
            :value="getSlotUsrVal(slot)"
            type="text"
            class="fss-input fss-mono fss-slot-usr"
            :placeholder="slot.typ === 'dot' ? 'one.one.one.one@1.1.1.1' : '8.8.8.8:53'"
            autocomplete="off"
            data-1p-ignore="true"
            data-lpignore="true"
            @input="setSlotUsrVal(slot, $event.target.value)"
          />
        </div>
      </div>

      <div class="fss-aaaa-row">
        <span class="fss-lbl"><HintLabel text="过滤 AAAA 记录（--no-ipv6）" hint-key="dns_no_ipv6" /></span>
        <div class="fss-check-group">
          <label class="fss-chk-card">
            <input v-model="ipv6DropDirect" type="checkbox" @change="recomputeDirty" />
            <span>过滤直连 AAAA</span>
          </label>
          <label class="fss-chk-card">
            <input v-model="ipv6DropProxy" type="checkbox" @change="recomputeDirty" />
            <span>过滤代理 AAAA（推荐）</span>
          </label>
        </div>
      </div>
    </section>

    <!-- Card 2B: SmartDNS Upstreams -->
    <section v-else class="fss-page-card">
      <div class="fss-card-head">
        <div class="fss-card-title">
          <FssIcon name="server" size="sm" />
          <strong><HintLabel text="SmartDNS 上游分组" hint-key="dns_smrt_groups" /></strong>
        </div>
        <span class="fss-badge fss-badge--muted">每组上限 {{ SMARTDNS_GROUP_LIMIT }} 个</span>
      </div>

      <div v-for="grp in [{ key: 'chn', title: '国内 chn 组（直连上游）', items: smrtChnSelected, tone: 'is-direct' }, { key: 'gfw', title: '海外 gfw 组（代理上游）', items: smrtGfwSelected, tone: 'is-proxy' }]" :key="grp.key" class="fss-smrt-group">
        <div class="fss-smrt-group-head">
          <div class="fss-smrt-group-title" :class="grp.tone">
            <span>{{ grp.title }}</span>
            <span class="fss-badge fss-badge--muted">{{ grp.items.length }} / {{ SMARTDNS_GROUP_LIMIT }}</span>
          </div>
          <div class="fss-smrt-group-ops">
            <button type="button" class="fss-btn fss-btn--xs" :class="{ 'fss-btn--primary': openPickerGroup === grp.key }" @click="togglePicker(grp.key)">
              <FssIcon :name="openPickerGroup === grp.key ? 'check' : 'plus'" size="xs" />
              <span>{{ openPickerGroup === grp.key ? '收起列表' : '选择上游' }}</span>
            </button>
            <button type="button" class="fss-btn fss-btn--xs" @click="openCustomModal(grp.key)">
              <FssIcon name="sliders" size="xs" />
              <span>自定义 ({{ (grp.key === 'gfw' ? smrtCustomGfw : smrtCustomChn).length }})</span>
            </button>
          </div>
        </div>

        <!-- Selected Chips -->
        <div class="fss-smrt-chips">
          <span
            v-for="item in grp.items"
            :key="item.id"
            class="fss-dns-chip"
            :title="formatSmartDnsChipTip(item, wanDns)"
          >
            <span class="fss-dns-chip-proto">{{ SMARTDNS_PROTO_META[item.proto]?.label || item.proto }}</span>
            <span class="fss-dns-chip-lbl">{{ formatSmartDnsChipLabel(item, wanDns) }}</span>
            <button type="button" class="fss-dns-chip-x" aria-label="移除" @click="removeSmartDnsChip(grp.key, item.id)">×</button>
          </span>
          <span v-if="!grp.items.length" class="fss-empty-hint">未选择上游 DNS，请点击右上角「选择上游」添加。</span>
        </div>

        <!-- Inline Searchable Multi-Select Drawer -->
        <div v-if="openPickerGroup === grp.key" class="fss-smrt-picker">
          <div class="fss-smrt-picker-bar">
            <input
              v-model="pickerSearch"
              type="text"
              class="fss-input fss-picker-search"
              placeholder="搜索服务商、IP 或协议…"
              autocomplete="off"
              data-1p-ignore="true"
              data-lpignore="true"
            />
            <div class="fss-picker-protos">
              <button type="button" class="fss-qchip" :class="{ 'is-active': pickerProto === 'all' }" @click="pickerProto = 'all'">全部</button>
              <button v-for="p in SMARTDNS_PROTO_LIST" :key="p" type="button" class="fss-qchip" :class="{ 'is-active': pickerProto === p }" @click="pickerProto = p">
                {{ SMARTDNS_PROTO_META[p].label }}
              </button>
            </div>
          </div>
          <div class="fss-smrt-picker-list">
            <label
              v-for="item in pickerCatalog"
              :key="item.id"
              class="fss-picker-item"
              :class="{ 'is-selected': grp.items.some((x) => x.id === item.id) }"
            >
              <input
                type="checkbox"
                :checked="grp.items.some((x) => x.id === item.id)"
                @change="toggleSmartDnsItem(grp.key, item)"
              />
              <span class="fss-badge fss-badge--proxy">{{ SMARTDNS_PROTO_META[item.proto]?.label || item.proto }}</span>
              <span class="fss-picker-name">{{ item.provider }}</span>
              <span class="fss-picker-addr fss-mono">{{ formatSmartDnsDisplayAddr(item, wanDns) }}</span>
              <span v-if="item.kind === 'custom'" class="fss-badge fss-badge--warn">自定义</span>
              <span v-else-if="item.kind === 'isp'" class="fss-badge fss-badge--direct">WAN</span>
            </label>
            <div v-if="!pickerCatalog.length" class="fss-picker-empty">没有匹配的上游 DNS 服务器</div>
          </div>
        </div>
      </div>
    </section>

    <!-- Card 3: Other DNS Options & Diagnostics -->
    <section class="fss-page-card">
      <div class="fss-card-head">
        <div class="fss-card-title">
          <FssIcon name="sliders" size="sm" />
          <strong><HintLabel text="局域网接管与解析诊断" hint-key="dns_other" /></strong>
        </div>
      </div>

      <div class="fss-toggles-grid">
        <label class="fss-toggle-tile">
          <input v-model="dnsHijack" type="checkbox" @change="recomputeDirty" />
          <div>
            <strong>DNS 重定向（推荐）</strong>
            <span>劫持局域网发往外部 53 端口的明文 DNS，防止客户端写死 DNS 绕过分流</span>
          </div>
        </label>
        <label class="fss-toggle-tile">
          <input v-model="blockResov" type="checkbox" @change="recomputeDirty" />
          <div>
            <strong>屏蔽 BlockList 域名解析</strong>
            <span>对内置拦截名单直接返回空记录，减少无效广告与追踪请求</span>
          </div>
        </label>
        <label class="fss-toggle-tile">
          <input v-model="dnsServerx" type="checkbox" @change="recomputeDirty" />
          <div>
            <strong>替换 dnsmasq（实验特性）</strong>
            <span>由分流 DNS 直接监听接管主端口，常规场景建议保持关闭</span>
          </div>
        </label>
      </div>

      <div class="fss-diag-section">
        <div class="fss-diag-row">
          <span class="fss-diag-lbl">批量解析测试</span>
          <div class="fss-diag-btns">
            <button
              v-for="act in DNS_TEST_ACTIONS.slice(0, 5)"
              :key="act.id"
              type="button"
              class="fss-btn fss-btn--xs"
              @click="runDnsTest(act.id)"
            >
              <FssIcon name="speed" size="xs" />
              <span>{{ act.label }}</span>
            </button>
          </div>
        </div>

        <div class="fss-diag-row">
          <span class="fss-diag-lbl">Dig 实时诊断</span>
          <div class="fss-dig-bar">
            <select v-model="digOpt" class="fss-select fss-dig-sel" @change="recomputeDirty">
              <optgroup v-for="g in DIG_DOMAIN_GROUPS" :key="g.label" :label="g.label">
                <option
                  v-for="it in g.items"
                  :key="typeof it === 'string' ? it : it.value"
                  :value="typeof it === 'string' ? it : it.value"
                >
                  {{ typeof it === 'string' ? it : it.label }}
                </option>
              </optgroup>
            </select>
            <input
              v-if="digOpt === '99'"
              v-model="digUsr"
              type="text"
              class="fss-input fss-mono fss-dig-usr"
              placeholder="输入域名，如 openai.com"
              autocomplete="off"
              data-1p-ignore="true"
              data-lpignore="true"
              @input="recomputeDirty"
            />
            <button type="button" class="fss-btn fss-btn--xs fss-btn--primary" @click="runDnsTest(6)">
              <FssIcon name="terminal" size="xs" />
              <span>执行 Dig</span>
            </button>
          </div>
        </div>
      </div>
    </section>

    <!-- Card 4: Custom dnsmasq -->
    <section class="fss-page-card">
      <div class="fss-card-head">
        <div class="fss-card-title">
          <FssIcon name="code" size="sm" />
          <strong><HintLabel text="自定义 dnsmasq 附加配置" hint-key="dns_custom_dnsmasq" /></strong>
        </div>
        <span class="fss-badge fss-badge--muted">
          {{ customDnsmasq.split(/\r?\n/).filter((l) => l.trim() && !l.trim().startsWith('#')).length }} 条有效指令
        </span>
      </div>
      <textarea
        v-model="customDnsmasq"
        class="fss-textarea fss-mono fss-dnsmasq-ta"
        rows="6"
        spellcheck="false"
        autocomplete="off"
        data-1p-ignore="true"
        data-lpignore="true"
        placeholder="# 填入自定义的 dnsmasq 设置，一行一个&#10;# 例如静态 hosts：address=/nas.home/192.168.50.10&#10;# 例如防劫持：bogus-nxdomain=220.250.64.18"
        @input="recomputeDirty"
      />
    </section>

    <!-- Sticky Save Bar -->
    <footer class="fss-acc-savebar">
      <div class="fss-savebar-left">
        <span v-if="dirty" class="fss-badge fss-badge--warn">有未保存的 DNS 修改</span>
        <span v-else class="fss-savebar-hint">保存后将按当前 DNS 方案重新应用配置</span>
      </div>
      <div class="fss-savebar-right">
        <button v-if="dirty" type="button" class="fss-btn fss-btn--sm" :disabled="applying" @click="resetForm">还原修改</button>
        <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" :disabled="applying" @click="handleSaveApply">
          <FssIcon name="check" size="xs" />
          <span>{{ applying ? '应用中…' : '保存&应用' }}</span>
        </button>
      </div>
    </footer>

    <!-- Local Tab Modals -->
    <SmartDnsCustomModal
      :open="customModalOpen"
      :group-key="customModalGroup"
      :custom-pool="customModalGroup === 'gfw' ? smrtCustomGfw : smrtCustomChn"
      :selected-items="customModalGroup === 'gfw' ? smrtGfwSelected : smrtChnSelected"
      @close="customModalOpen = false"
      @update-pools="handleCustomPoolsUpdate"
    />
    <DnsTestModal
      :open="dnsTestModal.open"
      :title="dnsTestModal.title"
      :notes="dnsTestModal.notes"
      :output="dnsTestModal.output"
      :running="dnsTestModal.running"
      :can-download="dnsTestModal.canDownload"
      @close="closeDnsTestModal"
      @download="downloadDnsTestLog"
    />
  </div>
</template>

<style scoped>
.fss-dns-page {
  display: flex;
  flex-direction: column;
  gap: 10px;
  padding: 10px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-panel-border);
  background: var(--fss-panel-bg);
}
.fss-page-card {
  padding: 12px 14px;
  border-radius: var(--fss-radius);
  background: var(--fss-surface);
  border: 1px solid var(--fss-border);
  display: flex;
  flex-direction: column;
  gap: 10px;
}
.fss-card-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 8px;
}
.fss-card-title {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  font-size: 13.5px;
  color: var(--fss-text);
}

.fss-dns-conflict {
  padding: 10px 12px;
  border-radius: var(--fss-radius);
  background: var(--fss-warn-soft);
  border: 1px solid var(--fss-warn-border);
  color: var(--fss-warn-text);
  display: flex;
  flex-direction: column;
  gap: 4px;
  font-size: 12px;
}
.fss-dns-conflict-head {
  display: flex;
  align-items: center;
  gap: 6px;
}
.fss-dns-conflict-desc { color: var(--fss-text-2); font-size: 11.5px; }
.fss-dns-conflict-list { font-size: 11px; color: var(--fss-text); opacity: 0.92; word-break: break-all; }

.fss-inline-notice {
  padding: 8px 12px;
  border-radius: var(--fss-radius-sm);
  font-size: 12px;
  border: 1px solid var(--fss-border);
}
.fss-inline-notice.is-success { background: var(--fss-direct-soft); border-color: var(--fss-direct-border); color: var(--fss-direct-text); }
.fss-inline-notice.is-warn { background: var(--fss-warn-soft); border-color: var(--fss-warn-border); color: var(--fss-warn-text); }
.fss-inline-notice.is-error { background: var(--fss-block-soft); border-color: var(--fss-block-border); color: var(--fss-block-text); }
.fss-inline-notice.is-info { background: var(--fss-proxy-soft); border-color: var(--fss-proxy-border); color: var(--fss-proxy-text); }

.fss-plan-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 10px;
}
@container fss-root (max-width: 540px) {
  .fss-plan-grid { grid-template-columns: 1fr; }
}
.fss-plan-tile {
  text-align: left;
  padding: 10px 12px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text);
  cursor: pointer;
  transition: border-color 0.15s ease, background 0.15s ease;
}
.fss-plan-tile:hover { border-color: var(--fss-brand-border); }
.fss-plan-tile.is-active {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
}
.fss-plan-tile-top {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  font-size: 13px;
}
.fss-plan-tile p {
  margin: 4px 0 0;
  font-size: 11.5px;
  color: var(--fss-text-3);
  line-height: 1.45;
}

.fss-strategy-row {
  display: flex;
  align-items: flex-end;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 10px;
}
.fss-strategy-field {
  display: flex;
  flex-direction: column;
  gap: 4px;
  min-width: 210px;
  flex: 1 1 220px;
}
.fss-lbl {
  font-size: 12px;
  color: var(--fss-text-2);
  font-weight: 500;
}

/* ChinaDNS-NG slots */
.fss-upstream-block {
  display: flex;
  flex-direction: column;
  gap: 7px;
}
.fss-subhead-lbl {
  font-size: 12px;
  font-weight: 600;
  padding-left: 8px;
  border-left: 3px solid var(--fss-brand);
}
.fss-subhead-lbl.is-direct { border-left-color: var(--fss-direct); color: var(--fss-direct-text); }
.fss-subhead-lbl.is-proxy { border-left-color: var(--fss-proxy); color: var(--fss-proxy-text); }

.fss-slot-row {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 7px;
  padding: 7px 10px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
}
.fss-slot-row.is-off { opacity: 0.56; }
.fss-slot-chk {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  min-width: 96px;
  font-size: 12px;
  font-weight: 500;
  cursor: pointer;
}
.fss-slot-proto { width: 72px; flex: none; }
.fss-slot-opt { flex: 1 1 200px; min-width: 150px; }
.fss-slot-usr { flex: 0 1 180px; min-width: 140px; }

.fss-aaaa-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 8px;
  padding-top: 10px;
  border-top: 1px solid var(--fss-border);
}
.fss-check-group {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}
.fss-chk-card {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 5px 10px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
  font-size: 12px;
  cursor: pointer;
}

/* SmartDNS groups */
.fss-smrt-group {
  padding: 10px 12px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
  display: flex;
  flex-direction: column;
  gap: 8px;
}
.fss-smrt-group-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 8px;
}
.fss-smrt-group-title {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  font-size: 12.5px;
  font-weight: 600;
}
.fss-smrt-group-title.is-direct { color: var(--fss-direct-text); }
.fss-smrt-group-title.is-proxy { color: var(--fss-proxy-text); }
.fss-smrt-group-ops { display: flex; gap: 6px; }
.fss-smrt-chips {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}
.fss-dns-chip {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 3px 6px 3px 7px;
  border-radius: var(--fss-radius-pill);
  background: var(--fss-surface);
  border: 1px solid var(--fss-border-strong);
  font-size: 11.5px;
}
.fss-dns-chip-proto {
  font-size: 10px;
  font-weight: 700;
  color: var(--fss-brand-text);
  padding: 0 4px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-brand-soft);
}
.fss-dns-chip-lbl { color: var(--fss-text); }
.fss-dns-chip-x {
  border: none;
  background: transparent;
  color: var(--fss-text-3);
  font-size: 14px;
  line-height: 1;
  padding: 0 2px;
  cursor: pointer;
}
.fss-dns-chip-x:hover { color: var(--fss-block-text); }
.fss-empty-hint { font-size: 12px; color: var(--fss-text-3); }

.fss-smrt-picker {
  border: 1px solid var(--fss-brand-border);
  border-radius: var(--fss-radius-sm);
  background: var(--fss-modal-bg);
  padding: 8px;
  display: flex;
  flex-direction: column;
  gap: 8px;
}
.fss-smrt-picker-bar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
}
.fss-picker-search { flex: 1 1 170px; height: 28px; }
.fss-picker-protos { display: flex; flex-wrap: wrap; gap: 4px; }
.fss-qchip {
  height: 24px;
  padding: 0 8px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-btn-bg);
  color: var(--fss-text-2);
  font-size: 11px;
  cursor: pointer;
}
.fss-qchip.is-active {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
}
.fss-smrt-picker-list {
  max-height: 210px;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 3px;
}
.fss-picker-item {
  display: flex;
  align-items: center;
  gap: 7px;
  padding: 5px 8px;
  border-radius: var(--fss-radius-sm);
  cursor: pointer;
  font-size: 12px;
}
.fss-picker-item:hover { background: var(--fss-surface-hover); }
.fss-picker-item.is-selected { background: var(--fss-brand-soft); }
.fss-picker-name { font-weight: 500; color: var(--fss-text); white-space: nowrap; }
.fss-picker-addr { color: var(--fss-text-3); font-size: 11.5px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; flex: 1; }
.fss-picker-empty { padding: 14px; text-align: center; font-size: 12px; color: var(--fss-text-3); }

/* Other DNS toggles & Diagnostics */
.fss-toggles-grid {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 8px;
}
@container fss-root (max-width: 620px) {
  .fss-toggles-grid { grid-template-columns: 1fr; }
}
.fss-toggle-tile {
  display: flex;
  align-items: flex-start;
  gap: 8px;
  padding: 9px 10px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
  cursor: pointer;
}
.fss-toggle-tile input { margin-top: 2px; flex: none; }
.fss-toggle-tile strong { display: block; font-size: 12px; color: var(--fss-text); }
.fss-toggle-tile span { display: block; font-size: 11px; color: var(--fss-text-3); margin-top: 2px; line-height: 1.4; }

.fss-diag-section {
  display: flex;
  flex-direction: column;
  gap: 8px;
  padding-top: 10px;
  border-top: 1px solid var(--fss-border);
}
.fss-diag-row {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 8px;
}
.fss-diag-lbl {
  min-width: 84px;
  font-size: 12px;
  color: var(--fss-text-2);
  font-weight: 500;
}
.fss-diag-btns,
.fss-dig-bar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
  flex: 1;
}
.fss-dig-sel { min-width: 190px; max-width: 240px; }
.fss-dig-usr { width: 170px; }

.fss-dnsmasq-ta {
  font-size: 12px;
  line-height: 1.5;
  min-height: 120px;
}

.fss-acc-savebar {
  position: sticky;
  bottom: 8px;
  z-index: 30;
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 8px;
  padding: 10px 14px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border-strong);
  background: var(--fss-modal-bg);
  box-shadow: var(--fss-shadow);
}
.fss-savebar-hint { font-size: 12px; color: var(--fss-text-3); }
.fss-savebar-right { display: flex; align-items: center; gap: 8px; margin-left: auto; }
</style>
