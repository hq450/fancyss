<script setup>
import { computed, nextTick, onBeforeUnmount, provide, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';
import { useShuntStore } from '../shared/useShuntStore.js';

const props = defineProps({
  bridge: { type: Object, default: null },
  productionGuard: { type: Boolean, default: false },
});

const store = useShuntStore(props.bridge, props.productionGuard);
const { skin, subLogModalState, closeSubLogModal } = store;
provide('fssSkin', skin);

const modalRef = ref(null);
const taRef = ref(null);
const copied = ref(false);
const autoCloseRemain = ref(0);
const userInteracted = ref(false);
let countdownTimer = null;

const isOpen = computed(() => Boolean(subLogModalState.value?.open));
const canClose = computed(() => !subLogModalState.value?.running || subLogModalState.value?.done);
const { modalStyle } = usePluginModalPosition(() => isOpen.value, modalRef, {
  fallbackWidth: 740,
  matchViewportWidth: true,
  maxHeightRatio: 0.86,
});

function clearCountdown() {
  if (countdownTimer) {
    clearInterval(countdownTimer);
    countdownTimer = null;
  }
  autoCloseRemain.value = 0;
}

function stopAutoClose() {
  if (!subLogModalState.value?.done || userInteracted.value) return;
  userInteracted.value = true;
  clearCountdown();
}

useModalA11y(() => isOpen.value, modalRef, () => {
  if (canClose.value) {
    clearCountdown();
    closeSubLogModal();
  }
});

watch(
  () => subLogModalState.value?.text,
  async () => {
    await nextTick();
    if (taRef.value) {
      taRef.value.scrollTop = taRef.value.scrollHeight;
    }
  }
);

watch(
  () => [isOpen.value, subLogModalState.value?.done, subLogModalState.value?.autoCloseSec],
  ([open, done, sec]) => {
    if (!open) {
      clearCountdown();
      userInteracted.value = false;
      return;
    }
    if (!done) {
      clearCountdown();
      userInteracted.value = false;
      return;
    }
    if (done && !userInteracted.value && Number(sec) > 0 && !countdownTimer) {
      autoCloseRemain.value = Number(sec);
      countdownTimer = setInterval(() => {
        if (!isOpen.value || userInteracted.value) {
          clearCountdown();
          return;
        }
        autoCloseRemain.value -= 1;
        if (autoCloseRemain.value <= 0) {
          clearCountdown();
          closeSubLogModal();
        }
      }, 1000);
    }
  },
  { immediate: true }
);

onBeforeUnmount(clearCountdown);

async function copyLog() {
  try {
    await navigator.clipboard.writeText(subLogModalState.value?.text || '');
    copied.value = true;
    setTimeout(() => { copied.value = false; }, 1600);
  } catch { /* ignore */ }
}

function handleClose() {
  if (!canClose.value) return;
  clearCountdown();
  closeSubLogModal();
}
</script>

<template>
  <Teleport to="body">
    <div v-if="isOpen" class="fss-modal-portal" :data-fss-skin="skin">
      <div class="fss-modal-mask">
        <div
          ref="modalRef"
          class="fss-modal fss-sublog-modal"
          :style="modalStyle"
          role="dialog"
          aria-modal="true"
          :aria-label="subLogModalState.title"
          tabindex="-1"
          @mousedown="stopAutoClose"
          @touchstart.passive="stopAutoClose"
        >
          <header class="fss-modal-head">
            <div class="fss-head-row">
              <FssIcon name="terminal" size="md" />
              <strong>{{ subLogModalState.title || '订阅更新日志' }}</strong>
              <span class="fss-badge" :class="subLogModalState.done ? 'fss-badge--direct' : 'fss-badge--warn'">
                {{ subLogModalState.status || (subLogModalState.done ? '任务已完成' : '任务运行中…') }}
              </span>
            </div>
            <button type="button" class="fss-icon-btn" :disabled="!canClose" aria-label="关闭" @click="handleClose">
              <FssIcon name="x" size="sm" />
            </button>
          </header>

          <div class="fss-sublog-body">
            <textarea
              ref="taRef"
              :value="subLogModalState.text || '等待日志输出…'"
              class="fss-textarea fss-mono fss-sublog-ta"
              readonly
              spellcheck="false"
            />
          </div>

          <footer class="fss-modal-foot">
            <div class="fss-foot-left">
              <button type="button" class="fss-btn fss-btn--xs" :disabled="!subLogModalState.text" @click.stop="copyLog">
                <FssIcon :name="copied ? 'check' : 'copy'" size="xs" />
                <span>{{ copied ? '已复制' : '复制日志' }}</span>
              </button>
              <span v-if="autoCloseRemain > 0" class="fss-countdown-hint">点击日志区域可取消自动关闭</span>
            </div>
            <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" :disabled="!canClose" @click.stop="handleClose">
              {{ !canClose ? '请稍候…' : (autoCloseRemain > 0 ? `关闭 (${autoCloseRemain}s)` : '关闭') }}
            </button>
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
  z-index: 100035;
  background: var(--fss-mask);
  backdrop-filter: blur(4px);
}
.fss-sublog-modal {
  position: fixed;
  left: 50%;
  top: 50%;
  transform: translate(-50%, -50%);
  width: min(740px, calc(100vw - 24px));
  max-height: min(86vh, 640px);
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
.fss-sublog-body {
  flex: 1 1 auto;
  padding: 12px 14px;
  display: flex;
}
.fss-sublog-ta {
  flex: 1 1 auto;
  min-height: 360px;
  max-height: 460px;
  font-size: 11.5px;
  line-height: 1.55;
  white-space: pre-wrap;
  word-break: break-word;
  resize: none;
}
.fss-modal-foot {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 10px 14px;
  border-top: 1px solid var(--fss-border);
}
.fss-foot-left {
  display: flex;
  align-items: center;
  gap: 8px;
}
.fss-countdown-hint {
  font-size: 11.5px;
  color: var(--fss-text-3);
}
</style>
