<script setup>
import { computed, provide, reactive, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import HintLabel from './HintLabel.vue';
import { uiState, fssUi } from '../runtime/ui-state.js';
import { shellState, save_update_settings } from '../runtime/host.js';
import { UPDATE_MIRROR_OPTIONS, isValidCustomMirrorUrl } from '../runtime/utils.js';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';
import { useShuntStore } from '../shared/useShuntStore.js';

const props = defineProps({
  skin: { type: String, default: 'ASUSWRT' },
  bridge: { type: Object, default: null },
});

const store = useShuntStore(props.bridge, false);
provide('fssSkin', computed(() => props.skin || store.skin.value));
provide('fssOpenHint', store.openHintModal);

const modalRef = ref(null);
const saving = ref(false);
const errMsg = ref('');
const draft = reactive({
  proxy: true,
  mirror: 'auto',
  customMirror: '',
});

const open = computed(() => uiState.downloadSource.open);
const showCustom = computed(() => draft.mirror === 'custom');

const customError = computed(() => {
  if (!showCustom.value) return '';
  const v = String(draft.customMirror || '').trim();
  if (!v) return '请填写 https:// 开头的自定义加速前缀';
  if (!isValidCustomMirrorUrl(v)) return '格式无效：必须以 https:// 开头，且不能包含空格或特殊脚本字符';
  return '';
});

useModalA11y(() => open.value, modalRef, handleClose);

const { modalStyle } = usePluginModalPosition(() => open.value, modalRef, {
  fallbackWidth: 620,
  matchViewportWidth: false,
  verticalAnchor: 'center',
  maxHeightRatio: 0.86,
  watchSources: [() => showCustom.value, () => errMsg.value],
});

watch(open, (val) => {
  if (!val) return;
  errMsg.value = '';
  draft.proxy = shellState.updateSettings.proxy !== false;
  draft.mirror = UPDATE_MIRROR_OPTIONS.some((o) => o.value === shellState.updateSettings.mirror)
    ? shellState.updateSettings.mirror
    : 'auto';
  draft.customMirror = String(shellState.updateSettings.customMirror || '');
});

async function handleSave() {
  if (saving.value) return;
  errMsg.value = '';
  if (customError.value) {
    errMsg.value = customError.value;
    return;
  }
  saving.value = true;
  try {
    const res = await save_update_settings({
      proxy: Boolean(draft.proxy),
      mirror: draft.mirror,
      customMirror: String(draft.customMirror || '').trim(),
    });
    if (!res?.ok) {
      errMsg.value = res?.message || '保存设置失败，请重试';
      return;
    }
    const cb = uiState.downloadSource.onSaved;
    fssUi.closeDownloadSource();
    fssUi.msg('GitHub 下载与加速设置已保存', { tone: 'success' });
    if (typeof cb === 'function') {
      try { cb(); } catch {}
    }
  } finally {
    saving.value = false;
  }
}

function handleClose() {
  if (saving.value) return;
  fssUi.closeDownloadSource();
}
</script>

<template>
  <Teleport to="body">
    <div v-if="open" class="fss-modal-portal" :data-fss-skin="skin">
      <div class="fss-ds-mask" @click.self="handleClose">
        <div
          ref="modalRef"
          class="fss-modal fss-ds-modal"
          :style="modalStyle"
          role="dialog"
          aria-modal="true"
          aria-label="GitHub 下载与加速设置"
          tabindex="-1"
        >
          <header class="fss-modal-head">
            <div class="fss-head-row">
              <FssIcon name="globe" size="md" />
              <strong>GitHub 下载与加速设置</strong>
            </div>
            <button type="button" class="fss-icon-btn" :disabled="saving" aria-label="关闭" @click="handleClose">
              <FssIcon name="x" size="sm" />
            </button>
          </header>

          <div class="fss-ds-body">
            <div class="fss-ds-scope">
              <FssIcon name="info" size="xs" class="fss-ds-scope-ico" />
              <div>
                此处设置全局生效且<strong>修改即时保存、无需重启插件</strong>，将同时用于
                <strong>插件在线更新</strong>、<strong>规则更新</strong> 与 <strong>Xray 核心更新</strong>。
              </div>
            </div>

            <div v-if="errMsg" class="fss-ds-err" role="alert">
              <FssIcon name="warn" size="xs" />
              <span>{{ errMsg }}</span>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">使用插件代理</div>
              <div class="fss-kv-val fss-ds-val-col">
                <label class="fss-ds-chk">
                  <input v-model="draft.proxy" type="checkbox" aria-label="下载时优先使用插件代理" />
                  <span>通过插件 SOCKS5 代理下载（<code>curl-fancyss -x socks5h</code>）</span>
                </label>
                <div class="fss-ds-sub">
                  开启后优先经本地代理隧道（<code>127.0.0.1:23456</code>）下载；若插件当前未启用或代理未就绪，将自动回退为直连。
                </div>
                <div v-if="draft.proxy && !shellState.enabled" class="fss-ds-badge-row">
                  <span class="fss-badge fss-badge--muted">当前插件未运行，下载时将暂用直连</span>
                </div>
              </div>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">GitHub 加速源</div>
              <div class="fss-kv-val fss-ds-val-col">
                <select v-model="draft.mirror" class="fss-select fss-ctrl-full" aria-label="选择 GitHub 加速源">
                  <option v-for="opt in UPDATE_MIRROR_OPTIONS" :key="opt.value" :value="opt.value">
                    {{ opt.label }}
                  </option>
                </select>
                <div class="fss-ds-sub">
                  <template v-if="draft.mirror === 'auto'">
                    自动选择：启用代理时优先直连 GitHub 官方源；未走代理时自动按国内加速源（<code>ghfast.top</code> / <code>gh-proxy.com</code> / <code>jsDelivr</code>）依次回退。
                  </template>
                  <template v-else-if="draft.mirror === 'github'">
                    始终连接 GitHub 官方源（搭配代理使用最稳，不经过第三方反代）。
                  </template>
                  <template v-else-if="draft.mirror === 'custom'">
                    使用你自建或信任的 HTTPS 反代前缀；下载安装包后仍会执行严格 SHA-256 校验。
                  </template>
                  <template v-else>
                    优先经该第三方反代加速下载，超时或低速停滞时自动切换备用源；所有安装包均执行严格 SHA-256 校验。
                  </template>
                </div>
              </div>
            </div>

            <div v-if="showCustom" class="fss-kv-row">
              <div class="fss-kv-key">自定义加速前缀</div>
              <div class="fss-kv-val fss-ds-val-col">
                <input
                  v-model="draft.customMirror"
                  type="text"
                  class="fss-input fss-mono fss-ctrl-full"
                  placeholder="https://your-mirror.example.com/ 或 https://your-mirror.example.com/{url}"
                  aria-label="自定义加速前缀"
                  autocomplete="off"
                  data-1p-ignore="true"
                  data-lpignore="true"
                  data-bwignore="true"
                />
                <div class="fss-ds-sub">
                  仅允许 <code>https://</code> 地址，支持前缀直拼或 <code>{url}</code> 占位符（例如自建 Cloudflare Worker 反代）。
                </div>
              </div>
            </div>
          </div>

          <footer class="fss-modal-foot">
            <div class="fss-ds-foot-left">
              <HintLabel text="加速源与安全说明" hint-key="addons_github_download" />
            </div>
            <div class="fss-ds-foot-right">
              <button type="button" class="fss-btn fss-btn--sm" :disabled="saving" @click="handleClose">取消</button>
              <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" :disabled="saving" @click="handleSave">
                <FssIcon name="check" size="xs" />
                <span>{{ saving ? '保存中…' : '保存设置' }}</span>
              </button>
            </div>
          </footer>
        </div>
      </div>
    </div>
  </Teleport>
</template>

<style scoped>
.fss-ds-mask {
  position: fixed;
  inset: 0;
  z-index: 100035;
  background: var(--fss-mask);
  backdrop-filter: blur(5px);
  -webkit-backdrop-filter: blur(5px);
}

.fss-ds-modal {
  position: fixed;
  width: min(620px, calc(100vw - 24px));
  max-height: 86vh;
  display: flex;
  flex-direction: column;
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

.fss-ds-body {
  overflow-y: auto;
  display: flex;
  flex-direction: column;
}

.fss-ds-scope {
  display: flex;
  align-items: flex-start;
  gap: 8px;
  margin: 12px 16px 4px;
  padding: 9px 12px;
  border-radius: 6px;
  border: 1px solid color-mix(in srgb, var(--fss-brand) 30%, var(--fss-border));
  background: color-mix(in srgb, var(--fss-brand) 8%, var(--fss-surface-2));
  font-size: 12px;
  line-height: 1.55;
  color: var(--fss-text-2);
}

.fss-ds-scope-ico {
  flex: none;
  margin-top: 2px;
  color: var(--fss-brand-text);
}

.fss-ds-scope strong {
  color: var(--fss-text);
}

.fss-ds-err {
  display: flex;
  align-items: center;
  gap: 7px;
  margin: 8px 16px 0;
  padding: 8px 12px;
  border-radius: 6px;
  border: 1px solid color-mix(in srgb, var(--fss-danger) 42%, var(--fss-border));
  background: color-mix(in srgb, var(--fss-danger) 10%, var(--fss-surface-2));
  color: var(--fss-danger);
  font-size: 12px;
}

.fss-ds-val-col {
  display: flex;
  flex-direction: column;
  gap: 6px;
  width: 100%;
}

.fss-ds-chk {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  font-size: 12.5px;
  color: var(--fss-text);
  cursor: pointer;
}

.fss-ds-sub {
  font-size: 11.5px;
  line-height: 1.5;
  color: var(--fss-text-3);
}

.fss-ds-sub code,
.fss-ds-chk code {
  padding: 1px 4px;
  border-radius: 3px;
  background: var(--fss-surface-2);
  color: var(--fss-text-2);
  font-family: var(--fss-mono);
  font-size: 11px;
}

.fss-ds-badge-row {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}

.fss-ds-modal .fss-ctrl-full {
  width: 100%;
  box-sizing: border-box;
}

.fss-modal-foot {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 10px 16px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  flex: none;
}

.fss-ds-foot-left {
  display: inline-flex;
  align-items: center;
  font-size: 12px;
  color: var(--fss-text-3);
}

.fss-ds-foot-right {
  display: inline-flex;
  align-items: center;
  gap: 8px;
}
</style>
