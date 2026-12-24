<script setup>
import { computed, inject, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';
import {
  SMARTDNS_CUSTOM_LIMIT,
  SMARTDNS_GROUP_LIMIT,
  SMARTDNS_PROTO_LIST,
  SMARTDNS_PROTO_META,
  buildSmartDnsPayload,
  formatSmartDnsBatchLine,
  formatSmartDnsDisplayAddr,
  parseSmartDnsCustomLine,
} from '../shunt/pages-utils.js';

const props = defineProps({
  open: { type: Boolean, default: false },
  groupKey: { type: String, default: 'chn' }, // 'chn' | 'gfw'
  customPool: { type: Array, default: () => [] },
  selectedItems: { type: Array, default: () => [] },
});

const emit = defineEmits(['close', 'update-pools']);
const skin = inject('fssSkin', ref('ASUSWRT'));
const modalRef = ref(null);
useModalA11y(() => props.open, modalRef, () => emit('close'));

const tab = ref('form'); // form | batch
const proto = ref('doh');
const addr = ref('');
const hostIp = ref('');
const name = ref('');
const autoEnable = ref(true);
const editingId = ref('');
const batchText = ref('');
const batchAutoEnable = ref(true);
const errMsg = ref('');
const warnMsg = ref('');

const { modalStyle } = usePluginModalPosition(() => props.open, modalRef, {
  fallbackWidth: 740,
  matchViewportWidth: true,
  maxHeightRatio: 0.86,
  verticalAnchor: 'top',
});

const isChn = computed(() => props.groupKey !== 'gfw');
const protoMeta = computed(() => SMARTDNS_PROTO_META[proto.value] || SMARTDNS_PROTO_META.doh);
const selectedIdSet = computed(() => new Set((props.selectedItems || []).map((x) => x.id)));

watch(
  () => [props.open, props.groupKey],
  ([open]) => {
    if (!open) return;
    tab.value = 'form';
    proto.value = 'doh';
    addr.value = '';
    hostIp.value = '';
    name.value = '';
    editingId.value = '';
    autoEnable.value = true;
    batchAutoEnable.value = true;
    errMsg.value = '';
    warnMsg.value = '';
    batchText.value = (props.customPool || []).map((item) => formatSmartDnsBatchLine(item)).join('\n');
  },
  { immediate: true }
);

function switchTab(next) {
  tab.value = next;
  errMsg.value = '';
  warnMsg.value = '';
  if (next === 'batch') {
    batchText.value = (props.customPool || []).map((item) => formatSmartDnsBatchLine(item)).join('\n');
  }
}

function setProto(p) {
  proto.value = p;
  errMsg.value = '';
  warnMsg.value = '';
  if (!SMARTDNS_PROTO_META[p]?.needHostIp) hostIp.value = '';
}

function fillExample() {
  const pm = protoMeta.value;
  addr.value = isChn.value ? pm.exChn : pm.exGfw;
  hostIp.value = isChn.value ? pm.exHipChn : pm.exHipGfw;
  name.value = `${isChn.value ? '自定义国内 ' : '自定义海外 '}${pm.label}`;
  errMsg.value = '';
  warnMsg.value = '';
}

function startEdit(item) {
  tab.value = 'form';
  editingId.value = item.id;
  proto.value = item.proto;
  if (item.proto === 'udp' || item.proto === 'tcp') {
    const hpAddr = item.addr.includes(':') && item.port !== 53
      ? `[${item.addr}]:${item.port}`
      : `${item.addr}${item.port !== 53 ? `:${item.port}` : ''}`;
    addr.value = `${item.proto === 'tcp' ? 'tcp://' : ''}${hpAddr}`;
  } else if (item.proto === 'dot') {
    addr.value = `tls://${item.host}${item.port !== 853 ? `:${item.port}` : ''}`;
  } else {
    addr.value = item.url || '';
  }
  hostIp.value = item.host_ip || '';
  name.value = item.provider || '';
  errMsg.value = '';
  warnMsg.value = '';
}

function cancelEdit() {
  editingId.value = '';
  addr.value = '';
  hostIp.value = '';
  name.value = '';
  errMsg.value = '';
  warnMsg.value = '';
}

function submitSingle() {
  errMsg.value = '';
  warnMsg.value = '';
  const res = parseSmartDnsCustomLine(addr.value, proto.value, protoMeta.value.needHostIp ? hostIp.value : '', name.value, props.groupKey);
  if (!res.ok) {
    errMsg.value = res.err;
    return;
  }
  const item = res.item;
  const pool = (props.customPool || []).map((x) => ({ ...x }));
  let sel = (props.selectedItems || []).map((x) => ({ ...x }));

  if (editingId.value) {
    const idx = pool.findIndex((x) => x.id === editingId.value);
    if (idx >= 0) pool[idx] = item;
    else pool.unshift(item);
    sel = sel.map((x) => (x.id === editingId.value ? { ...item } : x));
    const nextPool = buildSmartDnsPayload(pool, SMARTDNS_CUSTOM_LIMIT).items;
    const nextSel = buildSmartDnsPayload(sel, SMARTDNS_GROUP_LIMIT).items;
    emit('update-pools', { groupKey: props.groupKey, customPool: nextPool, selectedItems: nextSel, note: '已更新自定义 DNS（点击页面底部「保存&应用」生效）' });
    cancelEdit();
    warnMsg.value = res.warn || '';
    return;
  }

  if (pool.length >= SMARTDNS_CUSTOM_LIMIT) {
    errMsg.value = `每组最多保存 ${SMARTDNS_CUSTOM_LIMIT} 条自定义 DNS`;
    return;
  }
  if (pool.some((x) => x.id === item.id)) {
    errMsg.value = '该自定义 DNS 已存在，可直接编辑或勾选启用';
    return;
  }
  pool.unshift(item);
  if (autoEnable.value && sel.length < SMARTDNS_GROUP_LIMIT) {
    sel.unshift({ ...item });
  }
  const nextPool = buildSmartDnsPayload(pool, SMARTDNS_CUSTOM_LIMIT).items;
  const nextSel = buildSmartDnsPayload(sel, SMARTDNS_GROUP_LIMIT).items;
  emit('update-pools', { groupKey: props.groupKey, customPool: nextPool, selectedItems: nextSel, note: '已添加自定义 DNS 并置顶显示' });
  addr.value = '';
  hostIp.value = '';
  name.value = '';
  warnMsg.value = res.warn || '';
}

function toggleSelectCustom(item) {
  const sel = (props.selectedItems || []).map((x) => ({ ...x }));
  const idx = sel.findIndex((x) => x.id === item.id);
  if (idx >= 0) {
    if (sel.length <= 1) {
      errMsg.value = '每组至少保留一个已启用的上游 DNS';
      return;
    }
    sel.splice(idx, 1);
  } else {
    if (sel.length >= SMARTDNS_GROUP_LIMIT) {
      errMsg.value = `每组最多启用 ${SMARTDNS_GROUP_LIMIT} 个上游 DNS`;
      return;
    }
    sel.unshift({ ...item });
  }
  errMsg.value = '';
  emit('update-pools', { groupKey: props.groupKey, customPool: props.customPool, selectedItems: sel });
}

function deleteCustom(item) {
  const pool = (props.customPool || []).filter((x) => x.id !== item.id);
  const sel = (props.selectedItems || []).filter((x) => x.id !== item.id);
  if (!sel.length) {
    errMsg.value = '无法删除当前唯一启用的上游 DNS，请先在列表启用其他服务器';
    return;
  }
  if (editingId.value === item.id) cancelEdit();
  errMsg.value = '';
  emit('update-pools', { groupKey: props.groupKey, customPool: pool, selectedItems: sel, note: '已删除自定义 DNS' });
}

function applyBatch() {
  errMsg.value = '';
  warnMsg.value = '';
  const lines = String(batchText.value || '').split(/\r?\n/);
  const parsed = [];
  const warns = [];
  for (let i = 0; i < lines.length; i++) {
    const ln = lines[i].trim();
    if (!ln || ln.startsWith('#')) continue;
    const res = parseSmartDnsCustomLine(ln, '', '', '', props.groupKey);
    if (!res.ok) {
      errMsg.value = `第 ${i + 1} 行格式有误：${res.err}`;
      return;
    }
    parsed.push(res.item);
    if (res.warn) warns.push(`第 ${i + 1} 行：${res.warn}`);
  }
  if (parsed.length > SMARTDNS_CUSTOM_LIMIT) {
    errMsg.value = `最多支持保存 ${SMARTDNS_CUSTOM_LIMIT} 条自定义 DNS（当前 ${parsed.length} 条）`;
    return;
  }
  const newPool = buildSmartDnsPayload(parsed, SMARTDNS_CUSTOM_LIMIT).items;
  const oldIds = new Set((props.customPool || []).map((x) => x.id));
  const keptSel = (props.selectedItems || []).filter((x) => !oldIds.has(x.id) && x.kind !== 'custom');
  const nextSel = keptSel.slice();
  if (batchAutoEnable.value) {
    for (let p = newPool.length - 1; p >= 0; p--) {
      if (nextSel.length < SMARTDNS_GROUP_LIMIT) nextSel.unshift({ ...newPool[p] });
    }
  }
  if (!nextSel.length) {
    errMsg.value = '不能清空全部正在使用的上游 DNS，请至少保留一个内置或自定义 DNS';
    return;
  }
  warnMsg.value = warns.slice(0, 2).join(' ');
  emit('update-pools', {
    groupKey: props.groupKey,
    customPool: newPool,
    selectedItems: buildSmartDnsPayload(nextSel, SMARTDNS_GROUP_LIMIT).items,
    note: `已保存 ${newPool.length} 条自定义 DNS`,
  });
}
</script>

<template>
  <Teleport to="body">
    <div v-if="open" class="fss-modal-portal" :data-fss-skin="skin">
      <div class="fss-modal-mask" @click.self="emit('close')">
        <div
          ref="modalRef"
          class="fss-modal fss-smrt-cus-modal"
          :style="modalStyle"
          role="dialog"
          aria-modal="true"
          :aria-label="isChn ? '自定义 SmartDNS 国内 chn 组上游' : '自定义 SmartDNS 海外 gfw 组上游'"
          tabindex="-1"
        >
          <header class="fss-modal-head">
            <div class="fss-head-row">
              <FssIcon name="server" size="md" />
              <strong>{{ isChn ? '自定义 SmartDNS 国内 chn 组上游' : '自定义 SmartDNS 海外 gfw 组上游' }}</strong>
              <span class="fss-badge fss-badge--muted">{{ customPool.length }} / {{ SMARTDNS_CUSTOM_LIMIT }}</span>
            </div>
            <button type="button" class="fss-icon-btn" aria-label="关闭" @click="emit('close')">
              <FssIcon name="x" size="sm" />
            </button>
          </header>

          <div class="fss-tabs-bar">
            <button type="button" class="fss-tab-btn" :class="{ 'is-active': tab === 'form' }" @click="switchTab('form')">
              {{ editingId ? '编辑自定义 DNS' : '单条添加与管理' }}
            </button>
            <button type="button" class="fss-tab-btn" :class="{ 'is-active': tab === 'batch' }" @click="switchTab('batch')">
              批量文本编辑
            </button>
          </div>

          <div class="fss-cus-body">
            <div v-if="errMsg" class="fss-msg is-err">{{ errMsg }}</div>
            <div v-if="warnMsg" class="fss-msg is-warn">{{ warnMsg }}</div>

            <template v-if="tab === 'form'">
              <div class="fss-proto-row">
                <button
                  v-for="p in SMARTDNS_PROTO_LIST"
                  :key="p"
                  type="button"
                  class="fss-proto-pill"
                  :class="{ 'is-active': proto === p }"
                  @click="setProto(p)"
                >
                  {{ SMARTDNS_PROTO_META[p].label }}
                </button>
                <button type="button" class="fss-form-btn fss-form-btn--sm" style="margin-left: auto;" @click="fillExample">
                  <FssIcon name="sparkles" size="xs" /><span>填入示例</span>
                </button>
              </div>

              <div class="fss-kv-band">
                <span class="fss-kv-band-left">{{ editingId ? '编辑自定义上游' : '添加自定义上游' }}</span>
              </div>

              <div class="fss-kv-row">
                <div class="fss-kv-key">服务器地址</div>
                <div class="fss-kv-val">
                  <div class="fss-kv-ctrl">
                    <input
                      v-model="addr"
                      type="text"
                      class="fss-input fss-mono fss-ctrl-full"
                      :placeholder="isChn ? protoMeta.phChn : protoMeta.phGfw"
                      autocomplete="off"
                      data-1p-ignore="true"
                      data-lpignore="true"
                      data-bwignore="true"
                    />
                  </div>
                </div>
              </div>

              <div v-if="protoMeta.needHostIp" class="fss-kv-row">
                <div class="fss-kv-key">Bootstrap IP (-host-ip)</div>
                <div class="fss-kv-val">
                  <div class="fss-kv-ctrl">
                    <input
                      v-model="hostIp"
                      type="text"
                      class="fss-input fss-mono fss-ctrl-full"
                      :placeholder="isChn ? '推荐填写，例如 223.5.5.5' : '推荐填写，例如 8.8.8.8'"
                      autocomplete="off"
                      data-1p-ignore="true"
                      data-lpignore="true"
                      data-bwignore="true"
                    />
                  </div>
                </div>
              </div>

              <div class="fss-kv-row">
                <div class="fss-kv-key">备注名称（选填）</div>
                <div class="fss-kv-val">
                  <div class="fss-kv-ctrl">
                    <input
                      v-model="name"
                      type="text"
                      class="fss-input fss-ctrl-full"
                      placeholder="例如：自建 AdGuard / 阿里 DoH"
                      autocomplete="off"
                      data-1p-ignore="true"
                      data-lpignore="true"
                      data-bwignore="true"
                    />
                  </div>
                </div>
              </div>

              <div class="fss-kv-row">
                <div class="fss-kv-key">{{ editingId ? '保存编辑' : '启用与添加' }}</div>
                <div class="fss-kv-val">
                  <div class="fss-cus-submit-row">
                    <label v-if="!editingId" class="fss-chk-inline">
                      <input v-model="autoEnable" type="checkbox" />
                      <span>添加后自动启用并加入当前分组</span>
                    </label>
                    <div class="fss-submit-btns">
                      <button v-if="editingId" type="button" class="fss-btn fss-btn--xs" @click="cancelEdit">取消编辑</button>
                      <button type="button" class="fss-btn fss-btn--primary fss-btn--xs" @click="submitSingle">
                        <FssIcon :name="editingId ? 'check' : 'plus'" size="xs" />
                        <span>{{ editingId ? '保存修改' : '添加到自定义库' }}</span>
                      </button>
                    </div>
                  </div>
                </div>
              </div>

              <!-- Existing custom list -->
              <div class="fss-kv-band">
                <span class="fss-kv-band-left">已保存的自定义上游</span>
                <span class="fss-kv-band-right">
                  <span class="fss-badge fss-badge--muted">{{ customPool.length }} / {{ SMARTDNS_CUSTOM_LIMIT }}</span>
                </span>
              </div>
              <div v-if="!customPool.length" class="fss-cus-empty">暂无自定义 DNS，可在上方添加 DoH / DoT / DoQ / H3 / UDP / TCP 服务器。</div>
              <div v-else class="fss-cus-items">
                <div v-for="item in customPool" :key="item.id" class="fss-cus-item" :class="{ 'is-editing': editingId === item.id }">
                  <label class="fss-cus-item-main">
                    <input type="checkbox" :checked="selectedIdSet.has(item.id)" @change="toggleSelectCustom(item)" />
                    <span class="fss-badge fss-badge--proxy">{{ SMARTDNS_PROTO_META[item.proto]?.label || item.proto }}</span>
                    <div class="fss-cus-item-info">
                      <strong>{{ item.provider || item.id }}</strong>
                      <span class="fss-mono">{{ formatSmartDnsDisplayAddr(item) }}</span>
                    </div>
                  </label>
                  <div class="fss-cus-item-ops">
                    <button type="button" class="fss-icon-btn" title="编辑" @click="startEdit(item)"><FssIcon name="edit" size="xs" /></button>
                    <button type="button" class="fss-icon-btn fss-icon-btn--danger" title="删除" @click="deleteCustom(item)"><FssIcon name="trash" size="xs" /></button>
                  </div>
                </div>
              </div>
            </template>

            <template v-else>
              <div class="fss-kv-band">
                <span class="fss-kv-band-left">批量编辑 SmartDNS 自定义上游指令</span>
              </div>
              <div class="fss-kv-block">
                <div class="fss-batch-tip">
                  每行一条，支持直接粘贴 SmartDNS 指令或地址，支持 <code>-host-ip</code> 与 <code># 备注</code>：
                  如 <code>https://dns.alidns.com/dns-query -host-ip 223.5.5.5 # 阿里 DoH</code>
                </div>
                <textarea
                  v-model="batchText"
                  class="fss-textarea fss-mono"
                  rows="11"
                  spellcheck="false"
                  autocomplete="off"
                  data-1p-ignore="true"
                  data-lpignore="true"
                  data-bwignore="true"
                  placeholder="# 示例：&#10;https://dns.alidns.com/dns-query -host-ip 223.5.5.5 # 阿里 DoH&#10;tls://dot.pub:853 -host-ip 1.12.12.21 # DNSPod DoT"
                />
                <div class="fss-cus-submit-row">
                  <label class="fss-chk-inline">
                    <input v-model="batchAutoEnable" type="checkbox" />
                    <span>保存后自动启用全部自定义项（不超过 12 个上限）</span>
                  </label>
                  <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="applyBatch">
                    <FssIcon name="check" size="xs" /><span>保存批量配置</span>
                  </button>
                </div>
              </div>
            </template>
          </div>

          <footer class="fss-modal-foot">
            <span class="fss-foot-tip">自定义库修改后实时入库；最终需点页面「保存&amp;应用」生效</span>
            <button type="button" class="fss-btn fss-btn--sm" @click="emit('close')">完成关闭</button>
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
  z-index: 100025;
  background: var(--fss-mask);
  backdrop-filter: blur(4px);
}
.fss-smrt-cus-modal {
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
  padding: 11px 14px;
  border-bottom: 1px solid var(--fss-border);
}
.fss-head-row {
  display: flex;
  align-items: center;
  gap: 8px;
  font-size: 13.5px;
}
.fss-tabs-bar {
  display: flex;
  gap: 6px;
  padding: 8px 14px;
  background: var(--fss-surface);
  border-bottom: 1px solid var(--fss-border);
}
.fss-tab-btn {
  height: 27px;
  padding: 0 12px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: transparent;
  color: var(--fss-text-2);
  font-size: 12px;
  cursor: pointer;
}
.fss-tab-btn.is-active {
  background: var(--fss-brand-soft);
  border-color: var(--fss-brand-border);
  color: var(--fss-brand-text);
  font-weight: 600;
}
.fss-cus-body {
  flex: 1 1 auto;
  overflow-y: auto;
  padding: 0;
  display: flex;
  flex-direction: column;
  gap: 0;
}
.fss-msg {
  margin: 10px 14px 0;
  padding: 8px 10px;
  border-radius: var(--fss-radius-sm);
  font-size: 12px;
}
.fss-msg.is-err { background: var(--fss-block-soft); border: 1px solid var(--fss-block-border); color: var(--fss-block-text); }
.fss-msg.is-warn { background: var(--fss-warn-soft); border: 1px solid var(--fss-warn-border); color: var(--fss-warn-text); }

.fss-proto-row {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
  padding: 9px 14px;
  background: var(--fss-surface);
}
.fss-proto-pill {
  height: 25px;
  padding: 0 10px;
  border-radius: var(--fss-radius-pill);
  border: 1px solid var(--fss-border);
  background: var(--fss-btn-bg);
  color: var(--fss-text-2);
  font-size: 11.5px;
  font-weight: 600;
  cursor: pointer;
}
.fss-proto-pill.is-active {
  background: var(--fss-brand-soft);
  border-color: var(--fss-brand-border);
  color: var(--fss-brand-text);
}
.fss-cus-submit-row {
  width: 100%;
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 8px;
}
.fss-chk-inline {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 12px;
  color: var(--fss-text-2);
  cursor: pointer;
}
.fss-submit-btns { display: flex; gap: 6px; margin-left: auto; }

.fss-cus-empty {
  padding: 18px 14px;
  text-align: center;
  font-size: 12px;
  color: var(--fss-text-3);
}
.fss-cus-items {
  max-height: 220px;
  overflow-y: auto;
}
.fss-cus-item {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 7px 12px;
  border-bottom: 1px solid var(--fss-border);
}
.fss-cus-item:last-child { border-bottom: none; }
.fss-cus-item.is-editing { background: var(--fss-brand-soft); }
.fss-cus-item-main {
  display: flex;
  align-items: center;
  gap: 8px;
  min-width: 0;
  flex: 1;
  cursor: pointer;
}
.fss-cus-item-info {
  display: flex;
  flex-direction: column;
  min-width: 0;
}
.fss-cus-item-info strong {
  font-size: 12px;
  color: var(--fss-text);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.fss-cus-item-info span {
  font-size: 11px;
  color: var(--fss-text-3);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.fss-cus-item-ops {
  display: flex;
  gap: 4px;
  flex: none;
}
.fss-batch-tip {
  font-size: 11.5px;
  color: var(--fss-text-2);
  padding: 7px 10px;
  background: var(--fss-surface);
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
}
.fss-modal-foot {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 10px 14px;
  border-top: 1px solid var(--fss-border);
}
.fss-foot-tip { font-size: 11.5px; color: var(--fss-text-3); }
</style>
