<script setup>
import { reactive, ref, watch, computed } from 'vue';
import FssIcon from './FssIcon.vue';
import HintLabel from './HintLabel.vue';
import { uiState, fssUi } from '../runtime/ui-state.js';
import { shellState, save_latency_sett, LATENCY_FOREIGN_URLS, LATENCY_CHINA_URLS } from '../runtime/host.js';

const props = defineProps({
  skin: { type: String, default: 'ASUSWRT' },
});

const saving = ref(false);
const draft = reactive({
  furl: LATENCY_FOREIGN_URLS[0],
  curl: LATENCY_CHINA_URLS[0],
  cruOpts: '0',
  cruTime: '15',
  webTime: '30',
});

const open = computed(() => uiState.latencySettings.open);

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
    <div v-if="open" class="fss-modal-portal fss-lat-mask" :data-fss-skin="skin" @click.self="handleClose">
      <div class="fss-modal fss-lat-modal" role="dialog" aria-modal="true" aria-label="节点延迟测试设置">
        <div class="fss-modal-head fss-lat-head">
          <div class="fss-lat-title-wrap">
            <FssIcon name="speed" :size="16" />
            <h3>节点延迟测试设置</h3>
          </div>
          <button type="button" class="fss-icon-btn" aria-label="关闭" @click="handleClose">
            <FssIcon name="close" :size="15" />
          </button>
        </div>

        <div class="fss-lat-body">
          <div class="fss-lat-row">
            <label class="fss-lat-label">
              <HintLabel hint-key="latency_furl">Web 延迟测试网址（国外）</HintLabel>
            </label>
            <select v-model="draft.furl" class="fss-select">
              <option v-for="u in foreignOptions" :key="u" :value="u">{{ u }}</option>
            </select>
          </div>

          <div class="fss-lat-row">
            <label class="fss-lat-label">
              <HintLabel hint-key="latency_curl">Web 延迟测试网址（国内）</HintLabel>
            </label>
            <select v-model="draft.curl" class="fss-select">
              <option v-for="u in chinaOptions" :key="u" :value="u">{{ u }}</option>
            </select>
          </div>

          <div class="fss-lat-row">
            <label class="fss-lat-label">
              <HintLabel hint-key="latency_auto">定时测试节点延迟</HintLabel>
            </label>
            <div class="fss-lat-inline">
              <select v-model="draft.cruOpts" class="fss-select">
                <option value="0">关闭定时测试</option>
                <option value="1">定时测试 Web 延迟</option>
              </select>
              <select v-if="draft.cruOpts === '1'" v-model="draft.cruTime" class="fss-select">
                <option value="15">每隔 15 分钟</option>
                <option value="20">每隔 20 分钟</option>
                <option value="30">每隔 30 分钟</option>
                <option value="60">每隔 60 分钟</option>
              </select>
            </div>
          </div>

          <div v-if="draft.cruOpts !== '1'" class="fss-lat-row">
            <label class="fss-lat-label">
              <HintLabel hint-key="latency_auto">测速结果自动刷新</HintLabel>
            </label>
            <select v-model="draft.webTime" class="fss-select">
              <option value="0">关闭自动刷新</option>
              <option value="15">15 分钟</option>
              <option value="20">20 分钟</option>
              <option value="30">30 分钟</option>
              <option value="60">60 分钟</option>
            </select>
          </div>

          <div class="fss-lat-note">
            <FssIcon name="info" :size="14" />
            <span>设置的「国外测试网址」同时用于顶部状态卡片的国外连接延迟检测。</span>
          </div>
        </div>

        <div class="fss-modal-foot fss-lat-foot">
          <button type="button" class="fss-btn" :disabled="saving" @click="handleClose">取消</button>
          <button type="button" class="fss-btn fss-btn--primary" :disabled="saving" @click="handleSave">
            {{ saving ? '保存中…' : '保存设置' }}
          </button>
        </div>
      </div>
    </div>
  </Teleport>
</template>

<style scoped>
.fss-lat-mask {
  position: fixed;
  inset: 0;
  z-index: 9520;
  background: var(--fss-mask);
  backdrop-filter: blur(5px);
  -webkit-backdrop-filter: blur(5px);
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 16px;
}

.fss-lat-modal {
  width: min(560px, 95vw);
  display: flex;
  flex-direction: column;
  overflow: hidden;
}

.fss-lat-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 12px 16px;
  border-bottom: 1px solid var(--fss-border);
}

.fss-lat-title-wrap {
  display: flex;
  align-items: center;
  gap: 8px;
  color: var(--fss-brand-text);
}

.fss-lat-title-wrap h3 {
  margin: 0;
  font-size: 14px;
  font-weight: 600;
  color: var(--fss-text);
}

.fss-lat-body {
  padding: 16px;
  display: flex;
  flex-direction: column;
  gap: 14px;
}

.fss-lat-row {
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.fss-lat-label {
  font-size: 12px;
  font-weight: 600;
  color: var(--fss-text-2);
}

.fss-lat-inline {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(160px, 1fr));
  gap: 8px;
}

.fss-lat-note {
  display: flex;
  align-items: flex-start;
  gap: 8px;
  padding: 9px 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-text-2);
  font-size: 12px;
  line-height: 1.5;
}

.fss-lat-foot {
  display: flex;
  justify-content: flex-end;
  gap: 8px;
  padding: 11px 16px;
  border-top: 1px solid var(--fss-border);
}
</style>
