<script setup>
import { computed, nextTick, onBeforeUnmount, ref, useId, watch } from 'vue';

const props = defineProps({
  label: { type: String, required: true },
  modelValue: { type: [Number, String], required: true },
  options: { type: Array, required: true },
  guide: Boolean,
});
const emit = defineEmits(['update:modelValue', 'guide']);
const menuId = useId();
const trigger = ref(null);
const menu = ref(null);
const open = ref(false);
const skin = ref('');
const selected = computed(() => props.options.find(o => o.value === props.modelValue));
const caption = computed(() => selected.value?.shortLabel || selected.value?.label || '请选择');
const description = computed(() => [props.label, selected.value?.label, selected.value?.subtitle].filter(Boolean).join(' · '));

// The editor scrolls inside a dialog and the gate can sit in a narrow ASP column.
// Float outside both clipping contexts, but keep the menu inside the visible column.
function position() {
  const el = trigger.value;
  const pop = menu.value;
  if (!el || !pop) return;
  const host = el.closest('.fss-modal-body, .fss-adv-shunt');
  const bounds = host.getBoundingClientRect();
  const rect = el.getBoundingClientRect();
  const bottom = Math.min(window.innerHeight, bounds.bottom);
  if (rect.bottom <= Math.max(0, bounds.top) || rect.top >= bottom || !rect.width) {
    close();
    return;
  }
  const left = Math.max(8, bounds.left + 6);
  const right = Math.min(document.documentElement.clientWidth - 8, bounds.right - 6);
  const width = Math.min(336, right - left);
  pop.style.width = width + 'px';
  pop.style.left = Math.max(left, Math.min(rect.left, right - width)) + 'px';
  const below = window.innerHeight - rect.bottom - 13;
  const above = rect.top - 13;
  const upward = below < pop.scrollHeight + 2 && above > below;
  pop.style.maxHeight = Math.max(0, upward ? above : below) + 'px';
  pop.style.top = (upward ? rect.top - pop.offsetHeight - 5 : rect.bottom + 5) + 'px';
}
function close(restore = false) {
  open.value = false;
  if (restore) trigger.value?.focus({ preventScroll: true });
}
function choose(option) {
  close(true);
  if (option.value !== props.modelValue) emit('update:modelValue', option.value);
}
function outside(event) {
  if (!trigger.value?.contains(event.target) && !menu.value?.contains(event.target)) close();
}
function focusItem(item) {
  if (!item) return;
  item.focus({ preventScroll: true });
  const pop = menu.value;
  const top = item.offsetTop - 6;
  const bottom = top + item.offsetHeight + 12;
  if (top < pop.scrollTop) pop.scrollTop = top;
  else if (bottom > pop.scrollTop + pop.clientHeight) pop.scrollTop = bottom - pop.clientHeight;
}
function onKey(event) {
  if (!open.value) return;
  if (event.key === 'Tab') {
    // Let normal tab navigation (and the editor focus trap) resume from the trigger.
    close(true);
    return;
  }
  if (!['Escape', 'ArrowUp', 'ArrowDown', 'Home', 'End'].includes(event.key)) return;
  event.preventDefault();
  event.stopPropagation();
  if (event.key === 'Escape') return close(true);
  const items = Array.from(menu.value.querySelectorAll('button:not(:disabled)'));
  if (event.key === 'Home') return focusItem(items[0]);
  if (event.key === 'End') return focusItem(items[items.length - 1]);
  const step = event.key === 'ArrowDown' ? 1 : -1;
  focusItem(items[(items.indexOf(document.activeElement) + step + items.length) % items.length]);
}
function onScroll(event) {
  if (event.target !== menu.value) position();
}
function listen(enabled) {
  const method = enabled ? 'addEventListener' : 'removeEventListener';
  window[method]('pointerdown', outside, true);
  window[method]('focusin', outside, true);
  window[method]('keydown', onKey, true);
  window[method]('scroll', onScroll, true);
  window[method]('resize', position);
}
watch(open, async visible => {
  listen(visible);
  if (!visible) return;
  skin.value = trigger.value.closest('[data-fss-skin]')?.dataset.fssSkin || 'ASUSWRT';
  await nextTick();
  if (!menu.value) return;
  position();
  if (open.value) focusItem(menu.value.querySelector('.is-active:not(:disabled)') || menu.value.querySelector('button:not(:disabled)'));
});
onBeforeUnmount(() => listen(false));
</script>

<template>
  <div class="fss-ingress-picker">
    <button
      ref="trigger"
      class="fss-ingress-trigger"
      :class="'is-' + selected?.tone"
      type="button"
      aria-haspopup="menu"
      :aria-expanded="open"
      :aria-controls="open ? menuId : undefined"
      :aria-label="label + '，' + caption"
      :title="description"
      :value="modelValue"
      @click.stop="open = !open"
      @keydown.up.down.prevent="open = true"
    >
      <span class="fss-ingress-dot" aria-hidden="true" />
      <span class="fss-ingress-value">{{ caption }}</span>
      <svg class="fss-ingress-caret" width="10" height="10" viewBox="0 0 10 10" aria-hidden="true">
        <path d="M2 3.5 5 6.5 8 3.5" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round" />
      </svg>
    </button>
    <Teleport to="body">
      <div v-if="open" :id="menuId" ref="menu" class="fss-modal-portal fss-ingress-menu"
        :data-fss-skin="skin" role="menu" :aria-label="label" @click.stop>
        <div class="fss-mode-heading" role="presentation">{{ label }}</div>
        <button
          v-for="item in options"
          :key="item.value"
          class="fss-ingress-item"
          :class="['is-' + item.tone, { 'is-active': item.value === modelValue }]"
          type="button"
          role="menuitemradio"
          :aria-checked="item.value === modelValue"
          :data-value="item.value"
          :disabled="item.disabled"
          tabindex="-1"
          @click="choose(item)"
        >
          <span class="fss-ingress-item-top">
            <span class="fss-ingress-dot" aria-hidden="true" />
            <span>{{ item.label }}</span>
            <svg v-if="item.value === modelValue" width="13" height="13" viewBox="0 0 14 14" aria-hidden="true">
              <path d="m2 7 3 3 7-7" stroke="currentColor" stroke-width="1.8" fill="none" stroke-linecap="round" stroke-linejoin="round" />
            </svg>
            <span v-if="item.badge" class="fss-ingress-item-badge">{{ item.badge }}</span>
          </span>
          <span class="fss-ingress-item-sub">{{ item.subtitle }}</span>
        </button>
        <button v-if="guide" class="fss-ingress-guide-link" type="button" role="menuitem" tabindex="-1"
          @click="close(true); emit('guide')">查看三种引流模式的区别 →</button>
      </div>
    </Teleport>
  </div>
</template>

<style scoped>
.fss-ingress-picker {
  display: inline-flex;
  min-width: 0;
  max-width: 100%;
}
.is-chnroute, .is-xray {
  --mode-color: var(--fss-proxy-text);
  --mode-border: var(--fss-proxy-border);
  --mode-bg: var(--fss-proxy-soft);
}
.is-on_demand, .is-direct {
  --mode-color: var(--fss-direct-text);
  --mode-border: var(--fss-direct-border);
  --mode-bg: var(--fss-direct-soft);
}
.is-kernel, .is-all {
  --mode-color: var(--fss-warn-text);
  --mode-border: var(--fss-warn-border);
  --mode-bg: var(--fss-warn-soft);
}
.fss-ingress-trigger {
  display: flex;
  align-items: center;
  gap: 5px;
  width: 100%;
  min-width: 0;
  height: var(--fss-mode-height, 26px);
  padding: 0 6px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--mode-border);
  background: var(--fss-surface-2);
  color: var(--mode-color);
  font-family: inherit;
  font-size: 11.5px;
  white-space: nowrap;
  cursor: pointer;
}
.fss-ingress-value { overflow: hidden; text-overflow: ellipsis; }
.fss-ingress-trigger:hover, .fss-ingress-trigger[aria-expanded=true] {
  background: var(--mode-bg);
  border-color: var(--mode-color);
}
.fss-ingress-dot { width: 6px; height: 6px; flex: none; border-radius: 50%; background: var(--mode-color); }
.fss-ingress-caret { margin-left: auto; flex: none; }
.fss-ingress-trigger[aria-expanded=true] .fss-ingress-caret { transform: rotate(180deg); }
.fss-ingress-menu {
  position: fixed;
  z-index: 10030;
  padding: 6px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-brand-border);
  background: var(--fss-modal-bg);
  box-shadow: var(--fss-modal-shadow);
  overflow-y: auto;
  overscroll-behavior: contain;
  scrollbar-width: thin;
  scrollbar-color: var(--fss-thumb) transparent;
}
.fss-mode-heading {
  padding: 2px 8px 6px;
  font-size: 11.5px;
  font-weight: 600;
  color: var(--fss-text-2);
}
.fss-ingress-item, .fss-ingress-guide-link {
  display: block;
  width: 100%;
  padding: 6px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid transparent;
  background: var(--fss-surface-2);
  color: var(--fss-text);
  font-family: inherit;
  cursor: pointer;
}
.fss-ingress-item { text-align: left; line-height: 1.45; }
.fss-ingress-item + .fss-ingress-item { margin-top: 4px; }
.fss-ingress-item.is-active {
  border-color: var(--mode-border);
  background: var(--mode-bg);
  color: var(--mode-color);
}
.fss-ingress-item:hover:not(:disabled) { border-color: var(--mode-color); }
.fss-ingress-item:disabled { opacity: .62; cursor: not-allowed; }
.fss-ingress-item-top {
  display: flex;
  align-items: center;
  gap: 6px;
  font-weight: 600;
  font-size: 12px;
}
.fss-ingress-item-badge {
  margin-left: auto;
  padding: 1px 6px;
  border-radius: var(--fss-radius-pill);
  background: rgba(255,255,255,.06);
  font-size: 10px;
  font-weight: 400;
  color: var(--fss-text-2);
}
.fss-ingress-item-sub {
  display: block;
  margin: 2px 0 0 12px;
  font-size: 11.5px;
  color: var(--fss-text-2);
}
.fss-ingress-guide-link {
  margin-top: 6px;
  border: 1px dashed var(--fss-border);
  background: transparent;
  color: var(--fss-brand-text);
  font-size: 11.5px;
}
</style>
