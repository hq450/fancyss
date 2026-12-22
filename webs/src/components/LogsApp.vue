<script setup>
import { computed, nextTick, onBeforeUnmount, onMounted, provide, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import { useShuntStore } from '../shared/useShuntStore.js';
import { parseLogLines } from '../shunt/pages-utils.js';

const props = defineProps({
  bridge: { type: Object, default: null },
  productionGuard: { type: Boolean, default: false },
});

const store = useShuntStore(props.bridge, props.productionGuard);
const { skin, pagesRefreshTick } = store;
provide('fssSkin', skin);

const pagesHost = computed(() => props.bridge?.pagesHost || null);

const activeView = ref('plugin'); // 'plugin' | 'subscribe'
const rawText = ref('');
const loading = ref(false);
const errorText = ref('');
const keyword = ref('');
const levelFilter = ref('all'); // 'all' | 'warn_err' | 'success'
const lineWrap = ref(true);
const autoScroll = ref(true);
const copied = ref(false);
const viewportRef = ref(null);
let cancelLoader = null;

const allLines = computed(() => parseLogLines(rawText.value));
const errorWarnCount = computed(() => allLines.value.filter((l) => l.level === 'error' || l.level === 'warn').length);

const filteredLines = computed(() => {
  const q = keyword.value.trim().toLowerCase();
  const lv = levelFilter.value;
  return allLines.value.filter((l) => {
    if (lv === 'warn_err' && l.level !== 'error' && l.level !== 'warn') return false;
    if (lv === 'success' && l.level !== 'success') return false;
    if (q && !l.text.toLowerCase().includes(q)) return false;
    return true;
  });
});

async function scrollBottom() {
  if (!autoScroll.value) return;
  await nextTick();
  if (viewportRef.value) {
    viewportRef.value.scrollTop = viewportRef.value.scrollHeight;
  }
}

function stopCurrentLoader() {
  if (typeof cancelLoader === 'function') {
    try { cancelLoader(); } catch { /* ignore */ }
    cancelLoader = null;
  }
}

function fetchLog(view = activeView.value) {
  stopCurrentLoader();
  activeView.value = view === 'subscribe' ? 'subscribe' : 'plugin';
  rawText.value = '';
  errorText.value = '';
  loading.value = true;

  if (!pagesHost.value?.loadLog) {
    loading.value = false;
    errorText.value = '当前宿主未提供日志读取接口。';
    return;
  }

  let acc = '';
  cancelLoader = pagesHost.value.loadLog(activeView.value, {
    onLine: (line) => {
      acc += (acc ? '\n' : '') + String(line ?? '');
      rawText.value = acc;
      scrollBottom();
    },
    onReplace: (full) => {
      acc = String(full || '');
      rawText.value = acc;
      scrollBottom();
    },
    onDone: () => {
      loading.value = false;
      scrollBottom();
    },
    onError: (msg) => {
      loading.value = false;
      errorText.value = String(msg || (activeView.value === 'subscribe' ? '暂无订阅日志或获取失败。' : '获取插件日志失败。'));
    },
  });
}

async function copyAll() {
  const txt = filteredLines.value.map((l) => l.text).join('\n');
  if (!txt) return;
  try {
    await navigator.clipboard.writeText(txt);
    copied.value = true;
    setTimeout(() => { copied.value = false; }, 1600);
  } catch { /* ignore */ }
}

function downloadLog() {
  const txt = filteredLines.value.map((l) => l.text).join('\n');
  if (!txt) return;
  const blob = new Blob([txt], { type: 'text/plain;charset=utf-8' });
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = activeView.value === 'subscribe' ? 'fancyss_subscribe_log.txt' : 'fancyss_plugin_log.txt';
  a.click();
  URL.revokeObjectURL(url);
}

let detachStore = null;
onMounted(() => {
  detachStore = store.attach();
  fetchLog('plugin');
});

onBeforeUnmount(() => {
  stopCurrentLoader();
  if (detachStore) detachStore();
});

watch(pagesRefreshTick, () => {
  fetchLog(activeView.value);
});
watch(() => props.bridge?.getSkin?.(), () => {
  if (props.bridge?.getSkin) skin.value = props.bridge.getSkin();
});
</script>

<template>
  <div class="fss-adv-shunt fss-logs-page" :data-fss-skin="skin">
    <!-- Top Header -->
    <header class="fss-topbar">
      <div class="fss-topbar-left">
        <div class="fss-topbar-title">
          <h2 class="fss-title-text">查看日志</h2>
          <span class="fss-badge fss-badge--muted">{{ allLines.length }} 行</span>
          <span v-if="errorWarnCount > 0" class="fss-badge fss-badge--warn">告警/异常 {{ errorWarnCount }}</span>
        </div>
        <div class="fss-topbar-meta">
          <span>优先通过 WebSocket 通道拉取插件运行日志与机场订阅任务日志</span>
        </div>
      </div>

      <div class="fss-topbar-actions">
        <div class="fss-seg-switch" role="tablist">
          <button
            type="button"
            class="fss-seg-btn"
            :class="{ 'is-active': activeView === 'plugin' }"
            role="tab"
            :aria-selected="activeView === 'plugin'"
            @click="fetchLog('plugin')"
          >
            <FssIcon name="terminal" size="xs" />
            <span>插件日志</span>
          </button>
          <button
            type="button"
            class="fss-seg-btn"
            :class="{ 'is-active': activeView === 'subscribe' }"
            role="tab"
            :aria-selected="activeView === 'subscribe'"
            @click="fetchLog('subscribe')"
          >
            <FssIcon name="sync" size="xs" />
            <span>订阅日志</span>
          </button>
        </div>
      </div>
    </header>

    <!-- Main Log Card -->
    <section class="fss-page-card fss-log-card">
      <div class="fss-log-toolbar">
        <div class="fss-log-search-wrap">
          <FssIcon name="search" size="xs" class="fss-log-search-ico" />
          <input
            v-model="keyword"
            type="text"
            class="fss-input fss-log-search"
            placeholder="过滤日志关键词（如 Xray / DNS / 失败）…"
            autocomplete="off"
            data-1p-ignore="true"
            data-lpignore="true"
          />
          <button v-if="keyword" type="button" class="fss-log-clear" aria-label="清除搜索" @click="keyword = ''">×</button>
        </div>

        <div class="fss-log-filters">
          <button type="button" class="fss-qchip" :class="{ 'is-active': levelFilter === 'all' }" @click="levelFilter = 'all'">全部</button>
          <button type="button" class="fss-qchip" :class="{ 'is-active': levelFilter === 'warn_err' }" @click="levelFilter = 'warn_err'">警告 / 错误</button>
          <button type="button" class="fss-qchip" :class="{ 'is-active': levelFilter === 'success' }" @click="levelFilter = 'success'">成功</button>
        </div>

        <div class="fss-log-ops">
          <button type="button" class="fss-btn fss-btn--xs" :class="{ 'fss-btn--primary': lineWrap }" title="切换自动换行" @click="lineWrap = !lineWrap">
            <FssIcon name="wrap" size="xs" />
            <span>换行</span>
          </button>
          <button type="button" class="fss-btn fss-btn--xs" :disabled="loading" @click="fetchLog(activeView)">
            <FssIcon name="sync" size="xs" />
            <span>{{ loading ? '读取中…' : '刷新' }}</span>
          </button>
          <button type="button" class="fss-btn fss-btn--xs" :disabled="!filteredLines.length" @click="copyAll">
            <FssIcon :name="copied ? 'check' : 'copy'" size="xs" />
            <span>{{ copied ? '已复制' : '复制' }}</span>
          </button>
          <button type="button" class="fss-btn fss-btn--xs" :disabled="!filteredLines.length" @click="downloadLog">
            <FssIcon name="download" size="xs" />
            <span>导出</span>
          </button>
        </div>
      </div>

      <div ref="viewportRef" class="fss-log-viewport" :class="{ 'is-wrap': lineWrap }">
        <div v-if="errorText" class="fss-log-empty is-err">{{ errorText }}</div>
        <div v-else-if="loading && !allLines.length" class="fss-log-empty">正在读取{{ activeView === 'subscribe' ? '订阅' : '插件' }}日志…</div>
        <div v-else-if="!filteredLines.length" class="fss-log-empty">
          {{ allLines.length ? '当前筛选条件下没有匹配的日志行。' : (activeView === 'subscribe' ? '暂无订阅日志记录。' : '暂无插件日志记录。') }}
        </div>
        <div v-else class="fss-log-lines fss-mono">
          <div v-for="ln in filteredLines" :key="ln.num" class="fss-log-line" :class="`is-${ln.level}`">
            <span class="fss-log-num">{{ ln.num }}</span>
            <span class="fss-log-txt">{{ ln.text }}</span>
          </div>
        </div>
      </div>

      <div class="fss-log-foot">
        <span>显示 {{ filteredLines.length }} / {{ allLines.length }} 行</span>
        <label class="fss-chk-inline">
          <input v-model="autoScroll" type="checkbox" />
          <span>加载完毕自动滚至底部</span>
        </label>
      </div>
    </section>
  </div>
</template>

<style scoped>
.fss-logs-page {
  display: flex;
  flex-direction: column;
  gap: 10px;
  padding: 10px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-panel-border);
  background: var(--fss-panel-bg);
}
.fss-page-card {
  padding: 12px 14px;
  border-radius: var(--fss-radius);
  background: var(--fss-surface);
  border: 1px solid var(--fss-border);
  display: flex;
  flex-direction: column;
  gap: 10px;
}
.fss-seg-switch {
  display: inline-flex;
  padding: 2px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
  gap: 2px;
}
.fss-seg-btn {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  height: 26px;
  padding: 0 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid transparent;
  background: transparent;
  color: var(--fss-text-2);
  font-size: 12px;
  font-weight: 500;
  cursor: pointer;
}
.fss-seg-btn.is-active {
  background: var(--fss-primary-bg);
  border-color: var(--fss-primary-border);
  color: var(--fss-primary-fg);
  font-weight: 600;
}

.fss-log-toolbar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
}
.fss-log-search-wrap {
  position: relative;
  flex: 1 1 200px;
  min-width: 160px;
  display: flex;
  align-items: center;
}
.fss-log-search-ico {
  position: absolute;
  left: 9px;
  color: var(--fss-text-3);
  pointer-events: none;
}
.fss-log-search {
  width: 100%;
  height: 28px;
  padding-left: 28px !important;
  padding-right: 24px !important;
}
.fss-log-clear {
  position: absolute;
  right: 6px;
  border: none;
  background: transparent;
  color: var(--fss-text-3);
  font-size: 14px;
  cursor: pointer;
}
.fss-log-filters,
.fss-log-ops {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 5px;
}
.fss-qchip {
  height: 25px;
  padding: 0 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-btn-bg);
  color: var(--fss-text-2);
  font-size: 11.5px;
  cursor: pointer;
}
.fss-qchip.is-active {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
}

.fss-log-viewport {
  height: 540px;
  overflow: auto;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-input-bg);
  border: 1px solid var(--fss-border-strong);
  padding: 8px 0;
}
.fss-log-lines {
  display: table;
  width: 100%;
  font-size: 11.5px;
  line-height: 1.55;
}
.fss-log-line {
  display: table-row;
}
.fss-log-line:hover {
  background: rgba(255, 255, 255, 0.04);
}
.fss-log-num {
  display: table-cell;
  width: 44px;
  padding: 0 10px 0 8px;
  text-align: right;
  color: var(--fss-text-3);
  opacity: 0.65;
  user-select: none;
  vertical-align: top;
}
.fss-log-txt {
  display: table-cell;
  padding: 0 12px 0 2px;
  color: var(--fss-text-2);
  white-space: pre;
}
.fss-log-viewport.is-wrap .fss-log-txt {
  white-space: pre-wrap;
  word-break: break-word;
}
.fss-log-line.is-section .fss-log-txt { color: var(--fss-brand-text); font-weight: 600; }
.fss-log-line.is-error .fss-log-txt { color: var(--fss-block-text); }
.fss-log-line.is-warn .fss-log-txt { color: var(--fss-warn-text); }
.fss-log-line.is-success .fss-log-txt { color: var(--fss-direct-text); }

.fss-log-empty {
  padding: 40px 16px;
  text-align: center;
  font-size: 12.5px;
  color: var(--fss-text-3);
}
.fss-log-empty.is-err { color: var(--fss-block-text); }

.fss-log-foot {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 8px;
  font-size: 11.5px;
  color: var(--fss-text-3);
}
.fss-chk-inline {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  cursor: pointer;
}
</style>
