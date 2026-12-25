<script setup>
import { computed, onBeforeUnmount, provide, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import HintLabel from './HintLabel.vue';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';
import { useShuntStore } from '../shared/useShuntStore.js';
import {
  CHINADNS_CACHE_DEFAULTS,
  CHINADNS_CACHE_PRESETS,
  NOCACHE_QUICK_DOMAINS,
  SMARTDNS_CACHE_DEFAULTS,
  SMARTDNS_CACHE_PRESETS,
  clampInt,
  detectCachePreset,
  formatCacheTtl,
  normalizeCacheCfg,
  parseNocacheDomains,
} from '../shunt/pages-utils.js';

const props = defineProps({
  bridge: { type: Object, default: null },
  productionGuard: { type: Boolean, default: false },
});

const store = useShuntStore(props.bridge, props.productionGuard);
const { skin, dnsCacheModalState, closeDnsCacheModal, openHintModal, bumpPagesRefresh } = store;
provide('fssSkin', skin);
provide('fssOpenHint', openHintModal);

const modalRef = ref(null);
const isOpen = computed(() => Boolean(dnsCacheModalState.value?.open));
const mode = computed(() => (dnsCacheModalState.value?.mode === 'smartdns' ? 'smartdns' : 'chinadns'));
const isSmart = computed(() => mode.value === 'smartdns');
const pagesHost = computed(() => props.bridge?.pagesHost || null);

useModalA11y(() => isOpen.value, modalRef, () => {
  if (busy.value) return;
  if (overlay.value.visible) {
    dismissOverlay();
    return;
  }
  closeDnsCacheModal();
});

const activeTab = ref('settings'); // settings | nocache | viewer
const draft = ref({ ...CHINADNS_CACHE_DEFAULTS });
const nocacheText = ref('');
const viewerMode = ref('dns'); // chinadns: dns|verdict; smartdns: audit|snapshot
const viewerFilter = ref('all');
const viewerGroup = ref('all');
const viewerQuery = ref('');
const viewData = ref(null);
const viewLoading = ref(false);
const busy = ref(false);
const pendingConfirm = ref(null); // { kind: 'flush'|'snapshot', title, detail }
const feedback = ref({ tone: '', text: '' });
let fbTimer = null;
const overlay = ref({ visible: false, state: 'loading', title: '', sub: '' });
let overlayTimer = null;

function clearOverlay() {
  if (overlayTimer) {
    clearTimeout(overlayTimer);
    overlayTimer = null;
  }
  overlay.value = { visible: false, state: 'loading', title: '', sub: '' };
}

function showOverlay(state, title, sub = '', autoHideMs = 0) {
  if (overlayTimer) {
    clearTimeout(overlayTimer);
    overlayTimer = null;
  }
  overlay.value = { visible: true, state, title, sub };
  if (autoHideMs > 0) {
    overlayTimer = setTimeout(() => {
      overlayTimer = null;
      overlay.value = { ...overlay.value, visible: false };
    }, autoHideMs);
  }
}

function dismissOverlay() {
  if (overlay.value.state === 'loading') return;
  clearOverlay();
}

onBeforeUnmount(() => {
  if (fbTimer) clearTimeout(fbTimer);
  if (overlayTimer) clearTimeout(overlayTimer);
});

const { modalStyle } = usePluginModalPosition(() => isOpen.value, modalRef, {
  fallbackWidth: 740,
  matchViewportWidth: true,
  maxHeightRatio: 0.88,
  verticalAnchor: 'top',
  topOffset: 20,
  maxTopRatio: 0.10,
  fixedHeight: 620,
});

function setFeedback(tone, text) {
  if (fbTimer) clearTimeout(fbTimer);
  feedback.value = { tone, text };
  if (text) {
    fbTimer = setTimeout(() => {
      feedback.value = { tone: '', text: '' };
    }, 4000);
  }
}

const presets = computed(() => (isSmart.value ? SMARTDNS_CACHE_PRESETS : CHINADNS_CACHE_PRESETS));
const activePreset = computed(() => detectCachePreset(mode.value, draft.value));
const presetDesc = computed(() => {
  const k = activePreset.value;
  if (k && presets.value[k]) return presets.value[k].desc;
  return isSmart.value
    ? '自定义策略：当前参数已手动调整，点击底部「保存并热生效」即可仅重载 SmartDNS。'
    : '自定义档位：当前参数已手动微调，点击底部「保存并热生效」后立即生效。';
});

const parsedNocacheList = computed(() => parseNocacheDomains(nocacheText.value, isSmart.value ? 0 : 8));
const parsedNocacheSet = computed(() => new Set(parsedNocacheList.value));
const cacheOn = computed(() => draft.value.enable === 1 && draft.value.size > 0);
const verdictOn = computed(() => !isSmart.value && draft.value.verdict_enable === 1 && draft.value.verdict_size > 0);

function hydrate() {
  const snap = pagesHost.value?.getDnsSnapshot?.() || {};
  activeTab.value = 'settings';
  viewerMode.value = isSmart.value ? 'audit' : 'dns';
  viewerFilter.value = 'all';
  viewerGroup.value = 'all';
  viewerQuery.value = '';
  viewData.value = null;
  pendingConfirm.value = null;
  feedback.value = { tone: '', text: '' };
  clearOverlay();
  if (isSmart.value) {
    draft.value = normalizeCacheCfg('smartdns', snap.smrtCacheCfg || SMARTDNS_CACHE_DEFAULTS);
    nocacheText.value = String(snap.smrtNocache ?? '');
  } else {
    draft.value = normalizeCacheCfg('chinadns', snap.chngCacheCfg || CHINADNS_CACHE_DEFAULTS);
    nocacheText.value = String(snap.chngNocache ?? '');
  }
}

watch(
  () => [isOpen.value, mode.value],
  ([open]) => {
    if (open) hydrate();
    else clearOverlay();
  },
  { immediate: true }
);

function applyPreset(key) {
  const p = presets.value[key];
  if (!p) return;
  draft.value = { ...p.cfg };
}

function toggleCacheEnable(ev) {
  const checked = Boolean(ev.target?.checked);
  draft.value.enable = checked ? 1 : 0;
  if (checked && (!draft.value.size || draft.value.size <= 0)) {
    draft.value.size = 4096;
  }
}

function toggleVerdictEnable(ev) {
  const checked = Boolean(ev.target?.checked);
  draft.value.verdict_enable = checked ? 1 : 0;
  if (checked && (!draft.value.verdict_size || draft.value.verdict_size <= 0)) {
    draft.value.verdict_size = 4096;
  }
}

function toggleQuickDomain(domain) {
  const list = parsedNocacheList.value.slice();
  const idx = list.indexOf(domain);
  if (idx === -1) {
    const base = String(nocacheText.value || '').replace(/\s+$/, '');
    nocacheText.value = base ? `${base}\n${domain}` : domain;
  } else {
    const lines = String(nocacheText.value || '').split(/\r?\n/).filter((ln) => {
      const cleaned = ln.replace(/#.*/, '').trim().replace(/^\*\./, '').replace(/^\./, '').replace(/\.$/, '').toLowerCase();
      return cleaned !== domain;
    });
    nocacheText.value = lines.join('\n');
  }
}

function isDomainExcluded(dom) {
  const low = String(dom || '').toLowerCase();
  if (parsedNocacheSet.value.has(low)) return true;
  for (const item of parsedNocacheList.value) {
    if (low.length > item.length && low.endsWith(`.${item}`)) return true;
  }
  return false;
}

function addDomainFromViewer(domain) {
  const d = String(domain || '').trim().toLowerCase();
  if (!d || parsedNocacheSet.value.has(d)) return;
  const base = String(nocacheText.value || '').replace(/\s+$/, '');
  nocacheText.value = base ? `${base}\n${d}` : d;
  setFeedback('success', `已将 ${d} 加入不缓存列表，点击底部「保存并热生效」后永久跳过缓存。`);
}

async function loadCacheView() {
  if (!pagesHost.value?.readDnsCache) return;
  viewLoading.value = true;
  try {
    const res = await pagesHost.value.readDnsCache(mode.value);
    viewData.value = res || { running: false };
  } catch {
    viewData.value = { running: false, error: true };
  } finally {
    viewLoading.value = false;
  }
}

function switchTab(tab) {
  activeTab.value = tab;
  pendingConfirm.value = null;
  if (tab === 'viewer' && !viewData.value && !viewLoading.value) {
    loadCacheView();
  }
}

const ipGeoMap = computed(() => viewData.value?.ip_geo || {});

function getGeoBadge(resultText) {
  const raw = String(resultText || '').trim();
  if (!raw || raw === '-') return null;
  const firstIp = raw.split(',')[0].trim();
  const geo = ipGeoMap.value[firstIp] || '';
  if (geo === 'cn') return { cls: 'is-cn', label: '国内' };
  if (geo === 'overseas') return { cls: 'is-overseas', label: '海外' };
  if (geo === 'lan') return { cls: 'is-lan', label: '内网' };
  return null;
}

const viewerRows = computed(() => {
  const d = viewData.value || {};
  const q = viewerQuery.value.trim().toLowerCase();
  if (isSmart.value) {
    const isSnap = viewerMode.value === 'snapshot';
    const rows = (isSnap ? d.snapshot_entries : d.audit_entries) || [];
    return rows.filter((r) => {
      if (viewerFilter.value === 'hit' && !isSnap && r.time_ms !== 0) return false;
      if (viewerFilter.value === 'A' && r.qtype !== 'A') return false;
      if (viewerFilter.value === 'AAAA' && r.qtype !== 'AAAA') return false;
      if (!isSnap && viewerGroup.value !== 'all' && String(r.group || '').toLowerCase() !== viewerGroup.value) return false;
      if (q) {
        const hay = `${r.domain || ''} ${r.result || ''} ${r.group || ''}`.toLowerCase();
        if (!hay.includes(q)) return false;
      }
      return true;
    });
  }
  const isVerdict = viewerMode.value === 'verdict';
  const rows = (isVerdict ? d.verdict_entries : d.cache_entries) || [];
  return rows.filter((r) => {
    if (isVerdict) {
      if (viewerFilter.value === 'cn' && !r.is_china) return false;
      if (viewerFilter.value === 'gfw' && r.is_china) return false;
    } else {
      if (viewerFilter.value === 'A' && r.qtype !== 'A') return false;
      if (viewerFilter.value === 'AAAA' && r.qtype !== 'AAAA') return false;
      if (viewerFilter.value === 'stale' && Number(r.ttl) > 0) return false;
    }
    if (q) {
      const hay = `${r.domain || ''} ${r.result || ''}`.toLowerCase();
      if (!hay.includes(q)) return false;
    }
    return true;
  });
});

function requestFlush() {
  pendingConfirm.value = {
    kind: 'flush',
    title: isSmart.value ? '确认清空 SmartDNS 全部缓存？' : '确认清空 ChinaDNS-NG 全部缓存？',
    detail: isSmart.value
      ? '需要短暂重启 SmartDNS（约 0.5–1 秒，不影响已有代理连接）。'
      : '需要短暂重启 ChinaDNS-NG（约 0.3–0.5 秒，不影响已有代理连接）。',
  };
}

function requestSnapshot() {
  pendingConfirm.value = {
    kind: 'snapshot',
    title: '确认导出 SmartDNS 完整内存快照？',
    detail: '导出精确剩余 TTL 需要短暂重启 SmartDNS（约 0.5–1 秒，不影响已有代理连接）。',
  };
}

async function runConfirmedAction() {
  if (!pendingConfirm.value || busy.value) return;
  const kind = pendingConfirm.value.kind;
  const engine = isSmart.value ? 'SmartDNS' : 'ChinaDNS-NG';
  pendingConfirm.value = null;
  busy.value = true;
  if (kind === 'snapshot') {
    showOverlay('loading', '正在导出 SmartDNS 内存快照…', '需要短暂重启 SmartDNS，不中断现有代理连接');
  } else {
    showOverlay('loading', `正在清空 ${engine} 缓存并重启…`, '不中断现有代理连接，请稍候…');
  }
  try {
    const res = await pagesHost.value?.actionDnsCache?.(mode.value, kind, '');
    if (res?.ok) {
      if (kind === 'snapshot') {
        viewerMode.value = 'snapshot';
        await loadCacheView();
        showOverlay('success', '已导出快照，已重启 SmartDNS', '精确剩余 TTL 快照视图已更新', 1800);
      } else {
        await loadCacheView();
        const isSavedOnly = res.result === 'ok:saved';
        showOverlay(
          'success',
          isSavedOnly ? '已清空缓存（服务当前未运行）' : `已清空缓存，已重启 ${engine}`,
          isSavedOnly ? '下次启动 DNS 服务时将以空白缓存运行' : '最新运行缓存已重置，现有代理连接未受影响',
          1800
        );
      }
    } else {
      showOverlay('error', '操作失败', res?.message || `请检查 ${engine} 运行状态后重试`, 0);
    }
  } catch (e) {
    showOverlay('error', '操作异常', e?.message || '请稍后重试', 0);
  } finally {
    busy.value = false;
  }
}

async function removeSingleChinaDnsEntry(domain) {
  if (!domain || busy.value) return;
  busy.value = true;
  try {
    const res = await pagesHost.value?.actionDnsCache?.('chinadns', 'remove', domain);
    if (res?.ok) {
      setFeedback('success', res.message || `已精准移除 ${domain} 的缓存（其余缓存保留）`);
      await loadCacheView();
    } else {
      setFeedback('error', res?.message || `移除 ${domain} 失败`);
    }
  } catch (e) {
    setFeedback('error', e?.message || '移除失败');
  } finally {
    busy.value = false;
  }
}

async function saveAndReload() {
  if (busy.value) return;
  const cfg = normalizeCacheCfg(mode.value, draft.value);
  if (cfg.ttl_max > 0 && cfg.ttl_min > cfg.ttl_max) cfg.ttl_min = cfg.ttl_max;
  const ncDomains = parseNocacheDomains(nocacheText.value, isSmart.value ? 0 : 8);
  const ncJoined = ncDomains.join('\n');
  nocacheText.value = ncJoined;
  draft.value = cfg;

  const engine = isSmart.value ? 'SmartDNS' : 'ChinaDNS-NG';
  busy.value = true;
  showOverlay('loading', `正在保存配置并重启 ${engine}…`, '正在写入缓存策略并热重载，不中断现有代理连接');
  try {
    const res = await pagesHost.value?.saveDnsCache?.(mode.value, cfg, ncJoined);
    if (res?.ok) {
      bumpPagesRefresh();
      if (activeTab.value === 'viewer') await loadCacheView();
      if (res.result === 'ok:saved') {
        showOverlay('success', `已保存，将在启动 ${engine} 时生效`, '缓存策略与不缓存域名已写入配置', 2000);
      } else {
        showOverlay('success', `已保存，已重启 ${engine}`, '最新缓存策略已热生效，现有代理连接未受影响', 2000);
      }
    } else {
      showOverlay('error', '保存失败', res?.message || '请检查服务运行状态后重试', 0);
    }
  } catch (e) {
    showOverlay('error', '保存异常', e?.message || '请稍后重试', 0);
  } finally {
    busy.value = false;
  }
}
</script>

<template>
  <Teleport to="body">
    <div v-if="isOpen" class="fss-modal-portal" :data-fss-skin="skin">
      <div class="fss-modal-mask" @click.self="!busy && closeDnsCacheModal()">
        <div
          ref="modalRef"
          class="fss-modal fss-cache-modal"
          :style="modalStyle"
          role="dialog"
          aria-modal="true"
          :aria-label="isSmart ? 'SmartDNS 缓存管理' : 'ChinaDNS-NG 缓存管理'"
          tabindex="-1"
        >
          <header class="fss-modal-head">
            <div class="fss-cache-head-left">
              <FssIcon name="database" size="md" />
              <strong>{{ isSmart ? 'SmartDNS 缓存管理' : 'ChinaDNS-NG 缓存管理' }}</strong>
              <span class="fss-badge" :class="cacheOn ? 'fss-badge--direct' : 'fss-badge--muted'">
                {{ cacheOn ? `${draft.size} 条` : '已关闭' }}
              </span>
            </div>
            <div class="fss-cache-head-right">
              <a
                v-if="isSmart"
                href="https://pymumu.github.io/smartdns/config/cache/"
                target="_blank"
                rel="noopener noreferrer"
                class="fss-cache-doc-link"
                title="查看 SmartDNS 官方缓存配置文档"
              >
                <FssIcon name="book" size="xs" />
                <span>SmartDNS 官方文档 ↗</span>
              </a>
              <button type="button" class="fss-icon-btn" :disabled="busy" aria-label="关闭" @click="closeDnsCacheModal">
                <FssIcon name="x" size="sm" />
              </button>
            </div>
          </header>

          <!-- Sub-tabs -->
          <div class="fss-cache-tabs" role="tablist">
            <button type="button" class="fss-cache-tab" :class="{ 'is-active': activeTab === 'settings' }" role="tab" @click="switchTab('settings')">
              缓存策略
            </button>
            <button type="button" class="fss-cache-tab" :class="{ 'is-active': activeTab === 'nocache' }" role="tab" @click="switchTab('nocache')">
              不缓存域名 ({{ parsedNocacheList.length }})
            </button>
            <button type="button" class="fss-cache-tab" :class="{ 'is-active': activeTab === 'viewer' }" role="tab" @click="switchTab('viewer')">
              缓存查看器
            </button>
          </div>

          <div v-if="feedback.text" class="fss-cache-banner" :class="`is-${feedback.tone || 'info'}`">
            <span>{{ feedback.text }}</span>
          </div>

          <!-- Inline confirmation bar -->
          <div v-if="pendingConfirm" class="fss-cache-confirm">
            <div class="fss-cache-confirm-txt">
              <strong>{{ pendingConfirm.title }}</strong>
              <span>{{ pendingConfirm.detail }}</span>
            </div>
            <div class="fss-cache-confirm-ops">
              <button type="button" class="fss-btn fss-btn--xs" @click="pendingConfirm = null">取消</button>
              <button type="button" class="fss-btn fss-btn--xs fss-btn--primary" @click="runConfirmedAction">确认执行</button>
            </div>
          </div>

          <div class="fss-cache-body" :class="{ 'is-viewer': activeTab === 'viewer' }">
            <!-- TAB 1: SETTINGS (Unified Vertical KV Form) -->
            <template v-if="activeTab === 'settings'">
              <div class="fss-cache-preset-bar">
                <div class="fss-cache-presets">
                  <span class="fss-cache-preset-lbl">快捷预设</span>
                  <button
                    v-for="pk in ['default', 'ddns', 'perf', 'off']"
                    :key="pk"
                    type="button"
                    class="fss-chip-btn"
                    :class="{ 'is-active': activePreset === pk }"
                    @click="applyPreset(pk)"
                  >
                    {{ presets[pk].label }}
                  </button>
                </div>
                <div class="fss-cache-preset-desc">{{ presetDesc }}</div>
              </div>

              <div class="fss-kv-band">
                <span class="fss-kv-band-left">{{ isSmart ? 'SmartDNS 内存缓存策略' : 'ChinaDNS-NG 响应缓存策略' }}</span>
                <span class="fss-kv-band-right">
                  <span class="fss-badge" :class="cacheOn ? 'fss-badge--direct' : 'fss-badge--muted'">
                    {{ cacheOn ? '已启用' : '已关闭' }}
                  </span>
                </span>
              </div>

              <div class="fss-kv-row">
                <div class="fss-kv-key">
                  <HintLabel v-if="isSmart" text="启用内存缓存" hint-key="dns_cache_enable_smart" />
                  <HintLabel v-else text="启用响应缓存" hint-key="dns_cache_enable_chng" />
                </div>
                <div class="fss-kv-val">
                  <div class="fss-kv-ctrl">
                    <label class="fss-switch">
                      <input type="checkbox" :checked="cacheOn" @change="toggleCacheEnable" />
                      <span class="fss-switch-track" />
                    </label>
                    <span class="fss-cache-inline-note">
                      {{ isSmart ? '关闭（cache-size 0）后每次解析实时查询上游' : '支持 SIGUSR1 零中断实时查看与单域名移除' }}
                    </span>
                  </div>
                </div>
              </div>

              <div class="fss-cache-params" :class="{ 'is-dimmed': !cacheOn }">
                <div class="fss-kv-row">
                  <div class="fss-kv-key"><HintLabel text="缓存条数上限" hint-key="dns_cache_size" /></div>
                  <div class="fss-kv-val">
                    <div class="fss-kv-ctrl">
                      <input v-model.number="draft.size" type="number" min="0" max="65536" class="fss-input fss-mono fss-cache-num" />
                      <button v-for="v in (isSmart ? [1024, 4096, 8192] : [2048, 4096, 8192])" :key="v" type="button" class="fss-qchip" :class="{ 'is-active': draft.size === v }" @click="draft.size = v">{{ v }}</button>
                      <span class="fss-cache-unit">0–65536</span>
                    </div>
                  </div>
                </div>

                <div v-if="isSmart" class="fss-kv-row">
                  <div class="fss-kv-key"><HintLabel text="客户端返回 TTL（秒）" hint-key="dns_cache_ttl_reply_max" /></div>
                  <div class="fss-kv-val">
                    <div class="fss-kv-ctrl">
                      <input v-model.number="draft.ttl_reply_max" type="number" min="0" max="86400" class="fss-input fss-mono fss-cache-num" />
                      <button type="button" class="fss-qchip" :class="{ 'is-active': draft.ttl_reply_max === 30 }" @click="draft.ttl_reply_max = 30">30s</button>
                      <button type="button" class="fss-qchip" :class="{ 'is-active': draft.ttl_reply_max === 60 }" @click="draft.ttl_reply_max = 60">60s</button>
                      <span class="fss-cache-unit">rr-ttl-reply-max</span>
                    </div>
                  </div>
                </div>
                <div v-else class="fss-kv-row">
                  <div class="fss-kv-key"><HintLabel text="NODATA 缓存时长（秒）" hint-key="dns_cache_nodata_ttl" /></div>
                  <div class="fss-kv-val">
                    <div class="fss-kv-ctrl">
                      <input v-model.number="draft.nodata_ttl" type="number" min="0" max="3600" class="fss-input fss-mono fss-cache-num" />
                      <button type="button" class="fss-qchip" :class="{ 'is-active': draft.nodata_ttl === 0 }" @click="draft.nodata_ttl = 0">0（关闭）</button>
                      <button type="button" class="fss-qchip" :class="{ 'is-active': draft.nodata_ttl === 60 }" @click="draft.nodata_ttl = 60">60s</button>
                    </div>
                  </div>
                </div>

                <div class="fss-kv-row">
                  <div class="fss-kv-key"><HintLabel text="最小 TTL（秒）" hint-key="dns_cache_ttl_min" /></div>
                  <div class="fss-kv-val">
                    <div class="fss-kv-ctrl">
                      <input v-model.number="draft.ttl_min" type="number" min="0" max="86400" class="fss-input fss-mono fss-cache-num" />
                      <button type="button" class="fss-qchip" :class="{ 'is-active': draft.ttl_min === 0 }" @click="draft.ttl_min = 0">0（跟随上游）</button>
                      <button type="button" class="fss-qchip" :class="{ 'is-active': draft.ttl_min === 60 }" @click="draft.ttl_min = 60">60s</button>
                    </div>
                  </div>
                </div>

                <div class="fss-kv-row">
                  <div class="fss-kv-key"><HintLabel text="最大 TTL（秒）" hint-key="dns_cache_ttl_max" /></div>
                  <div class="fss-kv-val">
                    <div class="fss-kv-ctrl">
                      <input v-model.number="draft.ttl_max" type="number" min="0" max="604800" class="fss-input fss-mono fss-cache-num" />
                      <button type="button" class="fss-qchip" :class="{ 'is-active': draft.ttl_max === 120 }" @click="draft.ttl_max = 120">2m</button>
                      <button type="button" class="fss-qchip" :class="{ 'is-active': draft.ttl_max === 600 }" @click="draft.ttl_max = 600">10m</button>
                      <button type="button" class="fss-qchip" :class="{ 'is-active': draft.ttl_max === 3600 }" @click="draft.ttl_max = 3600">1h</button>
                      <span class="fss-cache-unit">0=不限</span>
                    </div>
                  </div>
                </div>

                <template v-if="!isSmart">
                  <div class="fss-kv-row">
                    <div class="fss-kv-key"><HintLabel text="陈旧过期保留（秒）" hint-key="dns_cache_stale" /></div>
                    <div class="fss-kv-val">
                      <div class="fss-kv-ctrl">
                        <input v-model.number="draft.stale" type="number" min="0" max="604800" class="fss-input fss-mono fss-cache-num" />
                        <button type="button" class="fss-qchip" :class="{ 'is-active': draft.stale === 0 }" @click="draft.stale = 0">关</button>
                        <button type="button" class="fss-qchip" :class="{ 'is-active': draft.stale === 3600 }" @click="draft.stale = 3600">1h</button>
                        <button type="button" class="fss-qchip" :class="{ 'is-active': draft.stale === 86400 }" @click="draft.stale = 86400">1天</button>
                        <span class="fss-cache-unit">cache-stale</span>
                      </div>
                    </div>
                  </div>

                  <div class="fss-kv-row">
                    <div class="fss-kv-key"><HintLabel text="后台预刷新阈值（%）" hint-key="dns_cache_refresh" /></div>
                    <div class="fss-kv-val">
                      <div class="fss-kv-ctrl">
                        <input v-model.number="draft.refresh" type="number" min="0" max="100" class="fss-input fss-mono fss-cache-num" />
                        <button type="button" class="fss-qchip" :class="{ 'is-active': draft.refresh === 0 }" @click="draft.refresh = 0">关</button>
                        <button type="button" class="fss-qchip" :class="{ 'is-active': draft.refresh === 20 }" @click="draft.refresh = 20">20%</button>
                        <button type="button" class="fss-qchip" :class="{ 'is-active': draft.refresh === 30 }" @click="draft.refresh = 30">30%</button>
                        <span class="fss-cache-unit">剩余 ≤ N% 自动刷新</span>
                      </div>
                    </div>
                  </div>
                </template>

                <template v-if="isSmart">
                  <div class="fss-kv-row">
                    <div class="fss-kv-key"><HintLabel text="域名预取 (prefetch)" hint-key="dns_cache_prefetch" /></div>
                    <div class="fss-kv-val">
                      <div class="fss-kv-ctrl">
                        <label class="fss-switch">
                          <input type="checkbox" :checked="draft.prefetch === 1" @change="draft.prefetch = $event.target.checked ? 1 : 0" />
                          <span class="fss-switch-track" />
                        </label>
                        <span class="fss-cache-inline-note">高频域名到期前后台刷新，保持零延迟命中</span>
                      </div>
                    </div>
                  </div>

                  <div class="fss-kv-row">
                    <div class="fss-kv-key"><HintLabel text="乐观过期缓存" hint-key="dns_cache_serve_expired" /></div>
                    <div class="fss-kv-val">
                      <div class="fss-kv-ctrl">
                        <label class="fss-switch">
                          <input type="checkbox" :checked="draft.serve_expired === 1" @change="draft.serve_expired = $event.target.checked ? 1 : 0" />
                          <span class="fss-switch-track" />
                        </label>
                        <span class="fss-cache-inline-note">serve-expired · 对 DDNS 极敏感时可关闭</span>
                      </div>
                    </div>
                  </div>

                  <template v-if="draft.serve_expired === 1">
                    <div class="fss-kv-row">
                      <div class="fss-kv-key"><HintLabel text="过期保留时间（秒）" hint-key="dns_cache_serve_expired_ttl" /></div>
                      <div class="fss-kv-val">
                        <div class="fss-kv-ctrl">
                          <input v-model.number="draft.serve_expired_ttl" type="number" min="0" max="604800" class="fss-input fss-mono fss-cache-num" />
                          <button type="button" class="fss-qchip" :class="{ 'is-active': draft.serve_expired_ttl === 600 }" @click="draft.serve_expired_ttl = 600">10m</button>
                          <button type="button" class="fss-qchip" :class="{ 'is-active': draft.serve_expired_ttl === 3600 }" @click="draft.serve_expired_ttl = 3600">1h</button>
                          <button type="button" class="fss-qchip" :class="{ 'is-active': draft.serve_expired_ttl === 86400 }" @click="draft.serve_expired_ttl = 86400">1天</button>
                        </div>
                      </div>
                    </div>

                    <div class="fss-kv-row">
                      <div class="fss-kv-key"><HintLabel text="过期应答 TTL（秒）" hint-key="dns_cache_serve_expired_reply_ttl" /></div>
                      <div class="fss-kv-val">
                        <div class="fss-kv-ctrl">
                          <input v-model.number="draft.serve_expired_reply_ttl" type="number" min="0" max="3600" class="fss-input fss-mono fss-cache-num" />
                          <button type="button" class="fss-qchip" :class="{ 'is-active': draft.serve_expired_reply_ttl === 3 }" @click="draft.serve_expired_reply_ttl = 3">3s</button>
                          <button type="button" class="fss-qchip" :class="{ 'is-active': draft.serve_expired_reply_ttl === 10 }" @click="draft.serve_expired_reply_ttl = 10">10s</button>
                        </div>
                      </div>
                    </div>
                  </template>
                </template>

                <div class="fss-kv-row">
                  <div class="fss-kv-key"><HintLabel text="跨重启保留缓存" hint-key="dns_cache_persist" /></div>
                  <div class="fss-kv-val">
                    <div class="fss-kv-ctrl">
                      <label class="fss-switch">
                        <input type="checkbox" :checked="draft.persist === 1" @change="draft.persist = $event.target.checked ? 1 : 0" />
                        <span class="fss-switch-track" />
                      </label>
                      <span class="fss-cache-inline-note">{{ isSmart ? 'cache-persist' : 'cache-db' }} · 保存至 /tmp（DDNS 场景建议关闭）</span>
                    </div>
                  </div>
                </div>
              </div>

              <!-- ChinaDNS-NG Verdict Cache -->
              <template v-if="!isSmart">
                <div class="fss-kv-band">
                  <span class="fss-kv-band-left"><HintLabel text="分流判决缓存 (verdict-cache)" hint-key="dns_cache_verdict" /></span>
                  <span class="fss-kv-band-right">
                    <span class="fss-badge" :class="verdictOn ? 'fss-badge--direct' : 'fss-badge--muted'">
                      {{ verdictOn ? `${draft.verdict_size} 条` : '已关闭' }}
                    </span>
                  </span>
                </div>

                <div class="fss-kv-row">
                  <div class="fss-kv-key"><HintLabel text="启用判决缓存" hint-key="dns_cache_verdict" /></div>
                  <div class="fss-kv-val">
                    <div class="fss-kv-ctrl">
                      <label class="fss-switch">
                        <input type="checkbox" :checked="verdictOn" @change="toggleVerdictEnable" />
                        <span class="fss-switch-track" />
                      </label>
                      <span class="fss-cache-inline-note">缓存未知域名的「大陆 / 海外」归属判决</span>
                    </div>
                  </div>
                </div>

                <template v-if="verdictOn">
                  <div class="fss-kv-row">
                    <div class="fss-kv-key"><HintLabel text="判决缓存容量" hint-key="dns_cache_verdict_size" /></div>
                    <div class="fss-kv-val">
                      <div class="fss-kv-ctrl">
                        <input v-model.number="draft.verdict_size" type="number" min="0" max="65536" class="fss-input fss-mono fss-cache-num" />
                        <button type="button" class="fss-qchip" :class="{ 'is-active': draft.verdict_size === 2048 }" @click="draft.verdict_size = 2048">2048</button>
                        <button type="button" class="fss-qchip" :class="{ 'is-active': draft.verdict_size === 4096 }" @click="draft.verdict_size = 4096">4096</button>
                        <button type="button" class="fss-qchip" :class="{ 'is-active': draft.verdict_size === 8192 }" @click="draft.verdict_size = 8192">8192</button>
                        <span class="fss-cache-unit">0–65536</span>
                      </div>
                    </div>
                  </div>

                  <div class="fss-kv-row">
                    <div class="fss-kv-key"><HintLabel text="跨重启保留判决" hint-key="dns_cache_verdict_persist" /></div>
                    <div class="fss-kv-val">
                      <div class="fss-kv-ctrl">
                        <label class="fss-switch">
                          <input type="checkbox" :checked="draft.verdict_persist === 1" @change="draft.verdict_persist = $event.target.checked ? 1 : 0" />
                          <span class="fss-switch-track" />
                        </label>
                        <span class="fss-cache-inline-note fss-mono">/tmp/chinadns_verdict_cache.db</span>
                      </div>
                    </div>
                  </div>
                </template>
              </template>
            </template>

            <!-- TAB 2: NO-CACHE DOMAINS -->
            <template v-else-if="activeTab === 'nocache'">
              <div class="fss-kv-band">
                <span class="fss-kv-band-left">快捷添加常见 DDNS 域名后缀</span>
              </div>
              <div class="fss-kv-block">
                <div class="fss-cache-presets">
                  <button
                    v-for="dom in NOCACHE_QUICK_DOMAINS"
                    :key="dom"
                    type="button"
                    class="fss-chip-btn"
                    :class="{ 'is-active': parsedNocacheSet.has(dom) }"
                    @click="toggleQuickDomain(dom)"
                  >
                    {{ parsedNocacheSet.has(dom) ? '✓ ' : '+ ' }}{{ dom }}
                  </button>
                </div>
              </div>

              <div class="fss-kv-band">
                <span class="fss-kv-band-left"><HintLabel text="自定义不缓存域名列表" hint-key="dns_cache_nocache" /></span>
                <span class="fss-kv-band-right">
                  <span class="fss-badge fss-badge--muted">{{ parsedNocacheList.length }} 条</span>
                  <button v-if="nocacheText.trim()" type="button" class="fss-form-btn fss-form-btn--sm" @click="nocacheText = ''">清空列表</button>
                </span>
              </div>
              <div class="fss-kv-block">
                <div class="fss-cache-card-desc">
                  每行一个根域名（自动匹配其全部子域名，支持 # 注释），点击「保存并热生效」后永久跳过缓存。
                </div>
                <textarea
                  v-model="nocacheText"
                  class="fss-textarea fss-mono"
                  rows="10"
                  spellcheck="false"
                  autocomplete="off"
                  data-1p-ignore="true"
                  data-lpignore="true"
                  data-bwignore="true"
                  placeholder="# 每行填写一个不缓存的域名&#10;asuscomm.com&#10;ddns.example.com"
                />
              </div>
            </template>

            <!-- TAB 3: CACHE VIEWER -->
            <template v-else>
              <div class="fss-viewer-toolbar">
                <div class="fss-viewer-modes">
                  <template v-if="isSmart">
                    <button type="button" class="fss-chip-btn" :class="{ 'is-active': viewerMode === 'audit' }" @click="viewerMode = 'audit'; viewerFilter = 'all'">
                      实时解析视图 ({{ viewData?.audit_entries?.length || 0 }})
                    </button>
                    <button type="button" class="fss-chip-btn" :class="{ 'is-active': viewerMode === 'snapshot' }" @click="viewerMode = 'snapshot'; viewerFilter = 'all'">
                      精确 TTL 快照 ({{ viewData?.snapshot_entries?.length || 0 }})
                    </button>
                  </template>
                  <template v-else>
                    <button type="button" class="fss-chip-btn" :class="{ 'is-active': viewerMode === 'dns' }" @click="viewerMode = 'dns'; viewerFilter = 'all'">
                      DNS 响应缓存 ({{ viewData?.cache_entries?.length || 0 }})
                    </button>
                    <button type="button" class="fss-chip-btn" :class="{ 'is-active': viewerMode === 'verdict' }" @click="viewerMode = 'verdict'; viewerFilter = 'all'">
                      分流判决缓存 ({{ viewData?.verdict_entries?.length || 0 }})
                    </button>
                  </template>
                </div>

                <div class="fss-viewer-actions">
                  <button v-if="isSmart" type="button" class="fss-btn fss-btn--xs" :disabled="busy" @click="requestSnapshot">
                    <FssIcon name="download" size="xs" /><span>导出快照</span>
                  </button>
                  <button type="button" class="fss-btn fss-btn--xs fss-btn--danger" :disabled="busy" @click="requestFlush">
                    <FssIcon name="trash" size="xs" /><span>清空缓存</span>
                  </button>
                  <button type="button" class="fss-btn fss-btn--xs" :disabled="viewLoading" @click="loadCacheView">
                    <FssIcon name="sync" size="xs" /><span>{{ viewLoading ? '读取中…' : '刷新' }}</span>
                  </button>
                </div>
              </div>

              <div class="fss-viewer-filters">
                <input
                  v-model="viewerQuery"
                  type="text"
                  class="fss-input fss-viewer-search"
                  placeholder="搜索域名或解析 IP..."
                  autocomplete="off"
                  data-1p-ignore="true"
                  data-lpignore="true"
                />
                <div class="fss-viewer-chips">
                  <button type="button" class="fss-qchip" :class="{ 'is-active': viewerFilter === 'all' && viewerGroup === 'all' }" @click="viewerFilter = 'all'; viewerGroup = 'all'">全部</button>
                  <template v-if="isSmart">
                    <button v-if="viewerMode === 'audit'" type="button" class="fss-qchip" :class="{ 'is-active': viewerFilter === 'hit' }" @click="viewerFilter = 'hit'">缓存 0ms</button>
                    <button type="button" class="fss-qchip" :class="{ 'is-active': viewerFilter === 'A' }" @click="viewerFilter = 'A'">A</button>
                    <button type="button" class="fss-qchip" :class="{ 'is-active': viewerFilter === 'AAAA' }" @click="viewerFilter = 'AAAA'">AAAA</button>
                    <button v-if="viewerMode === 'audit'" type="button" class="fss-qchip" :class="{ 'is-active': viewerGroup === 'chn' }" @click="viewerGroup = viewerGroup === 'chn' ? 'all' : 'chn'">chn</button>
                    <button v-if="viewerMode === 'audit'" type="button" class="fss-qchip" :class="{ 'is-active': viewerGroup === 'gfw' }" @click="viewerGroup = viewerGroup === 'gfw' ? 'all' : 'gfw'">gfw</button>
                  </template>
                  <template v-else-if="viewerMode === 'dns'">
                    <button type="button" class="fss-qchip" :class="{ 'is-active': viewerFilter === 'A' }" @click="viewerFilter = 'A'">A</button>
                    <button type="button" class="fss-qchip" :class="{ 'is-active': viewerFilter === 'AAAA' }" @click="viewerFilter = 'AAAA'">AAAA</button>
                    <button type="button" class="fss-qchip" :class="{ 'is-active': viewerFilter === 'stale' }" @click="viewerFilter = 'stale'">陈旧</button>
                  </template>
                  <template v-else>
                    <button type="button" class="fss-qchip" :class="{ 'is-active': viewerFilter === 'cn' }" @click="viewerFilter = 'cn'">大陆直连</button>
                    <button type="button" class="fss-qchip" :class="{ 'is-active': viewerFilter === 'gfw' }" @click="viewerFilter = 'gfw'">海外代理</button>
                  </template>
                </div>
              </div>

              <div class="fss-viewer-table-wrap">
                <table class="fss-viewer-table">
                  <thead>
                    <tr v-if="isSmart && viewerMode === 'snapshot'">
                      <th>域名</th>
                      <th style="width:54px;">类型</th>
                      <th>解析结果</th>
                      <th style="width:76px;">剩余 TTL</th>
                      <th style="width:66px;">耗时</th>
                      <th style="width:82px;">操作</th>
                    </tr>
                    <tr v-else-if="isSmart">
                      <th>域名</th>
                      <th style="width:54px;">类型</th>
                      <th>解析结果</th>
                      <th style="width:56px;">分组</th>
                      <th style="width:78px;">状态</th>
                      <th style="width:82px;">操作</th>
                    </tr>
                    <tr v-else-if="viewerMode === 'verdict'">
                      <th>域名</th>
                      <th style="width:94px;">分流判决</th>
                      <th style="width:132px;">操作</th>
                    </tr>
                    <tr v-else>
                      <th>域名</th>
                      <th style="width:54px;">类型</th>
                      <th>解析结果</th>
                      <th style="width:78px;">剩余 TTL</th>
                      <th style="width:132px;">操作</th>
                    </tr>
                  </thead>
                  <tbody>
                    <tr v-if="!viewerRows.length">
                      <td :colspan="viewerMode === 'verdict' ? 3 : (isSmart ? 6 : 5)" class="fss-viewer-empty">
                        {{ viewLoading
                          ? '正在读取缓存数据…'
                          : (viewData && !viewData.running
                            ? `${isSmart ? 'SmartDNS' : 'ChinaDNS-NG'} 当前未运行，启动后可查看缓存记录。`
                            : (isSmart && viewerMode === 'snapshot'
                              ? '暂无缓存快照，可点击右上角「导出快照」获取精确剩余 TTL。'
                              : '当前筛选条件下暂无缓存记录。')) }}
                      </td>
                    </tr>
                    <tr v-for="(item, idx) in viewerRows" :key="`${item.domain}_${item.qtype || ''}_${idx}`">
                      <td class="fss-mono fss-ellipsis" :title="item.domain">{{ item.domain }}</td>
                      <template v-if="!isSmart && viewerMode === 'verdict'">
                        <td>
                          <span class="fss-badge" :class="item.is_china ? 'fss-badge--direct' : 'fss-badge--proxy'">
                            {{ item.is_china ? '大陆直连' : '海外代理' }}
                          </span>
                        </td>
                      </template>
                      <template v-else>
                        <td>
                          <span class="fss-badge" :class="item.qtype === 'A' ? 'fss-badge--proxy' : item.qtype === 'AAAA' ? 'fss-badge--purple' : 'fss-badge--muted'">
                            {{ item.qtype || '-' }}
                          </span>
                        </td>
                        <td class="fss-mono fss-ellipsis" :title="item.result || ''">
                          <span v-if="getGeoBadge(item.result)" class="fss-geo-pill" :class="getGeoBadge(item.result).cls">
                            {{ getGeoBadge(item.result).label }}
                          </span>
                          <span>{{ item.result || (item.rcode === 3 ? 'NXDOMAIN' : item.rcode === 0 ? 'NODATA' : '-') }}</span>
                        </td>
                        <template v-if="isSmart && viewerMode === 'snapshot'">
                          <td><span class="fss-badge fss-badge--muted">{{ formatCacheTtl(item.ttl, false) }}</span></td>
                          <td class="fss-mono">{{ (!item.speed || item.speed === '-0.1ms' || item.speed === '0.0ms') ? '-' : item.speed }}</td>
                        </template>
                        <template v-else-if="isSmart">
                          <td class="fss-mono">{{ item.group || '-' }}</td>
                          <td>
                            <span class="fss-badge" :class="item.time_ms === 0 ? 'fss-badge--direct' : 'fss-badge--muted'">
                              {{ item.time_ms === 0 ? '缓存 0ms' : (item.time_ms >= 0 ? `${item.time_ms}ms` : '查询') }}
                            </span>
                          </td>
                        </template>
                        <template v-else>
                          <td>
                            <span class="fss-badge" :class="Number(item.ttl) > 0 ? 'fss-badge--muted' : 'fss-badge--warn'">
                              {{ formatCacheTtl(item.ttl, true) }}
                            </span>
                          </td>
                        </template>
                      </template>
                      <td>
                        <div class="fss-row-ops">
                          <button
                            v-if="!isSmart"
                            type="button"
                            class="fss-mini-btn is-danger"
                            :disabled="busy"
                            title="精准移除此域名缓存（保留其他缓存）"
                            @click="removeSingleChinaDnsEntry(item.domain)"
                          >移除</button>
                          <span v-if="isDomainExcluded(item.domain)" class="fss-mini-tag">已不缓存</span>
                          <button
                            v-else
                            type="button"
                            class="fss-mini-btn"
                            title="加入不缓存列表"
                            @click="addDomainFromViewer(item.domain)"
                          >+ 不缓存</button>
                        </div>
                      </td>
                    </tr>
                  </tbody>
                </table>
              </div>
            </template>
          </div>

          <footer class="fss-modal-foot">
            <span class="fss-cache-foot-note">保存后仅热重载 {{ isSmart ? 'SmartDNS' : 'ChinaDNS-NG' }}，不中断现有代理连接</span>
            <div class="fss-cache-foot-btns">
              <button type="button" class="fss-btn fss-btn--sm" :disabled="busy" @click="closeDnsCacheModal">关闭</button>
              <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" :disabled="busy" @click="saveAndReload">
                <FssIcon name="check" size="xs" />
                <span>{{ busy ? '执行中…' : '保存并热生效' }}</span>
              </button>
            </div>
          </footer>

          <div
            v-if="overlay.visible"
            class="fss-cache-overlay"
            :class="`is-${overlay.state}`"
            role="status"
            aria-live="polite"
            @click="dismissOverlay"
          >
            <div class="fss-cache-overlay-card" @click.stop="overlay.state === 'success' && dismissOverlay()">
              <div class="fss-cache-overlay-ico" :class="`is-${overlay.state}`">
                <span v-if="overlay.state === 'loading'" class="fss-cache-spinner" />
                <FssIcon v-else-if="overlay.state === 'success'" name="check" size="lg" />
                <FssIcon v-else name="alert" size="lg" />
              </div>
              <div class="fss-cache-overlay-title">{{ overlay.title }}</div>
              <div v-if="overlay.sub" class="fss-cache-overlay-sub">{{ overlay.sub }}</div>
              <div v-if="overlay.state === 'success'" class="fss-cache-overlay-hint">即将自动返回 · 点击任意处关闭</div>
              <button
                v-else-if="overlay.state === 'error'"
                type="button"
                class="fss-btn fss-btn--sm fss-cache-overlay-btn"
                @click="dismissOverlay"
              >
                知道了
              </button>
            </div>
          </div>
        </div>
      </div>
    </div>
  </Teleport>
</template>

<style scoped>
.fss-modal-mask {
  position: fixed;
  inset: 0;
  z-index: 100025;
  background: var(--fss-mask);
  backdrop-filter: blur(4px);
}
.fss-cache-modal {
  position: fixed;
  left: 50%;
  top: 50%;
  transform: translate(-50%, -50%);
  width: min(740px, calc(100vw - 24px));
  max-height: min(90vh, calc(100vh - 24px));
  display: flex;
  flex-direction: column;
  overflow: hidden;
  outline: none;
}
.fss-modal-head {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 11px 14px;
  border-bottom: 1px solid var(--fss-border);
}
.fss-cache-head-left {
  display: flex;
  align-items: center;
  gap: 8px;
  font-size: 14px;
  min-width: 0;
}
.fss-cache-head-right {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  flex: none;
}
.fss-cache-doc-link {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  height: 25px;
  padding: 0 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid rgba(var(--fss-brand-rgb), 0.34);
  background: rgba(var(--fss-brand-rgb), 0.13);
  color: var(--fss-brand-text);
  font-size: 11.5px;
  font-weight: 500;
  text-decoration: none;
  white-space: nowrap;
  outline: none;
  transition: background 0.15s ease, border-color 0.15s ease, color 0.15s ease;
}
.fss-cache-doc-link:hover {
  background: rgba(var(--fss-brand-rgb), 0.25);
  border-color: var(--fss-brand);
  color: #ffffff;
}
.fss-cache-doc-link:focus-visible {
  box-shadow: var(--fss-focus-ring);
}
.fss-cache-tabs {
  flex-shrink: 0;
  display: flex;
  gap: 6px;
  padding: 8px 14px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface);
}
.fss-cache-tab {
  height: 28px;
  padding: 0 12px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: transparent;
  color: var(--fss-text-2);
  font-size: 12px;
  font-weight: 500;
  cursor: pointer;
}
.fss-cache-tab.is-active {
  background: var(--fss-brand-soft);
  border-color: var(--fss-brand-border);
  color: var(--fss-brand-text);
  font-weight: 600;
}
.fss-cache-banner {
  padding: 7px 14px;
  font-size: 12px;
  border-bottom: 1px solid var(--fss-border);
}
.fss-cache-banner.is-success { background: var(--fss-direct-soft); color: var(--fss-direct-text); }
.fss-cache-banner.is-error { background: var(--fss-block-soft); color: var(--fss-block-text); }
.fss-cache-banner.is-info { background: var(--fss-proxy-soft); color: var(--fss-proxy-text); }

.fss-cache-confirm {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 9px 14px;
  background: var(--fss-warn-soft);
  border-bottom: 1px solid var(--fss-warn-border);
}
.fss-cache-confirm-txt {
  display: flex;
  flex-direction: column;
  gap: 2px;
  font-size: 12px;
  color: var(--fss-warn-text);
}
.fss-cache-confirm-ops {
  display: flex;
  gap: 6px;
  flex: none;
}

.fss-cache-body {
  flex: 1 1 auto;
  min-height: 0;
  overflow-y: auto;
  padding: 0;
  display: flex;
  flex-direction: column;
  gap: 0;
}
.fss-cache-body.is-viewer {
  padding: 12px 14px 14px;
  gap: 10px;
}
.fss-cache-preset-bar {
  padding: 10px 14px;
  display: flex;
  flex-direction: column;
  gap: 6px;
  background: var(--fss-surface);
}
.fss-cache-presets {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
}
.fss-cache-preset-lbl {
  font-size: 12px;
  font-weight: 500;
  color: var(--fss-text-2);
}
.fss-chip-btn {
  height: 25px;
  padding: 0 10px;
  border-radius: var(--fss-radius-pill);
  border: 1px solid var(--fss-border);
  background: var(--fss-btn-bg);
  color: var(--fss-text-2);
  font-size: 11.5px;
  cursor: pointer;
}
.fss-chip-btn.is-active {
  background: var(--fss-brand-soft);
  border-color: var(--fss-brand-border);
  color: var(--fss-brand-text);
  font-weight: 600;
}
.fss-cache-preset-desc {
  font-size: 11.5px;
  color: var(--fss-text-3);
  line-height: 1.45;
}
.fss-cache-params.is-dimmed {
  opacity: 0.52;
}
.fss-cache-card-desc {
  font-size: 11.5px;
  color: var(--fss-text-3);
  line-height: 1.45;
}
.fss-cache-inline-note {
  font-size: 11.5px;
  color: var(--fss-text-3);
}
.fss-cache-unit {
  font-size: 11px;
  color: var(--fss-text-3);
  margin-left: 2px;
}
.fss-cache-num {
  width: 108px;
  height: 28px;
}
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

/* Switch */
.fss-switch {
  position: relative;
  display: inline-block;
  width: 38px;
  height: 20px;
  flex: none;
  cursor: pointer;
}
.fss-switch input { opacity: 0; width: 0; height: 0; }
.fss-switch-track {
  position: absolute;
  inset: 0;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.16);
  border: 1px solid var(--fss-border-strong);
  transition: background 0.16s ease, border-color 0.16s ease;
}
.fss-switch-track::after {
  content: '';
  position: absolute;
  left: 2px;
  top: 2px;
  width: 14px;
  height: 14px;
  border-radius: 50%;
  background: #ffffff;
  transition: transform 0.16s ease;
}
.fss-switch input:checked + .fss-switch-track {
  background: var(--fss-primary-bg);
  border-color: var(--fss-primary-border);
}
.fss-switch input:checked + .fss-switch-track::after {
  transform: translateX(18px);
}

.fss-cache-nc-meta {
  display: flex;
  align-items: center;
  justify-content: space-between;
  margin-top: 8px;
  font-size: 12px;
  color: var(--fss-text-2);
}

/* Viewer */
.fss-viewer-toolbar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}
.fss-viewer-modes,
.fss-viewer-actions,
.fss-viewer-chips {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
}
.fss-viewer-filters {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
}
.fss-viewer-search {
  flex: 1 1 200px;
  height: 28px;
}
.fss-viewer-table-wrap {
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  overflow: auto;
  max-height: 330px;
  background: var(--fss-surface-2);
}
.fss-viewer-table {
  width: 100%;
  border-collapse: collapse;
  table-layout: fixed;
  font-size: 12px;
}
.fss-viewer-table th {
  position: sticky;
  top: 0;
  z-index: 1;
  text-align: left;
  padding: 7px 8px;
  background: var(--fss-modal-bg);
  color: var(--fss-text-2);
  border-bottom: 1px solid var(--fss-border);
  font-weight: 600;
}
.fss-viewer-table td {
  padding: 6px 8px;
  border-bottom: 1px solid var(--fss-border);
  vertical-align: middle;
}
.fss-viewer-empty {
  text-align: center;
  padding: 26px 12px !important;
  color: var(--fss-text-3);
}
.fss-ellipsis {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.fss-geo-pill {
  display: inline-block;
  margin-right: 5px;
  padding: 0 5px;
  border-radius: var(--fss-radius-sm);
  font-size: 10px;
  font-family: var(--fss-font);
  vertical-align: middle;
}
.fss-geo-pill.is-cn { background: var(--fss-direct-soft); color: var(--fss-direct-text); }
.fss-geo-pill.is-overseas { background: var(--fss-proxy-soft); color: var(--fss-proxy-text); }
.fss-geo-pill.is-lan { background: var(--fss-warn-soft); color: var(--fss-warn-text); }
.fss-row-ops {
  display: flex;
  align-items: center;
  gap: 4px;
}
.fss-mini-btn {
  height: 22px;
  padding: 0 7px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-btn-bg);
  color: var(--fss-text-2);
  font-size: 11px;
  cursor: pointer;
}
.fss-mini-btn:hover {
  border-color: var(--fss-brand-border);
  color: var(--fss-brand-text);
}
.fss-mini-btn.is-danger:hover {
  border-color: var(--fss-block-border);
  background: var(--fss-block-soft);
  color: var(--fss-block-text);
}
.fss-mini-tag {
  font-size: 11px;
  color: var(--fss-text-3);
}

.fss-modal-foot {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 10px 14px;
  border-top: 1px solid var(--fss-border);
  flex-wrap: wrap;
}
.fss-cache-foot-note {
  font-size: 11.5px;
  color: var(--fss-text-3);
}
.fss-cache-foot-btns {
  display: flex;
  gap: 8px;
}

/* Gaussian blur save / reload overlay */
.fss-cache-overlay {
  position: absolute;
  inset: 0;
  z-index: 30;
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 20px;
  background: rgba(10, 19, 28, 0.72);
  -webkit-backdrop-filter: blur(6px);
  backdrop-filter: blur(6px);
}
.fss-modal-portal[data-fss-skin="ROG"] .fss-cache-overlay {
  background: rgba(18, 6, 10, 0.76);
}
.fss-modal-portal[data-fss-skin="TUF"] .fss-cache-overlay {
  background: rgba(20, 15, 8, 0.76);
}
.fss-modal-portal[data-fss-skin="TX"] .fss-cache-overlay,
.fss-modal-portal[data-fss-skin="TS"] .fss-cache-overlay {
  background: rgba(8, 22, 27, 0.74);
}
.fss-cache-overlay.is-success,
.fss-cache-overlay.is-error {
  cursor: pointer;
}
.fss-cache-overlay-card {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 10px;
  min-width: 268px;
  max-width: min(420px, 100%);
  padding: 22px 26px 20px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border-strong);
  background: var(--fss-modal-bg);
  box-shadow: 0 18px 44px rgba(0, 0, 0, 0.48), inset 0 1px 0 rgba(255, 255, 255, 0.06);
  text-align: center;
}
.fss-cache-overlay-ico {
  width: 44px;
  height: 44px;
  border-radius: 50%;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex: none;
}
.fss-cache-overlay-ico.is-loading {
  background: rgba(var(--fss-brand-rgb), 0.12);
  border: 1px solid rgba(var(--fss-brand-rgb), 0.28);
}
.fss-cache-overlay-ico.is-success {
  background: var(--fss-direct-soft);
  border: 1px solid var(--fss-direct-border);
  color: var(--fss-direct-text);
}
.fss-cache-overlay-ico.is-error {
  background: var(--fss-block-soft);
  border: 1px solid var(--fss-block-border);
  color: var(--fss-block-text);
}
.fss-cache-spinner {
  width: 22px;
  height: 22px;
  border-radius: 50%;
  border: 2.5px solid rgba(var(--fss-brand-rgb), 0.24);
  border-top-color: var(--fss-brand);
  animation: fss-cache-spin 0.8s linear infinite;
}
.fss-cache-overlay-title {
  font-size: 14px;
  font-weight: 700;
  color: var(--fss-text);
  letter-spacing: 0.2px;
  line-height: 1.4;
}
.fss-cache-overlay-sub {
  font-size: 12px;
  color: var(--fss-text-2);
  line-height: 1.55;
}
.fss-cache-overlay-hint {
  margin-top: 2px;
  font-size: 11px;
  color: var(--fss-text-3);
}
.fss-cache-overlay-btn {
  margin-top: 4px;
  min-width: 84px;
}
@keyframes fss-cache-spin {
  to { transform: rotate(360deg); }
}
@media (prefers-reduced-motion: reduce) {
  .fss-cache-spinner { animation-duration: 1.8s; }
}
</style>
