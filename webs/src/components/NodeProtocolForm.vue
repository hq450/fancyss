<script setup>
import { ref, computed, inject } from 'vue';
import FssIcon from './FssIcon.vue';
import HintLabel from './HintLabel.vue';
import JsonCodeEditor from './JsonCodeEditor.vue';
import {
  FINGERPRINT_OPTIONS,
  GRPC_MODE_OPTIONS,
  HEAD_KCP_OPTIONS,
  HEAD_TCP_OPTIONS,
  HY2_CONGESTION_OPTIONS,
  HY2_OBFS_OPTIONS,
  NAIVE_PROT_OPTIONS,
  SS_METHODS,
  SS_OBFS_OPTIONS,
  SSR_OBFS,
  SSR_PROTOCOLS,
  V2RAY_NETWORK_OPTIONS,
  V2RAY_SECURITY_OPTIONS,
  V2RAY_TLS_OPTIONS,
  XDRIVE_SECURITY_HINT,
  XDRIVE_SERVICE_OPTIONS,
  XHTTP_MODE_OPTIONS,
  XRAY_FLOW_OPTIONS,
  XRAY_NETWORK_OPTIONS,
  XRAY_TLS_OPTIONS,
  buildHy2BaseFinalmask,
  buildSampleJson,
  buildSocks5XrayJson,
  buildXdriveXrayJson,
  compactNodeJson,
  computeProtocolVisibility,
  computeProtocolWarnings,
  parseSocks5QuickString,
  parseSocks5XrayJson,
  parseXdriveFromXrayJson,
  prettyNodeJson,
  removedXrayFlow,
  removedXrayTransport,
} from '../shunt/node-form-schema.js';

const props = defineProps({
  form: { type: Object, required: true },
  context: { type: String, default: 'modal' }, // 'modal' | 'account'
  chainCandidates: { type: Object, default: () => ({ relays: [], landings: [] }) },
  cfgErr: { type: Object, default: null },
  canUpdateXray: { type: Boolean, default: false },
});

const emit = defineEmits(['dirty', 'update-xray', 'autofill-name']);

const displayIndexMap = inject('fssDisplayIndexMap', ref(new Map()));

const noAutofillAttrs = {
  autocomplete: 'off',
  autocorrect: 'off',
  autocapitalize: 'off',
  spellcheck: 'false',
  'data-1p-ignore': 'true',
  'data-lpignore': 'true',
  'data-bwignore': 'true',
  'data-form-type': 'other',
};

const peekMap = ref({});
function togglePeek(key) {
  peekMap.value = { ...peekMap.value, [key]: !peekMap.value[key] };
}
function touch() {
  emit('dirty');
}

const vis = computed(() => computeProtocolVisibility(props.form, { context: props.context }));
const warnings = computed(() => computeProtocolWarnings(props.form, { includeAi: true }));

const v2rayNetOptions = computed(() => {
  const list = [...V2RAY_NETWORK_OPTIONS];
  const cur = String(props.form.v2ray_network || '');
  if (cur && removedXrayTransport(cur) && !list.some((o) => o.value === cur)) {
    list.push({ value: cur, label: `${cur}（已移除，需迁移）` });
  }
  return list;
});

const xrayNetOptions = computed(() => {
  const list = [...XRAY_NETWORK_OPTIONS];
  const cur = String(props.form.xray_network || '');
  if (cur && removedXrayTransport(cur) && !list.some((o) => o.value === cur)) {
    list.push({ value: cur, label: `${cur}（已移除，需迁移）` });
  }
  return list;
});

const xrayFlowOptions = computed(() => {
  const list = [...XRAY_FLOW_OPTIONS];
  const cur = String(props.form.xray_flow || '');
  if (cur && removedXrayFlow(cur) && !list.some((o) => o.value === cur)) {
    list.push({ value: cur, label: `${cur}（已移除，需迁移）` });
  }
  return list;
});

const xrayTlsOptions = computed(() => {
  const list = [...XRAY_TLS_OPTIONS];
  const cur = String(props.form.xray_network_security || '');
  if (cur === 'xtls') list.push({ value: 'xtls', label: 'xtls（已移除，需迁移）' });
  return list;
});

const ssMethodOptions = computed(() => {
  const cur = String(props.form.method || '');
  if (cur && !SS_METHODS.includes(cur)) return [cur, ...SS_METHODS];
  return SS_METHODS;
});

// JSON Object sub-modal for XHTTP extra / FinalMask fm / Hy2 FinalMask
const jsonSubModal = ref({ open: false, field: '', title: '', help: '', text: '', error: '', isHy2Fm: false });

function openJsonObjectModal(field, title, help, isHy2Fm = false) {
  let raw = String(props.form[field] || '').trim();
  if (isHy2Fm && !raw) {
    raw = JSON.stringify(buildHy2BaseFinalmask(props.form), null, 2);
  } else if (raw) {
    raw = prettyNodeJson(raw);
  }
  jsonSubModal.value = { open: true, field, title, help, text: raw, error: '', isHy2Fm };
}

function saveJsonSubModal() {
  const txt = String(jsonSubModal.value.text || '').trim();
  if (!txt) {
    props.form[jsonSubModal.value.field] = '';
    jsonSubModal.value.open = false;
    touch();
    return;
  }
  let parsed;
  try {
    parsed = JSON.parse(txt);
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
      throw new Error('请输入 JSON 对象（例如 {}），或留空以清除。');
    }
  } catch (e) {
    jsonSubModal.value.error = e.message || '请输入有效的 JSON 对象。';
    return;
  }
  if (jsonSubModal.value.isHy2Fm) {
    const baseStr = compactNodeJson(JSON.stringify(buildHy2BaseFinalmask(props.form)));
    const curStr = compactNodeJson(txt);
    props.form[jsonSubModal.value.field] = curStr === baseStr || curStr === '{}' ? '' : curStr;
  } else {
    props.form[jsonSubModal.value.field] = compactNodeJson(txt);
  }
  jsonSubModal.value.open = false;
  touch();
}

function resetHy2FmSubModal() {
  props.form.hy2_fm = '';
  jsonSubModal.value.text = JSON.stringify(buildHy2BaseFinalmask(props.form), null, 2);
  jsonSubModal.value.error = '';
  touch();
}

function onXrayUseJsonToggle() {
  const f = props.form;
  if (f.flag === 'socks5' && props.context === 'account') {
    if (f.xray_use_json) {
      const built = buildSocks5XrayJson(f.socks_server, f.socks_port, f.socks_user, f.socks_pass);
      if (built.ok) f.xray_json = built.json;
    } else if (String(f.xray_json || '').trim()) {
      const parsed = parseSocks5XrayJson(f.xray_json);
      if (parsed && parsed.isSimple) {
        f.socks_server = parsed.address;
        f.socks_port = parsed.port || '1080';
        f.socks_user = parsed.user || '';
        f.socks_pass = parsed.pass || '';
      } else {
        f.xray_use_json = true;
      }
    }
  } else if (f.flag === 'xray' && f.xray_network === 'xdrive') {
    if (f.xray_use_json) {
      f.xray_json = buildXdriveXrayJson(f);
    } else if (String(f.xray_json || '').trim()) {
      const parsed = parseXdriveFromXrayJson(f.xray_json);
      if (parsed) Object.assign(f, parsed);
    }
  }
  touch();
}

function onSocksQuickPaste() {
  const parsed = parseSocks5QuickString(props.form.socks_server);
  if (!parsed) { touch(); return; }
  props.form.socks_server = parsed.address;
  if (parsed.port) props.form.socks_port = parsed.port;
  if (parsed.user !== undefined) props.form.socks_user = parsed.user;
  if (parsed.pass !== undefined) props.form.socks_pass = parsed.pass;
  if (parsed.name && !String(props.form.name || '').trim()) {
    emit('autofill-name', parsed.name.slice(0, 64));
  }
  touch();
}

function insertSample(field, kind) {
  const cur = String(props.form[field] || '').trim();
  if (cur && typeof window !== 'undefined' && typeof window.confirm === 'function') {
    if (!window.confirm('当前 JSON 输入框已有内容，是否使用示例配置覆盖？')) return;
  }
  props.form[field] = buildSampleJson(kind);
  touch();
}

function formatJsonField(field) {
  const cur = String(props.form[field] || '').trim();
  if (!cur) return;
  props.form[field] = prettyNodeJson(cur);
  touch();
}

function formatChainOptionLabel(n) {
  const idx = displayIndexMap?.value?.get?.(String(n.id)) || n.displayIndex || '';
  const idxPart = idx ? `${idx}. ` : '';
  const protoPart = n.typeLabel ? `【${n.typeLabel}】` : '';
  const lat = n.latency && /^\d+$/.test(String(n.latency)) ? ` · ${n.latency}ms` : '';
  return `${idxPart}${protoPart}${n.name || `节点 ${n.id}`}${lat}`;
}

function groupChainOptions(list) {
  const map = new Map();
  for (const item of list) {
    const grp = String(item.group || '').trim() || '本地节点';
    if (!map.has(grp)) map.set(grp, []);
    map.get(grp).push(item);
  }
  return [...map.entries()].map(([label, items]) => ({ label, items }));
}

// Chain candidates with live mutual-exclusion disable reasons
const relayOptions = computed(() => {
  const list = props.chainCandidates?.relays || [];
  const otherId = String(props.form.chain_landing_id || '');
  const other = (props.chainCandidates?.landings || []).find((n) => String(n.id) === otherId);
  return list.map((n) => {
    let reason = '';
    if (otherId && String(n.id) === otherId) reason = '不可选自身';
    else if (other && n.airportKey && other.airportKey && n.airportKey === other.airportKey) reason = '同机场不可互链';
    else if (other && n.host && other.host && n.host === other.host) reason = '同服务器不可互链';
    return { ...n, label: formatChainOptionLabel(n), disabledReason: reason };
  });
});

const landingOptions = computed(() => {
  const list = props.chainCandidates?.landings || [];
  const otherId = String(props.form.chain_relay_id || '');
  const other = (props.chainCandidates?.relays || []).find((n) => String(n.id) === otherId);
  return list.map((n) => {
    let reason = '';
    if (otherId && String(n.id) === otherId) reason = '不可选自身';
    else if (other && n.airportKey && other.airportKey && n.airportKey === other.airportKey) reason = '同机场不可互链';
    else if (other && n.host && other.host && n.host === other.host) reason = '同服务器不可互链';
    return { ...n, label: formatChainOptionLabel(n), disabledReason: reason };
  });
});

const relayOptionGroups = computed(() => groupChainOptions(relayOptions.value));
const landingOptionGroups = computed(() => groupChainOptions(landingOptions.value));

const selectedRelay = computed(() => relayOptions.value.find((n) => String(n.id) === String(props.form.chain_relay_id || '')) || null);
const selectedLanding = computed(() => landingOptions.value.find((n) => String(n.id) === String(props.form.chain_landing_id || '')) || null);
const chainLandingIsQuic = computed(() => Boolean(selectedLanding.value?.isQuicUdp));
</script>

<template>
  <div class="fss-npf">
    <!-- Live Config / Xray Migration Warning Banner -->
    <div v-if="cfgErr || warnings.length" class="fss-npf-warn" role="alert">
      <div class="fss-npf-warn-head">⚠️ 协议兼容性 / 配置提示</div>
      <div v-if="cfgErr && cfgErr.zhReason && !warnings.includes(cfgErr.zhReason)" class="fss-npf-warn-line">
        {{ cfgErr.zhReason }}
      </div>
      <div v-for="(w, wi) in warnings" :key="wi" class="fss-npf-warn-line">{{ w }}</div>
    </div>

    <!-- JSON Mode Switch Row (V2Ray / Xray / Account SOCKS5) -->
    <div v-if="vis.v2ray_on || vis.xray_json_toggle_on" class="fss-npf-toggles">
      <label v-if="vis.v2ray_on" class="fss-npf-check">
        <input v-model="form.v2ray_use_json" type="checkbox" @change="touch" />
        <HintLabel text="使用自定义 V2Ray JSON 配置" hint-key="use_json" />
      </label>
      <label v-if="vis.xray_json_toggle_on" class="fss-npf-check">
        <input v-model="form.xray_use_json" type="checkbox" @change="onXrayUseJsonToggle" />
        <HintLabel text="使用自定义 Xray JSON 配置" hint-key="use_json" />
      </label>
      <button
        v-if="canUpdateXray && vis.xray_json_toggle_on"
        type="button"
        class="fss-btn fss-btn--xs"
        @click="emit('update-xray')"
      >
        更新 Xray 核心
      </button>
    </div>

    <!-- Common Basic Server / Port / Password / Method -->
    <div v-if="vis.basic_server_on" class="fss-npf-grid">
      <label class="fss-npf-field">
        <span class="fss-npf-lbl">服务器地址</span>
        <input v-model="form.server" type="text" maxlength="253" class="fss-input" placeholder="域名或 IP" v-bind="noAutofillAttrs" @input="touch" />
      </label>
      <label class="fss-npf-field">
        <span class="fss-npf-lbl">服务器端口</span>
        <input v-model="form.port" type="text" maxlength="100" class="fss-input fss-mono" placeholder="443" v-bind="noAutofillAttrs" @input="touch" />
      </label>

      <template v-if="vis.basic_pass_on">
        <label class="fss-npf-field">
          <span class="fss-npf-lbl">密码</span>
          <div class="fss-npf-secret">
            <input
              v-model="form.password"
              type="text"
              maxlength="128"
              class="fss-input"
              :class="{ 'fss-secret-masked': !peekMap.password }"
              v-bind="noAutofillAttrs"
              @input="touch"
            />
            <button type="button" class="fss-npf-eye" :title="peekMap.password ? '隐藏' : '显示'" @click="togglePeek('password')">
              <FssIcon :name="peekMap.password ? 'eye-off' : 'eye'" size="sm" />
            </button>
          </div>
        </label>
        <label class="fss-npf-field">
          <span class="fss-npf-lbl">加密方式</span>
          <select v-model="form.method" class="fss-select" @change="touch">
            <option v-for="m in ssMethodOptions" :key="m" :value="m">{{ m }}</option>
          </select>
        </label>
      </template>

      <!-- SS obfs -->
      <template v-if="vis.ss_obfs_allowed">
        <label class="fss-npf-field">
          <span class="fss-npf-lbl"><HintLabel text="混淆 (obfs)" hint-key="ss_obfs" /></span>
          <select v-model="form.ss_obfs" class="fss-select" @change="touch">
            <option v-for="o in SS_OBFS_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
          </select>
        </label>
        <label v-if="vis.ss_obfs_host_on" class="fss-npf-field">
          <span class="fss-npf-lbl">混淆主机名 (obfs-host)</span>
          <input v-model="form.ss_obfs_host" type="text" maxlength="300" class="fss-input" placeholder="bing.com" v-bind="noAutofillAttrs" @input="touch" />
        </label>
      </template>

      <!-- SSR -->
      <template v-if="vis.ssr_on">
        <label class="fss-npf-field">
          <span class="fss-npf-lbl"><HintLabel text="协议 (protocol)" hint-key="ssr_param" /></span>
          <select v-model="form.rss_protocol" class="fss-select" @change="touch">
            <option v-for="p in SSR_PROTOCOLS" :key="p" :value="p">{{ p }}</option>
          </select>
        </label>
        <label class="fss-npf-field">
          <span class="fss-npf-lbl">协议参数 (protocol_param)</span>
          <div class="fss-npf-secret">
            <input
              v-model="form.rss_protocol_param"
              type="text"
              maxlength="300"
              class="fss-input"
              :class="{ 'fss-secret-masked': !peekMap.rss_pp }"
              placeholder="id:password"
              v-bind="noAutofillAttrs"
              @input="touch"
            />
            <button type="button" class="fss-npf-eye" :title="peekMap.rss_pp ? '隐藏' : '显示'" @click="togglePeek('rss_pp')">
              <FssIcon :name="peekMap.rss_pp ? 'eye-off' : 'eye'" size="sm" />
            </button>
          </div>
        </label>
        <label class="fss-npf-field">
          <span class="fss-npf-lbl">混淆 (obfs)</span>
          <select v-model="form.rss_obfs" class="fss-select" @change="touch">
            <option v-for="o in SSR_OBFS" :key="o" :value="o">{{ o }}</option>
          </select>
        </label>
        <label class="fss-npf-field">
          <span class="fss-npf-lbl"><HintLabel text="混淆参数 (obfs_param)" hint-key="ssr_param" /></span>
          <input v-model="form.rss_obfs_param" type="text" maxlength="300" class="fss-input" placeholder="cloudflare.com;bing.com" v-bind="noAutofillAttrs" @input="touch" />
        </label>
      </template>

      <!-- V2Ray (VMess) non-JSON -->
      <template v-if="vis.v_json_off">
        <div class="fss-npf-divider">VMess 协议与底层传输</div>
        <label class="fss-npf-field fss-npf-span2">
          <span class="fss-npf-lbl"><HintLabel text="用户 ID (UUID)" hint-key="uuid" /></span>
          <div class="fss-npf-secret">
            <input
              v-model="form.v2ray_uuid"
              type="text"
              maxlength="300"
              class="fss-input fss-mono"
              :class="{ 'fss-secret-masked': !peekMap.v_uuid }"
              v-bind="noAutofillAttrs"
              @input="touch"
            />
            <button type="button" class="fss-npf-eye" :title="peekMap.v_uuid ? '隐藏' : '显示'" @click="togglePeek('v_uuid')">
              <FssIcon :name="peekMap.v_uuid ? 'eye-off' : 'eye'" size="sm" />
            </button>
          </div>
        </label>
        <label class="fss-npf-field">
          <span class="fss-npf-lbl">额外 ID (AlterId)</span>
          <input v-model="form.v2ray_alterid" type="text" maxlength="50" class="fss-input fss-mono" placeholder="0" v-bind="noAutofillAttrs" @input="touch" />
        </label>
        <label class="fss-npf-field">
          <span class="fss-npf-lbl">加密方式 (security)</span>
          <select v-model="form.v2ray_security" class="fss-select" @change="touch">
            <option v-for="o in V2RAY_SECURITY_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
          </select>
        </label>
        <label class="fss-npf-field">
          <span class="fss-npf-lbl"><HintLabel text="传输协议 (network)" hint-key="network" /></span>
          <select v-model="form.v2ray_network" class="fss-select" @change="touch">
            <option v-for="o in v2rayNetOptions" :key="o.value" :value="o.value">{{ o.label }}</option>
          </select>
        </label>
        <label v-if="vis.v_net_tcp" class="fss-npf-field">
          <span class="fss-npf-lbl">raw/tcp 伪装类型</span>
          <select v-model="form.v2ray_headtype_tcp" class="fss-select" @change="touch">
            <option v-for="o in HEAD_TCP_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
          </select>
        </label>
        <label v-if="vis.v_net_kcp" class="fss-npf-field">
          <span class="fss-npf-lbl">kcp 伪装类型（已弃用）</span>
          <select v-model="form.v2ray_headtype_kcp" class="fss-select" @change="touch">
            <option v-for="o in HEAD_KCP_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
          </select>
        </label>
        <label v-if="vis.v_net_kcp" class="fss-npf-field">
          <span class="fss-npf-lbl">kcp seed（已弃用）</span>
          <input v-model="form.v2ray_kcp_seed" type="text" maxlength="300" class="fss-input" placeholder="没有请留空" @input="touch" />
        </label>
        <label v-if="vis.v_net_quic" class="fss-npf-field">
          <span class="fss-npf-lbl">quic 伪装类型</span>
          <select v-model="form.v2ray_headtype_quic" class="fss-select" @change="touch">
            <option v-for="o in HEAD_KCP_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
          </select>
        </label>
        <label v-if="vis.v_net_grpc" class="fss-npf-field">
          <span class="fss-npf-lbl">gRPC 模式</span>
          <select v-model="form.v2ray_grpc_mode" class="fss-select" @change="touch">
            <option v-for="m in GRPC_MODE_OPTIONS" :key="m" :value="m">{{ m }}</option>
          </select>
        </label>
        <label v-if="vis.v_net_grpc" class="fss-npf-field">
          <span class="fss-npf-lbl">gRPC authority</span>
          <input v-model="form.v2ray_grpc_authority" type="text" maxlength="300" class="fss-input" placeholder="没有请留空" @input="touch" />
        </label>
        <label v-if="vis.v_host_on" class="fss-npf-field">
          <span class="fss-npf-lbl"><HintLabel text="伪装域名 (host)" hint-key="path_host" /></span>
          <input v-model="form.v2ray_network_host" type="text" maxlength="300" class="fss-input" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" />
        </label>
        <label v-if="vis.v_path_on" class="fss-npf-field">
          <span class="fss-npf-lbl"><HintLabel :text="vis.v_path_label" hint-key="path_host" /></span>
          <input v-model="form.v2ray_network_path" type="text" maxlength="300" class="fss-input" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" />
        </label>

        <div class="fss-npf-divider">TLS 与多路复用</div>
        <label class="fss-npf-field">
          <span class="fss-npf-lbl"><HintLabel text="底层传输安全" hint-key="tls_sni_alpn" /></span>
          <select v-model="form.v2ray_network_security" class="fss-select" @change="touch">
            <option v-for="o in V2RAY_TLS_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
          </select>
        </label>
        <label v-if="vis.v_tls_on" class="fss-npf-field">
          <span class="fss-npf-lbl">SNI</span>
          <input v-model="form.v2ray_network_security_sni" type="text" maxlength="300" class="fss-input" placeholder="留空默认跟随服务器" v-bind="noAutofillAttrs" @input="touch" />
        </label>
        <div v-if="vis.v_tls_on" class="fss-npf-field">
          <span class="fss-npf-lbl">ALPN</span>
          <div class="fss-npf-alpn">
            <label><input v-model="form.v2ray_network_security_alpn_h3" type="checkbox" @change="touch" /> h3</label>
            <label><input v-model="form.v2ray_network_security_alpn_h2" type="checkbox" @change="touch" /> h2</label>
            <label><input v-model="form.v2ray_network_security_alpn_http" type="checkbox" @change="touch" /> http/1.1</label>
          </div>
        </div>
        <div v-if="vis.v_tls_on" class="fss-npf-field fss-npf-checkrow">
          <label class="fss-npf-check">
            <input v-model="form.v2ray_network_security_ai" type="checkbox" @change="touch" />
            <HintLabel text="跳过证书验证 (AllowInsecure)" hint-key="allow_insecure" />
          </label>
        </div>
        <div class="fss-npf-field fss-npf-checkrow">
          <label class="fss-npf-check">
            <input v-model="form.v2ray_mux_enable" type="checkbox" @change="touch" />
            <HintLabel text="启用多路复用 (Mux)" hint-key="mux" />
          </label>
        </div>
        <label v-if="vis.v_mux_on" class="fss-npf-field">
          <span class="fss-npf-lbl">Mux 并发连接数</span>
          <input v-model="form.v2ray_mux_concurrency" type="text" maxlength="16" class="fss-input fss-mono" placeholder="8" v-bind="noAutofillAttrs" @input="touch" />
        </label>
      </template>

      <!-- Xray (VLESS / XDRIVE) non-JSON -->
      <template v-if="vis.x_json_off">
        <div class="fss-npf-divider">VLESS 认证与传输方式</div>
        <label class="fss-npf-field fss-npf-span2">
          <span class="fss-npf-lbl"><HintLabel text="用户 ID (UUID)" hint-key="uuid" /></span>
          <div class="fss-npf-secret">
            <input
              v-model="form.xray_uuid"
              type="text"
              maxlength="300"
              class="fss-input fss-mono"
              :class="{ 'fss-secret-masked': !peekMap.x_uuid }"
              v-bind="noAutofillAttrs"
              @input="touch"
            />
            <button type="button" class="fss-npf-eye" :title="peekMap.x_uuid ? '隐藏' : '显示'" @click="togglePeek('x_uuid')">
              <FssIcon :name="peekMap.x_uuid ? 'eye-off' : 'eye'" size="sm" />
            </button>
          </div>
        </label>
        <label class="fss-npf-field">
          <span class="fss-npf-lbl"><HintLabel text="加密 (encryption)" hint-key="vless_encryption" /></span>
          <input v-model="form.xray_encryption" type="text" maxlength="300" class="fss-input fss-mono" placeholder="none" v-bind="noAutofillAttrs" @input="touch" />
        </label>
        <label v-if="vis.x_flow_on" class="fss-npf-field">
          <span class="fss-npf-lbl"><HintLabel text="流控模式 (flow)" hint-key="vless_flow" /></span>
          <select v-model="form.xray_flow" class="fss-select" @change="touch">
            <option v-for="o in xrayFlowOptions" :key="o.value" :value="o.value">{{ o.label }}</option>
          </select>
        </label>

        <div class="fss-npf-field">
          <span class="fss-npf-lbl"><HintLabel text="传输协议 (network)" hint-key="network" /></span>
          <div class="fss-npf-inline">
            <select v-model="form.xray_network" class="fss-select" @change="touch">
              <option v-for="o in xrayNetOptions" :key="o.value" :value="o.value">{{ o.label }}</option>
            </select>
            <button
              v-if="vis.x_xhttp_on"
              type="button"
              class="fss-btn fss-btn--xs"
              :class="{ 'is-has-val': Boolean(form.xray_xhttp_extra) }"
              @click="openJsonObjectModal('xray_xhttp_extra', 'XHTTP extra', '在此填写 XHTTP extra 的 JSON 对象，选填，留空使用默认配置。')"
            >
              XHTTP extra{{ form.xray_xhttp_extra ? ' ✓' : '' }}
            </button>
          </div>
        </div>

        <label v-if="vis.x_net_tcp" class="fss-npf-field">
          <span class="fss-npf-lbl">raw/tcp 伪装类型</span>
          <select v-model="form.xray_headtype_tcp" class="fss-select" @change="touch">
            <option v-for="o in HEAD_TCP_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
          </select>
        </label>
        <label v-if="vis.x_net_kcp" class="fss-npf-field">
          <span class="fss-npf-lbl">kcp 伪装类型（已弃用）</span>
          <select v-model="form.xray_headtype_kcp" class="fss-select" @change="touch">
            <option v-for="o in HEAD_KCP_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
          </select>
        </label>
        <label v-if="vis.x_net_kcp" class="fss-npf-field">
          <span class="fss-npf-lbl">kcp seed（已弃用）</span>
          <input v-model="form.xray_kcp_seed" type="text" maxlength="300" class="fss-input" placeholder="没有请留空" @input="touch" />
        </label>
        <label v-if="vis.x_net_quic" class="fss-npf-field">
          <span class="fss-npf-lbl">quic 伪装类型</span>
          <select v-model="form.xray_headtype_quic" class="fss-select" @change="touch">
            <option v-for="o in HEAD_KCP_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
          </select>
        </label>
        <label v-if="vis.x_net_grpc" class="fss-npf-field">
          <span class="fss-npf-lbl">gRPC 模式</span>
          <select v-model="form.xray_grpc_mode" class="fss-select" @change="touch">
            <option v-for="m in GRPC_MODE_OPTIONS" :key="m" :value="m">{{ m }}</option>
          </select>
        </label>
        <label v-if="vis.x_net_grpc" class="fss-npf-field">
          <span class="fss-npf-lbl">gRPC authority</span>
          <input v-model="form.xray_grpc_authority" type="text" maxlength="300" class="fss-input" placeholder="没有请留空" @input="touch" />
        </label>
        <label v-if="vis.x_xhttp_on" class="fss-npf-field">
          <span class="fss-npf-lbl">xhttp 模式</span>
          <select v-model="form.xray_xhttp_mode" class="fss-select" @change="touch">
            <option v-for="m in XHTTP_MODE_OPTIONS" :key="m" :value="m">{{ m }}</option>
          </select>
        </label>

        <div class="fss-npf-field">
          <span class="fss-npf-lbl"><HintLabel text="FinalMask fm（选填）" hint-key="finalmask" /></span>
          <button
            type="button"
            class="fss-btn fss-btn--xs"
            :class="{ 'is-has-val': Boolean(form.xray_fm) }"
            @click="openJsonObjectModal('xray_fm', 'FinalMask fm', '填写 Xray FinalMask JSON 对象（选填，留空清除）。')"
          >
            {{ form.xray_fm ? '编辑 FinalMask JSON ✓' : '配置 FinalMask JSON' }}
          </button>
        </div>

        <label v-if="vis.x_host_on" class="fss-npf-field">
          <span class="fss-npf-lbl"><HintLabel text="伪装域名 (host)" hint-key="path_host" /></span>
          <input v-model="form.xray_network_host" type="text" maxlength="300" class="fss-input" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" />
        </label>
        <label v-if="vis.x_path_on" class="fss-npf-field">
          <span class="fss-npf-lbl"><HintLabel :text="vis.x_path_label" hint-key="path_host" /></span>
          <input v-model="form.xray_network_path" type="text" maxlength="300" class="fss-input" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" />
        </label>

        <!-- Structured XDRIVE Storage Settings -->
        <template v-if="vis.x_drive_on && form.xdrive">
          <div class="fss-npf-divider">XDRIVE 对象存储与 Mux 参数</div>
          <label class="fss-npf-field">
            <span class="fss-npf-lbl">存储后端 (service)</span>
            <select v-model="form.xdrive.service" class="fss-select" @change="touch">
              <option v-for="o in XDRIVE_SERVICE_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
            </select>
          </label>
          <label class="fss-npf-field">
            <span class="fss-npf-lbl">{{ form.xdrive.service === 'Google Drive' ? 'Drive 目录 ID' : '存储前缀 / 目录 (remoteFolder)' }}</span>
            <input v-model="form.xdrive.remoteFolder" type="text" class="fss-input" placeholder="fancyss" @input="touch" />
          </label>

          <template v-if="form.xdrive.service === 's3'">
            <label class="fss-npf-field">
              <span class="fss-npf-lbl">S3 Endpoint</span>
              <input v-model="form.xdrive.s3.endpoint" type="text" class="fss-input" placeholder="https://storage.example.com" @input="touch" />
            </label>
            <label class="fss-npf-field">
              <span class="fss-npf-lbl">S3 Bucket</span>
              <input v-model="form.xdrive.s3.bucket" type="text" class="fss-input" placeholder="fancyss" @input="touch" />
            </label>
            <label class="fss-npf-field">
              <span class="fss-npf-lbl">S3 Region（选填）</span>
              <input v-model="form.xdrive.s3.region" type="text" class="fss-input" placeholder="us-east-1" @input="touch" />
            </label>
            <label class="fss-npf-field">
              <span class="fss-npf-lbl">Path style</span>
              <select v-model="form.xdrive.s3.pathStyle" class="fss-select" @change="touch">
                <option value="default">默认</option>
                <option value="true">true</option>
                <option value="false">false</option>
              </select>
            </label>
            <label class="fss-npf-field">
              <span class="fss-npf-lbl">Access Key ID</span>
              <input v-model="form.xdrive.secrets[0]" type="text" class="fss-input fss-mono" @input="touch" />
            </label>
            <label class="fss-npf-field">
              <span class="fss-npf-lbl">Secret Access Key</span>
              <div class="fss-npf-secret">
                <input v-model="form.xdrive.secrets[1]" type="text" class="fss-input fss-mono" :class="{ 'fss-secret-masked': !peekMap.xd_s1 }" v-bind="noAutofillAttrs" @input="touch" />
                <button type="button" class="fss-npf-eye" :title="peekMap.xd_s1 ? '隐藏' : '显示'" @click="togglePeek('xd_s1')">
                  <FssIcon :name="peekMap.xd_s1 ? 'eye-off' : 'eye'" size="sm" />
                </button>
              </div>
            </label>
          </template>

          <template v-else-if="form.xdrive.service === 'Google Drive'">
            <label class="fss-npf-field">
              <span class="fss-npf-lbl">Client ID</span>
              <input v-model="form.xdrive.secrets[0]" type="text" class="fss-input fss-mono" v-bind="noAutofillAttrs" @input="touch" />
            </label>
            <label class="fss-npf-field">
              <span class="fss-npf-lbl">Client Secret</span>
              <div class="fss-npf-secret">
                <input v-model="form.xdrive.secrets[1]" type="text" class="fss-input fss-mono" :class="{ 'fss-secret-masked': !peekMap.gd_s1 }" v-bind="noAutofillAttrs" @input="touch" />
                <button type="button" class="fss-npf-eye" :title="peekMap.gd_s1 ? '隐藏' : '显示'" @click="togglePeek('gd_s1')">
                  <FssIcon :name="peekMap.gd_s1 ? 'eye-off' : 'eye'" size="sm" />
                </button>
              </div>
            </label>
            <label class="fss-npf-field fss-npf-span2">
              <span class="fss-npf-lbl">Refresh Token</span>
              <div class="fss-npf-secret">
                <input v-model="form.xdrive.secrets[2]" type="text" class="fss-input fss-mono" :class="{ 'fss-secret-masked': !peekMap.gd_s2 }" v-bind="noAutofillAttrs" @input="touch" />
                <button type="button" class="fss-npf-eye" :title="peekMap.gd_s2 ? '隐藏' : '显示'" @click="togglePeek('gd_s2')">
                  <FssIcon :name="peekMap.gd_s2 ? 'eye-off' : 'eye'" size="sm" />
                </button>
              </div>
            </label>
          </template>

          <template v-else-if="form.xdrive.service === 'template'">
            <label class="fss-npf-field">
              <span class="fss-npf-lbl">PUT URL</span>
              <input v-model="form.xdrive.template.putUrl" type="text" class="fss-input" @input="touch" />
            </label>
            <label class="fss-npf-field">
              <span class="fss-npf-lbl">GET URL</span>
              <input v-model="form.xdrive.template.getUrl" type="text" class="fss-input" @input="touch" />
            </label>
            <label class="fss-npf-field">
              <span class="fss-npf-lbl">DELETE URL</span>
              <input v-model="form.xdrive.template.deleteUrl" type="text" class="fss-input" @input="touch" />
            </label>
            <label class="fss-npf-field">
              <span class="fss-npf-lbl">LIST URL</span>
              <input v-model="form.xdrive.template.listUrl" type="text" class="fss-input" @input="touch" />
            </label>
            <label class="fss-npf-field fss-npf-span2">
              <span class="fss-npf-lbl">列表名称正则 (namesRegex)</span>
              <input v-model="form.xdrive.template.namesRegex" type="text" class="fss-input fss-mono" @input="touch" />
            </label>
          </template>

          <label class="fss-npf-field">
            <span class="fss-npf-lbl">Mux 并发 (concurrency)</span>
            <input v-model="form.xdrive.muxConcurrency" type="text" class="fss-input fss-mono" placeholder="8" @input="touch" />
          </label>
          <label class="fss-npf-field">
            <span class="fss-npf-lbl">XUDP 并发 (xudpConcurrency)</span>
            <input v-model="form.xdrive.xudpConcurrency" type="text" class="fss-input fss-mono" placeholder="8" @input="touch" />
          </label>
        </template>

        <div class="fss-npf-divider">底层传输安全 (TLS / REALITY)</div>
        <label class="fss-npf-field">
          <span class="fss-npf-lbl"><HintLabel text="传输安全" hint-key="tls_sni_alpn" /></span>
          <select v-model="form.xray_network_security" class="fss-select" @change="touch">
            <option v-for="o in xrayTlsOptions" :key="o.value" :value="o.value">{{ o.label }}</option>
          </select>
          <span v-if="vis.x_drive_on" class="fss-npf-hint">{{ XDRIVE_SECURITY_HINT }}</span>
        </label>

        <label v-if="vis.x_tls_on || vis.x_real_on" class="fss-npf-field">
          <span class="fss-npf-lbl">SNI / serverName</span>
          <input v-model="form.xray_network_security_sni" type="text" maxlength="300" class="fss-input" placeholder="TLS SNI 或 reality serverName" v-bind="noAutofillAttrs" @input="touch" />
        </label>
        <label v-if="vis.x_tls_on || vis.x_real_on" class="fss-npf-field">
          <span class="fss-npf-lbl">fingerprint</span>
          <select v-model="form.xray_fingerprint" class="fss-select" @change="touch">
            <option v-for="o in FINGERPRINT_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
          </select>
        </label>

        <template v-if="vis.x_tls_on">
          <div class="fss-npf-field">
            <span class="fss-npf-lbl">ALPN</span>
            <div class="fss-npf-alpn">
              <label title="xhttp 开启 TLS 且仅勾选 h3 时启用 HTTP/3 (QUIC)"><input v-model="form.xray_network_security_alpn_h3" type="checkbox" @change="touch" /> h3</label>
              <label><input v-model="form.xray_network_security_alpn_h2" type="checkbox" @change="touch" /> h2</label>
              <label><input v-model="form.xray_network_security_alpn_http" type="checkbox" @change="touch" /> http/1.1</label>
            </div>
          </div>
          <div v-if="!vis.x_drive_on" class="fss-npf-field fss-npf-checkrow">
            <label class="fss-npf-check">
              <input v-model="form.xray_network_security_ai" type="checkbox" @change="touch" />
              <HintLabel text="跳过证书验证 (AllowInsecure)" hint-key="allow_insecure" />
            </label>
          </div>
          <label v-if="vis.x_ai_off" class="fss-npf-field">
            <span class="fss-npf-lbl"><HintLabel text="pinnedPeerCertSha256" hint-key="allow_insecure" /></span>
            <input v-model="form.xray_pcs" type="text" maxlength="300" class="fss-input fss-mono" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" />
          </label>
          <label v-if="vis.x_ai_off" class="fss-npf-field">
            <span class="fss-npf-lbl">verifyPeerCertByName</span>
            <input v-model="form.xray_vcn" type="text" maxlength="300" class="fss-input" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" />
          </label>
        </template>

        <template v-if="vis.x_real_on">
          <label class="fss-npf-field fss-npf-span2">
            <span class="fss-npf-lbl"><HintLabel text="publicKey" hint-key="reality" /></span>
            <div class="fss-npf-secret">
              <input
                v-model="form.xray_publickey"
                type="text"
                maxlength="300"
                class="fss-input fss-mono"
                :class="{ 'fss-secret-masked': !peekMap.x_pbk }"
                placeholder="填写 REALITY 公钥"
                v-bind="noAutofillAttrs"
                @input="touch"
              />
              <button type="button" class="fss-npf-eye" :title="peekMap.x_pbk ? '隐藏' : '显示'" @click="togglePeek('x_pbk')">
                <FssIcon :name="peekMap.x_pbk ? 'eye-off' : 'eye'" size="sm" />
              </button>
            </div>
          </label>
          <label class="fss-npf-field">
            <span class="fss-npf-lbl">shortId</span>
            <input v-model="form.xray_shortid" type="text" maxlength="100" class="fss-input fss-mono" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" />
          </label>
          <label class="fss-npf-field">
            <span class="fss-npf-lbl">spiderX</span>
            <input v-model="form.xray_spiderx" type="text" maxlength="200" class="fss-input fss-mono" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" />
          </label>
          <div class="fss-npf-field fss-npf-checkrow">
            <label class="fss-npf-check">
              <input v-model="form.xray_show" type="checkbox" @change="touch" />
              <span>REALITY 调试输出 (show)</span>
            </label>
          </div>
        </template>
      </template>

      <!-- Trojan -->
      <template v-if="vis.trojan_on">
        <label class="fss-npf-field fss-npf-span2">
          <span class="fss-npf-lbl">Trojan 密码</span>
          <div class="fss-npf-secret">
            <input
              v-model="form.trojan_uuid"
              type="text"
              maxlength="300"
              class="fss-input fss-mono"
              :class="{ 'fss-secret-masked': !peekMap.tj_pass }"
              v-bind="noAutofillAttrs"
              @input="touch"
            />
            <button type="button" class="fss-npf-eye" :title="peekMap.tj_pass ? '隐藏' : '显示'" @click="togglePeek('tj_pass')">
              <FssIcon :name="peekMap.tj_pass ? 'eye-off' : 'eye'" size="sm" />
            </button>
          </div>
        </label>
        <label class="fss-npf-field">
          <span class="fss-npf-lbl"><HintLabel text="SNI" hint-key="tls_sni_alpn" /></span>
          <input v-model="form.trojan_sni" type="text" maxlength="300" class="fss-input" v-bind="noAutofillAttrs" @input="touch" />
        </label>
        <div class="fss-npf-field">
          <span class="fss-npf-lbl">ALPN</span>
          <div class="fss-npf-alpn">
            <label><input v-model="form.trojan_alpn_h3" type="checkbox" @change="touch" /> h3</label>
            <label><input v-model="form.trojan_alpn_h2" type="checkbox" @change="touch" /> h2</label>
            <label><input v-model="form.trojan_alpn_http" type="checkbox" @change="touch" /> http/1.1</label>
          </div>
        </div>
        <div class="fss-npf-field fss-npf-checkrow">
          <label class="fss-npf-check">
            <input v-model="form.trojan_ai" type="checkbox" @change="touch" />
            <HintLabel text="跳过证书验证 (AllowInsecure)" hint-key="allow_insecure" />
          </label>
        </div>
        <div class="fss-npf-field fss-npf-checkrow">
          <label class="fss-npf-check">
            <input v-model="form.trojan_tfo" type="checkbox" @change="touch" />
            <span>TCP Fast Open</span>
          </label>
        </div>
        <label v-if="vis.trojan_ai_off" class="fss-npf-field">
          <span class="fss-npf-lbl">pinnedPeerCertSha256</span>
          <input v-model="form.trojan_pcs" type="text" maxlength="300" class="fss-input fss-mono" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" />
        </label>
        <label v-if="vis.trojan_ai_off" class="fss-npf-field">
          <span class="fss-npf-lbl">verifyPeerCertByName</span>
          <input v-model="form.trojan_vcn" type="text" maxlength="300" class="fss-input" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" />
        </label>
      </template>
    </div>

    <!-- V2Ray Custom JSON -->
    <div v-if="vis.v_json_on" class="fss-npf-json-block">
      <div class="fss-npf-json-head">
        <span class="fss-npf-lbl"><HintLabel text="V2Ray JSON 配置" hint-key="use_json" /></span>
        <button type="button" class="fss-btn fss-btn--xs" @click="formatJsonField('v2ray_json')">格式化</button>
      </div>
      <JsonCodeEditor
        v-model="form.v2ray_json"
        :rows="12"
        :allow-empty="false"
        placeholder="填入标准或压缩的 V2Ray JSON 配置（需包含 outbound / outbounds）"
        aria-label="V2Ray JSON 配置"
        @input="touch"
      />
    </div>

    <!-- Xray Custom JSON -->
    <div v-if="vis.x_json_on" class="fss-npf-json-block">
      <div class="fss-npf-json-head">
        <span class="fss-npf-lbl"><HintLabel text="Xray JSON 配置" hint-key="use_json" /></span>
        <div class="fss-npf-json-acts">
          <button type="button" class="fss-btn fss-btn--xs" @click="insertSample('xray_json', 'xdrive')">XDRIVE 示例</button>
          <button type="button" class="fss-btn fss-btn--xs" @click="insertSample('xray_json', 'socks5')">SOCKS5 示例</button>
          <button type="button" class="fss-btn fss-btn--xs" @click="formatJsonField('xray_json')">格式化</button>
        </div>
      </div>
      <JsonCodeEditor
        v-model="form.xray_json"
        :rows="12"
        :allow-empty="false"
        placeholder="填入标准或压缩的 Xray JSON 配置（需包含 outbound / outbounds）"
        aria-label="Xray JSON 配置"
        @input="touch"
      />
    </div>

    <!-- NaïveProxy -->
    <div v-if="vis.naive_on" class="fss-npf-grid">
      <label class="fss-npf-field">
        <span class="fss-npf-lbl">NaïveProxy 协议</span>
        <select v-model="form.naive_prot" class="fss-select" @change="touch">
          <option v-for="p in NAIVE_PROT_OPTIONS" :key="p" :value="p">{{ p }}</option>
        </select>
      </label>
      <label class="fss-npf-field">
        <span class="fss-npf-lbl">服务器</span>
        <input v-model="form.naive_server" type="text" maxlength="300" class="fss-input" v-bind="noAutofillAttrs" @input="touch" />
      </label>
      <label class="fss-npf-field">
        <span class="fss-npf-lbl">端口</span>
        <input v-model="form.naive_port" type="text" maxlength="20" class="fss-input fss-mono" placeholder="443" v-bind="noAutofillAttrs" @input="touch" />
      </label>
      <label class="fss-npf-field">
        <span class="fss-npf-lbl">账户</span>
        <input v-model="form.naive_user" type="text" maxlength="300" class="fss-input" placeholder="原文填写，不含冒号" v-bind="noAutofillAttrs" @input="touch" />
      </label>
      <label class="fss-npf-field fss-npf-span2">
        <span class="fss-npf-lbl">密码</span>
        <div class="fss-npf-secret">
          <input v-model="form.naive_pass" type="text" maxlength="300" class="fss-input" :class="{ 'fss-secret-masked': !peekMap.naive_p }" v-bind="noAutofillAttrs" @input="touch" />
          <button type="button" class="fss-npf-eye" :title="peekMap.naive_p ? '隐藏' : '显示'" @click="togglePeek('naive_p')">
            <FssIcon :name="peekMap.naive_p ? 'eye-off' : 'eye'" size="sm" />
          </button>
        </div>
      </label>
    </div>

    <!-- TUIC -->
    <div v-if="vis.tuic_on" class="fss-npf-json-block">
      <div class="fss-npf-json-head">
        <span class="fss-npf-lbl"><HintLabel text="TUIC 客户端 JSON" hint-key="tuic_json" /></span>
        <div class="fss-npf-json-acts">
          <button type="button" class="fss-btn fss-btn--xs" @click="insertSample('tuic_json', 'tuic-relay')">relay 示例</button>
          <button type="button" class="fss-btn fss-btn--xs" @click="insertSample('tuic_json', 'tuic-v2')">2.x 示例</button>
          <button type="button" class="fss-btn fss-btn--xs" @click="insertSample('tuic_json', 'tuic-v2-ech')">2.x ECH 示例</button>
          <button type="button" class="fss-btn fss-btn--xs" @click="formatJsonField('tuic_json')">格式化</button>
        </div>
      </div>
      <JsonCodeEditor
        v-model="form.tuic_json"
        :rows="11"
        :allow-empty="false"
        placeholder="兼容 relay 和 2.x 顶层 server / tls / backend；ECHConfigList 建议使用路由器绝对路径。"
        aria-label="TUIC 客户端 JSON"
        @input="touch"
      />
    </div>

    <!-- Hysteria2 -->
    <div v-if="vis.hy2_on" class="fss-npf-grid">
      <label class="fss-npf-field">
        <span class="fss-npf-lbl">服务器</span>
        <input v-model="form.hy2_server" type="text" maxlength="300" class="fss-input" v-bind="noAutofillAttrs" @input="touch" />
      </label>
      <label class="fss-npf-field">
        <span class="fss-npf-lbl"><HintLabel text="端口（支持跳跃如 443,5000-5010）" hint-key="hy2_ports" /></span>
        <input v-model="form.hy2_port" type="text" maxlength="300" class="fss-input fss-mono" placeholder="443" v-bind="noAutofillAttrs" @input="touch" />
      </label>
      <label class="fss-npf-field">
        <span class="fss-npf-lbl">认证密码</span>
        <div class="fss-npf-secret">
          <input v-model="form.hy2_pass" type="text" maxlength="300" class="fss-input" :class="{ 'fss-secret-masked': !peekMap.hy2_p }" v-bind="noAutofillAttrs" @input="touch" />
          <button type="button" class="fss-npf-eye" :title="peekMap.hy2_p ? '隐藏' : '显示'" @click="togglePeek('hy2_p')">
            <FssIcon :name="peekMap.hy2_p ? 'eye-off' : 'eye'" size="sm" />
          </button>
        </div>
      </label>
      <label class="fss-npf-field">
        <span class="fss-npf-lbl">跳转间隔（秒）</span>
        <input v-model="form.hy2_hop_interval" type="text" maxlength="10" class="fss-input fss-mono" placeholder="默认 30，最小 5" v-bind="noAutofillAttrs" @input="touch" />
      </label>
      <label class="fss-npf-field">
        <span class="fss-npf-lbl">最大上行 (Mbps)</span>
        <input v-model="form.hy2_up" type="text" maxlength="64" class="fss-input fss-mono" placeholder="留空按 BBR/默认" v-bind="noAutofillAttrs" @input="touch" />
      </label>
      <label class="fss-npf-field">
        <span class="fss-npf-lbl">最大下行 (Mbps)</span>
        <input v-model="form.hy2_dl" type="text" maxlength="64" class="fss-input fss-mono" placeholder="留空按 BBR/默认" v-bind="noAutofillAttrs" @input="touch" />
      </label>
      <label class="fss-npf-field">
        <span class="fss-npf-lbl">拥塞控制 (congestion)</span>
        <select v-model="form.hy2_cg" class="fss-select" @change="touch">
          <option v-for="c in HY2_CONGESTION_OPTIONS" :key="c" :value="c">{{ c }}</option>
        </select>
      </label>
      <label class="fss-npf-field">
        <span class="fss-npf-lbl">SNI（域名）</span>
        <input v-model="form.hy2_sni" type="text" maxlength="300" class="fss-input" v-bind="noAutofillAttrs" @input="touch" />
      </label>
      <label class="fss-npf-field">
        <span class="fss-npf-lbl">混淆类型</span>
        <select v-model="form.hy2_obfs" class="fss-select" @change="touch">
          <option v-for="o in HY2_OBFS_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
        </select>
      </label>
      <label v-if="vis.hy2_obfs_on" class="fss-npf-field">
        <span class="fss-npf-lbl">混淆密码</span>
        <div class="fss-npf-secret">
          <input v-model="form.hy2_obfs_pass" type="text" maxlength="300" class="fss-input" :class="{ 'fss-secret-masked': !peekMap.hy2_op }" v-bind="noAutofillAttrs" @input="touch" />
          <button type="button" class="fss-npf-eye" :title="peekMap.hy2_op ? '隐藏' : '显示'" @click="togglePeek('hy2_op')">
            <FssIcon :name="peekMap.hy2_op ? 'eye-off' : 'eye'" size="sm" />
          </button>
        </div>
      </label>
      <div class="fss-npf-field">
        <span class="fss-npf-lbl"><HintLabel text="FinalMask（选填）" hint-key="finalmask" /></span>
        <button
          type="button"
          class="fss-btn fss-btn--xs"
          :class="{ 'is-has-val': Boolean(form.hy2_fm) }"
          @click="openJsonObjectModal('hy2_fm', 'Hysteria2 FinalMask', '查看或自定义 Hysteria2 底层 UDP FinalMask JSON（留空自动生成）。', true)"
        >
          {{ form.hy2_fm ? '已自定义 FinalMask ✓' : '查看 / 自定义 FinalMask' }}
        </button>
      </div>
      <div class="fss-npf-field fss-npf-checkrow">
        <label class="fss-npf-check"><input v-model="form.hy2_tfo" type="checkbox" @change="touch" /> <span>TCP Fast Open</span></label>
        <label class="fss-npf-check"><input v-model="form.hy2_ai" type="checkbox" @change="touch" /> <HintLabel text="允许不安全" hint-key="allow_insecure" /></label>
      </div>
      <label v-if="vis.hy2_ai_off" class="fss-npf-field">
        <span class="fss-npf-lbl">pinnedPeerCertSha256</span>
        <input v-model="form.hy2_pcs" type="text" maxlength="300" class="fss-input fss-mono" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" />
      </label>
      <label v-if="vis.hy2_ai_off" class="fss-npf-field">
        <span class="fss-npf-lbl">verifyPeerCertByName</span>
        <input v-model="form.hy2_vcn" type="text" maxlength="300" class="fss-input" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" />
      </label>
    </div>

    <!-- AnyTLS -->
    <div v-if="vis.anytls_on" class="fss-npf-grid">
      <label class="fss-npf-field">
        <span class="fss-npf-lbl">服务器</span>
        <input v-model="form.anytls_server" type="text" maxlength="300" class="fss-input" v-bind="noAutofillAttrs" @input="touch" />
      </label>
      <label class="fss-npf-field">
        <span class="fss-npf-lbl">端口</span>
        <input v-model="form.anytls_port" type="text" maxlength="30" class="fss-input fss-mono" placeholder="443" v-bind="noAutofillAttrs" @input="touch" />
      </label>
      <label class="fss-npf-field">
        <span class="fss-npf-lbl">认证密码</span>
        <div class="fss-npf-secret">
          <input v-model="form.anytls_pass" type="text" maxlength="300" class="fss-input" :class="{ 'fss-secret-masked': !peekMap.any_p }" v-bind="noAutofillAttrs" @input="touch" />
          <button type="button" class="fss-npf-eye" :title="peekMap.any_p ? '隐藏' : '显示'" @click="togglePeek('any_p')">
            <FssIcon :name="peekMap.any_p ? 'eye-off' : 'eye'" size="sm" />
          </button>
        </div>
      </label>
      <label class="fss-npf-field">
        <span class="fss-npf-lbl">SNI（域名）</span>
        <input v-model="form.anytls_sni" type="text" maxlength="300" class="fss-input" v-bind="noAutofillAttrs" @input="touch" />
      </label>
      <div class="fss-npf-field fss-npf-checkrow">
        <label class="fss-npf-check">
          <input v-model="form.anytls_ai" type="checkbox" @change="touch" />
          <HintLabel text="允许不安全（跳过证书验证）" hint-key="allow_insecure" />
        </label>
      </div>
    </div>

    <!-- SOCKS5 -->
    <div v-if="vis.socks5_form_on" class="fss-npf-grid">
      <label class="fss-npf-field fss-npf-span2">
        <span class="fss-npf-lbl"><HintLabel text="服务器地址（支持粘贴 ip:port:user:pass 或 socks5://...）" hint-key="socks5_chain" /></span>
        <input
          v-model="form.socks_server"
          type="text"
          maxlength="253"
          class="fss-input"
          placeholder="IP 或域名，支持粘贴 ip:port:user:pass 或 socks5://..."
          v-bind="noAutofillAttrs"
          @input="onSocksQuickPaste"
        />
      </label>
      <label class="fss-npf-field">
        <span class="fss-npf-lbl">服务器端口</span>
        <input v-model="form.socks_port" type="text" maxlength="10" class="fss-input fss-mono" placeholder="1080" v-bind="noAutofillAttrs" @input="touch" />
      </label>
      <label class="fss-npf-field">
        <span class="fss-npf-lbl">用户名（选填）</span>
        <input v-model="form.socks_user" type="text" maxlength="256" class="fss-input" placeholder="无认证请留空" v-bind="noAutofillAttrs" @input="touch" />
      </label>
      <label class="fss-npf-field fss-npf-span2">
        <span class="fss-npf-lbl">密码（选填）</span>
        <div class="fss-npf-secret">
          <input v-model="form.socks_pass" type="text" maxlength="256" class="fss-input" :class="{ 'fss-secret-masked': !peekMap.s5_p }" placeholder="无认证请留空" v-bind="noAutofillAttrs" @input="touch" />
          <button type="button" class="fss-npf-eye" :title="peekMap.s5_p ? '隐藏' : '显示'" @click="togglePeek('s5_p')">
            <FssIcon :name="peekMap.s5_p ? 'eye-off' : 'eye'" size="sm" />
          </button>
        </div>
        <span class="fss-npf-hint">建议作为「链式代理」落地节点配合前置加密节点使用；UDP 连通性取决于服务端是否开启 UDP Associate。</span>
      </label>
    </div>

    <!-- Chain Proxy -->
    <div v-if="vis.chain_on" class="fss-npf-grid">
      <label class="fss-npf-field fss-npf-span2">
        <span class="fss-npf-lbl"><HintLabel text="前置节点（中转 / 入口）" hint-key="chain_proxy" /></span>
        <select v-model="form.chain_relay_id" class="fss-select" @change="touch">
          <option value="">— 请选择前置中转节点 —</option>
          <optgroup v-for="grp in relayOptionGroups" :key="grp.label" :label="`${grp.label} (${grp.items.length})`">
            <option v-for="n in grp.items" :key="n.id" :value="n.id" :disabled="Boolean(n.disabledReason)">
              {{ n.label }}{{ n.disabledReason ? ` (${n.disabledReason})` : '' }}
            </option>
          </optgroup>
        </select>
      </label>
      <label class="fss-npf-field fss-npf-span2">
        <span class="fss-npf-lbl"><HintLabel text="落地节点（出口 / 目标）" hint-key="chain_proxy" /></span>
        <select v-model="form.chain_landing_id" class="fss-select" @change="touch">
          <option value="">— 请选择落地出口节点 —</option>
          <optgroup v-for="grp in landingOptionGroups" :key="grp.label" :label="`${grp.label} (${grp.items.length})`">
            <option v-for="n in grp.items" :key="n.id" :value="n.id" :disabled="Boolean(n.disabledReason)">
              {{ n.label }}{{ n.disabledReason ? ` (${n.disabledReason})` : '' }}
            </option>
          </optgroup>
        </select>
      </label>
      <div class="fss-npf-span2 fss-chain-preview">
        <div class="fss-chain-hop">路由器</div>
        <span class="fss-chain-arrow">→</span>
        <div class="fss-chain-hop" :class="{ 'is-set': Boolean(selectedRelay) }">
          {{ selectedRelay ? selectedRelay.name : '未选前置' }}
        </div>
        <span class="fss-chain-arrow">→</span>
        <div class="fss-chain-hop" :class="{ 'is-set': Boolean(selectedLanding) }">
          {{ selectedLanding ? selectedLanding.name : '未选落地' }}
        </div>
        <span class="fss-chain-arrow">→</span>
        <div class="fss-chain-hop">目标网站</div>
      </div>
      <div v-if="chainLandingIsQuic" class="fss-npf-span2 fss-npf-hint">
        ℹ️ 落地节点为 UDP/QUIC 协议（如 Hysteria2 / HTTP3），请确认前置节点支持稳定 UDP 转发。
      </div>
    </div>

    <!-- Inline JSON Object Sub-Modal (XHTTP extra / FinalMask / Hy2 FinalMask) -->
    <div v-if="jsonSubModal.open" class="fss-submask" @click.self="jsonSubModal.open = false">
      <div class="fss-submodal" role="dialog" aria-modal="true" :aria-label="jsonSubModal.title">
        <div class="fss-subhead">
          <strong>{{ jsonSubModal.title }}</strong>
          <button type="button" class="fss-icon-btn" aria-label="关闭" @click="jsonSubModal.open = false">
            <FssIcon name="x" size="sm" />
          </button>
        </div>
        <div class="fss-subbody">
          <p v-if="jsonSubModal.help" class="fss-subhelp">{{ jsonSubModal.help }}</p>
          <JsonCodeEditor
            v-model="jsonSubModal.text"
            :rows="10"
            placeholder="{}"
            :aria-label="jsonSubModal.title"
            @input="jsonSubModal.error = ''"
          />
          <div v-if="jsonSubModal.error" class="fss-suberr" role="alert">{{ jsonSubModal.error }}</div>
        </div>
        <div class="fss-subfoot">
          <button v-if="jsonSubModal.isHy2Fm" type="button" class="fss-btn fss-btn--xs" @click="resetHy2FmSubModal">恢复自动生成</button>
          <button type="button" class="fss-btn fss-btn--xs" @click="jsonSubModal.text = ''; jsonSubModal.error = ''">清空</button>
          <button type="button" class="fss-btn fss-btn--xs" @click="jsonSubModal.open = false">取消</button>
          <button type="button" class="fss-btn fss-btn--primary fss-btn--xs" @click="saveJsonSubModal">确定</button>
        </div>
      </div>
    </div>
  </div>
</template>

<style scoped>
.fss-npf { display: flex; flex-direction: column; gap: 10px; }
.fss-npf-warn {
  padding: 9px 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-warn-border);
  background: var(--fss-warn-soft);
  color: var(--fss-warn-text);
  font-size: 11.5px;
  line-height: 1.5;
  display: flex;
  flex-direction: column;
  gap: 4px;
}
.fss-npf-warn-head { font-weight: 600; }

.fss-npf-toggles {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  flex-wrap: wrap;
  padding: 7px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}

.fss-npf-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 9px 12px;
}
.fss-npf-span2 { grid-column: 1 / -1; }
.fss-npf-divider {
  grid-column: 1 / -1;
  font-size: 11px;
  font-weight: 600;
  color: var(--fss-text-3);
  padding-top: 6px;
  border-top: 1px dashed var(--fss-border);
  letter-spacing: 0.02em;
}
.fss-npf-field {
  display: flex;
  flex-direction: column;
  gap: 4px;
  min-width: 0;
}
.fss-npf-field :is(.fss-input, .fss-select) { width: 100%; min-width: 0; }
.fss-npf-lbl { font-size: 11.5px; color: var(--fss-text-2); }
.fss-npf-hint { font-size: 11px; color: var(--fss-text-3); line-height: 1.4; }
.fss-npf-inline { display: flex; align-items: center; gap: 6px; }
.fss-npf-inline .fss-select { flex: 1; }
.fss-npf-secret { position: relative; display: flex; align-items: center; }
.fss-npf-secret .fss-input { padding-right: 30px; }
.fss-npf-eye {
  position: absolute;
  right: 3px;
  top: 50%;
  transform: translateY(-50%);
  width: 24px;
  height: 24px;
  border: 0;
  border-radius: var(--fss-radius-sm);
  background: transparent;
  color: var(--fss-text-3);
  cursor: pointer;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  padding: 0;
  transition: color 0.14s ease, background 0.14s ease;
}
.fss-npf-eye:hover { color: var(--fss-brand-text); background: var(--fss-brand-soft); }

.fss-npf-checkrow {
  flex-direction: row;
  align-items: center;
  flex-wrap: wrap;
  gap: 12px;
  padding-top: 16px;
}
.fss-npf-check {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 12px;
  color: var(--fss-text);
  cursor: pointer;
  user-select: none;
}
.fss-npf-check input { accent-color: var(--fss-brand); margin: 0; }
.fss-npf-alpn {
  display: flex;
  align-items: center;
  gap: 12px;
  min-height: 28px;
  font-size: 12px;
  color: var(--fss-text);
}
.fss-npf-alpn label { display: inline-flex; align-items: center; gap: 4px; cursor: pointer; }
.fss-npf-alpn input { accent-color: var(--fss-brand); margin: 0; }
.is-has-val { border-color: var(--fss-direct-border) !important; color: var(--fss-direct-text) !important; }

.fss-npf-json-block { display: flex; flex-direction: column; gap: 6px; }
.fss-npf-json-head { display: flex; align-items: center; justify-content: space-between; gap: 8px; flex-wrap: wrap; }
.fss-npf-json-acts { display: flex; align-items: center; gap: 5px; flex-wrap: wrap; }
.fss-npf-ta { min-height: 190px; font-size: 11.5px; }

.fss-chain-preview {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 8px;
  flex-wrap: wrap;
  padding: 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px dashed var(--fss-border-strong);
  background: var(--fss-surface-2);
  font-size: 12px;
}
.fss-chain-hop {
  padding: 4px 10px;
  border-radius: var(--fss-radius-pill);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  color: var(--fss-text-2);
  max-width: 190px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.fss-chain-hop.is-set {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
}
.fss-chain-arrow { color: var(--fss-text-3); font-weight: 700; }

.fss-submask {
  position: fixed;
  inset: 0;
  z-index: 100040;
  background: var(--fss-mask);
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 14px;
}
.fss-submodal {
  width: min(560px, 95vw);
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-modal-border, var(--fss-brand-border));
  background: var(--fss-modal-bg);
  box-shadow: var(--fss-modal-shadow);
  overflow: hidden;
}
.fss-subhead {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 10px 14px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  font-size: 13px;
}
.fss-subbody { padding: 12px 14px; display: flex; flex-direction: column; gap: 8px; }
.fss-subhelp { margin: 0; font-size: 11.5px; color: var(--fss-text-2); }
.fss-subta { min-height: 170px; }
.fss-suberr { font-size: 11.5px; color: var(--fss-block-text); }
.fss-subfoot {
  display: flex;
  align-items: center;
  justify-content: flex-end;
  gap: 6px;
  padding: 9px 14px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}

@container (max-width: 540px) {
  .fss-npf-grid { grid-template-columns: minmax(0, 1fr); }
  .fss-npf-checkrow { padding-top: 4px; }
}
@media (max-width: 560px) {
  .fss-npf-grid { grid-template-columns: minmax(0, 1fr); }
  .fss-npf-checkrow { padding-top: 4px; }
}
</style>
