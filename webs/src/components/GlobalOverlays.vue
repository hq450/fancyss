<script setup>
import { computed, onBeforeUnmount, onMounted, ref } from 'vue';
import FssIcon from './FssIcon.vue';
import NodeEditorModal from './NodeEditorModal.vue';
import RealtimeLogModal from './RealtimeLogModal.vue';
import LatencySettingsModal from './LatencySettingsModal.vue';
import StatusMonitorModal from './StatusMonitorModal.vue';
import PluginUpdateModal from './PluginUpdateModal.vue';
import DownloadSourceModal from './DownloadSourceModal.vue';
import ProcStatusDashboardModal from './ProcStatusDashboardModal.vue';
import HelpAboutModal from './HelpAboutModal.vue';
import AirportDnsModal from './AirportDnsModal.vue';
import { uiState, fssUi } from '../runtime/ui-state.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';

const props = defineProps({
  skin: { type: String, default: 'ASUSWRT' },
  bridge: { type: Object, default: null },
  productionGuard: { type: Boolean, default: false },
});

const dlg = computed(() => uiState.dialog);
const hot = computed(() => uiState.hotToast);
const toasts = computed(() => uiState.toasts);
const dlgCardRef = ref(null);
const hotCardRef = ref(null);
const toastStackRef = ref(null);

const { modalStyle: dlgCardStyle } = usePluginModalPosition(() => dlg.value.open, dlgCardRef, {
  fallbackWidth: 520,
  matchViewportWidth: false,
  verticalAnchor: 'center',
  maxHeightRatio: 0.86,
  watchSources: () => `${dlg.value.title}:${dlg.value.message}:${dlg.value.items?.length || 0}`,
});

const { modalStyle: hotCardStyle } = usePluginModalPosition(() => hot.value.open, hotCardRef, {
  fallbackWidth: 440,
  matchViewportWidth: false,
  verticalAnchor: 'center',
});

const { modalStyle: toastStackStyle } = usePluginModalPosition(() => toasts.value.length > 0, toastStackRef, {
  fallbackWidth: 540,
  matchViewportWidth: true,
  applyWidth: false,
  maxWidth: 560,
  verticalAnchor: 'center',
  watchSources: () => toasts.value.length,
});

const elapsedText = computed(() => {
  const sec = hot.value.elapsedSec || 0;
  return !hot.value.running && sec === 0 ? '<1 秒' : `${sec} 秒`;
});

function onDialogConfirm() {
  const fn = dlg.value.onConfirm;
  const keepOpen = typeof fn === 'function' ? fn() === false : false;
  if (!keepOpen) fssUi.closeDialog(true);
}

function onDialogCancel() {
  const fn = dlg.value.onCancel;
  fssUi.closeDialog(false);
  if (typeof fn === 'function') fn();
}

function onKeydown(e) {
  if (e.key !== 'Escape') return;
  if (dlg.value.open) {
    onDialogCancel();
  } else if (uiState.airportDns.open) {
    fssUi.closeAirportDns();
  } else if (uiState.helpModal.open) {
    fssUi.closeHelp();
  } else if (uiState.procStatus.open) {
    if (typeof window !== 'undefined' && typeof window.close_proc_status === 'function') window.close_proc_status();
    else fssUi.closeProcStatus();
  }
}

onMounted(() => {
  if (typeof window !== 'undefined') window.addEventListener('keydown', onKeydown);
});
onBeforeUnmount(() => {
  if (typeof window !== 'undefined') window.removeEventListener('keydown', onKeydown);
});
</script>

<template>
  <!-- Existing NodeEditorModal also hosts QrCode, Hint, DnsCache, RulesDetail, XrayUpdate & SubscriptionLog modals -->
  <NodeEditorModal :bridge="bridge" :production-guard="productionGuard" />

  <!-- New Vue 3 Global Modals replacing legacy overlays & layer.js -->
  <RealtimeLogModal :skin="skin" />
  <LatencySettingsModal :skin="skin" :bridge="bridge" />
  <StatusMonitorModal :skin="skin" :bridge="bridge" />
  <PluginUpdateModal :skin="skin" :bridge="bridge" />
  <DownloadSourceModal :skin="skin" :bridge="bridge" />
  <ProcStatusDashboardModal :skin="skin" />
  <HelpAboutModal :skin="skin" />
  <AirportDnsModal :skin="skin" :bridge="bridge" />

  <!-- Unified Confirm / Alert / Block / SOCKS5 / Migration Dialog -->
  <Teleport to="body">
    <div
      v-if="dlg.open"
      class="fss-modal-portal fss-gdlg-mask"
      :data-fss-skin="skin"
      @click.self="dlg.cancelText ? onDialogCancel() : null"
    >
      <div
        ref="dlgCardRef"
        class="fss-confirm-modal fss-gdlg-card"
        :class="`is-${dlg.tone || 'info'}`"
        :style="dlgCardStyle"
        role="dialog"
        aria-modal="true"
        :aria-label="dlg.title"
      >
        <div class="fss-confirm-head fss-gdlg-head">
          <div class="fss-gdlg-title-wrap">
            <span class="fss-gdlg-icon" :class="`is-${dlg.tone || 'info'}`">
              <FssIcon :name="dlg.tone === 'danger' || dlg.tone === 'warn' ? 'warn' : 'info'" :size="15" />
            </span>
            <h3>{{ dlg.title }}</h3>
          </div>
          <button type="button" class="fss-icon-btn" aria-label="关闭" @click="onDialogCancel">
            <FssIcon name="close" :size="14" />
          </button>
        </div>

        <div class="fss-gdlg-body">
          <div v-if="dlg.lead" class="fss-gdlg-lead">{{ dlg.lead }}</div>
          <div v-if="dlg.badge" class="fss-gdlg-badge" :class="`is-${dlg.tone || 'info'}`">{{ dlg.badge }}</div>
          <p v-if="dlg.message" class="fss-gdlg-msg">{{ dlg.message }}</p>
          <ul v-if="dlg.items && dlg.items.length" class="fss-gdlg-list">
            <li v-for="(it, idx) in dlg.items" :key="idx">{{ it }}</li>
          </ul>
          <pre v-if="dlg.code" class="fss-gdlg-code">{{ dlg.code }}</pre>
        </div>

        <div class="fss-confirm-foot fss-gdlg-foot">
          <button v-if="dlg.cancelText" type="button" class="fss-btn" @click="onDialogCancel">{{ dlg.cancelText }}</button>
          <button
            type="button"
            class="fss-btn"
            :class="dlg.tone === 'danger' ? 'fss-btn--danger' : 'fss-btn--primary'"
            @click="onDialogConfirm"
          >
            {{ dlg.confirmText || '确定' }}
          </button>
        </div>
      </div>
    </div>
  </Teleport>

  <!-- Live Hot-Reload Progress Toast Card (Replaces layer.msg fss-apply-toast) -->
  <Teleport to="body">
    <div v-if="hot.open" class="fss-modal-portal fss-hot-backdrop" :class="hot.running ? 'is-busy' : 'is-done'" :data-fss-skin="skin">
      <div
        ref="hotCardRef"
        class="fss-modal fss-hot-card"
        :class="{ 'is-dismissible': !hot.running }"
        :style="hotCardStyle"
        role="status"
        aria-live="polite"
        @click="!hot.running && fssUi.hideHotToast()"
      >
        <span class="fss-hot-icon" :class="hot.running ? 'is-busy' : 'is-done'">
          <FssIcon v-if="!hot.running" name="check" :size="15" />
        </span>
        <div class="fss-hot-body">
          <div class="fss-hot-head">
            <span class="fss-hot-title">{{ hot.title }}</span>
            <span class="fss-hot-elapsed" title="本次操作用时">{{ elapsedText }}</span>
          </div>
          <div v-if="hot.from && hot.to" class="fss-hot-route">
            <bdi>{{ hot.from }}</bdi>
            <span class="fss-hot-arrow">→</span>
            <bdi class="fss-hot-to">{{ hot.to }}</bdi>
          </div>
          <div v-if="hot.running && hot.step" class="fss-hot-detail">{{ hot.step }}</div>
          <div v-else-if="!hot.running && hot.detail && !hot.pid" class="fss-hot-detail">{{ hot.detail }}</div>
          <div v-if="hot.pid" class="fss-hot-detail">Xray PID <code>{{ hot.pid }}</code> 保持不变</div>
        </div>
      </div>
    </div>
  </Teleport>

  <!-- Lightweight Toast Stack (Replaces layer.msg, centered in plugin viewport) -->
  <Teleport to="body">
    <div
      v-if="toasts.length"
      ref="toastStackRef"
      class="fss-modal-portal fss-toast-stack"
      :style="toastStackStyle"
      :data-fss-skin="skin"
      aria-live="polite"
    >
      <div
        v-for="t in toasts"
        :key="t.id"
        class="fss-toast-pill"
        :class="`is-${t.tone || 'info'}`"
        @click="fssUi.dismissToast(t.id)"
      >
        <FssIcon :name="t.tone === 'success' ? 'check' : (t.tone === 'danger' || t.tone === 'warn' ? 'warn' : 'info')" :size="15" />
        <span>{{ t.text }}</span>
      </div>
    </div>
  </Teleport>
</template>

<style scoped>
/* Confirm / Alert Dialog */
.fss-gdlg-mask {
  position: fixed;
  inset: 0;
  z-index: 9700;
  background: var(--fss-mask);
  backdrop-filter: blur(5px);
  -webkit-backdrop-filter: blur(5px);
}

.fss-gdlg-card {
  position: fixed;
  width: min(520px, calc(100vw - 24px));
  max-height: 86vh;
  display: flex;
  flex-direction: column;
  overflow: hidden;
}

.fss-gdlg-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 11px 16px;
  border-bottom: 1px solid var(--fss-border);
}

.fss-gdlg-title-wrap {
  display: flex;
  align-items: center;
  gap: 8px;
}

.fss-gdlg-title-wrap h3 {
  margin: 0;
  font-size: 14px;
  font-weight: 600;
  color: var(--fss-text);
}

.fss-gdlg-icon {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 24px;
  height: 24px;
  border-radius: 50%;
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
}

.fss-gdlg-icon.is-warn { background: var(--fss-warn-soft); color: var(--fss-warn-text); }
.fss-gdlg-icon.is-danger { background: var(--fss-block-soft); color: var(--fss-block-text); }

.fss-gdlg-body {
  padding: 15px 16px;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 10px;
}

.fss-gdlg-lead {
  font-size: 13.5px;
  font-weight: 600;
  color: var(--fss-text);
}

.fss-gdlg-badge {
  display: inline-block;
  align-self: flex-start;
  padding: 3px 9px;
  border-radius: var(--fss-radius-sm);
  font-size: 11.5px;
  background: var(--fss-brand-soft);
  border: 1px solid var(--fss-brand-border);
  color: var(--fss-brand-text);
}

.fss-gdlg-badge.is-warn { background: var(--fss-warn-soft); border-color: var(--fss-warn-border); color: var(--fss-warn-text); }
.fss-gdlg-badge.is-danger { background: var(--fss-block-soft); border-color: var(--fss-block-border); color: var(--fss-block-text); }

.fss-gdlg-msg {
  margin: 0;
  font-size: 12.5px;
  color: var(--fss-text-2);
  line-height: 1.6;
  white-space: pre-line;
}

.fss-gdlg-list {
  margin: 0;
  padding-left: 18px;
  display: flex;
  flex-direction: column;
  gap: 6px;
  font-size: 12.5px;
  color: var(--fss-text-2);
  line-height: 1.55;
}

.fss-gdlg-code {
  margin: 0;
  padding: 8px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-input-bg);
  color: var(--fss-warn-text);
  font-family: var(--fss-mono);
  font-size: 11px;
  white-space: pre-wrap;
  word-break: break-all;
}

.fss-gdlg-foot {
  display: flex;
  justify-content: flex-end;
  gap: 8px;
  padding: 10px 16px;
  border-top: 1px solid var(--fss-border);
}

/* Hot-Reload Live Toast Card */
.fss-hot-backdrop {
  position: fixed;
  inset: 0;
  z-index: 9650;
  pointer-events: none;
}

.fss-hot-backdrop.is-busy {
  background: var(--fss-mask);
  -webkit-backdrop-filter: blur(5px);
  backdrop-filter: blur(5px);
  pointer-events: auto;
}

.fss-hot-backdrop.is-done {
  background: rgba(8, 12, 18, 0.34);
  -webkit-backdrop-filter: blur(4px);
  backdrop-filter: blur(4px);
  pointer-events: none;
}

.fss-hot-card {
  position: fixed;
  left: 50%;
  top: 50%;
  transform: translate(-50%, -50%);
  width: min(440px, calc(100vw - 24px));
  padding: 14px 16px;
  display: flex;
  align-items: flex-start;
  gap: 12px;
  pointer-events: auto;
}

.fss-hot-card.is-dismissible {
  cursor: pointer;
}

.fss-hot-icon {
  width: 24px;
  height: 24px;
  border-radius: 50%;
  flex-shrink: 0;
  margin-top: 1px;
  display: inline-flex;
  align-items: center;
  justify-content: center;
}

.fss-hot-icon.is-busy {
  border: 2.5px solid var(--fss-border-strong);
  border-top-color: var(--fss-brand);
  animation: fss-spin 0.8s linear infinite;
}

.fss-hot-icon.is-done {
  background: var(--fss-direct-soft);
  border: 1px solid var(--fss-direct-border);
  color: var(--fss-direct-text);
}

@keyframes fss-spin {
  to { transform: rotate(360deg); }
}

.fss-hot-body {
  flex: 1 1 auto;
  min-width: 0;
  display: flex;
  flex-direction: column;
  gap: 4px;
}

.fss-hot-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
}

.fss-hot-title {
  font-size: 13.5px;
  font-weight: 600;
  color: var(--fss-text);
}

.fss-hot-elapsed {
  font-family: var(--fss-mono);
  font-size: 11.5px;
  color: var(--fss-text-3);
  flex-shrink: 0;
}

.fss-hot-route {
  font-size: 12px;
  color: var(--fss-text-2);
  word-break: break-all;
}

.fss-hot-arrow {
  margin: 0 5px;
  color: var(--fss-brand-text);
}

.fss-hot-to {
  color: var(--fss-text);
  font-weight: 600;
}

.fss-hot-detail {
  font-size: 11.5px;
  color: var(--fss-text-3);
}

.fss-hot-detail code {
  font-family: var(--fss-mono);
  color: var(--fss-brand-text);
}

/* Lightweight Toast Stack (Centered inside visible fancyss plugin body) */
.fss-toast-stack {
  position: fixed;
  top: 50%;
  left: 50%;
  transform: translate(-50%, -50%);
  z-index: 9800;
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 8px;
  pointer-events: none;
  max-width: min(560px, 92vw);
}

.fss-toast-pill {
  pointer-events: auto;
  cursor: pointer;
  display: inline-flex;
  align-items: center;
  gap: 9px;
  padding: 11px 18px;
  border-radius: var(--fss-radius);
  background: var(--fss-modal-bg);
  border: 1px solid var(--fss-brand-border);
  box-shadow: 0 12px 34px rgba(0, 0, 0, 0.52), 0 2px 8px rgba(0, 0, 0, 0.3);
  color: var(--fss-text);
  font-size: 13px;
  font-weight: 500;
  line-height: 1.45;
  animation: fss-toast-in 0.16s cubic-bezier(0.2, 0.8, 0.2, 1);
}

@keyframes fss-toast-in {
  from { opacity: 0; transform: translateY(6px) scale(0.97); }
  to { opacity: 1; transform: translateY(0) scale(1); }
}

.fss-toast-pill.is-success { border-color: var(--fss-direct-border); color: var(--fss-direct-text); }
.fss-toast-pill.is-warn { border-color: var(--fss-warn-border); color: var(--fss-warn-text); }
.fss-toast-pill.is-danger { border-color: var(--fss-block-border); color: var(--fss-block-text); }
</style>
