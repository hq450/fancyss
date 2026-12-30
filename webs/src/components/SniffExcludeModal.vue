<script setup>
import { computed, onBeforeUnmount, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';
import {
  SNIFF_EXCLUDE_BUILTIN_DOMAINS,
  parseSniffExcludeDomains,
} from '../shunt/pages-utils.js';

const props = defineProps({
  open: { type: Boolean, default: false },
  skin: { type: String, default: 'ASUSWRT' },
  bridge: { type: Object, default: null },
  sniffOverrideEnabled: { type: Boolean, default: true },
  savedSniffOverride: { type: Boolean, default: true },
  pluginEnabled: { type: Boolean, default: false },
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

const parsedList = computed(() => parseSniffExcludeDomains(domainsText.value));
const builtinCount = SNIFF_EXCLUDE_BUILTIN_DOMAINS.length;
const willLiveApply = computed(() => Boolean(props.pluginEnabled && props.savedSniffOverride));

function hydrate() {
  const snap = pagesHost.value?.getAddonsSnapshot?.() || {};
  domainsText.value = String(snap.sniffExclude || '');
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

async function handleSave() {
  if (busy.value) return;
  const cleaned = parseSniffExcludeDomains(domainsText.value);
  const joined = cleaned.join('\n');
  domainsText.value = joined;

  busy.value = true;
  if (!willLiveApply.value) {
    showOverlay('loading', '正在保存排除域名…', '正在写入配置到路由器');
  }
  try {
    const res = await pagesHost.value?.saveSniffExcludeDomains?.(joined);
    if (res?.ok) {
      emit('saved', joined);
      if (res.result === 'ok:applying') {
        clearOverlay();
        emit('close');
      } else {
        showOverlay(
          'success',
          '排除域名已保存',
          props.sniffOverrideEnabled
            ? '将在启动插件并启用域名覆写后生效'
            : '请勾选「域名覆写」并点击「保存&应用」后生效',
          1900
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
          class="fss-modal fss-sniff-modal"
          :style="modalStyle"
          role="dialog"
          aria-modal="true"
          aria-label="域名覆写排除名单"
          tabindex="-1"
        >
          <header class="fss-modal-head">
            <div class="fss-sniff-head-left">
              <FssIcon name="shield" size="md" />
              <strong>域名覆写排除名单</strong>
              <span class="fss-badge fss-badge--muted">
                内置 {{ builtinCount }} 项{{ parsedList.length ? ` + 自定义 ${parsedList.length} 项` : '' }}
              </span>
            </div>
            <button type="button" class="fss-icon-btn" :disabled="busy" aria-label="关闭" @click="emit('close')">
              <FssIcon name="x" size="sm" />
            </button>
          </header>

          <div class="fss-sniff-body">
            <div v-if="!sniffOverrideEnabled" class="fss-sniff-warn">
              「域名覆写」开关当前未勾选；排除名单仍可提前保存，开启「域名覆写」后生效。
            </div>

            <!-- Section 1: Protection Scope Summary -->
            <div class="fss-kv-band">
              <span class="fss-kv-band-left">自动保护机制说明</span>
            </div>
            <div class="fss-kv-block">
              <div class="fss-sniff-desc">
                目标域名覆写默认<strong>仅对 Web / CDN 端口</strong>（<code>80</code>、<code>443</code>、<code>8080</code>、<code>8443</code>、<code>8880</code> 及 Cloudflare 备用端口）生效；非 Web 端口（如 KakaoTalk <code>995</code>、邮件 <code>465/587/993</code>、APNs <code>5223</code>、FCM <code>5228</code>、MQTT <code>8883</code> 等）、IPv6 与 <code>.cn</code> 域名均已由内核自动保留原始目标 IP。
              </div>
              <div class="fss-sniff-desc">
                排除名单用于补充跳过 <strong>443 等 Web 端口</strong>上“直连动态 IP 但共用泛用 SNI”的个别服务；<strong>命中排除后仍会照常参与本地 Xray 域名分流，仅不再改写目标 IP</strong>。
              </div>
            </div>

            <!-- Section 2: Custom Domains Textarea -->
            <div class="fss-kv-band">
              <span class="fss-kv-band-left">自定义排除域名</span>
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
              <div class="fss-sniff-desc">
                每行一条：直接写域名（如 <code>example.com</code>，自动匹配含子域名），也支持 <code>full:</code> 精确匹配、<code>keyword:</code> 子串匹配、<code>regexp:</code> 正则与 <code>#</code> 注释。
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
                placeholder="# 每行填写一条不进行目标 IP 覆写的域名或规则&#10;example.com&#10;full:api.example.net&#10;regexp:^voice[0-9]+\.game\.net$"
              />
            </div>

            <!-- Section 3: Collapsible Built-in Excluded List -->
            <div
              class="fss-kv-band fss-sniff-builtin-bar"
              role="button"
              tabindex="0"
              @click="builtinExpanded = !builtinExpanded"
              @keydown.enter.prevent="builtinExpanded = !builtinExpanded"
            >
              <span class="fss-kv-band-left">
                <span>内置默认排除（{{ builtinCount }} 项 · 兼容 OpenClash / PassWall / ShellCrash 通用名单）</span>
              </span>
              <span class="fss-kv-band-right">
                <span class="fss-sniff-toggle-txt">{{ builtinExpanded ? '收起 ▴' : '展开查看 ▾' }}</span>
              </span>
            </div>
            <div v-if="builtinExpanded" class="fss-kv-block fss-sniff-builtin-body">
              <div class="fss-sniff-builtin-list">
                <div v-for="item in SNIFF_EXCLUDE_BUILTIN_DOMAINS" :key="item.rule" class="fss-sniff-ro-row">
                  <code class="fss-sniff-ro-chip fss-mono">{{ item.rule }}</code>
                  <span class="fss-sniff-ro-note">{{ item.note }}</span>
                </div>
              </div>
            </div>
          </div>

          <footer class="fss-modal-foot">
            <span class="fss-sniff-foot-note">
              {{ willLiveApply ? '保存后将受控重启 Xray 使排除名单生效' : '仅保存配置，将在启动插件并开启域名覆写后生效' }}
            </span>
            <div class="fss-sniff-foot-ops">
              <button type="button" class="fss-btn fss-btn--sm" :disabled="busy" @click="emit('close')">关闭</button>
              <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" :disabled="busy" @click="handleSave">
                {{ busy ? '保存中…' : (willLiveApply ? '保存并应用' : '保存配置') }}
              </button>
            </div>
          </footer>

          <div v-if="overlay.visible" class="fss-sniff-overlay" @click.self="dismissOverlay">
            <div class="fss-sniff-overlay-card" :class="`is-${overlay.state}`">
              <div v-if="overlay.state === 'loading'" class="fss-sniff-spinner" />
              <div v-else-if="overlay.state === 'success'" class="fss-sniff-icon is-ok">
                <FssIcon name="check" size="md" />
              </div>
              <div v-else class="fss-sniff-icon is-err">
                <FssIcon name="x" size="md" />
              </div>
              <strong class="fss-sniff-overlay-title">{{ overlay.title }}</strong>
              <p v-if="overlay.sub" class="fss-sniff-overlay-sub">{{ overlay.sub }}</p>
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
.fss-sniff-modal {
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
.fss-sniff-head-left {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  font-size: 14px;
  min-width: 0;
}
.fss-sniff-body {
  flex: 1 1 auto;
  min-height: 0;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
}
.fss-sniff-body > .fss-kv-band:first-child {
  border-top: 0;
}
.fss-sniff-warn {
  padding: 8px 14px;
  font-size: 12px;
  color: var(--fss-warn-text);
  background: var(--fss-warn-soft);
  border-bottom: 1px solid var(--fss-warn-border);
}
.fss-sniff-desc {
  font-size: 11.5px;
  color: var(--fss-text-3);
  line-height: 1.55;
}
.fss-sniff-desc + .fss-sniff-desc {
  margin-top: 5px;
}
.fss-sniff-desc strong {
  color: var(--fss-text-2);
  font-weight: 600;
}
.fss-sniff-desc code {
  padding: 0 4px;
  border-radius: 3px;
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
  color: var(--fss-text-2);
  font-size: 11px;
}
.fss-sniff-builtin-bar {
  cursor: pointer;
  user-select: none;
}
.fss-sniff-toggle-txt {
  font-size: 11.5px;
  color: var(--fss-brand-text);
}
.fss-sniff-builtin-body {
  padding-top: 8px;
  padding-bottom: 10px;
}
.fss-sniff-builtin-list {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(260px, 1fr));
  gap: 6px 12px;
}
.fss-sniff-ro-row {
  display: flex;
  align-items: center;
  gap: 8px;
  min-width: 0;
}
.fss-sniff-ro-chip {
  font-size: 11px;
  padding: 2px 7px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
  color: var(--fss-text);
  white-space: nowrap;
}
.fss-sniff-ro-note {
  font-size: 11.5px;
  color: var(--fss-text-3);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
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
.fss-sniff-foot-note {
  font-size: 11.5px;
  color: var(--fss-text-3);
}
.fss-sniff-foot-ops {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  margin-left: auto;
}
.fss-sniff-overlay {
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
.fss-modal-portal[data-fss-skin="ROG"] .fss-sniff-overlay {
  background: rgba(18, 6, 10, 0.76);
}
.fss-modal-portal[data-fss-skin="TUF"] .fss-sniff-overlay {
  background: rgba(20, 15, 8, 0.76);
}
.fss-modal-portal[data-fss-skin="TX"] .fss-sniff-overlay,
.fss-modal-portal[data-fss-skin="TS"] .fss-sniff-overlay {
  background: rgba(8, 22, 27, 0.74);
}
.fss-sniff-overlay-card {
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
.fss-sniff-spinner {
  width: 28px;
  height: 28px;
  border-radius: 50%;
  border: 2.5px solid var(--fss-border-strong);
  border-top-color: var(--fss-brand);
  animation: fss-sn-spin 0.8s linear infinite;
}
@keyframes fss-sn-spin {
  to { transform: rotate(360deg); }
}
.fss-sniff-icon {
  width: 34px;
  height: 34px;
  border-radius: 50%;
  display: inline-flex;
  align-items: center;
  justify-content: center;
}
.fss-sniff-icon.is-ok {
  background: var(--fss-direct-soft);
  border: 1px solid var(--fss-direct-border);
  color: var(--fss-direct-text);
}
.fss-sniff-icon.is-err {
  background: var(--fss-block-soft);
  border: 1px solid var(--fss-block-border);
  color: var(--fss-block-text);
}
.fss-sniff-overlay-title {
  font-size: 13.5px;
  color: var(--fss-text);
}
.fss-sniff-overlay-sub {
  margin: 0;
  font-size: 12px;
  color: var(--fss-text-2);
  line-height: 1.5;
}
</style>
