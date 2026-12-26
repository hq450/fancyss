<script setup>
import { ref, computed, watch } from 'vue';
import {
  INGRESS_MODES,
  MODE_LABELS,
  PORT_PRESETS,
  cardDisplayName,
  createDevice,
  createRule,
  describeGateShort,
  fixedNodeProblem,
  formatMemberTarget,
  getGroupStrategyInfo,
  getIngressModeInfo,
  isValidIpv4,
  isValidIpv4OrCidr,
  keyToTarget,
  preservedNodeOption,
  resolveMainTargetInfo,
  resolveNodeTarget,
  shuntNodeProblem,
  targetToKey,
  validResolution,
  validateMac,
  validatePortExpr,
} from '../shunt/schema.js';
import DeviceIcon from './DeviceIcon.vue';
import DevicePoolPicker from './DevicePoolPicker.vue';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';

const props = defineProps({
  open: { type: Boolean, default: false },
  mode: { type: String, default: 'create' }, // 'create' | 'edit' | 'members'
  copy: Boolean,
  editCard: { type: Object, default: null },
  mainMode: { type: Number, default: 7 },
  proxyIpv6: { type: Boolean, default: false },
  lanDevices: { type: Array, default: () => [] },
  tailscalePeers: { type: Array, default: () => [] },
  tailscalePeersLoaded: { type: Boolean, default: true },
  tailscalePeersLoading: { type: Boolean, default: false },
  devices: { type: Array, default: () => [] },
  nodes: { type: Array, default: () => [] },
  nodeGroups: { type: Array, default: () => [] },
  mainTarget: { type: Object, default: null },
  currentNode: { type: Object, default: null },
  presets: { type: Array, default: () => [] },
  presetMeta: { type: Object, default: () => ({}) },
});

const emit = defineEmits(['close', 'save', 'open-guide', 'open-import', 'refresh-tailscale']);

const modalRef = ref(null);
useModalA11y(() => props.open, modalRef, () => emit('close'));
const { modalStyle } = usePluginModalPosition(() => props.open, modalRef, {
  fallbackWidth: () => (props.mode === 'members' ? 600 : 660),
  matchViewportWidth: false,
  verticalAnchor: 'top',
  topOffset: 20,
  maxTopRatio: 0.10,
  maxHeightRatio: 0.88,
  fixedHeight: () => (props.mode === 'members' ? 560 : 640),
  watchSources: () => `${props.mode}:${step.value}`,
});

const iconNames = { pc: 'PC', phone: '手机', tv: '电视', nas: 'NAS', game: '游戏机', chip: 'IoT', device: '其它' };
const KERNEL_MODES = [
  { value: 0, label: '不通过代理', badge: '零开销直连', desc: '所有流量直接放行，不进入代理核心，适合 IoT / 打印机。' },
  { value: 2, label: '大陆白名单', badge: '日常推荐', desc: '国内 IP 直连，海外与黑名单流量走主节点。' },
  { value: 1, label: 'GFWList 模式', badge: '按名单', desc: '仅代理 GFWList 与黑名单目标，其余全部直连。' },
  { value: 3, label: '游戏模式', badge: '全端口 + UDP', desc: '大陆白名单基础上默认放行全端口与 UDP 联机流量。' },
  { value: 5, label: '全局模式', badge: '全量代理', desc: '除私有 IP 和白名单外，全部流量走代理。' },
  { value: 6, label: '回国模式', badge: '境外使用', desc: '身处海外时通过国内节点访问国内服务。' },
];

const QUICK_STARTER_IDS = ['chnlist', 'ai', 'youtube', 'media', 'telegram', 'github'];

const mainInfo = computed(() =>
  resolveMainTargetInfo(props.mainTarget, props.nodes, props.currentNode, props.nodeGroups)
);

const step = ref(1);
const errorMsg = ref('');
const showAdvancedGate = ref(false);
const form = ref(createDevice({ mode: 7 }));
const xDefaultKey = ref('main');
const origDefaultTarget = ref(null);
const starterRules = ref([]);

const isMembersOnly = computed(() => props.mode === 'members');
const isEdit = computed(() => props.mode === 'edit' && Boolean(props.editCard) && !props.copy);
const fine = computed(() => form.value.mode === 7);

const otherDevices = computed(() =>
  (props.devices || []).filter((c) => !props.editCard || c.id !== props.editCard.id)
);

const preservedDefaultOption = computed(() =>
  preservedNodeOption(xDefaultKey.value, origDefaultTarget.value, props.nodes, props.nodeGroups)
);

const customPortCheck = computed(() =>
  form.value.gate?.ports === 'custom'
    ? validatePortExpr(form.value.gate.custom_ports, { required: true, maxSlots: 15 })
    : { ok: true }
);

const modalTitle = computed(() => {
  if (isMembersOnly.value) return `管理适用设备 · ${cardDisplayName(form.value)}`;
  if (props.copy) return '复制分流策略';
  if (isEdit.value) return `编辑分流策略 · ${cardDisplayName(form.value)}`;
  return '新建分流策略';
});

function buildStarterOptions() {
  const byId = new Map((props.presets || []).map((p) => [p.id, p]));
  const metaItems = props.presetMeta?.items || {};
  const list = [];
  for (const id of QUICK_STARTER_IDS) {
    const p = byId.get(id);
    if (!p) continue;
    const m = metaItems[id] || {};
    const isDirect = id === 'chnlist' || p.policy === 'direct';
    list.push({
      id,
      name: m.label || (p.name && p.name !== id ? p.name : '') || p.name || id,
      desc: m.description || (isDirect ? '中国大陆常见域名与 IP 段直连' : '常用精细分流预设'),
      siteCount: m.siteCount || 0,
      ipCount: m.ipCount || 0,
      checked: false,
      targetKey: isDirect ? 'direct' : 'main',
    });
  }
  return list;
}

watch(
  () => [props.open, props.editCard, props.mode, props.copy],
  () => {
    if (!props.open) return;
    errorMsg.value = '';
    step.value = 1;
    showAdvancedGate.value = false;
    if (props.editCard) {
      form.value = createDevice(JSON.parse(JSON.stringify(props.editCard)));
    } else {
      form.value = createDevice({
        mode: props.mainMode === 7 ? 7 : 2,
        icon: 'device',
        members: [],
        gate: {
          ingress_mode: 'chnroute',
          ports: props.mainMode === 7 ? 'all' : 'common',
          custom_ports: '',
          udp: true,
          quic_block: true,
        },
      });
    }
    origDefaultTarget.value = JSON.parse(JSON.stringify(form.value.default_target || { kind: 'main' }));
    xDefaultKey.value = targetToKey(origDefaultTarget.value);
    starterRules.value = buildStarterOptions();
  },
  { immediate: true }
);

watch([form, xDefaultKey], () => { errorMsg.value = ''; }, { deep: true });

function chooseEngine(kind) {
  if (kind === 'xray') {
    form.value.mode = 7;
    if (form.value.gate.ports === 'common') form.value.gate.ports = 'all';
    form.value.gate.udp = true;
  } else {
    if (form.value.mode === 7) {
      form.value.mode = 2;
      form.value.gate.ports = 'common';
    }
  }
}

function chooseKernelMode(val) {
  form.value.mode = val;
  if (val === 3) {
    form.value.gate.ports = 'all';
    form.value.gate.udp = true;
    form.value.gate.quic_block = false;
  } else if (val === 0) {
    form.value.gate.udp = false;
    form.value.gate.quic_block = false;
  }
}

function chooseIngress(val) {
  form.value.gate.ingress_mode = val;
  if (val === 'all') {
    const cn = starterRules.value.find((s) => s.id === 'chnlist');
    if (cn) cn.checked = true;
  }
}

function autoNameIfBlank() {
  if (String(form.value.name || '').trim()) return;
  const members = form.value.members || [];
  if (members.length === 1) {
    form.value.name = members[0].label || formatMemberTarget(members[0]) || '专属分流策略';
  } else if (members.length > 1) {
    form.value.name = `${members[0].label || '设备'}等 ${members.length} 台设备`;
  }
}

function validateMembersList(members) {
  for (const m of members || []) {
    if (m.match_mode === 'ip' && !isValidIpv4OrCidr(m.ip)) {
      return `成员「${m.label || m.ip}」IPv4 或 CIDR 格式无效`;
    }
    if (m.match_mode === 'ip_mac') {
      if (!isValidIpv4(m.ip)) return `成员「${m.label || m.ip}」IP+MAC 匹配需要单个 IPv4 地址`;
      const mv = validateMac(m.mac);
      if (!mv.ok) return mv.reason;
    }
    if (m.match_mode === 'mac') {
      const mv = validateMac(m.mac);
      if (!mv.ok) return mv.reason;
    }
  }
  return '';
}

function goStep(target) {
  errorMsg.value = '';
  if (target > step.value && step.value === 1) {
    const mErr = validateMembersList(form.value.members);
    if (mErr) { errorMsg.value = mErr; return; }
    autoNameIfBlank();
  }
  if (target > step.value && step.value === 2) {
    if (form.value.mode !== 0 && !customPortCheck.value.ok) {
      showAdvancedGate.value = true;
      errorMsg.value = customPortCheck.value.reason;
      return;
    }
  }
  step.value = target;
}

function submit() {
  errorMsg.value = '';
  const mErr = validateMembersList(form.value.members);
  if (mErr) {
    errorMsg.value = mErr;
    return;
  }
  if (isMembersOnly.value) {
    emit('save', { ...form.value, members: form.value.members.map((m) => ({ ...m })) });
    return;
  }
  autoNameIfBlank();
  const keepDefault = xDefaultKey.value === targetToKey(origDefaultTarget.value) &&
    resolveNodeTarget(origDefaultTarget.value, props.nodes, props.currentNode, [], props.nodeGroups, props.mainTarget).status !== 'rebound';
  const nextDefault = keepDefault ? form.value.default_target : keyToTarget(xDefaultKey.value, props.nodes, origDefaultTarget.value, props.nodeGroups);

  if (form.value.mode !== 0 && form.value.gate?.ports === 'custom' && !customPortCheck.value.ok) {
    showAdvancedGate.value = true;
    errorMsg.value = customPortCheck.value.reason;
    return;
  }
  const hasActiveMember = (form.value.members || []).some((m) => m.enabled !== false);
  if (fine.value && form.value.enabled !== false && hasActiveMember && form.value.gate?.ingress_mode !== 'on_demand') {
    const resolved = resolveNodeTarget(nextDefault, props.nodes, props.currentNode, [], props.nodeGroups, props.mainTarget);
    if (!validResolution(resolved)) {
      errorMsg.value = resolved.reason || resolved.node?.cfgErr || '兜底出站不可用，请重新选择';
      return;
    }
  }

  let rules = [...(form.value.rules || [])];
  if (!isEdit.value && !props.copy && fine.value) {
    for (const s of starterRules.value) {
      if (!s.checked) continue;
      rules.push(createRule({
        name: s.name,
        match_type: 'preset',
        preset_id: s.id,
        network: 'tcp,udp',
        port: '',
        target: keyToTarget(s.targetKey, props.nodes, null, props.nodeGroups),
      }));
    }
  }

  const nextCard = createDevice({
    ...form.value,
    name: String(form.value.name || '').trim() || (fine.value ? '新建 Xray 分流策略' : `新建${MODE_LABELS[form.value.mode]}`),
    rules,
    default_target: nextDefault,
  });
  emit('save', nextCard);
}
</script>

<template>
  <div v-if="open" class="fss-modal-mask" @click.self="emit('close')">
    <div
      ref="modalRef"
      class="fss-modal"
      :class="{ 'is-wide': !isMembersOnly }"
      :style="modalStyle"
      role="dialog"
      aria-modal="true"
      :aria-label="modalTitle"
      tabindex="-1"
    >
      <div class="fss-modal-head">
        <span>{{ modalTitle }}</span>
        <button type="button" class="fss-icon-btn" aria-label="关闭弹窗" @click="emit('close')">×</button>
      </div>

      <!-- 3-Step Indicator (hidden in compact Manage Members mode) -->
      <div v-if="!isMembersOnly" class="fss-stepper" role="tablist" aria-label="策略配置步骤">
        <button
          type="button"
          class="fss-step-tab"
          :class="{ 'is-active': step === 1, done: step > 1 }"
          @click="goStep(1)"
        >
          <span class="fss-step-num">1</span>
          <span>策略名称与设备</span>
        </button>
        <span class="fss-step-arr">›</span>
        <button
          type="button"
          class="fss-step-tab"
          :class="{ 'is-active': step === 2, done: step > 2 }"
          @click="goStep(2)"
        >
          <span class="fss-step-num">2</span>
          <span>分流方式与出口</span>
        </button>
        <span class="fss-step-arr">›</span>
        <button
          type="button"
          class="fss-step-tab"
          :class="{ 'is-active': step === 3 }"
          @click="goStep(3)"
        >
          <span class="fss-step-num">3</span>
          <span>{{ isEdit ? '核对修改' : (fine ? '起步规则与确认' : '确认创建') }}</span>
        </button>
      </div>

      <div class="fss-modal-body">
        <!-- Focused Manage Members Mode -->
        <template v-if="isMembersOnly">
          <div class="fss-tip-box is-info">
            同一策略内的多台设备（含局域网 IP/MAC 与 Tailscale 100.x IP）共享同一条防火墙链与 Xray 入站。增删已启用策略的成员仅触发防火墙热更新（Tier 2），不会重启 Xray。
          </div>
          <DevicePoolPicker
            v-model="form.members"
            :lan-devices="lanDevices"
            :tailscale-peers="tailscalePeers"
            :tailscale-peers-loaded="tailscalePeersLoaded"
            :tailscale-peers-loading="tailscalePeersLoading"
            :other-devices="otherDevices"
            :proxy-ipv6="proxyIpv6"
            @refresh-tailscale="emit('refresh-tailscale')"
          />
        </template>

        <!-- Step 1: Name, Icon & Multi-Device Pool -->
        <template v-else-if="step === 1">
          <div v-if="copy" class="fss-tip-box is-info">
            已复制原策略的规则与闸门配置，请命名并勾选新的适用设备（也可留空保存为待命模板）。
          </div>
          <div class="fss-row-between">
            <span class="fss-step-lead">为这组规则起个直观的名字，并勾选适用设备（支持单台、多台或 0 台待命）</span>
            <button
              v-if="!isEdit && !copy"
              type="button"
              class="fss-link-mini"
              @click="emit('close'); emit('open-import')"
            >
              📥 导入共享模板 →
            </button>
          </div>
          <div class="fss-form-row">
            <label class="fss-form-label">策略名称</label>
            <input
              v-model="form.name"
              class="fss-input fss-flex-1"
              placeholder="如：主力手机（在家+出门）/ AI 精细分流 / IoT 直连"
            />
          </div>
          <div class="fss-form-row">
            <label class="fss-form-label">策略图标</label>
            <div class="fss-seg">
              <button
                v-for="(text, name) in iconNames"
                :key="name"
                type="button"
                class="fss-seg-btn"
                :class="{ 'is-active': form.icon === name }"
                :aria-pressed="form.icon === name"
                @click="form.icon = name"
              >
                <DeviceIcon :name="name" />{{ text }}
              </button>
            </div>
          </div>

          <DevicePoolPicker
            v-model="form.members"
            :lan-devices="lanDevices"
            :tailscale-peers="tailscalePeers"
            :tailscale-peers-loaded="tailscalePeersLoaded"
            :tailscale-peers-loading="tailscalePeersLoading"
            :other-devices="otherDevices"
            :proxy-ipv6="proxyIpv6"
            @refresh-tailscale="emit('refresh-tailscale')"
          />
        </template>

        <!-- Step 2: Engine, Mode / Ingress & Collapsible Advanced Gate -->
        <template v-else-if="step === 2">
          <div class="fss-step-lead">选择该策略的流量处理引擎：</div>
          <div class="fss-engine-grid">
            <button
              type="button"
              class="fss-engine-card"
              :class="{ 'is-active': !fine }"
              @click="chooseEngine('kernel')"
            >
              <div class="fss-engine-head">
                <strong>⚡ 内核直控（iptables）</strong>
                <span class="fss-badge fss-badge--kernel">零核心开销</span>
              </div>
              <p>直接在路由器内核按模式放行或转发至主节点，不占用 Xray 专属入站；最适合 IoT 直连、游戏机或纯模式控制。</p>
            </button>
            <button
              type="button"
              class="fss-engine-card"
              :class="{ 'is-active': fine }"
              @click="chooseEngine('xray')"
            >
              <div class="fss-engine-head">
                <strong>🧭 Xray 精细分流</strong>
                <span class="fss-badge fss-badge--proxy">多节点路由</span>
              </div>
              <p>分配独立 Xray 入站规则树，可按域名、IP、协议、端口分别指定美国 / 新加坡 / 直连 / 屏蔽等不同出口。</p>
            </button>
          </div>

          <!-- Kernel Sub-Modes -->
          <div v-if="!fine" class="fss-sub-panel">
            <div class="fss-sub-title">选择内核分流模式</div>
            <div class="fss-mode-grid">
              <button
                v-for="m in KERNEL_MODES"
                :key="m.value"
                type="button"
                class="fss-mode-opt"
                :class="{ 'is-active': form.mode === m.value }"
                @click="chooseKernelMode(m.value)"
              >
                <div class="fss-mode-opt-top">
                  <strong>{{ m.label }}</strong>
                  <span class="fss-mini-tag">{{ m.badge }}</span>
                </div>
                <span>{{ m.desc }}</span>
              </button>
            </div>
          </div>

          <!-- Xray Ingress & Fallback -->
          <div v-else class="fss-sub-panel">
            <div class="fss-row-between">
              <div class="fss-sub-title">选择 Xray 入口引流档位</div>
              <button type="button" class="fss-link-mini" @click="emit('open-guide', form.gate.ingress_mode)">
                📖 三种引流模式原理对比
              </button>
            </div>
            <div class="fss-ingress-grid">
              <button
                v-for="im in INGRESS_MODES"
                :key="im.value"
                type="button"
                class="fss-mode-opt"
                :class="{ 'is-active': form.gate.ingress_mode === im.value }"
                @click="chooseIngress(im.value)"
              >
                <div class="fss-mode-opt-top">
                  <strong>{{ im.shortLabel }}</strong>
                  <span class="fss-mini-tag">{{ im.badge }}</span>
                </div>
                <span>{{ im.subtitle }}</span>
              </button>
            </div>

            <div v-if="form.gate.ingress_mode === 'on_demand'" class="fss-tip-box is-info">
              按需引流无需设置兜底出站：仅规则涉及的候选 IP 与黑名单进入 Xray，未命中规则的流量内核直连或经 Xray 尾部隐式直连。
            </div>
            <template v-else>
              <div v-if="form.gate.ingress_mode === 'all'" class="fss-tip-box is-warn">
                ⚠️ 全局引流会将国内与海外流量全部导入 Xray。下一步已为您默认勾选「国内常见 (chnlist) → 直连」，避免国内流量误走代理。
              </div>
              <div class="fss-form-row">
                <label class="fss-form-label">兜底出站</label>
                <select v-model="xDefaultKey" class="fss-select fss-flex-1">
                  <option v-if="preservedDefaultOption" :value="preservedDefaultOption.key">
                    {{ preservedDefaultOption.label }}
                  </option>
                  <option value="main" :disabled="Boolean(mainInfo.problem)">
                    ⭐ 当前主节点 ({{ mainInfo.optionLabel }})
                  </option>
                  <option value="direct">🟢 Xray 直连 (DIRECT)</option>
                  <option value="block">🔴 Xray 屏蔽 (REJECT)</option>
                  <optgroup v-if="nodeGroups.length" label="⚡ 虚拟节点">
                    <option
                      v-for="g in nodeGroups"
                      :key="g.id"
                      :value="`group:${g.id}`"
                    >
                      ⚡ {{ g.name || g.id }} [{{ getGroupStrategyInfo(g.strategy).shortLabel }}]
                    </option>
                  </optgroup>
                  <optgroup label="指定代理节点">
                    <option
                      v-for="n in nodes"
                      :key="n.id"
                      :value="n.identity ? `node:${n.id}@${n.identity}` : `node:${n.id}`"
                      :disabled="Boolean(fixedNodeProblem(n))"
                    >
                      {{ n.name }} [{{ n.typeName }}]{{ fixedNodeProblem(n) ? ' · ' + fixedNodeProblem(n) : '' }}
                    </option>
                  </optgroup>
                </select>
              </div>
            </template>
          </div>

          <!-- Collapsible Advanced Gate -->
          <div v-if="form.mode !== 0" class="fss-adv-gate">
            <button
              type="button"
              class="fss-adv-toggle"
              :aria-expanded="showAdvancedGate"
              @click="showAdvancedGate = !showAdvancedGate"
            >
              <span>{{ showAdvancedGate ? '▾' : '▸' }} 高级入口闸门（TCP 端口 / UDP / QUIC）</span>
              <span class="fss-adv-summary">{{ describeGateShort(form.gate).join(' · ') }}</span>
            </button>
            <div v-if="showAdvancedGate" class="fss-adv-body">
              <div class="fss-form-row">
                <label class="fss-form-label">代理端口</label>
                <select v-model="form.gate.ports" class="fss-select fss-flex-1">
                  <option v-for="p in PORT_PRESETS" :key="p.value" :value="p.value">{{ p.label }}</option>
                </select>
              </div>
              <div v-if="form.gate.ports === 'custom'" class="fss-form-row">
                <label class="fss-form-label">自定义端口</label>
                <div class="fss-flex-1">
                  <input
                    v-model="form.gate.custom_ports"
                    class="fss-input fss-mono"
                    style="width:100%"
                    :class="{ 'is-invalid': !customPortCheck.ok }"
                    placeholder="如 80,443,8080-8090（最多 15 槽位）"
                  />
                  <div v-if="!customPortCheck.ok" class="fss-field-err">{{ customPortCheck.reason }}</div>
                </div>
              </div>
              <div class="fss-gate-checks">
                <label>
                  <input v-model="form.gate.udp" type="checkbox" />
                  <span>开启 UDP 代理（将待代理目标 UDP 流量送入代理核心）</span>
                </label>
                <label>
                  <input v-model="form.gate.quic_block" type="checkbox" />
                  <span>拦截海外 UDP 443（QUIC 屏蔽，促使视频/网页回退稳定 TCP）</span>
                </label>
              </div>
            </div>
          </div>
        </template>

        <!-- Step 3: Starter Rules (optional) & Review Summary -->
        <template v-else>
          <div class="fss-summary-card">
            <div class="fss-sum-head">
              <DeviceIcon :name="form.icon" />
              <strong>{{ form.name || '未命名策略' }}</strong>
              <span class="fss-badge" :class="fine ? 'fss-badge--proxy' : 'fss-badge--kernel'">
                {{ MODE_LABELS[form.mode] }}
              </span>
              <span v-if="fine" class="fss-badge fss-badge--muted">
                {{ getIngressModeInfo(form.gate.ingress_mode).shortLabel }}
              </span>
            </div>
            <div class="fss-sum-rows">
              <div>
                <span class="fss-sum-k">适用设备：</span>
                <template v-if="form.members.length">
                  <span>{{ form.members.map(m => `${m.label || formatMemberTarget(m)} (${formatMemberTarget(m)})`).join('、') }}</span>
                </template>
                <span v-else class="fss-muted-txt">0 台（将以「待命模板」保存，不占用端口与防火墙规则）</span>
              </div>
              <div v-if="form.mode !== 0">
                <span class="fss-sum-k">入口闸门：</span>
                <span>{{ describeGateShort(form.gate).join(' · ') }}</span>
              </div>
            </div>
          </div>

          <div v-if="!isEdit && !copy && fine && starterRules.length" class="fss-starter-box">
            <div class="fss-sub-title">快速起步规则（可选，也可不勾选并在创建后于画板上自由编排）</div>
            <div class="fss-starter-list">
              <div
                v-for="s in starterRules"
                :key="s.id"
                class="fss-starter-row"
                :class="{ checked: s.checked }"
              >
                <label class="fss-starter-left">
                  <input v-model="s.checked" type="checkbox" />
                  <div class="fss-starter-info">
                    <div class="fss-starter-name">
                      <strong>{{ s.name }}</strong>
                      <span v-if="s.siteCount || s.ipCount" class="fss-mini-tag">
                        {{ s.siteCount ? `${s.siteCount} 域名` : '' }}{{ s.siteCount && s.ipCount ? ' · ' : '' }}{{ s.ipCount ? `${s.ipCount} IP` : '' }}
                      </span>
                    </div>
                    <span class="fss-starter-desc">{{ s.desc }}</span>
                  </div>
                </label>
                <select v-if="s.checked" v-model="s.targetKey" class="fss-select fss-starter-sel">
                  <option value="main" :disabled="Boolean(mainInfo.problem)">⭐ 当前主节点 ({{ mainInfo.optionLabel }})</option>
                  <option value="direct">🟢 Xray 直连</option>
                  <option value="block">🔴 Xray 屏蔽</option>
                  <optgroup v-if="nodeGroups.length" label="⚡ 虚拟节点">
                    <option
                      v-for="g in nodeGroups"
                      :key="g.id"
                      :value="`group:${g.id}`"
                    >⚡ {{ g.name || g.id }}</option>
                  </optgroup>
                  <optgroup label="指定节点">
                    <option
                      v-for="n in nodes"
                      :key="n.id"
                      :value="n.identity ? `node:${n.id}@${n.identity}` : `node:${n.id}`"
                      :disabled="Boolean(fixedNodeProblem(n))"
                    >{{ n.name }}</option>
                  </optgroup>
                </select>
              </div>
            </div>
          </div>

          <div v-else class="fss-tip-box is-info">
            {{ isEdit ? '核对以上设置无误后点击「保存修改」，修改将先写入当前草稿，点击底部「应用」后热生效。' : '创建后可在策略卡片画板上随时添加设备、切换模式或编排分流连线。' }}
          </div>
        </template>

        <div v-if="errorMsg" class="fss-err-bar" role="alert">⚠️ {{ errorMsg }}</div>
      </div>

      <div class="fss-modal-foot">
        <template v-if="isMembersOnly">
          <button type="button" class="fss-btn" @click="emit('close')">取消</button>
          <button type="button" class="fss-btn fss-btn--primary" @click="submit">保存适用设备</button>
        </template>
        <template v-else>
          <button type="button" class="fss-btn" @click="emit('close')">取消</button>
          <div class="fss-foot-spacer" />
          <button v-if="step > 1" type="button" class="fss-btn" @click="goStep(step - 1)">← 上一步</button>
          <button v-if="isEdit && step < 3" type="button" class="fss-btn" @click="submit">直接保存</button>
          <button v-if="step < 3" type="button" class="fss-btn fss-btn--primary" @click="goStep(step + 1)">下一步 →</button>
          <button v-else type="button" class="fss-btn fss-btn--primary" @click="submit">
            {{ isEdit ? '保存修改' : '创建分流策略' }}
          </button>
        </template>
      </div>
    </div>
  </div>
</template>

<style scoped>
.fss-modal-mask {
  position: fixed;
  inset: 0;
  z-index: 9999;
  background: var(--fss-mask);
  backdrop-filter: blur(4px);
}
.fss-modal {
  position: fixed;
  width: min(600px, calc(100vw - 24px));
  max-height: min(88dvh, 760px);
  display: flex;
  flex-direction: column;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-modal-border, var(--fss-brand-border));
  background: var(--fss-modal-bg);
  box-shadow: var(--fss-modal-shadow);
  overflow: hidden;
  color: var(--fss-text);
}
.fss-modal.is-wide { width: min(660px, calc(100vw - 24px)); }

.fss-modal-head {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 10px 14px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  font-size: 13px;
  font-weight: 600;
}

.fss-stepper {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  gap: 6px;
  padding: 8px 14px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  overflow-x: auto;
}
.fss-step-tab {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 4px 9px;
  border-radius: var(--fss-radius-pill);
  border: 1px solid transparent;
  background: transparent;
  color: var(--fss-text-3);
  font-family: inherit;
  font-size: 11.5px;
  cursor: pointer;
  white-space: nowrap;
}
.fss-step-tab.is-active {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
}
.fss-step-tab.done {
  color: var(--fss-text-2);
}
.fss-step-num {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 17px;
  height: 17px;
  border-radius: 50%;
  background: rgba(255, 255, 255, 0.08);
  font-size: 10.5px;
  font-weight: 700;
}
.fss-step-tab.is-active .fss-step-num {
  background: var(--fss-primary-bg);
  color: var(--fss-primary-fg);
}
.fss-step-tab.done .fss-step-num {
  background: var(--fss-direct-soft);
  color: var(--fss-direct-text);
}
.fss-step-arr { color: var(--fss-text-3); font-size: 13px; }

.fss-modal-body {
  flex: 1;
  min-height: 0;
  padding: 12px 14px;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 10px;
}
.fss-modal-body > * { flex-shrink: 0; }

.fss-row-between {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
}
.fss-step-lead { font-size: 11.5px; color: var(--fss-text-2); }

.fss-form-row {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
}
.fss-form-label {
  width: 70px;
  flex: none;
  font-size: 12px;
  color: var(--fss-text-2);
}
.fss-flex-1 { flex: 1; min-width: 160px; }

.fss-seg { display: inline-flex; gap: 4px; flex-wrap: wrap; }
.fss-seg-btn {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  height: 26px;
  padding: 0 7px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text-2);
  font-family: inherit;
  font-size: 11px;
  cursor: pointer;
}
.fss-seg-btn.is-active {
  border-color: var(--fss-brand);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
}

.fss-engine-grid {
  display: grid;
  grid-template-columns: 1fr 1fr;
  gap: 8px;
}
.fss-engine-card {
  text-align: left;
  padding: 10px 11px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  color: var(--fss-text);
  font-family: inherit;
  cursor: pointer;
  display: flex;
  flex-direction: column;
  gap: 5px;
  transition: border-color 0.15s ease, background 0.15s ease;
}
.fss-engine-card:hover { border-color: var(--fss-border-strong); }
.fss-engine-card.is-active {
  border-color: var(--fss-brand);
  background: var(--fss-brand-soft);
}
.fss-engine-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  font-size: 12.5px;
}
.fss-engine-card p {
  margin: 0;
  font-size: 11px;
  color: var(--fss-text-2);
  line-height: 1.48;
}

.fss-sub-panel {
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius);
  background: var(--fss-surface-2);
  padding: 10px;
  display: flex;
  flex-direction: column;
  gap: 8px;
}
.fss-sub-title { font-size: 12px; font-weight: 600; color: var(--fss-text); }

.fss-mode-grid {
  display: grid;
  grid-template-columns: 1fr 1fr;
  gap: 6px;
}
.fss-ingress-grid {
  display: grid;
  grid-template-columns: repeat(3, 1fr);
  gap: 6px;
}
.fss-mode-opt {
  text-align: left;
  padding: 7px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  color: var(--fss-text);
  font-family: inherit;
  cursor: pointer;
  display: flex;
  flex-direction: column;
  gap: 3px;
  font-size: 11px;
}
.fss-mode-opt:hover { border-color: var(--fss-border-strong); }
.fss-mode-opt.is-active {
  border-color: var(--fss-brand);
  background: var(--fss-brand-soft);
}
.fss-mode-opt-top {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 4px 5px;
  font-size: 11.5px;
}
.fss-mode-opt > span {
  color: var(--fss-text-2);
  line-height: 1.4;
}
.fss-mini-tag {
  font-size: 9.5px;
  padding: 0 5px;
  border-radius: var(--fss-radius-pill);
  background: rgba(255, 255, 255, 0.08);
  color: var(--fss-text-2);
  white-space: nowrap;
}

.fss-adv-gate {
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  overflow: hidden;
}
.fss-adv-toggle {
  width: 100%;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 7px 10px;
  border: 0;
  background: transparent;
  color: var(--fss-text-2);
  font-family: inherit;
  font-size: 11.5px;
  cursor: pointer;
  text-align: left;
}
.fss-adv-toggle:hover { color: var(--fss-text); }
.fss-adv-summary { font-size: 10.5px; color: var(--fss-text-3); }
.fss-adv-body {
  padding: 8px 10px 10px;
  border-top: 1px solid var(--fss-border);
  display: flex;
  flex-direction: column;
  gap: 8px;
}
.fss-gate-checks {
  display: flex;
  flex-direction: column;
  gap: 6px;
  font-size: 11.5px;
  color: var(--fss-text-2);
}
.fss-gate-checks label {
  display: flex;
  align-items: center;
  gap: 6px;
  cursor: pointer;
}

.fss-summary-card {
  padding: 10px 12px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border-strong);
  background: var(--fss-surface);
  display: flex;
  flex-direction: column;
  gap: 7px;
}
.fss-sum-head {
  display: flex;
  align-items: center;
  gap: 7px;
  flex-wrap: wrap;
  font-size: 13px;
}
.fss-sum-rows {
  display: flex;
  flex-direction: column;
  gap: 4px;
  font-size: 11.5px;
  color: var(--fss-text-2);
}
.fss-sum-k { color: var(--fss-text-3); }
.fss-muted-txt { color: var(--fss-text-3); }

.fss-starter-box {
  display: flex;
  flex-direction: column;
  gap: 7px;
}
.fss-starter-list {
  display: flex;
  flex-direction: column;
  gap: 5px;
}
.fss-starter-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 7px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  flex-wrap: wrap;
}
.fss-starter-row.checked {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
}
.fss-starter-left {
  display: flex;
  align-items: flex-start;
  gap: 7px;
  flex: 1 1 220px;
  cursor: pointer;
}
.fss-starter-info { display: flex; flex-direction: column; gap: 2px; }
.fss-starter-name { display: flex; align-items: center; gap: 6px; font-size: 12px; }
.fss-starter-desc { font-size: 10.5px; color: var(--fss-text-3); line-height: 1.38; }
.fss-starter-sel { width: 175px; flex: none; height: 26px; font-size: 11px; }

.fss-tip-box {
  padding: 7px 10px;
  border-radius: var(--fss-radius-sm);
  font-size: 11.5px;
  line-height: 1.5;
}
.fss-tip-box.is-info {
  border: 1px solid var(--fss-proxy-border);
  background: var(--fss-proxy-soft);
}
.fss-tip-box.is-warn {
  border: 1px solid var(--fss-warn-border);
  background: var(--fss-warn-soft);
}

.fss-link-mini {
  padding: 0;
  border: none;
  background: transparent;
  color: var(--fss-brand-text);
  font-size: 11px;
  font-family: inherit;
  cursor: pointer;
  text-decoration: underline;
  text-underline-offset: 2px;
}
.fss-field-err { margin-top: 3px; font-size: 10.5px; color: var(--fss-block-text); }
.fss-err-bar {
  padding: 6px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-block-border);
  background: var(--fss-block-soft);
  color: var(--fss-block-text);
  font-size: 11.5px;
}

.fss-modal-foot {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 9px 14px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}
.fss-foot-spacer { flex: 1; }

@media (max-width: 560px) {
  .fss-engine-grid,
  .fss-mode-grid,
  .fss-ingress-grid {
    grid-template-columns: 1fr;
  }
  .fss-form-label { width: 100%; }
  .fss-starter-sel { width: 100%; }
}
</style>
