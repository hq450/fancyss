<script setup>
import { reactive, ref, watch, computed } from 'vue';
import FssIcon from './FssIcon.vue';
import HintLabel from './HintLabel.vue';
import { uiState, fssUi } from '../runtime/ui-state.js';
import {
  shellState,
  save_status_settings,
  LATENCY_FOREIGN_URLS,
  LATENCY_CHINA_URLS,
} from '../runtime/host.js';
import {
  GROUP_PROBE_URL_OPTIONS,
  GROUP_CONNECTIVITY_URL_OPTIONS,
} from '../shunt/schema.js';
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

const DEFAULT_STATUS_FURL = LATENCY_FOREIGN_URLS[0];
const DEFAULT_STATUS_CURL = LATENCY_CHINA_URLS[0];

const STATUS_FOREIGN_OPTIONS = GROUP_PROBE_URL_OPTIONS.map((opt) => {
  const cleanLabel = opt.label.replace('（默认）', '');
  return {
    value: opt.value,
    label: opt.value === DEFAULT_STATUS_FURL ? cleanLabel.replace(' — ', '（默认）— ') : cleanLabel,
  };
});

const STATUS_CHINA_OPTIONS = GROUP_CONNECTIVITY_URL_OPTIONS.filter((opt) => Boolean(opt.value));

const modalRef = ref(null);
const saving = ref(false);
const draft = reactive({
  bg: false,
  interval: '2',
  furl: DEFAULT_STATUS_FURL,
  curl: DEFAULT_STATUS_CURL,
});

const open = computed(() => uiState.statusMonitor.open);

const batchFurl = computed(() => String(shellState.latencySettings?.furl || DEFAULT_STATUS_FURL));
const furlMismatch = computed(() => Boolean(draft.furl && batchFurl.value && draft.furl !== batchFurl.value));

const isCustomFurl = computed(() =>
  Boolean(draft.furl) && !STATUS_FOREIGN_OPTIONS.some((opt) => opt.value === draft.furl)
);
const isCustomCurl = computed(() =>
  Boolean(draft.curl) && !STATUS_CHINA_OPTIONS.some((opt) => opt.value === draft.curl)
);

useModalA11y(() => open.value, modalRef, handleClose);

const { modalStyle } = usePluginModalPosition(() => open.value, modalRef, {
  fallbackWidth: 740,
  matchViewportWidth: true,
  maxHeightRatio: 0.88,
  watchSources: [() => furlMismatch.value],
});

watch(open, (val) => {
  if (!val) return;
  const src = (props.bridge?.isMock && props.bridge.getStatusSettings?.()) || shellState.statusMonitor || {};
  draft.bg = Boolean(src.bg);
  draft.interval = ['1', '2', '3', '4', '5'].includes(String(src.interval || '')) ? String(src.interval) : '2';
  draft.furl = String(src.furl || DEFAULT_STATUS_FURL);
  draft.curl = String(src.curl || DEFAULT_STATUS_CURL);
});

async function handleSave() {
  if (saving.value) return;
  if (props.bridge?.isMock && props.bridge.setStatusSettings) {
    props.bridge.setStatusSettings({ ...draft });
    shellState.statusMonitor.bg = Boolean(draft.bg);
    shellState.statusMonitor.interval = draft.interval;
    shellState.statusMonitor.furl = draft.furl;
    shellState.statusMonitor.curl = draft.curl;
    fssUi.closeStatusMonitor();
    fssUi.msg('主节点状态检测设置已保存', { tone: 'success' });
    return;
  }
  saving.value = true;
  try {
    const res = await save_status_settings({ ...draft });
    if (!res?.ok) {
      fssUi.msg(res?.message || '保存失败，请重试', { tone: 'danger' });
    }
  } finally {
    saving.value = false;
  }
}

function handleClose() {
  if (saving.value) return;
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
          aria-label="主节点状态检测设置"
          tabindex="-1"
        >
          <header class="fss-modal-head">
            <div class="fss-head-row">
              <FssIcon name="activity" size="md" />
              <strong>主节点状态检测设置</strong>
            </div>
            <button type="button" class="fss-icon-btn" :disabled="saving" aria-label="关闭" @click="handleClose">
              <FssIcon name="x" size="sm" />
            </button>
          </header>

          <div class="fss-sm-body">
            <div class="fss-kv-band">
              <span class="fss-kv-band-left">顶部状态栏检测配置</span>
              <span class="fss-kv-band-right">
                <HintLabel text="检测说明与排查" hint-key="status_check" />
              </span>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">持续后台检测</div>
              <div class="fss-kv-val fss-sm-val-col">
                <label class="fss-sm-chk">
                  <input v-model="draft.bg" type="checkbox" aria-label="开启持续后台检测" />
                  <span>开启后台持续检测（离开页面后仍由路由器定时更新）</span>
                </label>
                <div class="fss-sm-sub">
                  默认关闭：仅在打开插件页面期间按需探测，退出页面即停止；开启后后台持续刷新缓存，进入页面可立即看到延迟。
                </div>
              </div>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">
                <HintLabel text="检测时间间隔" hint-key="status_interval" />
              </div>
              <div class="fss-kv-val">
                <select v-model="draft.interval" class="fss-select fss-ctrl-full" aria-label="检测时间间隔">
                  <option v-for="opt in INTERVAL_OPTIONS" :key="opt.value" :value="opt.value">{{ opt.label }}</option>
                </select>
              </div>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">国外检测网址</div>
              <div class="fss-kv-val fss-sm-val-col">
                <select v-model="draft.furl" class="fss-select fss-ctrl-full" aria-label="国外检测网址">
                  <option v-if="isCustomFurl" :value="draft.furl">当前自定义 — {{ draft.furl }}</option>
                  <option v-for="opt in STATUS_FOREIGN_OPTIONS" :key="opt.value" :value="opt.value">{{ opt.label }}</option>
                </select>
                <div v-if="furlMismatch" class="fss-sm-warn">
                  <FssIcon name="warn" size="xs" />
                  <span>当前国外检测网址与「节点延迟测试设置」中的国外测速网址（<code>{{ batchFurl }}</code>）不一致，可能导致状态栏与节点列表测速结果存在较大偏差。</span>
                </div>
              </div>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">国内检测网址</div>
              <div class="fss-kv-val">
                <select v-model="draft.curl" class="fss-select fss-ctrl-full" aria-label="国内检测网址">
                  <option v-if="isCustomCurl" :value="draft.curl">当前自定义 — {{ draft.curl }}</option>
                  <option v-for="opt in STATUS_CHINA_OPTIONS" :key="opt.value" :value="opt.value">{{ opt.label }}</option>
                </select>
              </div>
            </div>

            <div class="fss-sm-note-wrap">
              <div class="fss-sm-note">
                <FssIcon name="info" size="xs" class="fss-sm-note-ico" />
                <div class="fss-sm-note-lines">
                  <div><strong>仅作主节点状态展示，不用于故障转移：</strong>此处检测结果仅用于顶部状态栏展示主节点与国内直连延迟；如需自动容灾或故障转移，请在「节点管理」创建并启用<strong>虚拟节点</strong>。</div>
                  <div><strong>虚拟节点与独立配置说明：</strong>若主节点为虚拟节点，此处延迟即该虚拟节点当前实际生效出口的检测结果；本页配置与虚拟节点内部 Xray 探活及节点批量测速相互独立，建议三处保持相同的国外检测网址以保证延迟观感一致。</div>
                </div>
              </div>
            </div>
          </div>

          <footer class="fss-modal-foot">
            <button type="button" class="fss-btn fss-btn--sm" :disabled="saving" @click="handleClose">取消</button>
            <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" :disabled="saving" @click="handleSave">
              <FssIcon name="check" size="xs" />
              <span>{{ saving ? '保存中…' : '保存设置' }}</span>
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
  max-height: 88vh;
  overflow: hidden;
  outline: none;
}

.fss-modal-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 11px 16px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  flex: none;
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

.fss-sm-modal .fss-ctrl-full {
  field-sizing: fixed;
  width: 100%;
  min-width: 0;
  max-width: 100%;
}

.fss-sm-val-col {
  display: flex;
  flex-direction: column;
  align-items: stretch;
  gap: 6px;
}

.fss-sm-chk {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  font-size: 12.5px;
  color: var(--fss-text);
  cursor: pointer;
  user-select: none;
}

.fss-sm-chk input[type='checkbox'] {
  width: 15px;
  height: 15px;
  margin: 0;
  accent-color: var(--fss-brand);
  cursor: pointer;
  flex: none;
}

.fss-sm-sub {
  font-size: 11.5px;
  color: var(--fss-text-3);
  line-height: 1.5;
}

.fss-sm-warn {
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

.fss-sm-warn code {
  font-family: var(--fss-mono);
  font-size: 11px;
  word-break: break-all;
}

.fss-sm-note-wrap {
  padding: 10px 14px 12px;
  border-top: 1px solid var(--fss-kv-hline);
}

.fss-sm-note {
  display: flex;
  align-items: flex-start;
  gap: 8px;
  padding: 9px 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-text-2);
  font-size: 11.8px;
  line-height: 1.55;
}

.fss-sm-note-ico {
  margin-top: 2px;
  flex: none;
  color: var(--fss-brand-text);
}

.fss-sm-note-lines {
  display: flex;
  flex-direction: column;
  gap: 4px;
}

.fss-sm-note-lines strong {
  color: var(--fss-text);
}

.fss-modal-foot {
  display: flex;
  justify-content: flex-end;
  gap: 8px;
  padding: 10px 16px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  flex: none;
}
</style>
