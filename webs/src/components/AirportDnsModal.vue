<script setup>
import { computed, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import { uiState, fssUi } from '../runtime/ui-state.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';

const props = defineProps({
  skin: { type: String, default: 'ASUSWRT' },
  bridge: { type: Object, default: null },
});

const state = computed(() => uiState.airportDns);
const cardRef = ref(null);
const loading = ref(false);
const error = ref('');
const data = ref(null);
const copiedKey = ref('');
let copyTimer = null;

const { modalStyle } = usePluginModalPosition(() => state.value.open, cardRef, {
  fallbackWidth: 620,
  matchViewportWidth: false,
  verticalAnchor: 'center',
  maxHeightRatio: 0.86,
  watchSources: () => `${state.value.airportId}:${loading.value}:${data.value?.items?.length || 0}`,
});

const visibleItems = computed(() => {
  const all = Array.isArray(data.value?.items) ? data.value.items : [];
  const targetId = String(state.value.airportId || '').trim().toLowerCase();
  const targetPid = String(state.value.profileId || '').trim();
  if (!targetId && !targetPid) return all;
  const matched = all.filter((it) => {
    const aid = String(it?.airportIdentity || '').trim().toLowerCase();
    const pid = String(it?.profileId || '').trim();
    if (targetId && aid === targetId) return true;
    if (targetPid && pid && pid === targetPid) return true;
    return false;
  });
  return matched.length ? matched : all;
});

const modalTitleLabel = computed(() => {
  if (state.value.label) return state.value.label;
  if (visibleItems.value.length === 1) return visibleItems.value[0].airportLabel || visibleItems.value[0].airportIdentity || '';
  return '';
});

function sourceLabel(extractor, payloadKind) {
  if (extractor === 'clash.nameserver') return '机场配置 · nameserver';
  if (extractor === 'clash.proxy-server-nameserver') return 'Clash · proxy-server-nameserver';
  if (extractor) return extractor;
  if (payloadKind === 'clash-yaml') return 'Clash YAML 自动识别';
  return '订阅自动识别';
}

function protoBadgeClass(proto) {
  const p = String(proto || '').toUpperCase();
  if (p === 'DOH') return 'is-doh';
  if (p === 'DOQ') return 'is-doq';
  if (p === 'DOT') return 'is-dot';
  return 'is-plain';
}

function protoSummary(upstreams) {
  const counts = {};
  (upstreams || []).forEach((u) => {
    const p = String(u?.proto || 'UDP').toUpperCase();
    counts[p] = (counts[p] || 0) + 1;
  });
  return Object.keys(counts).map((k) => `${counts[k]}× ${k}`).join(' · ');
}

async function loadData() {
  loading.value = true;
  error.value = '';
  try {
    let res = null;
    if (typeof props.bridge?.pagesHost?.loadAirportDns === 'function') {
      res = await props.bridge.pagesHost.loadAirportDns(props.bridge?.pagesHost?.readJsonView);
    } else if (typeof props.bridge?.pagesHost?.readJsonView === 'function') {
      res = await props.bridge.pagesHost.readJsonView('airport-dns');
    } else if (typeof window !== 'undefined' && typeof window.fssAdminRead === 'function') {
      res = await new Promise((resolve, reject) => {
        window.fssAdminRead('airport-dns', {
          success(text) {
            try { resolve(JSON.parse(text)); } catch (e) { reject(e); }
          },
          error() { reject(new Error('read_failed')); },
        });
      });
    }
    if (!res || typeof res !== 'object') {
      error.value = '未能读取机场专属 DNS 配置，请刷新重试。';
      data.value = null;
    } else {
      data.value = res;
    }
  } catch (e) {
    error.value = e?.message && e.message !== 'read_failed'
      ? `读取失败：${e.message}`
      : '读取机场专属 DNS 配置失败，请稍后重试。';
    data.value = null;
  } finally {
    loading.value = false;
  }
}

async function copyText(text, key) {
  const val = String(text || '').trim();
  if (!val) return;
  try {
    if (navigator?.clipboard?.writeText) {
      await navigator.clipboard.writeText(val);
    } else {
      const ta = document.createElement('textarea');
      ta.value = val;
      ta.setAttribute('readonly', '');
      ta.style.position = 'fixed';
      ta.style.opacity = '0';
      document.body.appendChild(ta);
      ta.select();
      document.execCommand('copy');
      document.body.removeChild(ta);
    }
    copiedKey.value = key;
    if (copyTimer) clearTimeout(copyTimer);
    copyTimer = setTimeout(() => { copiedKey.value = ''; }, 1600);
    fssUi.msg('已复制到剪贴板', { tone: 'success', time: 1800 });
  } catch {
    fssUi.msg('复制失败，请手动选中复制', { tone: 'warn', time: 2400 });
  }
}

function copyAllUpstreams(item) {
  const lines = [];
  (item.upstreams || []).forEach((u) => { if (u?.raw) lines.push(u.raw); });
  (item.policies || []).forEach((p) => { if (p?.pattern && p?.upstream) lines.push(`${p.pattern} -> ${p.upstream}`); });
  copyText(lines.join('\n'), `all:${item.airportIdentity}`);
}

function close() {
  fssUi.closeAirportDns();
}

watch(() => state.value.open, (isOpen) => {
  if (isOpen) loadData();
});
</script>

<template>
  <Teleport to="body">
    <div
      v-if="state.open"
      class="fss-modal-portal fss-adns-mask"
      :data-fss-skin="skin"
      @click.self="close"
    >
      <div
        ref="cardRef"
        class="fss-confirm-modal fss-adns-card"
        :style="modalStyle"
        role="dialog"
        aria-modal="true"
        aria-label="机场节点专属 DNS"
      >
        <div class="fss-adns-head">
          <div class="fss-adns-title-wrap">
            <span class="fss-adns-icon">
              <FssIcon name="dns" :size="15" />
            </span>
            <h3>机场节点专属 DNS</h3>
            <span v-if="modalTitleLabel" class="fss-adns-airport-tag">{{ modalTitleLabel }}</span>
          </div>
          <div class="fss-adns-head-ops">
            <button
              type="button"
              class="fss-icon-btn"
              title="刷新"
              aria-label="刷新"
              :disabled="loading"
              @click="loadData"
            >
              <FssIcon name="refresh" :size="14" />
            </button>
            <button type="button" class="fss-icon-btn" aria-label="关闭" @click="close">
              <FssIcon name="close" :size="14" />
            </button>
          </div>
        </div>

        <div class="fss-adns-body">
          <div v-if="loading && !data" class="fss-adns-state">正在读取机场专属 DNS 配置…</div>
          <div v-else-if="error" class="fss-adns-state is-err">
            <span>{{ error }}</span>
            <button type="button" class="fss-btn fss-btn--xs" @click="loadData">重试</button>
          </div>
          <div v-else-if="!visibleItems.length" class="fss-adns-state">
            当前未检测到已保存的机场专属节点 DNS 配置。若机场订阅包含私有节点 DNS，请重新执行一次「更新订阅」以自动提取。
          </div>

          <template v-else>
            <section v-for="item in visibleItems" :key="item.airportIdentity" class="fss-adns-item">
              <div class="fss-adns-item-head">
                <div class="fss-adns-item-meta">
                  <strong class="fss-adns-label">{{ state.label && visibleItems.length === 1 ? state.label : (item.airportLabel || item.airportIdentity) }}</strong>
                  <span v-if="data?.pluginEnabled && item.active" class="fss-adns-pill is-active">
                    <span class="fss-adns-dot" />
                    <span>已生效 · {{ item.activeNodeDomains }} 个节点域名</span>
                  </span>
                  <span v-else-if="!data?.pluginEnabled" class="fss-adns-pill is-muted">
                    <span class="fss-adns-dot" />
                    <span>插件未启用 · 启动后自动接管</span>
                  </span>
                  <span v-else class="fss-adns-pill is-info">
                    <span class="fss-adns-dot" />
                    <span>已识别 · 待匹配节点域名</span>
                  </span>
                </div>
                <button
                  v-if="(item.upstreams?.length || 0) + (item.policies?.length || 0) > 0"
                  type="button"
                  class="fss-btn fss-btn--xs"
                  @click="copyAllUpstreams(item)"
                >
                  <FssIcon :name="copiedKey === `all:${item.airportIdentity}` ? 'check' : 'copy'" size="xs" />
                  <span>{{ copiedKey === `all:${item.airportIdentity}` ? '已复制' : '复制全部' }}</span>
                </button>
              </div>

              <div class="fss-adns-submeta">
                <span>来源：{{ sourceLabel(item.extractor, item.payloadKind) }}</span>
                <span v-if="item.upstreams?.length">上游：{{ item.upstreams.length }} 条<template v-if="protoSummary(item.upstreams)">（{{ protoSummary(item.upstreams) }}）</template></span>
                <span v-if="item.policies?.length">按域名策略：{{ item.policies.length }} 条</span>
                <span class="fss-mono fss-adns-id" :title="`机场标识：${item.airportIdentity}`">ID: {{ item.airportIdentity }}</span>
              </div>

              <div v-if="item.upstreams?.length" class="fss-adns-list">
                <div v-for="(u, idx) in item.upstreams" :key="`${item.airportIdentity}-u-${idx}`" class="fss-adns-row">
                  <span class="fss-adns-proto fss-mono" :class="protoBadgeClass(u.proto)">{{ u.proto }}</span>
                  <code class="fss-adns-url fss-mono">{{ u.raw }}</code>
                  <button
                    type="button"
                    class="fss-adns-copy"
                    :title="copiedKey === `u:${item.airportIdentity}:${idx}` ? '已复制' : '复制上游地址'"
                    aria-label="复制"
                    @click="copyText(u.raw, `u:${item.airportIdentity}:${idx}`)"
                  >
                    <FssIcon :name="copiedKey === `u:${item.airportIdentity}:${idx}` ? 'check' : 'copy'" size="xs" />
                  </button>
                </div>
              </div>

              <div v-if="item.policies?.length" class="fss-adns-policies">
                <div class="fss-adns-subhead">按域名分流策略</div>
                <div v-for="(p, idx) in item.policies" :key="`${item.airportIdentity}-p-${idx}`" class="fss-adns-row is-policy">
                  <span class="fss-adns-proto fss-mono" :class="protoBadgeClass(p.proto)">{{ p.proto }}</span>
                  <span class="fss-adns-pat fss-mono">{{ p.pattern }}</span>
                  <span class="fss-adns-arrow">→</span>
                  <code class="fss-adns-url fss-mono">{{ p.upstream }}</code>
                  <button
                    type="button"
                    class="fss-adns-copy"
                    title="复制上游地址"
                    aria-label="复制"
                    @click="copyText(p.upstream, `p:${item.airportIdentity}:${idx}`)"
                  >
                    <FssIcon :name="copiedKey === `p:${item.airportIdentity}:${idx}` ? 'check' : 'copy'" size="xs" />
                  </button>
                </div>
              </div>
            </section>

            <div class="fss-adns-note">
              <FssIcon name="info" size="xs" />
              <span>该专属 DNS 由订阅自动提取，仅用于解析对应机场的节点服务器域名，不影响其他机场或普通上网解析；插件停用期间，依赖专属 DNS 的节点需先启用插件后再测速。</span>
            </div>
          </template>
        </div>

        <div class="fss-adns-foot">
          <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="close">知道了</button>
        </div>
      </div>
    </div>
  </Teleport>
</template>

<style scoped>
.fss-adns-mask {
  position: fixed;
  inset: 0;
  z-index: 9650;
  background: var(--fss-mask);
  backdrop-filter: blur(5px);
  -webkit-backdrop-filter: blur(5px);
}

.fss-adns-card {
  position: fixed;
  width: min(620px, calc(100vw - 24px));
  max-height: 86vh;
  display: flex;
  flex-direction: column;
  overflow: hidden;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border-strong);
  background: var(--fss-modal-bg);
  color: var(--fss-text);
  box-shadow: var(--fss-modal-shadow);
}

.fss-adns-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 11px 15px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}

.fss-adns-title-wrap {
  display: flex;
  align-items: center;
  gap: 8px;
  min-width: 0;
  flex-wrap: wrap;
}

.fss-adns-title-wrap h3 {
  margin: 0;
  font-size: 14px;
  font-weight: 600;
  color: var(--fss-text);
}

.fss-adns-icon {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 24px;
  height: 24px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-proxy-soft);
  border: 1px solid var(--fss-proxy-border);
  color: var(--fss-proxy-text);
  flex: none;
}

.fss-adns-airport-tag {
  padding: 1px 8px;
  border-radius: var(--fss-radius-pill);
  font-size: 11.5px;
  font-weight: 600;
  background: var(--fss-brand-soft);
  border: 1px solid var(--fss-brand-border);
  color: var(--fss-brand-text);
  max-width: 220px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.fss-adns-head-ops {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  flex: none;
}

.fss-adns-body {
  padding: 14px 15px;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 12px;
}

.fss-adns-state {
  padding: 20px 12px;
  text-align: center;
  font-size: 12.5px;
  color: var(--fss-text-2);
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 10px;
}
.fss-adns-state.is-err { color: var(--fss-block-text); }

.fss-adns-item {
  display: flex;
  flex-direction: column;
  gap: 8px;
  padding: 11px 12px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}

.fss-adns-item-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
}

.fss-adns-item-meta {
  display: flex;
  align-items: center;
  gap: 7px;
  flex-wrap: wrap;
  min-width: 0;
}

.fss-adns-label {
  font-size: 13px;
  font-weight: 600;
  color: var(--fss-text);
}

.fss-adns-pill {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 1px 8px;
  border-radius: var(--fss-radius-pill);
  font-size: 11px;
  font-weight: 500;
  border: 1px solid var(--fss-border);
}
.fss-adns-dot {
  width: 6px;
  height: 6px;
  border-radius: 50%;
  background: currentColor;
  flex: none;
}
.fss-adns-pill.is-active {
  background: var(--fss-direct-soft);
  border-color: var(--fss-direct-border);
  color: var(--fss-direct-text);
}
.fss-adns-pill.is-info {
  background: var(--fss-proxy-soft);
  border-color: var(--fss-proxy-border);
  color: var(--fss-proxy-text);
}
.fss-adns-pill.is-muted {
  background: var(--fss-surface);
  border-color: var(--fss-border);
  color: var(--fss-text-3);
}

.fss-adns-submeta {
  display: flex;
  flex-wrap: wrap;
  gap: 4px 12px;
  font-size: 11.5px;
  color: var(--fss-text-3);
}
.fss-adns-id {
  max-width: 100%;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.fss-adns-list,
.fss-adns-policies {
  display: flex;
  flex-direction: column;
  gap: 5px;
}

.fss-adns-subhead {
  font-size: 11.5px;
  font-weight: 600;
  color: var(--fss-text-2);
  margin-top: 2px;
}

.fss-adns-row {
  display: flex;
  align-items: center;
  gap: 7px;
  padding: 6px 8px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  min-width: 0;
}

.fss-adns-proto {
  flex: none;
  padding: 1px 6px;
  border-radius: 4px;
  font-size: 10.5px;
  font-weight: 600;
  border: 1px solid transparent;
}
.fss-adns-proto.is-doh {
  background: var(--fss-proxy-soft);
  border-color: var(--fss-proxy-border);
  color: var(--fss-proxy-text);
}
.fss-adns-proto.is-doq {
  background: var(--fss-purple-soft);
  border-color: var(--fss-purple-border);
  color: var(--fss-purple);
}
.fss-adns-proto.is-dot {
  background: var(--fss-direct-soft);
  border-color: var(--fss-direct-border);
  color: var(--fss-direct-text);
}
.fss-adns-proto.is-plain {
  background: var(--fss-surface-2);
  border-color: var(--fss-border);
  color: var(--fss-text-2);
}

.fss-adns-pat {
  font-size: 11.5px;
  color: var(--fss-brand-text);
  flex: none;
  max-width: 180px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.fss-adns-arrow {
  color: var(--fss-text-3);
  font-size: 11px;
  flex: none;
}

.fss-adns-url {
  flex: 1 1 auto;
  min-width: 0;
  font-size: 11.5px;
  color: var(--fss-text);
  word-break: break-all;
  line-height: 1.45;
  user-select: text;
}

.fss-adns-copy {
  flex: none;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 24px;
  height: 24px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-btn-bg);
  color: var(--fss-text-2);
  cursor: pointer;
}
.fss-adns-copy:hover {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
}

.fss-adns-note {
  display: flex;
  align-items: flex-start;
  gap: 7px;
  padding: 8px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-proxy-border);
  background: var(--fss-proxy-soft);
  color: var(--fss-text-2);
  font-size: 11.5px;
  line-height: 1.5;
}
.fss-adns-note :deep(svg) {
  flex: none;
  margin-top: 2px;
  color: var(--fss-proxy-text);
}

.fss-adns-foot {
  display: flex;
  align-items: center;
  justify-content: flex-end;
  gap: 8px;
  padding: 10px 15px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}

.fss-icon-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 26px;
  height: 26px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid transparent;
  background: transparent;
  color: var(--fss-text-2);
  cursor: pointer;
}
.fss-icon-btn:hover:not(:disabled) {
  background: var(--fss-surface-hover);
  color: var(--fss-text);
}
.fss-icon-btn:disabled {
  opacity: 0.45;
  cursor: not-allowed;
}

.fss-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 5px;
  padding: 5px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-btn-bg);
  color: var(--fss-text);
  font: inherit;
  font-size: 12px;
  font-weight: 500;
  cursor: pointer;
  white-space: nowrap;
}
.fss-btn:hover:not(:disabled) {
  background: var(--fss-brand-soft);
  border-color: var(--fss-brand-border);
  color: var(--fss-brand-text);
}
.fss-btn--xs { padding: 3px 8px; font-size: 11px; }
.fss-btn--sm { padding: 5px 12px; font-size: 12px; }
.fss-btn--primary {
  background: var(--fss-primary-bg);
  border-color: var(--fss-primary-border);
  color: var(--fss-primary-fg);
  font-weight: 600;
}
.fss-btn--primary:hover:not(:disabled) {
  background: var(--fss-primary-bg-hover);
  border-color: var(--fss-brand);
  color: var(--fss-primary-fg);
}
.fss-mono { font-family: var(--fss-mono); }
</style>
