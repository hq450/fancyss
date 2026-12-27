<script setup>
import { ref, computed, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';

const props = defineProps({
  open: { type: Boolean, default: false },
  kind: { type: String, default: 'black' }, // 'black' | 'white'
  snapshot: { type: Object, default: null },
  canJump: { type: Boolean, default: false },
});

const emit = defineEmits(['close', 'jump-edit']);

const modalRef = ref(null);
useModalA11y(() => props.open, modalRef, () => emit('close'));
const { modalStyle } = usePluginModalPosition(() => props.open, modalRef, {
  fallbackWidth: 640,
  matchViewportWidth: false,
  verticalAnchor: 'center',
  maxHeightRatio: 0.84,
  watchSources: () => `${props.kind}:${searchQuery.value}`,
});

const searchQuery = ref('');
const copied = ref(false);

watch(
  () => [props.open, props.kind],
  () => {
    if (!props.open) return;
    searchQuery.value = '';
    copied.value = false;
  }
);

function parseLines(raw) {
  const seen = new Set();
  const out = [];
  for (const line of String(raw || '').split(/\r?\n/)) {
    const clean = line.replace(/#.*$/, '').trim();
    if (clean && !seen.has(clean)) {
      seen.add(clean);
      out.push(clean);
    }
  }
  return out;
}

const isBlack = computed(() => props.kind !== 'white');
const title = computed(() => (isBlack.value ? '当前生效 · 全局黑名单' : '当前生效 · 全局白名单'));
const roleBadge = computed(() => (isBlack.value ? '未命中规则时走主节点' : '最高优先级 · 优先直连'));

const domainItems = computed(() => {
  const snap = props.snapshot || {};
  const list = parseLines(isBlack.value ? snap.blackDomain : snap.whiteDomain).map((value) => ({
    value,
    builtin: false,
    tag: '',
  }));
  if (isBlack.value && snap.proxyNewb) {
    const existing = list.find((item) => item.value.toLowerCase() === 'bing.com');
    if (existing) {
      existing.tag = '含必应强制代理';
    } else {
      list.unshift({
        value: 'bing.com',
        builtin: true,
        tag: '必应强制代理 · 附加功能',
      });
    }
  }
  return list;
});

const ipItems = computed(() => {
  const snap = props.snapshot || {};
  return parseLines(isBlack.value ? snap.blackIp : snap.whiteIp);
});

const totalCount = computed(() => domainItems.value.length + ipItems.value.length);

const filteredDomains = computed(() => {
  const q = searchQuery.value.trim().toLowerCase();
  if (!q) return domainItems.value;
  return domainItems.value.filter(
    (item) => item.value.toLowerCase().includes(q) || (item.tag && item.tag.toLowerCase().includes(q))
  );
});

const filteredIps = computed(() => {
  const q = searchQuery.value.trim().toLowerCase();
  if (!q) return ipItems.value;
  return ipItems.value.filter((ip) => ip.toLowerCase().includes(q));
});

async function copyAll() {
  const lines = [];
  if (domainItems.value.length) {
    lines.push(isBlack.value ? '# 全局黑名单域名' : '# 全局白名单域名');
    for (const item of domainItems.value) {
      lines.push(item.tag ? `${item.value}  # ${item.tag}` : item.value);
    }
  }
  if (ipItems.value.length) {
    if (lines.length) lines.push('');
    lines.push(isBlack.value ? '# 全局黑名单 IP / CIDR' : '# 全局白名单 IP / CIDR');
    lines.push(...ipItems.value);
  }
  if (!lines.length) return;
  try {
    await navigator.clipboard?.writeText(lines.join('\n'));
    copied.value = true;
    setTimeout(() => { copied.value = false; }, 1800);
  } catch {
    copied.value = false;
  }
}
</script>

<template>
  <div v-if="open" class="fss-modal-mask" @click.self="emit('close')">
    <div
      ref="modalRef"
      class="fss-modal"
      :style="modalStyle"
      role="dialog"
      aria-modal="true"
      :aria-label="title"
      tabindex="-1"
    >
      <div class="fss-modal-head">
        <div class="fss-head-left">
          <span class="fss-kind-dot" :class="isBlack ? 'is-black' : 'is-white'">{{ isBlack ? '黑' : '白' }}</span>
          <span>{{ title }}</span>
          <span class="fss-count-pill">共 {{ totalCount }} 条</span>
          <span class="fss-role-pill" :class="isBlack ? 'is-black' : 'is-white'">{{ roleBadge }}</span>
        </div>
        <button type="button" class="fss-icon-btn" aria-label="关闭弹窗" @click="emit('close')">
          <FssIcon name="x" size="sm" />
        </button>
      </div>

      <div class="fss-modal-body">
        <div v-if="totalCount > 6" class="fss-search-wrap">
          <input
            v-model="searchQuery"
            class="fss-input fss-search-input"
            placeholder="筛选域名或 IP / CIDR..."
            aria-label="筛选名单条目"
            autocomplete="off"
            data-1p-ignore="true"
            data-lpignore="true"
            data-bwignore="true"
          />
          <button
            v-if="searchQuery"
            type="button"
            class="fss-search-clear"
            aria-label="清空筛选"
            @click="searchQuery = ''"
          >×</button>
        </div>

        <div class="fss-wb-grid">
          <section class="fss-wb-pane">
            <div class="fss-wb-pane-head">
              <strong>{{ isBlack ? '黑名单域名' : '白名单域名' }}</strong>
              <span class="fss-wb-pane-cnt fss-mono">{{ filteredDomains.length }} / {{ domainItems.length }}</span>
            </div>
            <div class="fss-wb-list">
              <div
                v-for="item in filteredDomains"
                :key="item.value"
                class="fss-wb-row"
                :class="{ 'is-builtin': item.builtin }"
              >
                <span class="fss-wb-val fss-mono" :title="item.value">{{ item.value }}</span>
                <span v-if="item.tag" class="fss-wb-tag">{{ item.tag }}</span>
              </div>
              <div v-if="!filteredDomains.length" class="fss-wb-empty">
                {{ domainItems.length ? '无匹配的域名条目' : (isBlack ? '未配置自定义黑名单域名' : '未配置自定义白名单域名') }}
              </div>
            </div>
          </section>

          <section class="fss-wb-pane">
            <div class="fss-wb-pane-head">
              <strong>{{ isBlack ? '黑名单 IP / CIDR' : '白名单 IP / CIDR' }}</strong>
              <span class="fss-wb-pane-cnt fss-mono">{{ filteredIps.length }} / {{ ipItems.length }}</span>
            </div>
            <div class="fss-wb-list">
              <div v-for="ip in filteredIps" :key="ip" class="fss-wb-row">
                <span class="fss-wb-val fss-mono" :title="ip">{{ ip }}</span>
              </div>
              <div v-if="!filteredIps.length" class="fss-wb-empty">
                {{ ipItems.length ? '无匹配的 IP 条目' : (isBlack ? '未配置自定义黑名单 IP' : '未配置自定义白名单 IP') }}
              </div>
            </div>
          </section>
        </div>

        <div class="fss-wb-note">
          <template v-if="isBlack">
            以上条目来自「黑白名单」中的自定义黑名单{{ snapshot?.proxyNewb ? '（及「附加功能」开启的必应强制代理）' : '' }}。在 Xray 分流中，命中上方自定义规则后会优先走对应规则出口，其余黑名单目标统一交由当前主节点代理。
          </template>
          <template v-else>
            以上条目来自「黑白名单」中的自定义白名单。在内核分流与 Xray 分流中均具有最高优先级，命中后直接直连放行。
          </template>
        </div>
      </div>

      <div class="fss-modal-foot">
        <button
          v-if="totalCount > 0"
          type="button"
          class="fss-btn"
          @click="copyAll"
        >
          {{ copied ? '已复制 ✓' : '复制列表' }}
        </button>
        <div class="fss-foot-spacer" />
        <button
          v-if="canJump"
          type="button"
          class="fss-btn"
          @click="emit('jump-edit')"
        >
          前往「黑白名单」编辑 →
        </button>
        <button type="button" class="fss-btn fss-btn--primary" @click="emit('close')">关闭</button>
      </div>
    </div>
  </div>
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
.fss-modal {
  position: fixed;
  width: min(640px, calc(100vw - 24px));
  max-height: min(84dvh, 660px);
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
  gap: 8px;
  padding: 10px 14px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  font-size: 13px;
  font-weight: 600;
}
.fss-head-left {
  display: flex;
  align-items: center;
  gap: 7px;
  min-width: 0;
  flex-wrap: wrap;
}
.fss-kind-dot {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 20px;
  height: 20px;
  border-radius: 5px;
  font-size: 11px;
  font-weight: 700;
  flex-shrink: 0;
}
.fss-kind-dot.is-white {
  background: rgba(52, 211, 153, 0.2);
  color: var(--fss-direct-text);
  border: 1px solid rgba(52, 211, 153, 0.45);
}
.fss-kind-dot.is-black {
  background: rgba(56, 189, 248, 0.2);
  color: var(--fss-brand-text);
  border: 1px solid rgba(56, 189, 248, 0.45);
}
.fss-count-pill {
  font-size: 11px;
  font-weight: 600;
  padding: 1px 7px;
  border-radius: var(--fss-radius-pill);
  background: var(--fss-surface);
  border: 1px solid var(--fss-border);
  color: var(--fss-text-2);
}
.fss-role-pill {
  font-size: 11px;
  font-weight: 500;
  padding: 1px 7px;
  border-radius: var(--fss-radius-pill);
}
.fss-role-pill.is-white {
  background: var(--fss-direct-soft);
  color: var(--fss-direct-text);
}
.fss-role-pill.is-black {
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
}

.fss-modal-body {
  flex: 1 1 auto;
  min-height: 0;
  padding: 12px 14px;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 10px;
}

.fss-search-wrap {
  position: relative;
  display: flex;
  align-items: center;
}
.fss-search-input {
  width: 100%;
  padding-right: 26px;
}
.fss-search-clear {
  position: absolute;
  right: 6px;
  width: 18px;
  height: 18px;
  border: none;
  border-radius: 50%;
  background: transparent;
  color: var(--fss-text-3);
  cursor: pointer;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  font-size: 14px;
}
.fss-search-clear:hover {
  color: var(--fss-text);
  background: var(--fss-surface-hover);
}

.fss-wb-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 10px;
  min-height: 220px;
}
@media (max-width: 560px) {
  .fss-wb-grid {
    grid-template-columns: 1fr;
  }
}
.fss-wb-pane {
  display: flex;
  flex-direction: column;
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  overflow: hidden;
  min-height: 200px;
  max-height: 340px;
}
.fss-wb-pane-head {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 7px 10px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface);
  font-size: 12px;
  color: var(--fss-text);
}
.fss-wb-pane-cnt {
  font-size: 11px;
  color: var(--fss-text-3);
}
.fss-wb-list {
  flex: 1 1 auto;
  min-height: 0;
  overflow-y: auto;
  padding: 6px;
  display: flex;
  flex-direction: column;
  gap: 4px;
}
.fss-wb-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  padding: 4px 8px;
  border-radius: 5px;
  background: var(--fss-surface);
  border: 1px solid transparent;
  font-size: 12px;
  line-height: 1.4;
}
.fss-wb-row.is-builtin {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
}
.fss-wb-val {
  color: var(--fss-text);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  min-width: 0;
}
.fss-wb-tag {
  flex-shrink: 0;
  font-size: 10px;
  padding: 1px 6px;
  border-radius: var(--fss-radius-pill);
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-brand-border);
  color: var(--fss-brand-text);
}
.fss-wb-empty {
  padding: 28px 10px;
  text-align: center;
  font-size: 11.5px;
  color: var(--fss-text-3);
}
.fss-wb-note {
  font-size: 11.5px;
  line-height: 1.5;
  color: var(--fss-text-2);
  padding: 7px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}

.fss-modal-foot {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 10px 14px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}
.fss-foot-spacer { flex: 1; }

.fss-input {
  height: 30px;
  padding: 0 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-input-bg);
  color: var(--fss-text);
  font-size: 12px;
  outline: none;
  box-sizing: border-box;
}
.fss-input:focus { border-color: var(--fss-brand-border); }
.fss-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 4px;
  height: 30px;
  padding: 0 12px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text);
  font-family: inherit;
  font-size: 12px;
  font-weight: 500;
  cursor: pointer;
}
.fss-btn:hover { background: var(--fss-surface-hover); }
.fss-btn--primary {
  background: var(--fss-primary-bg);
  border-color: var(--fss-primary-bg);
  color: var(--fss-primary-fg);
  font-weight: 600;
}
.fss-btn--primary:hover { filter: brightness(1.06); }
.fss-icon-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 26px;
  height: 26px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid transparent;
  background: transparent;
  color: var(--fss-text-2);
  cursor: pointer;
}
.fss-icon-btn:hover {
  background: var(--fss-surface-hover);
  color: var(--fss-text);
}
.fss-mono {
  font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
}
</style>
