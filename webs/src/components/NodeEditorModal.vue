<script setup>
import { ref, computed, watch, provide, nextTick, onMounted, onBeforeUnmount } from 'vue';
import FssIcon from './FssIcon.vue';
import HintLabel from './HintLabel.vue';
import HintModal from './HintModal.vue';
import NodeProtocolForm from './NodeProtocolForm.vue';
import QrCodeModal from './QrCodeModal.vue';
import DnsCacheModal from './DnsCacheModal.vue';
import RulesDetailModal from './RulesDetailModal.vue';
import XrayUpdateModal from './XrayUpdateModal.vue';
import SubscriptionLogModal from './SubscriptionLogModal.vue';
import {
  MAIN_MODE_OPTIONS,
  PROTOCOL_TABS,
  createEmptyNodeForm,
  isProtocolShuntSupported,
  normalizeNodeForEditor,
  parseShareUriToNodeForm,
  protocolFlagToType,
  validateNodeForm,
} from '../shunt/node-form-schema.js';
import { truncateSingleLineText } from '../shunt/schema.js';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { useShuntStore } from '../shared/useShuntStore.js';

const props = defineProps({
  bridge: { type: Object, default: null },
  productionGuard: { type: Boolean, default: false },
});

const store = useShuntStore(props.bridge, props.productionGuard);
const { skin, nodeEditorState, nodeDisplayIndexMap, closeNodeEditorModal, openHintModal, syncNodesHost } = store;

provide('fssSkin', skin);
provide('fssOpenHint', openHintModal);
provide('fssDisplayIndexMap', nodeDisplayIndexMap);

function displayIdx(id) {
  return nodeDisplayIndexMap.value.get(String(id || '')) || String(id || '');
}

const modalRef = ref(null);
const form = ref(createEmptyNodeForm('shadowsocks'));
const pkgType = ref('full');
const isRunning = ref(false);
const isChainReferenced = ref(false);
const cfgErr = ref(null);
const chainCandidates = ref({ relays: [], landings: [] });
const continueAdd = ref(false);
const submitting = ref(false);
const errorMsg = ref('');
const successMsg = ref('');
const autoFallbackShunt = ref(false);

// Collapsible URI quick-fill bar in Add mode
const showUriImport = ref(false);
const uriInput = ref('');
const uriNote = ref('');

let detach = null;
const modalStyle = ref({});
let posListening = false;
let modalResizeObs = null;

function findViewportAndBodyRects() {
  if (typeof document === 'undefined') return { widthRect: null, bodyRect: null };
  const pickVisible = (els) => {
    for (const el of els) {
      if (!el) continue;
      const r = el.getBoundingClientRect();
      if (r.width > 120 && r.height > 80) return r;
    }
    return null;
  };
  const widthRect = pickVisible([
    document.querySelector('.fss-shell-viewport'),
    document.querySelector('.fss-acc-page .fss-kv-card'),
    document.querySelector('.fss-shell-root'),
    ...document.querySelectorAll('.fss-adv-shunt'),
    document.getElementById('FormTitle'),
    document.querySelector('table.FormTitle'),
  ]);
  const bodyRect = pickVisible([
    document.querySelector('.fss-shell-root'),
    document.querySelector('.fss-shell-viewport'),
    ...document.querySelectorAll('.fss-adv-shunt'),
    document.getElementById('FormTitle'),
    document.querySelector('table.FormTitle'),
  ]) || widthRect;
  return { widthRect, bodyRect };
}

function updateModalPosition() {
  if (typeof window === 'undefined' || !isOpen.value) return;
  const vw = window.innerWidth;
  const vh = window.innerHeight;
  const { widthRect, bodyRect } = findViewportAndBodyRects();
  const modalEl = modalRef.value;

  const targetW = widthRect
    ? Math.min(Math.round(widthRect.width), vw - 24)
    : Math.min(740, vw - 24);
  const mw = Math.max(280, targetW);
  const maxH = Math.max(240, Math.min(Math.round(vh * 0.92), vh - 24));
  const mh = modalEl ? Math.min(modalEl.offsetHeight || 520, maxH) : Math.min(520, maxH);

  if (!bodyRect) {
    modalStyle.value = {
      width: `${mw}px`,
      left: '50%',
      top: '50%',
      transform: 'translate(-50%, -50%)',
    };
    return;
  }

  const hRef = widthRect || bodyRect;
  const visTop = Math.max(bodyRect.top, 12);
  const visBottom = Math.min(bodyRect.bottom, vh - 12);

  let cx = hRef.left + hRef.width / 2;
  let cy = visBottom > visTop ? (visTop + visBottom) / 2 : vh / 2;

  cx = Math.max(mw / 2 + 12, Math.min(vw - mw / 2 - 12, cx));
  cy = Math.max(mh / 2 + 12, Math.min(vh - mh / 2 - 12, cy));

  modalStyle.value = {
    width: `${mw}px`,
    left: `${Math.round(cx)}px`,
    top: `${Math.round(cy)}px`,
    transform: 'translate(-50%, -50%)',
  };
}

function bindPosListeners() {
  if (typeof window === 'undefined') return;
  if (!posListening) {
    window.addEventListener('resize', updateModalPosition);
    window.addEventListener('scroll', updateModalPosition, true);
    posListening = true;
  }
  if (!modalResizeObs && typeof ResizeObserver !== 'undefined' && modalRef.value) {
    modalResizeObs = new ResizeObserver(() => updateModalPosition());
    modalResizeObs.observe(modalRef.value);
  }
}

function unbindPosListeners() {
  if (posListening && typeof window !== 'undefined') {
    window.removeEventListener('resize', updateModalPosition);
    window.removeEventListener('scroll', updateModalPosition, true);
    posListening = false;
  }
  if (modalResizeObs) {
    modalResizeObs.disconnect();
    modalResizeObs = null;
  }
}

onMounted(() => {
  detach = store.attach();
});
onBeforeUnmount(() => {
  unbindPosListeners();
  if (detach) detach();
});

const isOpen = computed(() => Boolean(nodeEditorState.value?.open));
const isEdit = computed(() => nodeEditorState.value?.mode === 'edit');
const host = computed(() => props.bridge?.nodesHost || null);

useModalA11y(() => isOpen.value, modalRef, () => {
  if (!submitting.value) closeNodeEditorModal();
});

const visibleProtocols = computed(() =>
  PROTOCOL_TABS.filter((p) => !p.fullOnly || String(pkgType.value || 'full').toLowerCase() !== 'lite')
);

const currentProtocolMeta = computed(() =>
  PROTOCOL_TABS.find((p) => p.flag === form.value.flag) || PROTOCOL_TABS[0]
);

const shuntSupported = computed(() =>
  isProtocolShuntSupported(form.value.flag, form.value.ss_obfs, pkgType.value)
);

const namePlaceholder = computed(() => {
  if (form.value.flag === 'chain') {
    const r = (chainCandidates.value.relays || []).find((n) => String(n.id) === String(form.value.chain_relay_id || ''));
    const l = (chainCandidates.value.landings || []).find((n) => String(n.id) === String(form.value.chain_landing_id || ''));
    if (r && l) return truncateSingleLineText(`${r.name} → ${l.name}`, 64).trim();
  }
  return '例如 🇭🇰 香港专线 01';
});

function loadEditorPayload() {
  errorMsg.value = '';
  successMsg.value = '';
  uriNote.value = '';
  uriInput.value = '';
  showUriImport.value = false;
  autoFallbackShunt.value = false;

  const st = nodeEditorState.value;
  if (!st?.open) return;
  const data = host.value?.getNodeEditorData?.(st.mode === 'edit' ? st.nodeId : null) || null;
  pkgType.value = String(data?.pkgType || 'full').toLowerCase();
  isRunning.value = Boolean(data?.isRunning);
  isChainReferenced.value = Boolean(data?.isChainReferenced);
  cfgErr.value = data?.cfgErr || null;
  chainCandidates.value = data?.chainCandidates || { relays: [], landings: [] };

  if (st.mode === 'edit' && data?.node) {
    form.value = normalizeNodeForEditor(data.node, { pkgType: pkgType.value });
  } else {
    form.value = createEmptyNodeForm('shadowsocks', { pkgType: pkgType.value });
  }
}

watch(
  () => [nodeEditorState.value?.open, nodeEditorState.value?.mode, nodeEditorState.value?.nodeId],
  async ([open]) => {
    if (open) {
      loadEditorPayload();
      updateModalPosition();
      await nextTick();
      bindPosListeners();
      updateModalPosition();
    } else {
      unbindPosListeners();
    }
  },
  { immediate: true }
);

watch(
  () => [form.value.flag, showUriImport.value, Boolean(errorMsg.value), Boolean(successMsg.value)],
  async () => {
    if (!isOpen.value) return;
    await nextTick();
    updateModalPosition();
  }
);

// Auto-fallback Mode 7 when protocol or SS tls obfs doesn't support Xray shunt
watch(shuntSupported, (supported) => {
  if (!isOpen.value) return;
  if (!supported && String(form.value.mode) === '7') {
    form.value.mode = '2';
    autoFallbackShunt.value = true;
  } else if (supported && autoFallbackShunt.value) {
    form.value.mode = '7';
    autoFallbackShunt.value = false;
  }
});

function selectProtocol(flag) {
  if (isEdit.value || submitting.value) return;
  const prevName = form.value.name;
  const prevMode = form.value.mode;
  const next = createEmptyNodeForm(flag, { pkgType: pkgType.value });
  next.name = prevName;
  if (isProtocolShuntSupported(flag, next.ss_obfs, pkgType.value)) {
    next.mode = prevMode || '7';
    autoFallbackShunt.value = false;
  } else if (prevMode === '7') {
    next.mode = '2';
    autoFallbackShunt.value = true;
  } else {
    next.mode = prevMode || '2';
  }
  form.value = next;
  errorMsg.value = '';
}

function onModeChange() {
  autoFallbackShunt.value = false;
  errorMsg.value = '';
}

function applyShareUri() {
  errorMsg.value = '';
  uriNote.value = '';
  const res = parseShareUriToNodeForm(uriInput.value, { pkgType: pkgType.value });
  if (!res.ok) {
    errorMsg.value = res.error;
    return;
  }
  form.value = res.form;
  uriNote.value = `已识别并填入：${res.summary}`;
  showUriImport.value = false;
}

async function handleSubmit() {
  if (submitting.value) return;
  errorMsg.value = '';
  successMsg.value = '';

  // Auto-fill Chain alias if blank
  if (form.value.flag === 'chain' && !String(form.value.name || '').trim()) {
    const r = (chainCandidates.value.relays || []).find((n) => String(n.id) === String(form.value.chain_relay_id || ''));
    const l = (chainCandidates.value.landings || []).find((n) => String(n.id) === String(form.value.chain_landing_id || ''));
    if (r && l) form.value.name = truncateSingleLineText(`${r.name} → ${l.name}`, 64).trim();
  }

  const check = validateNodeForm(form.value, {
    context: 'modal',
    pkgType: pkgType.value,
    forEnable: false,
  });
  if (!check.ok) {
    errorMsg.value = check.error;
    return;
  }

  const payload = {
    isEdit: isEdit.value,
    nodeId: isEdit.value ? String(nodeEditorState.value.nodeId || form.value.id || '') : '',
    flag: form.value.flag,
    type: protocolFlagToType(form.value.flag),
    form: JSON.parse(JSON.stringify(form.value)),
    xdriveJson: check.xdriveJson || null,
    socksJson: check.socksJson || null,
    wireguardJson: check.wireguardJson || null,
    wireguardServer: check.wireguardServer || '',
    wireguardPort: check.wireguardPort || '',
    normalizedHy2: check.normalizedHy2 || null,
    normalizedMieru: check.normalizedMieru || null,
    continueAdd: !isEdit.value && continueAdd.value,
  };

  if (!host.value?.saveNode) {
    errorMsg.value = '当前宿主桥未提供节点保存接口。';
    return;
  }

  submitting.value = true;
  try {
    const res = await host.value.saveNode(payload);
    if (!res || !res.ok) {
      errorMsg.value = res?.error || '保存节点失败，请检查配置并重试。';
      return;
    }
    syncNodesHost();
    if (!isEdit.value && continueAdd.value) {
      const keepFlag = form.value.flag;
      const keepMode = form.value.mode;
      form.value = createEmptyNodeForm(keepFlag, { pkgType: pkgType.value });
      form.value.mode = keepMode;
      successMsg.value = res.message || '添加成功，可继续添加下一个节点。';
    } else {
      closeNodeEditorModal();
    }
  } catch (e) {
    errorMsg.value = e?.message || '保存节点时发生异常。';
  } finally {
    submitting.value = false;
  }
}
</script>

<template>
  <Teleport to="body">
    <div v-if="isOpen" class="fss-modal-portal" :data-fss-skin="skin">
      <div class="fss-ne-mask" @click.self="!submitting && closeNodeEditorModal()">
        <div ref="modalRef" class="fss-ne-modal" :style="modalStyle" role="dialog" aria-modal="true" :aria-label="isEdit ? '编辑节点' : '添加节点'" tabindex="-1">
          <!-- Header -->
          <header class="fss-ne-head">
            <div class="fss-ne-head-left">
              <strong class="fss-ne-title">{{ isEdit ? `编辑 ${currentProtocolMeta.fullLabel} 节点` : '添加节点' }}</strong>
              <span v-if="isEdit && form.id" class="fss-badge fss-badge--muted fss-mono" :title="`序号 ${displayIdx(form.id)} (内部 ID #${form.id})`">#{{ displayIdx(form.id) }}</span>
            </div>
            <div class="fss-ne-head-right">
              <button
                v-if="!isEdit"
                type="button"
                class="fss-btn fss-btn--xs"
                @click="showUriImport = !showUriImport"
              >
                <FssIcon name="code" size="xs" />
                <span>{{ showUriImport ? '收起链接解析' : '粘贴链接填入' }}</span>
              </button>
              <button type="button" class="fss-icon-btn" :disabled="submitting" aria-label="关闭" @click="closeNodeEditorModal">
                <FssIcon name="x" size="sm" />
              </button>
            </div>
          </header>

          <!-- Protocol Pill Selector (Add Mode) -->
          <nav v-if="!isEdit" class="fss-ne-protos" aria-label="选择节点协议">
            <button
              v-for="p in visibleProtocols"
              :key="p.flag"
              type="button"
              class="fss-ne-proto-tab"
              :class="{ 'is-active': form.flag === p.flag }"
              @click="selectProtocol(p.flag)"
            >
              {{ p.label }}
            </button>
          </nav>

          <!-- Scrollable Form Body -->
          <div class="fss-ne-body">
            <!-- Running / Chain-Ref Non-Blocking Notice in Edit Mode -->
            <div v-if="isEdit && (isRunning || isChainReferenced)" class="fss-ne-notice">
              ℹ️ {{ isRunning ? '该节点正在作为当前主节点运行' : '当前运行中的链式节点引用了此节点' }}；修改保存后请点击「保存&amp;应用」以使变更生效。
            </div>

            <!-- Collapsible Share-Link Quick Fill -->
            <div v-if="!isEdit && showUriImport" class="fss-ne-uri-box">
              <div class="fss-ne-uri-lbl">支持 ss:// · ssr:// · vmess:// · vless:// · trojan:// · hy2:// · anytls:// · mierus:// · wireguard:// · tuic:// · socks5://</div>
              <div class="fss-ne-uri-row">
                <input
                  v-model="uriInput"
                  type="text"
                  class="fss-input fss-mono"
                  placeholder="粘贴单条节点分享链接..."
                  @keydown.enter.prevent="applyShareUri"
                />
                <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="applyShareUri">解析填入</button>
              </div>
            </div>
            <div v-if="uriNote" class="fss-ne-ok">{{ uriNote }}</div>

            <!-- Basic Identification & Mode (Unified Vertical Form) -->
            <div class="fss-kv-band">
              <span class="fss-kv-band-left">基本标识与模式</span>
            </div>
            <div class="fss-kv-row">
              <div class="fss-kv-key">节点别名</div>
              <div class="fss-kv-val">
                <div class="fss-kv-ctrl">
                  <input
                    v-model="form.name"
                    type="text"
                    maxlength="64"
                    class="fss-input fss-ctrl-auto"
                    autocomplete="off"
                    data-1p-ignore="true"
                    data-lpignore="true"
                    data-bwignore="true"
                    :placeholder="namePlaceholder"
                    @input="errorMsg = ''"
                  />
                </div>
              </div>
            </div>
            <div class="fss-kv-row">
              <div class="fss-kv-key"><HintLabel text="使用模式" hint-key="mode" /></div>
              <div class="fss-kv-val">
                <div class="fss-kv-ctrl">
                  <select v-model="form.mode" class="fss-select fss-ctrl-auto" @change="onModeChange">
                    <option
                      v-for="opt in MAIN_MODE_OPTIONS"
                      :key="opt.value"
                      :value="opt.value"
                      :disabled="opt.value === '7' && !shuntSupported"
                    >
                      {{ opt.label }}{{ opt.value === '7' && !shuntSupported ? '（当前协议不支持）' : '' }}
                    </option>
                  </select>
                </div>
              </div>
            </div>

            <!-- Shared 11-Protocol Parameter Form -->
            <NodeProtocolForm
              :form="form"
              context="modal"
              :chain-candidates="chainCandidates"
              :cfg-err="cfgErr"
              @dirty="errorMsg = ''"
              @autofill-name="(n) => { if (!form.name) form.name = n; }"
            />

            <div v-if="errorMsg" class="fss-ne-err" role="alert">❌ {{ errorMsg }}</div>
            <div v-if="successMsg" class="fss-ne-ok" role="status">✅ {{ successMsg }}</div>
          </div>

          <!-- Footer -->
          <footer class="fss-ne-foot">
            <label v-if="!isEdit" class="fss-ne-cont">
              <input v-model="continueAdd" type="checkbox" />
              <span>连续添加</span>
            </label>
            <div class="fss-ne-foot-btns">
              <button type="button" class="fss-btn fss-btn--sm" :disabled="submitting" @click="closeNodeEditorModal">取消</button>
              <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" :disabled="submitting" @click="handleSubmit">
                {{ submitting ? '保存中...' : (isEdit ? '保存修改' : '添加节点') }}
              </button>
            </div>
          </footer>
        </div>
      </div>
    </div>
  </Teleport>
  <QrCodeModal :bridge="bridge" :production-guard="productionGuard" />
  <HintModal :bridge="bridge" :production-guard="productionGuard" />
  <DnsCacheModal :bridge="bridge" :production-guard="productionGuard" />
  <RulesDetailModal :bridge="bridge" :production-guard="productionGuard" />
  <XrayUpdateModal :bridge="bridge" :production-guard="productionGuard" />
  <SubscriptionLogModal :bridge="bridge" :production-guard="productionGuard" />
</template>

<style scoped>
.fss-ne-mask {
  position: fixed;
  inset: 0;
  z-index: 100020;
  background: var(--fss-mask);
  backdrop-filter: blur(4px);
}
.fss-ne-modal {
  position: fixed;
  left: 50%;
  top: 50%;
  transform: translate(-50%, -50%);
  width: min(740px, calc(100vw - 24px));
  max-height: min(92vh, calc(100vh - 24px));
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
/* Modal controls stretch full-width inside the right column while keeping action buttons compact */
.fss-ne-modal :deep(.fss-kv-ctrl) {
  flex-wrap: nowrap;
}
.fss-ne-modal :deep(input.fss-input),
.fss-ne-modal :deep(select.fss-select),
.fss-ne-modal :deep(input.fss-input.fss-ctrl-auto),
.fss-ne-modal :deep(select.fss-select.fss-ctrl-auto) {
  field-sizing: fixed;
  flex: 1 1 auto;
  width: 100%;
  min-width: 0;
  max-width: 100%;
}
.fss-ne-modal :deep(.fss-npf-secret) {
  flex: 1 1 auto;
  width: 100%;
  min-width: 0;
  max-width: 100%;
}
.fss-ne-modal :deep(.fss-npf-secret .fss-input) {
  field-sizing: fixed;
  width: 100%;
  min-width: 0;
}
.fss-ne-modal :deep(.fss-form-btn) {
  flex: none;
}
.fss-ne-modal :deep(.fss-chain-box) {
  max-width: 100%;
}
.fss-ne-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 10px 14px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  flex: none;
}
.fss-ne-head-left, .fss-ne-head-right { display: flex; align-items: center; gap: 8px; }
.fss-ne-title { font-size: 14px; font-weight: 700; }

.fss-ne-protos {
  display: flex;
  align-items: center;
  gap: 4px;
  flex-wrap: wrap;
  padding: 8px 14px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  flex: none;
}
.fss-ne-proto-tab {
  padding: 4px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-input-bg);
  color: var(--fss-text-2);
  font: inherit;
  font-size: 11.5px;
  font-weight: 500;
  cursor: pointer;
  transition: all 0.14s ease;
}
.fss-ne-proto-tab:hover { border-color: var(--fss-brand-border); background: var(--fss-brand-soft); color: var(--fss-brand-text); }
.fss-ne-proto-tab.is-active {
  background: var(--fss-primary-bg);
  border-color: var(--fss-primary-border);
  color: var(--fss-primary-fg);
  font-weight: 600;
}

.fss-ne-body {
  padding: 0;
  overflow-y: auto;
  flex: 1 1 auto;
  display: flex;
  flex-direction: column;
  gap: 0;
}
.fss-ne-notice {
  margin: 10px 14px;
  padding: 7px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-warn-border);
  background: var(--fss-warn-soft);
  color: var(--fss-warn-text);
  font-size: 11.5px;
}
.fss-ne-uri-box {
  margin: 10px 14px;
  padding: 9px 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px dashed var(--fss-brand-border);
  background: var(--fss-surface-2);
  display: flex;
  flex-direction: column;
  gap: 6px;
}
.fss-ne-uri-lbl { font-size: 11px; color: var(--fss-text-3); }
.fss-ne-uri-row { display: flex; gap: 6px; }
.fss-ne-uri-row .fss-input { flex: 1; min-width: 0; }

.fss-ne-err {
  margin: 10px 14px;
  padding: 8px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-block-border);
  background: var(--fss-block-soft);
  color: var(--fss-block-text);
  font-size: 12px;
}
.fss-ne-ok {
  margin: 10px 14px;
  padding: 7px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-direct-border);
  background: var(--fss-direct-soft);
  color: var(--fss-direct-text);
  font-size: 11.5px;
}

.fss-ne-foot {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 10px 14px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  flex: none;
}
.fss-ne-cont {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 12px;
  color: var(--fss-text-2);
  cursor: pointer;
}
.fss-ne-cont input { accent-color: var(--fss-brand); margin: 0; }
.fss-ne-foot-btns { display: inline-flex; align-items: center; gap: 8px; margin-left: auto; }

@media (max-width: 560px) {
  .fss-ne-uri-row { flex-direction: column; }
  .fss-ne-modal :deep(.fss-kv-ctrl) { flex-wrap: wrap; }
}
</style>
