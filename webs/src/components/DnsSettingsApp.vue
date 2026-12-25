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
const savedSmrtChnIds = ref(new Set());
const savedSmrtGfwIds = ref(new Set());

// Instant floating tooltip for SmartDNS chips (replaces slow native title delay, mirrors 3.6.11)
const chipTip = ref({ visible: false, text: '', x: 0, y: 0 });
function showChipTip(ev, text) {
  if (!text) return;
  const rect = ev.currentTarget?.getBoundingClientRect?.();
  const vw = typeof window !== 'undefined' ? window.innerWidth : 1280;
  const x = rect ? Math.min(vw - 20, Math.max(20, rect.left + rect.width / 2)) : (ev.clientX || 0);
  const y = rect ? rect.top - 8 : (ev.clientY || 0) - 12;
  chipTip.value = { visible: true, text, x: Math.round(x), y: Math.round(y) };
}
function hideChipTip() {
  chipTip.value.visible = false;
}
function isDraftNewChip(groupKey, itemId) {
  const set = groupKey === 'gfw' ? savedSmrtGfwIds.value : savedSmrtChnIds.value;
  return set.size > 0 && !set.has(itemId);
}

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
  savedSmrtChnIds.value = new Set(smrtChnSelected.value.map((x) => x.id));
  savedSmrtGfwIds.value = new Set(smrtGfwSelected.value.map((x) => x.id));

  baselineJson = JSON.stringify(captureSnapshotPayload());
  dirty.value = false;
}

let detachStore = null;
onMounted(async () => {
  detachStore = store.attach();
  hydrateFromHost(true);
  const initialAutoChnJson = JSON.stringify(smrtChnSelected.value);
  if (pagesHost.value?.refreshWanDns) {
    try {
      const freshWan = await pagesHost.value.refreshWanDns();
      if (freshWan && typeof freshWan === 'object') {
        wanDns.value = { ...freshWan };
        const snap = pagesHost.value?.getDnsSnapshot?.();
        if (snap && !snap.smrtChnSaved && JSON.stringify(smrtChnSelected.value) === initialAutoChnJson) {
          const nextChn = (snap.smrtChnSelected || []).map((x) => ({ ...x }));
          smrtChnSelected.value = nextChn;
          savedSmrtChnIds.value = new Set(nextChn.map((x) => x.id));
          if (!dirty.value) {
            baselineJson = JSON.stringify(captureSnapshotPayload());
          } else {
            try {
              const baseObj = JSON.parse(baselineJson);
              baseObj.smrtChnSelected = nextChn.map((x) => ({ ...x }));
              baselineJson = JSON.stringify(baseObj);
              recomputeDirty();
            } catch { /* ignore */ }
          }
        }
      }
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
    savedSmrtChnIds.value = new Set(smrtChnSelected.value.map((x) => x.id));
    savedSmrtGfwIds.value = new Set(smrtGfwSelected.value.map((x) => x.id));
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
    <!-- Airport DNS Conflict Warning (only when present) -->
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

    <!-- Unified Form-B Single Card -->
    <section class="fss-kv-card">
      <!-- Band 1: DNS Engine, Strategy & Upstreams -->
      <div class="fss-kv-band">
        <span class="fss-kv-band-left">
          <span>DNS 引擎与上游设定</span>
          <span class="fss-badge fss-badge--proxy">{{ dnsPlan === '2' ? 'SmartDNS' : 'ChinaDNS-NG' }}</span>
        </span>
        <span class="fss-kv-band-right">
          <span class="fss-badge" :class="(dnsPlan === '2' ? smrtCacheSummary.off : chngCacheSummary.off) ? 'fss-badge--muted' : 'fss-badge--direct'">
            {{ dnsPlan === '2' ? smrtCacheSummary.text : chngCacheSummary.text }}
          </span>
        </span>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="DNS 主方案" hint-key="dns_plan" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <select
              v-model="dnsPlan"
              class="fss-select fss-ctrl-auto"
              aria-label="选择 DNS 主方案"
              @change="openPickerGroup = ''; recomputeDirty()"
            >
              <option v-for="opt in DNS_PLAN_OPTIONS" :key="opt.value" :value="opt.value">{{ opt.label }}</option>
            </select>
          </div>
        </div>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key">
          <HintLabel :text="dnsPlan === '2' ? 'SmartDNS 分流策略' : 'ChinaDNS-NG 分流策略'" hint-key="dns_strategy" />
        </div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <select
              v-if="dnsPlan === '1'"
              v-model="chngStrategy"
              class="fss-select fss-ctrl-auto"
              aria-label="选择 ChinaDNS-NG 分流策略"
              @change="recomputeDirty"
            >
              <option v-for="s in DNS_STRATEGY_OPTIONS" :key="s.value" :value="s.value">{{ s.label }}</option>
            </select>
            <select
              v-else
              v-model="smrtStrategy"
              class="fss-select fss-ctrl-auto"
              aria-label="选择 SmartDNS 分流策略"
              @change="recomputeDirty"
            >
              <option v-for="s in DNS_STRATEGY_OPTIONS" :key="s.value" :value="s.value">{{ s.label }}</option>
            </select>
            <button type="button" class="fss-form-btn" @click="openDnsCacheModal(dnsPlan === '2' ? 'smartdns' : 'chinadns')">
              <FssIcon name="database" size="xs" />
              <span>缓存管理</span>
            </button>
          </div>
        </div>
      </div>

      <!-- ChinaDNS-NG Upstreams -->
      <template v-if="dnsPlan === '1'">
        <div v-for="(slot, idx) in chinaSlots" :key="`ch_${idx}`" class="fss-kv-row">
          <div class="fss-kv-key">
            <span class="fss-dns-key">
              <span class="fss-dns-dot is-direct" aria-hidden="true" />
              <HintLabel v-if="idx === 0" :text="`中国 DNS-${idx + 1}（直连）`" hint-key="dns_china_upstream" />
              <span v-else>中国 DNS-{{ idx + 1 }}（直连）</span>
            </span>
          </div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl fss-dns-slot" :class="{ 'is-off': !slot.chk }">
              <input
                v-model="slot.chk"
                type="checkbox"
                class="fss-dns-chk"
                :aria-label="`启用中国 DNS-${idx + 1}`"
                @change="recomputeDirty"
              />
              <select v-model="slot.typ" class="fss-select fss-dns-proto" :disabled="!slot.chk" @change="recomputeDirty">
                <option value="udp">UDP</option>
                <option value="tcp">TCP</option>
                <option value="dot">DoT</option>
              </select>
              <select
                :value="getSlotOptVal(slot)"
                class="fss-select fss-ctrl-auto fss-dns-opt"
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
                class="fss-input fss-mono fss-ctrl-auto fss-dns-usr"
                :placeholder="slot.typ === 'dot' ? 'dot.pub@1.12.12.21' : '114.114.114.114'"
                autocomplete="off"
                data-1p-ignore="true"
                data-lpignore="true"
                data-bwignore="true"
                @input="setSlotUsrVal(slot, $event.target.value)"
              />
            </div>
          </div>
        </div>

        <div v-for="(slot, idx) in trustSlots" :key="`tr_${idx}`" class="fss-kv-row">
          <div class="fss-kv-key">
            <span class="fss-dns-key">
              <span class="fss-dns-dot is-proxy" aria-hidden="true" />
              <HintLabel v-if="idx === 0" :text="`可信 DNS-${idx + 1}（代理）`" hint-key="dns_trust_upstream" />
              <span v-else>可信 DNS-{{ idx + 1 }}（代理）</span>
            </span>
          </div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl fss-dns-slot" :class="{ 'is-off': !slot.chk }">
              <input
                v-model="slot.chk"
                type="checkbox"
                class="fss-dns-chk"
                :aria-label="`启用可信 DNS-${idx + 1}`"
                @change="recomputeDirty"
              />
              <select v-model="slot.typ" class="fss-select fss-dns-proto" :disabled="!slot.chk" @change="recomputeDirty">
                <option value="udp">UDP</option>
                <option value="tcp">TCP</option>
                <option value="dot">DoT</option>
              </select>
              <select
                :value="getSlotOptVal(slot)"
                class="fss-select fss-ctrl-auto fss-dns-opt"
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
                class="fss-input fss-mono fss-ctrl-auto fss-dns-usr"
                :placeholder="slot.typ === 'dot' ? 'one.one.one.one@1.1.1.1' : '8.8.8.8:53'"
                autocomplete="off"
                data-1p-ignore="true"
                data-lpignore="true"
                data-bwignore="true"
                @input="setSlotUsrVal(slot, $event.target.value)"
              />
            </div>
          </div>
        </div>

        <div class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel text="过滤 AAAA 记录" hint-key="dns_no_ipv6" /></div>
          <div class="fss-kv-val">
            <div class="fss-dns-inline-checks">
              <label class="fss-kv-check">
                <input v-model="ipv6DropDirect" type="checkbox" @change="recomputeDirty" />
                <span>过滤直连</span>
              </label>
              <label class="fss-kv-check">
                <input v-model="ipv6DropProxy" type="checkbox" @change="recomputeDirty" />
                <span>过滤代理（推荐）</span>
              </label>
            </div>
          </div>
        </div>
      </template>

      <!-- SmartDNS Upstreams -->
      <template v-else>
        <div
          v-for="(grp, gIdx) in [
            { key: 'chn', title: '国内 chn 组（直连）', items: smrtChnSelected, dot: 'is-direct' },
            { key: 'gfw', title: '海外 gfw 组（代理）', items: smrtGfwSelected, dot: 'is-proxy' },
          ]"
          :key="grp.key"
          class="fss-kv-row"
        >
          <div class="fss-kv-key">
            <span class="fss-dns-key">
              <span class="fss-dns-dot" :class="grp.dot" aria-hidden="true" />
              <HintLabel v-if="gIdx === 0" :text="grp.title" hint-key="dns_smrt_groups" />
              <span v-else>{{ grp.title }}</span>
            </span>
          </div>
          <div class="fss-kv-val fss-smrt-val">
            <div class="fss-kv-ctrl">
              <button
                type="button"
                class="fss-form-btn"
                :class="{ 'is-has-val': openPickerGroup === grp.key }"
                @click="togglePicker(grp.key)"
              >
                <FssIcon :name="openPickerGroup === grp.key ? 'check' : 'plus'" size="xs" />
                <span>{{ openPickerGroup === grp.key ? '收起上游列表' : '选择上游' }}</span>
              </button>
              <button type="button" class="fss-form-btn" @click="openCustomModal(grp.key)">
                <FssIcon name="sliders" size="xs" />
                <span>自定义 ({{ (grp.key === 'gfw' ? smrtCustomGfw : smrtCustomChn).length }})</span>
              </button>
              <span class="fss-badge fss-badge--muted">{{ grp.items.length }} / {{ SMARTDNS_GROUP_LIMIT }}</span>
            </div>

            <!-- Selected Chips (3.6.11 classic badge style + 4-theme adaptation + instant hover tooltip) -->
            <div class="fss-smrt-chips">
              <span
                v-for="item in grp.items"
                :key="item.id"
                class="fss-dns-chip"
                :class="{
                  'is-isp': item.isp === 1 || item.kind === 'isp',
                  'is-custom': item.kind === 'custom',
                  'is-draft-new': isDraftNewChip(grp.key, item.id),
                }"
                @mouseenter="showChipTip($event, formatSmartDnsChipTip(item, wanDns))"
                @mouseleave="hideChipTip"
              >
                <span class="fss-dns-chip-proto" :class="`is-${item.proto || 'udp'}`">{{ SMARTDNS_PROTO_META[item.proto]?.label || item.proto }}</span>
                <span v-if="item.kind === 'custom'" class="fss-dns-chip-star" title="自定义 DNS">★</span>
                <span class="fss-dns-chip-lbl">{{ formatSmartDnsChipLabel(item, wanDns) }}</span>
                <button
                  type="button"
                  class="fss-dns-chip-x"
                  aria-label="移除"
                  @click.stop="hideChipTip(); removeSmartDnsChip(grp.key, item.id)"
                >×</button>
              </span>
              <span v-if="!grp.items.length" class="fss-empty-hint">尚未选择上游 DNS，请点击上方「选择上游」添加。</span>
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
                  data-bwignore="true"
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
                  <span class="fss-smrt-ptag" :class="`is-${item.proto || 'udp'}`">{{ SMARTDNS_PROTO_META[item.proto]?.label || item.proto }}</span>
                  <span class="fss-picker-name">{{ item.provider }}</span>
                  <span class="fss-picker-addr fss-mono">{{ formatSmartDnsDisplayAddr(item, wanDns) }}</span>
                  <span v-if="item.kind === 'custom'" class="fss-badge fss-badge--warn">自定义</span>
                  <span v-else-if="item.kind === 'isp'" class="fss-badge fss-badge--direct">WAN</span>
                </label>
                <div v-if="!pickerCatalog.length" class="fss-picker-empty">没有匹配的上游 DNS 服务器</div>
              </div>
            </div>
          </div>
        </div>
      </template>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="屏蔽 BlockList 解析" hint-key="dns_block_resov" /></div>
        <div class="fss-kv-val">
          <label class="fss-kv-check">
            <input v-model="blockResov" type="checkbox" @change="recomputeDirty" />
            <span>开启</span>
          </label>
        </div>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="替换 dnsmasq（实验）" hint-key="dns_serverx" /></div>
        <div class="fss-kv-val">
          <label class="fss-kv-check">
            <input v-model="dnsServerx" type="checkbox" @change="recomputeDirty" />
            <span>开启</span>
          </label>
        </div>
      </div>

      <!-- Band 2: Other DNS Options & Diagnostics -->
      <div class="fss-kv-band">
        <span class="fss-kv-band-left">其它 DNS 设置与解析诊断</span>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="DNS 重定向" hint-key="dns_hijack" /></div>
        <div class="fss-kv-val">
          <label class="fss-kv-check">
            <input v-model="dnsHijack" type="checkbox" @change="recomputeDirty" />
            <span>开启（推荐）</span>
          </label>
        </div>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="批量解析测试" hint-key="dns_diag_tools" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl fss-dns-test-btns">
            <button
              v-for="act in DNS_TEST_ACTIONS.slice(0, 5)"
              :key="act.id"
              type="button"
              class="fss-form-btn fss-dns-test-btn"
              @click="runDnsTest(act.id)"
            >
              <FssIcon name="speed" size="xs" />
              <span>{{ act.label }}</span>
            </button>
          </div>
        </div>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="Dig 实时诊断" hint-key="dns_diag_tools" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <select v-model="digOpt" class="fss-select fss-ctrl-auto" aria-label="选择 Dig 测试域名" @change="recomputeDirty">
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
              class="fss-input fss-mono fss-ctrl-auto"
              placeholder="输入域名，如 openai.com"
              autocomplete="off"
              data-1p-ignore="true"
              data-lpignore="true"
              data-bwignore="true"
              @input="recomputeDirty"
            />
            <button type="button" class="fss-form-btn" @click="runDnsTest(6)">
              <FssIcon name="terminal" size="xs" />
              <span>执行 Dig</span>
            </button>
          </div>
        </div>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key">重启 dnsmasq</div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <button type="button" class="fss-form-btn" :disabled="restartingDnsmasq" @click="handleRestartDnsmasq">
              <FssIcon name="sync" size="xs" />
              <span>{{ restartingDnsmasq ? '重启中…' : '重启 dnsmasq' }}</span>
            </button>
          </div>
        </div>
      </div>

      <!-- Band 3: Custom dnsmasq (hidden when 替换 dnsmasq is enabled, matching 3.6.11) -->
      <template v-if="!dnsServerx">
        <div class="fss-kv-band">
          <span class="fss-kv-band-left"><HintLabel text="自定义 dnsmasq 附加配置" hint-key="dns_custom_dnsmasq" /></span>
          <span class="fss-kv-band-right">
            <span class="fss-badge fss-badge--muted">
              {{ customDnsmasq.split(/\r?\n/).filter((l) => l.trim() && !l.trim().startsWith('#')).length }} 条有效指令
            </span>
          </span>
        </div>
        <div class="fss-kv-block">
          <textarea
            v-model="customDnsmasq"
            class="fss-textarea fss-mono fss-dnsmasq-ta"
            rows="8"
            spellcheck="false"
            autocomplete="off"
            data-1p-ignore="true"
            data-lpignore="true"
            data-bwignore="true"
            placeholder="# 填入自定义的 dnsmasq 设置，一行一个&#10;# 例如静态 hosts：address=/nas.home/192.168.50.10&#10;# 例如防劫持：bogus-nxdomain=220.250.64.18"
            @input="recomputeDirty"
          />
        </div>
      </template>

      <!-- Integrated Save Footer (consistent with AccountSettingsApp) -->
      <footer class="fss-kv-foot" :class="{ 'is-dirty': dirty }">
        <div class="fss-dns-save-info">
          <span v-if="dirty" class="fss-badge fss-badge--warn">有未保存的 DNS 修改</span>
          <span v-else>保存后将按当前 DNS 方案重新应用配置。</span>
        </div>
        <div class="fss-dns-save-ops">
          <button v-if="dirty" type="button" class="fss-btn fss-btn--sm" :disabled="applying" @click="resetForm">还原修改</button>
          <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" :disabled="applying" @click="handleSaveApply">
            {{ applying ? '应用中…' : '保存&应用' }}
          </button>
        </div>
      </footer>
    </section>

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

    <!-- Instant Floating Tooltip for SmartDNS Chips -->
    <Teleport to="body">
      <div
        v-if="chipTip.visible"
        class="fss-modal-portal fss-dns-chiptip"
        :data-fss-skin="skin"
        :style="{ left: `${chipTip.x}px`, top: `${chipTip.y}px` }"
        role="tooltip"
      >
        {{ chipTip.text }}
      </div>
    </Teleport>
  </div>
</template>

<style scoped>
.fss-dns-page {
  display: flex;
  flex-direction: column;
  gap: 10px;
  padding: 0;
  border: none;
  background: transparent;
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
.fss-dns-conflict-head { display: flex; align-items: center; gap: 6px; }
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

.fss-dns-key {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  min-width: 0;
}
.fss-dns-dot {
  width: 6px;
  height: 6px;
  border-radius: 50%;
  flex: none;
}
.fss-dns-dot.is-direct { background: var(--fss-direct); }
.fss-dns-dot.is-proxy { background: var(--fss-proxy); }

.fss-dns-slot {
  flex-wrap: nowrap;
}
.fss-dns-slot.is-off .fss-select,
.fss-dns-slot.is-off .fss-input {
  opacity: 0.48;
}
.fss-dns-chk {
  margin: 0;
  flex: none;
  cursor: pointer;
}
.fss-dns-proto {
  width: 70px;
  flex: none;
}
.fss-dns-opt {
  min-width: 140px;
  max-width: 100%;
  overflow: hidden;
  text-overflow: ellipsis;
}
.fss-dns-usr {
  min-width: 150px;
  flex: 0 1 auto;
}

.fss-dns-inline-checks {
  display: flex;
  align-items: center;
  gap: 16px;
  flex-wrap: wrap;
  min-height: 28px;
}
.fss-kv-check {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  min-height: 26px;
  font-size: 12.5px;
  color: var(--fss-text);
  cursor: pointer;
  user-select: none;
}
.fss-kv-check input {
  margin: 0;
  flex: none;
}

/* SmartDNS Chips (Restored 3.6.11 classic soft-square glass chips + 4-theme adaptation) */
.fss-smrt-val {
  gap: 8px;
}
.fss-smrt-chips {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
  width: 100%;
  padding: 5px 4px 2px 0;
}
.fss-dns-chip {
  position: relative;
  display: inline-flex;
  align-items: center;
  gap: 5px;
  max-width: 100%;
  padding: 4px 8px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid rgba(92, 132, 197, 0.44);
  background: linear-gradient(135deg, rgba(48, 66, 93, 0.92) 0%, rgba(28, 39, 55, 0.96) 100%);
  color: #ffffff;
  font-size: 12px;
  line-height: 1.35;
  box-shadow: 0 3px 8px rgba(0, 0, 0, 0.18);
  cursor: default;
  transition: border-color 0.14s ease, box-shadow 0.14s ease, transform 0.12s ease;
}
.fss-dns-chip:hover {
  border-color: rgba(var(--fss-brand-rgb), 0.72);
  box-shadow: 0 4px 12px rgba(0, 0, 0, 0.28);
}

/* 4-theme surface alignment for standard preset chips */
.fss-dns-page[data-fss-skin="ROG"] .fss-dns-chip {
  border-color: rgba(255, 53, 53, 0.36);
  background: linear-gradient(135deg, rgba(46, 23, 29, 0.92) 0%, rgba(20, 14, 18, 0.96) 100%);
}
.fss-dns-page[data-fss-skin="TUF"] .fss-dns-chip {
  border-color: rgba(255, 158, 27, 0.38);
  background: linear-gradient(135deg, rgba(48, 37, 20, 0.92) 0%, rgba(24, 20, 15, 0.96) 100%);
}
.fss-dns-page[data-fss-skin="TS"] .fss-dns-chip,
.fss-dns-page[data-fss-skin="TX"] .fss-dns-chip {
  border-color: rgba(46, 217, 195, 0.42);
  background: linear-gradient(135deg, rgba(17, 52, 54, 0.92) 0%, rgba(9, 26, 30, 0.96) 100%);
}

/* ISP / WAN DNS warm gold chip (consistent across all 4 skins) */
.fss-dns-page .fss-dns-chip.is-isp {
  border-color: rgba(255, 196, 70, 0.50);
  background: linear-gradient(135deg, rgba(96, 74, 20, 0.94) 0%, rgba(58, 43, 9, 0.98) 100%);
}
.fss-dns-page .fss-dns-chip.is-isp:hover {
  border-color: rgba(255, 214, 102, 0.80);
}

/* Custom DNS chip star & subtle warm accent */
.fss-dns-chip.is-custom {
  border-color: rgba(251, 191, 36, 0.46);
}
.fss-dns-chip.is-draft-new {
  border-style: dashed;
  box-shadow: 0 0 0 1px rgba(253, 224, 71, 0.30), 0 3px 8px rgba(0, 0, 0, 0.20);
}
.fss-dns-chip-star {
  color: #fcd34d;
  font-size: 11px;
  line-height: 1;
  flex: none;
}

/* Protocol inline color text inside chip (no inner box, mirrors 3.6.11) */
.fss-dns-chip-proto {
  font-size: 11px;
  font-weight: 700;
  letter-spacing: 0.2px;
  line-height: 1.35;
  text-transform: uppercase;
  flex: none;
  color: #7dd3fc;
}
.fss-dns-chip-proto.is-udp { color: #7dd3fc; }
.fss-dns-chip-proto.is-tcp { color: #a5b4fc; }
.fss-dns-chip-proto.is-dot { color: #6ee7b7; }
.fss-dns-chip-proto.is-doh { color: #fde68a; }
.fss-dns-chip-proto.is-h3 { color: #f9a8d4; }
.fss-dns-chip-proto.is-doq { color: #ddd6fe; }

.fss-dns-chip-lbl {
  color: #ffffff;
  word-break: break-all;
}

/* Hover floating crimson corner remove button (exact 3.6.11 behavior) */
.fss-dns-chip-x {
  position: absolute;
  right: -7px;
  top: -7px;
  display: none;
  align-items: center;
  justify-content: center;
  width: 16px;
  height: 16px;
  padding: 0;
  color: #ffffff;
  font-size: 11px;
  font-weight: 700;
  line-height: 1;
  cursor: pointer;
  border-radius: 50%;
  border: 1px solid rgba(255, 255, 255, 0.30);
  background: linear-gradient(135deg, rgba(244, 86, 120, 0.98) 0%, rgba(202, 54, 86, 1) 100%);
  box-shadow: 0 2px 6px rgba(0, 0, 0, 0.28);
  transition: transform 0.12s ease, filter 0.12s ease;
}
.fss-dns-chip:hover .fss-dns-chip-x,
.fss-dns-chip:focus-within .fss-dns-chip-x {
  display: inline-flex;
}
.fss-dns-chip-x:hover {
  transform: scale(1.08);
  filter: brightness(1.08);
}
@media (hover: none) {
  .fss-dns-chip-x { display: inline-flex; }
}

/* Picker protocol pill tags matching chip protocol palette */
.fss-smrt-ptag {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  padding: 1px 5px;
  border-radius: 3px;
  font-size: 10px;
  font-weight: 700;
  letter-spacing: 0.2px;
  line-height: 1.35;
  flex: none;
  text-transform: uppercase;
}
.fss-smrt-ptag.is-udp { background: rgba(56, 189, 248, 0.18); color: #7dd3fc; border: 1px solid rgba(56, 189, 248, 0.38); }
.fss-smrt-ptag.is-tcp { background: rgba(129, 140, 248, 0.18); color: #a5b4fc; border: 1px solid rgba(129, 140, 248, 0.38); }
.fss-smrt-ptag.is-dot { background: rgba(52, 211, 153, 0.18); color: #6ee7b7; border: 1px solid rgba(52, 211, 153, 0.38); }
.fss-smrt-ptag.is-doh { background: rgba(251, 191, 36, 0.18); color: #fde68a; border: 1px solid rgba(251, 191, 36, 0.38); }
.fss-smrt-ptag.is-h3 { background: rgba(244, 114, 182, 0.18); color: #f9a8d4; border: 1px solid rgba(244, 114, 182, 0.38); }
.fss-smrt-ptag.is-doq { background: rgba(167, 139, 250, 0.20); color: #ddd6fe; border: 1px solid rgba(167, 139, 250, 0.38); }

.fss-dns-chiptip {
  position: fixed;
  z-index: 100050;
  transform: translate(-50%, -100%);
  max-width: min(360px, calc(100vw - 24px));
  padding: 5px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-brand-border);
  background: var(--fss-modal-bg);
  color: var(--fss-text);
  font-size: 11.5px;
  line-height: 1.4;
  white-space: pre-wrap;
  word-break: break-all;
  box-shadow: 0 6px 20px rgba(0, 0, 0, 0.45);
  pointer-events: none;
}

.fss-empty-hint { font-size: 12px; color: var(--fss-text-3); }

.fss-smrt-picker {
  width: 100%;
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
.fss-picker-search { flex: 1 1 170px; height: 28px; min-width: 0; }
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
.fss-qchip:hover,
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

.fss-dns-test-btns {
  gap: 5px;
}
.fss-dns-test-btn {
  padding: 0 8px;
  gap: 4px;
  font-size: 11.5px;
}

.fss-dnsmasq-ta {
  font-size: 12px;
  line-height: 1.5;
  min-height: 150px;
}

.fss-dns-save-info { font-size: 12px; color: var(--fss-text-2); }
.fss-dns-save-ops { display: inline-flex; align-items: center; gap: 8px; margin-left: auto; }

@container fss-root (max-width: 620px) {
  .fss-dns-slot { flex-wrap: wrap; }
}
@media (max-width: 620px) {
  .fss-dns-slot { flex-wrap: wrap; }
}
</style>
