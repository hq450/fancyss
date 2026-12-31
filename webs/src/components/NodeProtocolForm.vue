<script setup>
import { ref, computed, inject } from 'vue';
import FssIcon from './FssIcon.vue';
import HintLabel from './HintLabel.vue';
import JsonCodeEditor from './JsonCodeEditor.vue';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';
import {
  FINGERPRINT_OPTIONS,
  GRPC_MODE_OPTIONS,
  HEAD_KCP_OPTIONS,
  HEAD_TCP_OPTIONS,
  HY2_CONGESTION_OPTIONS,
  HY2_OBFS_OPTIONS,
  MIERU_HANDSHAKE_OPTIONS,
  MIERU_MUX_OPTIONS,
  MIERU_TRANSPORT_OPTIONS,
  NAIVE_PROT_OPTIONS,
  SS_METHODS,
  SS_OBFS_OPTIONS,
  SSR_OBFS,
  SSR_PROTOCOLS,
  V2RAY_NETWORK_OPTIONS,
  V2RAY_SECURITY_OPTIONS,
  V2RAY_TLS_OPTIONS,
  XDRIVE_SERVICE_OPTIONS,
  XHTTP_MODE_OPTIONS,
  XRAY_FLOW_OPTIONS,
  XRAY_NETWORK_OPTIONS,
  XRAY_TLS_OPTIONS,
  buildHy2BaseFinalmask,
  buildSampleJson,
  buildSocks5XrayJson,
  buildWireGuardXrayJson,
  buildXdriveXrayJson,
  compactNodeJson,
  computeProtocolVisibility,
  computeProtocolWarnings,
  parseSocks5QuickString,
  parseSocks5XrayJson,
  parseWireGuardConf,
  parseWireGuardXrayJson,
  parseXdriveFromXrayJson,
  prettyNodeJson,
  removedXrayFlow,
  removedXrayTransport,
} from '../shunt/node-form-schema.js';

const props = defineProps({
  form: { type: Object, required: true },
  context: { type: String, default: 'modal' }, // 'modal' | 'account'
  chainCandidates: { type: Object, default: () => ({ relays: [], landings: [] }) },
  chainLatency: { type: String, default: '' },
  cfgErr: { type: Object, default: null },
});

const emit = defineEmits(['dirty', 'autofill-name']);

const displayIndexMap = inject('fssDisplayIndexMap', ref(new Map()));
const skin = inject('fssSkin', ref('ASUSWRT'));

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
const jsonSubModalRef = ref(null);
const { modalStyle: jsonSubModalStyle } = usePluginModalPosition(
  () => jsonSubModal.value.open,
  jsonSubModalRef,
  {
    fallbackWidth: 560,
    matchViewportWidth: false,
    verticalAnchor: 'center',
    maxHeightRatio: 0.88,
  }
);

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
  } else if (f.flag === 'wireguard') {
    if (f.xray_use_json) {
      const built = buildWireGuardXrayJson(f);
      if (built.ok) f.xray_json = built.json;
    } else if (String(f.xray_json || '').trim()) {
      const parsed = parseWireGuardXrayJson(f.xray_json);
      if (parsed && parsed.isSimple) {
        f.wg_server = parsed.server;
        f.wg_port = parsed.port || '51820';
        f.wg_secret_key = parsed.secretKey;
        f.wg_public_key = parsed.publicKey;
        f.wg_psk = parsed.psk;
        f.wg_address = parsed.address || '10.0.0.2/32';
        f.wg_reserved = parsed.reserved;
        f.wg_mtu = parsed.mtu;
        f.wg_keepalive = parsed.keepalive;
        f.wg_allowed_ips = parsed.allowedIPs;
        f.wg_remote_dns = parsed.remoteDns;
        f.wg_fm = parsed.fm;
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

const wgConfPasteOpen = ref(false);
const wgConfPasteText = ref('');
const wgConfPasteError = ref('');

function applyWgConfPaste() {
  const parsed = parseWireGuardConf(wgConfPasteText.value);
  if (!parsed) {
    wgConfPasteError.value = '未能识别为有效的 WireGuard .conf 配置（需包含 [Interface] PrivateKey 与 [Peer] PublicKey / Endpoint）。';
    return;
  }
  const f = props.form;
  f.wg_server = parsed.server;
  f.wg_port = parsed.port || '51820';
  f.wg_secret_key = parsed.secretKey;
  f.wg_public_key = parsed.publicKey;
  f.wg_psk = parsed.psk;
  f.wg_address = parsed.address || '10.0.0.2/32';
  f.wg_reserved = parsed.reserved;
  f.wg_mtu = parsed.mtu;
  f.wg_keepalive = parsed.keepalive;
  f.wg_allowed_ips = parsed.allowedIPs;
  f.wg_remote_dns = parsed.remoteDns;
  if (parsed.name && !String(f.name || '').trim()) {
    emit('autofill-name', parsed.name.slice(0, 64));
  }
  wgConfPasteText.value = '';
  wgConfPasteError.value = '';
  wgConfPasteOpen.value = false;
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

// TUIC JSON editor: default 16 rows, auto-grows to actual line count when <= 20, caps at 20 rows
const tuicJsonRows = computed(() => {
  const raw = String(props.form.tuic_json || '');
  if (!raw) return 16;
  const count = raw.split('\n').length;
  return Math.min(20, Math.max(16, count));
});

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
const chainLandingIsQuic = computed(() =>
  Boolean(selectedLanding.value?.isQuicUdp || String(selectedLanding.value?.typeLabel || '').toLowerCase().includes('wireguard'))
);

function getChainProtoClass(node) {
  if (!node) return 'is-empty';
  const lbl = String(node.typeLabel || '').toLowerCase();
  if (lbl.includes('hy2') || lbl.includes('hysteria')) return 'proto-hy2';
  if (lbl.includes('socks')) return 'proto-socks5';
  if (lbl.includes('anytls')) return 'proto-anytls';
  if (lbl.includes('mieru')) return 'proto-mieru';
  if (lbl.includes('wireguard')) return 'proto-wireguard';
  if (lbl.includes('tuic')) return 'proto-tuic';
  if (lbl.includes('naive') || lbl.includes('naïve')) return 'proto-naive';
  if (lbl.includes('trojan')) return 'proto-trojan';
  if (lbl.includes('vless') || lbl.includes('xray')) return 'proto-vless';
  if (lbl.includes('vmess') || lbl.includes('v2ray')) return 'proto-vmess';
  if (lbl.includes('ssr')) return 'proto-ssr';
  if (lbl.includes('ss')) return 'proto-ss';
  return 'proto-default';
}

function parseChainLat(raw) {
  const s = String(raw || '').trim();
  if (!s || s === 'testing') return null;
  const m = s.match(/^(\d+(?:\.\d+)?)\s*(?:ms)?$/i);
  if (m) {
    const ms = Math.round(Number(m[1]));
    return {
      text: `${ms} ms`,
      cls: ms <= 200 ? 'lat-fast' : (ms <= 500 ? 'lat-mid' : 'lat-slow'),
    };
  }
  if (/failed|timeout|error/i.test(s)) return { text: s, cls: 'lat-slow' };
  return { text: s, cls: '' };
}

const relayLatInfo = computed(() => parseChainLat(selectedRelay.value?.latency));
const landingLatInfo = computed(() => parseChainLat(selectedLanding.value?.latency));
const targetLatInfo = computed(() => parseChainLat(props.chainLatency));
</script>

<template>
  <div class="fss-npf">
    <!-- Opening Connection Band + Optional JSON Mode Switch Row (V2Ray / Xray / Account SOCKS5 / SS / SSR / Trojan) -->
    <template v-if="vis.v2ray_on || vis.xray_json_toggle_on || vis.basic_server_on">
      <div class="fss-kv-band">
        <span class="fss-kv-band-left">节点连接参数</span>
      </div>

      <div v-if="vis.v2ray_on || vis.xray_json_toggle_on" class="fss-kv-row">
        <div class="fss-kv-key">配置模式</div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <label v-if="vis.v2ray_on" class="fss-npf-check">
              <input v-model="form.v2ray_use_json" type="checkbox" @change="touch" />
              <HintLabel text="使用自定义 V2Ray JSON 配置" hint-key="use_json" />
            </label>
            <label v-if="vis.xray_json_toggle_on" class="fss-npf-check">
              <input v-model="form.xray_use_json" type="checkbox" @change="onXrayUseJsonToggle" />
              <HintLabel text="使用自定义 Xray JSON 配置" hint-key="use_json" />
            </label>
          </div>
        </div>
      </div>
    </template>

    <!-- Common Basic Server / Port / Password / Method -->
    <template v-if="vis.basic_server_on">
      <div class="fss-kv-row">
        <div class="fss-kv-key">服务器地址</div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <input v-model="form.server" type="text" maxlength="253" class="fss-input fss-ctrl-auto" placeholder="域名或 IP" v-bind="noAutofillAttrs" @input="touch" />
          </div>
        </div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">服务器端口</div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <input v-model="form.port" type="text" maxlength="100" class="fss-input fss-mono fss-ctrl-auto" placeholder="443" v-bind="noAutofillAttrs" @input="touch" />
          </div>
        </div>
      </div>

      <template v-if="vis.basic_pass_on">
        <div class="fss-kv-row">
          <div class="fss-kv-key">密码</div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <div class="fss-npf-secret fss-ctrl-auto">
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
            </div>
          </div>
        </div>
        <div class="fss-kv-row">
          <div class="fss-kv-key">加密方式</div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <select v-model="form.method" class="fss-select fss-ctrl-auto" @change="touch">
                <option v-for="m in ssMethodOptions" :key="m" :value="m">{{ m }}</option>
              </select>
            </div>
          </div>
        </div>
      </template>

      <!-- SS obfs -->
      <template v-if="vis.ss_obfs_allowed">
        <div class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel text="混淆 (obfs)" hint-key="ss_obfs" /></div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <select v-model="form.ss_obfs" class="fss-select fss-ctrl-auto" @change="touch">
                <option v-for="o in SS_OBFS_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
              </select>
            </div>
          </div>
        </div>
        <div v-if="vis.ss_obfs_host_on" class="fss-kv-row">
          <div class="fss-kv-key">混淆主机名 (obfs-host)</div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <input v-model="form.ss_obfs_host" type="text" maxlength="300" class="fss-input fss-ctrl-auto" placeholder="bing.com" v-bind="noAutofillAttrs" @input="touch" />
            </div>
          </div>
        </div>
      </template>

      <!-- SSR -->
      <template v-if="vis.ssr_on">
        <div class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel text="协议 (protocol)" hint-key="ssr_param" /></div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <select v-model="form.rss_protocol" class="fss-select fss-ctrl-auto" @change="touch">
                <option v-for="p in SSR_PROTOCOLS" :key="p" :value="p">{{ p }}</option>
              </select>
            </div>
          </div>
        </div>
        <div class="fss-kv-row">
          <div class="fss-kv-key">协议参数 (protocol_param)</div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <div class="fss-npf-secret fss-ctrl-auto">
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
            </div>
          </div>
        </div>
        <div class="fss-kv-row">
          <div class="fss-kv-key">混淆 (obfs)</div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <select v-model="form.rss_obfs" class="fss-select fss-ctrl-auto" @change="touch">
                <option v-for="o in SSR_OBFS" :key="o" :value="o">{{ o }}</option>
              </select>
            </div>
          </div>
        </div>
        <div class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel text="混淆参数 (obfs_param)" hint-key="ssr_param" /></div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <input v-model="form.rss_obfs_param" type="text" maxlength="300" class="fss-input fss-ctrl-auto" placeholder="cloudflare.com;bing.com" v-bind="noAutofillAttrs" @input="touch" />
            </div>
          </div>
        </div>
      </template>

      <!-- V2Ray (VMess) non-JSON -->
      <template v-if="vis.v_json_off">
        <div class="fss-kv-band"><span class="fss-kv-band-left">VMess 协议与底层传输</span></div>
        <div class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel text="用户 ID (UUID)" hint-key="uuid" /></div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <div class="fss-npf-secret fss-ctrl-auto">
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
            </div>
          </div>
        </div>
        <div class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel text="额外 ID (AlterId)" hint-key="vmess_security" /></div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <input v-model="form.v2ray_alterid" type="text" maxlength="50" class="fss-input fss-mono fss-ctrl-auto" placeholder="0" v-bind="noAutofillAttrs" @input="touch" />
            </div>
          </div>
        </div>
        <div class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel text="加密方式 (security)" hint-key="vmess_security" /></div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <select v-model="form.v2ray_security" class="fss-select fss-ctrl-auto" @change="touch">
                <option v-for="o in V2RAY_SECURITY_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
              </select>
            </div>
          </div>
        </div>
        <div class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel text="传输协议 (network)" hint-key="network" /></div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <select v-model="form.v2ray_network" class="fss-select fss-ctrl-auto" @change="touch">
                <option v-for="o in v2rayNetOptions" :key="o.value" :value="o.value">{{ o.label }}</option>
              </select>
            </div>
          </div>
        </div>
        <div v-if="vis.v_net_tcp" class="fss-kv-row">
          <div class="fss-kv-key">raw/tcp 伪装类型</div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <select v-model="form.v2ray_headtype_tcp" class="fss-select fss-ctrl-auto" @change="touch">
                <option v-for="o in HEAD_TCP_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
              </select>
            </div>
          </div>
        </div>
        <div v-if="vis.v_net_kcp" class="fss-kv-row">
          <div class="fss-kv-key">kcp 伪装类型（已弃用）</div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <select v-model="form.v2ray_headtype_kcp" class="fss-select fss-ctrl-auto" @change="touch">
                <option v-for="o in HEAD_KCP_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
              </select>
            </div>
          </div>
        </div>
        <div v-if="vis.v_net_kcp" class="fss-kv-row">
          <div class="fss-kv-key">kcp seed（已弃用）</div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <input v-model="form.v2ray_kcp_seed" type="text" maxlength="300" class="fss-input fss-ctrl-auto" placeholder="没有请留空" @input="touch" />
            </div>
          </div>
        </div>
        <div v-if="vis.v_net_quic" class="fss-kv-row">
          <div class="fss-kv-key">quic 伪装类型</div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <select v-model="form.v2ray_headtype_quic" class="fss-select fss-ctrl-auto" @change="touch">
                <option v-for="o in HEAD_KCP_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
              </select>
            </div>
          </div>
        </div>
        <div v-if="vis.v_net_grpc" class="fss-kv-row">
          <div class="fss-kv-key">gRPC 模式</div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <select v-model="form.v2ray_grpc_mode" class="fss-select fss-ctrl-auto" @change="touch">
                <option v-for="m in GRPC_MODE_OPTIONS" :key="m" :value="m">{{ m }}</option>
              </select>
            </div>
          </div>
        </div>
        <div v-if="vis.v_net_grpc" class="fss-kv-row">
          <div class="fss-kv-key">gRPC authority</div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <input v-model="form.v2ray_grpc_authority" type="text" maxlength="300" class="fss-input fss-ctrl-auto" placeholder="没有请留空" @input="touch" />
            </div>
          </div>
        </div>
        <div v-if="vis.v_host_on" class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel text="伪装域名 (host)" hint-key="path_host" /></div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <input v-model="form.v2ray_network_host" type="text" maxlength="300" class="fss-input fss-ctrl-auto" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" />
            </div>
          </div>
        </div>
        <div v-if="vis.v_path_on" class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel :text="vis.v_path_label" hint-key="path_host" /></div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <input v-model="form.v2ray_network_path" type="text" maxlength="300" class="fss-input fss-ctrl-auto" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" />
            </div>
          </div>
        </div>

        <div class="fss-kv-band"><span class="fss-kv-band-left">TLS 与多路复用</span></div>
        <div class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel text="底层传输安全" hint-key="tls_sni_alpn" /></div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <select v-model="form.v2ray_network_security" class="fss-select fss-ctrl-auto" @change="touch">
                <option v-for="o in V2RAY_TLS_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
              </select>
            </div>
          </div>
        </div>
        <div v-if="vis.v_tls_on" class="fss-kv-row">
          <div class="fss-kv-key">SNI</div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <input v-model="form.v2ray_network_security_sni" type="text" maxlength="300" class="fss-input fss-ctrl-auto" placeholder="留空默认跟随服务器" v-bind="noAutofillAttrs" @input="touch" />
            </div>
          </div>
        </div>
        <div v-if="vis.v_tls_on" class="fss-kv-row">
          <div class="fss-kv-key">ALPN</div>
          <div class="fss-kv-val">
            <div class="fss-npf-alpn">
              <label><input v-model="form.v2ray_network_security_alpn_h3" type="checkbox" @change="touch" /> h3</label>
              <label><input v-model="form.v2ray_network_security_alpn_h2" type="checkbox" @change="touch" /> h2</label>
              <label><input v-model="form.v2ray_network_security_alpn_http" type="checkbox" @change="touch" /> http/1.1</label>
            </div>
          </div>
        </div>
        <div v-if="vis.v_tls_on" class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel text="证书验证" hint-key="allow_insecure" /></div>
          <div class="fss-kv-val">
            <label class="fss-npf-check">
              <input v-model="form.v2ray_network_security_ai" type="checkbox" @change="touch" />
              <span>跳过证书验证 (AllowInsecure)</span>
            </label>
          </div>
        </div>
        <div class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel text="多路复用 (Mux)" hint-key="mux" /></div>
          <div class="fss-kv-val">
            <label class="fss-npf-check">
              <input v-model="form.v2ray_mux_enable" type="checkbox" @change="touch" />
              <span>启用多路复用 (Mux)</span>
            </label>
          </div>
        </div>
        <div v-if="vis.v_mux_on" class="fss-kv-row">
          <div class="fss-kv-key">Mux 并发连接数</div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <input v-model="form.v2ray_mux_concurrency" type="text" maxlength="16" class="fss-input fss-mono fss-ctrl-auto" placeholder="8" v-bind="noAutofillAttrs" @input="touch" />
            </div>
          </div>
        </div>
      </template>

      <!-- Xray (VLESS / XDRIVE) non-JSON -->
      <template v-if="vis.x_json_off">
        <div class="fss-kv-band"><span class="fss-kv-band-left">VLESS 认证与传输方式</span></div>
        <div class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel text="用户 ID (UUID)" hint-key="uuid" /></div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <div class="fss-npf-secret fss-ctrl-auto">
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
            </div>
          </div>
        </div>
        <div class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel text="加密 (encryption)" hint-key="vless_encryption" /></div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <input v-model="form.xray_encryption" type="text" maxlength="300" class="fss-input fss-mono fss-ctrl-auto" placeholder="none" v-bind="noAutofillAttrs" @input="touch" />
            </div>
          </div>
        </div>
        <div v-if="vis.x_flow_on" class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel text="流控模式 (flow)" hint-key="vless_flow" /></div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <select v-model="form.xray_flow" class="fss-select fss-ctrl-auto" @change="touch">
                <option v-for="o in xrayFlowOptions" :key="o.value" :value="o.value">{{ o.label }}</option>
              </select>
            </div>
          </div>
        </div>

        <div class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel text="传输协议 (network)" hint-key="network" /></div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <select v-model="form.xray_network" class="fss-select fss-ctrl-auto" @change="touch">
                <option v-for="o in xrayNetOptions" :key="o.value" :value="o.value">{{ o.label }}</option>
              </select>
              <button
                v-if="vis.x_xhttp_on"
                type="button"
                class="fss-form-btn"
                :class="{ 'is-has-val': Boolean(form.xray_xhttp_extra) }"
                @click="openJsonObjectModal('xray_xhttp_extra', 'XHTTP extra', '在此填写 XHTTP extra 的 JSON 对象，选填，留空使用默认配置。')"
              >
                XHTTP extra{{ form.xray_xhttp_extra ? ' ✓' : '' }}
              </button>
            </div>
          </div>
        </div>

        <div v-if="vis.x_net_tcp" class="fss-kv-row">
          <div class="fss-kv-key">raw/tcp 伪装类型</div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <select v-model="form.xray_headtype_tcp" class="fss-select fss-ctrl-auto" @change="touch">
                <option v-for="o in HEAD_TCP_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
              </select>
            </div>
          </div>
        </div>
        <div v-if="vis.x_net_kcp" class="fss-kv-row">
          <div class="fss-kv-key">kcp 伪装类型（已弃用）</div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <select v-model="form.xray_headtype_kcp" class="fss-select fss-ctrl-auto" @change="touch">
                <option v-for="o in HEAD_KCP_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
              </select>
            </div>
          </div>
        </div>
        <div v-if="vis.x_net_kcp" class="fss-kv-row">
          <div class="fss-kv-key">kcp seed（已弃用）</div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <input v-model="form.xray_kcp_seed" type="text" maxlength="300" class="fss-input fss-ctrl-auto" placeholder="没有请留空" @input="touch" />
            </div>
          </div>
        </div>
        <div v-if="vis.x_net_quic" class="fss-kv-row">
          <div class="fss-kv-key">quic 伪装类型</div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <select v-model="form.xray_headtype_quic" class="fss-select fss-ctrl-auto" @change="touch">
                <option v-for="o in HEAD_KCP_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
              </select>
            </div>
          </div>
        </div>
        <div v-if="vis.x_net_grpc" class="fss-kv-row">
          <div class="fss-kv-key">gRPC 模式</div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <select v-model="form.xray_grpc_mode" class="fss-select fss-ctrl-auto" @change="touch">
                <option v-for="m in GRPC_MODE_OPTIONS" :key="m" :value="m">{{ m }}</option>
              </select>
            </div>
          </div>
        </div>
        <div v-if="vis.x_net_grpc" class="fss-kv-row">
          <div class="fss-kv-key">gRPC authority</div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <input v-model="form.xray_grpc_authority" type="text" maxlength="300" class="fss-input fss-ctrl-auto" placeholder="没有请留空" @input="touch" />
            </div>
          </div>
        </div>
        <div v-if="vis.x_xhttp_on" class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel text="xhttp 模式" hint-key="xhttp_extra" /></div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <select v-model="form.xray_xhttp_mode" class="fss-select fss-ctrl-auto" @change="touch">
                <option v-for="m in XHTTP_MODE_OPTIONS" :key="m" :value="m">{{ m }}</option>
              </select>
            </div>
          </div>
        </div>

        <div class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel text="FinalMask fm（选填）" hint-key="finalmask" /></div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <button
                type="button"
                class="fss-form-btn"
                :class="{ 'is-has-val': Boolean(form.xray_fm) }"
                @click="openJsonObjectModal('xray_fm', 'FinalMask fm', '填写 Xray FinalMask JSON 对象（选填，留空清除）。')"
              >
                {{ form.xray_fm ? '编辑 FinalMask JSON ✓' : '配置 FinalMask JSON' }}
              </button>
            </div>
          </div>
        </div>

        <div v-if="vis.x_host_on" class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel text="伪装域名 (host)" hint-key="path_host" /></div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <input v-model="form.xray_network_host" type="text" maxlength="300" class="fss-input fss-ctrl-auto" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" />
            </div>
          </div>
        </div>
        <div v-if="vis.x_path_on" class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel :text="vis.x_path_label" hint-key="path_host" /></div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <input v-model="form.xray_network_path" type="text" maxlength="300" class="fss-input fss-ctrl-auto" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" />
            </div>
          </div>
        </div>

        <!-- Structured XDRIVE Storage Settings -->
        <template v-if="vis.x_drive_on && form.xdrive">
          <div class="fss-kv-band"><span class="fss-kv-band-left">XDRIVE 存储后端与 Mux 参数</span></div>
          <div class="fss-kv-row">
            <div class="fss-kv-key">存储后端 (service)</div>
            <div class="fss-kv-val">
              <div class="fss-kv-ctrl">
                <select v-model="form.xdrive.service" class="fss-select fss-ctrl-auto" @change="touch">
                  <option v-for="o in XDRIVE_SERVICE_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
                </select>
              </div>
            </div>
          </div>
          <div class="fss-kv-row">
            <div class="fss-kv-key">
              {{
                form.xdrive.service === 's3'
                  ? 'S3 桶地址 (endpoint)'
                  : form.xdrive.service === 'db'
                    ? '数据库地址 (endpoint)'
                    : (form.xdrive.service === 'google-drive' || form.xdrive.service === 'Google Drive')
                      ? 'Drive 目录 ID (endpoint)'
                      : form.xdrive.service === 'local'
                        ? '本地存储目录 (endpoint)'
                        : '目录 / 前缀 (endpoint，选填)'
              }}
            </div>
            <div class="fss-kv-val">
              <div class="fss-kv-ctrl">
                <input
                  v-model="form.xdrive.endpoint"
                  type="text"
                  class="fss-input fss-ctrl-auto"
                  :placeholder="
                    form.xdrive.service === 's3'
                      ? 'https://storage.example.com/my-bucket'
                      : form.xdrive.service === 'db'
                        ? 'postgres://host/db/table 或 redis://host/0'
                        : form.xdrive.service === 'local'
                          ? '/tmp/xdrive'
                          : 'fancyss'
                  "
                  @input="touch"
                />
              </div>
            </div>
          </div>

          <template v-if="form.xdrive.service === 's3'">
            <div class="fss-kv-row">
              <div class="fss-kv-key">S3 对象前缀 (s3.prefix，选填)</div>
              <div class="fss-kv-val">
                <div class="fss-kv-ctrl">
                  <input v-model="form.xdrive.s3.prefix" type="text" class="fss-input fss-ctrl-auto" placeholder="xdrive" @input="touch" />
                </div>
              </div>
            </div>
            <div class="fss-kv-row">
              <div class="fss-kv-key">S3 Region（选填）</div>
              <div class="fss-kv-val">
                <div class="fss-kv-ctrl">
                  <input v-model="form.xdrive.s3.region" type="text" class="fss-input fss-ctrl-auto" placeholder="us-east-1" @input="touch" />
                </div>
              </div>
            </div>
            <div class="fss-kv-row">
              <div class="fss-kv-key">Access Key ID</div>
              <div class="fss-kv-val">
                <div class="fss-kv-ctrl">
                  <input v-model="form.xdrive.secrets[0]" type="text" class="fss-input fss-mono fss-ctrl-auto" @input="touch" />
                </div>
              </div>
            </div>
            <div class="fss-kv-row">
              <div class="fss-kv-key">Secret Access Key</div>
              <div class="fss-kv-val">
                <div class="fss-kv-ctrl">
                  <div class="fss-npf-secret fss-ctrl-auto">
                    <input v-model="form.xdrive.secrets[1]" type="text" class="fss-input fss-mono" :class="{ 'fss-secret-masked': !peekMap.xd_s1 }" v-bind="noAutofillAttrs" @input="touch" />
                    <button type="button" class="fss-npf-eye" :title="peekMap.xd_s1 ? '隐藏' : '显示'" @click="togglePeek('xd_s1')">
                      <FssIcon :name="peekMap.xd_s1 ? 'eye-off' : 'eye'" size="sm" />
                    </button>
                  </div>
                </div>
              </div>
            </div>
            <div class="fss-kv-row">
              <div class="fss-kv-key">Session Token（选填）</div>
              <div class="fss-kv-val">
                <div class="fss-kv-ctrl">
                  <div class="fss-npf-secret fss-ctrl-auto">
                    <input v-model="form.xdrive.secrets[2]" type="text" class="fss-input fss-mono" :class="{ 'fss-secret-masked': !peekMap.xd_s2 }" placeholder="临时凭据时选填" v-bind="noAutofillAttrs" @input="touch" />
                    <button type="button" class="fss-npf-eye" :title="peekMap.xd_s2 ? '隐藏' : '显示'" @click="togglePeek('xd_s2')">
                      <FssIcon :name="peekMap.xd_s2 ? 'eye-off' : 'eye'" size="sm" />
                    </button>
                  </div>
                </div>
              </div>
            </div>
          </template>

          <template v-else-if="form.xdrive.service === 'db'">
            <div v-if="/^redis:\/\//i.test(form.xdrive.endpoint || '')" class="fss-kv-row">
              <div class="fss-kv-key">Redis 键前缀 (db.prefix，选填)</div>
              <div class="fss-kv-val">
                <div class="fss-kv-ctrl">
                  <input v-model="form.xdrive.db.prefix" type="text" class="fss-input fss-ctrl-auto" placeholder="xdrive" @input="touch" />
                </div>
              </div>
            </div>
            <div class="fss-kv-row">
              <div class="fss-kv-key">{{ /^redis:\/\//i.test(form.xdrive.endpoint || '') ? 'Redis 密码（或 ACL 用户名）' : '数据库用户名' }}</div>
              <div class="fss-kv-val">
                <div class="fss-kv-ctrl">
                  <input v-model="form.xdrive.secrets[0]" type="text" class="fss-input fss-mono fss-ctrl-auto" v-bind="noAutofillAttrs" @input="touch" />
                </div>
              </div>
            </div>
            <div class="fss-kv-row">
              <div class="fss-kv-key">{{ /^redis:\/\//i.test(form.xdrive.endpoint || '') ? 'Redis ACL 密码（选填）' : '数据库密码' }}</div>
              <div class="fss-kv-val">
                <div class="fss-kv-ctrl">
                  <div class="fss-npf-secret fss-ctrl-auto">
                    <input v-model="form.xdrive.secrets[1]" type="text" class="fss-input fss-mono" :class="{ 'fss-secret-masked': !peekMap.db_s1 }" :placeholder="/^redis:\/\//i.test(form.xdrive.endpoint || '') ? '仅使用 ACL 用户名+密码时填写' : ''" v-bind="noAutofillAttrs" @input="touch" />
                    <button type="button" class="fss-npf-eye" :title="peekMap.db_s1 ? '隐藏' : '显示'" @click="togglePeek('db_s1')">
                      <FssIcon :name="peekMap.db_s1 ? 'eye-off' : 'eye'" size="sm" />
                    </button>
                  </div>
                </div>
              </div>
            </div>
          </template>

          <template v-else-if="form.xdrive.service === 'google-drive' || form.xdrive.service === 'Google Drive'">
            <div class="fss-kv-row">
              <div class="fss-kv-key">Client ID</div>
              <div class="fss-kv-val">
                <div class="fss-kv-ctrl">
                  <input v-model="form.xdrive.secrets[0]" type="text" class="fss-input fss-mono fss-ctrl-auto" v-bind="noAutofillAttrs" @input="touch" />
                </div>
              </div>
            </div>
            <div class="fss-kv-row">
              <div class="fss-kv-key">Client Secret</div>
              <div class="fss-kv-val">
                <div class="fss-kv-ctrl">
                  <div class="fss-npf-secret fss-ctrl-auto">
                    <input v-model="form.xdrive.secrets[1]" type="text" class="fss-input fss-mono" :class="{ 'fss-secret-masked': !peekMap.gd_s1 }" v-bind="noAutofillAttrs" @input="touch" />
                    <button type="button" class="fss-npf-eye" :title="peekMap.gd_s1 ? '隐藏' : '显示'" @click="togglePeek('gd_s1')">
                      <FssIcon :name="peekMap.gd_s1 ? 'eye-off' : 'eye'" size="sm" />
                    </button>
                  </div>
                </div>
              </div>
            </div>
            <div class="fss-kv-row">
              <div class="fss-kv-key">Refresh Token</div>
              <div class="fss-kv-val">
                <div class="fss-kv-ctrl">
                  <div class="fss-npf-secret fss-ctrl-auto">
                    <input v-model="form.xdrive.secrets[2]" type="text" class="fss-input fss-mono" :class="{ 'fss-secret-masked': !peekMap.gd_s2 }" v-bind="noAutofillAttrs" @input="touch" />
                    <button type="button" class="fss-npf-eye" :title="peekMap.gd_s2 ? '隐藏' : '显示'" @click="togglePeek('gd_s2')">
                      <FssIcon :name="peekMap.gd_s2 ? 'eye-off' : 'eye'" size="sm" />
                    </button>
                  </div>
                </div>
              </div>
            </div>
          </template>

          <template v-else-if="form.xdrive.service === 'template'">
            <div class="fss-kv-row">
              <div class="fss-kv-key">PUT URL</div>
              <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.xdrive.template.putUrl" type="text" class="fss-input fss-ctrl-auto" @input="touch" /></div></div>
            </div>
            <div class="fss-kv-row">
              <div class="fss-kv-key">GET URL</div>
              <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.xdrive.template.getUrl" type="text" class="fss-input fss-ctrl-auto" @input="touch" /></div></div>
            </div>
            <div class="fss-kv-row">
              <div class="fss-kv-key">DELETE URL</div>
              <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.xdrive.template.deleteUrl" type="text" class="fss-input fss-ctrl-auto" @input="touch" /></div></div>
            </div>
            <div class="fss-kv-row">
              <div class="fss-kv-key">LIST URL</div>
              <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.xdrive.template.listUrl" type="text" class="fss-input fss-ctrl-auto" @input="touch" /></div></div>
            </div>
            <div class="fss-kv-row">
              <div class="fss-kv-key">列表名称正则 (namesRegex)</div>
              <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.xdrive.template.namesRegex" type="text" class="fss-input fss-mono fss-ctrl-auto" @input="touch" /></div></div>
            </div>
          </template>

          <div class="fss-kv-row">
            <div class="fss-kv-key">Mux 并发 (maxInnerConns)</div>
            <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.xdrive.muxConcurrency" type="text" class="fss-input fss-mono fss-ctrl-auto" placeholder="8" @input="touch" /></div></div>
          </div>
          <div class="fss-kv-row">
            <div class="fss-kv-key">XUDP 并发 (xudpMaxInnerConns)</div>
            <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.xdrive.xudpConcurrency" type="text" class="fss-input fss-mono fss-ctrl-auto" placeholder="8" @input="touch" /></div></div>
          </div>
        </template>

        <div class="fss-kv-band"><span class="fss-kv-band-left">底层传输安全 (TLS / REALITY)</span></div>
        <div class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel text="传输安全" hint-key="tls_sni_alpn" /></div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <select v-model="form.xray_network_security" class="fss-select fss-ctrl-auto" @change="touch">
                <option v-for="o in xrayTlsOptions" :key="o.value" :value="o.value">{{ o.label }}</option>
              </select>
            </div>
          </div>
        </div>

        <div v-if="vis.x_tls_on || vis.x_real_on" class="fss-kv-row">
          <div class="fss-kv-key">SNI / serverName</div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <input v-model="form.xray_network_security_sni" type="text" maxlength="300" class="fss-input fss-ctrl-auto" placeholder="留空默认跟随" v-bind="noAutofillAttrs" @input="touch" />
            </div>
          </div>
        </div>
        <div v-if="vis.x_tls_on || vis.x_real_on" class="fss-kv-row">
          <div class="fss-kv-key">fingerprint</div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <select v-model="form.xray_fingerprint" class="fss-select fss-ctrl-auto" @change="touch">
                <option v-for="o in FINGERPRINT_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
              </select>
            </div>
          </div>
        </div>

        <template v-if="vis.x_tls_on">
          <div class="fss-kv-row">
            <div class="fss-kv-key">ALPN</div>
            <div class="fss-kv-val">
              <div class="fss-npf-alpn">
                <label title="xhttp 开启 TLS 且仅勾选 h3 时启用 HTTP/3 (QUIC)"><input v-model="form.xray_network_security_alpn_h3" type="checkbox" @change="touch" /> h3</label>
                <label><input v-model="form.xray_network_security_alpn_h2" type="checkbox" @change="touch" /> h2</label>
                <label><input v-model="form.xray_network_security_alpn_http" type="checkbox" @change="touch" /> http/1.1</label>
              </div>
            </div>
          </div>
          <div v-if="!vis.x_drive_on" class="fss-kv-row">
            <div class="fss-kv-key"><HintLabel text="证书验证" hint-key="allow_insecure" /></div>
            <div class="fss-kv-val">
              <label class="fss-npf-check">
                <input v-model="form.xray_network_security_ai" type="checkbox" @change="touch" />
                <span>跳过证书验证 (AllowInsecure)</span>
              </label>
            </div>
          </div>
          <div v-if="vis.x_ai_off" class="fss-kv-row">
            <div class="fss-kv-key"><HintLabel text="pinnedPeerCertSha256" hint-key="allow_insecure" /></div>
            <div class="fss-kv-val">
              <div class="fss-kv-ctrl">
                <input v-model="form.xray_pcs" type="text" maxlength="300" class="fss-input fss-mono fss-ctrl-auto" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" />
              </div>
            </div>
          </div>
          <div v-if="vis.x_ai_off" class="fss-kv-row">
            <div class="fss-kv-key">verifyPeerCertByName</div>
            <div class="fss-kv-val">
              <div class="fss-kv-ctrl">
                <input v-model="form.xray_vcn" type="text" maxlength="300" class="fss-input fss-ctrl-auto" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" />
              </div>
            </div>
          </div>
        </template>

        <template v-if="vis.x_real_on">
          <div class="fss-kv-row">
            <div class="fss-kv-key"><HintLabel text="publicKey" hint-key="reality" /></div>
            <div class="fss-kv-val">
              <div class="fss-kv-ctrl">
                <div class="fss-npf-secret fss-ctrl-auto">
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
              </div>
            </div>
          </div>
          <div class="fss-kv-row">
            <div class="fss-kv-key">shortId</div>
            <div class="fss-kv-val">
              <div class="fss-kv-ctrl">
                <input v-model="form.xray_shortid" type="text" maxlength="100" class="fss-input fss-mono fss-ctrl-auto" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" />
              </div>
            </div>
          </div>
          <div class="fss-kv-row">
            <div class="fss-kv-key">spiderX</div>
            <div class="fss-kv-val">
              <div class="fss-kv-ctrl">
                <input v-model="form.xray_spiderx" type="text" maxlength="200" class="fss-input fss-mono fss-ctrl-auto" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" />
              </div>
            </div>
          </div>
          <div class="fss-kv-row">
            <div class="fss-kv-key">调试选项</div>
            <div class="fss-kv-val">
              <label class="fss-npf-check">
                <input v-model="form.xray_show" type="checkbox" @change="touch" />
                <span>REALITY 调试输出 (show)</span>
              </label>
            </div>
          </div>
        </template>
      </template>

      <!-- Trojan -->
      <template v-if="vis.trojan_on">
        <div class="fss-kv-band"><span class="fss-kv-band-left">Trojan 认证与 TLS 安全</span></div>
        <div class="fss-kv-row">
          <div class="fss-kv-key">Trojan 密码</div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <div class="fss-npf-secret fss-ctrl-auto">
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
            </div>
          </div>
        </div>
        <div class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel text="SNI" hint-key="tls_sni_alpn" /></div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <input v-model="form.trojan_sni" type="text" maxlength="300" class="fss-input fss-ctrl-auto" v-bind="noAutofillAttrs" @input="touch" />
            </div>
          </div>
        </div>
        <div class="fss-kv-row">
          <div class="fss-kv-key">ALPN</div>
          <div class="fss-kv-val">
            <div class="fss-npf-alpn">
              <label><input v-model="form.trojan_alpn_h3" type="checkbox" @change="touch" /> h3</label>
              <label><input v-model="form.trojan_alpn_h2" type="checkbox" @change="touch" /> h2</label>
              <label><input v-model="form.trojan_alpn_http" type="checkbox" @change="touch" /> http/1.1</label>
            </div>
          </div>
        </div>
        <div class="fss-kv-row">
          <div class="fss-kv-key">TCP Fast Open</div>
          <div class="fss-kv-val">
            <label class="fss-npf-check">
              <input v-model="form.trojan_tfo" type="checkbox" @change="touch" />
              <span>开启 TCP Fast Open</span>
            </label>
          </div>
        </div>
        <div class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel text="证书验证" hint-key="allow_insecure" /></div>
          <div class="fss-kv-val">
            <label class="fss-npf-check">
              <input v-model="form.trojan_ai" type="checkbox" @change="touch" />
              <span>跳过证书验证 (AllowInsecure)</span>
            </label>
          </div>
        </div>
        <div v-if="vis.trojan_ai_off" class="fss-kv-row">
          <div class="fss-kv-key"><HintLabel text="pinnedPeerCertSha256" hint-key="allow_insecure" /></div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <input v-model="form.trojan_pcs" type="text" maxlength="300" class="fss-input fss-mono fss-ctrl-auto" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" />
            </div>
          </div>
        </div>
        <div v-if="vis.trojan_ai_off" class="fss-kv-row">
          <div class="fss-kv-key">verifyPeerCertByName</div>
          <div class="fss-kv-val">
            <div class="fss-kv-ctrl">
              <input v-model="form.trojan_vcn" type="text" maxlength="300" class="fss-input fss-ctrl-auto" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" />
            </div>
          </div>
        </div>
      </template>
    </template>

    <!-- V2Ray Custom JSON -->
    <div v-if="vis.v_json_on" class="fss-kv-block">
      <div class="fss-npf-json-head">
        <span class="fss-npf-lbl"><HintLabel text="V2Ray JSON 配置" hint-key="use_json" /></span>
        <button type="button" class="fss-form-btn fss-form-btn--sm" @click="formatJsonField('v2ray_json')">格式化</button>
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
    <div v-if="vis.x_json_on" class="fss-kv-block">
      <div class="fss-npf-json-head">
        <span class="fss-npf-lbl"><HintLabel text="Xray JSON 配置" hint-key="use_json" /></span>
        <div class="fss-npf-json-acts">
          <button type="button" class="fss-form-btn fss-form-btn--sm" @click="insertSample('xray_json', 'xdrive')">XDRIVE 示例</button>
          <button type="button" class="fss-form-btn fss-form-btn--sm" @click="insertSample('xray_json', 'wireguard')">WireGuard 示例</button>
          <button type="button" class="fss-form-btn fss-form-btn--sm" @click="insertSample('xray_json', 'socks5')">SOCKS5 示例</button>
          <button type="button" class="fss-form-btn fss-form-btn--sm" @click="formatJsonField('xray_json')">格式化</button>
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
    <template v-if="vis.naive_on">
      <div class="fss-kv-band"><span class="fss-kv-band-left">NaïveProxy 连接参数</span></div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">NaïveProxy 协议</div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <select v-model="form.naive_prot" class="fss-select fss-ctrl-auto" @change="touch">
              <option v-for="p in NAIVE_PROT_OPTIONS" :key="p" :value="p">{{ p }}</option>
            </select>
          </div>
        </div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">服务器</div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.naive_server" type="text" maxlength="300" class="fss-input fss-ctrl-auto" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">端口</div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.naive_port" type="text" maxlength="20" class="fss-input fss-mono fss-ctrl-auto" placeholder="443" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">账户</div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.naive_user" type="text" maxlength="300" class="fss-input fss-ctrl-auto" placeholder="原文填写，不含冒号" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">密码</div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <div class="fss-npf-secret fss-ctrl-auto">
              <input v-model="form.naive_pass" type="text" maxlength="300" class="fss-input" :class="{ 'fss-secret-masked': !peekMap.naive_p }" v-bind="noAutofillAttrs" @input="touch" />
              <button type="button" class="fss-npf-eye" :title="peekMap.naive_p ? '隐藏' : '显示'" @click="togglePeek('naive_p')">
                <FssIcon :name="peekMap.naive_p ? 'eye-off' : 'eye'" size="sm" />
              </button>
            </div>
          </div>
        </div>
      </div>
    </template>

    <!-- TUIC -->
    <template v-if="vis.tuic_on">
      <div class="fss-kv-band">
        <span class="fss-kv-band-left"><HintLabel text="TUIC 客户端 JSON" hint-key="tuic_json" /></span>
        <div class="fss-kv-band-right">
          <button type="button" class="fss-form-btn fss-form-btn--sm" @click="insertSample('tuic_json', 'tuic-relay')">relay 示例</button>
          <button type="button" class="fss-form-btn fss-form-btn--sm" @click="insertSample('tuic_json', 'tuic-v2')">2.x 示例</button>
          <button type="button" class="fss-form-btn fss-form-btn--sm" @click="insertSample('tuic_json', 'tuic-v2-ech')">2.x ECH 示例</button>
          <button type="button" class="fss-form-btn fss-form-btn--sm" @click="formatJsonField('tuic_json')">格式化</button>
        </div>
      </div>
      <div class="fss-kv-block">
        <JsonCodeEditor
          v-model="form.tuic_json"
          :rows="tuicJsonRows"
          :allow-empty="false"
          placeholder="兼容 relay 和 2.x 顶层 server / tls / backend；ECHConfigList 建议使用路由器绝对路径。"
          aria-label="TUIC 客户端 JSON"
          @input="touch"
        />
      </div>
    </template>

    <!-- Hysteria2 -->
    <template v-if="vis.hy2_on">
      <div class="fss-kv-band"><span class="fss-kv-band-left">Hysteria2 连接与带宽参数</span></div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">服务器</div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.hy2_server" type="text" maxlength="300" class="fss-input fss-ctrl-auto" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="端口" hint-key="hy2_ports" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <input v-model="form.hy2_port" type="text" maxlength="300" class="fss-input fss-mono fss-ctrl-auto" placeholder="443" v-bind="noAutofillAttrs" @input="touch" />
          </div>
        </div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">认证密码</div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <div class="fss-npf-secret fss-ctrl-auto">
              <input v-model="form.hy2_pass" type="text" maxlength="300" class="fss-input" :class="{ 'fss-secret-masked': !peekMap.hy2_p }" v-bind="noAutofillAttrs" @input="touch" />
              <button type="button" class="fss-npf-eye" :title="peekMap.hy2_p ? '隐藏' : '显示'" @click="togglePeek('hy2_p')">
                <FssIcon :name="peekMap.hy2_p ? 'eye-off' : 'eye'" size="sm" />
              </button>
            </div>
          </div>
        </div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="跳转间隔（秒）" hint-key="hy2_ports" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <input v-model="form.hy2_hop_interval" type="text" maxlength="10" class="fss-input fss-mono fss-ctrl-auto" placeholder="30" v-bind="noAutofillAttrs" @input="touch" />
          </div>
        </div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="最大上行（Mbps）" hint-key="hy2_ports" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <input v-model="form.hy2_up" type="text" maxlength="64" class="fss-input fss-mono fss-ctrl-auto" placeholder="留空自动" v-bind="noAutofillAttrs" @input="touch" />
          </div>
        </div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="最大下行（Mbps）" hint-key="hy2_ports" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <input v-model="form.hy2_dl" type="text" maxlength="64" class="fss-input fss-mono fss-ctrl-auto" placeholder="留空自动" v-bind="noAutofillAttrs" @input="touch" />
          </div>
        </div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">拥塞控制 (congestion)</div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <select v-model="form.hy2_cg" class="fss-select fss-ctrl-auto" @change="touch">
              <option v-for="c in HY2_CONGESTION_OPTIONS" :key="c" :value="c">{{ c }}</option>
            </select>
          </div>
        </div>
      </div>

      <div class="fss-kv-band"><span class="fss-kv-band-left">混淆与 TLS 安全设置</span></div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">SNI（域名）</div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.hy2_sni" type="text" maxlength="300" class="fss-input fss-ctrl-auto" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">混淆类型</div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <select v-model="form.hy2_obfs" class="fss-select fss-ctrl-auto" @change="touch">
              <option v-for="o in HY2_OBFS_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
            </select>
          </div>
        </div>
      </div>
      <div v-if="vis.hy2_obfs_on" class="fss-kv-row">
        <div class="fss-kv-key">混淆密码</div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <div class="fss-npf-secret fss-ctrl-auto">
              <input v-model="form.hy2_obfs_pass" type="text" maxlength="300" class="fss-input" :class="{ 'fss-secret-masked': !peekMap.hy2_op }" v-bind="noAutofillAttrs" @input="touch" />
              <button type="button" class="fss-npf-eye" :title="peekMap.hy2_op ? '隐藏' : '显示'" @click="togglePeek('hy2_op')">
                <FssIcon :name="peekMap.hy2_op ? 'eye-off' : 'eye'" size="sm" />
              </button>
            </div>
          </div>
        </div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="FinalMask（选填）" hint-key="finalmask" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <button
              type="button"
              class="fss-form-btn"
              :class="{ 'is-has-val': Boolean(form.hy2_fm) }"
              @click="openJsonObjectModal('hy2_fm', 'Hysteria2 FinalMask', '查看或自定义 Hysteria2 底层 UDP FinalMask JSON（留空自动生成）。', true)"
            >
              {{ form.hy2_fm ? '已自定义 FinalMask ✓' : '查看 / 自定义 FinalMask' }}
            </button>
          </div>
        </div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">TCP Fast Open</div>
        <div class="fss-kv-val">
          <label class="fss-npf-check">
            <input v-model="form.hy2_tfo" type="checkbox" @change="touch" />
            <span>开启 TCP Fast Open</span>
          </label>
        </div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="证书验证" hint-key="allow_insecure" /></div>
        <div class="fss-kv-val">
          <label class="fss-npf-check">
            <input v-model="form.hy2_ai" type="checkbox" @change="touch" />
            <span>允许不安全（跳过证书验证）</span>
          </label>
        </div>
      </div>
      <div v-if="vis.hy2_ai_off" class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="pinnedPeerCertSha256" hint-key="allow_insecure" /></div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.hy2_pcs" type="text" maxlength="300" class="fss-input fss-mono fss-ctrl-auto" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
      <div v-if="vis.hy2_ai_off" class="fss-kv-row">
        <div class="fss-kv-key">verifyPeerCertByName</div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.hy2_vcn" type="text" maxlength="300" class="fss-input fss-ctrl-auto" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
    </template>

    <!-- AnyTLS -->
    <template v-if="vis.anytls_on">
      <div class="fss-kv-band"><span class="fss-kv-band-left">AnyTLS 连接参数</span></div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">服务器</div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.anytls_server" type="text" maxlength="300" class="fss-input fss-ctrl-auto" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">端口</div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.anytls_port" type="text" maxlength="30" class="fss-input fss-mono fss-ctrl-auto" placeholder="443" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">认证密码</div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <div class="fss-npf-secret fss-ctrl-auto">
              <input v-model="form.anytls_pass" type="text" maxlength="300" class="fss-input" :class="{ 'fss-secret-masked': !peekMap.any_p }" v-bind="noAutofillAttrs" @input="touch" />
              <button type="button" class="fss-npf-eye" :title="peekMap.any_p ? '隐藏' : '显示'" @click="togglePeek('any_p')">
                <FssIcon :name="peekMap.any_p ? 'eye-off' : 'eye'" size="sm" />
              </button>
            </div>
          </div>
        </div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">SNI（域名）</div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.anytls_sni" type="text" maxlength="300" class="fss-input fss-ctrl-auto" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="证书验证" hint-key="anytls_cert_verify" /></div>
        <div class="fss-kv-val">
          <label class="fss-npf-check">
            <input v-model="form.anytls_ai" type="checkbox" @change="touch" />
            <span>允许不安全（跳过证书验证）</span>
          </label>
        </div>
      </div>
      <div v-if="vis.anytls_ai_off" class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="pinnedPeerCertSha256" hint-key="anytls_pcs" /></div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.anytls_pcs" type="text" maxlength="300" class="fss-input fss-mono fss-ctrl-auto" placeholder="没有请留空" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
    </template>

    <!-- Mieru -->
    <template v-if="vis.mieru_on">
      <div class="fss-kv-band"><span class="fss-kv-band-left">Mieru 连接参数</span></div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">服务器</div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.mieru_server" type="text" maxlength="300" class="fss-input fss-ctrl-auto" placeholder="域名或 IP" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="端口 / 端口范围" hint-key="mieru_ports" /></div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.mieru_port" type="text" maxlength="32" class="fss-input fss-mono fss-ctrl-auto" placeholder="如 20123 或 20200-20210" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="传输协议" hint-key="mieru_transport" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <select v-model="form.mieru_transport" class="fss-select fss-ctrl-auto" @change="touch">
              <option v-for="o in MIERU_TRANSPORT_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
            </select>
          </div>
        </div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">用户名</div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.mieru_user" type="text" maxlength="64" class="fss-input fss-ctrl-auto" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">密码</div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <div class="fss-npf-secret fss-ctrl-auto">
              <input v-model="form.mieru_pass" type="text" maxlength="64" class="fss-input" :class="{ 'fss-secret-masked': !peekMap.mieru_p }" v-bind="noAutofillAttrs" @input="touch" />
              <button type="button" class="fss-npf-eye" :title="peekMap.mieru_p ? '隐藏' : '显示'" @click="togglePeek('mieru_p')">
                <FssIcon :name="peekMap.mieru_p ? 'eye-off' : 'eye'" size="sm" />
              </button>
            </div>
          </div>
        </div>
      </div>

      <div class="fss-kv-band"><span class="fss-kv-band-left">Mieru 高级参数（选填）</span></div>
      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="多路复用 (multiplexing)" hint-key="mieru_mux" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <select v-model="form.mieru_mux" class="fss-select fss-ctrl-auto" @change="touch">
              <option v-for="o in MIERU_MUX_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
            </select>
          </div>
        </div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="握手模式 (handshake)" hint-key="mieru_handshake" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <select v-model="form.mieru_handshake" class="fss-select fss-ctrl-auto" @change="touch">
              <option v-for="o in MIERU_HANDSHAKE_OPTIONS" :key="o.value" :value="o.value">{{ o.label }}</option>
            </select>
          </div>
        </div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="MTU（选填）" hint-key="mieru_mtu" /></div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.mieru_mtu" type="text" maxlength="8" class="fss-input fss-mono fss-ctrl-auto" placeholder="留空默认 1400（范围 1280–1500）" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="流量特征 (traffic-pattern)" hint-key="mieru_tp" /></div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.mieru_tp" type="text" maxlength="512" class="fss-input fss-mono fss-ctrl-auto" placeholder="Base64 编码，留空禁用" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
    </template>

    <!-- WireGuard -->
    <template v-if="vis.wireguard_form_on">
      <div class="fss-npf-wg-tip">
        <FssIcon name="info" size="xs" />
        <span>
          <strong>使用提示：</strong>WireGuard 采用强加密但无抗审查混淆特征，跨境直连易受 UDP 阻断或限速；推荐在「链式代理」中设为落地节点（如 Cloudflare WARP / 家宽 WG），也可直接用于国内异地组网或海外网络。若服务端无公网 IPv6 出口，隧道地址请仅填 IPv4。
        </span>
      </div>
      <div class="fss-kv-band">
        <span class="fss-kv-band-left">WireGuard 隧道参数</span>
        <button type="button" class="fss-form-btn fss-form-btn--sm" @click="wgConfPasteOpen = !wgConfPasteOpen; wgConfPasteError = ''">
          {{ wgConfPasteOpen ? '收起 .conf 导入' : '粘贴 .conf 一键填充' }}
        </button>
      </div>
      <div v-if="wgConfPasteOpen" class="fss-kv-block fss-wg-conf-box">
        <textarea
          v-model="wgConfPasteText"
          rows="7"
          class="fss-textarea fss-mono"
          placeholder="[Interface]&#10;PrivateKey = ...&#10;Address = 10.66.66.2/32&#10;&#10;[Peer]&#10;PublicKey = ...&#10;Endpoint = example.com:51820"
          v-bind="noAutofillAttrs"
          @input="wgConfPasteError = ''"
        ></textarea>
        <div v-if="wgConfPasteError" class="fss-suberr" role="alert">{{ wgConfPasteError }}</div>
        <div class="fss-wg-conf-acts">
          <button type="button" class="fss-form-btn fss-form-btn--sm" @click="wgConfPasteText = ''; wgConfPasteError = ''">清空</button>
          <button type="button" class="fss-form-btn fss-form-btn--sm fss-form-btn--primary" @click="applyWgConfPaste">解析并填充表单</button>
        </div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="对端服务器 (Endpoint)" hint-key="wg_overview" /></div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.wg_server" type="text" maxlength="300" class="fss-input fss-ctrl-auto" placeholder="域名或 IP（如 162.159.192.1）" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">对端端口</div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.wg_port" type="text" maxlength="10" class="fss-input fss-mono fss-ctrl-auto" placeholder="51820" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">本地私钥 (PrivateKey)</div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <div class="fss-npf-secret fss-ctrl-auto">
              <input v-model="form.wg_secret_key" type="text" maxlength="128" class="fss-input fss-mono" :class="{ 'fss-secret-masked': !peekMap.wg_sk }" placeholder="Base64 私钥" v-bind="noAutofillAttrs" @input="touch" />
              <button type="button" class="fss-npf-eye" :title="peekMap.wg_sk ? '隐藏' : '显示'" @click="togglePeek('wg_sk')">
                <FssIcon :name="peekMap.wg_sk ? 'eye-off' : 'eye'" size="sm" />
              </button>
            </div>
          </div>
        </div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">对端公钥 (PublicKey)</div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.wg_public_key" type="text" maxlength="128" class="fss-input fss-mono fss-ctrl-auto" placeholder="对端 Base64 公钥" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="本机隧道地址 (Address)" hint-key="wg_address" /></div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.wg_address" type="text" maxlength="256" class="fss-input fss-mono fss-ctrl-auto" placeholder="如 10.66.66.2/32 或 172.16.0.2/32, 2606:4700:110::2/128" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">预共享密钥 (PresharedKey)</div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <div class="fss-npf-secret fss-ctrl-auto">
              <input v-model="form.wg_psk" type="text" maxlength="128" class="fss-input fss-mono" :class="{ 'fss-secret-masked': !peekMap.wg_psk }" placeholder="选填，未配置请留空" v-bind="noAutofillAttrs" @input="touch" />
              <button type="button" class="fss-npf-eye" :title="peekMap.wg_psk ? '隐藏' : '显示'" @click="togglePeek('wg_psk')">
                <FssIcon :name="peekMap.wg_psk ? 'eye-off' : 'eye'" size="sm" />
              </button>
            </div>
          </div>
        </div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="Reserved（WARP 选填）" hint-key="wg_reserved" /></div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.wg_reserved" type="text" maxlength="64" class="fss-input fss-mono fss-ctrl-auto" placeholder="选填：如 12,34,56 或 Base64（如 AAAA）" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">MTU（选填）</div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.wg_mtu" type="text" maxlength="8" class="fss-input fss-mono fss-ctrl-auto" placeholder="留空默认 1420（WARP 建议 1280）" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">KeepAlive 心跳（秒，选填）</div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.wg_keepalive" type="text" maxlength="8" class="fss-input fss-mono fss-ctrl-auto" placeholder="选填，如 25，留空关闭" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="隧道内 DNS (remoteDNS)" hint-key="wg_remote_dns" /></div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.wg_remote_dns" type="text" maxlength="256" class="fss-input fss-mono fss-ctrl-auto" placeholder="选填：逗号分隔 IP，留空默认 1.1.1.1" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">AllowedIPs（选填）</div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.wg_allowed_ips" type="text" maxlength="512" class="fss-input fss-mono fss-ctrl-auto" placeholder="留空默认 0.0.0.0/0, ::/0" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="FinalMask 混淆（选填）" hint-key="wg_finalmask" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <button
              type="button"
              class="fss-form-btn fss-form-btn--sm"
              @click="openJsonObjectModal('wg_fm', 'WireGuard FinalMask (JSON 对象)', '可选配置 Xray FinalMask UDP 混淆（如 udpMasks noise / header / udphop）以缓解运营商 UDP QoS；留空表示不使用。')"
            >
              {{ form.wg_fm ? '已配置 FinalMask · 点击编辑' : '配置 FinalMask JSON' }}
            </button>
          </div>
        </div>
      </div>
    </template>

    <!-- SOCKS5 -->
    <template v-if="vis.socks5_form_on">
      <div v-if="!vis.xray_json_toggle_on" class="fss-kv-band"><span class="fss-kv-band-left">SOCKS5 连接参数</span></div>
      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="服务器地址" hint-key="socks5_chain" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <input
              v-model="form.socks_server"
              type="text"
              maxlength="253"
              class="fss-input fss-ctrl-auto"
              placeholder="域名或 IP"
              v-bind="noAutofillAttrs"
              @input="onSocksQuickPaste"
            />
          </div>
        </div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">服务器端口</div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.socks_port" type="text" maxlength="10" class="fss-input fss-mono fss-ctrl-auto" placeholder="1080" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">用户名（选填）</div>
        <div class="fss-kv-val"><div class="fss-kv-ctrl"><input v-model="form.socks_user" type="text" maxlength="256" class="fss-input fss-ctrl-auto" placeholder="无认证请留空" v-bind="noAutofillAttrs" @input="touch" /></div></div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">密码（选填）</div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <div class="fss-npf-secret fss-ctrl-auto">
              <input v-model="form.socks_pass" type="text" maxlength="256" class="fss-input" :class="{ 'fss-secret-masked': !peekMap.s5_p }" placeholder="无认证请留空" v-bind="noAutofillAttrs" @input="touch" />
              <button type="button" class="fss-npf-eye" :title="peekMap.s5_p ? '隐藏' : '显示'" @click="togglePeek('s5_p')">
                <FssIcon :name="peekMap.s5_p ? 'eye-off' : 'eye'" size="sm" />
              </button>
            </div>
          </div>
        </div>
      </div>
    </template>

    <!-- Chain Proxy -->
    <template v-if="vis.chain_on">
      <div class="fss-kv-band"><span class="fss-kv-band-left">链式代理路由配置</span></div>
      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="前置节点（中转 / 入口）" hint-key="chain_proxy" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <select v-model="form.chain_relay_id" class="fss-select fss-ctrl-auto" @change="touch">
              <option value="">— 请选择前置中转节点 —</option>
              <optgroup v-for="grp in relayOptionGroups" :key="grp.label" :label="`${grp.label} (${grp.items.length})`">
                <option v-for="n in grp.items" :key="n.id" :value="n.id" :disabled="Boolean(n.disabledReason)">
                  {{ n.label }}{{ n.disabledReason ? ` (${n.disabledReason})` : '' }}
                </option>
              </optgroup>
            </select>
          </div>
        </div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="落地节点（出口 / 目标）" hint-key="chain_proxy" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <select v-model="form.chain_landing_id" class="fss-select fss-ctrl-auto" @change="touch">
              <option value="">— 请选择落地出口节点 —</option>
              <optgroup v-for="grp in landingOptionGroups" :key="grp.label" :label="`${grp.label} (${grp.items.length})`">
                <option v-for="n in grp.items" :key="n.id" :value="n.id" :disabled="Boolean(n.disabledReason)">
                  {{ n.label }}{{ n.disabledReason ? ` (${n.disabledReason})` : '' }}
                </option>
              </optgroup>
            </select>
          </div>
        </div>
      </div>
      <div class="fss-kv-row">
        <div class="fss-kv-key">流量转发路径</div>
        <div class="fss-kv-val">
          <div class="fss-chain-box">
            <div v-if="!selectedRelay && !selectedLanding" class="fss-chain-empty">
              <FssIcon name="info" size="xs" />
              <span>请分别选择 <b>前置节点</b> 与 <b>落地节点</b>（同机场 / 同服务器节点禁止互链）。</span>
            </div>
            <div v-else class="fss-chain-topo">
              <div class="fss-chain-step is-local">
                <div class="fss-chain-dot" />
                <div class="fss-chain-role">本地</div>
                <div class="fss-chain-body">
                  <div class="fss-chain-name">路由器</div>
                </div>
              </div>
              <div class="fss-chain-step is-relay" :class="{ 'is-empty': !selectedRelay }">
                <div class="fss-chain-dot" />
                <div class="fss-chain-role">前置</div>
                <div class="fss-chain-body">
                  <div class="fss-chain-proto" :class="getChainProtoClass(selectedRelay)">
                    {{ selectedRelay ? (selectedRelay.typeLabel || '节点') : '未选' }}
                  </div>
                  <div class="fss-chain-name" :title="selectedRelay ? selectedRelay.name : ''">
                    {{ selectedRelay ? selectedRelay.name : '待选择前置节点' }}
                  </div>
                  <div v-if="relayLatInfo" class="fss-chain-lat" :class="relayLatInfo.cls">{{ relayLatInfo.text }}</div>
                </div>
              </div>
              <div class="fss-chain-step is-landing" :class="{ 'is-empty': !selectedLanding }">
                <div class="fss-chain-dot" />
                <div class="fss-chain-role">落地</div>
                <div class="fss-chain-body">
                  <div class="fss-chain-proto" :class="getChainProtoClass(selectedLanding)">
                    {{ selectedLanding ? (selectedLanding.typeLabel || '节点') : '未选' }}
                  </div>
                  <div class="fss-chain-name" :title="selectedLanding ? selectedLanding.name : ''">
                    {{ selectedLanding ? selectedLanding.name : '待选择落地节点' }}
                  </div>
                  <div v-if="landingLatInfo" class="fss-chain-lat" :class="landingLatInfo.cls">{{ landingLatInfo.text }}</div>
                </div>
              </div>
              <div class="fss-chain-step is-target">
                <div class="fss-chain-dot" />
                <div class="fss-chain-role">出口</div>
                <div class="fss-chain-body">
                  <div class="fss-chain-name">目标网站</div>
                  <div v-if="targetLatInfo" class="fss-chain-lat" :class="targetLatInfo.cls">{{ targetLatInfo.text }}</div>
                </div>
              </div>
            </div>
          </div>
        </div>
      </div>
    </template>

    <!-- Bottom Bad-Config / Compatibility Warning Panel (3.5.11 style: placed cleanly below all form rows) -->
    <div v-if="cfgErr || warnings.length || chainLandingIsQuic" class="fss-npf-warn" role="alert">
      <div class="fss-npf-warn-head">⚠️ 协议兼容性 / 配置警示</div>
      <div v-if="cfgErr && cfgErr.zhReason && !warnings.includes(cfgErr.zhReason)" class="fss-npf-warn-line">
        {{ cfgErr.zhReason }}
      </div>
      <div v-for="(w, wi) in warnings" :key="wi" class="fss-npf-warn-line">{{ w }}</div>
      <div v-if="chainLandingIsQuic" class="fss-npf-warn-line">当前落地节点使用 UDP/QUIC 协议（如 WireGuard / Hysteria2 / Mieru UDP / HTTP3），请确保前置节点支持稳定的 UDP 转发。</div>
    </div>

    <!-- Inline JSON Object Sub-Modal (XHTTP extra / FinalMask / Hy2 FinalMask) -->
    <Teleport to="body">
      <div v-if="jsonSubModal.open" class="fss-modal-portal" :data-fss-skin="skin">
        <div class="fss-submask" @click.self="jsonSubModal.open = false">
          <div ref="jsonSubModalRef" class="fss-submodal" :style="jsonSubModalStyle" role="dialog" aria-modal="true" :aria-label="jsonSubModal.title">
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
    </Teleport>
  </div>
</template>

<style scoped>
.fss-npf { display: flex; flex-direction: column; gap: 0; }
.fss-npf-warn {
  margin: 10px 14px;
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

.fss-npf-lbl { font-size: 12px; font-weight: 600; color: var(--fss-text-2); }
.fss-npf-secret {
  position: relative;
  display: inline-flex;
  align-items: center;
  width: fit-content;
  min-width: 164px;
  max-width: 100%;
}
.fss-npf-secret .fss-input {
  field-sizing: content;
  width: auto;
  min-width: 164px;
  max-width: 100%;
  padding-right: 32px;
}
@supports not (field-sizing: content) {
  .fss-npf-secret,
  .fss-npf-secret .fss-input {
    width: 300px;
  }
}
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

.fss-npf-check {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 12.5px;
  color: var(--fss-text);
  cursor: pointer;
  user-select: none;
}
.fss-npf-check input { accent-color: var(--fss-brand); margin: 0; }
.fss-npf-alpn {
  display: flex;
  align-items: center;
  gap: 14px;
  min-height: 28px;
  font-size: 12.5px;
  color: var(--fss-text);
}
.fss-npf-alpn label { display: inline-flex; align-items: center; gap: 5px; cursor: pointer; }
.fss-npf-alpn input { accent-color: var(--fss-brand); margin: 0; }

.fss-npf-json-head { display: flex; align-items: center; justify-content: space-between; gap: 8px; flex-wrap: wrap; }
.fss-npf-json-acts { display: flex; align-items: center; gap: 6px; flex-wrap: wrap; }

/* Classic 3.6.11 Vertical 4-Hop Chain Topology Preview */
.fss-chain-box {
  width: 100%;
  max-width: 440px;
  padding: 9px 11px;
  border-radius: var(--fss-radius);
  background: linear-gradient(180deg, rgba(16, 24, 38, 0.72), rgba(11, 17, 28, 0.84));
  border: 1px solid var(--fss-border-strong);
  color: var(--fss-text);
  font-size: 12px;
  line-height: 1.45;
  box-shadow: inset 0 1px 0 rgba(255, 255, 255, 0.03);
}
.fss-chain-empty {
  display: flex;
  align-items: flex-start;
  gap: 7px;
  color: var(--fss-text-2);
  font-size: 12px;
  line-height: 1.5;
}
.fss-chain-topo {
  display: flex;
  flex-direction: column;
  gap: 2px;
}
.fss-chain-step {
  position: relative;
  display: flex;
  align-items: center;
  gap: 7px;
  min-height: 24px;
  padding: 2px 0 2px 17px;
}
.fss-chain-step:not(:last-child)::before {
  content: "";
  position: absolute;
  left: 5px;
  top: 16px;
  bottom: -10px;
  width: 1.5px;
  background: linear-gradient(180deg, rgba(148, 163, 184, 0.52), rgba(148, 163, 184, 0.22));
}
.fss-chain-dot {
  position: absolute;
  left: 2px;
  top: 50%;
  transform: translateY(-50%);
  width: 7px;
  height: 7px;
  border-radius: 999px;
  background: #94a3b8;
}
.fss-chain-step.is-local .fss-chain-dot {
  background: #94a3b8;
  box-shadow: 0 0 0 2px rgba(148, 163, 184, 0.18);
}
.fss-chain-step.is-relay .fss-chain-dot {
  background: #38bdf8;
  box-shadow: 0 0 0 2px rgba(56, 189, 248, 0.22), 0 0 8px rgba(56, 189, 248, 0.45);
}
.fss-chain-step.is-landing .fss-chain-dot {
  background: #a78bfa;
  box-shadow: 0 0 0 2px rgba(167, 139, 250, 0.22), 0 0 8px rgba(167, 139, 250, 0.45);
}
.fss-chain-step.is-target .fss-chain-dot {
  background: #4ade80;
  box-shadow: 0 0 0 2px rgba(74, 222, 128, 0.22);
}
.fss-chain-step.is-empty .fss-chain-dot {
  background: transparent;
  border: 1.5px solid rgba(148, 163, 184, 0.55);
  box-shadow: none;
}
.fss-chain-role {
  flex: 0 0 auto;
  min-width: 30px;
  padding: 1px 5px;
  border-radius: 4px;
  background: rgba(148, 163, 184, 0.14);
  border: 1px solid rgba(148, 163, 184, 0.22);
  color: #cbd5e1;
  font-size: 10px;
  font-weight: 700;
  line-height: 1.35;
  text-align: center;
}
.fss-chain-step.is-relay .fss-chain-role {
  background: rgba(56, 189, 248, 0.14);
  border-color: rgba(56, 189, 248, 0.30);
  color: #bae6fd;
}
.fss-chain-step.is-landing .fss-chain-role {
  background: rgba(167, 139, 250, 0.14);
  border-color: rgba(167, 139, 250, 0.30);
  color: #ddd6fe;
}
.fss-chain-step.is-target .fss-chain-role {
  background: rgba(74, 222, 128, 0.12);
  border-color: rgba(74, 222, 128, 0.28);
  color: #bbf7d0;
}
.fss-chain-step.is-empty .fss-chain-role {
  background: rgba(148, 163, 184, 0.08);
  border-color: rgba(148, 163, 184, 0.18);
  color: #94a3b8;
}
.fss-chain-body {
  flex: 1 1 auto;
  min-width: 0;
  display: flex;
  align-items: center;
  gap: 6px;
}
.fss-chain-proto {
  flex: 0 0 auto;
  padding: 1px 6px;
  border-radius: 4px;
  border: 1px solid rgba(148, 163, 184, 0.28);
  background: rgba(148, 163, 184, 0.14);
  color: #e2e8f0;
  font-size: 10px;
  font-weight: 600;
  line-height: 1.35;
}
.fss-chain-proto.is-empty { background: rgba(148, 163, 184, 0.10); border-color: rgba(148, 163, 184, 0.24); color: #94a3b8; }
.fss-chain-proto.proto-ss, .fss-chain-proto.proto-ssr { background: rgba(34, 197, 94, 0.18); border-color: rgba(34, 197, 94, 0.30); color: #bbf7d0; }
.fss-chain-proto.proto-vmess, .fss-chain-proto.proto-vless { background: rgba(59, 130, 246, 0.18); border-color: rgba(59, 130, 246, 0.32); color: #bfdbfe; }
.fss-chain-proto.proto-trojan { background: rgba(245, 158, 11, 0.18); border-color: rgba(245, 158, 11, 0.28); color: #ffe6b8; }
.fss-chain-proto.proto-naive { background: rgba(20, 184, 166, 0.18); border-color: rgba(20, 184, 166, 0.28); color: #ccfbf1; }
.fss-chain-proto.proto-tuic { background: rgba(234, 88, 12, 0.18); border-color: rgba(234, 88, 12, 0.28); color: #ffdfcf; }
.fss-chain-proto.proto-hy2 { background: rgba(168, 85, 247, 0.18); border-color: rgba(168, 85, 247, 0.30); color: #f1dcff; }
.fss-chain-proto.proto-anytls { background: rgba(234, 179, 8, 0.18); border-color: rgba(234, 179, 8, 0.28); color: #fef3c7; }
.fss-chain-proto.proto-mieru { background: rgba(6, 182, 212, 0.18); border-color: rgba(6, 182, 212, 0.30); color: #cffafe; }
.fss-chain-proto.proto-wireguard { background: rgba(239, 68, 68, 0.18); border-color: rgba(248, 113, 113, 0.34); color: #fecaca; }
.fss-chain-proto.proto-socks5 { background: rgba(14, 165, 233, 0.18); border-color: rgba(56, 189, 248, 0.30); color: #bae6fd; }
.fss-npf-wg-tip {
  display: flex;
  align-items: flex-start;
  gap: 8px;
  margin: 8px 14px 4px;
  padding: 8px 10px;
  border-radius: 6px;
  background: rgba(245, 158, 11, 0.10);
  border: 1px solid rgba(245, 158, 11, 0.28);
  color: var(--fss-text-2);
  font-size: 12px;
  line-height: 1.5;
}
.fss-npf-wg-tip strong { color: #fbbf24; }
.fss-wg-conf-box {
  display: flex;
  flex-direction: column;
  gap: 8px;
  padding: 10px 14px;
}
.fss-wg-conf-acts {
  display: flex;
  justify-content: flex-end;
  gap: 8px;
}
.fss-chain-name {
  flex: 1 1 auto;
  min-width: 0;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
  color: #f1f5f9;
  font-size: 12px;
  font-weight: 500;
}
.fss-chain-step.is-local .fss-chain-name,
.fss-chain-step.is-target .fss-chain-name { color: #cbd5e1; font-weight: 400; }
.fss-chain-step.is-empty .fss-chain-name { color: #94a3b8; font-style: italic; font-weight: 400; }
.fss-chain-lat {
  flex: 0 0 auto;
  padding: 1px 6px;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.06);
  border: 1px solid rgba(255, 255, 255, 0.08);
  font-family: var(--fss-mono);
  font-size: 10px;
  font-weight: 600;
  line-height: 1.35;
  color: #94a3b8;
  white-space: nowrap;
}
.fss-chain-lat.lat-fast { color: #4ade80; border-color: rgba(74, 222, 128, 0.25); background: rgba(34, 197, 94, 0.10); }
.fss-chain-lat.lat-mid { color: #fbbf24; border-color: rgba(251, 191, 36, 0.28); background: rgba(245, 158, 11, 0.10); }
.fss-chain-lat.lat-slow { color: #f87171; border-color: rgba(248, 113, 113, 0.30); background: rgba(239, 68, 68, 0.12); }

.fss-submask {
  position: fixed;
  inset: 0;
  z-index: 100040;
  background: var(--fss-mask);
  backdrop-filter: blur(4px);
}
.fss-submodal {
  position: fixed;
  width: min(560px, calc(100vw - 24px));
  max-height: 88vh;
  display: flex;
  flex-direction: column;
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
</style>
