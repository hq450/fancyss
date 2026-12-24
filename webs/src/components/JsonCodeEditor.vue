<script setup>
import { computed, ref } from 'vue';

/**
 * Lightweight zero-dependency JSON editor with synchronized line-number gutter,
 * Tab 2-space indentation, and live JSON syntax / error-line diagnostics.
 */
const props = defineProps({
  modelValue: { type: String, default: '' },
  rows: { type: Number, default: 10 },
  placeholder: { type: String, default: '{}' },
  readonly: { type: Boolean, default: false },
  allowEmpty: { type: Boolean, default: true },
  ariaLabel: { type: String, default: 'JSON 配置编辑器' },
});

const emit = defineEmits(['update:modelValue', 'input']);

const gutterRef = ref(null);
const taRef = ref(null);

const text = computed(() => String(props.modelValue ?? ''));
const lines = computed(() => text.value.split('\n'));
const lineCount = computed(() => Math.max(lines.value.length, props.rows));

const lineNumbers = computed(() => {
  const arr = [];
  for (let i = 1; i <= lineCount.value; i++) arr.push(i);
  return arr;
});

const jsonStatus = computed(() => {
  const trimmed = text.value.trim();
  if (!trimmed) {
    return props.allowEmpty ? { state: 'empty', msg: '留空使用默认配置', errorLine: 0 } : { state: 'empty', msg: '尚未填写 JSON', errorLine: 0 };
  }
  try {
    JSON.parse(trimmed);
    return { state: 'ok', msg: 'JSON 语法校验通过', errorLine: 0 };
  } catch (e) {
    const rawMsg = String(e?.message || 'JSON 格式错误');
    let errLine = 0;
    const posMatch = rawMsg.match(/position\s+(\d+)/i);
    if (posMatch) {
      const pos = Number(posMatch[1]);
      if (Number.isFinite(pos) && pos >= 0) {
        const prefix = text.value.slice(0, Math.min(pos, text.value.length));
        errLine = prefix.split('\n').length;
      }
    } else {
      const lnMatch = rawMsg.match(/line\s+(\d+)/i);
      if (lnMatch) errLine = Number(lnMatch[1]) || 0;
    }
    return {
      state: 'err',
      msg: errLine ? `第 ${errLine} 行附近语法错误` : 'JSON 语法错误，请检查引号或逗号',
      errorLine: errLine,
    };
  }
});

function syncScroll() {
  if (gutterRef.value && taRef.value) {
    gutterRef.value.scrollTop = taRef.value.scrollTop;
  }
}

function onInput(e) {
  const val = e.target.value;
  emit('update:modelValue', val);
  emit('input', val);
  syncScroll();
}

function onKeydown(e) {
  if (e.key !== 'Tab' || props.readonly) return;
  e.preventDefault();
  const el = taRef.value;
  if (!el) return;
  const start = el.selectionStart;
  const end = el.selectionEnd;
  const cur = text.value;
  const next = cur.slice(0, start) + '  ' + cur.slice(end);
  emit('update:modelValue', next);
  emit('input', next);
  requestAnimationFrame(() => {
    el.selectionStart = el.selectionEnd = start + 2;
  });
}

const minHeightPx = computed(() => `${Math.max(5, props.rows) * 18 + 16}px`);
</script>

<template>
  <div class="fss-jce" :class="{ 'is-err': jsonStatus.state === 'err', 'is-ok': jsonStatus.state === 'ok' }">
    <div class="fss-jce-main" :style="{ height: minHeightPx }">
      <div ref="gutterRef" class="fss-jce-gutter" aria-hidden="true">
        <div
          v-for="n in lineNumbers"
          :key="n"
          class="fss-jce-ln"
          :class="{ 'is-err-ln': jsonStatus.errorLine === n }"
        >{{ n }}</div>
      </div>
      <textarea
        ref="taRef"
        class="fss-jce-ta"
        :value="text"
        :rows="rows"
        :readonly="readonly"
        :placeholder="placeholder"
        :aria-label="ariaLabel"
        spellcheck="false"
        autocomplete="off"
        autocorrect="off"
        autocapitalize="off"
        data-1p-ignore="true"
        data-lpignore="true"
        data-bwignore="true"
        wrap="off"
        @input="onInput"
        @scroll="syncScroll"
        @keydown="onKeydown"
      />
    </div>
    <div class="fss-jce-foot">
      <span class="fss-jce-status" :class="`is-${jsonStatus.state}`">{{ jsonStatus.msg }}</span>
      <span class="fss-jce-meta fss-mono">{{ lines.length }} 行 · {{ text.length }} 字符</span>
    </div>
  </div>
</template>

<style scoped>
.fss-jce {
  display: flex;
  flex-direction: column;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-input-border);
  background: var(--fss-input-bg);
  overflow: hidden;
  transition: border-color 0.15s ease, box-shadow 0.15s ease;
}
.fss-jce:focus-within {
  border-color: var(--fss-brand);
  box-shadow: var(--fss-focus-ring);
}
.fss-jce.is-err {
  border-color: var(--fss-block-border);
}

.fss-jce-main {
  display: flex;
  min-height: 110px;
  max-height: 520px;
  resize: vertical;
  overflow: hidden;
  position: relative;
}

.fss-jce-gutter {
  flex: none;
  width: 38px;
  padding: 8px 6px 8px 4px;
  background: var(--fss-surface-2);
  border-right: 1px solid var(--fss-border);
  color: var(--fss-text-3);
  font-family: var(--fss-mono);
  font-size: 11px;
  line-height: 18px;
  text-align: right;
  user-select: none;
  overflow: hidden;
  font-variant-numeric: tabular-nums;
}
.fss-jce-ln {
  height: 18px;
  line-height: 18px;
}
.fss-jce-ln.is-err-ln {
  color: var(--fss-block-text);
  background: var(--fss-block-soft);
  border-radius: 2px;
  padding-right: 2px;
  font-weight: 700;
}

.fss-jce-ta {
  flex: 1;
  min-width: 0;
  height: 100%;
  margin: 0;
  padding: 8px 10px;
  border: 0;
  background: transparent;
  color: var(--fss-input-text);
  font-family: var(--fss-mono);
  font-size: 11.5px;
  line-height: 18px;
  white-space: pre;
  overflow: auto;
  resize: none;
  outline: none;
  tab-size: 2;
}

.fss-jce-foot {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 4px 9px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  font-size: 10.5px;
}
.fss-jce-status { color: var(--fss-text-3); }
.fss-jce-status.is-ok { color: var(--fss-direct-text); }
.fss-jce-status.is-err { color: var(--fss-block-text); font-weight: 600; }
.fss-jce-meta { color: var(--fss-text-3); }
</style>
