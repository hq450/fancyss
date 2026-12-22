<script setup>
import { computed, onBeforeUnmount, onMounted, provide, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import HintLabel from './HintLabel.vue';
import { useShuntStore } from '../shared/useShuntStore.js';
import { cleanWblistText, validateWblistText } from '../shunt/pages-utils.js';

const props = defineProps({
  bridge: { type: Object, default: null },
  productionGuard: { type: Boolean, default: false },
});

const store = useShuntStore(props.bridge, props.productionGuard);
const { skin, openHintModal, pagesRefreshTick } = store;
provide('fssSkin', skin);
provide('fssOpenHint', openHintModal);

const pagesHost = computed(() => props.bridge?.pagesHost || null);

const enabled = ref(false);
const fields = ref({
  whiteIp: '',
  whiteDomain: '',
  blackIp: '',
  blackDomain: '',
});
const textareaRefs = ref({});
const dirty = ref(false);
const applying = ref(false);
const notice = ref({ tone: '', text: '' });
let baselineJson = '';
let noticeTimer = null;

function flashNotice(tone, text) {
  if (noticeTimer) clearTimeout(noticeTimer);
  notice.value = { tone, text };
  if (text) noticeTimer = setTimeout(() => { notice.value = { tone: '', text: '' }; }, 3800);
}

function recomputeDirty() {
  dirty.value = JSON.stringify(fields.value) !== baselineJson;
}

function hydrateFromHost(force = false) {
  const snap = pagesHost.value?.getWblistSnapshot?.();
  if (!snap) return;
  enabled.value = Boolean(snap.enabled);
  if (!force && dirty.value) return;
  fields.value = {
    whiteIp: String(snap.whiteIp || ''),
    whiteDomain: String(snap.whiteDomain || ''),
    blackIp: String(snap.blackIp || ''),
    blackDomain: String(snap.blackDomain || ''),
  };
  baselineJson = JSON.stringify(fields.value);
  dirty.value = false;
}

let detachStore = null;
onMounted(() => {
  detachStore = store.attach();
  hydrateFromHost(true);
});

onBeforeUnmount(() => {
  if (detachStore) detachStore();
  if (noticeTimer) clearTimeout(noticeTimer);
});

watch(pagesRefreshTick, () => hydrateFromHost(false));
watch(() => props.bridge?.getSkin?.(), () => {
  if (props.bridge?.getSkin) skin.value = props.bridge.getSkin();
});

const SPECS = [
  {
    key: 'whiteIp',
    section: 'white',
    kind: 'ip',
    title: 'IP / CIDR 白名单',
    sub: '不需要走代理的外网 IPv4 / IPv6 地址或网段',
    placeholder: '# 每行一个 IP 或 CIDR，例如：\n2.2.2.2\n4.4.4.4/24\n2400:3200::1\n2001:db8::/32',
  },
  {
    key: 'whiteDomain',
    section: 'white',
    kind: 'domain',
    title: '域名白名单',
    sub: '不需要走代理的根域名（自动匹配子域名）',
    placeholder: '# 每行一个纯域名，例如：\napple.com\nexample.org\n# 修改后建议清空终端 DNS 缓存',
  },
  {
    key: 'blackIp',
    section: 'black',
    kind: 'ip',
    title: 'IP / CIDR 黑名单',
    sub: '需要强制走代理的外网 IPv4 / IPv6 地址或网段',
    placeholder: '# 每行一个 IP 或 CIDR，例如：\n5.5.5.5\n7.7.7.7/8\n2606:4700:4700::1111',
  },
  {
    key: 'blackDomain',
    section: 'black',
    kind: 'domain',
    title: '域名黑名单',
    sub: '需要强制走代理的根域名（自动匹配子域名）',
    placeholder: '# 每行一个纯域名，例如：\nopenai.com\nclaude.ai\n# 修改后建议清空终端 DNS 缓存',
  },
];

const validations = computed(() => {
  const out = {};
  for (const s of SPECS) {
    out[s.key] = validateWblistText(fields.value[s.key], s.kind);
  }
  return out;
});

const whiteTotal = computed(() => (validations.value.whiteIp?.entryCount || 0) + (validations.value.whiteDomain?.entryCount || 0));
const blackTotal = computed(() => (validations.value.blackIp?.entryCount || 0) + (validations.value.blackDomain?.entryCount || 0));
const totalErrorCount = computed(() => SPECS.reduce((acc, s) => acc + (validations.value[s.key]?.errors?.length || 0), 0));

function setTaRef(key, el) {
  if (el) textareaRefs.value[key] = el;
}

function handleClean(spec) {
  const res = cleanWblistText(fields.value[spec.key], spec.kind);
  fields.value[spec.key] = res.text;
  recomputeDirty();
  flashNotice('info', res.removedDupes > 0 ? `已整理「${spec.title}」并移除 ${res.removedDupes} 条重复项` : `已整理「${spec.title}」空行与格式`);
}

function handleClear(spec) {
  if (!fields.value[spec.key].trim()) return;
  fields.value[spec.key] = '';
  recomputeDirty();
}

function focusLine(specKey, lineNum) {
  const ta = textareaRefs.value[specKey];
  if (!ta) return;
  ta.focus();
  const lines = String(fields.value[specKey] || '').split('\n');
  let offset = 0;
  for (let i = 0; i < Math.min(lineNum - 1, lines.length); i++) {
    offset += lines[i].length + 1;
  }
  const end = offset + (lines[lineNum - 1]?.length || 0);
  try {
    ta.setSelectionRange(offset, end);
    ta.scrollIntoView({ behavior: 'smooth', block: 'center' });
  } catch { /* ignore */ }
}

function resetAll() {
  hydrateFromHost(true);
  flashNotice('info', '已还原未保存的更改');
}

async function handleSaveApply() {
  if (applying.value) return;
  for (const spec of SPECS) {
    const v = validations.value[spec.key];
    if (!v.ok) {
      flashNotice('error', `「${spec.title}」存在 ${v.errors.length} 处格式错误（首处位于第 ${v.errors[0].line} 行），请修正后再保存。`);
      focusLine(spec.key, v.errors[0].line);
      return;
    }
  }
  const normalizedPayload = {
    whiteIp: validations.value.whiteIp.normalizedText,
    whiteDomain: validations.value.whiteDomain.normalizedText,
    blackIp: validations.value.blackIp.normalizedText,
    blackDomain: validations.value.blackDomain.normalizedText,
  };
  fields.value = normalizedPayload;

  applying.value = true;
  try {
    const res = await pagesHost.value?.applyWblist?.(normalizedPayload);
    if (res && res.ok === false) {
      flashNotice('error', res.message || '保存失败');
      return;
    }
    baselineJson = JSON.stringify(fields.value);
    dirty.value = false;
    if (res?.message) flashNotice('success', res.message);
  } catch (e) {
    flashNotice('error', e?.message || '保存应用时发生错误');
  } finally {
    applying.value = false;
  }
}
</script>

<template>
  <div class="fss-adv-shunt fss-wb-page" :data-fss-skin="skin">
    <!-- Top Header -->
    <header class="fss-topbar">
      <div class="fss-topbar-left">
        <div class="fss-topbar-title">
          <h2 class="fss-title-text">黑白名单</h2>
          <span class="fss-badge fss-badge--direct">白名单 {{ whiteTotal }} 条</span>
          <span class="fss-badge fss-badge--proxy">黑名单 {{ blackTotal }} 条</span>
          <span v-if="totalErrorCount > 0" class="fss-badge fss-badge--block">{{ totalErrorCount }} 处格式错误</span>
        </div>
        <div class="fss-topbar-meta">
          <span>全局内核级直连白名单与强制代理黑名单，支持 IPv4 / IPv6 / CIDR 与纯域名实时校验</span>
        </div>
      </div>

      <div class="fss-topbar-actions">
        <span class="fss-status-pill" :class="enabled ? 'is-direct' : 'is-muted'">
          <span class="fss-status-dot" />
          <span>{{ enabled ? '服务已开启' : '插件已停用' }}</span>
        </span>
      </div>
    </header>

    <div v-if="notice.text" class="fss-inline-notice" :class="`is-${notice.tone || 'info'}`">
      {{ notice.text }}
    </div>

    <!-- Section 1: Whitelist (Direct) -->
    <section class="fss-page-card">
      <div class="fss-sec-head is-direct">
        <div class="fss-sec-title">
          <FssIcon name="shield" size="sm" />
          <strong><HintLabel text="直连白名单（不走代理）" hint-key="wblist_white" /></strong>
        </div>
        <span class="fss-sec-sub">命中后优先走内核直连，不进入代理通道</span>
      </div>

      <div class="fss-wb-grid">
        <div v-for="spec in SPECS.filter((s) => s.section === 'white')" :key="spec.key" class="fss-wb-box">
          <div class="fss-wb-box-head">
            <div class="fss-wb-box-title">
              <strong>{{ spec.title }}</strong>
              <span class="fss-badge fss-badge--muted">{{ validations[spec.key].entryCount }} 条</span>
              <span v-if="!validations[spec.key].ok" class="fss-badge fss-badge--block">
                {{ validations[spec.key].errors.length }} 处错误
              </span>
            </div>
            <div class="fss-wb-box-ops">
              <button type="button" class="fss-btn fss-btn--xs" title="去除空行与重复条目" @click="handleClean(spec)">整理去重</button>
              <button type="button" class="fss-btn fss-btn--xs" :disabled="!fields[spec.key].trim()" @click="handleClear(spec)">清空</button>
            </div>
          </div>
          <div class="fss-wb-box-sub">{{ spec.sub }}</div>
          <textarea
            :ref="(el) => setTaRef(spec.key, el)"
            v-model="fields[spec.key]"
            class="fss-textarea fss-mono fss-wb-ta"
            :class="{ 'is-invalid': !validations[spec.key].ok }"
            rows="8"
            spellcheck="false"
            autocomplete="off"
            data-1p-ignore="true"
            data-lpignore="true"
            :placeholder="spec.placeholder"
            @input="recomputeDirty"
          />
          <div v-if="!validations[spec.key].ok" class="fss-wb-err-list">
            <button
              v-for="err in validations[spec.key].errors.slice(0, 5)"
              :key="`${spec.key}_${err.line}`"
              type="button"
              class="fss-wb-err-row"
              @click="focusLine(spec.key, err.line)"
            >
              <span class="fss-wb-err-ln">第 {{ err.line }} 行</span>
              <code class="fss-mono">{{ err.text }}</code>
              <span>{{ err.reason }}</span>
            </button>
            <div v-if="validations[spec.key].errors.length > 5" class="fss-wb-err-more">
              … 另有 {{ validations[spec.key].errors.length - 5 }} 处格式问题
            </div>
          </div>
        </div>
      </div>
    </section>

    <!-- Section 2: Blacklist (Force Proxy) -->
    <section class="fss-page-card">
      <div class="fss-sec-head is-proxy">
        <div class="fss-sec-title">
          <FssIcon name="zap" size="sm" />
          <strong><HintLabel text="代理黑名单（强制走代理）" hint-key="wblist_black" /></strong>
        </div>
        <span class="fss-sec-sub">跳过大陆直连判定，强制导入代理通道（在 Xray 分流中可继续命中规则）</span>
      </div>

      <div class="fss-wb-grid">
        <div v-for="spec in SPECS.filter((s) => s.section === 'black')" :key="spec.key" class="fss-wb-box">
          <div class="fss-wb-box-head">
            <div class="fss-wb-box-title">
              <strong>{{ spec.title }}</strong>
              <span class="fss-badge fss-badge--muted">{{ validations[spec.key].entryCount }} 条</span>
              <span v-if="!validations[spec.key].ok" class="fss-badge fss-badge--block">
                {{ validations[spec.key].errors.length }} 处错误
              </span>
            </div>
            <div class="fss-wb-box-ops">
              <button type="button" class="fss-btn fss-btn--xs" title="去除空行与重复条目" @click="handleClean(spec)">整理去重</button>
              <button type="button" class="fss-btn fss-btn--xs" :disabled="!fields[spec.key].trim()" @click="handleClear(spec)">清空</button>
            </div>
          </div>
          <div class="fss-wb-box-sub">{{ spec.sub }}</div>
          <textarea
            :ref="(el) => setTaRef(spec.key, el)"
            v-model="fields[spec.key]"
            class="fss-textarea fss-mono fss-wb-ta"
            :class="{ 'is-invalid': !validations[spec.key].ok }"
            rows="8"
            spellcheck="false"
            autocomplete="off"
            data-1p-ignore="true"
            data-lpignore="true"
            :placeholder="spec.placeholder"
            @input="recomputeDirty"
          />
          <div v-if="!validations[spec.key].ok" class="fss-wb-err-list">
            <button
              v-for="err in validations[spec.key].errors.slice(0, 5)"
              :key="`${spec.key}_${err.line}`"
              type="button"
              class="fss-wb-err-row"
              @click="focusLine(spec.key, err.line)"
            >
              <span class="fss-wb-err-ln">第 {{ err.line }} 行</span>
              <code class="fss-mono">{{ err.text }}</code>
              <span>{{ err.reason }}</span>
            </button>
            <div v-if="validations[spec.key].errors.length > 5" class="fss-wb-err-more">
              … 另有 {{ validations[spec.key].errors.length - 5 }} 处格式问题
            </div>
          </div>
        </div>
      </div>
    </section>

    <!-- Sticky Save Bar -->
    <footer class="fss-acc-savebar">
      <div class="fss-savebar-left">
        <span v-if="totalErrorCount > 0" class="fss-badge fss-badge--block">请先修正 {{ totalErrorCount }} 处格式错误</span>
        <span v-else-if="dirty" class="fss-badge fss-badge--warn">有未保存的名单修改</span>
        <span v-else class="fss-savebar-hint">支持 # 开头注释行；每行仅填一个 IP/CIDR 或纯域名</span>
      </div>
      <div class="fss-savebar-right">
        <button v-if="dirty" type="button" class="fss-btn fss-btn--sm" :disabled="applying" @click="resetAll">还原修改</button>
        <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" :disabled="applying || totalErrorCount > 0" @click="handleSaveApply">
          <FssIcon name="check" size="xs" />
          <span>{{ applying ? '应用中…' : '保存&应用' }}</span>
        </button>
      </div>
    </footer>
  </div>
</template>

<style scoped>
.fss-wb-page {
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
.fss-inline-notice {
  padding: 8px 12px;
  border-radius: var(--fss-radius-sm);
  font-size: 12px;
  border: 1px solid var(--fss-border);
}
.fss-inline-notice.is-success { background: var(--fss-direct-soft); border-color: var(--fss-direct-border); color: var(--fss-direct-text); }
.fss-inline-notice.is-error { background: var(--fss-block-soft); border-color: var(--fss-block-border); color: var(--fss-block-text); }
.fss-inline-notice.is-info { background: var(--fss-proxy-soft); border-color: var(--fss-proxy-border); color: var(--fss-proxy-text); }

.fss-sec-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 6px;
  padding-left: 9px;
  border-left: 3px solid var(--fss-brand);
}
.fss-sec-head.is-direct { border-left-color: var(--fss-direct); }
.fss-sec-head.is-proxy { border-left-color: var(--fss-proxy); }
.fss-sec-title {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 13.5px;
}
.fss-sec-head.is-direct .fss-sec-title { color: var(--fss-direct-text); }
.fss-sec-head.is-proxy .fss-sec-title { color: var(--fss-proxy-text); }
.fss-sec-sub {
  font-size: 11.5px;
  color: var(--fss-text-3);
}

.fss-wb-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 10px;
}
@container fss-root (max-width: 600px) {
  .fss-wb-grid { grid-template-columns: 1fr; }
}
.fss-wb-box {
  display: flex;
  flex-direction: column;
  gap: 6px;
  padding: 10px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
}
.fss-wb-box-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  flex-wrap: wrap;
}
.fss-wb-box-title {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 12.5px;
}
.fss-wb-box-ops { display: flex; gap: 5px; }
.fss-wb-box-sub {
  font-size: 11px;
  color: var(--fss-text-3);
}
.fss-wb-ta {
  min-height: 156px;
  font-size: 12px;
  line-height: 1.5;
  resize: vertical;
}
.fss-wb-ta.is-invalid {
  border-color: var(--fss-block-border);
}

.fss-wb-err-list {
  display: flex;
  flex-direction: column;
  gap: 4px;
  padding: 7px 8px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-block-soft);
  border: 1px solid var(--fss-block-border);
}
.fss-wb-err-row {
  display: flex;
  align-items: baseline;
  flex-wrap: wrap;
  gap: 5px;
  text-align: left;
  border: none;
  background: transparent;
  color: var(--fss-block-text);
  font-size: 11.5px;
  padding: 2px 3px;
  border-radius: var(--fss-radius-sm);
  cursor: pointer;
}
.fss-wb-err-row:hover { background: rgba(255, 255, 255, 0.06); }
.fss-wb-err-ln { font-weight: 700; white-space: nowrap; }
.fss-wb-err-row code {
  padding: 0 4px;
  border-radius: 3px;
  background: rgba(0, 0, 0, 0.28);
  color: var(--fss-text);
  max-width: 180px;
  overflow: hidden;
  text-overflow: ellipsis;
}
.fss-wb-err-more {
  font-size: 11px;
  color: var(--fss-text-2);
  padding-left: 3px;
}

.fss-acc-savebar {
  position: sticky;
  bottom: 8px;
  z-index: 30;
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 8px;
  padding: 10px 14px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border-strong);
  background: var(--fss-modal-bg);
  box-shadow: var(--fss-shadow);
}
.fss-savebar-hint { font-size: 12px; color: var(--fss-text-3); }
.fss-savebar-right { display: flex; align-items: center; gap: 8px; margin-left: auto; }
</style>
