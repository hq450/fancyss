<script setup>
import { reactive, ref, watch, computed } from 'vue';
import FssIcon from './FssIcon.vue';
import HintLabel from './HintLabel.vue';
import { uiState, fssUi } from '../runtime/ui-state.js';
import { shellState, save_latency_sett, LATENCY_FOREIGN_URLS, LATENCY_CHINA_URLS } from '../runtime/host.js';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';

const props = defineProps({
  skin: { type: String, default: 'ASUSWRT' },
});

const modalRef = ref(null);
const saving = ref(false);
const draft = reactive({
  furl: LATENCY_FOREIGN_URLS[0],
  curl: LATENCY_CHINA_URLS[0],
  cruOpts: '0',
  cruTime: '15',
  webTime: '30',
});

const open = computed(() => uiState.latencySettings.open);
const statusFurl = computed(() => String(shellState.statusMonitor?.furl || LATENCY_FOREIGN_URLS[0]));
const furlMismatch = computed(() => Boolean(draft.furl && statusFurl.value && draft.furl !== statusFurl.value));

useModalA11y(() => open.value, modalRef, handleClose);

const { modalStyle } = usePluginModalPosition(() => open.value, modalRef, {
  fallbackWidth: 740,
  matchViewportWidth: true,
  maxHeightRatio: 0.88,
  watchSources: [() => draft.cruOpts, () => furlMismatch.value],
});

const foreignOptions = computed(() => {
  const list = LATENCY_FOREIGN_URLS.slice();
  if (draft.furl && !list.includes(draft.furl)) list.unshift(draft.furl);
  return list;
});

const chinaOptions = computed(() => {
  const list = LATENCY_CHINA_URLS.slice();
  if (draft.curl && !list.includes(draft.curl)) list.unshift(draft.curl);
  return list;
});

watch(open, (val) => {
  if (!val) return;
  draft.furl = shellState.latencySettings.furl || LATENCY_FOREIGN_URLS[0];
  draft.curl = shellState.latencySettings.curl || LATENCY_CHINA_URLS[0];
  draft.cruOpts = String(shellState.latencySettings.cruOpts || '0');
  draft.cruTime = String(shellState.latencySettings.cruTime || '15');
  draft.webTime = String(shellState.latencySettings.webTime || '30');
});

async function handleSave() {
  if (saving.value) return;
  saving.value = true;
  try {
    const res = await save_latency_sett({ ...draft });
    if (!res?.ok) {
      fssUi.msg(res?.message || '保存失败，请重试', { tone: 'danger' });
    }
  } finally {
    saving.value = false;
  }
}

function handleClose() {
  if (saving.value) return;
  fssUi.closeLatencySettings();
}
</script>

<template>
  <Teleport to="body">
    <div v-if="open" class="fss-modal-portal" :data-fss-skin="skin">
      <div class="fss-lat-mask" @click.self="handleClose">
        <div
          ref="modalRef"
          class="fss-modal fss-lat-modal"
          :style="modalStyle"
          role="dialog"
          aria-modal="true"
          aria-label="节点延迟测试设置"
          tabindex="-1"
        >
          <header class="fss-modal-head">
            <div class="fss-head-row">
              <FssIcon name="speed" size="md" />
              <strong>节点延迟测试设置</strong>
            </div>
            <button type="button" class="fss-icon-btn" :disabled="saving" aria-label="关闭" @click="handleClose">
              <FssIcon name="x" size="sm" />
            </button>
          </header>

          <div class="fss-lat-body">
            <!-- Band 1: Probe Endpoints -->
            <div class="fss-kv-band">
              <span class="fss-kv-band-left">测速目标地址</span>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">
                <HintLabel text="国外测速网址" hint-key="latency_furl" />
              </div>
              <div class="fss-kv-val fss-lat-val-col">
                <select v-model="draft.furl" class="fss-select fss-ctrl-full" aria-label="国外测速网址">
                  <option v-for="u in foreignOptions" :key="u" :value="u">{{ u }}</option>
                </select>
                <div v-if="furlMismatch" class="fss-lat-warn">
                  <FssIcon name="warn" size="xs" />
                  <span>当前国外测速网址与「主节点状态检测」中的国外检测网址（<code>{{ statusFurl }}</code>）不一致，可能导致节点测速与顶部状态栏延迟存在较大偏差。</span>
                </div>
              </div>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">
                <HintLabel text="国内测速网址" hint-key="latency_curl" />
              </div>
              <div class="fss-kv-val">
                <select v-model="draft.curl" class="fss-select fss-ctrl-full" aria-label="国内测速网址">
                  <option v-for="u in chinaOptions" :key="u" :value="u">{{ u }}</option>
                </select>
              </div>
            </div>

            <!-- Band 2: Schedule & Auto Refresh -->
            <div class="fss-kv-band">
              <span class="fss-kv-band-left">定时测速与自动刷新</span>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">
                <HintLabel text="定时测试节点延迟" hint-key="latency_auto" />
              </div>
              <div class="fss-kv-val">
                <div class="fss-lat-pair" :class="{ 'is-split': draft.cruOpts === '1' }">
                  <select v-model="draft.cruOpts" class="fss-select fss-ctrl-full" aria-label="定时测试节点延迟">
                    <option value="0">关闭定时测试</option>
                    <option value="1">定时测试 Web 延迟</option>
                  </select>
                  <select v-if="draft.cruOpts === '1'" v-model="draft.cruTime" class="fss-select fss-ctrl-full" aria-label="定时测试间隔">
                    <option value="15">每隔 15 分钟</option>
                    <option value="20">每隔 20 分钟</option>
                    <option value="30">每隔 30 分钟</option>
                    <option value="60">每隔 60 分钟</option>
                  </select>
                </div>
              </div>
            </div>

            <div v-if="draft.cruOpts !== '1'" class="fss-kv-row">
              <div class="fss-kv-key">
                <HintLabel text="测速结果自动刷新" hint-key="latency_auto" />
              </div>
              <div class="fss-kv-val">
                <select v-model="draft.webTime" class="fss-select fss-ctrl-full" aria-label="测速结果自动刷新">
                  <option value="0">关闭自动刷新</option>
                  <option value="15">15 分钟</option>
                  <option value="20">20 分钟</option>
                  <option value="30">30 分钟</option>
                  <option value="60">60 分钟</option>
                </select>
              </div>
            </div>

            <div class="fss-lat-note-wrap">
              <div class="fss-lat-note">
                <FssIcon name="info" size="xs" />
                <span>此处设置仅用于节点列表批量/单节点测速；顶部状态栏「主节点状态检测」已独立配置，建议两处使用相同的国外 204 网址以保持延迟观感一致。</span>
              </div>
            </div>
          </div>

          <footer class="fss-modal-foot">
            <button type="button" class="fss-btn fss-btn--sm" :disabled="saving" @click="handleClose">取消</button>
            <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" :disabled="saving" @click="handleSave">
              {{ saving ? '保存中…' : '保存设置' }}
            </button>
          </footer>
        </div>
      </div>
    </div>
  </Teleport>
</template>

<style scoped>
.fss-lat-mask {
  position: fixed;
  inset: 0;
  z-index: 100028;
  background: var(--fss-mask);
  backdrop-filter: blur(4px);
  -webkit-backdrop-filter: blur(4px);
}

.fss-lat-modal {
  position: fixed;
  left: 50%;
  top: 50%;
  transform: translate(-50%, -50%);
  width: min(740px, calc(100vw - 24px));
  max-height: min(88vh, calc(100vh - 24px));
  display: flex;
  flex-direction: column;
  overflow: hidden;
  outline: none;
}

.fss-modal-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 10px 14px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  flex: none;
}

.fss-head-row {
  display: flex;
  align-items: center;
  gap: 8px;
  font-size: 13.5px;
  color: var(--fss-text);
}

.fss-lat-body {
  flex: 1 1 auto;
  overflow-y: auto;
  padding: 0;
  display: flex;
  flex-direction: column;
  gap: 0;
}

.fss-lat-modal .fss-ctrl-full {
  field-sizing: fixed;
  width: 100%;
  min-width: 0;
  max-width: 100%;
}

.fss-lat-val-col {
  display: flex;
  flex-direction: column;
  align-items: stretch;
  gap: 6px;
}

.fss-lat-warn {
  display: flex;
  align-items: flex-start;
  gap: 6px;
  padding: 7px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-warn-border);
  background: var(--fss-warn-soft);
  color: var(--fss-warn-text);
  font-size: 11.5px;
  line-height: 1.5;
}

.fss-lat-warn code {
  font-family: var(--fss-mono);
  font-size: 11px;
  word-break: break-all;
}

.fss-lat-pair {
  display: grid;
  grid-template-columns: minmax(0, 1fr);
  gap: 8px;
  width: 100%;
}

.fss-lat-pair.is-split {
  grid-template-columns: repeat(2, minmax(0, 1fr));
}

.fss-lat-note-wrap {
  padding: 10px 14px 12px;
  border-top: 1px solid var(--fss-kv-hline);
}

.fss-lat-note {
  display: flex;
  align-items: center;
  gap: 7px;
  padding: 8px 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-text-2);
  font-size: 12px;
  line-height: 1.45;
}

.fss-modal-foot {
  display: flex;
  align-items: center;
  justify-content: flex-end;
  gap: 8px;
  padding: 10px 14px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  flex: none;
}

@media (max-width: 580px) {
  .fss-lat-pair.is-split {
    grid-template-columns: minmax(0, 1fr);
  }
}
</style>
