// Unified reactive UI overlay store powering GlobalOverlays.vue, all global Vue 3 modals & window.FssUi.
// Replaces 100% of legacy layer.js toasts/dialogs/modals and ASP overlays (#LoadingBar, #detail_status, #latency_test_settings).
import { reactive } from 'vue';
import { getActionProgressMeta } from './utils.js';

let toastSeq = 0;
let hotClockTimer = null;
let logCountdownTimer = null;

export const uiState = reactive({
  toasts: [],
  hotToast: {
    open: false,
    running: false,
    title: '',
    from: '',
    to: '',
    pid: '',
    step: '',
    detail: '',
    elapsedSec: 0,
    startedAt: 0,
    closeTimer: null,
  },
  dialog: {
    open: false,
    tone: 'info', // info | warn | danger | success
    title: '',
    lead: '',
    badge: '',
    message: '',
    items: [],
    code: '',
    confirmText: '确定',
    cancelText: '',
    onConfirm: null,
    onCancel: null,
    _resolve: null,
  },
  logModal: {
    open: false,
    title: '',
    subtitle: '',
    text: '',
    running: false,
    unchanged: false,
    countdown: -1,
    paused: false,
    onClose: null,
    onRestart: null,
  },
  latencySettings: {
    open: false,
  },
  statusMonitor: {
    open: false,
  },
  pluginUpdate: {
    open: false,
  },
  downloadSource: {
    open: false,
    onSaved: null,
  },
  procStatus: {
    open: false,
    loading: false,
    error: '',
    lite: null,
    net: null,
    netLoading: false,
    netError: '',
    probe: null,
    probeLoading: false,
    probeError: '',
    transport: '',
    rawText: '',
  },
  helpModal: {
    open: false,
  },
  airportDns: {
    open: false,
    airportId: '',
    label: '',
    profileId: '',
  },
});

function clearHotTimers() {
  if (hotClockTimer) {
    clearInterval(hotClockTimer);
    hotClockTimer = null;
  }
  if (uiState.hotToast.closeTimer) {
    clearTimeout(uiState.hotToast.closeTimer);
    uiState.hotToast.closeTimer = null;
  }
}

function nowMs() {
  return typeof performance !== 'undefined' && performance.now ? performance.now() : Date.now();
}

export function clearRealtimeLogCountdown() {
  if (logCountdownTimer) {
    clearTimeout(logCountdownTimer);
    logCountdownTimer = null;
  }
  uiState.logModal.countdown = -1;
}

export function createFssUi() {
  const api = {
    // Lightweight toast stack (replaces layer.msg)
    msg(text, opts = {}) {
      const id = ++toastSeq;
      const duration = typeof opts.duration === 'number'
        ? opts.duration
        : (typeof opts.time === 'number' ? opts.time : 2800);
      let tone = opts.tone || 'info';
      if (!opts.tone) {
        if (opts.icon === 1) tone = 'success';
        else if (opts.icon === 2) tone = 'danger';
        else if (opts.icon === 0 || opts.icon === 7) tone = 'warn';
      }
      if (tone === 'error') tone = 'danger';
      uiState.toasts.push({ id, text: String(text == null ? '' : text), tone });
      if (uiState.toasts.length > 5) uiState.toasts.shift();
      if (duration > 0) {
        setTimeout(() => api.dismissToast(id), duration);
      }
      return id;
    },

    dismissToast(id) {
      const idx = uiState.toasts.findIndex((t) => t.id === id);
      if (idx !== -1) uiState.toasts.splice(idx, 1);
    },

    // Hot-reload live progress card (replaces fss-apply-toast)
    showHotToast(opts = {}) {
      const running = Boolean(opts.running);
      const ht = uiState.hotToast;
      const now = nowMs();
      const prevSec = ht.open ? Math.max(0, Number(ht.elapsedSec || 0)) : 0;
      const hasExplicitMs = typeof opts.elapsedMs === 'number' && Number.isFinite(opts.elapsedMs) && opts.elapsedMs >= 0;
      if (hasExplicitMs) {
        ht.startedAt = now - opts.elapsedMs;
      } else if (running && !ht.open) {
        ht.startedAt = now;
        ht.elapsedSec = 0;
      } else if (!ht.startedAt) {
        ht.startedAt = now;
        ht.elapsedSec = 0;
      }
      clearHotTimers();
      ht.running = running;
      ht.title = String(opts.title || (running ? '正在热更新配置' : '配置已热更新'));
      ht.from = String(opts.from || '');
      ht.to = String(opts.to || '');
      ht.pid = String(opts.pid || '');
      ht.step = String(opts.step || '');
      ht.detail = String(opts.detail || '');
      const computedSec = hasExplicitMs
        ? Math.max(0, Math.floor(opts.elapsedMs / 1000))
        : Math.max(0, Math.floor((now - ht.startedAt) / 1000));
      ht.elapsedSec = running ? computedSec : Math.max(prevSec, computedSec);
      ht.open = true;

      if (running) {
        hotClockTimer = setInterval(() => {
          if (!ht.open || !ht.running) {
            clearHotTimers();
            return;
          }
          ht.elapsedSec = Math.max(0, Math.floor((nowMs() - ht.startedAt) / 1000));
        }, 1000);
      } else {
        const autoCloseMs = typeof opts.time === 'number' ? opts.time : 4000;
        if (autoCloseMs > 0) {
          ht.closeTimer = setTimeout(() => {
            ht.open = false;
            ht.startedAt = 0;
            ht.elapsedSec = 0;
            ht.closeTimer = null;
          }, autoCloseMs);
        }
      }
    },

    updateHotToastStep(step) {
      if (uiState.hotToast.open) {
        uiState.hotToast.step = String(step || '');
      }
    },

    hideHotToast() {
      clearHotTimers();
      uiState.hotToast.open = false;
      uiState.hotToast.running = false;
      uiState.hotToast.startedAt = 0;
      uiState.hotToast.elapsedSec = 0;
    },

    // Unified Confirm / Alert / Notice Dialog
    openDialog(opts = {}) {
      const d = uiState.dialog;
      if (typeof d._resolve === 'function') {
        const prev = d._resolve;
        d._resolve = null;
        try { prev(false); } catch (_) {}
      }
      d.tone = opts.tone === 'error' ? 'danger' : (opts.tone || 'info');
      d.title = String(opts.title || '提示');
      d.lead = String(opts.lead || '');
      d.badge = String(opts.badge || '');
      d.message = String(opts.message || '');
      d.items = Array.isArray(opts.items) ? opts.items.map((x) => String(x)) : [];
      d.code = String(opts.code || '');
      d.confirmText = String(opts.confirmText != null ? opts.confirmText : '确定');
      d.cancelText = String(opts.cancelText != null ? opts.cancelText : '');
      d.onConfirm = typeof opts.onConfirm === 'function' ? opts.onConfirm : null;
      d.onCancel = typeof opts.onCancel === 'function' ? opts.onCancel : null;
      d._resolve = typeof opts._resolve === 'function' ? opts._resolve : null;
      d.open = true;
    },

    closeDialog(accepted = false) {
      const d = uiState.dialog;
      const resolve = d._resolve;
      d.open = false;
      d.onConfirm = null;
      d.onCancel = null;
      d._resolve = null;
      if (typeof resolve === 'function') {
        try { resolve(Boolean(accepted)); } catch (_) {}
      }
    },

    confirm(title, message, opts = {}) {
      return new Promise((resolve) => {
        api.openDialog({
          tone: opts.tone || 'info',
          title: String(title || '请确认'),
          lead: String(opts.lead || ''),
          badge: String(opts.badge || ''),
          message: String(message || ''),
          items: Array.isArray(opts.items) ? opts.items : [],
          code: String(opts.code || ''),
          confirmText: opts.confirmText || '确定',
          cancelText: opts.cancelText !== undefined ? opts.cancelText : '取消',
          _resolve: resolve,
        });
      });
    },

    alert(title, message, tone = 'warn') {
      return new Promise((resolve) => {
        api.openDialog({
          tone,
          title: String(title || '提示'),
          message: String(message || ''),
          confirmText: '我知道了',
          cancelText: '',
          _resolve: resolve,
        });
      });
    },

    // Realtime execution log modal (replaces #LoadingBar / showSSLoadingBar)
    openLogModal(opts = {}) {
      clearRealtimeLogCountdown();
      const meta = opts.actionCode != null ? getActionProgressMeta(opts.actionCode) : null;
      const lm = uiState.logModal;
      lm.title = String(opts.title || (meta && meta.title) || '正在执行插件操作...');
      lm.subtitle = String(opts.subtitle || (meta && meta.subtitle) || '');
      lm.text = String(opts.text != null ? opts.text : '');
      lm.running = opts.running !== false;
      lm.unchanged = Boolean(opts.unchanged);
      lm.paused = false;
      lm.onClose = typeof opts.onClose === 'function' ? opts.onClose : null;
      lm.onFinish = typeof opts.onFinish === 'function' ? opts.onFinish : null;
      lm.onRestart = typeof opts.onRestart === 'function' ? opts.onRestart : null;
      lm.open = true;
    },

    setLogText(text) {
      uiState.logModal.text = String(text == null ? '' : text);
    },

    appendLogText(line) {
      const lm = uiState.logModal;
      const s = String(line == null ? '' : line);
      lm.text = lm.text ? `${lm.text}\n${s}` : s;
    },

    getLogText() {
      return uiState.logModal.text;
    },

    isLogOpen() {
      return uiState.logModal.open;
    },

    finishLogModal(opts = {}) {
      clearRealtimeLogCountdown();
      const lm = uiState.logModal;
      if (opts.note) {
        lm.text = lm.text ? `${lm.text}\n${opts.note}` : String(opts.note);
      }
      lm.running = false;
      lm.unchanged = Boolean(opts.unchanged || opts.showRestart);
      if (typeof opts.onClose === 'function') lm.onClose = opts.onClose;
      if (typeof opts.onFinish === 'function') lm.onFinish = opts.onFinish;
      if (typeof opts.onRestart === 'function') lm.onRestart = opts.onRestart;
      const finishCb = lm.onFinish;
      lm.onFinish = null;
      if (typeof finishCb === 'function') {
        try { finishCb(opts); } catch {}
      }
      if (opts.autoCloseSec && opts.autoCloseSec > 0) {
        api.startLogCountdown(opts.autoCloseSec);
      }
    },

    startLogCountdown(seconds = 5, onExpire = null) {
      clearRealtimeLogCountdown();
      const lm = uiState.logModal;
      lm.paused = false;
      let left = Number(seconds) || 5;
      const tick = () => {
        if (!lm.open || lm.paused) {
          clearRealtimeLogCountdown();
          return;
        }
        if (left <= 0) {
          clearRealtimeLogCountdown();
          api.closeLogModal(true);
          if (typeof onExpire === 'function') onExpire();
          return;
        }
        lm.countdown = left;
        left--;
        logCountdownTimer = setTimeout(tick, 1000);
      };
      tick();
    },

    pauseLogCountdown() {
      uiState.logModal.paused = true;
      clearRealtimeLogCountdown();
    },

    closeLogModal(invokeCallback = true) {
      clearRealtimeLogCountdown();
      const cb = uiState.logModal.onClose;
      uiState.logModal.open = false;
      uiState.logModal.running = false;
      uiState.logModal.onClose = null;
      uiState.logModal.onRestart = null;
      if (invokeCallback && typeof cb === 'function') {
        try { cb(); } catch (_) {}
      }
    },

    // Latency Settings modal
    openLatencySettings() {
      uiState.latencySettings.open = true;
    },
    closeLatencySettings() {
      uiState.latencySettings.open = false;
    },

    // Main Node Status Monitor Settings modal
    openStatusMonitor() {
      uiState.statusMonitor.open = true;
    },
    closeStatusMonitor() {
      uiState.statusMonitor.open = false;
    },

    // Plugin Update modal
    openPluginUpdate() {
      uiState.pluginUpdate.open = true;
    },
    closePluginUpdate() {
      uiState.pluginUpdate.open = false;
    },

    // Global GitHub Download & Mirror Settings modal
    openDownloadSource(opts = {}) {
      uiState.downloadSource.onSaved = typeof opts.onSaved === 'function' ? opts.onSaved : null;
      uiState.downloadSource.open = true;
    },
    closeDownloadSource() {
      uiState.downloadSource.open = false;
      uiState.downloadSource.onSaved = null;
    },

    // Detailed Status Diagnostic Dashboard modal (v2 structured two-stage)
    openProcStatus() {
      uiState.procStatus.open = true;
      uiState.procStatus.loading = true;
      uiState.procStatus.error = '';
      uiState.procStatus.lite = null;
      uiState.procStatus.net = null;
      uiState.procStatus.netLoading = false;
      uiState.procStatus.netError = '';
      uiState.procStatus.probe = null;
      uiState.procStatus.probeLoading = false;
      uiState.procStatus.probeError = '';
      uiState.procStatus.rawText = '';
    },
    setProcStatusLite(data, transport = '') {
      uiState.procStatus.lite = data || null;
      uiState.procStatus.transport = transport || uiState.procStatus.transport;
      uiState.procStatus.loading = false;
      uiState.procStatus.error = '';
    },
    setProcStatusError(err) {
      uiState.procStatus.error = String(err || '');
      uiState.procStatus.loading = false;
    },
    setProcStatusNetLoading(v) {
      uiState.procStatus.netLoading = Boolean(v);
      if (v) uiState.procStatus.netError = '';
    },
    setProcStatusNet(data) {
      uiState.procStatus.net = data || null;
      uiState.procStatus.netLoading = false;
      uiState.procStatus.netError = '';
    },
    setProcStatusNetError(err) {
      uiState.procStatus.netError = String(err || '');
      uiState.procStatus.netLoading = false;
    },
    setProcStatusProbeLoading(v) {
      uiState.procStatus.probeLoading = Boolean(v);
      if (v) uiState.procStatus.probeError = '';
    },
    setProcStatusProbe(data) {
      uiState.procStatus.probe = data || null;
      uiState.procStatus.probeLoading = false;
      uiState.procStatus.probeError = '';
    },
    setProcStatusProbeError(err) {
      uiState.procStatus.probeError = String(err || '');
      uiState.procStatus.probeLoading = false;
    },
    setProcStatusText(text, loading = false) {
      uiState.procStatus.rawText = String(text == null ? '' : text);
      uiState.procStatus.loading = Boolean(loading);
    },
    appendProcStatusText(chunk) {
      uiState.procStatus.rawText += String(chunk == null ? '' : chunk);
    },
    closeProcStatus() {
      uiState.procStatus.open = false;
    },

    // Help / About modal
    openHelp() {
      uiState.helpModal.open = true;
    },
    closeHelp() {
      uiState.helpModal.open = false;
    },

    // Airport-specific node DNS details modal
    openAirportDns(opts = {}) {
      uiState.airportDns.airportId = String(opts.airportId || '').trim();
      uiState.airportDns.label = String(opts.label || '').trim();
      uiState.airportDns.profileId = String(opts.profileId || '').trim();
      uiState.airportDns.open = true;
    },
    closeAirportDns() {
      uiState.airportDns.open = false;
    },
  };

  return api;
}

export const fssUi = createFssUi();
