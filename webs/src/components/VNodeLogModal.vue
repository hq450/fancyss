<script setup>
import { computed, inject, onBeforeUnmount, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import { fallback_copy_text } from '../runtime/utils.js';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';
import {
  VNODE_LOG_MODES,
  buildVNodeLogContext,
  parseVNodeLogText,
  vnodeEventsToPlainText,
} from '../shunt/vnode-log.js';

const props = defineProps({
  open: { type: Boolean, default: false },
  bridge: { type: Object, default: null },
  group: { type: Object, default: null },
  groups: { type: Array, default: () => [] },
  nodes: { type: Array, default: () => [] },
  nodesHost: { type: Object, default: null },
});

const emit = defineEmits(['close']);
const skin = inject('fssSkin', ref('ASUSWRT'));
const modalRef = ref(null);
useModalA11y(() => props.open, modalRef, () => emit('close'));

const { modalStyle } = usePluginModalPosition(() => props.open, modalRef, {
  fallbackWidth: 760,
  matchViewportWidth: true,
  verticalAnchor: 'center',
  maxHeightRatio: 0.88,
  fixedHeight: 590,
});

const pagesHost = computed(() => props.bridge?.pagesHost || null);

const selectedBal = ref(''); // '' = all virtual nodes
const switchOnly = ref(false);
const logMode = ref(1);
const sizeBytes = ref(0);
const maxBytes = ref(131072);
const rawText = ref('');
const loading = ref(false);
const savingMode = ref(false);
const clearing = ref(false);
const autoRefresh = ref(true);
const copied = ref(false);
const statusNotice = ref('');

let cancelLoader = null;
let pollTimer = null;
let noticeTimer = null;

function groupBalTag(g) {
  const id = String(g?.id || '').trim();
  if (!id) return '';
  return id.startsWith('bal_') ? id : `bal_${id}`;
}

const activeGroupName = computed(() => {
  if (!selectedBal.value) return '全部虚拟节点';
  const hit = (props.groups || []).find((g) => groupBalTag(g) === selectedBal.value);
  return hit?.name || props.group?.name || selectedBal.value.replace(/^bal_/, '');
});

const logContext = computed(() =>
  buildVNodeLogContext({
    groups: props.groups,
    nodes: props.nodes,
    nodesHost: props.nodesHost,
  })
);

const parsedEvents = computed(() =>
  parseVNodeLogText(rawText.value, logContext.value, {
    balancerTag: selectedBal.value,
    switchOnly: switchOnly.value,
    newestFirst: true,
  })
);

const currentModeMeta = computed(
  () => VNODE_LOG_MODES.find((m) => m.value === Number(logMode.value)) || VNODE_LOG_MODES[1]
);

function formatBytesShort(bytes) {
  const n = Math.max(0, Number(bytes) || 0);
  if (n < 1024) return `${n} B`;
  if (n < 1024 * 1024) return `${(n / 1024).toFixed(n < 10240 ? 1 : 0)} KB`;
  return `${(n / (1024 * 1024)).toFixed(2)} MB`;
}

function flashNotice(text) {
  statusNotice.value = text;
  if (noticeTimer) clearTimeout(noticeTimer);
  noticeTimer = setTimeout(() => {
    statusNotice.value = '';
    noticeTimer = null;
  }, 2600);
}

function stopLoader() {
  if (typeof cancelLoader === 'function') {
    try { cancelLoader(); } catch { /* ignore */ }
    cancelLoader = null;
  }
}

function stopPoll() {
  if (pollTimer) {
    clearTimeout(pollTimer);
    pollTimer = null;
  }
}

function schedulePoll() {
  stopPoll();
  if (!props.open || !autoRefresh.value) return;
  if (typeof document !== 'undefined' && document.hidden) return;
  pollTimer = setTimeout(async () => {
    pollTimer = null;
    if (!props.open || !autoRefresh.value) return;
    await refreshAll({ silent: true });
  }, 2500);
}

async function fetchStatus() {
  if (!pagesHost.value?.getRuntimeLogStatus) return;
  try {
    const st = await pagesHost.value.getRuntimeLogStatus();
    if (st && st.vnode) {
      const m = Number(st.vnode.mode);
      logMode.value = m === 0 || m === 2 ? m : 1;
      sizeBytes.value = Number(st.vnode.size_bytes || 0);
      maxBytes.value = Number(st.vnode.max_bytes || 131072);
    }
  } catch { /* ignore */ }
}

function fetchLog({ silent = false } = {}) {
  stopLoader();
  if (!pagesHost.value?.loadLog) {
    loading.value = false;
    return;
  }
  if (!silent) loading.value = true;
  let acc = '';
  cancelLoader = pagesHost.value.loadLog('vnode', {
    onLine: (line) => {
      acc += (acc ? '\n' : '') + String(line ?? '');
      rawText.value = acc;
    },
    onReplace: (full) => {
      acc = String(full || '');
      rawText.value = acc;
    },
    onDone: () => {
      loading.value = false;
      schedulePoll();
    },
    onError: () => {
      loading.value = false;
      schedulePoll();
    },
  });
}

async function refreshAll({ silent = false } = {}) {
  await fetchStatus();
  fetchLog({ silent });
}

async function changeMode(mode) {
  const next = Number(mode);
  if (savingMode.value || next === Number(logMode.value)) return;
  if (!pagesHost.value?.setVNodeLogMode) return;
  savingMode.value = true;
  try {
    const res = await pagesHost.value.setVNodeLogMode(next);
    if (res && res.ok) {
      logMode.value = next;
      const meta = VNODE_LOG_MODES.find((m) => m.value === next);
      flashNotice(`已切换至「${meta?.label || next}」档（实时热生效，无需重启 Xray）`);
      await refreshAll({ silent: true });
    } else {
      flashNotice(res?.message || '切换日志档位失败');
    }
  } finally {
    savingMode.value = false;
  }
}

async function clearLogs() {
  if (clearing.value || !pagesHost.value?.clearRuntimeLog) return;
  clearing.value = true;
  try {
    const res = await pagesHost.value.clearRuntimeLog('vnode');
    if (res && res.ok) {
      rawText.value = '';
      sizeBytes.value = 0;
      flashNotice('虚拟节点调度日志已清空');
    }
  } finally {
    clearing.value = false;
  }
}

async function copyLogs() {
  const txt = vnodeEventsToPlainText(parsedEvents.value);
  if (!txt) return;
  try {
    if (navigator.clipboard?.writeText) {
      await navigator.clipboard.writeText(txt);
    } else {
      fallback_copy_text(txt);
    }
    copied.value = true;
    setTimeout(() => { copied.value = false; }, 1600);
  } catch {
    fallback_copy_text(txt);
    copied.value = true;
    setTimeout(() => { copied.value = false; }, 1600);
  }
}

function toggleAutoRefresh() {
  autoRefresh.value = !autoRefresh.value;
  if (autoRefresh.value) {
    refreshAll({ silent: true });
  } else {
    stopPoll();
  }
}

watch(
  () => [props.open, props.group?.id],
  ([isOpen]) => {
    if (isOpen) {
      selectedBal.value = props.group?.id ? groupBalTag(props.group) : '';
      switchOnly.value = false;
      statusNotice.value = '';
      refreshAll({ silent: false });
    } else {
      stopLoader();
      stopPoll();
    }
  },
  { immediate: true }
);

onBeforeUnmount(() => {
  stopLoader();
  stopPoll();
  if (noticeTimer) clearTimeout(noticeTimer);
});
</script>

<template>
  <Teleport to="body">
    <div v-if="open" class="fss-modal-portal" :data-fss-skin="skin">
      <div class="fss-modal-mask" @click.self="emit('close')">
        <div
          ref="modalRef"
          class="fss-modal fss-vlog-modal"
          :style="modalStyle"
          role="dialog"
          aria-modal="true"
          :aria-label="`虚拟节点调度日志 · ${activeGroupName}`"
          tabindex="-1"
        >
          <div class="fss-modal-head">
            <span class="fss-head-row">
              <FssIcon name="terminal" size="md" />
              <span>虚拟节点调度日志</span>
              <span class="fss-badge fss-badge--purple">{{ activeGroupName }}</span>
            </span>
            <button type="button" class="fss-icon-btn" aria-label="关闭弹窗" @click="emit('close')">
              <FssIcon name="x" size="sm" />
            </button>
          </div>

          <!-- Mode & Filter Strip -->
          <div class="fss-vlog-toolbar">
            <div class="fss-vlog-tb-left">
              <span class="fss-vlog-lbl">记录档位</span>
              <div class="fss-vlog-seg" role="radiogroup" aria-label="虚拟节点日志记录档位">
                <button
                  v-for="m in VNODE_LOG_MODES"
                  :key="m.value"
                  type="button"
                  class="fss-vlog-seg-btn"
                  :class="{ 'is-active': Number(logMode) === m.value }"
                  :disabled="savingMode"
                  :title="m.desc"
                  @click="changeMode(m.value)"
                >
                  {{ m.label }}
                </button>
              </div>
              <select
                v-if="(groups || []).length > 1"
                v-model="selectedBal"
                class="fss-select fss-vlog-sel"
                aria-label="按虚拟节点筛选"
              >
                <option value="">全部虚拟节点</option>
                <option v-for="(g, idx) in groups" :key="g.id" :value="groupBalTag(g)">
                  V{{ idx + 1 }}. {{ g.name }}
                </option>
              </select>
              <label class="fss-vlog-chk">
                <input v-model="switchOnly" type="checkbox" />
                <span>仅看切换</span>
              </label>
            </div>
            <div class="fss-vlog-tb-right">
              <button
                type="button"
                class="fss-btn fss-btn--xs"
                :class="{ 'fss-btn--primary': autoRefresh }"
                :title="autoRefresh ? '点击暂停 2.5s 自动刷新' : '点击开启自动刷新'"
                @click="toggleAutoRefresh"
              >
                <span v-if="autoRefresh" class="fss-vlog-dot" aria-hidden="true" />
                <span>{{ autoRefresh ? '实时' : '已暂停' }}</span>
              </button>
              <button type="button" class="fss-btn fss-btn--xs" :disabled="loading" @click="refreshAll({ silent: false })">
                <FssIcon name="sync" size="xs" />
                <span>刷新</span>
              </button>
              <button type="button" class="fss-btn fss-btn--xs" :disabled="!parsedEvents.length" @click="copyLogs">
                <FssIcon :name="copied ? 'check' : 'copy'" size="xs" />
                <span>{{ copied ? '已复制' : '复制' }}</span>
              </button>
              <button type="button" class="fss-btn fss-btn--xs" :disabled="clearing || !rawText.trim()" @click="clearLogs">
                <span>清空</span>
              </button>
            </div>
          </div>

          <div class="fss-vlog-subbar">
            <span class="fss-vlog-mode-tip">
              <FssIcon name="info" size="xs" />
              <span>{{ statusNotice || currentModeMeta.desc }}</span>
            </span>
          </div>

          <!-- Event Timeline Body -->
          <div class="fss-vlog-body">
            <div v-if="loading && !parsedEvents.length" class="fss-vlog-empty">
              正在读取虚拟节点调度日志…
            </div>
            <div v-else-if="!parsedEvents.length" class="fss-vlog-empty">
              <template v-if="Number(logMode) === 0">
                当前已关闭虚拟节点调度日志；点击上方「标准」或「详细」即可实时开始记录，无需重启 Xray。
              </template>
              <template v-else-if="switchOnly">
                当前筛选条件下暂无出口切换记录，取消勾选「仅看切换」可查看探活保护与复测等事件。
              </template>
              <template v-else>
                暂无调度日志记录。虚拟节点选定主出口、发生主动让位、竞争取代或手动锁定时将自动记录于此。
              </template>
            </div>
            <div v-else class="fss-vlog-list">
              <div
                v-for="ev in parsedEvents"
                :key="ev.id"
                class="fss-vlog-row"
                :class="`is-${ev.badge.tone}`"
              >
                <span class="fss-vlog-time fss-mono" :title="ev.timeText">{{ ev.timeText }}</span>
                <span class="fss-vlog-badge" :class="`is-${ev.badge.tone}`">{{ ev.badge.label }}</span>
                <div class="fss-vlog-main">
                  <div class="fss-vlog-line1">
                    <span v-if="!selectedBal" class="fss-vlog-grp">{{ ev.groupName }}</span>
                    <span v-if="ev.transitionText" class="fss-vlog-trans">{{ ev.transitionText }}</span>
                  </div>
                  <div class="fss-vlog-reason">{{ ev.reasonText }}</div>
                </div>
              </div>
            </div>
          </div>

          <div class="fss-modal-foot">
            <span class="fss-vlog-foot-meta fss-mono">
              共 {{ parsedEvents.length }} 条（最新在顶）· 内存缓冲 {{ formatBytesShort(sizeBytes) }} / {{ formatBytesShort(maxBytes) }}（不写闪存）
            </span>
            <div class="fss-foot-spacer" />
            <button type="button" class="fss-btn fss-btn--sm" @click="emit('close')">关闭</button>
          </div>
        </div>
      </div>
    </div>
  </Teleport>
</template>

<style scoped>
.fss-modal-mask {
  position: fixed;
  inset: 0;
  z-index: 9999;
  background: var(--fss-mask);
  backdrop-filter: blur(5px);
  -webkit-backdrop-filter: blur(5px);
}
.fss-vlog-modal {
  position: fixed;
  display: flex;
  flex-direction: column;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-modal-border, var(--fss-brand-border));
  background: var(--fss-modal-bg);
  box-shadow: var(--fss-modal-shadow);
  overflow: hidden;
  color: var(--fss-text);
}
.fss-modal-head {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 10px 14px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  font-size: 13.5px;
  font-weight: 600;
}
.fss-head-row {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  min-width: 0;
}
.fss-vlog-toolbar {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
  padding: 8px 12px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface);
}
.fss-vlog-tb-left,
.fss-vlog-tb-right {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  flex-wrap: wrap;
}
.fss-vlog-lbl {
  font-size: 11.5px;
  color: var(--fss-text-3);
  white-space: nowrap;
}
.fss-vlog-seg {
  display: inline-flex;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  overflow: hidden;
}
.fss-vlog-seg-btn {
  border: 0;
  border-right: 1px solid var(--fss-border);
  background: transparent;
  color: var(--fss-text-2);
  font: inherit;
  font-size: 11.5px;
  padding: 3px 9px;
  cursor: pointer;
  white-space: nowrap;
  transition: background 0.12s ease, color 0.12s ease;
}
.fss-vlog-seg-btn:last-child { border-right: 0; }
.fss-vlog-seg-btn:hover:not(:disabled) { background: var(--fss-surface-hover); color: var(--fss-text); }
.fss-vlog-seg-btn.is-active {
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
}
.fss-vlog-sel {
  height: 25px;
  font-size: 11.5px;
  max-width: 150px;
}
.fss-vlog-chk {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 11.5px;
  color: var(--fss-text-2);
  cursor: pointer;
  white-space: nowrap;
}
.fss-vlog-chk input {
  accent-color: var(--fss-brand);
  margin: 0;
  cursor: pointer;
}
.fss-vlog-dot {
  display: inline-block;
  width: 6px;
  height: 6px;
  border-radius: 50%;
  background: currentColor;
  animation: fss-vlog-pulse 1.5s infinite ease-in-out;
}
@keyframes fss-vlog-pulse {
  0%, 100% { opacity: 1; }
  50% { opacity: 0.35; }
}
.fss-vlog-subbar {
  flex-shrink: 0;
  padding: 5px 12px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}
.fss-vlog-mode-tip {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 11px;
  color: var(--fss-text-3);
  line-height: 1.35;
}
.fss-vlog-body {
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  background: var(--fss-log-bg, rgba(0, 0, 0, 0.22));
  padding: 8px 10px;
}
.fss-vlog-empty {
  padding: 46px 18px;
  text-align: center;
  font-size: 12px;
  color: var(--fss-text-3);
  line-height: 1.6;
}
.fss-vlog-list {
  display: flex;
  flex-direction: column;
  gap: 5px;
}
.fss-vlog-row {
  display: grid;
  grid-template-columns: 128px 66px minmax(0, 1fr);
  align-items: start;
  gap: 8px;
  padding: 6px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  font-size: 11.5px;
  line-height: 1.42;
}
.fss-vlog-row.is-warn { border-left: 2px solid var(--fss-warn-text, #f59e0b); }
.fss-vlog-row.is-danger { border-left: 2px solid var(--fss-block-text, #ef4444); }
.fss-vlog-row.is-brand { border-left: 2px solid var(--fss-brand-text, #38bdf8); }
.fss-vlog-row.is-ok { border-left: 2px solid var(--fss-direct-text, #22c55e); }
.fss-vlog-row.is-purple { border-left: 2px solid var(--fss-purple, #a78bfa); }
.fss-vlog-time {
  font-size: 11px;
  color: var(--fss-text-3);
  white-space: nowrap;
  padding-top: 1px;
}
.fss-vlog-badge {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  padding: 1px 6px;
  border-radius: 4px;
  font-size: 10.5px;
  font-weight: 600;
  white-space: nowrap;
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text-2);
}
.fss-vlog-badge.is-warn {
  background: var(--fss-warn-soft);
  border-color: var(--fss-warn-border);
  color: var(--fss-warn-text);
}
.fss-vlog-badge.is-danger {
  background: var(--fss-block-soft);
  border-color: var(--fss-block-border);
  color: var(--fss-block-text);
}
.fss-vlog-badge.is-brand {
  background: var(--fss-brand-soft);
  border-color: var(--fss-brand-border);
  color: var(--fss-brand-text);
}
.fss-vlog-badge.is-ok {
  background: var(--fss-direct-soft);
  border-color: var(--fss-direct-border);
  color: var(--fss-direct-text);
}
.fss-vlog-badge.is-purple {
  background: var(--fss-purple-soft);
  border-color: var(--fss-purple-border);
  color: var(--fss-purple);
}
.fss-vlog-main {
  min-width: 0;
  display: flex;
  flex-direction: column;
  gap: 2px;
}
.fss-vlog-line1 {
  display: flex;
  align-items: center;
  gap: 6px;
  flex-wrap: wrap;
}
.fss-vlog-grp {
  font-size: 10.5px;
  padding: 0 5px;
  border-radius: 3px;
  background: var(--fss-purple-soft);
  color: var(--fss-purple);
  font-weight: 600;
}
.fss-vlog-trans {
  font-weight: 600;
  color: var(--fss-text);
  word-break: break-word;
}
.fss-vlog-reason {
  color: var(--fss-text-2);
  word-break: break-word;
}
.fss-modal-foot {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 9px 14px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}
.fss-vlog-foot-meta {
  font-size: 11px;
  color: var(--fss-text-3);
}
.fss-foot-spacer { flex: 1; }

@media (max-width: 600px) {
  .fss-vlog-row {
    grid-template-columns: 1fr;
    gap: 4px;
  }
}
</style>
