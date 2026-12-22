<script setup>
import { computed, inject, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import HintLabel from './HintLabel.vue';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { MAIN_MODE_OPTIONS } from '../shunt/node-form-schema.js';
import {
  SUBSCRIPTION_DOWNLOAD_POLICIES,
  SUBSCRIPTION_HY2_CG_OPTIONS,
  SUBSCRIPTION_HY2_TFO_OPTIONS,
  SUBSCRIPTION_UA_MODES,
  SUBSCRIPTION_UA_PRESETS,
  createSubscriptionProfileDraft,
  validateSubscriptionCustomHours,
  validateSubscriptionKeywordFilter,
} from '../shunt/pages-utils.js';

const props = defineProps({
  open: { type: Boolean, default: false },
  profile: { type: Object, default: null },
  existingProfiles: { type: Array, default: () => [] },
  saving: { type: Boolean, default: false },
});

const emit = defineEmits(['close', 'save']);
const skin = inject('fssSkin', ref('ASUSWRT'));
const modalRef = ref(null);

useModalA11y(() => props.open, modalRef, () => {
  if (!props.saving) emit('close');
});

const form = ref(createSubscriptionProfileDraft(null));
const errorMsg = ref('');

watch(
  () => [props.open, props.profile],
  ([open, prof]) => {
    if (!open) return;
    form.value = createSubscriptionProfileDraft(prof);
    errorMsg.value = '';
  },
  { immediate: true }
);

const isEdit = computed(() => Boolean(props.profile?.id));

function onUrlInput(ev) {
  const cleaned = String(ev.target.value || '').replace(/[\r\n]+/g, '');
  form.value.url = cleaned;
}

function toggleSecurityFlag(which) {
  if (which === 'allow_insecure' && form.value.allow_insecure) {
    form.value.force_secure = false;
  } else if (which === 'force_secure' && form.value.force_secure) {
    form.value.allow_insecure = false;
  }
}

const showSchedWeek = computed(() => form.value.schedule_enabled && form.value.schedule_type === '2');
const showSchedDay = computed(() => form.value.schedule_enabled && form.value.schedule_type === '3');
const showSchedInterval = computed(() => form.value.schedule_enabled && form.value.schedule_type === '4');
const showSchedCustom = computed(() => form.value.schedule_enabled && form.value.schedule_type === '5');
const showSchedHour = computed(() => form.value.schedule_enabled && form.value.schedule_type !== '5' && (form.value.schedule_type !== '4' || form.value.schedule_interval_unit === '3'));
const showSchedMin = computed(() => form.value.schedule_enabled && (form.value.schedule_type !== '4' || form.value.schedule_interval_unit !== '1'));

function submit(syncAfter) {
  errorMsg.value = '';
  const p = {
    ...form.value,
    name: form.value.name.trim(),
    url: form.value.url.replace(/[\r\n]+/g, '').trim(),
    ua_custom: form.value.ua_custom.trim(),
    exclude: form.value.exclude.trim(),
    include: form.value.include.trim(),
    hy2_up: form.value.hy2_up.trim(),
    hy2_dl: form.value.hy2_dl.trim(),
    schedule_custom_hours: form.value.schedule_custom_hours.trim(),
  };
  if (!p.name) {
    errorMsg.value = '请填写订阅别名（例如：主用机场）。';
    return;
  }
  if (!p.url || !/^https?:\/\//i.test(p.url)) {
    errorMsg.value = '请填写有效的 http:// 或 https:// 订阅链接。';
    return;
  }
  const dup = (props.existingProfiles || []).find((x) =>
    String(x.id || '') !== String(p.id || '') && String(x.url || '').trim() === p.url
  );
  if (dup) {
    errorMsg.value = `检测到相同订阅链接已存在：${dup.name || dup.id}`;
    return;
  }
  if (p.schedule_enabled && p.schedule_type === '5') {
    const chk = validateSubscriptionCustomHours(p.schedule_custom_hours);
    if (!chk.ok) { errorMsg.value = chk.error; return; }
  }
  const exChk = validateSubscriptionKeywordFilter(p.exclude, '排除关键词');
  if (!exChk.ok) { errorMsg.value = exChk.error; return; }
  const inChk = validateSubscriptionKeywordFilter(p.include, '包含关键词');
  if (!inChk.ok) { errorMsg.value = inChk.error; return; }

  emit('save', { payload: p, syncAfter: Boolean(syncAfter) });
}
</script>

<template>
  <Teleport to="body">
    <div v-if="open" class="fss-modal-portal" :data-fss-skin="skin">
      <div class="fss-modal-mask" @click.self="!saving && emit('close')">
        <div
          ref="modalRef"
          class="fss-modal fss-subed-modal"
          role="dialog"
          aria-modal="true"
          :aria-label="isEdit ? '编辑订阅配置' : '新增订阅配置'"
          tabindex="-1"
        >
          <header class="fss-modal-head">
            <div class="fss-head-row">
              <FssIcon name="link" size="md" />
              <strong>{{ isEdit ? '编辑订阅配置' : '新增订阅配置' }}</strong>
            </div>
            <button type="button" class="fss-icon-btn" :disabled="saving" aria-label="关闭" @click="emit('close')">
              <FssIcon name="x" size="sm" />
            </button>
          </header>

          <div class="fss-subed-body">
            <div v-if="errorMsg" class="fss-err-banner">{{ errorMsg }}</div>

            <div class="fss-subed-grid">
              <div class="fss-field">
                <label>订阅别名 *</label>
                <input
                  v-model="form.name"
                  type="text"
                  maxlength="64"
                  class="fss-input"
                  placeholder="例如：主用专线机场"
                  autocomplete="off"
                  data-1p-ignore="true"
                  data-lpignore="true"
                />
              </div>

              <div class="fss-field">
                <label>状态与默认节点模式</label>
                <div class="fss-inline-pair">
                  <label class="fss-chk-pill">
                    <input v-model="form.enabled" type="checkbox" />
                    <span>启用订阅</span>
                  </label>
                  <select v-model="form.subscribe_mode" class="fss-select" style="flex: 1;">
                    <option v-for="m in MAIN_MODE_OPTIONS" :key="m.value" :value="m.value">{{ m.label }}</option>
                  </select>
                </div>
              </div>

              <div class="fss-field fss-col-2">
                <label>订阅链接 *</label>
                <textarea
                  :value="form.url"
                  rows="2"
                  class="fss-textarea fss-mono"
                  spellcheck="false"
                  autocomplete="off"
                  data-1p-ignore="true"
                  data-lpignore="true"
                  placeholder="https://example.com/api/v1/client/subscribe?token=..."
                  @input="onUrlInput"
                  @keydown.enter.prevent
                />
                <span class="fss-field-hint">支持 Base64（V2rayN / Shadowrocket）、Clash / Mihomo YAML、明文节点列表与 XDRIVE JSON 订阅。</span>
              </div>

              <div class="fss-field">
                <label>下载策略</label>
                <select v-model="form.download_policy" class="fss-select">
                  <option v-for="o in SUBSCRIPTION_DOWNLOAD_POLICIES" :key="o.value" :value="o.value">{{ o.label }}</option>
                </select>
              </div>

              <div class="fss-field">
                <label>User-Agent 模式</label>
                <select v-model="form.ua_mode" class="fss-select">
                  <option v-for="o in SUBSCRIPTION_UA_MODES" :key="o.value" :value="o.value">{{ o.label }}</option>
                </select>
              </div>

              <div v-if="form.ua_mode === 'fixed'" class="fss-field fss-col-2">
                <label>UA 固定预设</label>
                <select v-model="form.ua_preset" class="fss-select">
                  <option v-for="o in SUBSCRIPTION_UA_PRESETS" :key="o.value" :value="o.value">{{ o.label }}</option>
                </select>
              </div>

              <div v-if="form.ua_mode === 'custom'" class="fss-field fss-col-2">
                <label>自定义 User-Agent 字符串</label>
                <input
                  v-model="form.ua_custom"
                  type="text"
                  class="fss-input fss-mono"
                  placeholder="例如：clash.meta / mihomo"
                  autocomplete="off"
                  data-1p-ignore="true"
                  data-lpignore="true"
                />
              </div>

              <div class="fss-field fss-col-2">
                <label><HintLabel text="排除关键词（英文逗号分隔，支持 POSIX 正则）" hint-key="sub_filter" /></label>
                <input
                  v-model="form.exclude"
                  type="text"
                  class="fss-input"
                  placeholder="如：官网,流量,到期,倍率[3-9]|x[3-9]"
                  autocomplete="off"
                  data-1p-ignore="true"
                  data-lpignore="true"
                />
              </div>

              <div class="fss-field fss-col-2">
                <label>包含关键词（留空不过滤）</label>
                <input
                  v-model="form.include"
                  type="text"
                  class="fss-input"
                  placeholder="如：香港,新加坡,日本,^(HK|SG|JP)"
                  autocomplete="off"
                  data-1p-ignore="true"
                  data-lpignore="true"
                />
              </div>

              <!-- Security Flags -->
              <div class="fss-field fss-col-2">
                <label><HintLabel text="TLS 安全标志（二选一互斥）" hint-key="sub_security" /></label>
                <div class="fss-sec-flags">
                  <label class="fss-sec-flag-card">
                    <input v-model="form.allow_insecure" type="checkbox" @change="toggleSecurityFlag('allow_insecure')" />
                    <div>
                      <strong>允许不安全</strong>
                      <span>仅对 AnyTLS / TUIC 生效；新版 Xray-core 已移除 allowInsecure。</span>
                    </div>
                  </label>
                  <label class="fss-sec-flag-card">
                    <input v-model="form.force_secure" type="checkbox" @change="toggleSecurityFlag('force_secure')" />
                    <div>
                      <strong>强制安全</strong>
                      <span>强制覆盖关闭跳过证书校验标记，即使订阅源开启了该选项。</span>
                    </div>
                  </label>
                </div>
              </div>

              <!-- Hy2 Defaults -->
              <div class="fss-field fss-col-2">
                <label>Hysteria2 订阅默认参数</label>
                <div class="fss-hy2-row">
                  <label class="fss-mini-field">
                    <span>上行 (Mbps)</span>
                    <input v-model="form.hy2_up" type="text" class="fss-input fss-num-sm" placeholder="自动" autocomplete="off" data-1p-ignore="true" />
                  </label>
                  <label class="fss-mini-field">
                    <span>下行 (Mbps)</span>
                    <input v-model="form.hy2_dl" type="text" class="fss-input fss-num-sm" placeholder="自动" autocomplete="off" data-1p-ignore="true" />
                  </label>
                  <label class="fss-mini-field">
                    <span>TFO</span>
                    <select v-model="form.hy2_tfo_switch" class="fss-select">
                      <option v-for="o in SUBSCRIPTION_HY2_TFO_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
                    </select>
                  </label>
                  <label class="fss-mini-field">
                    <span>拥塞控制</span>
                    <select v-model="form.hy2_cg_opt" class="fss-select">
                      <option v-for="o in SUBSCRIPTION_HY2_CG_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
                    </select>
                  </label>
                </div>
              </div>

              <!-- Per-profile Schedule -->
              <div class="fss-field fss-col-2">
                <label class="fss-chk-inline-head">
                  <input v-model="form.schedule_enabled" type="checkbox" />
                  <span>启用该订阅独立定时更新</span>
                </label>
                <div v-if="form.schedule_enabled" class="fss-sched-row">
                  <select v-model="form.schedule_type" class="fss-select fss-w-auto">
                    <option value="1">每天</option>
                    <option value="2">每周</option>
                    <option value="3">每月</option>
                    <option value="4">每隔</option>
                    <option value="5">自定义小时</option>
                  </select>
                  <select v-if="showSchedWeek" v-model="form.schedule_week" class="fss-select fss-w-auto">
                    <option v-for="w in [['1','周一'],['2','周二'],['3','周三'],['4','周四'],['5','周五'],['6','周六'],['7','周日']]" :key="w[0]" :value="w[0]">{{ w[1] }}</option>
                  </select>
                  <select v-if="showSchedDay" v-model="form.schedule_day" class="fss-select fss-w-auto">
                    <option v-for="d in 31" :key="d" :value="String(d)">{{ d }} 日</option>
                  </select>
                  <template v-if="showSchedInterval">
                    <select v-model="form.schedule_interval_value" class="fss-select fss-w-auto">
                      <option v-for="v in 30" :key="v" :value="String(v)">{{ v }}</option>
                    </select>
                    <select v-model="form.schedule_interval_unit" class="fss-select fss-w-auto">
                      <option value="1">分钟</option>
                      <option value="2">小时</option>
                      <option value="3">天</option>
                    </select>
                  </template>
                  <input
                    v-if="showSchedCustom"
                    v-model="form.schedule_custom_hours"
                    type="text"
                    class="fss-input fss-mono"
                    style="width: 110px;"
                    placeholder="3,8,12"
                    autocomplete="off"
                    data-1p-ignore="true"
                  />
                  <select v-if="showSchedHour" v-model="form.schedule_hour" class="fss-select fss-w-auto">
                    <option v-for="h in 24" :key="h - 1" :value="String(h - 1)">{{ String(h - 1).padStart(2, '0') }} 时</option>
                  </select>
                  <select v-if="showSchedMin" v-model="form.schedule_minute" class="fss-select fss-w-auto">
                    <option v-for="m in 60" :key="m - 1" :value="String(m - 1)">{{ String(m - 1).padStart(2, '0') }} 分</option>
                  </select>
                </div>
              </div>
            </div>
          </div>

          <footer class="fss-modal-foot">
            <button type="button" class="fss-btn fss-btn--sm" :disabled="saving" @click="emit('close')">取消</button>
            <div class="fss-foot-right">
              <button type="button" class="fss-btn fss-btn--sm" :disabled="saving" @click="submit(false)">
                {{ saving ? '保存中…' : '仅保存配置' }}
              </button>
              <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" :disabled="saving" @click="submit(true)">
                <FssIcon name="sync" size="xs" />
                <span>{{ saving ? '保存中…' : '保存并同步' }}</span>
              </button>
            </div>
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
  z-index: 100028;
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 14px;
  background: var(--fss-mask);
  backdrop-filter: blur(4px);
}
.fss-subed-modal {
  width: min(680px, 100%);
  max-height: min(88vh, 690px);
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
.fss-subed-body {
  flex: 1 1 auto;
  overflow-y: auto;
  padding: 12px 14px;
  display: flex;
  flex-direction: column;
  gap: 10px;
}
.fss-err-banner {
  padding: 8px 10px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-block-soft);
  border: 1px solid var(--fss-block-border);
  color: var(--fss-block-text);
  font-size: 12px;
}
.fss-subed-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 10px 12px;
}
@media (max-width: 580px) {
  .fss-subed-grid { grid-template-columns: 1fr; }
  .fss-col-2 { grid-column: auto !important; }
}
.fss-col-2 { grid-column: span 2; }
.fss-field {
  display: flex;
  flex-direction: column;
  gap: 4px;
}
.fss-field > label {
  font-size: 12px;
  color: var(--fss-text-2);
  font-weight: 500;
}
.fss-field-hint {
  font-size: 11px;
  color: var(--fss-text-3);
}
.fss-inline-pair {
  display: flex;
  align-items: center;
  gap: 8px;
}
.fss-chk-pill {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  height: 30px;
  padding: 0 10px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
  font-size: 12px;
  white-space: nowrap;
  cursor: pointer;
}
.fss-sec-flags {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 8px;
}
@media (max-width: 540px) {
  .fss-sec-flags { grid-template-columns: 1fr; }
}
.fss-sec-flag-card {
  display: flex;
  align-items: flex-start;
  gap: 7px;
  padding: 8px 10px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
  cursor: pointer;
}
.fss-sec-flag-card input { margin-top: 2px; flex: none; }
.fss-sec-flag-card strong { display: block; font-size: 12px; color: var(--fss-text); }
.fss-sec-flag-card span { display: block; font-size: 11px; color: var(--fss-text-3); line-height: 1.4; margin-top: 2px; }

.fss-hy2-row {
  display: grid;
  grid-template-columns: repeat(4, minmax(0, 1fr));
  gap: 8px;
}
@media (max-width: 580px) {
  .fss-hy2-row { grid-template-columns: repeat(2, minmax(0, 1fr)); }
}
.fss-mini-field {
  display: flex;
  flex-direction: column;
  gap: 3px;
  font-size: 11px;
  color: var(--fss-text-3);
}
.fss-num-sm { width: 100%; }

.fss-chk-inline-head {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  cursor: pointer;
}
.fss-sched-row {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
  padding: 8px 10px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
}
.fss-w-auto { width: auto; min-width: 78px; }

.fss-modal-foot {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 10px 14px;
  border-top: 1px solid var(--fss-border);
}
.fss-foot-right { display: flex; gap: 8px; }
</style>
