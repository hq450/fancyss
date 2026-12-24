<script setup>
import { ref, watch, computed } from 'vue';
import FssIcon from './FssIcon.vue';
import HintLabel from './HintLabel.vue';
import { uiState, fssUi } from '../runtime/ui-state.js';
import { shellState, save_status_interval, lookup_status_log } from '../runtime/host.js';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';

const props = defineProps({
  skin: { type: String, default: 'ASUSWRT' },
  bridge: { type: Object, default: null },
});

const INTERVAL_OPTIONS = [
  { value: '1', label: '2s - 3s' },
  { value: '2', label: '4s - 7s（默认）' },
  { value: '3', label: '8s - 15s' },
  { value: '4', label: '16s - 31s' },
  { value: '5', label: '32s - 63s' },
];

const modalRef = ref(null);
const draftInterval = ref('2');

const open = computed(() => uiState.statusMonitor.open);

useModalA11y(() => open.value, modalRef, handleClose);

const { modalStyle } = usePluginModalPosition(() => open.value, modalRef, {
  fallbackWidth: 740,
  matchViewportWidth: true,
  maxHeightRatio: 0.86,
});

watch(open, (val) => {
  if (!val) return;
  const cur = props.bridge?.getStatusInterval?.() || shellState.statusInterval || '2';
  draftInterval.value = ['1', '2', '3', '4', '5'].includes(String(cur)) ? String(cur) : '2';
});

function handleSave() {
  if (typeof window !== 'undefined' && typeof window.save_failover === 'function') {
    save_status_interval(draftInterval.value);
    return;
  }
  if (props.bridge?.setStatusInterval) {
    props.bridge.setStatusInterval(draftInterval.value);
    shellState.statusInterval = draftInterval.value;
    fssUi.closeStatusMonitor();
    fssUi.msg('主节点状态检测间隔已更新', { tone: 'success' });
    return;
  }
  save_status_interval(draftInterval.value);
}

function handleOpenHistory(kind) {
  fssUi.closeStatusMonitor();
  if (typeof window !== 'undefined' && typeof window.lookup_status_log === 'function') {
    lookup_status_log(kind);
    return;
  }
  if (props.bridge?.openStatusLog) {
    props.bridge.openStatusLog(kind);
    return;
  }
  lookup_status_log(kind);
}

function handleClose() {
  fssUi.closeStatusMonitor();
}
</script>

<template>
  <Teleport to="body">
    <div v-if="open" class="fss-modal-portal" :data-fss-skin="skin">
      <div class="fss-sm-mask" @click.self="handleClose">
        <div
          ref="modalRef"
          class="fss-modal fss-sm-modal"
          :style="modalStyle"
          role="dialog"
          aria-modal="true"
          aria-label="主节点状态检测设置与历史日志"
          tabindex="-1"
        >
          <header class="fss-modal-head">
            <div class="fss-head-row">
              <FssIcon name="settings" size="md" />
              <strong>主节点状态检测与历史日志</strong>
            </div>
            <button type="button" class="fss-icon-btn" aria-label="关闭" @click="handleClose">
              <FssIcon name="x" size="sm" />
            </button>
          </header>

          <div class="fss-sm-body">
            <div class="fss-kv-band">
              <span class="fss-kv-band-left">顶部连通性监测设置</span>
              <span class="fss-kv-band-right">
                <HintLabel text="检测机制说明" hint-key="status_check" />
              </span>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">
                <HintLabel text="检测时间间隔" hint-key="status_interval" />
              </div>
              <div class="fss-kv-val">
                <select v-model="draftInterval" class="fss-select fss-ctrl-full" aria-label="检测时间间隔">
                  <option v-for="opt in INTERVAL_OPTIONS" :key="opt.value" :value="opt.value">{{ opt.label }}</option>
                </select>
              </div>
            </div>

            <div class="fss-kv-band">
              <span class="fss-kv-band-left">连通性历史日志</span>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">历史记录查看</div>
              <div class="fss-kv-val fss-sm-log-btns">
                <button type="button" class="fss-form-btn" @click="handleOpenHistory(1)">
                  <FssIcon name="globe" size="xs" />
                  <span>国外状态历史</span>
                </button>
                <button type="button" class="fss-form-btn" @click="handleOpenHistory(2)">
                  <FssIcon name="activity" size="xs" />
                  <span>国内状态历史</span>
                </button>
              </div>
            </div>
          </div>

          <footer class="fss-modal-foot">
            <button type="button" class="fss-btn fss-btn--sm" @click="handleClose">关闭</button>
            <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="handleSave">
              <FssIcon name="check" size="xs" />
              <span>保存间隔</span>
            </button>
          </footer>
        </div>
      </div>
    </div>
  </Teleport>
</template>

<style scoped>
.fss-sm-mask {
  position: fixed;
  inset: 0;
  z-index: 9550;
  background: var(--fss-mask);
  backdrop-filter: blur(5px);
  -webkit-backdrop-filter: blur(5px);
}

.fss-sm-modal {
  position: fixed;
  display: flex;
  flex-direction: column;
  max-height: 86vh;
  overflow: hidden;
}

.fss-modal-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 11px 16px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}

.fss-head-row {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  font-size: 14px;
  color: var(--fss-text);
}

.fss-sm-body {
  overflow-y: auto;
  display: flex;
  flex-direction: column;
}

.fss-sm-log-btns {
  display: flex;
  flex-direction: row;
  flex-wrap: wrap;
  align-items: center;
  justify-content: flex-start;
  gap: 8px;
}

.fss-modal-foot {
  display: flex;
  justify-content: flex-end;
  gap: 8px;
  padding: 10px 16px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}
</style>
