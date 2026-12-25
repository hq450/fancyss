<script setup>
import { ref, watch, nextTick, computed } from 'vue';
import FssIcon from './FssIcon.vue';
import { uiState } from '../runtime/ui-state.js';
import { close_status_history, download_route_file, lookup_status_log } from '../runtime/host.js';
import { fallback_copy_text } from '../runtime/utils.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';

const props = defineProps({
  skin: { type: String, default: 'ASUSWRT' },
});

const modalRef = ref(null);
const areaRef = ref(null);
const copied = ref(false);
const st = computed(() => uiState.statusHistory);
const { modalStyle } = usePluginModalPosition(() => st.value.open, modalRef, {
  fallbackWidth: 780,
  matchViewportWidth: false,
  horizontalAlign: 'page',
  verticalAnchor: 'top',
  topOffset: 24,
  maxTopRatio: 0.10,
  maxHeightRatio: 0.88,
  fixedHeight: 580,
});

watch(
  () => st.value.text,
  async () => {
    if (st.value.paused) return;
    await nextTick();
    if (areaRef.value) areaRef.value.scrollTop = areaRef.value.scrollHeight;
  }
);

function switchKind(kind) {
  lookup_status_log(kind === 'china' ? 2 : 1);
}

function togglePause() {
  uiState.statusHistory.paused = !uiState.statusHistory.paused;
}

async function copyAll() {
  const ok = await fallback_copy_text(st.value.text || '');
  if (ok) {
    copied.value = true;
    setTimeout(() => { copied.value = false; }, 1500);
  }
}

function downloadLog() {
  download_route_file(st.value.kind === 'china' ? 7 : 6);
}
</script>

<template>
  <Teleport to="body">
    <div v-if="st.open" class="fss-modal-portal fss-sh-mask" :data-fss-skin="skin" @click.self="close_status_history">
      <div ref="modalRef" class="fss-modal fss-sh-modal" :style="modalStyle" role="dialog" aria-modal="true" aria-label="连接状态检测历史">
        <div class="fss-modal-head fss-sh-head">
          <div class="fss-sh-head-left">
            <FssIcon name="activity" :size="16" />
            <h3>连接状态检测历史</h3>
            <div class="fss-sh-tabs">
              <button
                type="button"
                class="fss-sh-tab"
                :class="{ 'is-active': st.kind === 'foreign' }"
                @click="switchKind('foreign')"
              >
                国外连接
              </button>
              <button
                type="button"
                class="fss-sh-tab"
                :class="{ 'is-active': st.kind === 'china' }"
                @click="switchKind('china')"
              >
                国内连接
              </button>
            </div>
          </div>
          <button type="button" class="fss-icon-btn" aria-label="关闭" @click="close_status_history">
            <FssIcon name="close" :size="15" />
          </button>
        </div>

        <div class="fss-sh-bar">
          <div class="fss-sh-url" :title="st.url">
            <span class="fss-sh-url-lbl">检测地址</span>
            <code>{{ st.url || '默认 204 接口' }}</code>
          </div>
          <div class="fss-sh-acts">
            <button type="button" class="fss-btn fss-btn--sm" @click="togglePause">
              <FssIcon :name="st.paused ? 'play' : 'pause'" :size="12" />
              {{ st.paused ? '恢复滚动' : '暂停滚动' }}
            </button>
            <button type="button" class="fss-btn fss-btn--sm" :disabled="!st.text" @click="copyAll">
              <FssIcon :name="copied ? 'check' : 'copy'" :size="12" />
              {{ copied ? '已复制' : '复制' }}
            </button>
            <button type="button" class="fss-btn fss-btn--sm" @click="downloadLog">
              <FssIcon name="download" :size="12" />
              下载日志
            </button>
          </div>
        </div>

        <div class="fss-sh-body">
          <textarea
            ref="areaRef"
            class="fss-sh-area"
            :value="st.text || '正在等待检测日志…'"
            readonly
            autocomplete="off"
            spellcheck="false"
          ></textarea>
        </div>

        <div class="fss-modal-foot fss-sh-foot">
          <span class="fss-sh-tip">实时通过 WebSocket 拉取最新状态历史（支持暂停浏览与下载）。</span>
          <button type="button" class="fss-btn fss-btn--primary" @click="close_status_history">关闭</button>
        </div>
      </div>
    </div>
  </Teleport>
</template>

<style scoped>
.fss-sh-mask {
  position: fixed;
  inset: 0;
  z-index: 9530;
  background: var(--fss-mask);
  backdrop-filter: blur(5px);
  -webkit-backdrop-filter: blur(5px);
}

.fss-sh-modal {
  position: fixed;
  width: min(780px, calc(100vw - 24px));
  max-height: min(640px, 88vh);
  display: flex;
  flex-direction: column;
  overflow: hidden;
}

.fss-sh-head {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 11px 16px;
  border-bottom: 1px solid var(--fss-border);
}

.fss-sh-head-left {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
  color: var(--fss-brand-text);
}

.fss-sh-head-left h3 {
  margin: 0;
  font-size: 14px;
  font-weight: 600;
  color: var(--fss-text);
}

.fss-sh-tabs {
  display: inline-flex;
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  overflow: hidden;
}

.fss-sh-tab {
  background: transparent;
  border: none;
  color: var(--fss-text-2);
  font-size: 12px;
  padding: 4px 10px;
  cursor: pointer;
}

.fss-sh-tab.is-active {
  background: var(--fss-primary-bg);
  color: var(--fss-primary-fg);
  font-weight: 600;
}

.fss-sh-bar {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 9px 16px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  flex-wrap: wrap;
}

.fss-sh-url {
  display: flex;
  align-items: center;
  gap: 6px;
  min-width: 0;
  font-size: 11.5px;
}

.fss-sh-url-lbl {
  color: var(--fss-text-3);
  flex-shrink: 0;
}

.fss-sh-url code {
  font-family: var(--fss-mono);
  color: var(--fss-brand-text);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  max-width: 340px;
}

.fss-sh-acts {
  display: flex;
  align-items: center;
  gap: 6px;
}

.fss-sh-body {
  flex: 1 1 auto;
  min-height: 0;
  padding: 12px 14px;
  background: var(--fss-input-bg);
  display: flex;
}

.fss-sh-area {
  width: 100%;
  flex: 1 1 auto;
  min-height: 0;
  resize: none;
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  background: rgba(0, 0, 0, 0.28);
  color: var(--fss-text);
  font-family: var(--fss-mono);
  font-size: 11.5px;
  line-height: 1.55;
  padding: 10px 12px;
  outline: none;
}

.fss-sh-foot {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 10px 16px;
  border-top: 1px solid var(--fss-border);
}

.fss-sh-tip {
  font-size: 11.5px;
  color: var(--fss-text-3);
}
</style>
