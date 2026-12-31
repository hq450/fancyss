<script setup>
import { computed, nextTick, provide, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import { useShuntStore } from '../shared/useShuntStore.js';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';
import { encodeQrMatrix } from '../shunt/qr-encoder.js';

const QR_STYLE_KEY = 'fss_qr_style';

const props = defineProps({
  bridge: { type: Object, default: null },
  productionGuard: { type: Boolean, default: false },
});

const store = useShuntStore(props.bridge, props.productionGuard);
const { skin, qrModalState, nodeDisplayIndexMap, closeQrModal } = store;
provide('fssSkin', skin);

function displayIdx(id) {
  return nodeDisplayIndexMap.value.get(String(id || '')) || String(id || '');
}

const modalRef = ref(null);
const qrData = ref(null);
const qrMatrix = ref(null);
const qrError = ref('');
const showUri = ref(false);
const copiedTip = ref('');
let copyTimer = 0;

function readInitialQrStyle() {
  try {
    const v = window.localStorage?.getItem(QR_STYLE_KEY);
    return v === 'classic' ? 'classic' : 'white';
  } catch {
    return 'white';
  }
}
const qrStyle = ref(readInitialQrStyle());

function setQrStyle(next) {
  qrStyle.value = next === 'classic' ? 'classic' : 'white';
  try { window.localStorage?.setItem(QR_STYLE_KEY, qrStyle.value); } catch {}
}

const isOpen = computed(() => Boolean(qrModalState.value?.open));

useModalA11y(() => isOpen.value, modalRef, () => closeQrModal());

const { modalStyle } = usePluginModalPosition(() => isOpen.value, modalRef, {
  fallbackWidth: 400,
  matchViewportWidth: false,
  maxHeightRatio: 0.90,
  watchSources: [() => showUri.value, () => Boolean(qrData.value)],
});

function protoToneClass(label) {
  const s = String(label || '').toLowerCase();
  if (s.includes('vless')) return 'is-vless';
  if (s.includes('hysteria') || s.includes('hy2')) return 'is-hy2';
  if (s.includes('trojan')) return 'is-trojan';
  if (s.includes('anytls')) return 'is-anytls';
  if (s.includes('mieru')) return 'is-mieru';
  if (s.includes('wireguard')) return 'is-wireguard';
  if (s.includes('tuic')) return 'is-tuic';
  if (s.includes('链')) return 'is-chain';
  if (s.includes('vmess')) return 'is-vmess';
  if (s.includes('ss')) return 'is-ss';
  return 'is-muted';
}

function loadQrForNode(nodeId) {
  qrData.value = null;
  qrMatrix.value = null;
  qrError.value = '';
  showUri.value = false;
  copiedTip.value = '';
  const host = props.bridge?.nodesHost;
  const data = host?.getNodeQrData?.(String(nodeId || '')) || null;
  if (!data || !data.ok) {
    qrError.value = data?.error || '未能读取该节点的分享信息，请刷新页面后重试。';
    return;
  }
  qrData.value = data;
  if (data.kind === 'uri' && data.uri) {
    try {
      qrMatrix.value = encodeQrMatrix(data.uri, 'M');
    } catch (e) {
      qrError.value = `二维码生成失败：${e?.message || e}（仍可直接复制下方节点链接）`;
    }
  }
}

watch(
  () => [qrModalState.value?.open, qrModalState.value?.nodeId],
  async ([open, nodeId]) => {
    if (!open) {
      if (copyTimer) { clearTimeout(copyTimer); copyTimer = 0; }
      return;
    }
    loadQrForNode(nodeId);
    await nextTick();
    modalRef.value?.focus?.();
  },
  { immediate: true },
);

function fallbackCopy(text) {
  const ta = document.createElement('textarea');
  ta.value = text;
  ta.setAttribute('readonly', 'readonly');
  ta.style.position = 'fixed';
  ta.style.top = '-1000px';
  ta.style.left = '-1000px';
  ta.style.opacity = '0';
  document.body.appendChild(ta);
  ta.focus();
  ta.select();
  ta.setSelectionRange(0, ta.value.length);
  let ok = false;
  try { ok = document.execCommand('copy'); } catch { ok = false; }
  document.body.removeChild(ta);
  return ok;
}

async function copyText(text, label) {
  if (!text) return;
  let ok = false;
  try {
    if (navigator.clipboard && window.isSecureContext) {
      await navigator.clipboard.writeText(text);
      ok = true;
    }
  } catch {
    ok = false;
  }
  if (!ok) ok = fallbackCopy(text);
  copiedTip.value = ok ? `✓ ${label}已复制` : '复制失败，请展开链接后手动复制';
  if (copyTimer) clearTimeout(copyTimer);
  copyTimer = setTimeout(() => { copiedTip.value = ''; }, 2400);
}

function handleCopyUri() {
  if (qrData.value?.uri) copyText(qrData.value.uri, '节点链接');
}

function handleCopyRawJson() {
  if (qrData.value?.rawJsonText) copyText(qrData.value.rawJsonText, '原始 JSON');
}

function handleExportRawJson() {
  const d = qrData.value;
  if (!d?.rawJsonText) return;
  const host = props.bridge?.nodesHost;
  if (typeof host?.downloadNodeJson === 'function') {
    host.downloadNodeJson(d.rawJsonText, d.rawJsonFilename || d.name || 'node');
    return;
  }
  const blob = new Blob([d.rawJsonText], { type: 'application/json;charset=utf-8' });
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = `${String(d.rawJsonFilename || d.name || 'node').replace(/[\\/:*?"<>|]/g, '_')}.json`;
  a.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

const qrViewBox = computed(() => {
  const m = qrMatrix.value;
  if (!m) return '0 0 29 29';
  const q = 4; // Standard 4-module quiet zone for reliable scanning
  return `${-q} ${-q} ${m.size + q * 2} ${m.size + q * 2}`;
});
</script>

<template>
  <Teleport to="body">
    <div v-if="isOpen" class="fss-modal-portal" :data-fss-skin="skin">
      <div class="fss-qr-mask" @click.self="closeQrModal">
        <div
          ref="modalRef"
          class="fss-modal fss-qr-modal"
          :style="modalStyle"
          role="dialog"
          aria-modal="true"
          aria-label="节点分享二维码"
          tabindex="-1"
        >
          <!-- Header -->
          <header class="fss-modal-head">
            <div class="fss-qr-head-left">
              <strong class="fss-qr-title" :title="qrData?.name || '节点分享'">{{ qrData?.name || '节点分享' }}</strong>
              <span v-if="qrData?.typeLabel" class="fss-qr-proto" :class="protoToneClass(qrData.typeLabel)">
                {{ qrData.typeLabel }}
              </span>
              <span v-if="qrData?.id" class="fss-badge fss-badge--muted fss-mono" :title="`序号 ${displayIdx(qrData.id)} (内部 ID #${qrData.id})`">#{{ displayIdx(qrData.id) }}</span>
            </div>
            <button type="button" class="fss-icon-btn" aria-label="关闭" @click="closeQrModal">
              <FssIcon name="x" size="sm" />
            </button>
          </header>

          <!-- Body -->
          <div class="fss-qr-body">
            <div v-if="qrData?.serverSummary" class="fss-qr-meta fss-mono" :title="qrData.serverSummary">
              {{ qrData.serverSummary }}
            </div>

            <!-- Standard Scannable QR Stage -->
            <template v-if="qrData?.kind === 'uri'">
              <div v-if="qrMatrix" class="fss-qr-stage-wrap">
                <div class="fss-qr-style-bar" role="group" aria-label="二维码样式">
                  <button
                    type="button"
                    class="fss-qr-style-btn"
                    :class="{ 'is-active': qrStyle === 'white' }"
                    @click="setQrStyle('white')"
                  >
                    暗色白码
                  </button>
                  <button
                    type="button"
                    class="fss-qr-style-btn"
                    :class="{ 'is-active': qrStyle === 'classic' }"
                    @click="setQrStyle('classic')"
                  >
                    经典黑码
                  </button>
                </div>

                <div class="fss-qr-frame" :class="qrStyle === 'white' ? 'is-white-qr' : 'is-classic-qr'">
                  <svg
                    class="fss-qr-svg"
                    :viewBox="qrViewBox"
                    shape-rendering="crispEdges"
                    role="img"
                    :aria-label="`${qrData.name} 分享二维码`"
                  >
                    <rect
                      :x="-4"
                      :y="-4"
                      :width="qrMatrix.size + 8"
                      :height="qrMatrix.size + 8"
                      class="fss-qr-bg"
                    />
                    <path :d="qrMatrix.path" class="fss-qr-fg" />
                  </svg>
                </div>

                <div class="fss-qr-hint">
                  客户端扫码导入 · 如老旧扫码器无法识别白码，可一键切至经典黑码
                </div>
              </div>

              <div v-if="qrError" class="fss-qr-notice is-warn">
                <strong>二维码渲染受限</strong>
                <p>{{ qrError }}</p>
              </div>

              <!-- Collapsible URI Preview -->
              <div v-if="qrData.uri" class="fss-qr-uri-wrap">
                <button type="button" class="fss-qr-uri-toggle" @click="showUri = !showUri">
                  <span>{{ showUri ? '▾ 隐藏分享链接' : '▸ 查看分享链接' }}</span>
                  <span class="fss-qr-uri-len fss-mono">{{ qrData.uri.length }} 字符</span>
                </button>
                <textarea
                  v-if="showUri"
                  class="fss-textarea fss-qr-uri-ta"
                  readonly
                  rows="3"
                  :value="qrData.uri"
                  @focus="$event.target.select()"
                />
              </div>
            </template>

            <!-- Raw JSON Export Card (XDRIVE / Custom SOCKS5 / Custom TUIC) -->
            <div v-else-if="qrData?.kind === 'raw_json'" class="fss-qr-notice">
              <strong>{{ qrData.noticeTitle || '原始 JSON 分享' }}</strong>
              <p>{{ qrData.noticeDesc }}</p>
              <div class="fss-qr-notice-acts">
                <button type="button" class="fss-btn fss-btn--sm" @click="handleCopyRawJson">复制 JSON</button>
                <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="handleExportRawJson">导出原始 JSON</button>
              </div>
            </div>

            <!-- Chain / Migration / Incomplete Notice -->
            <div v-else-if="qrData" class="fss-qr-notice" :class="{ 'is-warn': qrData.kind === 'notice' }">
              <strong>{{ qrData.noticeTitle || '暂不支持二维码' }}</strong>
              <p class="fss-qr-pre">{{ qrData.noticeDesc }}</p>
            </div>

            <!-- Error Fallback -->
            <div v-else-if="qrError" class="fss-qr-notice is-warn">
              <strong>无法生成二维码</strong>
              <p>{{ qrError }}</p>
            </div>

            <div v-if="copiedTip" class="fss-qr-toast" role="status">{{ copiedTip }}</div>
          </div>

          <!-- Footer -->
          <footer class="fss-modal-foot fss-qr-foot">
            <button type="button" class="fss-btn fss-btn--sm" @click="closeQrModal">关闭</button>
            <button
              v-if="qrData?.kind === 'uri' && qrData?.uri"
              type="button"
              class="fss-btn fss-btn--primary fss-btn--sm"
              @click="handleCopyUri"
            >
              <FssIcon :name="copiedTip && copiedTip.includes('链接') ? 'check' : 'copy'" size="xs" />
              <span>{{ copiedTip && copiedTip.includes('链接') ? '已复制链接' : '复制节点链接' }}</span>
            </button>
          </footer>
        </div>
      </div>
    </div>
  </Teleport>
</template>

<style scoped>
.fss-qr-mask {
  position: fixed;
  inset: 0;
  z-index: 100025;
  background: var(--fss-mask);
  backdrop-filter: blur(4px);
  -webkit-backdrop-filter: blur(4px);
}

.fss-qr-modal {
  position: fixed;
  left: 50%;
  top: 50%;
  transform: translate(-50%, -50%);
  width: min(400px, calc(100vw - 24px));
  max-height: min(90vh, 720px);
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
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 10px 14px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}

.fss-qr-head-left {
  display: flex;
  align-items: center;
  gap: 7px;
  min-width: 0;
  flex: 1;
}

.fss-qr-title {
  font-size: 13.5px;
  font-weight: 700;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.fss-qr-proto {
  flex: none;
  padding: 1px 6px;
  border-radius: var(--fss-radius-sm);
  font-size: 10px;
  font-weight: 600;
  border: 1px solid var(--fss-border);
  background: rgba(255, 255, 255, 0.06);
  color: var(--fss-text-2);
}
.fss-qr-proto.is-vless { color: #7dd3fc; border-color: rgba(56, 189, 248, 0.38); background: rgba(56, 189, 248, 0.12); }
.fss-qr-proto.is-hy2 { color: #f472b6; border-color: rgba(244, 114, 182, 0.38); background: rgba(244, 114, 182, 0.12); }
.fss-qr-proto.is-trojan { color: #fbbf24; border-color: rgba(251, 191, 36, 0.38); background: rgba(251, 191, 36, 0.12); }
.fss-qr-proto.is-anytls { color: #a78bfa; border-color: rgba(167, 139, 250, 0.38); background: rgba(167, 139, 250, 0.12); }
.fss-qr-proto.is-mieru { color: #22d3ee; border-color: rgba(34, 211, 238, 0.38); background: rgba(34, 211, 238, 0.12); }
.fss-qr-proto.is-wireguard { color: #f87171; border-color: rgba(248, 113, 113, 0.42); background: rgba(248, 113, 113, 0.12); }
.fss-qr-proto.is-tuic { color: #34d399; border-color: rgba(52, 211, 153, 0.38); background: rgba(52, 211, 153, 0.12); }
.fss-qr-proto.is-chain { color: #fb923c; border-color: rgba(251, 146, 60, 0.42); background: rgba(251, 146, 60, 0.12); }
.fss-qr-proto.is-ss { color: #93c5fd; border-color: rgba(147, 197, 253, 0.34); background: rgba(147, 197, 253, 0.10); }
.fss-qr-proto.is-vmess { color: #c084fc; border-color: rgba(192, 132, 252, 0.34); background: rgba(192, 132, 252, 0.10); }

.fss-qr-body {
  padding: 14px;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 11px;
}

.fss-qr-meta {
  width: 100%;
  padding: 5px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-input-bg);
  color: var(--fss-text-2);
  font-size: 11px;
  text-align: center;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.fss-qr-stage-wrap {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 10px;
  width: 100%;
}

.fss-qr-style-bar {
  display: inline-flex;
  padding: 2px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-input-bg);
}

.fss-qr-style-btn {
  padding: 3px 10px;
  border: 1px solid transparent;
  border-radius: var(--fss-radius-sm);
  background: transparent;
  color: var(--fss-text-2);
  font: inherit;
  font-size: 11px;
  cursor: pointer;
  transition: background 0.14s ease, color 0.14s ease, border-color 0.14s ease;
}
.fss-qr-style-btn:hover { color: var(--fss-text); }
.fss-qr-style-btn.is-active {
  background: var(--fss-primary-bg);
  border-color: var(--fss-primary-border);
  color: var(--fss-primary-fg);
  font-weight: 600;
}

.fss-qr-frame {
  padding: 10px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border-strong);
  transition: background-color 0.16s ease, border-color 0.16s ease;
}

.fss-qr-frame.is-white-qr {
  background: var(--fss-qr-dark-bg, #0d1015);
  border-color: var(--fss-brand-border);
  box-shadow: inset 0 0 0 1px rgba(255, 255, 255, 0.05), 0 6px 20px rgba(0, 0, 0, 0.36);
}

.fss-qr-frame.is-classic-qr {
  background: #ffffff;
  border-color: rgba(255, 255, 255, 0.85);
  box-shadow: 0 6px 20px rgba(0, 0, 0, 0.32);
}

.fss-qr-svg {
  display: block;
  width: 224px;
  height: 224px;
}

.fss-qr-frame.is-white-qr .fss-qr-bg { fill: var(--fss-qr-dark-bg, #0d1015); }
.fss-qr-frame.is-white-qr .fss-qr-fg { fill: #f8fafc; }

.fss-qr-frame.is-classic-qr .fss-qr-bg { fill: #ffffff; }
.fss-qr-frame.is-classic-qr .fss-qr-fg { fill: #0f172a; }

.fss-qr-hint {
  font-size: 11px;
  color: var(--fss-text-3);
  text-align: center;
  line-height: 1.45;
}

.fss-qr-uri-wrap {
  width: 100%;
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  overflow: hidden;
}

.fss-qr-uri-toggle {
  width: 100%;
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 6px 9px;
  border: 0;
  background: transparent;
  color: var(--fss-text-2);
  font: inherit;
  font-size: 11px;
  cursor: pointer;
}
.fss-qr-uri-toggle:hover { color: var(--fss-text); }
.fss-qr-uri-len { color: var(--fss-text-3); font-size: 10.5px; }

.fss-qr-uri-ta {
  border: 0;
  border-top: 1px solid var(--fss-border);
  border-radius: 0;
  font-size: 10.5px;
  word-break: break-all;
}

.fss-qr-notice {
  width: 100%;
  padding: 12px 13px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  display: flex;
  flex-direction: column;
  gap: 6px;
}
.fss-qr-notice.is-warn {
  border-color: var(--fss-warn-border);
  background: var(--fss-warn-soft);
}
.fss-qr-notice strong { font-size: 12.5px; color: var(--fss-text); }
.fss-qr-notice p { margin: 0; font-size: 11.5px; color: var(--fss-text-2); line-height: 1.55; }
.fss-qr-pre { white-space: pre-line; }
.fss-qr-notice-acts {
  display: flex;
  gap: 8px;
  flex-wrap: wrap;
  margin-top: 4px;
}

.fss-qr-toast {
  width: 100%;
  padding: 5px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-direct-border);
  background: var(--fss-direct-soft);
  color: var(--fss-direct-text);
  font-size: 11.5px;
  text-align: center;
}

.fss-qr-foot {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: flex-end;
  gap: 8px;
  padding: 9px 14px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}
</style>
