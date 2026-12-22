<script setup>
import { computed, nextTick, onBeforeUnmount, provide, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import { getHintContent } from '../shunt/hints.js';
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
const isOpen = computed(() => Boolean(hintModalState.value?.open));
const content = computed(() => getHintContent(hintModalState.value?.key));

useModalA11y(() => isOpen.value, modalRef, () => closeHintModal());

/**
 * Center the hint modal vertically & horizontally inside the visible plugin body
 * (e.g. #FormTitle in Merlin ASP or the active .fss-adv-shunt container)
 * instead of the entire browser page/viewport.
 */
const modalStyle = ref({});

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

function updateModalPosition() {
  if (typeof window === 'undefined' || !isOpen.value) return;
  const vw = window.innerWidth;
  const vh = window.innerHeight;
  const rect = findPluginBodyRect();
  const modalEl = modalRef.value;
  const mw = modalEl ? Math.min(modalEl.offsetWidth || 540, vw - 24) : Math.min(540, vw - 24);
  const mh = modalEl ? Math.min(modalEl.offsetHeight || 340, vh - 24) : Math.min(340, vh - 24);

  if (!rect) {
    modalStyle.value = { left: '50%', top: '50%', transform: 'translate(-50%, -50%)' };
    return;
  }

  // Visible intersection of plugin body with viewport so the dialog is always
  // centered inside the plugin body AND stays completely reachable without scrolling.
  const visLeft = Math.max(rect.left, 12);
  const visRight = Math.min(rect.right, vw - 12);
  const visTop = Math.max(rect.top, 12);
  const visBottom = Math.min(rect.bottom, vh - 12);

  let cx = visRight > visLeft ? (visLeft + visRight) / 2 : rect.left + rect.width / 2;
  let cy = visBottom > visTop ? (visTop + visBottom) / 2 : rect.top + rect.height / 2;

  cx = Math.max(mw / 2 + 12, Math.min(vw - mw / 2 - 12, cx));
  cy = Math.max(mh / 2 + 12, Math.min(vh - mh / 2 - 12, cy));

  modalStyle.value = {
    left: `${Math.round(cx)}px`,
    top: `${Math.round(cy)}px`,
    transform: 'translate(-50%, -50%)',
  };
}

let listening = false;
function bindResize() {
  if (listening || typeof window === 'undefined') return;
  window.addEventListener('resize', updateModalPosition);
  window.addEventListener('scroll', updateModalPosition, true);
  listening = true;
}
function unbindResize() {
  if (!listening || typeof window === 'undefined') return;
  window.removeEventListener('resize', updateModalPosition);
  window.removeEventListener('scroll', updateModalPosition, true);
  listening = false;
}

watch(
  () => [isOpen.value, hintModalState.value?.key],
  async ([open]) => {
    if (!open) {
      unbindResize();
      return;
    }
    bindResize();
    updateModalPosition();
    await nextTick();
    updateModalPosition();
  },
  { immediate: true },
);

onBeforeUnmount(unbindResize);
</script>

<template>
  <Teleport to="body">
    <div v-if="isOpen && content" class="fss-modal-portal" :data-fss-skin="skin">
      <div class="fss-hint-mask" @click.self="closeHintModal">
        <div
          ref="modalRef"
          class="fss-modal fss-hint-modal"
          :style="modalStyle"
          role="dialog"
          aria-modal="true"
          :aria-label="content.title"
          tabindex="-1"
        >
          <header class="fss-modal-head fss-hint-head">
            <div class="fss-hint-head-left">
              <span class="fss-hint-ico-wrap">
                <FssIcon name="book" size="md" />
              </span>
              <div class="fss-hint-title-col">
                <div class="fss-hint-title-row">
                  <strong class="fss-hint-title">{{ content.title }}</strong>
                  <span v-if="content.badge" class="fss-badge fss-badge--proxy">{{ content.badge }}</span>
                </div>
                <div v-if="content.lead" class="fss-hint-lead">{{ content.lead }}</div>
              </div>
            </div>
            <button type="button" class="fss-icon-btn" aria-label="关闭" @click="closeHintModal">
              <FssIcon name="x" size="sm" />
            </button>
          </header>

          <div class="fss-hint-body">
            <!-- Comparison Table -->
            <div v-if="content.table" class="fss-hint-table-wrap">
              <table class="fss-hint-table">
                <thead>
                  <tr>
                    <th v-for="(h, hi) in content.table.headers" :key="hi">{{ h }}</th>
                  </tr>
                </thead>
                <tbody>
                  <tr v-for="(row, ri) in content.table.rows" :key="ri">
                    <td v-for="(cell, ci) in row" :key="ci" :class="{ 'is-key': ci === 0 }">{{ cell }}</td>
                  </tr>
                </tbody>
              </table>
            </div>

            <!-- Structured Points -->
            <div v-if="content.points?.length" class="fss-hint-points">
              <div v-for="(pt, pi) in content.points" :key="pi" class="fss-hint-pt">
                <div class="fss-hint-pt-lbl">{{ pt.label }}</div>
                <div class="fss-hint-pt-txt">{{ pt.text }}</div>
              </div>
            </div>

            <!-- Bottom Callout Tip -->
            <div v-if="content.tip" class="fss-hint-callout">
              {{ content.tip }}
            </div>
          </div>

          <footer class="fss-modal-foot fss-hint-foot">
            <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="closeHintModal">知道了</button>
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
}

.fss-hint-modal {
  position: fixed;
  width: min(560px, calc(100vw - 24px));
  max-height: min(82vh, 620px);
  display: flex;
  flex-direction: column;
  overflow: hidden;
  outline: none;
}

.fss-hint-head {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 10px;
  padding: 11px 14px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  flex: none;
}
.fss-hint-head-left {
  display: flex;
  align-items: flex-start;
  gap: 9px;
  min-width: 0;
  flex: 1;
}
.fss-hint-ico-wrap {
  width: 28px;
  height: 28px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex: none;
  margin-top: 1px;
}
.fss-hint-title-col { display: flex; flex-direction: column; gap: 3px; min-width: 0; }
.fss-hint-title-row { display: flex; align-items: center; gap: 7px; flex-wrap: wrap; }
.fss-hint-title { font-size: 13.5px; font-weight: 700; color: var(--fss-text); }
.fss-hint-lead { font-size: 11.5px; color: var(--fss-text-2); line-height: 1.45; }

.fss-hint-body {
  padding: 13px 14px;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 10px;
}

.fss-hint-points {
  display: flex;
  flex-direction: column;
  gap: 8px;
}
.fss-hint-pt {
  padding: 8px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  display: flex;
  flex-direction: column;
  gap: 3px;
}
.fss-hint-pt-lbl {
  font-size: 12px;
  font-weight: 600;
  color: var(--fss-brand-text);
}
.fss-hint-pt-txt {
  font-size: 12px;
  color: var(--fss-text-2);
  line-height: 1.55;
}

.fss-hint-table-wrap {
  width: 100%;
  overflow-x: auto;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
}
.fss-hint-table {
  width: 100%;
  border-collapse: collapse;
  font-size: 11.5px;
}
.fss-hint-table th {
  text-align: left;
  padding: 7px 9px;
  background: var(--fss-surface-2);
  color: var(--fss-text-2);
  font-weight: 600;
  border-bottom: 1px solid var(--fss-border);
  white-space: nowrap;
}
.fss-hint-table td {
  padding: 7px 9px;
  color: var(--fss-text-2);
  border-bottom: 1px solid var(--fss-border);
  line-height: 1.45;
  vertical-align: top;
}
.fss-hint-table tr:last-child td { border-bottom: 0; }
.fss-hint-table td.is-key {
  font-weight: 600;
  color: var(--fss-text);
  white-space: nowrap;
}

.fss-hint-callout {
  padding: 8px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-text);
  font-size: 11.5px;
  line-height: 1.5;
}

.fss-hint-foot {
  display: flex;
  justify-content: flex-end;
  padding: 9px 14px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  flex: none;
}
</style>
