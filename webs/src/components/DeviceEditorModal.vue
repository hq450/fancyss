<script setup>
import { ref, computed, watch } from 'vue';
import {
  INGRESS_MODES,
  MODE_LABELS,
  PORT_PRESETS,
  cardDisplayName,
  createCnDirectRule,
  createDevice,
  describeGateShort,
  formatMemberTarget,
  getIngressModeInfo,
  isValidIpv4,
  isValidIpv4OrCidr,
  keyToTarget,
  preservedNodeOption,
  resolveNodeTarget,
  targetToKey,
  validResolution,
  validateMac,
  validatePortExpr,
} from '../shunt/schema.js';
import DeviceIcon from './DeviceIcon.vue';
import DevicePoolPicker from './DevicePoolPicker.vue';
import FssIcon from './FssIcon.vue';
import OutboundTargetPicker from './OutboundTargetPicker.vue';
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
  lanDevicesLoading: { type: Boolean, default: false },
  tailscalePeers: { type: Array, default: () => [] },
  tailscalePeersLoaded: { type: Boolean, default: true },
  tailscalePeersLoading: { type: Boolean, default: false },
  devices: { type: Array, default: () => [] },
  nodes: { type: Array, default: () => [] },
  nodeSections: { type: Array, default: () => [] },
  nodeGroups: { type: Array, default: () => [] },
  mainTarget: { type: Object, default: null },
  currentNode: { type: Object, default: null },
  presets: { type: Array, default: () => [] },
  presetMeta: { type: Object, default: () => ({}) },
});

const emit = defineEmits(['close', 'save', 'open-guide', 'open-import', 'refresh-lan', 'refresh-tailscale']);

const modalRef = ref(null);
useModalA11y(() => props.open, modalRef, () => emit('close'));

const step = ref(1);
const errorMsg = ref('');
const showAdvancedGate = ref(false);
const form = ref(createDevice({ mode: 7 }));
const xDefaultKey = ref('main');
const origDefaultTarget = ref(null);
const autoAddCnDirectOnGlobal = ref(true);

const isMembersOnly = computed(() => props.mode === 'members');
const isEdit = computed(() => props.mode === 'edit' && Boolean(props.editCard) && !props.copy);
const fine = computed(() => form.value.mode === 7);
const requiresDeviceSelection = computed(() => !isMembersOnly.value && !isEdit.value);
const hasSelectedDevice = computed(() => Array.isArray(form.value.members) && form.value.members.length > 0);
const canProceedFromStep1 = computed(() => !requiresDeviceSelection.value || hasSelectedDevice.value);

const { modalStyle } = usePluginModalPosition(() => props.open, modalRef, {
  fallbackWidth: () => (props.mode === 'members' ? 600 : 720),
  matchViewportWidth: false,
  verticalAnchor: 'center',
  maxHeightRatio: 0.90,
  fixedHeight: () => (props.mode === 'members' ? 640 : 700),
  watchSources: () => `${props.mode}:${step.value}`,
});

const iconNames = { pc: 'PC', phone: '手机', tv: '电视', nas: 'NAS', game: '游戏机', chip: 'IoT', device: '其它' };
const KERNEL_MODES = [
  { value: 0, label: '不通过代理', badge: '零开销直连', desc: '所有流量直接放行，不进入代理核心，适合 IoT / 打印机。', fullRow: true },
  { value: 2, label: '大陆白名单', badge: '日常推荐', desc: '国内 IP 直连，海外与黑名单流量走主节点。' },
  { value: 1, label: 'GFWList 模式', badge: '按名单', desc: '仅代理 GFWList 与黑名单目标，其余全部直连。' },
  { value: 3, label: '游戏模式', badge: '全端口 + UDP', desc: '大陆白名单基础上默认放行全端口与 UDP 联机流量。' },
  { value: 5, label: '全局模式', badge: '全量代理', desc: '除私有 IP 和白名单外，全部流量走代理。' },
];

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

const LAST_MEMBER_WARN = '至少应该保留一个设备，如果希望删除这条设备分流规则，请在设备分流卡片中操作';
const requiresMinOneMember = computed(() => isMembersOnly.value || isEdit.value);

function onMinMembersBlocked() {
  errorMsg.value = LAST_MEMBER_WARN;
}

const modalTitle = computed(() => {
  if (isMembersOnly.value) return `设备请求 · ${cardDisplayName(form.value)}`;
  if (props.copy) return '复制设备分流';
  if (isEdit.value) return `编辑设备分流 · ${cardDisplayName(form.value)}`;
  return '新建设备分流';
});

const defaultTargetDisplay = computed(() => {
  if (!fine.value) return '';
  if (form.value.gate?.ingress_mode === 'on_demand') return '按需引流（未命中规则隐式直连）';
  const target = keyToTarget(xDefaultKey.value, props.nodes, origDefaultTarget.value, props.nodeGroups);
  const r = resolveNodeTarget(target, props.nodes, props.currentNode, [], props.nodeGroups, props.mainTarget);
  if (r.kind === 'direct') return 'Xray 直连 (DIRECT)';
  if (r.kind === 'block') return 'Xray 屏蔽 (REJECT)';
  if (r.kind === 'main') return `当前主节点（${r.label}）`;
  if (r.kind === 'group') return r.label;
  return r.label || '出站节点';
});

watch(
  () => [props.open, props.editCard, props.mode, props.copy],
  () => {
    if (!props.open) return;
    errorMsg.value = '';
    step.value = 1;
    showAdvancedGate.value = false;
    autoAddCnDirectOnGlobal.value = true;
    if (props.editCard) {
      form.value = createDevice(JSON.parse(JSON.stringify(props.editCard)));
    } else {
      form.value = createDevice({
        mode: props.mainMode === 7 ? 7 : 2,
        icon: 'device',
        members: [],
        gate: {
          ingress_mode: 'chnroute',
          ports: 'common',
          custom_ports: '',
          udp: false,
          quic_block: true,
        },
      });
    }
    origDefaultTarget.value = JSON.parse(JSON.stringify(form.value.default_target || { kind: 'main' }));
    xDefaultKey.value = targetToKey(origDefaultTarget.value);
  },
  { immediate: true }
);

watch([form, xDefaultKey], () => {
  errorMsg.value = '';
}, { deep: true });

function chooseEngine(kind) {
  if (kind === 'xray') {
    form.value.mode = 7;
  } else if (form.value.mode === 7) {
    form.value.mode = 2;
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
}

function autoNameIfBlank() {
  if (String(form.value.name || '').trim()) return;
  const members = form.value.members || [];
  if (members.length === 1) {
    form.value.name = members[0].label || formatMemberTarget(members[0]) || '设备分流';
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
  if (target < 1 || target > 3) return;
  if (target > 1) {
    if ((requiresDeviceSelection.value || requiresMinOneMember.value) && !hasSelectedDevice.value) {
      errorMsg.value = requiresMinOneMember.value ? LAST_MEMBER_WARN : '请至少选择 1 台客户端 / 设备后再进入下一步';
      step.value = 1;
      return;
    }
    const mErr = validateMembersList(form.value.members);
    if (mErr) { errorMsg.value = mErr; step.value = 1; return; }
    autoNameIfBlank();
  }
  if (target > 2) {
    if (form.value.mode !== 0 && !customPortCheck.value.ok) {
      showAdvancedGate.value = true;
      errorMsg.value = customPortCheck.value.reason;
      step.value = 2;
      return;
    }
  }
  step.value = target;
}

function submit() {
  errorMsg.value = '';
  if ((requiresDeviceSelection.value || requiresMinOneMember.value) && !hasSelectedDevice.value) {
    errorMsg.value = requiresMinOneMember.value ? LAST_MEMBER_WARN : '请至少选择 1 台客户端 / 设备后再创建';
    step.value = 1;
    return;
  }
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
  if (!isEdit.value && !props.copy && fine.value && form.value.gate?.ingress_mode === 'all' && autoAddCnDirectOnGlobal.value) {
    const cnRule = createCnDirectRule(props.presets);
    if (cnRule) rules.unshift(cnRule);
  }

  const nextCard = createDevice({
    ...form.value,
    name: String(form.value.name || '').trim() || (fine.value ? '新建 Xray 设备分流' : `新建${MODE_LABELS[form.value.mode]}`),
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
        <button type="button" class="fss-icon-btn" aria-label="关闭弹窗" @click="emit('close')">
          <FssIcon name="x" size="sm" />
        </button>
      </div>

      <!-- 3-Step Indicator (hidden in compact Manage Members mode) -->
      <div v-if="!isMembersOnly" class="fss-stepper" role="tablist" aria-label="设备分流配置步骤">
        <button
          type="button"
          class="fss-step-tab"
          :class="{ 'is-active': step === 1, done: step > 1 }"
          @click="goStep(1)"
        >
          <span class="fss-step-num">{{ step > 1 ? '✓' : '1' }}</span>
          <span class="fss-step-text">选择设备与名称</span>
        </button>
        <span class="fss-step-line" :class="{ 'is-done': step > 1 }" aria-hidden="true" />
        <button
          type="button"
          class="fss-step-tab"
          :class="{ 'is-active': step === 2, done: step > 2 }"
          @click="goStep(2)"
        >
          <span class="fss-step-num">{{ step > 2 ? '✓' : '2' }}</span>
          <span class="fss-step-text">分流方式与出口</span>
        </button>
        <span class="fss-step-line" :class="{ 'is-done': step > 2 }" aria-hidden="true" />
        <button
          type="button"
          class="fss-step-tab"
          :class="{ 'is-active': step === 3 }"
          @click="goStep(3)"
        >
          <span class="fss-step-num">3</span>
          <span class="fss-step-text">{{ isEdit ? '核对修改' : (copy ? '确认复制' : '确认创建') }}</span>
        </button>
      </div>

      <div class="fss-modal-body">
        <!-- Focused Manage Members Mode -->
        <template v-if="isMembersOnly">
          <div class="fss-tip-box is-info">
            同一设备分流内的多台设备（含局域网 IP/MAC 与 Tailscale 100.x IP）共享同一条防火墙链与 Xray 入站。增删已启用分流的成员仅触发防火墙热更新（Tier 2），不会重启 Xray。
          </div>
          <DevicePoolPicker
            v-model="form.members"
            :lan-devices="lanDevices"
            :lan-devices-loading="lanDevicesLoading"
            :tailscale-peers="tailscalePeers"
            :tailscale-peers-loaded="tailscalePeersLoaded"
            :tailscale-peers-loading="tailscalePeersLoading"
            :other-devices="otherDevices"
            :proxy-ipv6="proxyIpv6"
            :min-members="requiresMinOneMember ? 1 : 0"
            fill-height
            @refresh-lan="emit('refresh-lan')"
            @refresh-tailscale="emit('refresh-tailscale')"
            @min-members-blocked="onMinMembersBlocked"
          />
        </template>

        <!-- Step 1: Client Devices (Required for create/copy) & Display Name -->
        <template v-else-if="step === 1">
          <div v-if="copy" class="fss-tip-box is-info">
            已复制原设备分流的规则与闸门配置，请命名并至少选择 1 台新的适用设备。
          </div>
          <div class="fss-row-between">
            <span class="fss-step-lead">
              为这组设备分流命名，并勾选适用客户端（支持单台或多台共享同一分流策略）
            </span>
            <span
              v-if="requiresDeviceSelection"
              class="fss-req-pill"
              :class="hasSelectedDevice ? 'is-ok' : 'is-need'"
            >
              {{ hasSelectedDevice ? `已选 ${form.members.length} 台设备` : '请至少选择 1 台设备' }}
            </span>
          </div>
          <div class="fss-form-row">
            <label class="fss-form-label">分流名称</label>
            <input
              v-model="form.name"
              class="fss-input fss-flex-1"
              placeholder="留空将按所选设备自动命名，如：主力手机 / 客厅电视 / IoT 直连"
              autocomplete="off"
              data-1p-ignore="true"
              data-lpignore="true"
              data-bwignore="true"
            />
          </div>
          <div class="fss-form-row">
            <label class="fss-form-label">设备图标</label>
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
            :lan-devices-loading="lanDevicesLoading"
            :tailscale-peers="tailscalePeers"
            :tailscale-peers-loaded="tailscalePeersLoaded"
            :tailscale-peers-loading="tailscalePeersLoading"
            :other-devices="otherDevices"
            :proxy-ipv6="proxyIpv6"
            :min-members="requiresMinOneMember ? 1 : 0"
            fill-height
            @refresh-lan="emit('refresh-lan')"
            @refresh-tailscale="emit('refresh-tailscale')"
            @min-members-blocked="onMinMembersBlocked"
          />
        </template>

        <!-- Step 2: Engine, Mode / Ingress, Fallback Outbound & Collapsible Gate -->
        <template v-else-if="step === 2">
          <div class="fss-step-lead">选择这些设备的流量处理引擎：</div>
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
              <p>直接在路由器内核按模式放行或转发至主节点，不占用 Xray 专属入站；适合 IoT 直连、游戏机或纯模式控制。</p>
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
              <p>分配独立 Xray 入站，创建后可在「02 Xray 分流」画板上按域名、IP、协议、端口自由编排多条分流规则。</p>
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
                :class="{ 'is-active': form.mode === m.value, 'is-full-row': m.fullRow }"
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
                <div>⚠️ 全局引流会将国内与海外流量全部导入 Xray。</div>
                <label v-if="!isEdit && !copy" class="fss-cn-check">
                  <input v-model="autoAddCnDirectOnGlobal" type="checkbox" />
                  <span>创建时自动补加「国内常见 (chnlist) → 直连」规则（推荐，避免国内流量误走代理）</span>
                </label>
                <div v-if="!isEdit && !copy && !autoAddCnDirectOnGlobal" class="fss-cn-sub">
                  未勾选将作为纯全局代理创建；创建后请在卡片提示栏点击「知晓，就是要纯全局」再应用。
                </div>
              </div>
              <OutboundTargetPicker
                v-model="xDefaultKey"
                :nodes="nodes"
                :node-sections="nodeSections"
                :node-groups="nodeGroups"
                :main-target="mainTarget"
                :current-node="currentNode"
                :preserved-option="preservedDefaultOption"
                action-label="兜底动作"
                node-label="兜底节点"
                compact
              />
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
                    autocomplete="off"
                    data-1p-ignore="true"
                    data-lpignore="true"
                    data-bwignore="true"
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

        <!-- Step 3: Clean Review & Confirmation -->
        <template v-else>
          <div class="fss-summary-card">
            <div class="fss-sum-head">
              <DeviceIcon :name="form.icon" />
              <strong>{{ form.name || '未命名设备分流' }}</strong>
              <span class="fss-badge" :class="fine ? 'fss-badge--proxy' : 'fss-badge--kernel'">
                {{ MODE_LABELS[form.mode] }}
              </span>
              <span v-if="fine" class="fss-badge fss-badge--muted">
                {{ getIngressModeInfo(form.gate.ingress_mode).shortLabel }}
              </span>
            </div>
            <div class="fss-sum-rows">
              <div>
                <span class="fss-sum-k">适用设备（{{ form.members.length }} 台）：</span>
                <template v-if="form.members.length">
                  <span>{{ form.members.map(m => `${m.label || formatMemberTarget(m)} (${formatMemberTarget(m)})`).join('、') }}</span>
                </template>
                <span v-else class="fss-muted-txt">0 台（待命模板）</span>
              </div>
              <div v-if="fine">
                <span class="fss-sum-k">兜底出站：</span>
                <span>{{ defaultTargetDisplay }}</span>
              </div>
              <div v-if="form.mode !== 0">
                <span class="fss-sum-k">入口闸门：</span>
                <span>{{ describeGateShort(form.gate).join(' · ') }}</span>
              </div>
              <div v-if="!isEdit && !copy && fine && form.gate?.ingress_mode === 'all' && autoAddCnDirectOnGlobal">
                <span class="fss-sum-k">防漏保护：</span>
                <span>自动添加「国内常见 (chnlist) → Xray 直连」</span>
              </div>
            </div>
          </div>

          <div class="fss-tip-box is-info">
            <template v-if="isEdit">
              核对以上设置无误后点击「保存修改」，修改将先写入当前草稿，点击底部「应用」后热生效。
            </template>
            <template v-else-if="fine">
              点击「创建设备分流」后将自动展开该设备卡片，您可以在卡片内的「02 Xray 分流」画板中自由添加、排序与编排多条精细分流规则。
            </template>
            <template v-else>
              点击「创建设备分流」后将写入当前草稿，您可在页面底部点击「应用」立即热生效。
            </template>
          </div>
        </template>

        <div v-if="errorMsg" class="fss-err-bar" role="alert">⚠️ {{ errorMsg }}</div>
      </div>

      <div class="fss-modal-foot">
        <template v-if="isMembersOnly">
          <button type="button" class="fss-btn" @click="emit('close')">取消</button>
          <button type="button" class="fss-btn fss-btn--primary" @click="submit()">保存适用设备</button>
        </template>
        <template v-else>
          <button type="button" class="fss-btn" @click="emit('close')">取消</button>
          <div class="fss-foot-spacer" />
          <button v-if="step > 1" type="button" class="fss-btn" @click="goStep(step - 1)">← 上一步</button>
          <button v-if="isEdit && step < 3" type="button" class="fss-btn" @click="submit()">直接保存</button>
          <button
            v-if="step < 3"
            type="button"
            class="fss-btn fss-btn--primary"
            :disabled="step === 1 && !canProceedFromStep1"
            :title="step === 1 && !canProceedFromStep1 ? '请至少选择 1 台客户端 / 设备后再进入下一步' : ''"
            @click="goStep(step + 1)"
          >
            下一步 →
          </button>
          <button v-else type="button" class="fss-btn fss-btn--primary" @click="submit()">
            {{ isEdit ? '保存修改' : '创建设备分流' }}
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
  backdrop-filter: blur(5px);
  -webkit-backdrop-filter: blur(5px);
}
.fss-modal {
  position: fixed;
  width: min(600px, calc(100vw - 24px));
  max-height: min(90dvh, 760px);
  display: flex;
  flex-direction: column;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-modal-border, var(--fss-brand-border));
  background: var(--fss-modal-bg);
  box-shadow: var(--fss-modal-shadow);
  overflow: hidden;
  color: var(--fss-text);
}
.fss-modal.is-wide { width: min(720px, calc(100vw - 24px)); }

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
  justify-content: center;
  gap: 0;
  padding: 10px 18px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  overflow-x: auto;
}
.fss-step-tab {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  padding: 5px 12px 5px 8px;
  border-radius: var(--fss-radius-pill);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  color: var(--fss-text-3);
  font-family: inherit;
  font-size: 12px;
  font-weight: 500;
  cursor: pointer;
  white-space: nowrap;
  flex-shrink: 0;
  transition: border-color 0.15s ease, background 0.15s ease, color 0.15s ease, box-shadow 0.15s ease;
}
.fss-step-tab:hover {
  border-color: var(--fss-border-strong);
  color: var(--fss-text-2);
}
.fss-step-tab.is-active {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
  box-shadow: 0 0 0 2px rgba(var(--fss-brand-rgb, 56, 189, 248), 0.12);
}
.fss-step-tab.done {
  border-color: var(--fss-direct-border, var(--fss-border));
  background: var(--fss-surface);
  color: var(--fss-text-2);
}
.fss-step-num {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 20px;
  height: 20px;
  border-radius: 50%;
  background: rgba(255, 255, 255, 0.08);
  border: 1px solid var(--fss-border);
  font-size: 11px;
  font-weight: 700;
  line-height: 1;
  flex: none;
}
.fss-step-tab.is-active .fss-step-num {
  background: var(--fss-primary-bg);
  border-color: transparent;
  color: var(--fss-primary-fg);
}
.fss-step-tab.done .fss-step-num {
  background: var(--fss-direct-soft);
  border-color: transparent;
  color: var(--fss-direct-text);
}
.fss-step-line {
  flex: 1 1 32px;
  min-width: 16px;
  max-width: 56px;
  height: 2px;
  margin: 0 8px;
  border-radius: 2px;
  background: var(--fss-border);
  transition: background 0.18s ease;
}
.fss-step-line.is-done {
  background: var(--fss-direct-text);
  opacity: 0.65;
}

.fss-modal-body {
  flex: 1;
  min-height: 0;
  padding: 12px 14px;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 10px;
}
.fss-modal-body > :not(.fss-pool) { flex-shrink: 0; }

.fss-row-between {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
}
.fss-step-lead { font-size: 11.5px; color: var(--fss-text-2); }
.fss-req-pill {
  font-size: 11px;
  font-weight: 600;
  padding: 2px 8px;
  border-radius: var(--fss-radius-pill);
  white-space: nowrap;
}
.fss-req-pill.is-need {
  border: 1px solid var(--fss-warn-border);
  background: var(--fss-warn-soft);
  color: var(--fss-warn-text);
}
.fss-req-pill.is-ok {
  border: 1px solid var(--fss-direct-border);
  background: var(--fss-direct-soft);
  color: var(--fss-direct-text);
}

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
.fss-mode-opt.is-full-row {
  grid-column: 1 / -1;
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

.fss-cn-check {
  display: flex;
  align-items: center;
  gap: 6px;
  margin-top: 5px;
  cursor: pointer;
  color: var(--fss-text);
  font-weight: 500;
}
.fss-cn-sub {
  margin-top: 4px;
  padding-left: 20px;
  font-size: 11px;
  color: var(--fss-text-2);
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
  padding: 11px 13px;
  border-radius: var(--fss-radius);
  border: 1px solid var(--fss-border-strong);
  background: var(--fss-surface);
  display: flex;
  flex-direction: column;
  gap: 8px;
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
  gap: 5px;
  font-size: 12px;
  color: var(--fss-text-2);
}
.fss-sum-k { color: var(--fss-text-3); }
.fss-muted-txt { color: var(--fss-text-3); }

.fss-tip-box {
  padding: 8px 10px;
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
}
</style>
