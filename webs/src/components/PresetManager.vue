<script setup>
import { computed, ref } from 'vue';
import FssIcon from './FssIcon.vue';
import { uid, validateCustomDomainLines, validateCustomIpLines } from '../shunt/schema.js';
import { parseClashRuleSnippet } from '../shunt/clash-import.js';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';

const props = defineProps({ bridge: Object, rev: Number, presets: Array, saved: Object, running: Object });
const emit = defineEmits(['close', 'updated']);
const panel = ref(null);
const busy = ref(false);
const error = ref('');
const current = ref('');
const confirmDelete = ref(false);
const label = ref('');
const description = ref('');
const policy = ref('proxy');
const names = ref('');
const nets = ref('');
const showClashBox = ref(false);
const clashRaw = ref('');
const clashMode = ref('append');
const clashSummary = ref('');
const clashSkipped = ref([]);

const groups = computed(() => (props.presets || []).filter((p) => p.custom || p.customPreset));
const references = computed(() => {
  const uses = new Set();
  if (current.value) {
    for (const p of [props.saved, props.running]) {
      if (!p) continue;
      for (const card of [...(p.devices || []), p.remaining_xray].filter(Boolean)) {
        for (const r of card.rules || []) {
          if (r.match_type === 'preset' && r.preset_id === current.value) {
            uses.add((card.name || card.ip || card.mac || '剩余主机') + ' · ' + (r.name || r.id));
          }
        }
      }
    }
  }
  return [...uses];
});
const parse = (value) => value.split(/\r?\n/).map((s) => s.trim()).filter((s) => s && !s.startsWith('#'));

function close() {
  if (!busy.value) emit('close');
}

useModalA11y(() => true, panel, close);
const { modalStyle } = usePluginModalPosition(() => true, panel, {
  fallbackWidth: 740,
  matchViewportWidth: true,
  verticalAnchor: 'center',
  maxHeightRatio: 0.88,
  watchSources: () => showClashBox.value,
});

async function load(id) {
  error.value = '';
  confirmDelete.value = false;
  busy.value = true;
  try {
    const r = id ? await props.bridge.readPreset(props.rev, id) : { ok: true, preset: {} };
    if (!r.ok) throw Error(r.message || '读取失败');
    current.value = id;
    const p = r.preset || {};
    label.value = p.label || p.name || '';
    description.value = p.description || '';
    policy.value = p.policy || 'proxy';
    names.value = (p.domains || []).join('\n');
    nets.value = (p.ips || []).join('\n');
  } catch (e) {
    error.value = e.message;
  } finally {
    busy.value = false;
  }
}

function applyClashImport() {
  error.value = '';
  clashSummary.value = '';
  clashSkipped.value = [];
  if (!clashRaw.value.trim()) {
    error.value = '请先粘贴 Clash 规则片段（支持 payload:、rules:、DOMAIN-SUFFIX / IP-CIDR 或 +.domain）';
    return;
  }
  const parsed = parseClashRuleSnippet(clashRaw.value);
  if (!parsed.domains.length && !parsed.ips.length) {
    clashSkipped.value = parsed.skipped.slice(0, 8);
    error.value = parsed.skipped.length
      ? `未识别出可导入的域名或网段（跳过 ${parsed.skipped.length} 条）。`
      : '未解析到有效规则。';
    return;
  }
  const mergeUnique = (existingText, incoming) => {
    const base = clashMode.value === 'append' ? parse(existingText) : [];
    const seen = new Set(base);
    for (const item of incoming) {
      if (!seen.has(item)) {
        seen.add(item);
        base.push(item);
      }
    }
    return base.join('\n');
  };
  if (parsed.domains.length || clashMode.value === 'replace') names.value = mergeUnique(names.value, parsed.domains);
  if (parsed.ips.length || clashMode.value === 'replace') nets.value = mergeUnique(nets.value, parsed.ips);
  clashSkipped.value = parsed.skipped.slice(0, 8);
  clashSummary.value = `已${clashMode.value === 'append' ? '追加' : '替换填入'} ${parsed.domains.length} 条域名、${parsed.ips.length} 条 IP/CIDR${parsed.skipped.length ? `（跳过 ${parsed.skipped.length} 条不支持或无效指令）` : ''}。`;
}

async function submit(remove) {
  error.value = '';
  if (busy.value) return;
  if (remove) {
    if (!current.value || references.value.length) return;
    if (!confirmDelete.value) {
      confirmDelete.value = true;
      return;
    }
  }
  confirmDelete.value = false;
  busy.value = true;
  try {
    let r;
    if (remove) {
      r = await props.bridge.deletePreset(props.rev, current.value);
    } else {
      if (!label.value.trim()) throw Error('请填写规则集名称');
      const d = validateCustomDomainLines(names.value);
      const i = validateCustomIpLines(nets.value);
      for (const [group, what] of [[d, '域名'], [i, '网段']]) {
        if (!group.ok) throw Error(`${what}第 ${group.errors[0].line} 行有误：${group.errors[0].reason}`);
      }
      if (!d.items.length && !i.items.length) throw Error('请至少添加一条域名或网段');
      r = await props.bridge.savePreset(props.rev, {
        id: current.value || uid('custom'),
        label: label.value.trim(),
        description: description.value.trim(),
        policy: policy.value,
        domains: d.items,
        ips: i.items,
      });
    }
    if (!r.ok) throw Error(r.message || '未能保存定制规则');
    emit('updated', r.status);
  } catch (e) {
    error.value = e.message;
  } finally {
    busy.value = false;
  }
}
</script>

<template>
  <div class="fss-lib-mask" @click.self="close">
    <div ref="panel" role="dialog" aria-label="定制规则" aria-modal="true" class="fss-lib" :style="modalStyle" tabindex="-1">
      <div class="fss-modal-head">
        <span class="fss-head-row">
          <FssIcon name="sliders" size="md" />
          <span>定制规则集</span>
        </span>
        <button type="button" class="fss-icon-btn" :disabled="busy" aria-label="关闭弹窗" @click="close">
          <FssIcon name="x" size="sm" />
        </button>
      </div>

      <div class="fss-modal-body">
        <p class="fss-lib-intro">维护自定义域名和 IP 网段后，可在各设备的「添加规则 → 定制规则集」中直接复用；暂存后点击页面底部「应用」生效。</p>

        <fieldset :disabled="busy" class="fss-lib-fs">
          <div class="fss-lib-top-row">
            <label class="fss-lib-field">
              <span class="fss-lib-lbl">选择规则集</span>
              <select :value="current" class="fss-select" @change="load($event.target.value)">
                <option value="">＋ 新建规则集</option>
                <option v-for="p in groups" :key="p.id" :value="p.id">{{ p.label || p.name || p.id }}</option>
              </select>
            </label>
            <label class="fss-lib-field">
              <span class="fss-lib-lbl">名称</span>
              <input
                v-model="label"
                class="fss-input"
                maxlength="128"
                placeholder="例如：公司业务 / AI 补充"
                autocomplete="off"
                data-1p-ignore="true"
                data-lpignore="true"
                data-bwignore="true"
              />
            </label>
            <label class="fss-lib-field">
              <span class="fss-lib-lbl">说明（选填）</span>
              <input
                v-model="description"
                class="fss-input"
                maxlength="1024"
                placeholder="简短备注用途"
                autocomplete="off"
                data-1p-ignore="true"
                data-lpignore="true"
                data-bwignore="true"
              />
            </label>
          </div>

          <div class="fss-lib-clash-bar">
            <button type="button" class="fss-btn fss-btn--xs" @click="showClashBox = !showClashBox">
              <FssIcon name="download" size="xs" />
              <span>{{ showClashBox ? '收起 Clash 规则导入' : '导入 Clash 规则片段' }}</span>
            </button>
            <span v-if="clashSummary" class="fss-lib-clash-ok">{{ clashSummary }}</span>
          </div>

          <div v-if="showClashBox" class="fss-lib-clash-box">
            <div class="fss-lib-clash-head">
              <span>粘贴 Clash <code>payload:</code> / <code>rules:</code> 片段（支持 DOMAIN、DOMAIN-SUFFIX、DOMAIN-KEYWORD、DOMAIN-REGEX、IP-CIDR、+.domain）</span>
              <select v-model="clashMode" class="fss-select fss-lib-clash-mode" aria-label="导入方式">
                <option value="append">追加到当前列表</option>
                <option value="replace">替换当前列表</option>
              </select>
            </div>
            <textarea
              v-model="clashRaw"
              class="fss-textarea fss-mono fss-lib-clash-input"
              spellcheck="false"
              autocomplete="off"
              data-1p-ignore="true"
              data-lpignore="true"
              data-bwignore="true"
              placeholder="payload:&#10;  - DOMAIN-SUFFIX,openai.com&#10;  - DOMAIN-KEYWORD,anthropic&#10;  - '+.claude.ai'&#10;  - IP-CIDR,104.18.0.0/16,no-resolve"
            />
            <div class="fss-lib-clash-actions">
              <button type="button" class="fss-btn fss-btn--primary fss-btn--xs" @click="applyClashImport">解析并填入下方</button>
              <button type="button" class="fss-btn fss-btn--xs" @click="clashRaw = ''; clashSummary = ''; clashSkipped = []">清空</button>
            </div>
            <div v-if="clashSkipped.length" class="fss-lib-clash-skip">
              已跳过示例：{{ clashSkipped.map((s) => `第${s.line}行(${s.reason})`).join('；') }}
            </div>
          </div>

          <div class="fss-lib-row">
            <label class="fss-lib-field">
              <span class="fss-lib-lbl">域名 <span class="fss-lib-cnt fss-mono">{{ parse(names).length }} 项</span></span>
              <textarea
                v-model="names"
                class="fss-textarea fss-mono"
                spellcheck="false"
                autocomplete="off"
                data-1p-ignore="true"
                data-lpignore="true"
                data-bwignore="true"
                placeholder="每行一条，支持 domain: / full: / keyword: / regexp:&#10;domain:example.org&#10;full:api.example.org"
              />
            </label>
            <label class="fss-lib-field">
              <span class="fss-lib-lbl">IP / CIDR <span class="fss-lib-cnt fss-mono">{{ parse(nets).length }} 项</span></span>
              <textarea
                v-model="nets"
                class="fss-textarea fss-mono"
                spellcheck="false"
                autocomplete="off"
                data-1p-ignore="true"
                data-lpignore="true"
                data-bwignore="true"
                placeholder="每行一条 IPv4 / IPv6 或 CIDR 网段&#10;192.0.2.0/24&#10;2001:db8::/48"
              />
            </label>
          </div>

          <p class="fss-lib-note">域名或 IP 任一命中即可；空行与 `#` 注释不会保存，网段将自动规范化。</p>
          <div v-if="references.length" class="fss-lib-ref">
            正在被引用（解除引用后方可删除）：{{ references.join('、') }}
          </div>
          <div v-if="error" class="fss-err-bar" role="alert">
            <FssIcon name="warn" size="xs" />
            <span>{{ error }}</span>
          </div>
        </fieldset>
      </div>

      <div class="fss-modal-foot">
        <template v-if="current">
          <template v-if="confirmDelete">
            <span class="fss-del-confirm-txt">确认删除此规则集？</span>
            <button type="button" class="fss-btn fss-btn--sm fss-btn--danger" :disabled="busy" @click="submit(true)">确认删除</button>
            <button type="button" class="fss-btn fss-btn--sm" :disabled="busy" @click="confirmDelete = false">取消</button>
          </template>
          <button
            v-else
            type="button"
            class="fss-btn fss-btn--sm fss-btn--danger"
            :disabled="busy || references.length > 0"
            :title="references.length > 0 ? '该规则集正被分流规则引用，请先解除引用' : '删除当前定制规则集'"
            @click="submit(true)"
          >删除规则集</button>
        </template>
        <div class="fss-foot-spacer" />
        <button type="button" class="fss-btn fss-btn--sm" :disabled="busy" @click="close">取消</button>
        <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" :disabled="busy" @click="submit(false)">
          {{ busy ? '处理中…' : '暂存规则集' }}
        </button>
      </div>
    </div>
  </div>
</template>

<style scoped>
.fss-lib-mask {
  position: fixed;
  inset: 0;
  background: var(--fss-mask);
  backdrop-filter: blur(5px);
  -webkit-backdrop-filter: blur(5px);
  z-index: 100010;
}
.fss-lib {
  position: fixed;
  width: min(740px, calc(100vw - 24px));
  max-height: min(88dvh, 760px);
  display: flex;
  flex-direction: column;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-modal-border, var(--fss-brand-border));
  background: var(--fss-modal-bg);
  color: var(--fss-text);
  box-shadow: var(--fss-modal-shadow);
  overflow: hidden;
  box-sizing: border-box;
}
.fss-modal-head {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 10px 14px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  font-size: 13.5px;
  font-weight: 600;
}
.fss-head-row {
  display: inline-flex;
  align-items: center;
  gap: 8px;
}
.fss-modal-body {
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  padding: 12px 14px;
  display: flex;
  flex-direction: column;
  gap: 10px;
}
.fss-lib-intro {
  margin: 0;
  font-size: 12px;
  color: var(--fss-text-2);
  line-height: 1.5;
}
.fss-lib-fs {
  border: 0;
  margin: 0;
  padding: 0;
  min-width: 0;
  display: flex;
  flex-direction: column;
  gap: 10px;
}
.fss-lib-top-row {
  display: grid;
  grid-template-columns: minmax(0, 1fr) minmax(0, 1fr) minmax(0, 1.15fr);
  gap: 10px;
}
.fss-lib-row {
  display: grid;
  grid-template-columns: 1fr 1fr;
  gap: 12px;
}
.fss-lib-field {
  display: flex;
  flex-direction: column;
  gap: 5px;
  min-width: 0;
}
.fss-lib-lbl {
  display: inline-flex;
  align-items: center;
  justify-content: space-between;
  font-size: 11.5px;
  font-weight: 600;
  color: var(--fss-text-2);
}
.fss-lib-cnt {
  font-size: 10.5px;
  font-weight: 500;
  color: var(--fss-text-3);
}
.fss-lib-field .fss-textarea {
  min-height: 170px;
  resize: vertical;
  font-size: 12px;
  line-height: 1.55;
}
.fss-lib-clash-bar {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
}
.fss-lib-clash-ok {
  font-size: 11.5px;
  color: var(--fss-direct-text);
}
.fss-lib-clash-box {
  padding: 9px 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px dashed var(--fss-brand-border);
  background: var(--fss-surface-2);
  display: flex;
  flex-direction: column;
  gap: 8px;
}
.fss-lib-clash-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
  font-size: 11.5px;
  color: var(--fss-text-2);
}
.fss-lib-clash-mode {
  width: auto;
  min-width: 132px;
  height: 26px;
  font-size: 11.5px;
}
.fss-lib-clash-input {
  min-height: 88px !important;
  font-size: 11.5px;
}
.fss-lib-clash-actions {
  display: flex;
  align-items: center;
  gap: 8px;
}
.fss-lib-clash-skip {
  font-size: 11px;
  color: var(--fss-warn-text, #fcd34d);
  line-height: 1.45;
}
.fss-lib-note {
  margin: 0;
  font-size: 11px;
  color: var(--fss-text-3);
  line-height: 1.45;
}
.fss-lib-ref {
  padding: 7px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-warn-border);
  background: var(--fss-warn-soft);
  color: var(--fss-warn-text);
  font-size: 11.5px;
  line-height: 1.45;
}
.fss-err-bar {
  display: flex;
  align-items: center;
  gap: 6px;
  padding: 7px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-block-border);
  background: var(--fss-block-soft);
  color: var(--fss-block-text);
  font-size: 12px;
}
.fss-modal-foot {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 10px 14px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}
.fss-foot-spacer {
  flex: 1;
}
.fss-del-confirm-txt {
  font-size: 11.5px;
  color: var(--fss-block-text);
  font-weight: 600;
}
@media (max-width: 600px) {
  .fss-lib-top-row,
  .fss-lib-row {
    grid-template-columns: 1fr;
  }
  .fss-lib-field .fss-textarea {
    min-height: 110px;
  }
}
</style>
