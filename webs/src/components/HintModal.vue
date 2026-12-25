<script setup>
import { computed, nextTick, onBeforeUnmount, provide, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import HintRichText from './HintRichText.vue';
import { getHintContent } from '../shunt/hints.js';
import { HINT_SIZE_WIDTHS, normalizeHintContent, tokenizeCode } from '../shunt/hintRichText.js';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { useShuntStore } from '../shared/useShuntStore.js';

const props = defineProps({
  bridge: { type: Object, default: null },
  productionGuard: { type: Boolean, default: false },
});

const store = useShuntStore(props.bridge, props.productionGuard);
const { skin, hintModalState, closeHintModal } = store;
provide('fssSkin', skin);

const modalRef = ref(null);
const bodyRef = ref(null);
const activeTabIdx = ref(0);
const copiedKey = ref('');
let copyTimer = null;

const isOpen = computed(() => Boolean(hintModalState.value?.open));
const content = computed(() => normalizeHintContent(getHintContent(hintModalState.value?.key)));

const hasTabs = computed(() => Boolean(content.value?.tabs?.length > 1));
const activeTab = computed(() => {
  if (!hasTabs.value) return null;
  const idx = Math.min(Math.max(activeTabIdx.value, 0), content.value.tabs.length - 1);
  return content.value.tabs[idx] || content.value.tabs[0];
});
const activeBlocks = computed(() => {
  if (!content.value) return [];
  if (hasTabs.value) return activeTab.value?.blocks || [];
  return content.value.blocks || [];
});

const LANG_LABELS = {
  json: 'JSON',
  conf: 'dnsmasq / 配置',
  dnsmasq: 'dnsmasq',
  shell: '命令示例',
  sh: 'Shell',
  rule: '格式示例',
  regex: '正则示例',
  text: '文本',
};

function codeLangLabel(lang) {
  return LANG_LABELS[String(lang || 'text').toLowerCase()] || String(lang || '').toUpperCase();
}

function getCodeLines(block) {
  return tokenizeCode(block?.code || '', block?.lang || 'text');
}

async function copyCode(block, idx) {
  const text = String(block?.code || '');
  if (!text || typeof navigator === 'undefined') return;
  let ok = false;
  try {
    if (navigator.clipboard?.writeText) {
      await navigator.clipboard.writeText(text);
      ok = true;
    }
  } catch { /* fallback below */ }
  if (!ok && typeof document !== 'undefined') {
    try {
      const ta = document.createElement('textarea');
      ta.value = text;
      ta.style.position = 'fixed';
      ta.style.opacity = '0';
      document.body.appendChild(ta);
      ta.select();
      ok = document.execCommand('copy');
      document.body.removeChild(ta);
    } catch { /* ignore */ }
  }
  if (ok) {
    const key = `${activeTabIdx.value}_${idx}`;
    copiedKey.value = key;
    if (copyTimer) clearTimeout(copyTimer);
    copyTimer = setTimeout(() => {
      if (copiedKey.value === key) copiedKey.value = '';
    }, 1800);
  }
}

useModalA11y(() => isOpen.value, modalRef, () => closeHintModal());

/**
 * Center the hint modal inside the visible plugin body
 * (#FormTitle in Merlin ASP or active .fss-adv-shunt container)
 * rather than the entire browser page.
 * For tabbed hints, anchor top stably on open so switching tabs never causes jarring vertical jumps.
 */
const modalStyle = ref({});
let anchoredTopPx = null;

function findPluginBodyRect() {
  if (typeof document === 'undefined') return null;
  const candidates = [
    ...document.querySelectorAll('.fss-adv-shunt'),
    document.getElementById('FormTitle'),
    document.querySelector('table.FormTitle'),
  ].filter(Boolean);
  for (const el of candidates) {
    const r = el.getBoundingClientRect();
    if (r.width > 120 && r.height > 80) return r;
  }
  return null;
}

function updateModalPosition(keepAnchor = false) {
  if (typeof window === 'undefined' || !isOpen.value || !content.value) return;
  const vw = window.innerWidth;
  const vh = window.innerHeight;
  const rect = findPluginBodyRect();
  const modalEl = modalRef.value;
  const targetWidth = HINT_SIZE_WIDTHS[content.value.size] || HINT_SIZE_WIDTHS.md;
  const mw = modalEl ? Math.min(modalEl.offsetWidth || targetWidth, vw - 24) : Math.min(targetWidth, vw - 24);
  const mh = modalEl ? Math.min(modalEl.offsetHeight || 340, vh - 24) : Math.min(340, vh - 24);

  let cx;
  let cy;
  if (!rect) {
    cx = vw / 2;
    cy = vh / 2;
  } else {
    const visLeft = Math.max(rect.left, 12);
    const visRight = Math.min(rect.right, vw - 12);
    const visTop = Math.max(rect.top, 12);
    const visBottom = Math.min(rect.bottom, vh - 12);
    cx = visRight > visLeft ? (visLeft + visRight) / 2 : rect.left + rect.width / 2;
    cy = visBottom > visTop ? (visTop + visBottom) / 2 : rect.top + rect.height / 2;
  }

  cx = Math.max(mw / 2 + 12, Math.min(vw - mw / 2 - 12, cx));

  if (hasTabs.value) {
    // Anchor top edge stably so switching between tabs never jumps the title/tab bar up and down
    let topPx;
    if (keepAnchor && anchoredTopPx !== null) {
      topPx = anchoredTopPx;
    } else {
      const idealTop = Math.round(cy - mh / 2);
      const upperBias = Math.min(idealTop, Math.round(vh * 0.14));
      topPx = Math.max(18, Math.min(upperBias, vh - mh - 18));
      anchoredTopPx = topPx;
    }
    // Only clamp if a taller tab would clip past the bottom edge
    if (topPx + mh > vh - 16) {
      topPx = Math.max(16, vh - mh - 16);
    }
    modalStyle.value = {
      left: `${Math.round(cx)}px`,
      top: `${Math.round(topPx)}px`,
      transform: 'translateX(-50%)',
    };
    return;
  }

  cy = Math.max(mh / 2 + 12, Math.min(vh - mh / 2 - 12, cy));
  modalStyle.value = {
    left: `${Math.round(cx)}px`,
    top: `${Math.round(cy)}px`,
    transform: 'translate(-50%, -50%)',
  };
}

function selectTab(idx) {
  if (!hasTabs.value) return;
  const total = content.value.tabs.length;
  activeTabIdx.value = ((idx % total) + total) % total;
  if (bodyRef.value) bodyRef.value.scrollTop = 0;
  nextTick(() => updateModalPosition(true));
}

function onTabKeydown(e, idx) {
  if (e.key === 'ArrowRight') {
    e.preventDefault();
    selectTab(idx + 1);
  } else if (e.key === 'ArrowLeft') {
    e.preventDefault();
    selectTab(idx - 1);
  }
}

let listening = false;
function onViewportChange() {
  anchoredTopPx = null;
  updateModalPosition(false);
}
function bindResize() {
  if (listening || typeof window === 'undefined') return;
  window.addEventListener('resize', onViewportChange);
  window.addEventListener('scroll', onViewportChange, true);
  listening = true;
}
function unbindResize() {
  if (!listening || typeof window === 'undefined') return;
  window.removeEventListener('resize', onViewportChange);
  window.removeEventListener('scroll', onViewportChange, true);
  listening = false;
}

watch(
  () => [isOpen.value, hintModalState.value?.key],
  async ([open]) => {
    activeTabIdx.value = 0;
    copiedKey.value = '';
    anchoredTopPx = null;
    if (!open) {
      unbindResize();
      return;
    }
    bindResize();
    updateModalPosition(false);
    await nextTick();
    if (bodyRef.value) bodyRef.value.scrollTop = 0;
    updateModalPosition(false);
  },
  { immediate: true },
);

onBeforeUnmount(() => {
  unbindResize();
  if (copyTimer) clearTimeout(copyTimer);
});
</script>

<template>
  <Teleport to="body">
    <div v-if="isOpen && content" class="fss-modal-portal" :data-fss-skin="skin">
      <div class="fss-hint-mask" @click.self="closeHintModal">
        <div
          ref="modalRef"
          class="fss-modal fss-hint-modal"
          :class="`is-size-${content.size}`"
          :style="modalStyle"
          role="dialog"
          aria-modal="true"
          :aria-label="content.title"
          tabindex="-1"
        >
          <!-- Clean single-line header aligned with Module_tailscale.asp -->
          <header class="fss-modal-head fss-hint-head">
            <div class="fss-hint-head-title">
              <strong class="fss-hint-title">{{ content.title }}</strong>
              <span v-if="content.badge" class="fss-badge fss-badge--brand">{{ content.badge }}</span>
            </div>
            <button type="button" class="fss-hint-close" aria-label="关闭" title="关闭" @click="closeHintModal">
              &times;
            </button>
          </header>

          <!-- Optional semantic tabs for rich multi-section hints -->
          <div v-if="hasTabs" class="fss-hint-tabs" role="tablist" :aria-label="`${content.title}分类标签`">
            <button
              v-for="(tab, ti) in content.tabs"
              :key="tab.id"
              type="button"
              role="tab"
              class="fss-hint-tab"
              :class="{ 'is-active': activeTabIdx === ti }"
              :aria-selected="activeTabIdx === ti"
              @click="selectTab(ti)"
              @keydown="onTabKeydown($event, ti)"
            >
              {{ tab.label }}
            </button>
          </div>

          <!-- Editorial reading body aligned with Module_tailscale.asp .ts-help-content -->
          <div ref="bodyRef" class="fss-hint-body">
            <div class="fss-hint-doc">
              <template v-for="(blk, bi) in activeBlocks" :key="`${activeTabIdx}_${bi}`">
                <!-- Prose Paragraph -->
                <p v-if="blk.type === 'p'" class="fss-hd-p">
                  <HintRichText :text="blk.text" />
                </p>

                <!-- Accent Section Subheading -->
                <h4 v-else-if="blk.type === 'h4'" class="fss-hd-h4">
                  <HintRichText :text="blk.text" />
                </h4>

                <!-- Unordered / Ordered List (natural prose bullets, no repetitive sub-cards) -->
                <component
                  :is="blk.ordered ? 'ol' : 'ul'"
                  v-else-if="blk.type === 'list'"
                  class="fss-hd-list"
                  :class="{ 'is-ordered': blk.ordered }"
                >
                  <li v-for="(it, ii) in blk.items" :key="ii">
                    <template v-if="typeof it === 'string'">
                      <HintRichText :text="it" />
                    </template>
                    <template v-else>
                      <strong v-if="it.lead" class="fss-hd-li-lead">{{ it.lead }}：</strong>
                      <HintRichText :text="it.text" />
                    </template>
                  </li>
                </component>

                <!-- Compact Key-Value Summary Grid -->
                <dl v-else-if="blk.type === 'kv'" class="fss-hd-kv">
                  <div v-for="(it, ii) in blk.items" :key="ii" class="fss-hd-kv-row">
                    <dt class="fss-hd-kv-k">{{ it.label }}</dt>
                    <dd class="fss-hd-kv-v"><HintRichText :text="it.text" /></dd>
                  </div>
                </dl>

                <!-- Comparison Table -->
                <div v-else-if="blk.type === 'table'" class="fss-hd-table-wrap">
                  <table class="fss-hd-table">
                    <thead>
                      <tr>
                        <th v-for="(h, hi) in blk.headers" :key="hi">{{ h }}</th>
                      </tr>
                    </thead>
                    <tbody>
                      <tr v-for="(row, ri) in blk.rows" :key="ri">
                        <td v-for="(cell, ci) in row" :key="ci" :class="{ 'is-key': ci === 0 }">
                          <HintRichText :text="cell" />
                        </td>
                      </tr>
                    </tbody>
                  </table>
                </div>

                <!-- Visual Pipeline / Flow Diagram -->
                <div v-else-if="blk.type === 'flows'" class="fss-hd-flows">
                  <div v-for="(fl, fi) in blk.items" :key="fi" class="fss-hd-flow-row">
                    <span v-if="fl.label" class="fss-hd-flow-lbl">{{ fl.label }}</span>
                    <div class="fss-hd-flow-steps">
                      <template v-for="(st, si) in fl.steps" :key="si">
                        <span class="fss-hd-flow-node" :class="{ 'is-accent': si === fl.steps.length - 1 }">{{ st }}</span>
                        <span v-if="si < fl.steps.length - 1" class="fss-hd-flow-arr" aria-hidden="true">→</span>
                      </template>
                    </div>
                  </div>
                </div>

                <!-- Syntax-Highlighted Code Block with Copy Button -->
                <div v-else-if="blk.type === 'code'" class="fss-hd-codebox">
                  <div class="fss-hd-codehead">
                    <span class="fss-hd-codetitle">{{ blk.title || codeLangLabel(blk.lang) }}</span>
                    <div class="fss-hd-codeacts">
                      <span v-if="blk.title && blk.lang" class="fss-hd-codelang">{{ codeLangLabel(blk.lang) }}</span>
                      <button
                        type="button"
                        class="fss-hd-copy"
                        :class="{ 'is-copied': copiedKey === `${activeTabIdx}_${bi}` }"
                        @click="copyCode(blk, bi)"
                      >
                        {{ copiedKey === `${activeTabIdx}_${bi}` ? '已复制 ✓' : '复制' }}
                      </button>
                    </div>
                  </div>
                  <pre class="fss-hd-pre"><code><span
                    v-for="(line, li) in getCodeLines(blk)"
                    :key="li"
                    class="fss-hl-line"
                  ><span
                    v-for="(tk, ti) in line"
                    :key="ti"
                    :class="tk.cls ? `fss-hl-${tk.cls}` : null"
                  >{{ tk.text }}</span>{{ '\n' }}</span></code></pre>
                </div>

                <!-- Semantic Callout Box (Tailscale .ts-help-callout style) -->
                <div v-else-if="blk.type === 'callout'" class="fss-hd-callout" :class="`is-${blk.tone || 'info'}`">
                  <div v-if="blk.title" class="fss-hd-callout-title">{{ blk.title }}</div>
                  <p v-if="blk.text" class="fss-hd-callout-p">
                    <HintRichText :text="blk.text" />
                  </p>
                  <ul v-if="blk.items?.length" class="fss-hd-callout-list">
                    <li v-for="(ci, idx) in blk.items" :key="idx">
                      <template v-if="typeof ci === 'string'">
                        <HintRichText :text="ci" />
                      </template>
                      <template v-else>
                        <strong v-if="ci.lead">{{ ci.lead }}：</strong>
                        <HintRichText :text="ci.text" />
                      </template>
                    </li>
                  </ul>
                </div>
              </template>
            </div>
          </div>

          <!-- Clean footer aligned with Module_tailscale.asp -->
          <footer class="fss-modal-foot fss-hint-foot">
            <span v-if="hasTabs" class="fss-hint-foot-note">
              共 {{ content.tabs.length }} 个分页 · 可点击上方标签切换
            </span>
            <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="closeHintModal">我知道了</button>
          </footer>
        </div>
      </div>
    </div>
  </Teleport>
</template>

<style scoped>
.fss-hint-mask {
  position: fixed;
  inset: 0;
  z-index: 100040;
  background: var(--fss-mask);
  backdrop-filter: blur(4px);
  -webkit-backdrop-filter: blur(4px);
}

.fss-hint-modal {
  position: fixed;
  max-width: calc(100vw - 24px);
  max-height: min(86vh, 740px);
  display: flex;
  flex-direction: column;
  overflow: hidden;
  outline: none;
}

/* 4 responsive width tiers so content reads comfortably without scrolling */
.fss-hint-modal.is-size-sm { width: min(480px, calc(100vw - 24px)); }
.fss-hint-modal.is-size-md { width: min(620px, calc(100vw - 24px)); }
.fss-hint-modal.is-size-lg { width: min(740px, calc(100vw - 24px)); }
.fss-hint-modal.is-size-xl { width: min(840px, calc(100vw - 24px)); }

/* Single-line Tailscale-inspired header */
.fss-hint-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 12px 16px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  flex: none;
}

.fss-hint-head-title {
  display: flex;
  align-items: center;
  gap: 8px;
  min-width: 0;
  flex-wrap: wrap;
}

.fss-hint-title {
  font-size: 14px;
  font-weight: 700;
  color: var(--fss-text);
  line-height: 1.3;
}

.fss-hint-close {
  width: 28px;
  height: 28px;
  padding: 0;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: transparent;
  color: var(--fss-text-3);
  font-size: 17px;
  line-height: 1;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  cursor: pointer;
  flex: none;
  transition: color 0.14s ease, border-color 0.14s ease, background 0.14s ease;
}
.fss-hint-close:hover {
  color: var(--fss-text);
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
}

/* In-modal semantic tab bar */
.fss-hint-tabs {
  display: flex;
  align-items: stretch;
  gap: 2px;
  padding: 0 14px;
  border-bottom: 1px solid var(--fss-border);
  background: rgba(0, 0, 0, 0.14);
  overflow-x: auto;
  flex: none;
}

.fss-hint-tab {
  position: relative;
  height: 35px;
  padding: 0 13px;
  border: 0;
  border-bottom: 2px solid transparent;
  background: transparent;
  color: var(--fss-text-2);
  font-family: inherit;
  font-size: 12px;
  font-weight: 500;
  white-space: nowrap;
  cursor: pointer;
  transition: color 0.15s ease, border-color 0.15s ease, background 0.15s ease;
}
.fss-hint-tab:hover {
  color: var(--fss-text);
  background: rgba(255, 255, 255, 0.04);
}
.fss-hint-tab.is-active {
  color: var(--fss-brand-text);
  font-weight: 600;
  border-bottom-color: var(--fss-brand);
  background: rgba(var(--fss-brand-rgb), 0.08);
}

/* Natural editorial body */
.fss-hint-body {
  padding: 15px 18px;
  overflow-y: auto;
  flex: 1;
  min-height: 0;
  text-align: left;
  scrollbar-width: thin;
  scrollbar-color: var(--fss-thumb) transparent;
}

.fss-hint-doc {
  display: flex;
  flex-direction: column;
  gap: 10px;
  font-size: 12.5px;
  line-height: 1.66;
  color: var(--fss-text-2);
}

.fss-hd-p {
  margin: 0;
  color: var(--fss-text);
}

.fss-hd-h4 {
  margin: 4px 0 -2px;
  font-size: 13px;
  font-weight: 700;
  color: var(--fss-brand-text);
  line-height: 1.4;
}
.fss-hint-doc > .fss-hd-h4:first-child {
  margin-top: 0;
}

.fss-hd-list {
  margin: 0;
  padding-left: 18px;
  display: flex;
  flex-direction: column;
  gap: 5px;
  color: var(--fss-text-2);
}
.fss-hd-list li {
  line-height: 1.64;
}
.fss-hd-li-lead {
  color: var(--fss-text);
  font-weight: 600;
}

/* Compact KV specification grid */
.fss-hd-kv {
  margin: 0;
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  overflow: hidden;
  background: rgba(0, 0, 0, 0.14);
}
.fss-hd-kv-row {
  display: grid;
  grid-template-columns: 118px minmax(0, 1fr);
  border-bottom: 1px solid var(--fss-kv-hline);
}
.fss-hd-kv-row:last-child {
  border-bottom: 0;
}
.fss-hd-kv-k {
  margin: 0;
  padding: 7px 10px;
  background: var(--fss-kv-left-bg);
  border-right: 1px solid var(--fss-kv-vline);
  color: var(--fss-text);
  font-size: 12px;
  font-weight: 600;
  line-height: 1.5;
}
.fss-hd-kv-v {
  margin: 0;
  padding: 7px 11px;
  color: var(--fss-text-2);
  font-size: 12px;
  line-height: 1.55;
}

/* Comparison table */
.fss-hd-table-wrap {
  width: 100%;
  overflow-x: auto;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
}
.fss-hd-table {
  width: 100%;
  border-collapse: collapse;
  font-size: 12px;
}
.fss-hd-table th {
  text-align: left;
  padding: 7px 10px;
  background: var(--fss-surface-2);
  color: var(--fss-text);
  font-weight: 600;
  border-bottom: 1px solid var(--fss-border);
  white-space: nowrap;
}
.fss-hd-table td {
  padding: 7px 10px;
  color: var(--fss-text-2);
  border-bottom: 1px solid var(--fss-kv-hline);
  line-height: 1.52;
  vertical-align: top;
}
.fss-hd-table tr:last-child td {
  border-bottom: 0;
}
.fss-hd-table td.is-key {
  font-weight: 600;
  color: var(--fss-text);
  white-space: nowrap;
}

/* Visual flow pipeline */
.fss-hd-flows {
  display: flex;
  flex-direction: column;
  gap: 7px;
  padding: 9px 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: rgba(0, 0, 0, 0.16);
}
.fss-hd-flow-row {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 8px;
}
.fss-hd-flow-lbl {
  font-size: 11.5px;
  font-weight: 600;
  color: var(--fss-text-3);
  min-width: 72px;
}
.fss-hd-flow-steps {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 5px;
}
.fss-hd-flow-node {
  display: inline-flex;
  align-items: center;
  padding: 2px 8px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text);
  font-size: 11.5px;
  font-weight: 500;
  line-height: 1.45;
}
.fss-hd-flow-node.is-accent {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
}
.fss-hd-flow-arr {
  color: var(--fss-text-3);
  font-size: 12px;
  user-select: none;
}

/* Syntax-highlighted code block */
.fss-hd-codebox {
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-input-border);
  background: rgba(8, 12, 16, 0.78);
  overflow: hidden;
}
.fss-hd-codehead {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 5px 10px;
  background: rgba(255, 255, 255, 0.04);
  border-bottom: 1px solid var(--fss-kv-hline);
}
.fss-hd-codetitle {
  font-size: 11px;
  font-weight: 600;
  color: var(--fss-text-2);
}
.fss-hd-codeacts {
  display: flex;
  align-items: center;
  gap: 7px;
}
.fss-hd-codelang {
  font-size: 10.5px;
  color: var(--fss-text-3);
  font-family: var(--fss-mono);
}
.fss-hd-copy {
  height: 20px;
  padding: 0 7px;
  border-radius: 3px;
  border: 1px solid var(--fss-border);
  background: rgba(255, 255, 255, 0.05);
  color: var(--fss-text-2);
  font-family: inherit;
  font-size: 11px;
  cursor: pointer;
  transition: color 0.14s ease, border-color 0.14s ease, background 0.14s ease;
}
.fss-hd-copy:hover {
  color: var(--fss-brand-text);
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
}
.fss-hd-copy.is-copied {
  color: var(--fss-direct-text);
  border-color: var(--fss-direct-border);
  background: var(--fss-direct-soft);
}

.fss-hd-pre {
  margin: 0;
  padding: 9px 12px;
  overflow-x: auto;
  font-family: var(--fss-mono);
  font-size: 11.5px;
  line-height: 1.55;
  color: #e2e8f0;
  white-space: pre-wrap;
  overflow-wrap: anywhere;
}
.fss-hd-pre code {
  font-family: inherit;
}

/* High-contrast syntax token colors (readable across ASUSWRT / ROG / TUF / TS) */
.fss-hl-comment { color: #7e92a3; font-style: italic; }
.fss-hl-key { color: #7dd3fc; }
.fss-hl-str { color: #a7f3d0; }
.fss-hl-num { color: #fcd34d; }
.fss-hl-bool { color: #f472b6; font-weight: 600; }
.fss-hl-kw { color: #c4b5fd; font-weight: 600; }
.fss-hl-flag { color: #93c5fd; }
.fss-hl-op { color: #fb923c; font-weight: 600; }
.fss-hl-punct { color: #94a3b8; }
.fss-hl-ok { color: #4ade80; }
.fss-hl-err { color: #f87171; }

/* Semantic callout box (Tailscale .ts-help-callout) */
.fss-hd-callout {
  padding: 9px 12px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-brand-border);
  border-left-width: 3px;
  background: var(--fss-brand-soft);
  color: var(--fss-text);
  font-size: 12px;
  line-height: 1.58;
}
.fss-hd-callout.is-tip {
  border-color: var(--fss-direct-border);
  border-left-color: var(--fss-direct);
  background: var(--fss-direct-soft);
}
.fss-hd-callout.is-warn {
  border-color: var(--fss-warn-border);
  border-left-color: var(--fss-warn);
  background: var(--fss-warn-soft);
}
.fss-hd-callout.is-danger {
  border-color: var(--fss-block-border);
  border-left-color: var(--fss-block);
  background: var(--fss-block-soft);
}
.fss-hd-callout-title {
  font-weight: 700;
  margin-bottom: 3px;
  color: var(--fss-text);
}
.fss-hd-callout-p {
  margin: 0;
}
.fss-hd-callout-list {
  margin: 4px 0 0 16px;
  padding: 0;
  display: flex;
  flex-direction: column;
  gap: 3px;
}

/* Footer */
.fss-hint-foot {
  display: flex;
  align-items: center;
  justify-content: flex-end;
  gap: 10px;
  padding: 10px 16px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  flex: none;
}
.fss-hint-foot-note {
  margin-right: auto;
  font-size: 11px;
  color: var(--fss-text-3);
}

@media (max-width: 540px) {
  .fss-hint-body {
    padding: 12px 13px;
  }
  .fss-hd-kv-row {
    grid-template-columns: 1fr;
  }
  .fss-hd-kv-k {
    border-right: 0;
    border-bottom: 1px solid var(--fss-kv-hline);
    padding: 5px 10px;
  }
  .fss-hint-foot-note {
    display: none;
  }
}
</style>
