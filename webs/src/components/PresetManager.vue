<script setup>
import { computed, ref } from 'vue';
import { uid, validateCustomDomainLines, validateCustomIpLines } from '../shunt/schema.js';
import { parseClashRuleSnippet } from '../shunt/clash-import.js';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';
const props = defineProps({bridge:Object, rev:Number, presets:Array, saved:Object, running:Object});
const emit = defineEmits(['close','updated']);
const panel = ref(null), busy = ref(false), error = ref(''), current = ref('');
const label = ref(''), description = ref(''), policy = ref('proxy'), names = ref(''), nets = ref('');
const showClashBox = ref(false), clashRaw = ref(''), clashMode = ref('append'), clashSummary = ref('');
const clashSkipped = ref([]);
const groups = computed(() => props.presets.filter(p => p.custom || p.customPreset));
const references = computed(() => {
  const uses = new Set();
  if (current.value) for (const p of [props.saved, props.running]) {
    if (!p) continue;
    for (const card of [...p.devices, p.remaining_xray]) {
      for (const r of card.rules) if (r.match_type === 'preset' && r.preset_id === current.value)
        uses.add((card.name || card.ip || card.mac || '默认主机') + ' · ' + (r.name || r.id));
    }
  }
  return [...uses];
});
const parse = (value) => value.split(/\r?\n/).map(s=>s.trim()).filter(s=>s && !s.startsWith('#'));
function close() { if (!busy.value) emit('close'); }
useModalA11y(() => true, panel, close);
const { modalStyle } = usePluginModalPosition(() => true, panel, {
  fallbackWidth: 740,
  matchViewportWidth: true,
  verticalAnchor: 'top',
  topOffset: 20,
  maxTopRatio: 0.10,
  maxHeightRatio: 0.88,
  watchSources: () => showClashBox.value,
});
async function load(id) {
  error.value = '';
  busy.value = true;
  try {
    const r = id ? await props.bridge.readPreset(props.rev,id) : {ok:true,preset:{}};
    if (!r.ok) throw Error(r.message || '读取失败');
    current.value=id;
    const p=r.preset;
    label.value=p.label||p.name||'';
    description.value=p.description||'';
    policy.value=p.policy||'proxy';
    names.value=(p.domains||[]).join('\n');
    nets.value=(p.ips||[]).join('\n');
  } catch(e) { error.value=e.message; }
  finally { busy.value=false; }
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
  error.value='';
  if (busy.value) return;
  if (remove && (!current.value || references.value.length || !window.confirm('删除这组定制规则？'))) return;
  busy.value=true;
  try {
    let r;
    if (remove) r=await props.bridge.deletePreset(props.rev,current.value);
    else {
      if (!label.value.trim()) throw Error('请填写名称');
      const d=validateCustomDomainLines(names.value), i=validateCustomIpLines(nets.value);
      for (const [group,what] of [[d,'域名'],[i,'网段']]) {
        if (!group.ok) throw Error(what+'第 '+group.errors[0].line+' 行有误。'+group.errors[0].reason);
      }
      if (!d.items.length && !i.items.length) throw Error('请至少添加一条域名或网段');
      r=await props.bridge.savePreset(props.rev,{id:current.value || uid('custom'),label:label.value.trim(),
        description:description.value.trim(),policy:policy.value,domains:d.items,ips:i.items});
    }
    if (!r.ok) throw Error(r.message||'未能保存定制规则');
    emit('updated',r.status);
  } catch(e) { error.value=e.message; }
  finally { busy.value=false; }
}
</script>

<template>
  <div class="fss-lib-mask" @click.self="close">
    <div ref="panel" role="dialog" aria-label="定制规则" aria-modal="true" class="fss-lib" :style="modalStyle" tabindex="-1">
      <header><strong>定制规则</strong><button type="button" class="fss-btn" :disabled="busy" @click="close">关闭</button></header>
      <p>维护域名和网段后，在分流规则中选择这个集合。暂存后需应用才会生效。</p>
      <fieldset :disabled="busy">
        <label>规则集<select :value="current" @change="load($event.target.value)">
          <option value="">＋ 新建规则集</option>
          <option v-for="p in groups" :key="p.id" :value="p.id">{{ p.label || p.name || p.id }}</option>
        </select></label>
        <div class="fss-lib-row">
          <label>名称<input v-model="label" maxlength="128" placeholder="例如 公司业务"></label>
          <label>说明（选填）<input v-model="description" maxlength="1024"></label>
        </div>
        <div class="fss-lib-clash-bar">
          <button type="button" class="fss-btn fss-btn--sm" @click="showClashBox = !showClashBox">
            📥 {{ showClashBox ? '收起 Clash 规则导入' : '导入 Clash 规则片段' }}
          </button>
          <span v-if="clashSummary" class="fss-lib-clash-ok">{{ clashSummary }}</span>
        </div>
        <div v-if="showClashBox" class="fss-lib-clash-box">
          <div class="fss-lib-clash-head">
            <span>粘贴 Clash <code>payload:</code> / <code>rules:</code> 片段（支持 DOMAIN、DOMAIN-SUFFIX、DOMAIN-KEYWORD、DOMAIN-REGEX、IP-CIDR、+.domain）</span>
            <select v-model="clashMode" class="fss-lib-clash-mode" aria-label="导入方式">
              <option value="append">追加到当前列表</option>
              <option value="replace">替换当前列表</option>
            </select>
          </div>
          <textarea
            v-model="clashRaw"
            class="fss-lib-clash-input"
            spellcheck="false"
            placeholder="payload:&#10;  - DOMAIN-SUFFIX,openai.com&#10;  - DOMAIN-KEYWORD,anthropic&#10;  - '+.claude.ai'&#10;  - IP-CIDR,104.18.0.0/16,no-resolve"
          ></textarea>
          <div class="fss-lib-clash-actions">
            <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="applyClashImport">解析并填入下方</button>
            <button type="button" class="fss-btn fss-btn--sm" @click="clashRaw = ''; clashSummary = ''; clashSkipped = []">清空</button>
          </div>
          <div v-if="clashSkipped.length" class="fss-lib-clash-skip">
            已跳过示例：{{ clashSkipped.map(s => `第${s.line}行(${s.reason})`).join('；') }}
          </div>
        </div>
        <div class="fss-lib-row">
          <label>域名 · {{ parse(names).length }} 项
            <textarea v-model="names" spellcheck="false" placeholder="每行一条&#10;domain:example.org&#10;full:api.example.org"></textarea></label>
          <label>IP / CIDR · {{ parse(nets).length }} 项
            <textarea v-model="nets" spellcheck="false" placeholder="每行一条&#10;192.0.2.0/24&#10;2001:db8::/48"></textarea></label>
        </div>
        <p>域名或 IP 任一命中即可。空行和注释不保存，网段自动规范化。</p>
        <p v-if="references.length">正在引用 · {{ references.join('、') }}</p>
        <p v-if="error" role="alert">{{ error }}</p>
        <footer>
          <button v-if="current" class="fss-btn" :disabled="references.length>0" @click="submit(true)">删除</button>
          <button class="fss-btn fss-btn--primary" @click="submit(false)">{{ busy ? '处理中…' : '暂存规则集' }}</button>
        </footer>
      </fieldset>
    </div>
  </div>
</template>
<style scoped>
.fss-lib-mask{position:fixed;inset:0;background:var(--fss-mask);backdrop-filter:blur(5px);z-index:100010}
.fss-lib{position:fixed;width:min(740px,calc(100vw - 24px));max-height:88vh;overflow:auto;padding:22px;border-radius:var(--fss-radius);border:1px solid var(--fss-modal-border, var(--fss-brand-border));background:var(--fss-modal-bg);color:var(--fss-text);box-shadow:var(--fss-modal-shadow);box-sizing:border-box}
.fss-lib header,.fss-lib footer{display:flex;align-items:center;justify-content:space-between;gap:12px}
.fss-lib strong{font-size:19px}.fss-lib p{color:var(--fss-text-2);overflow-wrap:anywhere;line-height:1.65}
.fss-lib fieldset{border:0;margin:0;padding:0;min-width:0}
.fss-lib-row{display:grid;grid-template-columns:1fr 1fr;gap:16px;margin-top:14px}
.fss-lib label{display:grid;gap:6px;min-width:0}
.fss-lib :is(input,select,textarea){width:100%;box-sizing:border-box;border:1px solid var(--fss-input-border);border-radius:var(--fss-radius-sm);background-color:var(--fss-input-bg);color:var(--fss-input-text);padding:8px 10px;height:auto;outline:none;transition:border-color .15s ease,box-shadow .15s ease}
.fss-lib :is(input,select,textarea):focus{border-color:var(--fss-brand);box-shadow:0 0 0 2px var(--fss-brand-soft)}
.fss-lib select{appearance:none;-webkit-appearance:none;padding-right:26px;background-image:var(--fss-select-arrow);background-repeat:no-repeat;background-position:right 8px center;background-size:12px 12px;cursor:pointer}
.fss-lib textarea{min-height:170px;resize:vertical;font:13px/1.6 var(--fss-mono)}
.fss-lib :focus-visible{outline:2px solid var(--fss-brand)}
.fss-lib [role=alert]{color:var(--fss-block-text)}
.fss-lib footer button:last-child{margin-left:auto}
.fss-lib-clash-bar{display:flex;align-items:center;gap:10px;flex-wrap:wrap;margin-top:12px}
.fss-lib-clash-ok{font-size:12px;color:var(--fss-direct-text)}
.fss-lib-clash-box{margin-top:8px;padding:10px 12px;border-radius:var(--fss-radius-sm);border:1px dashed var(--fss-brand-border);background:var(--fss-surface-2);display:flex;flex-direction:column;gap:8px}
.fss-lib-clash-head{display:flex;align-items:center;justify-content:space-between;gap:8px;flex-wrap:wrap;font-size:11.5px;color:var(--fss-text-2)}
.fss-lib-clash-mode{width:auto !important;min-width:130px;padding:4px 26px 4px 8px !important;font-size:11.5px}
.fss-lib-clash-input{min-height:92px !important}
.fss-lib-clash-actions{display:flex;align-items:center;gap:8px}
.fss-lib-clash-skip{font-size:11px;color:var(--fss-warn-text,#fcd34d);line-height:1.45}
@media(max-width:560px){.fss-lib-row{grid-template-columns:1fr}.fss-lib textarea{min-height:100px}}
</style>
