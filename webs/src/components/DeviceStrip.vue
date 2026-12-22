<script setup>
import DeviceIcon from './DeviceIcon.vue';
import { computed, onBeforeUnmount, ref, watch } from 'vue';

const props = defineProps({
  card: { type: Object, required: true },
  filtered: Boolean,
  index: { type: Number, required: true },
  total: { type: Number, required: true },
  pinned: Boolean,
  expanded: Boolean,
  modified: Boolean,
  name: { type: String, required: true },
  address: String,
  description: String,
  mode: { type: String, required: true },
  metric: String,
  route: String,
  routeLabel: String,
  summary: String,
  warning: String,
  warningTip: String,
});
const emit = defineEmits(['expand', 'toggle', 'move', 'edit', 'manage-members', 'export-template', 'duplicate', 'delete']);
const canDrag = computed(() => !props.filtered && !props.pinned && props.total > 1);
const paused = computed(() => !props.pinned && props.card.enabled === false);
const menu = ref(false);
const menuButton = ref(null);
const actions = ref(null);
const showInfo = ref(false);
const status = computed(() => paused.value ? '已暂停' : props.warning);

function outside(e) {
  if (!actions.value?.contains(e.target)) menu.value = false;
}
function dismiss() {
  menu.value = false;
  menuButton.value?.focus();
}
function move(to) {
  dismiss();
  emit('move', { from: props.index, to });
}
watch(menu, open => {
  if (open) document.addEventListener('pointerdown', outside, true);
  else document.removeEventListener('pointerdown', outside, true);
});
watch(() => props.expanded, () => { showInfo.value = false; });
onBeforeUnmount(() => document.removeEventListener('pointerdown', outside, true));
</script>

<template>
  <div class="fss-strip" :class="{ 'can-drag': canDrag }">
    <button
      type="button"
      class="fss-strip-main"
      :aria-expanded="expanded"
      :aria-label="[expanded ? '收起' : '展开', name, address, status, mode, metric, routeLabel, route, modified && '未应用'].filter(Boolean).join(' ')"
      :aria-controls="expanded ? 'fss-body-' + card.id : undefined"
      :aria-keyshortcuts="canDrag ? 'Alt+ArrowUp Alt+ArrowDown' : undefined"
      @click="emit('expand')"
    >
      <span class="fss-strip-identity" :data-fss-touch-drag="canDrag ? '' : undefined" :title="description">
        <DeviceIcon :name="pinned ? 'network' : card.icon" />
        <span class="fss-strip-name" :title="name">{{ name }}</span>
        <span v-if="modified" class="fss-mod-dot" title="此卡片存在未应用修改" />
        <span v-if="status" class="fss-strip-status" :class="{ 'is-paused': paused }" :title="paused ? status : warningTip">{{ status }}</span>
        <span v-if="address" class="fss-strip-addr fss-mono">{{ address }}</span>
      </span>
      <span class="fss-strip-path" :title="summary">
        <span class="fss-strip-mode">{{ mode }}</span>
        <span class="fss-strip-metric">{{ metric }}</span>
        <span class="fss-strip-route"><span v-if="routeLabel">{{ routeLabel }}</span>{{ route }}</span>
      </span>
      <svg v-if="pinned" class="fss-fixed" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.4" aria-hidden="true">
        <rect x="3" y="7" width="10" height="7" rx="1.5" />
        <path d="M5 7V5a3 3 0 1 1 6 0v2" />
      </svg>
    </button>

    <div v-if="!pinned" ref="actions" class="fss-card-ops" @keydown.esc.stop="dismiss"
      @focusout="!actions?.contains($event.relatedTarget) && (menu = false)">
      <button type="button" class="fss-bar-btn fss-bar-btn--desk-only" :class="{ 'is-paused-btn': paused }"
        :title="paused ? '恢复策略' : '暂停策略'" @click="menu = false; emit('toggle')">
        <svg viewBox="0 0 16 16" width="13" height="13" fill="currentColor" aria-hidden="true">
          <path v-if="paused" d="M4 3l9 5-9 5Z" />
          <path v-else d="M4 3h3v10H4zm5 0h3v10H9z" />
        </svg>
      </button>
      <div class="fss-more-wrap">
        <button ref="menuButton" type="button" class="fss-bar-btn fss-bar-btn--more" aria-haspopup="menu"
          :aria-expanded="menu" :aria-label="name + '的更多操作'" title="更多操作" @click="menu = !menu">⋯</button>
        <div v-if="menu" class="fss-more-menu" role="menu">
          <button type="button" class="fss-more-item" role="menuitem" @click="dismiss(); emit('manage-members')">管理适用设备</button>
          <button type="button" class="fss-more-item" role="menuitem" @click="dismiss(); emit('edit')">编辑策略设置</button>
          <button type="button" class="fss-more-item" role="menuitem" @click="dismiss(); emit('toggle')">{{ paused ? '恢复策略' : '暂停策略' }}</button>
          <button type="button" class="fss-more-item" role="menuitem" @click="dismiss(); emit('duplicate')">复制为新策略</button>
          <button type="button" class="fss-more-item" role="menuitem" @click="dismiss(); emit('export-template')">导出共享模板</button>
          <button type="button" class="fss-more-item" role="menuitem" @click="dismiss(); showInfo = !showInfo">{{ showInfo ? '隐藏' : '查看' }}匹配说明</button>
          <div class="fss-more-sep" />
          <button type="button" class="fss-more-item" role="menuitem" :disabled="filtered || index === 0" @click="move(index - 1)">上移一位</button>
          <button type="button" class="fss-more-item" role="menuitem" :disabled="filtered || index >= total - 1" @click="move(index + 1)">下移一位</button>
          <button type="button" class="fss-more-item" role="menuitem" :disabled="filtered || index === 0" @click="move(0)">移至首位</button>
          <div class="fss-more-sep" />
          <button type="button" class="fss-more-item is-danger" role="menuitem" @click="dismiss(); emit('delete')">删除策略</button>
        </div>
      </div>
    </div>
  </div>
  <div v-if="showInfo" class="fss-match-info">
    <span>{{ description }}</span>
    <button type="button" class="fss-icon-btn" aria-label="关闭匹配说明" @click="showInfo = false">×</button>
  </div>
</template>

<style scoped>
.fss-strip {
  --ops-size: 68px;
  display: flex;
  align-items: stretch;
  position: relative;
  user-select: none;
}
.fss-strip-main {
  display: grid;
  grid-template-columns: minmax(0, 1fr) 298px;
  align-items: center;
  width: 100%;
  min-width: 0;
  min-height: 44px;
  padding: 0 var(--ops-size) 0 12px;
  background: transparent;
  border: 0;
  border-radius: var(--fss-radius);
  color: var(--fss-text);
  font: inherit;
  cursor: pointer;
  text-align: left;
  white-space: nowrap;
}
.can-drag .fss-strip-main { cursor: grab; }
.fss-strip-identity, .fss-strip-path, .fss-card-ops {
  display: flex;
  align-items: center;
  gap: 8px;
  min-width: 0;
}
.fss-strip-identity { padding-right: 14px; min-height: 36px; }
.fss-device-icon { flex: none; width: 17px; height: 17px; color: var(--fss-text-2); }
.fss-strip-name, .fss-strip-addr, .fss-strip-route {
  white-space: nowrap;
  text-overflow: ellipsis;
  overflow: hidden;
  min-width: 0;
}
.fss-strip-name { font-weight: 600; }
.fss-strip-identity:has(.fss-strip-status:not(.is-paused)) .fss-strip-addr { flex-shrink: 1; }
.fss-strip-addr { flex: none; width: 132px; margin-left: auto; color: var(--fss-text-3); font-size: 11.5px; }
.fss-strip-status { flex: none; font-size: 11px; color: var(--fss-warn-text); }
.fss-strip-status.is-paused { color: var(--fss-text); }
.fss-mod-dot { flex: none; width: 6px; height: 6px; border-radius: 50%; background: var(--fss-warn); }
.fss-strip-path {
  display: grid;
  grid-template-columns: 80px 66px minmax(0, 1fr);
  font-size: 12px;
  gap: 4px;
}
.fss-strip-mode { color: var(--fss-text); font-weight: 500; }
.fss-strip-metric, .fss-strip-route span { color: var(--fss-text-2); font-size: 11.5px; }
.fss-strip-route span { margin-right: 6px; }
.fss-strip-metric { font-variant-numeric: tabular-nums; overflow: hidden; text-overflow: ellipsis; }
.fss-fixed { width: 14px; height: 14px; color: var(--fss-text-3); position: absolute; right: 14px; }
.fss-card-ops { position: absolute; right: 6px; top: 8px; gap: 1px; }
.fss-bar-btn {
  display: flex;
  align-items: center;
  justify-content: center;
  width: 28px;
  height: 28px;
  padding: 0;
  border: none;
  border-radius: 5px;
  background: transparent;
  color: var(--fss-text-2);
  cursor: pointer;
  font-size: 16px;
  line-height: 1;
}
.fss-bar-btn:hover, .fss-more-item:hover:not(:disabled) {
  background: var(--fss-surface-hover);
  color: var(--fss-text);
}
.fss-bar-btn.is-paused-btn { color: var(--fss-direct); }
.fss-more-wrap { position: relative; }
.fss-more-menu {
  z-index: 90;
  position: absolute;
  top: calc(100% + 5px);
  right: 0;
  min-width: 148px;
  padding: 5px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-brand-border);
  background: var(--fss-modal-bg);
  box-shadow: var(--fss-modal-shadow);
  display: flex;
  flex-direction: column;
  gap: 2px;
}
.fss-more-item {
  border: none;
  background: transparent;
  color: var(--fss-text);
  font: inherit;
  font-size: 12px;
  text-align: left;
  padding: 6px 9px;
  border-radius: 4px;
  cursor: pointer;
  white-space: nowrap;
}
.fss-more-item:disabled { opacity: 0.35; cursor: not-allowed; }
.fss-more-item.is-danger { color: var(--fss-block-text); }
.fss-more-item.is-danger:hover { background: var(--fss-block-soft); color: var(--fss-block-text); }
.fss-more-sep { height: 1px; background: var(--fss-border); margin: 3px 4px; }
.fss-match-info {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 6px 10px;
  border-top: 1px dashed var(--fss-border);
  color: var(--fss-text-2);
  font-size: 11.5px;
  overflow-wrap: anywhere;
}
@container fss-root (max-width: 719px) {
  .fss-strip-addr { width: 120px; }
  .fss-strip-identity:has(.fss-strip-status) .fss-strip-addr { display: none; }
}
@container fss-root (max-width: 679px) {
  .fss-strip-addr { display: none; }
  .fss-strip-main { grid-template-columns: minmax(0, 1fr) 278px; }
  .fss-strip-path { grid-template-columns: 74px 58px minmax(0, 1fr); }
}
@container fss-root (min-width: 520px) and (max-width: 599px) {
  .fss-strip-main { grid-template-columns: minmax(0, 1fr) 212px; }
  .fss-strip-path { grid-template-columns: 72px minmax(0, 1fr); }
  .fss-strip-metric { display: none; }
}
@container fss-root (max-width: 519px) {
  .fss-strip-main {
    grid-template-columns: minmax(0, 1fr);
    padding: 2px 10px 9px;
    min-height: 68px;
  }
  .fss-strip-identity { padding-right: 34px; font-size: 13.5px; }
  .fss-strip-status { margin-left: auto; }
  .fss-strip-path { grid-template-columns: 74px 62px minmax(0, 1fr); padding-left: 25px; }
  .fss-card-ops { top: 2px; }
  .fss-fixed { top: 13px; }
  .fss-bar-btn--desk-only { display: none; }
  .fss-bar-btn--more { height: 36px; width: 36px; }
  .fss-more-item { min-height: 36px; }
}
@container fss-root (max-width: 363px) {
  .fss-strip-path { grid-template-columns: 70px 54px minmax(0, 1fr); padding-left: 0; }
}
</style>
