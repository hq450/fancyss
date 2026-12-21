<script setup>
import { computed, ref } from 'vue';
import { uid, validateCustomDomainLines, validateCustomIpLines } from '../shunt/schema.js';
import { useModalA11y } from '../shunt/useModalA11y.js';
const props = defineProps({bridge:Object, rev:Number, presets:Array, saved:Object, running:Object});
const emit = defineEmits(['close','updated']);
const panel = ref(null), busy = ref(false), error = ref(''), current = ref('');
const label = ref(''), description = ref(''), policy = ref('proxy'), names = ref(''), nets = ref('');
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
  <div class="fss-lib-mask">
    <div ref="panel" role="dialog" aria-label="定制规则" aria-modal="true" class="fss-lib" tabindex="-1">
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
.fss-lib-mask{position:fixed;inset:0;background:var(--fss-mask);backdrop-filter:blur(5px);display:grid;place-items:center;z-index:100010}
.fss-lib{width:min(760px,94vw);max-height:90vh;overflow:auto;padding:22px;border-radius:16px;background:var(--fss-bg);color:var(--fss-text);box-shadow:0 16px 64px #0007;box-sizing:border-box}
.fss-lib header,.fss-lib footer{display:flex;align-items:center;justify-content:space-between;gap:12px}
.fss-lib strong{font-size:19px}.fss-lib p{color:var(--fss-text-2);overflow-wrap:anywhere;line-height:1.65}
.fss-lib fieldset{border:0;margin:0;padding:0;min-width:0}
.fss-lib-row{display:grid;grid-template-columns:1fr 1fr;gap:16px;margin-top:14px}
.fss-lib label{display:grid;gap:6px;min-width:0}
.fss-lib :is(input,select,textarea){width:100%;box-sizing:border-box;border:1px solid var(--fss-border,#64748b);border-radius:8px;background:var(--fss-surface-2);color:var(--fss-text);padding:9px;height:auto}
.fss-lib textarea{min-height:170px;resize:vertical;font:13px/1.6 monospace}
.fss-lib :focus-visible{outline:2px solid var(--fss-brand)}
.fss-lib [role=alert]{color:var(--fss-danger,#ed794e)}
.fss-lib footer button:last-child{margin-left:auto}
@media(max-width:560px){.fss-lib-row{grid-template-columns:1fr}.fss-lib textarea{min-height:100px}}
</style>
