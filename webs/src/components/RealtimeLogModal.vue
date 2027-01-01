<script setup>
import { ref, watch, nextTick, computed } from 'vue';
import FssIcon from './FssIcon.vue';
import { uiState, fssUi } from '../runtime/ui-state.js';
import { fallback_copy_text } from '../runtime/utils.js';
import { parseLogLines } from '../shunt/pages-utils.js';

const props = defineProps({
  skin: { type: String, default: 'ASUSWRT' },
});

const logEl = ref(null);
const copied = ref(false);

const st = computed(() => uiState.logModal);
const parsedLines = computed(() => parseLogLines(st.value.text || ''));

watch(
  () => st.value.text,
  async () => {
    await nextTick();
    if (logEl.value) logEl.value.scrollTop = logEl.value.scrollHeight;
  }
);

function onLogInteract() {
  if (st.value.countdown > 0) {
    fssUi.pauseLogCountdown();
  }
}

async function copyLog() {
  const ok = await fallback_copy_text(st.value.text || '');
  if (ok) {
    copied.value = true;
    setTimeout(() => { copied.value = false; }, 1600);
  }
}

function handleClose() {
  if (st.value.running) return;
  fssUi.closeLogModal(true);
}

function handleRestart() {
  const fn = st.value.onRestart;
  fssUi.closeLogModal(false);
  if (typeof fn === 'function') fn();
}
</script>

<template>
  <Teleport to="body">
    <div v-if="st.open" class="fss-modal-portal fss-rtlog-mask" :data-fss-skin="skin">
      <div class="fss-modal fss-rtlog-modal" role="dialog" aria-modal="true" :aria-label="st.title">
        <div class="fss-modal-head fss-rtlog-head">
          <div class="fss-rtlog-title-wrap">
            <span class="fss-rtlog-dot" :class="{ 'is-running': st.running, 'is-done': !st.running && !st.unchanged, 'is-warn': st.unchanged }"></span>
            <div>
              <h3 class="fss-rtlog-title">{{ st.title }}</h3>
              <p v-if="st.subtitle" class="fss-rtlog-sub">{{ st.subtitle }}</p>
            </div>
          </div>
          <div class="fss-rtlog-head-acts">
            <button type="button" class="fss-btn fss-btn--sm" :disabled="!st.text" @click="copyLog">
              <FssIcon :name="copied ? 'check' : 'copy'" :size="13" />
              {{ copied ? '已复制' : '复制日志' }}
            </button>
            <button
              v-if="!st.running"
              type="button"
              class="fss-icon-btn"
              title="关闭"
              aria-label="关闭"
              @click="handleClose"
            >
              <FssIcon name="close" :size="15" />
            </button>
          </div>
        </div>

        <div class="fss-rtlog-body" @mousedown="onLogInteract" @wheel.passive="onLogInteract" @touchstart.passive="onLogInteract">
          <div ref="logEl" class="fss-rtlog-area" role="log" aria-live="polite">
            <template v-if="parsedLines.length">
              <div
                v-for="ln in parsedLines"
                :key="ln.num"
                class="fss-rtlog-line"
                :class="`is-${ln.level}`"
              >{{ ln.text || '\u00A0' }}</div>
            </template>
            <div v-else class="fss-rtlog-line is-info">正在执行后台任务，请稍候…</div>
          </div>
        </div>

        <div class="fss-modal-foot fss-rtlog-foot">
          <span class="fss-rtlog-hint">
            <template v-if="st.running">任务执行中，请勿刷新或离开页面…</template>
            <template v-else-if="st.countdown > 0">点击日志区域可暂停自动关闭</template>
            <template v-else>任务已结束</template>
          </span>
          <div class="fss-rtlog-btns">
            <button
              v-if="!st.running && st.unchanged"
              type="button"
              class="fss-btn fss-btn--primary"
              @click="handleRestart"
            >
              <FssIcon name="refresh" :size="13" />
              重启插件
            </button>
            <button
              v-if="!st.running"
              type="button"
              class="fss-btn"
              :class="{ 'fss-btn--primary': !st.unchanged }"
              @click="handleClose"
            >
              {{ st.countdown > 0 ? `自动关闭（${st.countdown}）` : (st.unchanged ? '取消' : '关闭') }}
            </button>
          </div>
        </div>
      </div>
    </div>
  </Teleport>
</template>

<style scoped>
.fss-rtlog-mask {
  position: fixed;
  inset: 0;
  z-index: 9600;
  background: var(--fss-mask);
  backdrop-filter: blur(5px);
  -webkit-backdrop-filter: blur(5px);
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 16px;
}

.fss-rtlog-modal {
  width: min(780px, 96vw);
  max-height: min(640px, 90vh);
  display: flex;
  flex-direction: column;
  overflow: hidden;
}

.fss-rtlog-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 12px 16px;
  border-bottom: 1px solid var(--fss-border);
}

.fss-rtlog-title-wrap {
  display: flex;
  align-items: center;
  gap: 10px;
  min-width: 0;
}

.fss-rtlog-dot {
  width: 10px;
  height: 10px;
  border-radius: 50%;
  flex-shrink: 0;
  background: var(--fss-brand);
}

.fss-rtlog-dot.is-running {
  animation: fss-rtlog-pulse 1.1s ease-in-out infinite;
  box-shadow: 0 0 0 3px var(--fss-brand-soft);
}

.fss-rtlog-dot.is-done {
  background: var(--fss-direct);
}

.fss-rtlog-dot.is-warn {
  background: var(--fss-warn);
}

@keyframes fss-rtlog-pulse {
  0%, 100% { opacity: 1; transform: scale(1); }
  50% { opacity: 0.45; transform: scale(0.85); }
}

.fss-rtlog-title {
  margin: 0;
  font-size: 14px;
  font-weight: 600;
  color: var(--fss-text);
  line-height: 1.3;
}

.fss-rtlog-sub {
  margin: 2px 0 0;
  font-size: 11.5px;
  color: var(--fss-text-3);
}

.fss-rtlog-head-acts {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-shrink: 0;
}

.fss-rtlog-body {
  flex: 1 1 auto;
  min-height: 320px;
  padding: 12px 14px;
  display: flex;
  background: var(--fss-input-bg);
}

.fss-rtlog-area {
  width: 100%;
  min-height: 320px;
  max-height: 58vh;
  overflow-y: auto;
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  background: rgba(0, 0, 0, 0.28);
  color: var(--fss-text);
  font-family: var(--fss-mono);
  font-size: 11.5px;
  line-height: 1.55;
  padding: 10px 12px;
  outline: none;
  user-select: text;
  -webkit-user-select: text;
}

.fss-rtlog-line {
  white-space: pre-wrap;
  word-break: break-all;
  padding: 0 4px;
  border-radius: 3px;
}

.fss-rtlog-line.is-section {
  color: var(--fss-brand-text);
}

.fss-rtlog-line.is-error {
  color: var(--fss-block-text);
  background: var(--fss-block-soft, rgba(239, 68, 68, 0.1));
}

.fss-rtlog-line.is-warn {
  color: var(--fss-warn-text);
  background: var(--fss-warn-soft, rgba(245, 158, 11, 0.08));
}

.fss-rtlog-line.is-success {
  color: var(--fss-direct-text);
}

.fss-rtlog-foot {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 10px 16px;
  border-top: 1px solid var(--fss-border);
  flex-wrap: wrap;
}

.fss-rtlog-hint {
  font-size: 11.5px;
  color: var(--fss-text-3);
}

.fss-rtlog-btns {
  display: flex;
  align-items: center;
  gap: 8px;
  margin-left: auto;
}
</style>
