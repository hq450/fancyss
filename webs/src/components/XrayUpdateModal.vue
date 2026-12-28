<script setup>
import { computed, provide, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import { shellState } from '../runtime/host.js';
import { fssUi, uiState } from '../runtime/ui-state.js';
import { formatDownloadChannelSummary } from '../runtime/utils.js';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';
import { useShuntStore } from '../shared/useShuntStore.js';

const props = defineProps({
  bridge: { type: Object, default: null },
  productionGuard: { type: Boolean, default: false },
});

const store = useShuntStore(props.bridge, props.productionGuard);
const { skin, xrayUpdateModalOpen, closeXrayUpdateModal } = store;
provide('fssSkin', skin);

const modalRef = ref(null);
const busy = ref(false);
const xrayCompat = ref({ checked: false, capable: true, caps: '', ver: '' });
const pagesHost = computed(() => props.bridge?.pagesHost || null);
const downloadChannelSummary = computed(() => formatDownloadChannelSummary(shellState.updateSettings));

watch(
  () => xrayUpdateModalOpen.value,
  async (open) => {
    if (!open || !pagesHost.value?.getRuntimeLogStatus) return;
    try {
      const st = await pagesHost.value.getRuntimeLogStatus();
      if (st && typeof st.xray_vnode_capable === 'boolean') {
        xrayCompat.value = {
          checked: true,
          capable: st.xray_vnode_capable,
          caps: String(st.xray_caps || ''),
          ver: String(st.xray_ver || ''),
        };
      }
    } catch { /* ignore */ }
  }
);

useModalA11y(() => xrayUpdateModalOpen.value && !uiState.downloadSource.open, modalRef, () => {
  if (!busy.value) closeXrayUpdateModal();
});

const { modalStyle } = usePluginModalPosition(() => xrayUpdateModalOpen.value, modalRef, {
  fallbackWidth: 580,
  matchViewportWidth: false,
  verticalAnchor: 'center',
  maxHeightRatio: 0.86,
});

async function handleStartUpdate() {
  if (busy.value) return;
  busy.value = true;
  try {
    closeXrayUpdateModal();
    await pagesHost.value?.startXrayUpdate?.();
  } finally {
    busy.value = false;
  }
}
</script>

<template>
  <Teleport to="body">
    <div v-if="xrayUpdateModalOpen" class="fss-modal-portal" :data-fss-skin="skin">
      <div class="fss-modal-mask" @click.self="!busy && closeXrayUpdateModal()">
        <div
          ref="modalRef"
          class="fss-modal fss-xray-upd-modal"
          :style="modalStyle"
          role="dialog"
          aria-modal="true"
          aria-label="Xray 程序更新确认"
          tabindex="-1"
        >
          <header class="fss-modal-head">
            <div class="fss-head-row">
              <FssIcon name="download" size="md" />
              <strong>更新 Xray 核心程序</strong>
            </div>
            <button type="button" class="fss-icon-btn" aria-label="关闭" @click="closeXrayUpdateModal">
              <FssIcon name="x" size="sm" />
            </button>
          </header>

          <div class="fss-xray-body">
            <div v-if="xrayCompat.checked && !xrayCompat.capable" class="fss-xray-warn" role="alert">
              <FssIcon name="warn" size="xs" />
              <span>
                检测到当前本机 Xray 核心{{ xrayCompat.ver ? `（v${xrayCompat.ver}）` : '' }}非 fancyss 定制构建，不支持虚拟节点连接观测模块。点击下方按钮可随时一键恢复 fancyss 定制内核。
              </span>
            </div>
            <ul class="fss-xray-list">
              <li>
                Xray 二进制来自 fancyss 项目预编译压缩包（内置虚拟节点双轨连接观测与调度日志）：
                <a href="https://github.com/hq450/fancyss/tree/3.0/binaries/xray" target="_blank" rel="noopener">
                  github.com/hq450/fancyss/tree/3.0/binaries/xray
                </a>
              </li>
              <li>
                也可自行下载 Xray-core 官方
                <a href="https://github.com/XTLS/Xray-core/releases" target="_blank" rel="noopener">Releases</a>
                替换 <code>/koolshare/bin/xray</code>（普通节点与分流不受影响；若启用虚拟节点则必须使用 fancyss 定制内核）。
              </li>
              <li>
                若因核心版本升级导致个别旧节点不兼容（例如已移除的 <code>allowInsecure</code>），请编辑节点检查配置。
              </li>
            </ul>
            <div class="fss-xray-dl-strip">
              <div class="fss-xray-dl-info">
                <span class="fss-xray-dl-lbl">当前下载通道：</span>
                <span class="fss-xray-dl-val">{{ downloadChannelSummary }}</span>
              </div>
              <button type="button" class="fss-btn fss-btn--xs" @click="fssUi.openDownloadSource()">
                修改加速源
              </button>
            </div>
          </div>

          <footer class="fss-modal-foot">
            <button type="button" class="fss-btn fss-btn--sm" @click="closeXrayUpdateModal">取消</button>
            <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" :disabled="busy" @click="handleStartUpdate">
              <FssIcon name="download" size="xs" />
              <span>{{ xrayCompat.checked && !xrayCompat.capable ? '恢复 fancyss 定制内核' : '开始更新' }}</span>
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
  z-index: 100030;
  background: var(--fss-mask);
  backdrop-filter: blur(4px);
}
.fss-xray-upd-modal {
  position: fixed;
  width: min(580px, calc(100vw - 24px));
  max-height: 86vh;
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
.fss-xray-body {
  padding: 14px 16px;
}
.fss-xray-warn {
  display: flex;
  align-items: flex-start;
  gap: 7px;
  margin-bottom: 11px;
  padding: 8px 10px;
  border-radius: 6px;
  border: 1px solid var(--fss-warn-border);
  background: var(--fss-warn-soft);
  color: var(--fss-warn-text);
  font-size: 12px;
  line-height: 1.5;
}
.fss-xray-list {
  margin: 0;
  padding-left: 18px;
  display: flex;
  flex-direction: column;
  gap: 9px;
  font-size: 12.5px;
  color: var(--fss-text-2);
  line-height: 1.55;
}
.fss-xray-list a {
  color: var(--fss-brand-text);
  text-decoration: underline;
  word-break: break-all;
}
.fss-xray-list code {
  padding: 1px 5px;
  border-radius: 3px;
  background: var(--fss-surface-2);
  color: var(--fss-text);
  font-family: var(--fss-mono);
  font-size: 11.5px;
}
.fss-xray-dl-strip {
  margin-top: 12px;
  padding: 8px 11px;
  border-radius: 6px;
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
}
.fss-xray-dl-info {
  font-size: 12px;
  color: var(--fss-text-2);
}
.fss-xray-dl-lbl {
  color: var(--fss-text-3);
}
.fss-xray-dl-val {
  color: var(--fss-text);
}
.fss-modal-foot {
  display: flex;
  justify-content: flex-end;
  gap: 8px;
  padding: 10px 14px;
  border-top: 1px solid var(--fss-border);
}
</style>
