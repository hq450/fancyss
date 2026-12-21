<script setup>
import { ref, computed, watch } from 'vue';
import { useModalA11y } from '../shunt/useModalA11y.js';

const props = defineProps({
  open: { type: Boolean, default: false },
  initialTab: { type: String, default: 'issues' }, // 'issues' | 'quota'
  diagnostics: { type: Object, required: true },
  capabilities: { type: Object, default: null },
});

const emit = defineEmits(['close', 'locate']);

const modalRef = ref(null);
useModalA11y(() => props.open, modalRef, () => emit('close'));

const tab = ref('issues');
const severityFilter = ref('all');

watch(
  () => [props.open, props.initialTab],
  () => {
    if (props.open) {
      tab.value = props.initialTab === 'quota' ? 'quota' : 'issues';
      severityFilter.value = 'all';
    }
  },
  { immediate: true }
);

const filteredIssues = computed(() => {
  const list = props.diagnostics?.issues || [];
  if (severityFilter.value === 'all') return list;
  return list.filter((i) => i.severity === severityFilter.value);
});

const quotaRows = computed(() => {
  const q = props.diagnostics?.quota || {};
  const l = q.limits || {};
  const rows = [
    { label: '设备总数', used: q.devices || 0, max: l.maxDevices || 56 },
    { label: '直接转发设备', used: q.kernelCards || 0, max: l.maxKernelCards || 32 },
    { label: 'Xray 专属入站', used: q.xrayCards || 0, max: l.maxXrayCards || 24 },
    { label: '启用分流规则数', used: q.activeRules || 0, max: l.maxRules || 64, sub: `编译为 ${q.physicalRules || 0} 条物理规则` },
    { label: '并发引用代理节点', used: q.targets || 0, max: l.maxTargets || 16 },
    { label: '外挂旁路节点 (AnyTLS/TUIC/SSR)', used: q.sidecars || 0, max: l.maxSidecars || 4 },
  ];
  if (props.capabilities?.dnsPlan === 'chinadns-ng') {
    rows.push({
      label: 'ChinaDNS-NG 自定义分组',
      used: props.capabilities.dnsGroupsUsed || 0,
      max: props.capabilities.dnsGroupsMax || 20,
    });
  }
  return rows;
});

function pct(used, max) {
  if (!max) return 0;
  return Math.min(100, Math.round((used / max) * 100));
}

function jump(issue) {
  emit('locate', { cardType: issue.cardType || 'device', cardId: issue.cardId, ruleId: issue.ruleId || '' });
  emit('close');
}
</script>

<template>
  <div v-if="open" class="fss-modal-mask" @click.self="emit('close')">
    <div
      ref="modalRef"
      class="fss-modal"
      role="dialog"
      aria-modal="true"
      aria-label="规则体检与设备配额"
      tabindex="-1"
    >
      <div class="fss-modal-head">
        <span>🩺 规则体检与设备能力</span>
        <button type="button" class="fss-icon-btn" aria-label="关闭" @click="emit('close')">×</button>
      </div>

      <div class="fss-diag-tabs">
        <button type="button" class="fss-diag-tab" :class="{ active: tab === 'issues' }" @click="tab = 'issues'">
          规则体检
          <span class="fss-badge" :class="diagnostics.errors.length ? 'fss-badge--block' : diagnostics.warnings.length ? 'fss-badge--kernel' : 'fss-badge--direct'">
            {{ diagnostics.issues.length }}
          </span>
        </button>
        <button type="button" class="fss-diag-tab" :class="{ active: tab === 'quota' }" @click="tab = 'quota'">
          设备能力与配额
        </button>
      </div>

      <div class="fss-modal-body">
        <template v-if="tab === 'issues'">
          <div class="fss-filter-pills">
            <button type="button" class="fss-fpill" :class="{ active: severityFilter === 'all' }" @click="severityFilter = 'all'">
              全部 ({{ diagnostics.issues.length }})
            </button>
            <button type="button" class="fss-fpill is-err" :class="{ active: severityFilter === 'error' }" @click="severityFilter = 'error'">
              错误 ({{ diagnostics.errors.length }})
            </button>
            <button type="button" class="fss-fpill is-warn" :class="{ active: severityFilter === 'warn' }" @click="severityFilter = 'warn'">
              警告 ({{ diagnostics.warnings.length }})
            </button>
            <button type="button" class="fss-fpill is-info" :class="{ active: severityFilter === 'info' }" @click="severityFilter = 'info'">
              提示 ({{ diagnostics.infos.length }})
            </button>
          </div>

          <div v-if="!filteredIssues.length" class="fss-diag-ok">
            ✅ 未发现异常项，当前规则结构健康。
          </div>

          <div v-for="item in filteredIssues" :key="item.id" class="fss-diag-item" :class="`is-${item.severity}`">
            <div class="fss-diag-main">
              <div class="fss-diag-title">
                <span>{{ item.severity === 'error' ? '❌' : item.severity === 'warn' ? '⚠️' : 'ℹ️' }}</span>
                <strong>{{ item.title }}</strong>
              </div>
              <div class="fss-diag-detail">{{ item.detail }}</div>
            </div>
            <button v-if="item.cardId" type="button" class="fss-btn fss-btn--xs" @click="jump(item)">
              定位 →
            </button>
          </div>
        </template>

        <template v-else>
          <div class="fss-quota-list">
            <div v-for="row in quotaRows" :key="row.label" class="fss-quota-row">
              <div class="fss-quota-top">
                <span>{{ row.label }} <em v-if="row.sub" class="fss-quota-sub">({{ row.sub }})</em></span>
                <span class="fss-mono" :class="{ 'is-over': row.used > row.max }">{{ row.used }} / {{ row.max }}</span>
              </div>
              <div class="fss-quota-track">
                <div
                  class="fss-quota-bar"
                  :class="{ 'is-over': row.used > row.max, 'is-high': row.used <= row.max && pct(row.used, row.max) >= 80 }"
                  :style="{ width: `${pct(row.used, row.max)}%` }"
                />
              </div>
            </div>
          </div>

          <div v-if="capabilities" class="fss-cap-grid">
            <div class="fss-cap-item"><span>运行平台</span><strong class="fss-mono">{{ capabilities.arch }}</strong></div>
            <div class="fss-cap-item"><span>DNS 方案</span><strong class="fss-mono">{{ capabilities.dnsPlan }}</strong></div>
            <div class="fss-cap-item"><span>IPv6 代理能力</span><strong>{{ capabilities.ipv6Deferred ? '等待线路就绪' : capabilities.ipsetV6 === false ? '缺少 IPv6 地址集合支持' : capabilities.ipv6Ready ? '已就绪' : '未启用' }}</strong></div>
            <div class="fss-cap-item"><span>内核 MAC 匹配 (v4/v6)</span><strong>{{ capabilities.xtMacV4 ? 'v4 ✓' : 'v4 ✗' }} · {{ capabilities.xtMacV6 ? 'v6 ✓' : 'v6 ✗' }}</strong></div>
            <div class="fss-cap-item"><span>支持旁路协议</span><strong>{{ (capabilities.supportedSidecars || []).join(' / ') }}</strong></div>
            <div class="fss-cap-item"><span>不支持分流协议</span><strong>{{ (capabilities.unsupportedProtocols || []).join(' / ') || '无' }}</strong></div>
          </div>
        </template>
      </div>

      <div class="fss-modal-foot">
        <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="emit('close')">关闭</button>
      </div>
    </div>
  </div>
</template>

<style scoped>
.fss-modal-mask {
  position: fixed;
  inset: 0;
  z-index: 10004;
  background: var(--fss-mask);
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 12px;
}
.fss-modal {
  width: 100%;
  max-width: 600px;
  max-height: min(88dvh, 720px);
  display: flex;
  flex-direction: column;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border-strong);
  background: var(--fss-bg);
  box-shadow: var(--fss-shadow);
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
  background: var(--fss-surface);
  font-size: 13px;
  font-weight: 600;
}
.fss-diag-tabs {
  flex-shrink: 0;
  display: flex;
  gap: 6px;
  padding: 7px 14px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}
.fss-diag-tab {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 4px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid transparent;
  background: transparent;
  color: var(--fss-text-2);
  font-size: 11.5px;
  font-family: inherit;
  cursor: pointer;
}
.fss-diag-tab.active {
  border-color: var(--fss-brand);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
}
.fss-modal-body {
  flex: 1;
  min-height: 0;
  padding: 12px 14px;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 8px;
}
.fss-modal-body > * {
  flex-shrink: 0;
}
.fss-filter-pills {
  display: flex;
  gap: 5px;
  flex-wrap: wrap;
}
.fss-fpill {
  padding: 3px 9px;
  border-radius: 999px;
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text-2);
  font-size: 11px;
  font-family: inherit;
  cursor: pointer;
}
.fss-fpill.active {
  border-color: var(--fss-brand);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
}
.fss-diag-ok {
  padding: 16px;
  text-align: center;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-direct-border);
  background: var(--fss-direct-soft);
  color: var(--fss-direct-text);
  font-size: 12px;
}
.fss-diag-item {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 10px;
  padding: 8px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}
.fss-diag-item.is-error { border-left: 3px solid var(--fss-block); background: var(--fss-block-soft); }
.fss-diag-item.is-warn { border-left: 3px solid var(--fss-warn); background: var(--fss-warn-soft); }
.fss-diag-item.is-info { border-left: 3px solid var(--fss-proxy); }
.fss-diag-main {
  flex: 1;
  min-width: 0;
}
.fss-diag-title {
  display: flex;
  align-items: center;
  gap: 5px;
  font-size: 12px;
  color: var(--fss-text);
}
.fss-diag-detail {
  margin-top: 3px;
  font-size: 11px;
  color: var(--fss-text-2);
  line-height: 1.45;
}

.fss-quota-list {
  display: flex;
  flex-direction: column;
  gap: 9px;
}
.fss-quota-row {
  display: flex;
  flex-direction: column;
  gap: 4px;
}
.fss-quota-top {
  display: flex;
  justify-content: space-between;
  font-size: 11.5px;
  color: var(--fss-text-2);
}
.fss-quota-sub {
  font-style: normal;
  font-size: 10.5px;
  color: var(--fss-text-3);
}
.fss-quota-top .is-over {
  color: var(--fss-block-text);
  font-weight: 700;
}
.fss-quota-track {
  height: 6px;
  border-radius: 999px;
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
  overflow: hidden;
}
.fss-quota-bar {
  height: 100%;
  background: var(--fss-proxy);
}
.fss-quota-bar.is-high { background: var(--fss-warn); }
.fss-quota-bar.is-over { background: var(--fss-block); }

.fss-cap-grid {
  display: grid;
  grid-template-columns: 1fr 1fr;
  gap: 7px;
  margin-top: 4px;
}
.fss-cap-item {
  padding: 7px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  display: flex;
  flex-direction: column;
  gap: 2px;
  font-size: 11px;
}
.fss-cap-item span {
  color: var(--fss-text-3);
  font-size: 10px;
}
.fss-modal-foot {
  flex-shrink: 0;
  display: flex;
  justify-content: flex-end;
  padding: 9px 14px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface);
}
@media (max-width: 520px) {
  .fss-cap-grid { grid-template-columns: 1fr; }
}
</style>
