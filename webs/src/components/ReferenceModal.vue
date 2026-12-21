<script setup>
import { ref } from 'vue';
import { useModalA11y } from '../shunt/useModalA11y.js';

const props = defineProps({
  open: { type: Boolean, default: false },
  running: Boolean,
  selected: { type: String, default: '' },
  choices: { type: Array, default: () => [] },
  hits: { type: Array, default: () => [] },
});

const emit = defineEmits(['close', 'locate', 'select', 'source']);

const modalRef = ref(null);
useModalA11y(() => props.open, modalRef, () => emit('close'));

function jump(h) {
  emit('locate', { cardType: h.cardType || 'device', cardId: h.cardId, ruleId: h.ruleId || '' });
  emit('close');
}
</script>

<template>
  <div v-if="open" class="fss-modal-mask" @click.self="emit('close')">
    <div
      ref="modalRef"
      class="fss-modal"
      role="dialog"
      aria-modal="true"
      aria-label="引用反查"
      tabindex="-1"
    >
      <div class="fss-modal-head">
        <span>引用反查</span>
        <button type="button" class="fss-icon-btn" aria-label="关闭" @click="emit('close')">×</button>
      </div>

      <div class="fss-modal-body">
        <div class="fss-seg" role="group" aria-label="引用来源">
          <button type="button" class="fss-seg-btn" :class="{ active: !running }" @click="emit('source',false)">当前草稿</button>
          <button type="button" class="fss-seg-btn" :class="{ active: running }" @click="emit('source',true)">已应用版</button>
        </div>
        <select v-if="choices.length" aria-label="选择引用目标" class="fss-select fss-ref-picker"
          :value="selected" @change="emit('select', $event.target.value)">
          <optgroup v-for="kind in ['node','preset']" :key="kind" :label="kind === 'node' ? '节点' : '规则集'">
            <option v-for="row in choices.filter(c => c.kind === kind)" :key="row.key" :value="row.key">{{ row.label }}</option>
          </optgroup>
        </select>
        <div v-if="!hits.length" class="fss-ref-empty">{{ running ? '已应用版' : '当前草稿' }}没有卡片或规则引用此项。</div>
        <div v-for="(h, idx) in hits" :key="`${h.cardId}_${h.ruleId}_${idx}`" class="fss-ref-row">
          <div class="fss-ref-main">
            <div class="fss-ref-top">
              <strong>{{ h.cardName }}</strong>
              <span class="fss-ref-sep">·</span>
              <span>{{ h.ruleName }}</span>
              <span class="fss-badge" :class="h.bindingType === 'dynamic_main' ? 'fss-badge--kernel' : 'fss-badge--proxy'">
                {{ h.bindingType === 'dynamic_main' ? '跟随主节点' : h.bindingType === 'fixed_node' ? '固定节点' : '规则集' }}
              </span>
              <span v-if="!h.active" class="fss-badge fss-badge--muted">已暂停或休眠</span>
            </div>
            <div class="fss-ref-note">{{ h.note }}</div>
          </div>
          <button type="button" class="fss-btn fss-btn--xs" @click="jump(h)">定位 →</button>
        </div>
      </div>

      <div class="fss-modal-foot">
        <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="emit('close')">关闭</button>
      </div>
    </div>
  </div>
</template>

<style scoped>
.fss-modal-mask {
  position: fixed;
  inset: 0;
  z-index: 10004;
  background: var(--fss-mask);
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 12px;
}
.fss-modal {
  width: 100%;
  max-width: 520px;
  max-height: min(82dvh, 620px);
  display: flex;
  flex-direction: column;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border-strong);
  background: var(--fss-bg);
  box-shadow: var(--fss-shadow);
  overflow: hidden;
  color: var(--fss-text);
}
.fss-modal-head {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 10px 14px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface);
  font-size: 13px;
  font-weight: 600;
}
.fss-modal-body {
  flex: 1;
  min-height: 0;
  padding: 12px 14px;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 7px;
}
.fss-modal-body > * {
  flex-shrink: 0;
}
.fss-ref-picker { width: 100%; min-width: 0; }
.fss-ref-empty {
  padding: 18px;
  text-align: center;
  color: var(--fss-text-3);
  font-size: 12px;
}
.fss-ref-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 8px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}
.fss-ref-main {
  flex: 1;
  min-width: 0;
}
.fss-ref-top {
  display: flex;
  align-items: center;
  gap: 5px;
  flex-wrap: wrap;
  font-size: 12px;
}
.fss-ref-sep {
  color: var(--fss-text-3);
}
.fss-ref-note {
  margin-top: 2px;
  font-size: 10.5px;
  color: var(--fss-text-3);
}
.fss-modal-foot {
  flex-shrink: 0;
  display: flex;
  justify-content: flex-end;
  padding: 9px 14px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface);
}
</style>
