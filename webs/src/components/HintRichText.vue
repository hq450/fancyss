<script setup>
import { computed } from 'vue';
import { parseInlineTokens } from '../shunt/hintRichText.js';

const props = defineProps({
  text: { type: String, default: '' },
});

const tokens = computed(() => parseInlineTokens(props.text));
</script>

<template>
  <template v-for="(tok, i) in tokens" :key="i">
    <strong v-if="tok.kind === 'strong'" class="fss-ht-strong">{{ tok.text }}</strong>
    <code v-else-if="tok.kind === 'code'" class="fss-ht-code">{{ tok.text }}</code>
    <a
      v-else-if="tok.kind === 'link'"
      class="fss-ht-link"
      :href="tok.href"
      target="_blank"
      rel="noopener noreferrer"
    >{{ tok.text }}</a>
    <template v-else>{{ tok.text }}</template>
  </template>
</template>

<style scoped>
.fss-ht-strong {
  font-weight: 600;
  color: var(--fss-text);
}

.fss-ht-code {
  display: inline;
  padding: 1px 5px;
  margin: 0 1px;
  border-radius: 4px;
  border: 1px solid rgba(255, 255, 255, 0.09);
  background: var(--fss-surface-2);
  color: var(--fss-brand-text);
  font-family: var(--fss-mono);
  font-size: 11.5px;
  word-break: break-word;
}

.fss-ht-link {
  color: var(--fss-brand-text);
  text-decoration: underline;
  text-underline-offset: 2px;
}
.fss-ht-link:hover {
  color: var(--fss-brand);
}
</style>
