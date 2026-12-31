<script setup>
import { reactive, ref, watch, computed } from 'vue';
import FssIcon from './FssIcon.vue';
import HintLabel from './HintLabel.vue';
import { uiState, fssUi } from '../runtime/ui-state.js';
import {
  shellState,
  save_latency_sett,
  get_local_nodes_for_cn_picker,
  save_cn_nodes,
  LATENCY_FOREIGN_URLS,
  LATENCY_CHINA_URLS,
} from '../runtime/host.js';
import { resolveCnNodeIds } from '../runtime/cn-nodes.js';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';

const props = defineProps({
  skin: { type: String, default: 'ASUSWRT' },
  bridge: { type: Object, default: null },
});

const modalRef = ref(null);
const cnModalRef = ref(null);
const saving = ref(false);
const cnPickerOpen = ref(false);
const cnSaving = ref(false);
const cnSearch = ref('');
const cnLocalNodes = ref([]);
const cnDraftIds = ref(new Set());
const draft = reactive({
  furl: LATENCY_FOREIGN_URLS[0],
  curl: LATENCY_CHINA_URLS[0],
  cruOpts: '0',
  cruTime: '15',
  webTime: '30',
});

const open = computed(() => uiState.latencySettings.open);
const statusFurl = computed(() => String(shellState.statusMonitor?.furl || LATENCY_FOREIGN_URLS[0]));
const furlMismatch = computed(() => Boolean(draft.furl && statusFurl.value && draft.furl !== statusFurl.value));

function loadLocalNodes() {
  const fromHost = get_local_nodes_for_cn_picker();
  if (fromHost.length) return fromHost;
  const snap = props.bridge?.nodesHost?.getSnapshot?.();
  if (!snap || !Array.isArray(snap.sections)) return [];
  const out = [];
  let idx = 0;
  for (const sec of snap.sections) {
    for (const n of sec.nodes || []) {
      idx++;
      if (sec.isSubscribe) continue;
      out.push({
        id: String(n.id || ''),
        displayIdx: idx,
        name: String(n.name || `节点 #${n.id}`),
        type: Number(n.type),
        typeLabel: String(n.typeLabel || ''),
        protoClass: String(n.protoClass || ''),
        server: String(n.server || ''),
        port: String(n.port || ''),
        chainSummary: String(n.chainSummary || ''),
        isPureSocks: Boolean(n.isPureSocks),
        identity: String(n.identity || ''),
        isSubscribe: false,
      });
    }
  }
  return out;
}

const markedCnIdSet = computed(() => {
  void shellState.revisionTick;
  const raw = String(shellState.latencySettings.cnNodes || '');
  if (!raw) return new Set();
  return resolveCnNodeIds(raw, cnLocalNodes.value.length ? cnLocalNodes.value : loadLocalNodes());
});

const markedCnCount = computed(() => markedCnIdSet.value.size);

const filteredCnLocalNodes = computed(() => {
  const q = cnSearch.value.trim().toLowerCase();
  if (!q) return cnLocalNodes.value;
  return cnLocalNodes.value.filter((n) => {
    const hay = `${n.name} ${n.server} ${n.port} ${n.typeLabel} ${n.chainSummary} #${n.displayIdx} #${n.id}`.toLowerCase();
    return hay.includes(q);
  });
});

useModalA11y(() => open.value && !cnPickerOpen.value, modalRef, handleClose);
useModalA11y(() => cnPickerOpen.value, cnModalRef, closeCnPicker);

const { modalStyle } = usePluginModalPosition(() => open.value, modalRef, {
  fallbackWidth: 740,
  matchViewportWidth: true,
  maxHeightRatio: 0.88,
  watchSources: [() => draft.cruOpts, () => furlMismatch.value, () => markedCnCount.value],
});

const { modalStyle: cnModalStyle } = usePluginModalPosition(() => cnPickerOpen.value, cnModalRef, {
  fallbackWidth: 640,
  matchViewportWidth: false,
  maxHeightRatio: 0.82,
  watchSources: [() => cnSearch.value, () => cnLocalNodes.value.length],
});

function nodeHasValidIdentity(n) {
  return /^[0-9a-fA-F]{4,32}_[0-9a-fA-F]{4,32}$/.test(String(n?.identity || ''));
}

function openCnPicker() {
  cnLocalNodes.value = loadLocalNodes();
  cnSearch.value = '';
  const resolved = resolveCnNodeIds(shellState.latencySettings.cnNodes || '', cnLocalNodes.value);
  cnDraftIds.value = new Set(resolved);
  cnPickerOpen.value = true;
}

function closeCnPicker() {
  if (cnSaving.value) return;
  cnPickerOpen.value = false;
}

function toggleCnPick(node) {
  if (!node || cnSaving.value || !nodeHasValidIdentity(node)) return;
  const id = String(node.id || '');
  const next = new Set(cnDraftIds.value);
  if (next.has(id)) next.delete(id);
  else next.add(id);
  cnDraftIds.value = next;
}

function clearCnDraft() {
  if (cnSaving.value) return;
  cnDraftIds.value = new Set();
}

async function handleSaveCnPicker() {
  if (cnSaving.value) return;
  cnSaving.value = true;
  try {
    const res = await save_cn_nodes(cnDraftIds.value, cnLocalNodes.value);
    if (!res?.ok) {
      fssUi.msg(res?.message || '保存国内节点标记失败，请重试', { tone: 'danger' });
      return;
    }
    cnPickerOpen.value = false;
    if (!res.unchanged) {
      fssUi.msg(
        res.count > 0
          ? `已标记 ${res.count} 个本地国内节点（测速与热重载探活改用国内网址）`
          : '已清空国内节点标记',
        { tone: 'success' }
      );
    }
  } finally {
    cnSaving.value = false;
  }
}

const foreignOptions = computed(() => {
  const list = LATENCY_FOREIGN_URLS.slice();
  if (draft.furl && !list.includes(draft.furl)) list.unshift(draft.furl);
  return list;
});

const chinaOptions = computed(() => {
  const list = LATENCY_CHINA_URLS.slice();
  if (draft.curl && !list.includes(draft.curl)) list.unshift(draft.curl);
  return list;
});

watch(open, (val) => {
  if (!val) {
    cnPickerOpen.value = false;
    return;
  }
  draft.furl = shellState.latencySettings.furl || LATENCY_FOREIGN_URLS[0];
  draft.curl = shellState.latencySettings.curl || LATENCY_CHINA_URLS[0];
  draft.cruOpts = String(shellState.latencySettings.cruOpts || '0');
  draft.cruTime = String(shellState.latencySettings.cruTime || '15');
  draft.webTime = String(shellState.latencySettings.webTime || '30');
  cnLocalNodes.value = loadLocalNodes();
});

async function handleSave() {
  if (saving.value) return;
  saving.value = true;
  try {
    const res = await save_latency_sett({ ...draft });
    if (!res?.ok) {
      fssUi.msg(res?.message || '保存失败，请重试', { tone: 'danger' });
    }
  } finally {
    saving.value = false;
  }
}

function handleClose() {
  if (saving.value || cnSaving.value) return;
  cnPickerOpen.value = false;
  fssUi.closeLatencySettings();
}
</script>

<template>
  <Teleport to="body">
    <div v-if="open" class="fss-modal-portal" :data-fss-skin="skin">
      <div class="fss-lat-mask" @click.self="handleClose">
        <div
          ref="modalRef"
          class="fss-modal fss-lat-modal"
          :style="modalStyle"
          role="dialog"
          aria-modal="true"
          aria-label="节点延迟测试设置"
          tabindex="-1"
        >
          <header class="fss-modal-head">
            <div class="fss-head-row">
              <FssIcon name="speed" size="md" />
              <strong>节点延迟测试设置</strong>
            </div>
            <button type="button" class="fss-icon-btn" :disabled="saving" aria-label="关闭" @click="handleClose">
              <FssIcon name="x" size="sm" />
            </button>
          </header>

          <div class="fss-lat-body">
            <!-- Band 1: Probe Endpoints -->
            <div class="fss-kv-band">
              <span class="fss-kv-band-left">测速目标地址</span>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">
                <HintLabel text="国外测速网址" hint-key="latency_furl" />
              </div>
              <div class="fss-kv-val fss-lat-val-col">
                <select v-model="draft.furl" class="fss-select fss-ctrl-full" aria-label="国外测速网址">
                  <option v-for="u in foreignOptions" :key="u" :value="u">{{ u }}</option>
                </select>
                <div v-if="furlMismatch" class="fss-lat-warn">
                  <FssIcon name="warn" size="xs" />
                  <span>当前国外测速网址与「主节点状态检测」中的国外检测网址（<code>{{ statusFurl }}</code>）不一致，可能导致节点测速与顶部状态栏延迟存在较大偏差。</span>
                </div>
              </div>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">
                <HintLabel text="国内测速网址" hint-key="latency_curl" />
              </div>
              <div class="fss-kv-val">
                <select v-model="draft.curl" class="fss-select fss-ctrl-full" aria-label="国内测速网址">
                  <option v-for="u in chinaOptions" :key="u" :value="u">{{ u }}</option>
                </select>
              </div>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">
                <span>国内落地节点</span>
              </div>
              <div class="fss-kv-val fss-lat-cn-row">
                <span class="fss-lat-cn-summary" :class="{ 'is-active': markedCnCount > 0 }">
                  {{ markedCnCount > 0 ? `已标记 ${markedCnCount} 个本地节点` : '未标记（默认全部走国外网址）' }}
                </span>
                <button
                  type="button"
                  class="fss-btn fss-btn--sm"
                  :disabled="saving"
                  @click="openCnPicker"
                >标记国内节点</button>
              </div>
            </div>

            <!-- Band 2: Schedule & Auto Refresh -->
            <div class="fss-kv-band">
              <span class="fss-kv-band-left">定时测速与自动刷新</span>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">
                <HintLabel text="定时测试节点延迟" hint-key="latency_auto" />
              </div>
              <div class="fss-kv-val">
                <div class="fss-lat-pair" :class="{ 'is-split': draft.cruOpts === '1' }">
                  <select v-model="draft.cruOpts" class="fss-select fss-ctrl-full" aria-label="定时测试节点延迟">
                    <option value="0">关闭定时测试</option>
                    <option value="1">定时测试 Web 延迟</option>
                  </select>
                  <select v-if="draft.cruOpts === '1'" v-model="draft.cruTime" class="fss-select fss-ctrl-full" aria-label="定时测试间隔">
                    <option value="15">每隔 15 分钟</option>
                    <option value="20">每隔 20 分钟</option>
                    <option value="30">每隔 30 分钟</option>
                    <option value="60">每隔 60 分钟</option>
                  </select>
                </div>
              </div>
            </div>

            <div v-if="draft.cruOpts !== '1'" class="fss-kv-row">
              <div class="fss-kv-key">
                <HintLabel text="测速结果自动刷新" hint-key="latency_auto" />
              </div>
              <div class="fss-kv-val">
                <select v-model="draft.webTime" class="fss-select fss-ctrl-full" aria-label="测速结果自动刷新">
                  <option value="0">关闭自动刷新</option>
                  <option value="15">15 分钟</option>
                  <option value="20">20 分钟</option>
                  <option value="30">30 分钟</option>
                  <option value="60">60 分钟</option>
                </select>
              </div>
            </div>

            <div class="fss-lat-note-wrap">
              <div class="fss-lat-note">
                <FssIcon name="info" size="xs" />
                <span>此处设置仅用于节点列表批量/单节点测速；顶部状态栏「主节点状态检测」已独立配置，建议两处使用相同的国外 204 网址以保持延迟观感一致。</span>
              </div>
            </div>
          </div>

          <footer class="fss-modal-foot">
            <button type="button" class="fss-btn fss-btn--sm" :disabled="saving" @click="handleClose">取消</button>
            <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" :disabled="saving" @click="handleSave">
              {{ saving ? '保存中…' : '保存设置' }}
            </button>
          </footer>
        </div>
      </div>

      <!-- Secondary Modal: Local Domestic (CN) Node Tag Picker -->
      <div v-if="cnPickerOpen" class="fss-lat-cn-mask" @click.self="closeCnPicker">
        <div
          ref="cnModalRef"
          class="fss-modal fss-lat-cn-modal"
          :style="cnModalStyle"
          role="dialog"
          aria-modal="true"
          aria-label="标记国内落地节点"
          tabindex="-1"
        >
          <header class="fss-modal-head">
            <div class="fss-head-row">
              <FssIcon name="globe" size="md" />
              <strong>标记国内落地节点</strong>
              <span v-if="cnDraftIds.size > 0" class="fss-lat-cn-count">{{ cnDraftIds.size }}</span>
            </div>
            <button type="button" class="fss-icon-btn" :disabled="cnSaving" aria-label="关闭" @click="closeCnPicker">
              <FssIcon name="x" size="sm" />
            </button>
          </header>

          <div class="fss-lat-cn-body">
            <div class="fss-lat-cn-desc">
              <FssIcon name="info" size="xs" />
              <span>仅支持标记<strong>本地/手动添加的节点</strong>（不支持机场订阅节点）。已标记节点在延迟测速与高级分流热重载探活时将改用「国内测速网址」（纯 SOCKS5 节点标记后也支持直连测速），且不会被故障转移自动选为海外主节点。</span>
            </div>

            <div v-if="cnLocalNodes.length > 5" class="fss-lat-cn-search">
              <input
                v-model="cnSearch"
                type="text"
                class="fss-input fss-ctrl-full"
                placeholder="搜索本地节点名称、地址或协议..."
                autocomplete="off"
              />
            </div>

            <div v-if="!cnLocalNodes.length" class="fss-lat-cn-empty">
              当前暂无本地节点。仅手动或离线添加的本地节点可标记为国内节点，机场订阅节点不支持此标记。
            </div>
            <div v-else-if="!filteredCnLocalNodes.length" class="fss-lat-cn-empty">
              未找到匹配的本地节点。
            </div>
            <div v-else class="fss-lat-cn-list" role="listbox" aria-multiselectable="true">
              <label
                v-for="node in filteredCnLocalNodes"
                :key="node.id"
                class="fss-lat-cn-item"
                :class="{
                  'is-picked': cnDraftIds.has(node.id),
                  'is-disabled': !nodeHasValidIdentity(node),
                }"
                :title="!nodeHasValidIdentity(node) ? '该节点尚未生成完整节点身份，请先重新保存一次节点后再标记' : ''"
              >
                <input
                  type="checkbox"
                  :checked="cnDraftIds.has(node.id)"
                  :disabled="cnSaving || !nodeHasValidIdentity(node)"
                  @change="toggleCnPick(node)"
                />
                <span class="fss-lat-cn-idx fss-mono">#{{ node.displayIdx }}</span>
                <span class="fss-lat-cn-main">
                  <span class="fss-lat-cn-name">{{ node.name }}</span>
                  <span class="fss-lat-cn-addr fss-mono">{{ node.chainSummary || (node.server ? `${node.server}${node.port ? ':' + node.port : ''}` : '-') }}</span>
                </span>
                <span v-if="node.typeLabel" class="fss-lat-cn-proto">{{ node.typeLabel }}</span>
              </label>
            </div>
          </div>

          <footer class="fss-modal-foot fss-lat-cn-foot">
            <button
              v-if="cnDraftIds.size > 0"
              type="button"
              class="fss-btn fss-btn--sm fss-lat-cn-clear"
              :disabled="cnSaving"
              @click="clearCnDraft"
            >清空标记</button>
            <div class="fss-lat-cn-foot-right">
              <button type="button" class="fss-btn fss-btn--sm" :disabled="cnSaving" @click="closeCnPicker">取消</button>
              <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" :disabled="cnSaving" @click="handleSaveCnPicker">
                {{ cnSaving ? '保存中…' : '保存标记' }}
              </button>
            </div>
          </footer>
        </div>
      </div>
    </div>
  </Teleport>
</template>

<style scoped>
.fss-lat-mask {
  position: fixed;
  inset: 0;
  z-index: 100028;
  background: var(--fss-mask);
  backdrop-filter: blur(4px);
  -webkit-backdrop-filter: blur(4px);
}

.fss-lat-modal {
  position: fixed;
  left: 50%;
  top: 50%;
  transform: translate(-50%, -50%);
  width: min(740px, calc(100vw - 24px));
  max-height: min(88vh, calc(100vh - 24px));
  display: flex;
  flex-direction: column;
  overflow: hidden;
  outline: none;
}

.fss-modal-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 10px 14px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  flex: none;
}

.fss-head-row {
  display: flex;
  align-items: center;
  gap: 8px;
  font-size: 13.5px;
  color: var(--fss-text);
}

.fss-lat-body {
  flex: 1 1 auto;
  overflow-y: auto;
  padding: 0;
  display: flex;
  flex-direction: column;
  gap: 0;
}

.fss-lat-modal .fss-ctrl-full {
  field-sizing: fixed;
  width: 100%;
  min-width: 0;
  max-width: 100%;
}

.fss-lat-val-col {
  display: flex;
  flex-direction: column;
  align-items: stretch;
  gap: 6px;
}

.fss-lat-warn {
  display: flex;
  align-items: flex-start;
  gap: 6px;
  padding: 7px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-warn-border);
  background: var(--fss-warn-soft);
  color: var(--fss-warn-text);
  font-size: 11.5px;
  line-height: 1.5;
}

.fss-lat-warn code {
  font-family: var(--fss-mono);
  font-size: 11px;
  word-break: break-all;
}

.fss-lat-pair {
  display: grid;
  grid-template-columns: minmax(0, 1fr);
  gap: 8px;
  width: 100%;
}

.fss-lat-pair.is-split {
  grid-template-columns: repeat(2, minmax(0, 1fr));
}

.fss-lat-note-wrap {
  padding: 10px 14px 12px;
  border-top: 1px solid var(--fss-kv-hline);
}

.fss-lat-note {
  display: flex;
  align-items: center;
  gap: 7px;
  padding: 8px 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-text-2);
  font-size: 12px;
  line-height: 1.45;
}

.fss-modal-foot {
  display: flex;
  align-items: center;
  justify-content: flex-end;
  gap: 8px;
  padding: 10px 14px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  flex: none;
}

@media (max-width: 580px) {
  .fss-lat-pair.is-split {
    grid-template-columns: minmax(0, 1fr);
  }
}

.fss-lat-cn-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  flex-wrap: wrap;
}

.fss-lat-cn-summary {
  font-size: 12px;
  color: var(--fss-text-3);
}

.fss-lat-cn-summary.is-active {
  color: var(--fss-direct-text);
  font-weight: 600;
}

.fss-lat-cn-mask {
  position: fixed;
  inset: 0;
  z-index: 100032;
  background: var(--fss-mask);
  backdrop-filter: blur(4px);
  -webkit-backdrop-filter: blur(4px);
}

.fss-lat-cn-modal {
  position: fixed;
  left: 50%;
  top: 50%;
  transform: translate(-50%, -50%);
  width: min(640px, calc(100vw - 24px));
  max-height: min(82vh, calc(100vh - 24px));
  display: flex;
  flex-direction: column;
  overflow: hidden;
  outline: none;
}

.fss-lat-cn-count {
  padding: 0 6px;
  border-radius: 999px;
  font-size: 11px;
  font-weight: 700;
  line-height: 1.5;
  background: var(--fss-direct-soft);
  color: var(--fss-direct-text);
  border: 1px solid var(--fss-direct-border);
}

.fss-lat-cn-body {
  flex: 1 1 auto;
  overflow-y: auto;
  padding: 12px 14px;
  display: flex;
  flex-direction: column;
  gap: 10px;
}

.fss-lat-cn-desc {
  display: flex;
  align-items: flex-start;
  gap: 7px;
  padding: 8px 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-direct-border);
  background: var(--fss-direct-soft);
  color: var(--fss-text-2);
  font-size: 12px;
  line-height: 1.5;
}

.fss-lat-cn-search .fss-ctrl-full {
  width: 100%;
  min-width: 0;
  max-width: 100%;
}

.fss-lat-cn-empty {
  padding: 26px 14px;
  text-align: center;
  color: var(--fss-text-3);
  font-size: 12.5px;
  border: 1px dashed var(--fss-border);
  border-radius: var(--fss-radius-sm);
}

.fss-lat-cn-list {
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.fss-lat-cn-item {
  display: flex;
  align-items: center;
  gap: 9px;
  padding: 8px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  cursor: pointer;
  transition: border-color 0.14s ease, background-color 0.14s ease;
}

.fss-lat-cn-item:hover:not(.is-disabled) {
  border-color: var(--fss-brand-border);
}

.fss-lat-cn-item.is-picked {
  border-color: var(--fss-direct-border);
  background: var(--fss-direct-soft);
}

.fss-lat-cn-item.is-disabled {
  opacity: 0.55;
  cursor: not-allowed;
}

.fss-lat-cn-idx {
  font-size: 11px;
  color: var(--fss-text-3);
  min-width: 26px;
  flex: none;
}

.fss-lat-cn-main {
  flex: 1 1 auto;
  min-width: 0;
  display: flex;
  flex-direction: column;
  gap: 2px;
}

.fss-lat-cn-name {
  font-size: 12.5px;
  font-weight: 600;
  color: var(--fss-text);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.fss-lat-cn-addr {
  font-size: 11px;
  color: var(--fss-text-3);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.fss-lat-cn-proto {
  flex: none;
  padding: 1px 6px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-1);
  color: var(--fss-text-2);
  font-size: 11px;
}

.fss-lat-cn-foot {
  justify-content: space-between;
}

.fss-lat-cn-foot-right {
  margin-left: auto;
  display: flex;
  align-items: center;
  gap: 8px;
}
</style>
