<script setup>
import FssIcon from './FssIcon.vue';
import { inject } from 'vue';

const props = defineProps({
  text: { type: String, required: true },
  hintKey: { type: String, required: true },
});

const openHintFn = inject('fssOpenHint', null);

function onClick(e) {
  e.preventDefault();
  e.stopPropagation();
  if (typeof openHintFn === 'function') {
    openHintFn(props.hintKey);
  }
}
</script>

<template>
  <span class="fss-hint-lbl">
    <span>{{ text }}</span>
    <button
      type="button"
      class="fss-hint-trigger"
      :title="`查看「${text}」说明`"
      :aria-label="`查看${text}说明`"
      @click="onClick"
    >
      <FssIcon name="hint" size="xs" />
    </button>
  </span>
</template>

<style scoped>
.fss-hint-lbl {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  min-width: 0;
}
.fss-hint-trigger {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 17px;
  height: 17px;
  padding: 0;
  border: 0;
  border-radius: var(--fss-radius-sm);
  background: transparent;
  color: var(--fss-text-3);
  cursor: pointer;
  flex: none;
  transition: color 0.14s ease, background 0.14s ease;
}
.fss-hint-trigger:hover {
  color: var(--fss-brand-text);
  background: var(--fss-brand-soft);
}
</style>
