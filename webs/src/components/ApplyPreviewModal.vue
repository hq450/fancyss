<script setup>
import { ref, computed } from 'vue';
import { useModalA11y } from '../shunt/useModalA11y.js';

const props = defineProps({
  open: { type: Boolean, default: false },
  plan: { type: Object, default: null },
  saving: { type: Boolean, default: false },
  hasRemainingGlobalRisk: { type: Boolean, default: false },
});

const emit = defineEmits(['close', 'confirm-apply', 'save-draft', 'locate', 'insert-cn-remaining']);

const modalRef = ref(null);
useModalA11y(() => props.open, modalRef, () => !props.saving && emit('close'));

const tierClass = computed(() => {
  const t = props.plan?.tier ?? 0;
  if (t >= 4) return 'is-tier4';
  if (t === 3) return 'is-tier3';
  if (t === 0) return 'is-tier0';
  return 'is-tier12';
});

const hasErrors = computed(() => props.plan?.ok !== true || !props.plan.planId || !props.plan.candidateDigest || Boolean(props.plan.errors?.length));
</script>

<template>
  <div v-if="open && plan" class="fss-modal-mask" @click.self="!saving && emit('close')">
    <div
      ref="modalRef"
      class="fss-modal"
      role="dialog"
      aria-modal="true"
      aria-label="应用前影响预览"
      tabindex="-1"
    >
      <div class="fss-modal-head">
        <span>📋 应用前影响预览</span>
        <button type="button" class="fss-icon-btn" :disabled="saving" aria-label="关闭" @click="emit('close')">×</button>
      </div>

      <div class="fss-modal-body">
        <!-- Summary Strip -->
        <div class="fss-plan-hero" :class="tierClass">
          <div class="fss-plan-summary">
            <template v-if="plan.affectedDevices.length">
              本次修改涉及 <strong>{{ plan.affectedDevices.length }} 项设备配置</strong>
              <template v-if="plan.changedRuleCount">、<strong>{{ plan.changedRuleCount }} 条规则</strong></template>
            </template>
            <template v-else>未检测到设备或规则变化</template>
          </div>
          <div class="fss-plan-meta">
            <span class="fss-plan-tier-badge" :class="tierClass">{{ plan.tierLabel }}</span>
            <span class="fss-plan-restart">
              <strong>{{ plan.needsRestart ? '预计需要受控重启' : plan.tier ? '局部更新能力待实测，可能需要重启' : '预计无需重载' }}</strong>
            </span>
          </div>
        </div>

        <div v-if="plan.changedServices?.length" class="fss-plan-alert">
          预计涉及服务　{{ plan.changedServices.join('、') }}
        </div>
        <div v-if="plan.mayInterruptConnections" class="fss-plan-alert is-warn">
          ⚠️ 本次变更可能需要重新加载服务或重启核心。现有连接、游戏或通话可能中断。
        </div>

        <!-- Blocking Errors -->
        <div v-if="hasErrors" class="fss-plan-block is-err">
          <div class="fss-plan-sec-title">❌ {{ plan.errors.length ? `发现 ${plan.errors.length} 项阻断性错误（修复前无法应用）` : '计划未获宿主确认，请返回后重新预览' }}</div>
          <div v-for="e in plan.errors" :key="e.id" class="fss-plan-issue-row">
            <div class="fss-plan-issue-txt">
              <strong>{{ e.title }}</strong>
              <span>{{ e.detail }}</span>
            </div>
            <button
              v-if="e.cardId"
              type="button"
              class="fss-btn fss-btn--xs"
              @click="emit('locate', { cardType: e.cardType, cardId: e.cardId, ruleId: e.ruleId || '' })"
            >
              去定位
            </button>
          </div>
        </div>

        <!-- Global Pure-Proxy Guardrail inside Preview -->
        <div v-if="hasRemainingGlobalRisk" class="fss-plan-block is-warn">
          <div class="fss-plan-sec-title">⚠️ 全屋默认「剩余主机」处于纯全局代理风险</div>
          <div class="fss-plan-issue-row">
            <div class="fss-plan-issue-txt">
              <span>底部「剩余主机」已开启全局引流且兜底走代理，但尚未添加生效的「国内常见 (chnlist) → 直连」规则。</span>
            </div>
            <button type="button" class="fss-btn fss-btn--xs fss-btn--primary" :disabled="saving" @click="emit('insert-cn-remaining')">
              自动补国内直连
            </button>
          </div>
        </div>

        <!-- Affected Devices Diff List -->
        <div v-if="plan.affectedDevices.length" class="fss-plan-diff-list">
          <div class="fss-plan-sec-title">变更明细</div>
          <div v-for="d in plan.affectedDevices" :key="d.id" class="fss-plan-dev">
            <div class="fss-plan-dev-head">
              <span class="fss-plan-dev-name">
                <span class="fss-badge fss-badge--muted">
                  {{ d.id === 'remaining_xray' || d.id === 'default_kernel' ? '默认' : '设备' }}
                </span>
                <strong>{{ d.name }}</strong>
              </span>
              <button
                type="button"
                class="fss-btn fss-btn--xs"
                @click="emit('locate', { cardType: d.cardType, cardId: d.id })"
              >
                定位
              </button>
            </div>
            <ul class="fss-plan-dev-changes">
              <li v-for="(c, idx) in d.changes" :key="idx">{{ c }}</li>
            </ul>
          </div>
        </div>

        <!-- Warnings (non-blocking) -->
        <div v-if="plan.warnings.length" class="fss-plan-block is-warn-subtle">
          <div class="fss-plan-sec-title">⚠️ 非阻断风险提醒 ({{ plan.warnings.length }})</div>
          <div v-for="w in plan.warnings" :key="w.id" class="fss-plan-issue-row">
            <div class="fss-plan-issue-txt">
              <strong>{{ w.title }}</strong>
              <span>{{ w.detail }}</span>
            </div>
            <button
              v-if="w.cardId"
              type="button"
              class="fss-btn fss-btn--xs"
              @click="emit('locate', { cardType: w.cardType, cardId: w.cardId, ruleId: w.ruleId || '' })"
            >
              定位
            </button>
          </div>
        </div>
      </div>

      <div class="fss-modal-foot">
        <button type="button" class="fss-btn" :disabled="saving" @click="emit('close')">返回修改</button>
        <button
          type="button"
          class="fss-btn"
          :disabled="saving || (hasErrors && !plan.canSaveDraft)"
          title="仅保存为待应用草稿，不触发现网重启或路由下发"
          @click="emit('save-draft')"
        >
          仅暂存草稿
        </button>
        <button
          type="button"
          class="fss-btn fss-btn--primary"
          :disabled="saving || hasErrors"
          @click="emit('confirm-apply')"
        >
          {{ saving ? '正在应用...' : (plan.needsRestart ? '确认应用（可能重启）' : '确认应用') }}
        </button>
      </div>
    </div>
  </div>
</template>

<style scoped>
.fss-modal-mask {
  position: fixed;
  inset: 0;
  z-index: 10005;
  background: var(--fss-mask);
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 12px;
}

.fss-modal {
  width: 100%;
  max-width: 600px;
  max-height: min(88dvh, 740px);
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

.fss-modal-body {
  flex: 1;
  min-height: 0;
  padding: 12px 14px;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 10px;
}
.fss-modal-body > * {
  flex-shrink: 0;
}

.fss-plan-hero {
  padding: 10px 12px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  display: flex;
  flex-direction: column;
  gap: 6px;
}
.fss-plan-hero.is-tier4 { border-left: 3px solid var(--fss-warn); }
.fss-plan-hero.is-tier3 { border-left: 3px solid var(--fss-proxy); }
.fss-plan-hero.is-tier12 { border-left: 3px solid var(--fss-direct); }

.fss-plan-summary {
  font-size: 12.5px;
  color: var(--fss-text);
}
.fss-plan-meta {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
  font-size: 11px;
}
.fss-plan-tier-badge {
  padding: 2px 7px;
  border-radius: 4px;
  font-weight: 600;
}
.fss-plan-tier-badge.is-tier0 { background: var(--fss-surface-2); color: var(--fss-text-2); }
.fss-plan-tier-badge.is-tier12 { background: var(--fss-direct-soft); color: var(--fss-direct-text); }
.fss-plan-tier-badge.is-tier3 { background: var(--fss-proxy-soft); color: var(--fss-proxy-text); }
.fss-plan-tier-badge.is-tier4 { background: var(--fss-warn-soft); color: var(--fss-warn-text); }

.fss-plan-restart {
  color: var(--fss-text-2);
}

.fss-plan-alert.is-warn {
  padding: 7px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-warn-border);
  background: var(--fss-warn-soft);
  font-size: 11px;
  color: var(--fss-text);
  line-height: 1.48;
}

.fss-plan-block {
  padding: 9px 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  display: flex;
  flex-direction: column;
  gap: 6px;
}
.fss-plan-block.is-err {
  border-color: var(--fss-block-border);
  background: var(--fss-block-soft);
}
.fss-plan-block.is-warn {
  border-color: var(--fss-warn-border);
  background: var(--fss-warn-soft);
}
.fss-plan-block.is-warn-subtle {
  border-color: var(--fss-warn-border);
  background: var(--fss-surface);
}

.fss-plan-sec-title {
  font-size: 11.5px;
  font-weight: 600;
  color: var(--fss-text);
}

.fss-plan-issue-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  font-size: 11px;
}
.fss-plan-issue-txt {
  display: flex;
  flex-direction: column;
  gap: 2px;
  color: var(--fss-text-2);
}
.fss-plan-issue-txt strong {
  color: var(--fss-text);
}

.fss-plan-diff-list {
  display: flex;
  flex-direction: column;
  gap: 6px;
}
.fss-plan-dev {
  padding: 8px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}
.fss-plan-dev-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  margin-bottom: 4px;
}
.fss-plan-dev-name {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 12px;
}
.fss-plan-dev-changes {
  margin: 0;
  padding-left: 16px;
  font-size: 11px;
  color: var(--fss-text-2);
  display: flex;
  flex-direction: column;
  gap: 2px;
}

.fss-modal-foot {
  flex-shrink: 0;
  display: flex;
  justify-content: flex-end;
  gap: 8px;
  padding: 9px 14px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface);
  flex-wrap: wrap;
}
</style>
