<script setup>
import { computed, inject, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import HintLabel from './HintLabel.vue';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';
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

const { modalStyle } = usePluginModalPosition(() => props.open, modalRef, {
  fallbackWidth: 740,
  matchViewportWidth: true,
  verticalAnchor: 'center',
  maxHeightRatio: 0.90,
  watchSources: [
    () => form.value.ua_mode,
    () => form.value.schedule_enabled,
    () => form.value.schedule_type,
  ],
});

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

const URL_PLACEHOLDER = [
  'https://example.com/api/v1/client/subscribe?token=...',
  '支持格式：Base64（V2rayN/Shadowrocket）、Clash/Mihomo YAML、明文、XDRIVE',
  '支持协议：SS/SSR/VMess/VLESS/Trojan/Hysteria2/TUIC/AnyTLS/Mieru/Naïve/SOCKS5',
].join('\n');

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
    errorMsg.value = '请填写订阅别名（例如：主用专线机场）。';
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
      <div class="fss-subed-mask" @click.self="!saving && emit('close')">
        <div
          ref="modalRef"
          class="fss-subed-modal"
          :style="modalStyle"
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

            <!-- Band 1: Basic Info & Fetch Policy -->
            <div class="fss-kv-band">
              <span class="fss-kv-band-left">基础信息与拉取策略</span>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">订阅别名 *</div>
              <div class="fss-kv-val">
                <div class="fss-kv-ctrl fss-subed-inline">
                  <input
                    v-model="form.name"
                    type="text"
                    maxlength="64"
                    class="fss-input fss-subed-grow"
                    placeholder="例如：主用专线机场"
                    autocomplete="off"
                    data-1p-ignore="true"
                    data-lpignore="true"
                    data-bwignore="true"
                  />
                  <label class="fss-kv-check fss-subed-shrink0">
                    <input v-model="form.enabled" type="checkbox" />
                    <span>启用该订阅</span>
                  </label>
                </div>
              </div>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key"><HintLabel text="订阅链接 *" hint-key="sub_url" /></div>
              <div class="fss-kv-val">
                <textarea
                  :value="form.url"
                  rows="3"
                  class="fss-textarea fss-mono fss-ctrl-full fss-subed-url"
                  spellcheck="false"
                  autocomplete="off"
                  data-1p-ignore="true"
                  data-lpignore="true"
                  data-bwignore="true"
                  :placeholder="URL_PLACEHOLDER"
                  @input="onUrlInput"
                  @keydown.enter.prevent
                />
              </div>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key"><HintLabel text="默认节点模式" hint-key="sub_mode" /></div>
              <div class="fss-kv-val">
                <select v-model="form.subscribe_mode" class="fss-select fss-subed-auto" aria-label="默认节点模式">
                  <option v-for="m in MAIN_MODE_OPTIONS" :key="m.value" :value="m.value">{{ m.label }}</option>
                </select>
              </div>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">下载设置</div>
              <div class="fss-kv-val">
                <div class="fss-kv-ctrl fss-subed-dl">
                  <span class="fss-subed-item">
                    <span class="fss-subed-inline-lbl"><HintLabel text="下载策略" hint-key="sub_download_policy" /></span>
                    <select v-model="form.download_policy" class="fss-select fss-subed-auto" aria-label="下载策略">
                      <option v-for="o in SUBSCRIPTION_DOWNLOAD_POLICIES" :key="o.value" :value="o.value">{{ o.label }}</option>
                    </select>
                  </span>
                  <span class="fss-subed-item fss-subed-ua-item">
                    <span class="fss-subed-inline-lbl"><HintLabel text="UA" hint-key="sub_ua" /></span>
                    <select v-model="form.ua_mode" class="fss-select fss-subed-auto" aria-label="User-Agent 模式">
                      <option v-for="o in SUBSCRIPTION_UA_MODES" :key="o.value" :value="o.value">{{ o.label }}</option>
                    </select>
                    <select v-if="form.ua_mode === 'fixed'" v-model="form.ua_preset" class="fss-select fss-subed-auto" aria-label="UA 固定预设">
                      <option v-for="o in SUBSCRIPTION_UA_PRESETS" :key="o.value" :value="o.value">{{ o.label }}</option>
                    </select>
                    <input
                      v-if="form.ua_mode === 'custom'"
                      v-model="form.ua_custom"
                      type="text"
                      class="fss-input fss-mono fss-subed-ua-input"
                      placeholder="如：clash.meta / mihomo"
                      aria-label="自定义 User-Agent"
                      autocomplete="off"
                      data-1p-ignore="true"
                      data-lpignore="true"
                      data-bwignore="true"
                    />
                  </span>
                </div>
              </div>
            </div>

            <!-- Band 2: Node Filtering, Protocol & Schedule -->
            <div class="fss-kv-band">
              <span class="fss-kv-band-left">筛选、协议与定时更新</span>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key"><HintLabel text="排除关键词" hint-key="sub_filter" /></div>
              <div class="fss-kv-val">
                <input
                  v-model="form.exclude"
                  type="text"
                  class="fss-input fss-ctrl-full"
                  placeholder="英文逗号分隔，如：官网,流量,到期,倍率[3-9]|x[3-9]"
                  autocomplete="off"
                  data-1p-ignore="true"
                  data-lpignore="true"
                  data-bwignore="true"
                />
              </div>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key"><HintLabel text="包含关键词" hint-key="sub_filter" /></div>
              <div class="fss-kv-val">
                <input
                  v-model="form.include"
                  type="text"
                  class="fss-input fss-ctrl-full"
                  placeholder="留空不过滤，如：香港,新加坡,日本,^(HK|SG|JP)"
                  autocomplete="off"
                  data-1p-ignore="true"
                  data-lpignore="true"
                  data-bwignore="true"
                />
              </div>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key"><HintLabel text="TLS 证书校验" hint-key="sub_security" /></div>
              <div class="fss-kv-val">
                <div class="fss-kv-ctrl fss-subed-sec">
                  <label class="fss-kv-check">
                    <input v-model="form.allow_insecure" type="checkbox" @change="toggleSecurityFlag('allow_insecure')" />
                    <span>允许不安全（仅 AnyTLS / TUIC）</span>
                  </label>
                  <label class="fss-kv-check">
                    <input v-model="form.force_secure" type="checkbox" @change="toggleSecurityFlag('force_secure')" />
                    <span>强制安全（严格校验服务器证书）</span>
                  </label>
                </div>
              </div>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key"><HintLabel text="Hysteria2 设置" hint-key="sub_hy2" /></div>
              <div class="fss-kv-val">
                <div class="fss-kv-ctrl fss-subed-hy2">
                  <span class="fss-hy2-item">
                    <span class="fss-hy2-lbl">上行</span>
                    <input
                      v-model="form.hy2_up"
                      type="text"
                      class="fss-input fss-mono fss-hy2-num"
                      placeholder="自动"
                      aria-label="Hysteria2 最大上行（Mbps）"
                      autocomplete="off"
                      data-1p-ignore="true"
                      data-lpignore="true"
                      data-bwignore="true"
                    />
                    <span class="fss-hy2-unit">Mbps</span>
                  </span>
                  <span class="fss-hy2-item">
                    <span class="fss-hy2-lbl">下行</span>
                    <input
                      v-model="form.hy2_dl"
                      type="text"
                      class="fss-input fss-mono fss-hy2-num"
                      placeholder="自动"
                      aria-label="Hysteria2 最大下行（Mbps）"
                      autocomplete="off"
                      data-1p-ignore="true"
                      data-lpignore="true"
                      data-bwignore="true"
                    />
                    <span class="fss-hy2-unit">Mbps</span>
                  </span>
                  <span class="fss-hy2-item">
                    <span class="fss-hy2-lbl">TFO</span>
                    <select v-model="form.hy2_tfo_switch" class="fss-select fss-subed-auto" aria-label="Hysteria2 TFO">
                      <option v-for="o in SUBSCRIPTION_HY2_TFO_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
                    </select>
                  </span>
                  <span class="fss-hy2-item">
                    <span class="fss-hy2-lbl">拥塞</span>
                    <select v-model="form.hy2_cg_opt" class="fss-select fss-subed-auto" aria-label="Hysteria2 拥塞控制">
                      <option v-for="o in SUBSCRIPTION_HY2_CG_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
                    </select>
                  </span>
                </div>
              </div>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">独立定时更新</div>
              <div class="fss-kv-val">
                <div class="fss-kv-ctrl fss-subed-sched">
                  <label class="fss-kv-check fss-subed-shrink0">
                    <input v-model="form.schedule_enabled" type="checkbox" />
                    <span>{{ form.schedule_enabled ? '启用' : '启用独立定时更新' }}</span>
                  </label>
                  <template v-if="form.schedule_enabled">
                    <select v-model="form.schedule_type" class="fss-select fss-sched-sel" aria-label="定时周期类型">
                      <option value="1">每天</option>
                      <option value="2">每周</option>
                      <option value="3">每月</option>
                      <option value="4">每隔</option>
                      <option value="5">自定义小时</option>
                    </select>
                    <select v-if="showSchedWeek" v-model="form.schedule_week" class="fss-select fss-sched-sel" aria-label="星期">
                      <option v-for="w in [['1','周一'],['2','周二'],['3','周三'],['4','周四'],['5','周五'],['6','周六'],['7','周日']]" :key="w[0]" :value="w[0]">{{ w[1] }}</option>
                    </select>
                    <select v-if="showSchedDay" v-model="form.schedule_day" class="fss-select fss-sched-sel" aria-label="日期">
                      <option v-for="d in 31" :key="d" :value="String(d)">{{ d }} 日</option>
                    </select>
                    <template v-if="showSchedInterval">
                      <select v-model="form.schedule_interval_value" class="fss-select fss-sched-sel" aria-label="间隔数值">
                        <option v-for="v in 30" :key="v" :value="String(v)">{{ v }}</option>
                      </select>
                      <select v-model="form.schedule_interval_unit" class="fss-select fss-sched-sel" aria-label="间隔单位">
                        <option value="1">分钟</option>
                        <option value="2">小时</option>
                        <option value="3">天</option>
                      </select>
                    </template>
                    <input
                      v-if="showSchedCustom"
                      v-model="form.schedule_custom_hours"
                      type="text"
                      class="fss-input fss-mono fss-sched-custom"
                      placeholder="3,8,12"
                      aria-label="自定义小时"
                      autocomplete="off"
                      data-1p-ignore="true"
                      data-lpignore="true"
                      data-bwignore="true"
                    />
                    <select v-if="showSchedHour" v-model="form.schedule_hour" class="fss-select fss-sched-sel" aria-label="小时">
                      <option v-for="h in 24" :key="h - 1" :value="String(h - 1)">{{ String(h - 1).padStart(2, '0') }} 时</option>
                    </select>
                    <select v-if="showSchedMin" v-model="form.schedule_minute" class="fss-select fss-sched-sel" aria-label="分钟">
                      <option v-for="m in 60" :key="m - 1" :value="String(m - 1)">{{ String(m - 1).padStart(2, '0') }} 分</option>
                    </select>
                  </template>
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
.fss-subed-mask {
  position: fixed;
  inset: 0;
  z-index: 100028;
  background: var(--fss-mask);
  backdrop-filter: blur(4px);
}
.fss-subed-modal {
  --fss-kv-label-w: 152px;
  position: fixed;
  left: 50%;
  top: 50%;
  transform: translate(-50%, -50%);
  width: min(740px, calc(100vw - 24px));
  max-height: min(90vh, calc(100vh - 24px));
  display: flex;
  flex-direction: column;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-modal-border, var(--fss-brand-border));
  background: var(--fss-modal-bg);
  color: var(--fss-text);
  box-shadow: var(--fss-modal-shadow);
  overflow: hidden;
  outline: none;
}
.fss-modal-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 9px 14px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  flex: none;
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
  padding: 0;
  display: flex;
  flex-direction: column;
  gap: 0;
}
.fss-subed-modal :deep(.fss-kv-band) {
  padding: 5px 14px;
}
.fss-subed-modal :deep(.fss-kv-key) {
  padding: 6px 12px;
  font-size: 12px;
}
.fss-subed-modal :deep(.fss-kv-val) {
  padding: 5px 14px;
}
.fss-err-banner {
  margin: 8px 14px;
  padding: 7px 10px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-block-soft);
  border: 1px solid var(--fss-block-border);
  color: var(--fss-block-text);
  font-size: 12px;
}

.fss-subed-modal .fss-ctrl-full {
  field-sizing: fixed;
  width: 100%;
  min-width: 0;
  max-width: 100%;
}
.fss-subed-modal .fss-subed-url {
  min-height: 62px;
  padding: 5px 8px;
  line-height: 1.45;
  font-size: 11.5px;
}
.fss-subed-inline {
  gap: 8px 10px;
}
.fss-subed-dl {
  gap: 6px 12px;
}
.fss-subed-item {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  flex-wrap: wrap;
}
.fss-subed-ua-item {
  flex: 1 1 auto;
  min-width: 0;
}
.fss-subed-inline-lbl {
  display: inline-flex;
  align-items: center;
  font-size: 12px;
  color: var(--fss-text-2);
  white-space: nowrap;
}
.fss-subed-ua-input {
  flex: 1 1 130px;
  min-width: 110px;
}
.fss-subed-grow {
  flex: 1 1 180px;
  min-width: 120px;
}
.fss-subed-shrink0 {
  flex: none;
  white-space: nowrap;
}
.fss-subed-modal .fss-subed-auto {
  width: auto;
  field-sizing: content;
  min-width: 72px;
  max-width: 100%;
  padding-right: 26px;
}
.fss-subed-sec {
  gap: 6px 16px;
}
.fss-subed-hy2 {
  gap: 6px 10px;
}
.fss-hy2-item {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  white-space: nowrap;
}
.fss-hy2-lbl {
  font-size: 12px;
  color: var(--fss-text-2);
}
.fss-subed-modal .fss-hy2-num {
  width: 54px;
  min-width: 54px;
  padding: 0 6px;
  text-align: center;
}
.fss-hy2-unit {
  font-size: 11px;
  color: var(--fss-text-3);
}

@media (max-width: 580px) {
  .fss-subed-modal :deep(.fss-kv-key) {
    padding: 7px 12px 2px;
  }
  .fss-subed-modal :deep(.fss-kv-val) {
    padding: 2px 12px 8px;
  }
}

.fss-kv-check {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  min-height: 24px;
  font-size: 12px;
  color: var(--fss-text);
  cursor: pointer;
  user-select: none;
}
.fss-kv-check input {
  margin: 0;
  flex: none;
}

.fss-subed-sched {
  gap: 6px;
}
.fss-sched-sel {
  width: auto;
  field-sizing: content;
  min-width: 60px;
  max-width: 100%;
  padding-right: 24px;
}
.fss-sched-custom {
  width: 108px;
  max-width: 100%;
}

.fss-modal-foot {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 9px 14px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  flex: none;
}
.fss-foot-right {
  display: flex;
  gap: 8px;
}
</style>
