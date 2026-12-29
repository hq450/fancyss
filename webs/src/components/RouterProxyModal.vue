<script setup>
import { computed, onBeforeUnmount, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';
import {
  ROUTER_PROXY_BUILTIN_DOMAINS,
  ROUTER_PROXY_PRESETS,
  parseRouterProxyDomains,
} from '../shunt/pages-utils.js';

const props = defineProps({
  open: { type: Boolean, default: false },
  skin: { type: String, default: 'ASUSWRT' },
  bridge: { type: Object, default: null },
  routerProxyEnabled: { type: Boolean, default: true },
  mainMode: { type: String, default: '7' },
});

const emit = defineEmits(['close', 'saved']);

const modalRef = ref(null);
const domainsText = ref('');
const builtinExpanded = ref(false);
const busy = ref(false);
const overlay = ref({ visible: false, state: 'loading', title: '', sub: '' });
let overlayTimer = null;

const pagesHost = computed(() => props.bridge?.pagesHost || null);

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

useModalA11y(() => props.open, modalRef, () => {
  if (busy.value) return;
  if (overlay.value.visible) {
    dismissOverlay();
    return;
  }
  emit('close');
});

onBeforeUnmount(() => {
  if (overlayTimer) clearTimeout(overlayTimer);
});

const { modalStyle } = usePluginModalPosition(() => props.open, modalRef, {
  fallbackWidth: 680,
  matchViewportWidth: true,
  maxWidth: 740,
  maxHeightRatio: 0.86,
  verticalAnchor: 'center',
  watchSources: () => `${builtinExpanded.value}`,
});

const parsedList = computed(() => parseRouterProxyDomains(domainsText.value));
const parsedSet = computed(() => new Set(parsedList.value));
const builtinCount = ROUTER_PROXY_BUILTIN_DOMAINS.length;

function hydrate() {
  const snap = pagesHost.value?.getAddonsSnapshot?.() || {};
  domainsText.value = String(snap.routerDomains || '');
  builtinExpanded.value = false;
  clearOverlay();
}

watch(
  () => props.open,
  (isOpen) => {
    if (isOpen) hydrate();
    else clearOverlay();
  },
  { immediate: true }
);

function isPresetActive(preset) {
  return preset.domains.every((d) => parsedSet.value.has(d));
}

function togglePreset(preset) {
  const active = isPresetActive(preset);
  if (!active) {
    const missing = preset.domains.filter((d) => !parsedSet.value.has(d));
    if (!missing.length) return;
    const base = String(domainsText.value || '').replace(/\s+$/, '');
    domainsText.value = base ? `${base}\n${missing.join('\n')}` : missing.join('\n');
  } else {
    const removeSet = new Set(preset.domains);
    const lines = String(domainsText.value || '').split(/\r?\n/).filter((ln) => {
      const normalized = parseRouterProxyDomains(ln)[0] || '';
      return !normalized || !removeSet.has(normalized);
    });
    domainsText.value = lines.join('\n');
  }
}

async function handleSave() {
  if (busy.value) return;
  const cleaned = parseRouterProxyDomains(domainsText.value);
  const joined = cleaned.join('\n');
  domainsText.value = joined;

  busy.value = true;
  showOverlay(
    'loading',
    '正在保存本机代理域名…',
    props.routerProxyEnabled && props.mainMode !== '6'
      ? '若插件正在运行，将仅热重载分流 DNS，不中断现有代理连接'
      : '正在写入配置到路由器'
  );
  try {
    const res = await pagesHost.value?.saveRouterProxyDomains?.(joined);
    if (res?.ok) {
      emit('saved', joined);
      if (res.result === 'ok:reloaded') {
        showOverlay('success', '已保存并热重载 DNS', '本机代理域名已生效，代理核心进程未中断', 1800);
      } else {
        showOverlay(
          'success',
          '本机代理域名已保存',
          props.routerProxyEnabled ? '将在启动插件或开启本机代理后生效' : '请勾选「本机代理」并点击「保存&应用」后生效',
          2000
        );
      }
    } else {
      showOverlay('error', '保存失败', res?.message || '请检查运行状态后重试', 0);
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
    <div v-if="open" class="fss-modal-portal" :data-fss-skin="skin">
      <div class="fss-modal-mask" @click.self="!busy && emit('close')">
        <div
          ref="modalRef"
          class="fss-modal fss-rproxy-modal"
          :style="modalStyle"
          role="dialog"
          aria-modal="true"
          aria-label="本机代理域名管理"
          tabindex="-1"
        >
          <header class="fss-modal-head">
            <div class="fss-rproxy-head-left">
              <FssIcon name="globe" size="md" />
              <strong>本机代理域名管理</strong>
              <span class="fss-badge fss-badge--muted">
                内置 {{ builtinCount }} 项{{ parsedList.length ? ` + 自定义 ${parsedList.length} 项` : '' }}
              </span>
            </div>
            <button type="button" class="fss-icon-btn" :disabled="busy" aria-label="关闭" @click="emit('close')">
              <FssIcon name="x" size="sm" />
            </button>
          </header>

          <div class="fss-rproxy-body">
            <div v-if="mainMode === '6'" class="fss-rproxy-warn">
              当前处于「回国模式」，本机代理会自动暂停，配置仍可提前保存。
            </div>
            <div v-else-if="!routerProxyEnabled" class="fss-rproxy-warn">
              「本机代理」开关当前未勾选；保存域名后请勾选开启并点击底部「保存&amp;应用」生效。
            </div>

            <!-- Section 1: Quick Presets -->
            <div class="fss-kv-band">
              <span class="fss-kv-band-left">快捷添加常见服务域名</span>
              <span class="fss-kv-band-right">
                <span class="fss-rproxy-band-tip">点击一键加入或移除</span>
              </span>
            </div>
            <div class="fss-kv-block">
              <div class="fss-rproxy-presets">
                <button
                  v-for="p in ROUTER_PROXY_PRESETS"
                  :key="p.id"
                  type="button"
                  class="fss-chip-btn"
                  :class="{ 'is-active': isPresetActive(p) }"
                  :title="`${p.desc}\n包含：${p.domains.join(', ')}`"
                  @click="togglePreset(p)"
                >
                  {{ isPresetActive(p) ? '✓ ' : '+ ' }}{{ p.label }}
                </button>
              </div>
              <div class="fss-rproxy-desc">
                多数环境下 Tailscale 协调服务器可直接连通，仅在受限网络下按需勾选。鼠标悬停按钮可查看对应域名。
              </div>
            </div>

            <!-- Section 2: Custom Domains Textarea -->
            <div class="fss-kv-band">
              <span class="fss-kv-band-left">自定义本机代理域名</span>
              <span class="fss-kv-band-right">
                <span class="fss-badge fss-badge--muted">{{ parsedList.length }} 条</span>
                <button
                  v-if="domainsText.trim()"
                  type="button"
                  class="fss-form-btn fss-form-btn--sm"
                  :disabled="busy"
                  @click="domainsText = ''"
                >清空列表</button>
              </span>
            </div>
            <div class="fss-kv-block">
              <div class="fss-rproxy-desc">
                每行填写一个域名（自动匹配其全部子域名，支持 # 注释，最多 8 级域名）。此列表<strong>仅对路由器本机发出的 TCP 连接（OUTPUT）生效，经主节点 / 主虚拟节点转发</strong>，与局域网设备无关；请勿添加过多无关域名。
              </div>
              <textarea
                v-model="domainsText"
                class="fss-textarea fss-mono"
                rows="7"
                spellcheck="false"
                autocomplete="off"
                data-1p-ignore="true"
                data-lpignore="true"
                data-bwignore="true"
                placeholder="# 每行填写一个需要路由器本机走代理的域名&#10;controlplane.tailscale.com&#10;login.tailscale.com&#10;api.telegram.org"
              />
            </div>

            <!-- Section 3: Collapsible Built-in rotlist -->
            <div class="fss-kv-band fss-rproxy-builtin-bar" role="button" tabindex="0" @click="builtinExpanded = !builtinExpanded" @keydown.enter.prevent="builtinExpanded = !builtinExpanded">
              <span class="fss-kv-band-left">
                <span>内置默认域名（rotlist · {{ builtinCount }} 项，已含 GitHub / Entware opkg 源等）</span>
              </span>
              <span class="fss-kv-band-right">
                <span class="fss-rproxy-toggle-txt">{{ builtinExpanded ? '收起 ▴' : '展开查看 ▾' }}</span>
              </span>
            </div>
            <div v-if="builtinExpanded" class="fss-kv-block fss-rproxy-builtin-body">
              <div class="fss-rproxy-builtin-chips">
                <span v-for="dom in ROUTER_PROXY_BUILTIN_DOMAINS" :key="dom" class="fss-rproxy-ro-chip fss-mono">{{ dom }}</span>
              </div>
            </div>
          </div>

          <footer class="fss-modal-foot">
            <span class="fss-rproxy-foot-note">仅热重载分流 DNS，不中断现有代理连接</span>
            <div class="fss-rproxy-foot-ops">
              <button type="button" class="fss-btn fss-btn--sm" :disabled="busy" @click="emit('close')">关闭</button>
              <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" :disabled="busy" @click="handleSave">
                {{ busy ? '保存中…' : '保存并热生效' }}
              </button>
            </div>
          </footer>

          <!-- Status Overlay (consistent with DnsCacheModal) -->
          <div v-if="overlay.visible" class="fss-rproxy-overlay" @click.self="dismissOverlay">
            <div class="fss-rproxy-overlay-card" :class="`is-${overlay.state}`">
              <div v-if="overlay.state === 'loading'" class="fss-rproxy-spinner" />
              <div v-else-if="overlay.state === 'success'" class="fss-rproxy-icon is-ok">
                <FssIcon name="check" size="md" />
              </div>
              <div v-else class="fss-rproxy-icon is-err">
                <FssIcon name="x" size="md" />
              </div>
              <strong class="fss-rproxy-overlay-title">{{ overlay.title }}</strong>
              <p v-if="overlay.sub" class="fss-rproxy-overlay-sub">{{ overlay.sub }}</p>
              <button
                v-if="overlay.state !== 'loading'"
                type="button"
                class="fss-btn fss-btn--sm"
                @click="dismissOverlay"
              >知道了</button>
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
  -webkit-backdrop-filter: blur(4px);
}
.fss-rproxy-modal {
  position: fixed;
  left: 50%;
  top: 50%;
  transform: translate(-50%, -50%);
  width: min(680px, calc(100vw - 24px));
  max-height: min(86vh, calc(100vh - 24px));
  display: flex;
  flex-direction: column;
  border-radius: var(--fss-radius);
  overflow: hidden;
  outline: none;
  color: var(--fss-text);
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
.fss-rproxy-head-left {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  font-size: 14px;
  min-width: 0;
}
.fss-rproxy-body {
  flex: 1 1 auto;
  min-height: 0;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
}
.fss-rproxy-body > .fss-kv-band:first-child {
  border-top: 0;
}
.fss-rproxy-warn {
  padding: 8px 14px;
  font-size: 12px;
  color: var(--fss-warn-text);
  background: var(--fss-warn-soft);
  border-bottom: 1px solid var(--fss-warn-border);
}
.fss-rproxy-band-tip {
  font-size: 11px;
  color: var(--fss-text-3);
}
.fss-rproxy-presets {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
}
.fss-chip-btn {
  height: 26px;
  padding: 0 10px;
  border-radius: var(--fss-radius-pill);
  border: 1px solid var(--fss-border);
  background: var(--fss-btn-bg);
  color: var(--fss-text-2);
  font-size: 11.5px;
  cursor: pointer;
  transition: border-color 0.14s ease, background 0.14s ease, color 0.14s ease;
}
.fss-chip-btn:hover {
  border-color: var(--fss-brand-border);
  color: var(--fss-text);
}
.fss-chip-btn.is-active {
  background: var(--fss-brand-soft);
  border-color: var(--fss-brand-border);
  color: var(--fss-brand-text);
  font-weight: 600;
}
.fss-rproxy-desc {
  font-size: 11.5px;
  color: var(--fss-text-3);
  line-height: 1.5;
}
.fss-rproxy-desc strong {
  color: var(--fss-text-2);
  font-weight: 600;
}
.fss-rproxy-builtin-bar {
  cursor: pointer;
  user-select: none;
}
.fss-rproxy-toggle-txt {
  font-size: 11.5px;
  color: var(--fss-brand-text);
}
.fss-rproxy-builtin-body {
  padding-top: 8px;
  padding-bottom: 10px;
}
.fss-rproxy-builtin-chips {
  display: flex;
  flex-wrap: wrap;
  gap: 5px;
}
.fss-rproxy-ro-chip {
  font-size: 11px;
  padding: 2px 7px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
  color: var(--fss-text-2);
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
.fss-rproxy-foot-note {
  font-size: 11.5px;
  color: var(--fss-text-3);
}
.fss-rproxy-foot-ops {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  margin-left: auto;
}

.fss-rproxy-overlay {
  position: absolute;
  inset: 0;
  z-index: 30;
  background: rgba(10, 19, 28, 0.72);
  backdrop-filter: blur(6px);
  -webkit-backdrop-filter: blur(6px);
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 20px;
}
.fss-modal-portal[data-fss-skin="ROG"] .fss-rproxy-overlay {
  background: rgba(18, 6, 10, 0.76);
}
.fss-modal-portal[data-fss-skin="TUF"] .fss-rproxy-overlay {
  background: rgba(20, 15, 8, 0.76);
}
.fss-modal-portal[data-fss-skin="TX"] .fss-rproxy-overlay,
.fss-modal-portal[data-fss-skin="TS"] .fss-rproxy-overlay {
  background: rgba(8, 22, 27, 0.74);
}
.fss-rproxy-overlay-card {
  width: min(360px, 100%);
  padding: 18px 20px;
  border-radius: var(--fss-radius);
  background: var(--fss-modal-bg);
  border: 1px solid var(--fss-border-strong);
  box-shadow: 0 12px 32px rgba(0, 0, 0, 0.45);
  display: flex;
  flex-direction: column;
  align-items: center;
  text-align: center;
  gap: 10px;
}
.fss-rproxy-spinner {
  width: 28px;
  height: 28px;
  border-radius: 50%;
  border: 2.5px solid var(--fss-border-strong);
  border-top-color: var(--fss-brand);
  animation: fss-rp-spin 0.8s linear infinite;
}
@keyframes fss-rp-spin {
  to { transform: rotate(360deg); }
}
.fss-rproxy-icon {
  width: 34px;
  height: 34px;
  border-radius: 50%;
  display: inline-flex;
  align-items: center;
  justify-content: center;
}
.fss-rproxy-icon.is-ok {
  background: var(--fss-direct-soft);
  border: 1px solid var(--fss-direct-border);
  color: var(--fss-direct-text);
}
.fss-rproxy-icon.is-err {
  background: var(--fss-block-soft);
  border: 1px solid var(--fss-block-border);
  color: var(--fss-block-text);
}
.fss-rproxy-overlay-title {
  font-size: 13.5px;
  color: var(--fss-text);
}
.fss-rproxy-overlay-sub {
  margin: 0;
  font-size: 12px;
  color: var(--fss-text-2);
  line-height: 1.5;
}
</style>
