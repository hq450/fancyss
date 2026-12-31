<script setup>
import { ref, computed, watch } from 'vue';
import {
  NETWORK_OPTIONS,
  PRESET_CATEGORY_ORDER,
  PROTOCOL_OPTIONS,
  RULE_PORT_PRESETS,
  getPresetAssetLinks,
  getPresetCategory,
  getPresetIcon,
  groupBuiltinPresets,
  keyToTarget,
  presetChoices,
  preservedNodeOption,
  resolveNodeTarget,
  validatePortExpr,
} from '../shunt/schema.js';
import OutboundTargetPicker from './OutboundTargetPicker.vue';

const props = defineProps({
  step: { type: Number, default: 1 }, // 1: match target | 2: network & port | 3: outbound & preview
  rule: { type: Object, required: true },
  targetKey: { type: String, default: 'main' },
  origTarget: { type: Object, default: null },
  isEditRule: { type: Boolean, default: false },
  cardGate: { type: Object, default: null },
  nodes: { type: Array, default: () => [] },
  nodeSections: { type: Array, default: () => [] },
  nodeGroups: { type: Array, default: () => [] },
  mainTarget: { type: Object, default: null },
  currentNode: { type: Object, default: null },
  presets: { type: Array, default: () => [] },
  presetMeta: { type: Object, default: () => ({}) },
  physicalPreviewRules: { type: Array, default: () => [] },
});

const emit = defineEmits(['update:targetKey']);

const sourceTab = ref('builtin'); // 'builtin' | 'custom' | 'proto'
const activeCategory = ref('all');
const presetSearch = ref('');
const showJsonPreview = ref(false);
const copied = ref(false);

const choices = computed(() => presetChoices(props.presets));
const metaItems = computed(() => props.presetMeta?.items || {});
const metaDate = computed(() => props.presetMeta?.date || '');

function isCustomPreset(p) {
  return Boolean(p.custom || p.customPreset || p.extra);
}

const builtinPresets = computed(() => choices.value.filter((p) => !isCustomPreset(p)));
const customPresets = computed(() => choices.value.filter((p) => isCustomPreset(p)));

function metaFor(id) {
  return metaItems.value[id] || null;
}

function presetDisplayName(p) {
  if (!p) return '';
  const m = metaFor(p.id);
  if (m?.label) return m.label;
  if (p.name && p.name !== p.id) return p.name;
  if (p.label && p.label !== p.id) return p.label;
  return p.name || p.label || p.id || '';
}

function presetSiteCount(p) {
  if (!p) return 0;
  if (typeof p.site_count === 'number' && Number.isFinite(p.site_count)) return p.site_count;
  if (typeof p.siteCount === 'number' && Number.isFinite(p.siteCount)) return p.siteCount;
  if (Array.isArray(p.domains)) return p.domains.length;
  return 0;
}

function presetIpCount(p) {
  if (!p) return 0;
  if (typeof p.ip_count === 'number' && Number.isFinite(p.ip_count)) return p.ip_count;
  if (typeof p.ipCount === 'number' && Number.isFinite(p.ipCount)) return p.ipCount;
  if (Array.isArray(p.ips)) return p.ips.length;
  return 0;
}

function formatRuleCount(p) {
  const m = metaFor(p.id);
  if (m) {
    const parts = [];
    if (m.siteCount) parts.push(`${m.siteCount} 域名`);
    if (m.ipCount) parts.push(`${m.ipCount} IP`);
    return parts.join(' · ') || '内置规则';
  }
  const dCnt = presetSiteCount(p);
  const iCnt = presetIpCount(p);
  if (dCnt || iCnt) {
    const parts = [];
    if (dCnt) parts.push(`${dCnt} 域名`);
    if (iCnt) parts.push(`${iCnt} IP`);
    return parts.join(' · ');
  }
  return isCustomPreset(p) ? '定制集合' : '';
}

const categoryTabs = computed(() => {
  const groups = groupBuiltinPresets(builtinPresets.value, metaItems.value);
  const shortMap = {
    代理与平台: '代理平台',
    流媒体与娱乐: '流媒体',
    网络与工具: '网络工具',
    直连推荐: '直连推荐',
  };
  return [
    { key: 'all', label: '全部分类', count: builtinPresets.value.length },
    ...groups.map((g) => ({
      key: g.key,
      label: shortMap[g.key] || g.label,
      fullLabel: g.label,
      count: g.items.length,
    })),
  ];
});

const filteredBuiltinGroups = computed(() => {
  const q = presetSearch.value.trim().toLowerCase();
  const filtered = builtinPresets.value.filter((p) => {
    const m = metaFor(p.id);
    const cat = getPresetCategory(p, m);
    if (!q && activeCategory.value !== 'all' && cat !== activeCategory.value) return false;
    if (!q) return true;
    return (
      presetDisplayName(p).toLowerCase().includes(q) ||
      (p.name || '').toLowerCase().includes(q) ||
      (p.id || '').toLowerCase().includes(q) ||
      cat.toLowerCase().includes(q) ||
      (m?.description || '').toLowerCase().includes(q)
    );
  });
  return groupBuiltinPresets(filtered, metaItems.value);
});

const filteredCustomList = computed(() => {
  const q = presetSearch.value.trim().toLowerCase();
  if (!q) return customPresets.value;
  return customPresets.value.filter((p) => {
    const m = metaFor(p.id);
    return (
      presetDisplayName(p).toLowerCase().includes(q) ||
      (p.id || '').toLowerCase().includes(q) ||
      (m?.description || '').toLowerCase().includes(q)
    );
  });
});

const selectedPresetInfo = computed(() => {
  if (props.rule.match_type !== 'preset' || !props.rule.preset_id) return null;
  const item = choices.value.find((p) => p.id === props.rule.preset_id) || null;
  const m = metaFor(props.rule.preset_id);
  const custom = Boolean(item && isCustomPreset(item));
  const assets = custom ? { site: [], ip: [] } : getPresetAssetLinks(item || { id: props.rule.preset_id }, m);
  return {
    id: props.rule.preset_id,
    missing: !item,
    custom,
    icon: getPresetIcon(item || { id: props.rule.preset_id }, m),
    category: getPresetCategory(item || { id: props.rule.preset_id }, m),
    name: presetDisplayName(item || { id: props.rule.preset_id }),
    policy: m?.policy || item?.policy || 'proxy',
    description:
      m?.description ||
      item?.description ||
      (custom
        ? '用户自定义编译的定制规则集（可在顶部「定制规则」维护域名和 IP）。'
        : '内置分流规则合集。'),
    siteCount: m?.siteCount ?? presetSiteCount(item),
    ipCount: m?.ipCount ?? presetIpCount(item),
    siteLinks: assets.site,
    ipLinks: assets.ip,
    sources: Array.isArray(m?.sources) ? m.sources : [],
    problem: item?.problem || '',
  };
});

function shortUrl(url) {
  try {
    const u = new URL(url);
    const p = u.pathname.length > 44 ? `${u.pathname.slice(0, 22)}…${u.pathname.slice(-18)}` : u.pathname;
    return `${u.hostname}${p}`;
  } catch {
    return url;
  }
}

const preservedTargetOption = computed(() =>
  preservedNodeOption(props.targetKey, props.origTarget, props.nodes, props.nodeGroups)
);

const portValidation = computed(() => validatePortExpr(props.rule.port, { required: false }));

const flowSummary = computed(() => {
  const draft = {
    ...props.rule,
    name: String(props.rule.name || '').trim(),
    port: String(props.rule.port || '').trim(),
    target: keyToTarget(props.targetKey, props.nodes, props.origTarget, props.nodeGroups),
  };
  const netLabel = NETWORK_OPTIONS.find((n) => n.value === draft.network)?.label || draft.network;
  const portLabel = draft.port ? `端口 ${draft.port}` : '全部端口';
  let matchLabel = draft.name || '未命名规则';
  if (draft.match_type === 'preset' && selectedPresetInfo.value) {
    const presetItem = choices.value.find((p) => p.id === draft.preset_id) || { id: draft.preset_id };
    const cnt = formatRuleCount(presetItem);
    matchLabel = `${draft.name || selectedPresetInfo.value.name}${cnt ? `（${cnt}）` : ''}`;
  } else if (draft.match_type === 'protocol') {
    matchLabel = `嗅探协议 ${(draft.protocol || []).map((x) => x.toUpperCase()).join('/') || '未选'}`;
  } else if (draft.match_type === 'any') {
    matchLabel = '任意目标流量';
  }
  const resolved = resolveNodeTarget(draft.target, props.nodes, props.currentNode, [], props.nodeGroups, props.mainTarget);
  const outLabel =
    resolved.kind === 'main'
      ? `主节点（${resolved.label}）`
      : resolved.label;
  return { matchLabel, scope: `${netLabel} · ${portLabel}`, outLabel };
});

const previewJson = computed(() =>
  JSON.stringify(
    props.physicalPreviewRules.length === 1 ? props.physicalPreviewRules[0] : props.physicalPreviewRules,
    null,
    2
  )
);

watch(
  () => [props.rule?.id, props.rule?.match_type, props.rule?.preset_id],
  () => {
    const src = props.rule;
    if (!src) return;
    if (src.match_type === 'protocol' || src.match_type === 'any') {
      sourceTab.value = 'proto';
    } else if (src.match_type === 'preset' && src.preset_id && customPresets.value.some((p) => p.id === src.preset_id)) {
      sourceTab.value = 'custom';
    } else if (sourceTab.value === 'proto') {
      sourceTab.value = 'builtin';
    }
  },
  { immediate: true }
);

watch(
  () => [props.rule, props.targetKey],
  () => {
    copied.value = false;
  },
  { deep: true }
);

function switchSourceTab(next) {
  sourceTab.value = next;
  presetSearch.value = '';
  if (next === 'builtin' || next === 'custom') {
    if (props.rule.match_type !== 'preset') props.rule.match_type = 'preset';
  } else {
    if (props.rule.match_type !== 'protocol' && props.rule.match_type !== 'any') {
      props.rule.match_type = 'protocol';
    }
  }
}

function selectPreset(p) {
  if (p.problem) return;
  props.rule.match_type = 'preset';
  props.rule.preset_id = p.id;
  const nextName = presetDisplayName(p);
  const matchesExistingAuto =
    !props.rule.name ||
    choices.value.some((x) => {
      const lbl = presetDisplayName(x);
      return props.rule.name === lbl || props.rule.name === x.name || props.rule.name === x.label || props.rule.name === x.id;
    });
  if (matchesExistingAuto) {
    props.rule.name = nextName;
  }
  const m = metaFor(p.id);
  const policy = m?.policy || p.policy || 'proxy';
  if (!props.isEditRule) {
    if (policy === 'direct') {
      emit('update:targetKey', 'direct');
    } else if (policy === 'reject' || policy === 'block') {
      emit('update:targetKey', 'block');
    } else if (props.targetKey === 'direct' || props.targetKey === 'block') {
      emit('update:targetKey', 'main');
    }
  }
}

function toggleProtocol(val) {
  props.rule.match_type = 'protocol';
  const list = Array.isArray(props.rule.protocol) ? [...props.rule.protocol] : [];
  const idx = list.indexOf(val);
  if (idx >= 0) list.splice(idx, 1);
  else list.push(val);
  props.rule.protocol = list;
  if (!props.rule.name && list.length) {
    props.rule.name = list.map((x) => x.toUpperCase()).join('/');
  }
}

async function copyPreviewJson() {
  try {
    await navigator.clipboard?.writeText(previewJson.value);
    copied.value = true;
    setTimeout(() => { copied.value = false; }, 1800);
  } catch {
    copied.value = false;
  }
}

// Keep reference alive for linting / category ordering clarity
void PRESET_CATEGORY_ORDER;
</script>

<template>
  <!-- Step 1: Match Target + Categorized Dual-Pane Rule Encyclopedia -->
  <div v-if="step === 1" class="fss-rb-stage">
    <div class="fss-source-tabs">
      <button type="button" class="fss-seg-btn" :class="{ 'is-active': sourceTab === 'builtin' }" @click="switchSourceTab('builtin')">
        内置规则集 ({{ builtinPresets.length }})
      </button>
      <button type="button" class="fss-seg-btn" :class="{ 'is-active': sourceTab === 'custom' }" @click="switchSourceTab('custom')">
        定制规则集 ({{ customPresets.length }})
      </button>
      <button type="button" class="fss-seg-btn" :class="{ 'is-active': sourceTab === 'proto' }" @click="switchSourceTab('proto')">
        协议嗅探 / 任意流量
      </button>
    </div>

    <!-- Dual-Pane Rule Encyclopedia -->
    <div v-if="sourceTab === 'builtin' || sourceTab === 'custom'" class="fss-ency">
      <div class="fss-ency-left">
        <div class="fss-ency-search-wrap">
          <input
            v-model="presetSearch"
            class="fss-input fss-ency-search"
            placeholder="搜索规则名 / ID / 分类 / 用途..."
            aria-label="搜索规则集"
            autocomplete="off"
            data-1p-ignore="true"
            data-lpignore="true"
            data-bwignore="true"
          />
          <button
            v-if="presetSearch"
            type="button"
            class="fss-ency-search-clear"
            aria-label="清空搜索"
            @click="presetSearch = ''"
          >×</button>
        </div>

        <div v-if="sourceTab === 'builtin' && categoryTabs.length > 2" class="fss-cat-pills" role="tablist" aria-label="规则分类筛选">
          <button
            v-for="cat in categoryTabs"
            :key="cat.key"
            type="button"
            role="tab"
            class="fss-cat-pill"
            :class="{ 'is-active': activeCategory === cat.key }"
            :aria-selected="activeCategory === cat.key"
            :title="cat.fullLabel || cat.label"
            @click="activeCategory = cat.key"
          >
            <span>{{ cat.label }}</span>
            <span class="fss-cat-cnt">{{ cat.count }}</span>
          </button>
        </div>

        <div class="fss-ency-list" role="listbox" aria-label="规则合集列表">
          <template v-if="sourceTab === 'builtin'">
            <div v-for="grp in filteredBuiltinGroups" :key="grp.key" class="fss-ency-group">
              <div class="fss-ency-group-head">
                <span>{{ grp.label }}</span>
                <span class="fss-ency-group-cnt">{{ grp.items.length }}</span>
              </div>
              <button
                v-for="p in grp.items"
                :key="p.id"
                type="button"
                role="option"
                class="fss-ency-item"
                :class="{ 'is-active': rule.match_type === 'preset' && rule.preset_id === p.id, disabled: Boolean(p.problem) }"
                :aria-selected="rule.match_type === 'preset' && rule.preset_id === p.id"
                :disabled="Boolean(p.problem)"
                @click="selectPreset(p)"
              >
                <span class="fss-ency-ico" aria-hidden="true">{{ getPresetIcon(p, metaFor(p.id)) }}</span>
                <span class="fss-ency-name">{{ presetDisplayName(p) }}</span>
                <span class="fss-ency-id fss-mono">{{ p.id }}</span>
                <span
                  class="fss-policy-dot"
                  :class="(metaFor(p.id)?.policy || p.policy) === 'direct' ? 'is-direct' : 'is-proxy'"
                >
                  {{ (metaFor(p.id)?.policy || p.policy) === 'direct' ? '直连' : '代理' }}
                </span>
              </button>
            </div>
            <div v-if="!filteredBuiltinGroups.length" class="fss-ency-empty">
              未找到匹配的内置规则集
            </div>
          </template>

          <template v-else>
            <button
              v-for="p in filteredCustomList"
              :key="p.id"
              type="button"
              role="option"
              class="fss-ency-item"
              :class="{ 'is-active': rule.match_type === 'preset' && rule.preset_id === p.id, disabled: Boolean(p.problem) }"
              :aria-selected="rule.match_type === 'preset' && rule.preset_id === p.id"
              :disabled="Boolean(p.problem)"
              @click="selectPreset(p)"
            >
              <span class="fss-ency-ico" aria-hidden="true">🧩</span>
              <span class="fss-ency-name">{{ presetDisplayName(p) }}</span>
              <span class="fss-ency-id fss-mono">{{ formatRuleCount(p) || p.id }}</span>
              <span
                class="fss-policy-dot"
                :class="(metaFor(p.id)?.policy || p.policy) === 'direct' ? 'is-direct' : 'is-proxy'"
              >
                {{ (metaFor(p.id)?.policy || p.policy) === 'direct' ? '直连' : '代理' }}
              </span>
            </button>
            <div v-if="!filteredCustomList.length" class="fss-ency-empty">
              暂无定制规则集，请先在顶部「定制规则」中创建
            </div>
          </template>
        </div>
      </div>

      <div class="fss-ency-right">
        <template v-if="selectedPresetInfo">
          <div class="fss-detail-head">
            <span class="fss-detail-ico" aria-hidden="true">{{ selectedPresetInfo.icon }}</span>
            <strong>{{ selectedPresetInfo.name }}</strong>
            <span class="fss-mono fss-detail-id">{{ selectedPresetInfo.id }}</span>
            <span class="fss-badge fss-badge--cat">{{ selectedPresetInfo.category }}</span>
            <span class="fss-badge" :class="selectedPresetInfo.policy === 'direct' ? 'fss-badge--direct' : 'fss-badge--proxy'">
              {{ selectedPresetInfo.policy === 'direct' ? '直连推荐' : '代理规则' }}
            </span>
          </div>
          <div v-if="selectedPresetInfo.missing" class="fss-warn-inline">
            ⚠️ 当前规则库中找不到此规则集，请从左侧重新选择。
          </div>
          <p class="fss-detail-desc">{{ selectedPresetInfo.description }}</p>

          <!-- Rule Counts with Direct Fancyss GitHub Links -->
          <div class="fss-detail-stats">
            <a
              v-if="selectedPresetInfo.siteLinks.length === 1"
              class="fss-stat-chip is-link"
              :href="selectedPresetInfo.siteLinks[0].url"
              target="_blank"
              rel="noopener noreferrer"
              :title="`查看 Fancyss 上游域名规则：${selectedPresetInfo.siteLinks[0].path}`"
            >
              域名规则：<strong>{{ selectedPresetInfo.siteCount }}</strong> 条 <span class="fss-stat-arr">↗</span>
            </a>
            <span v-else-if="selectedPresetInfo.siteLinks.length > 1" class="fss-stat-chip">
              域名规则：<strong>{{ selectedPresetInfo.siteCount }}</strong> 条
              <span class="fss-stat-subs">
                (<template v-for="(lk, idx) in selectedPresetInfo.siteLinks" :key="lk.name">
                  <template v-if="idx > 0"> / </template>
                  <a :href="lk.url" target="_blank" rel="noopener noreferrer" :title="`查看 ${lk.path}`">{{ lk.name }}↗</a>
                </template>)
              </span>
            </span>
            <span v-else class="fss-stat-chip">
              域名规则：<strong>{{ selectedPresetInfo.siteCount }}</strong> 条
            </span>

            <a
              v-if="selectedPresetInfo.ipLinks.length === 1"
              class="fss-stat-chip is-link"
              :href="selectedPresetInfo.ipLinks[0].url"
              target="_blank"
              rel="noopener noreferrer"
              :title="`查看 Fancyss 上游 IP 规则：${selectedPresetInfo.ipLinks[0].path}`"
            >
              IP 段规则：<strong>{{ selectedPresetInfo.ipCount }}</strong> 条 <span class="fss-stat-arr">↗</span>
            </a>
            <span v-else-if="selectedPresetInfo.ipLinks.length > 1" class="fss-stat-chip">
              IP 段规则：<strong>{{ selectedPresetInfo.ipCount }}</strong> 条
              <span class="fss-stat-subs">
                (<template v-for="(lk, idx) in selectedPresetInfo.ipLinks" :key="lk.name">
                  <template v-if="idx > 0"> / </template>
                  <a :href="lk.url" target="_blank" rel="noopener noreferrer" :title="`查看 ${lk.path}`">{{ lk.name }}↗</a>
                </template>)
              </span>
            </span>
            <span v-else class="fss-stat-chip">
              IP 段规则：<strong>{{ selectedPresetInfo.ipCount }}</strong> 条
            </span>

            <span v-if="!selectedPresetInfo.custom && metaDate" class="fss-stat-chip">更新：{{ metaDate }}</span>
          </div>

          <!-- Fancyss Upstream Rule Files (rules_ng2/site & rules_ng2/ip) -->
          <div v-if="selectedPresetInfo.siteLinks.length || selectedPresetInfo.ipLinks.length" class="fss-detail-sources fss-detail-upstream">
            <div class="fss-src-title">Fancyss 上游规则文件（点击查看规则明细）：</div>
            <div class="fss-upstream-rows">
              <a
                v-for="lk in selectedPresetInfo.siteLinks"
                :key="`site-${lk.name}`"
                class="fss-upstream-link"
                :href="lk.url"
                target="_blank"
                rel="noopener noreferrer"
                :title="lk.url"
              >
                <span class="fss-up-kind is-site">域名规则</span>
                <span class="fss-up-path fss-mono">{{ lk.path }}</span>
                <span class="fss-up-arrow">↗</span>
              </a>
              <a
                v-for="lk in selectedPresetInfo.ipLinks"
                :key="`ip-${lk.name}`"
                class="fss-upstream-link"
                :href="lk.url"
                target="_blank"
                rel="noopener noreferrer"
                :title="lk.url"
              >
                <span class="fss-up-kind is-ip">IP 规则</span>
                <span class="fss-up-path fss-mono">{{ lk.path }}</span>
                <span class="fss-up-arrow">↗</span>
              </a>
            </div>
          </div>

          <!-- Third-party Raw Data Sources -->
          <div v-if="selectedPresetInfo.sources.length" class="fss-detail-sources">
            <div class="fss-src-title">原始规则数据来源：</div>
            <a
              v-for="u in selectedPresetInfo.sources"
              :key="u"
              class="fss-src-link fss-mono"
              :href="u"
              target="_blank"
              rel="noopener noreferrer"
              :title="u"
            >
              ↗ {{ shortUrl(u) }}
            </a>
          </div>
        </template>
        <div v-else class="fss-detail-placeholder">
          <div class="fss-detail-ph-ico">📚</div>
          <div>请从左侧选择一个规则合集</div>
          <span>右侧将展示规则分类说明、域名/IP 条数及 Fancyss 上游规则文件链接</span>
        </div>
      </div>
    </div>

    <!-- Protocol Sniff / Any Traffic Tab -->
    <div v-else class="fss-proto-pane">
      <div class="fss-seg">
        <button type="button" class="fss-seg-btn" :class="{ 'is-active': rule.match_type === 'protocol' }" @click="rule.match_type = 'protocol'">
          按 Xray 嗅探协议匹配
        </button>
        <button type="button" class="fss-seg-btn" :class="{ 'is-active': rule.match_type === 'any' }" @click="rule.match_type = 'any'">
          任意目标（配合端口/TCP·UDP 使用）
        </button>
      </div>
      <div v-if="rule.match_type === 'protocol'" class="fss-check-wrap">
        <label v-for="po in PROTOCOL_OPTIONS" :key="po.value" class="fss-check-pill">
          <input type="checkbox" :checked="rule.protocol.includes(po.value)" @change="toggleProtocol(po.value)" />
          <span>{{ po.label }}</span>
        </label>
      </div>
      <div v-else-if="rule.match_type === 'any'" class="fss-tip-inline">
        匹配进入该策略 Xray 入站的任意目标流量，常与下一步中的「仅 UDP」或「特定端口段」组合使用。
      </div>
      <div v-else-if="rule.match_type === 'custom'" class="fss-tip-inline">
        已保留该规则原有的内联自定义域名/IP 内容。新规则推荐在「定制规则」统一管理。
      </div>
    </div>

    <div class="fss-form-row">
      <label class="fss-form-label">规则名称</label>
      <input
        v-model="rule.name"
        class="fss-input fss-flex-1"
        placeholder="如：AI 服务 / YouTube / BitTorrent"
        autocomplete="off"
        data-1p-ignore="true"
        data-lpignore="true"
        data-bwignore="true"
      />
      <label class="fss-pause-toggle">
        <input v-model="rule.enabled" type="checkbox" />
        <span>启用匹配</span>
      </label>
    </div>
  </div>

  <!-- Step 2: Network & Port Scope -->
  <div v-else-if="step === 2" class="fss-rb-stage">
    <div class="fss-step-lead">限定此规则生效的传输层协议与目标端口（默认全放行，适合绝大多数域名分流）：</div>

    <div class="fss-sub-block">
      <div class="fss-sub-title">传输层协议</div>
      <div class="fss-net-grid">
        <button
          v-for="no in NETWORK_OPTIONS"
          :key="no.value"
          type="button"
          class="fss-net-card"
          :class="{ 'is-active': rule.network === no.value }"
          @click="rule.network = no.value"
        >
          <strong>{{ no.label }}</strong>
          <span>
            {{
              no.value === 'tcp,udp'
                ? '默认推荐，同时覆盖网页与视频/QUIC/BT'
                : no.value === 'tcp'
                  ? '仅限 TCP 连接（HTTP/HTTPS/SSH）'
                  : '仅限 UDP 数据报（游戏/语音/QUIC）'
            }}
          </span>
        </button>
      </div>
      <div v-if="cardGate?.udp === false && rule.network === 'udp'" class="fss-warn-inline">
        ⚠️ 提示：当前策略卡的入口闸门已关闭「UDP 代理」，仅 UDP 规则不会收到外部 UDP 流量。
      </div>
    </div>

    <div class="fss-sub-block">
      <div class="fss-sub-title">目标端口</div>
      <input
        v-model="rule.port"
        class="fss-input fss-mono"
        :class="{ 'is-invalid': !portValidation.ok }"
        placeholder="留空表示全部端口，例如 443、80,443 或 50000-65535"
        autocomplete="off"
        data-1p-ignore="true"
        data-lpignore="true"
        data-bwignore="true"
      />
      <div v-if="!portValidation.ok" class="fss-field-err">{{ portValidation.reason }}</div>
      <div class="fss-port-quick">
        <button
          v-for="pp in RULE_PORT_PRESETS"
          :key="pp.label"
          type="button"
          class="fss-btn fss-btn--xs"
          :class="{ 'is-active-chip': rule.port === pp.value }"
          @click="rule.port = pp.value"
        >{{ pp.label }}</button>
      </div>
    </div>
  </div>

  <!-- Step 3: Target Outbound & Live Flow Preview -->
  <div v-else class="fss-rb-stage">
    <div class="fss-flow-preview">
      <span class="fss-fp-tag">命中条件</span>
      <strong>{{ flowSummary.matchLabel }}</strong>
      <span class="fss-fp-scope">({{ flowSummary.scope }})</span>
      <span class="fss-fp-arr">──►</span>
      <span class="fss-fp-out">{{ flowSummary.outLabel }}</span>
    </div>

    <OutboundTargetPicker
      :model-value="targetKey"
      :nodes="nodes"
      :node-sections="nodeSections"
      :node-groups="nodeGroups"
      :main-target="mainTarget"
      :current-node="currentNode"
      :preserved-option="preservedTargetOption"
      action-label="处理动作"
      node-label="出站节点"
      @update:model-value="emit('update:targetKey', $event)"
    />

    <div class="fss-json-preview">
      <div class="fss-json-head">
        <button type="button" class="fss-json-toggle" :aria-expanded="showJsonPreview" @click="showJsonPreview = !showJsonPreview">
          <span>{{ showJsonPreview ? '▾' : '▸' }}</span>
          <span>查看实际生成的 {{ physicalPreviewRules.length }} 条 Xray 物理规则（示意）</span>
        </button>
        <button v-if="showJsonPreview" type="button" class="fss-btn fss-btn--xs" @click="copyPreviewJson">{{ copied ? '已复制' : '复制 JSON' }}</button>
      </div>
      <pre v-if="showJsonPreview" class="fss-mono">{{ previewJson }}</pre>
    </div>
  </div>
</template>

<style scoped>
.fss-rb-stage {
  display: flex;
  flex-direction: column;
  gap: 9px;
  min-height: 0;
  flex: 1 1 auto;
}
.fss-source-tabs {
  display: flex;
  gap: 6px;
  flex-wrap: wrap;
}
.fss-seg {
  display: flex;
  gap: 6px;
  flex-wrap: wrap;
}
.fss-seg-btn {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  height: 29px;
  padding: 0 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text-2);
  font-family: inherit;
  font-size: 12px;
  cursor: pointer;
}
.fss-seg-btn.is-active {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
}

/* Dual-Pane Rule Encyclopedia */
.fss-ency {
  display: grid;
  grid-template-columns: 336px 1fr;
  gap: 10px;
  min-height: 360px;
  flex: 1 1 auto;
}
@media (max-width: 680px) {
  .fss-ency {
    grid-template-columns: 1fr;
    min-height: 0;
  }
}
.fss-ency-left {
  display: flex;
  flex-direction: column;
  gap: 6px;
  min-height: 0;
}
.fss-ency-search-wrap {
  position: relative;
  display: flex;
  align-items: center;
}
.fss-ency-search {
  width: 100%;
  padding-right: 26px;
}
.fss-ency-search-clear {
  position: absolute;
  right: 5px;
  width: 18px;
  height: 18px;
  border: none;
  border-radius: 50%;
  background: transparent;
  color: var(--fss-text-3);
  cursor: pointer;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  font-size: 14px;
}
.fss-ency-search-clear:hover {
  color: var(--fss-text);
  background: var(--fss-surface-hover);
}
.fss-cat-pills {
  display: flex;
  gap: 4px;
  flex-wrap: wrap;
}
.fss-cat-pill {
  display: inline-flex;
  align-items: center;
  gap: 3px;
  height: 22px;
  padding: 0 7px;
  border-radius: var(--fss-radius-pill);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text-3);
  font-family: inherit;
  font-size: 11px;
  cursor: pointer;
  transition: border-color 0.14s ease, color 0.14s ease, background 0.14s ease;
}
.fss-cat-pill:hover {
  color: var(--fss-text);
  border-color: var(--fss-border-strong);
}
.fss-cat-pill.is-active {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
  font-weight: 600;
}
.fss-cat-cnt {
  font-size: 10px;
  opacity: 0.78;
}

.fss-ency-list {
  flex: 1 1 auto;
  height: 318px;
  max-height: 356px;
  overflow-y: auto;
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  padding: 4px;
  display: flex;
  flex-direction: column;
  gap: 2px;
}
.fss-ency-group {
  display: flex;
  flex-direction: column;
  gap: 2px;
}
.fss-ency-group + .fss-ency-group {
  margin-top: 4px;
}
.fss-ency-group-head {
  position: sticky;
  top: -4px;
  z-index: 2;
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 3px 7px;
  border-radius: 4px;
  background: var(--fss-modal-bg);
  border-bottom: 1px solid var(--fss-border);
  font-size: 10.5px;
  font-weight: 700;
  color: var(--fss-text-3);
  letter-spacing: 0.2px;
}
.fss-ency-group-cnt {
  font-size: 10px;
  font-weight: 600;
  opacity: 0.8;
}
.fss-ency-item {
  display: flex;
  align-items: center;
  gap: 6px;
  width: 100%;
  min-height: 28px;
  padding: 4px 7px;
  border-radius: 5px;
  border: 1px solid transparent;
  background: transparent;
  color: var(--fss-text);
  font-family: inherit;
  text-align: left;
  cursor: pointer;
  transition: background 0.12s ease, border-color 0.12s ease;
}
.fss-ency-item:hover:not(:disabled) {
  background: var(--fss-surface-hover);
}
.fss-ency-item.is-active {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
}
.fss-ency-item.disabled {
  opacity: 0.45;
  cursor: not-allowed;
}
.fss-ency-ico {
  flex: none;
  font-size: 12px;
  line-height: 1;
}
.fss-ency-name {
  font-size: 12px;
  font-weight: 600;
  color: var(--fss-text);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  flex: 1 1 auto;
  min-width: 0;
}
.fss-ency-item.is-active .fss-ency-name {
  color: var(--fss-brand-text);
}
.fss-ency-id {
  font-size: 10.5px;
  color: var(--fss-text-3);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  max-width: 105px;
  flex: 0 1 auto;
}
.fss-policy-dot {
  flex: none;
  font-size: 10px;
  padding: 0 5px;
  border-radius: 3px;
  line-height: 1.5;
}
.fss-policy-dot.is-proxy {
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
}
.fss-policy-dot.is-direct {
  background: var(--fss-direct-soft);
  color: var(--fss-direct-text);
}
.fss-ency-empty {
  padding: 28px 10px;
  text-align: center;
  font-size: 11.5px;
  color: var(--fss-text-3);
}

.fss-ency-right {
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  padding: 12px;
  display: flex;
  flex-direction: column;
  gap: 10px;
  overflow-y: auto;
  max-height: 392px;
}
.fss-detail-head {
  display: flex;
  align-items: center;
  gap: 6px;
  flex-wrap: wrap;
  font-size: 13.5px;
}
.fss-detail-ico {
  font-size: 14px;
  line-height: 1;
}
.fss-detail-id {
  font-size: 11px;
  color: var(--fss-text-3);
  padding: 1px 6px;
  border-radius: 4px;
  background: var(--fss-surface);
  border: 1px solid var(--fss-border);
}
.fss-detail-desc {
  margin: 0;
  font-size: 12px;
  line-height: 1.55;
  color: var(--fss-text-2);
}
.fss-detail-stats {
  display: flex;
  gap: 6px;
  flex-wrap: wrap;
}
.fss-stat-chip {
  display: inline-flex;
  align-items: center;
  gap: 3px;
  padding: 3px 8px;
  border-radius: 4px;
  background: var(--fss-surface);
  border: 1px solid var(--fss-border);
  font-size: 11px;
  color: var(--fss-text-2);
  text-decoration: none;
}
.fss-stat-chip.is-link {
  cursor: pointer;
  transition: border-color 0.14s ease, color 0.14s ease, background 0.14s ease;
}
.fss-stat-chip.is-link:hover {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
}
.fss-stat-arr {
  font-size: 10.5px;
  opacity: 0.85;
}
.fss-stat-subs a {
  color: var(--fss-brand-text);
  text-decoration: none;
}
.fss-stat-subs a:hover {
  text-decoration: underline;
}

.fss-detail-sources {
  display: flex;
  flex-direction: column;
  gap: 4px;
  padding-top: 8px;
  border-top: 1px dashed var(--fss-border);
}
.fss-src-title {
  font-size: 11px;
  color: var(--fss-text-3);
  font-weight: 600;
}
.fss-upstream-rows {
  display: flex;
  flex-direction: column;
  gap: 5px;
}
.fss-upstream-link {
  display: flex;
  align-items: center;
  gap: 7px;
  padding: 5px 8px;
  border-radius: 5px;
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  color: var(--fss-text);
  text-decoration: none;
  font-size: 11.5px;
  transition: border-color 0.14s ease, background 0.14s ease;
}
.fss-upstream-link:hover {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
}
.fss-up-kind {
  flex: none;
  font-size: 10px;
  font-weight: 600;
  padding: 1px 6px;
  border-radius: 3px;
}
.fss-up-kind.is-site {
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
}
.fss-up-kind.is-ip {
  background: var(--fss-direct-soft);
  color: var(--fss-direct-text);
}
.fss-up-path {
  flex: 1 1 auto;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  color: var(--fss-text-2);
}
.fss-upstream-link:hover .fss-up-path {
  color: var(--fss-brand-text);
}
.fss-up-arrow {
  flex: none;
  color: var(--fss-brand-text);
  font-weight: 600;
}
.fss-src-link {
  font-size: 11px;
  color: var(--fss-brand-text);
  text-decoration: none;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.fss-src-link:hover {
  text-decoration: underline;
}
.fss-detail-placeholder {
  margin: auto;
  text-align: center;
  display: flex;
  flex-direction: column;
  gap: 6px;
  color: var(--fss-text-3);
  font-size: 12px;
  padding: 16px;
}
.fss-detail-ph-ico {
  font-size: 28px;
}

.fss-proto-pane {
  padding: 12px;
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  display: flex;
  flex-direction: column;
  gap: 10px;
  min-height: 180px;
}
.fss-check-wrap {
  display: flex;
  gap: 8px;
  flex-wrap: wrap;
}
.fss-check-pill {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 5px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  font-size: 12px;
  cursor: pointer;
}
.fss-tip-inline {
  font-size: 12px;
  color: var(--fss-text-2);
  line-height: 1.5;
}

.fss-step-lead {
  font-size: 12px;
  color: var(--fss-text-2);
}
.fss-sub-block {
  display: flex;
  flex-direction: column;
  gap: 7px;
  padding: 11px 12px;
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
}
.fss-sub-title {
  font-size: 12px;
  font-weight: 600;
  color: var(--fss-text);
}
.fss-net-grid {
  display: grid;
  grid-template-columns: repeat(3, 1fr);
  gap: 8px;
}
@media (max-width: 580px) {
  .fss-net-grid { grid-template-columns: 1fr; }
}
.fss-net-card {
  display: flex;
  flex-direction: column;
  gap: 4px;
  padding: 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  color: var(--fss-text);
  font-family: inherit;
  text-align: left;
  cursor: pointer;
}
.fss-net-card:hover {
  border-color: var(--fss-border-strong);
}
.fss-net-card.is-active {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
}
.fss-net-card strong {
  font-size: 12.5px;
}
.fss-net-card span {
  font-size: 11px;
  color: var(--fss-text-2);
  line-height: 1.4;
}

.fss-port-quick {
  display: flex;
  gap: 6px;
  flex-wrap: wrap;
}
.fss-btn--xs {
  height: 24px;
  padding: 0 8px;
  font-size: 11px;
}
.fss-btn--xs.is-active-chip {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
}

.fss-flow-preview {
  display: flex;
  align-items: center;
  gap: 7px;
  flex-wrap: wrap;
  padding: 10px 12px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-brand-border);
  background: var(--fss-brand-soft);
  font-size: 12.5px;
}
.fss-fp-tag {
  font-size: 10.5px;
  padding: 1px 6px;
  border-radius: 3px;
  background: var(--fss-surface);
  color: var(--fss-text-2);
}
.fss-fp-scope {
  font-size: 11.5px;
  color: var(--fss-text-2);
}
.fss-fp-arr {
  color: var(--fss-brand-text);
  font-weight: 700;
}
.fss-fp-out {
  font-weight: 700;
  color: var(--fss-brand-text);
}

.fss-json-preview {
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  overflow: hidden;
}
.fss-json-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 7px 10px;
}
.fss-json-toggle {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  border: none;
  background: transparent;
  color: var(--fss-text-2);
  font-family: inherit;
  font-size: 11.5px;
  cursor: pointer;
}
.fss-json-preview pre {
  margin: 0;
  padding: 10px 12px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-code-bg);
  color: var(--fss-text);
  font-size: 11px;
  line-height: 1.5;
  overflow-x: auto;
  max-height: 200px;
}

.fss-form-row {
  display: flex;
  align-items: center;
  gap: 8px;
}
.fss-form-label {
  flex: 0 0 64px;
  font-size: 12px;
  color: var(--fss-text-2);
  font-weight: 500;
}
.fss-flex-1 { flex: 1; min-width: 0; }
.fss-pause-toggle {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 12px;
  color: var(--fss-text-2);
  cursor: pointer;
  white-space: nowrap;
}
.fss-badge {
  font-size: 10.5px;
  padding: 1px 6px;
  border-radius: var(--fss-radius-pill);
  font-weight: 600;
}
.fss-badge--proxy {
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
}
.fss-badge--direct {
  background: var(--fss-direct-soft);
  color: var(--fss-direct-text);
}
.fss-badge--cat {
  background: var(--fss-surface);
  border: 1px solid var(--fss-border);
  color: var(--fss-text-2);
}
.fss-warn-inline {
  padding: 7px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-warn-border);
  background: var(--fss-warn-soft);
  color: var(--fss-warn-text);
  font-size: 11.5px;
}
.fss-field-err {
  margin-top: 4px;
  font-size: 11px;
  color: var(--fss-danger-text);
}
.fss-input {
  height: 30px;
  padding: 0 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-input-bg);
  color: var(--fss-text);
  font-family: inherit;
  font-size: 12px;
  outline: none;
  box-sizing: border-box;
}
.fss-input:focus { border-color: var(--fss-brand-border); }
.fss-input.is-invalid { border-color: var(--fss-danger-border); }
.fss-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 4px;
  height: 30px;
  padding: 0 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  color: var(--fss-text);
  font-family: inherit;
  font-size: 12px;
  font-weight: 500;
  cursor: pointer;
}
.fss-btn:hover { background: var(--fss-surface-hover); }
.fss-mono {
  font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
}
</style>
