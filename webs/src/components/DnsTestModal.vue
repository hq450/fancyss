<script setup>
import { inject, nextTick, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';

const props = defineProps({
  open: { type: Boolean, default: false },
  title: { type: String, default: 'DNS 解析测试' },
  notes: { type: Array, default: () => [] },
  output: { type: String, default: '' },
  running: { type: Boolean, default: false },
  canDownload: { type: Boolean, default: false },
});

const emit = defineEmits(['close', 'download']);
const skin = inject('fssSkin', ref('ASUSWRT'));
const modalRef = ref(null);
const outRef = ref(null);
const copied = ref(false);

useModalA11y(() => props.open, modalRef, () => emit('close'));
const { modalStyle } = usePluginModalPosition(() => props.open, modalRef, {
  fallbackWidth: 740,
  matchViewportWidth: true,
  maxHeightRatio: 0.88,
});

watch(
  () => props.output,
  async () => {
    await nextTick();
    if (outRef.value) {
      outRef.value.scrollTop = outRef.value.scrollHeight;
    }
  }
);

async function copyOutput() {
  try {
    await navigator.clipboard.writeText(props.output || '');
    copied.value = true;
    setTimeout(() => { copied.value = false; }, 1600);
  } catch { /* ignore */ }
}
</script>

<template>
  <Teleport to="body">
    <div v-if="open" class="fss-modal-portal" :data-fss-skin="skin">
      <div class="fss-modal-mask" @click.self="emit('close')">
        <div
          ref="modalRef"
          class="fss-modal fss-dnstest-modal"
          :style="modalStyle"
          role="dialog"
          aria-modal="true"
          :aria-label="title"
          tabindex="-1"
        >
          <header class="fss-modal-head">
            <div class="fss-head-row">
              <FssIcon name="terminal" size="md" />
              <strong>{{ title }}</strong>
              <span class="fss-badge" :class="running ? 'fss-badge--warn' : 'fss-badge--direct'">
                {{ running ? '检测进行中…' : '测试已完成' }}
              </span>
            </div>
            <button type="button" class="fss-icon-btn" aria-label="关闭" @click="emit('close')">
              <FssIcon name="x" size="sm" />
            </button>
          </header>

          <div class="fss-dnstest-body">
            <ul v-if="notes.length" class="fss-dnstest-notes">
              <li v-for="(n, idx) in notes" :key="idx">{{ n }}</li>
            </ul>
            <textarea
              ref="outRef"
              :value="output || (running ? '正在执行解析测试，请稍候…' : '暂无输出。')"
              class="fss-textarea fss-mono fss-dnstest-out"
              readonly
              spellcheck="false"
            />
          </div>

          <footer class="fss-modal-foot">
            <div class="fss-foot-left">
              <button type="button" class="fss-btn fss-btn--xs" :disabled="!output" @click="copyOutput">
                <FssIcon :name="copied ? 'check' : 'copy'" size="xs" />
                <span>{{ copied ? '已复制' : '复制输出' }}</span>
              </button>
              <button v-if="canDownload" type="button" class="fss-btn fss-btn--xs" :disabled="running" @click="emit('download')">
                <FssIcon name="download" size="xs" />
                <span>下载测试结果</span>
              </button>
            </div>
            <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="emit('close')">返回</button>
          </footer>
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
}
.fss-dnstest-modal {
  position: fixed;
  left: 50%;
  top: 50%;
  transform: translate(-50%, -50%);
  width: min(740px, calc(100vw - 24px));
  max-height: min(88vh, calc(100vh - 24px));
  display: flex;
  flex-direction: column;
  overflow: hidden;
}
.fss-modal-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 11px 14px;
  border-bottom: 1px solid var(--fss-border);
}
.fss-head-row {
  display: flex;
  align-items: center;
  gap: 8px;
  font-size: 13.5px;
}
.fss-dnstest-body {
  flex: 1 1 auto;
  padding: 12px 14px;
  display: flex;
  flex-direction: column;
  gap: 10px;
  overflow: hidden;
}
.fss-dnstest-notes {
  margin: 0;
  padding: 8px 12px 8px 26px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface);
  border: 1px solid var(--fss-border);
  font-size: 11.5px;
  color: var(--fss-text-2);
  line-height: 1.55;
}
.fss-dnstest-out {
  flex: 1 1 auto;
  min-height: 300px;
  max-height: 440px;
  font-size: 11.5px;
  line-height: 1.5;
  white-space: pre;
  overflow: auto;
  resize: none;
}
.fss-modal-foot {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 10px 14px;
  border-top: 1px solid var(--fss-border);
}
.fss-foot-left { display: flex; gap: 6px; }
</style>
