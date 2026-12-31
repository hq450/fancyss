<script setup>
import { computed, onBeforeUnmount, onMounted, provide, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import HintLabel from './HintLabel.vue';
import SubscriptionEditorModal from './SubscriptionEditorModal.vue';
import { shellState } from '../runtime/host.js';
import { fssUi } from '../runtime/ui-state.js';
import { formatDownloadChannelSummary } from '../runtime/utils.js';
import { useShuntStore } from '../shared/useShuntStore.js';
import {
  buildRuleSchedulePreview,
  formatRuleBytes,
  formatRuleNum,
  formatSubscriptionSchedule,
  formatSubscriptionTime,
  getSubscriptionHost,
} from '../shunt/pages-utils.js';

const props = defineProps({
  bridge: { type: Object, default: null },
  productionGuard: { type: Boolean, default: false },
});

const store = useShuntStore(props.bridge, props.productionGuard);
const {
  skin,
  openHintModal,
  openRulesDetailModal,
  openSubLogModal,
  patchSubLogModal,
  syncNodesHost,
  pagesRefreshTick,
} = store;
provide('fssSkin', skin);
provide('fssOpenHint', openHintModal);

const pagesHost = computed(() => props.bridge?.pagesHost || null);

const ruleSummary = ref(null);
const ruleSummaryLoading = ref(false);
const ruleSched = ref({
  mode: '0',
  hour: '4',
  min: '0',
  week: '1',
  day: '1',
  interPre: '3',
  interHour: '12',
  interDay: '3',
  custom: '',
});
const ruleSchedSaving = ref(false);

const subTab = ref('profiles'); // 'profiles' | 'uri' | 'file'
const profiles = ref([]);
const profilesLoading = ref(false);
const editorOpen = ref(false);
const editingProfile = ref(null);
const editorSaving = ref(false);
const pendingDeleteId = ref('');
const pendingDangerAction = ref(null); // null | 0 | 1

const uriInput = ref('');
const uriFileRef = ref(null);
const importFile = ref(null);
const importFileRef = ref(null);
const importDragging = ref(false);
const importBusy = ref(false);

const notice = ref({ tone: '', text: '' });
let noticeTimer = null;

function flashNotice(tone, text) {
  if (noticeTimer) clearTimeout(noticeTimer);
  notice.value = { tone, text };
  if (text) noticeTimer = setTimeout(() => { notice.value = { tone: '', text: '' }; }, 4200);
}

const noNodes = computed(() => Boolean(shellState.ready && Number(shellState.nodeCount || 0) === 0));
const downloadChannelSummary = computed(() => formatDownloadChannelSummary(shellState.updateSettings));

const subPromoAd = computed(() => {
  if (!shellState.notices?.enabled) return null;
  const url = String(shellState.notices?.adsUrl1 || '').trim();
  const raw = String(shellState.notices?.adsDes1 || '').trim();
  if (!url || !raw) return null;

  // Enrich copy with UDP & ChatGPT keywords if upstream ads_des_1 omits them, filling single-line banner width cleanly
  let text = raw.replace(/^🚀\s*/, '🚀 ').replace(/\s*\/\s*/g, '/');
  if (!/udp/i.test(text) && !/chatgpt/i.test(text)) {
    if (text.includes('流媒体解锁')) {
      text = text.replace('流媒体解锁', 'UDP/流媒体/ChatGPT解锁');
    } else if (text.includes('，优惠码')) {
      text = text.replace('，优惠码', '/UDP/ChatGPT解锁，优惠码');
    } else {
      text = `${text}/UDP/ChatGPT解锁`;
    }
  }

  // Safely split brand highlight ("试试 ssLinks 机场") into parts without v-html
  const m = text.match(/^(.*?试试)\s*([A-Za-z0-9._-]{2,24})\s*(机场.*)$/);
  const parts = m
    ? [
        { text: `${m[1]} `, brand: false },
        { text: m[2], brand: true },
        { text: ` ${m[3]}`, brand: false },
      ]
    : [{ text, brand: false }];

  return { url, text, parts };
});

const ruleSchedulePreview = computed(() => buildRuleSchedulePreview(ruleSched.value));
const showRuleWeek = computed(() => ruleSched.value.mode === '2');
const showRuleDay = computed(() => ruleSched.value.mode === '3');
const showRuleInter = computed(() => ruleSched.value.mode === '4');
const showRuleInterHour = computed(() => ruleSched.value.mode === '4' && ruleSched.value.interPre === '2');
const showRuleInterDay = computed(() => ruleSched.value.mode === '4' && ruleSched.value.interPre === '3');
const showRuleCustom = computed(() => ruleSched.value.mode === '5');
const showRuleHour = computed(() => ['1', '2', '3'].includes(ruleSched.value.mode) || (ruleSched.value.mode === '4' && ruleSched.value.interPre === '3'));
const showRuleMin = computed(() => ruleSched.value.mode !== '0');

const geositeStats = computed(() => {
  const r = ruleSummary.value || {};
  const s = r.site || {};
  return {
    date: r.date || r.gfwlist?.date || '--',
    cats: Object.keys(s).length || '--',
    size: r.dat?.['geosite.dat']?.size ? formatRuleBytes(r.dat['geosite.dat'].size) : '--',
    gfw: formatRuleNum(s.gfw?.total ?? r.gfwlist?.count),
    cn: formatRuleNum(s.cn?.total ?? r.chnlist?.count),
    proxy: formatRuleNum(s.proxy?.total),
  };
});

const geoipStats = computed(() => {
  const r = ruleSummary.value || {};
  const ip = r.ip || {};
  const cn = ip.cn || {};
  return {
    date: r.date || r.chnroute?.date || '--',
    cats: Object.keys(ip).length || '--',
    size: r.dat?.['geoip.dat']?.size ? formatRuleBytes(r.dat['geoip.dat'].size) : '--',
    v4: formatRuleNum(cn.ipv4 ?? r.chnroute?.count),
    v4Ips: formatRuleNum(cn.ipv4_ips ?? r.chnroute?.count_ip),
    v6: formatRuleNum(cn.ipv6),
  };
});

async function refreshAll() {
  const snap = pagesHost.value?.getUpdateSnapshot?.();
  if (snap) {
    if (snap.ruleSummary) ruleSummary.value = snap.ruleSummary;
    if (snap.ruleSchedule) ruleSched.value = { ...ruleSched.value, ...snap.ruleSchedule };
    if (Array.isArray(snap.profiles)) profiles.value = snap.profiles;
  }
  if (pagesHost.value?.refreshRuleSummary) {
    ruleSummaryLoading.value = true;
    try {
      const fresh = await pagesHost.value.refreshRuleSummary();
      if (fresh) ruleSummary.value = fresh;
    } catch { /* ignore */ } finally {
      ruleSummaryLoading.value = false;
    }
  }
  await reloadProfiles();
}

async function reloadProfiles() {
  if (!pagesHost.value?.loadSubscriptionProfiles) return;
  profilesLoading.value = true;
  try {
    const items = await pagesHost.value.loadSubscriptionProfiles();
    if (Array.isArray(items)) profiles.value = items;
  } catch { /* ignore */ } finally {
    profilesLoading.value = false;
  }
}

let detachStore = null;
onMounted(() => {
  detachStore = store.attach();
  refreshAll();
});

onBeforeUnmount(() => {
  if (detachStore) detachStore();
  if (noticeTimer) clearTimeout(noticeTimer);
});

watch(pagesRefreshTick, () => refreshAll());
watch(() => props.bridge?.getSkin?.(), () => {
  if (props.bridge?.getSkin) skin.value = props.bridge.getSkin();
});

// ---------- Rule Actions ----------
async function handleSaveRuleSchedule() {
  if (ruleSchedSaving.value) return;
  if (!ruleSchedulePreview.value.valid) {
    flashNotice('error', ruleSchedulePreview.value.error || '自定义小时格式不正确');
    return;
  }
  if (ruleSched.value.mode === '5' && ruleSchedulePreview.value.normalizedCustom) {
    ruleSched.value.custom = ruleSchedulePreview.value.normalizedCustom;
  }
  ruleSchedSaving.value = true;
  try {
    const res = await pagesHost.value?.saveRuleSchedule?.({ ...ruleSched.value });
    if (res?.ok !== false) flashNotice('success', res?.message || '规则定时更新设置已提交');
  } catch (e) {
    flashNotice('error', e?.message || '保存规则定时设置失败');
  } finally {
    ruleSchedSaving.value = false;
  }
}

async function handleUpdateRulesNow() {
  try {
    await pagesHost.value?.updateRulesNow?.();
  } catch (e) {
    flashNotice('error', e?.message || '触发规则更新失败');
  }
}

// ---------- Subscription Profile Actions ----------
function profileAirportDnsId(prof) {
  if (!prof) return '';
  // Track reactive airportSpecialIds updates so badges reflect new detections immediately
  void shellState.airportSpecialIds;
  return String(pagesHost.value?.resolveProfileAirportDnsId?.(prof) || prof.airportDnsId || '');
}

function openAirportDns(prof) {
  const aid = profileAirportDnsId(prof);
  if (!aid) return;
  fssUi.openAirportDns({
    airportId: aid,
    label: prof.name || prof.id || '',
    profileId: prof.id || '',
  });
}

function openAddProfile() {
  editingProfile.value = null;
  editorOpen.value = true;
}

function openEditProfile(prof) {
  editingProfile.value = prof;
  editorOpen.value = true;
}

async function handleSaveProfile({ payload, syncAfter }) {
  if (editorSaving.value) return;
  editorSaving.value = true;
  try {
    const res = await pagesHost.value?.saveSubscriptionProfile?.(payload);
    if (!res || res.ok === false) {
      flashNotice('error', res?.message || '保存订阅配置失败');
      return;
    }
    if (Array.isArray(res.items)) profiles.value = res.items;
    else await reloadProfiles();
    editorOpen.value = false;
    flashNotice('success', '订阅配置已保存');
    const savedItem = res.item || payload;
    if (syncAfter && savedItem.enabled !== false && savedItem.id) {
      runSubTask({ action: '3', profileId: savedItem.id, title: `同步订阅 · ${savedItem.name || savedItem.id}` });
    }
  } catch (e) {
    flashNotice('error', e?.message || '保存订阅配置异常');
  } finally {
    editorSaving.value = false;
  }
}

async function confirmDeleteProfile(id) {
  pendingDeleteId.value = '';
  try {
    const res = await pagesHost.value?.deleteSubscriptionProfile?.(id);
    if (res?.ok === false) {
      flashNotice('error', res?.message || '删除订阅配置失败');
      return;
    }
    if (Array.isArray(res?.items)) profiles.value = res.items;
    else await reloadProfiles();
    syncNodesHost();
    flashNotice('success', '已删除该订阅配置及其关联节点');
  } catch (e) {
    flashNotice('error', e?.message || '删除订阅配置失败');
  }
}

function runSubTask({ action, profileId = '', title = '订阅更新日志', uriText = '', file = null }) {
  if (!pagesHost.value?.runSubscriptionTask) return;
  openSubLogModal({
    title,
    status: '正在启动任务…',
    text: '',
    running: true,
    done: false,
    autoCloseSec: 0,
    onClose: () => {
      reloadProfiles();
      syncNodesHost();
    },
  });
  pagesHost.value.runSubscriptionTask({
    action,
    profileId,
    title,
    uriText,
    file,
    onLog: (text, status) => {
      patchSubLogModal({ text, status: status || '任务运行中…' });
    },
    onDone: (ok, finalStatus) => {
      patchSubLogModal({
        running: false,
        done: true,
        status: finalStatus || (ok ? '订阅任务已完成' : '任务结束'),
        autoCloseSec: ok ? 5 : 0,
      });
      reloadProfiles();
      syncNodesHost();
    },
  });
}

function handleSyncAll() {
  runSubTask({ action: '3', profileId: '', title: '同步全部订阅配置' });
}

function handleSyncOne(prof) {
  runSubTask({ action: '3', profileId: prof.id, title: `同步订阅 · ${prof.name || prof.id}` });
}

function handleImportUri() {
  const val = uriInput.value.trim();
  if (!val) {
    flashNotice('warn', '请先粘贴节点分享链接或完整 XDRIVE JSON');
    return;
  }
  runSubTask({ action: '4', title: '分享链接 / JSON 导入日志', uriText: val });
}

function onPickJsonFile(ev) {
  const f = ev.target?.files?.[0];
  if (!f) return;
  if (f.size > 4194304) {
    flashNotice('error', 'JSON 文件超过 4 MiB 限制');
    return;
  }
  const reader = new FileReader();
  reader.onload = () => {
    uriInput.value = String(reader.result || '');
    flashNotice('info', `已载入 ${f.name}，点击「解析并导入节点」开始解析`);
  };
  reader.readAsText(f, 'utf-8');
  ev.target.value = '';
}

function acceptImportFile(files) {
  importFile.value = null;
  if (!files || !files.length) return;
  const f = files[0];
  if (!/\.(yaml|yml|txt)$/i.test(f.name) || !f.size || f.size > 4194304) {
    flashNotice('error', '请选择非空的 .yaml、.yml 或 .txt 文件（≤ 4 MiB）');
    return;
  }
  importFile.value = f;
}

function onFileDrop(ev) {
  importDragging.value = false;
  acceptImportFile(ev.dataTransfer?.files);
}

async function handleSubmitFile() {
  if (importBusy.value) return;
  if (!importFile.value) {
    flashNotice('warn', '请先选择要导入的本地文件');
    return;
  }
  importBusy.value = true;
  const f = importFile.value;
  try {
    runSubTask({ action: '5', title: `本地文件导入 · ${f.name}`, file: f });
    importFile.value = null;
  } finally {
    importBusy.value = false;
  }
}

function executeDangerDelete(action) {
  pendingDangerAction.value = null;
  runSubTask({
    action: String(action),
    title: action === 0 ? '删除全部节点' : '删除全部订阅节点',
  });
}
</script>

<template>
  <div class="fss-adv-shunt fss-upd-page" :data-fss-skin="skin">
    <div v-if="notice.text" class="fss-inline-notice" :class="`is-${notice.tone || 'info'}`" role="status">
      {{ notice.text }}
    </div>

    <!-- Unified Single Card: Rules Update (hidden when no nodes) + Subscription Update -->
    <section class="fss-kv-card">
      <template v-if="!noNodes">
      <!-- Band 1: Rules Update -->
      <div class="fss-kv-band">
        <span class="fss-kv-band-left">
          <span>规则更新</span>
          <span class="fss-badge fss-badge--proxy">{{ geositeStats.date }}</span>
        </span>
        <span class="fss-kv-band-right">
          <span class="fss-badge" :class="ruleSched.mode === '0' ? 'fss-badge--muted' : 'fss-badge--direct'">
            {{ ruleSched.mode === '0' ? '定时关闭' : '定时开启' }}
          </span>
        </span>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key">geosite.dat 域名规则</div>
        <div class="fss-kv-val">
          <div class="fss-rule-line-main">
            <span>版本：<a href="https://github.com/hq450/fancyss/tree/3.0/rules_ng2/site" target="_blank" rel="noopener">{{ geositeStats.date }}</a></span>
            <span class="fss-rule-sep">｜</span>
            <span>共 <strong>{{ geositeStats.cats }}</strong> 分类</span>
            <span class="fss-rule-sep">｜</span>
            <span>{{ geositeStats.size }}</span>
            <button type="button" class="fss-form-btn fss-form-btn--sm" @click="openRulesDetailModal('site', ruleSummary)">
              查看明细
            </button>
          </div>
          <div class="fss-rule-line-sub">
            gfwlist <strong>{{ geositeStats.gfw }}</strong> · chnlist <strong>{{ geositeStats.cn }}</strong> · proxy <strong>{{ geositeStats.proxy }}</strong>
          </div>
        </div>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key">geoip.dat IP 规则</div>
        <div class="fss-kv-val">
          <div class="fss-rule-line-main">
            <span>版本：<a href="https://github.com/hq450/fancyss/tree/3.0/rules_ng2/ip" target="_blank" rel="noopener">{{ geoipStats.date }}</a></span>
            <span class="fss-rule-sep">｜</span>
            <span>共 <strong>{{ geoipStats.cats }}</strong> 分类</span>
            <span class="fss-rule-sep">｜</span>
            <span>{{ geoipStats.size }}</span>
            <button type="button" class="fss-form-btn fss-form-btn--sm" @click="openRulesDetailModal('ip', ruleSummary)">
              查看明细
            </button>
          </div>
          <div class="fss-rule-line-sub">
            大陆 IPv4 <strong>{{ geoipStats.v4 }}</strong> 段（{{ geoipStats.v4Ips }} IP）· IPv6 <strong>{{ geoipStats.v6 }}</strong> 段
          </div>
        </div>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key"><HintLabel text="规则定时更新" hint-key="rule_schedule" /></div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl fss-sched-controls">
            <select
              v-model="ruleSched.mode"
              class="fss-select"
              :class="ruleSched.mode === '0' ? 'fss-ctrl-auto' : 'fss-sched-sel'"
              aria-label="选择规则定时更新模式"
            >
              <option value="0">禁用</option>
              <option value="1">每天</option>
              <option value="2">每周</option>
              <option value="3">每月</option>
              <option value="4">每隔</option>
              <option value="5">自定义小时</option>
            </select>
            <select v-if="showRuleWeek" v-model="ruleSched.week" class="fss-select fss-sched-sel" aria-label="选择星期">
              <option v-for="w in [['1','周一'],['2','周二'],['3','周三'],['4','周四'],['5','周五'],['6','周六'],['7','周日']]" :key="w[0]" :value="w[0]">{{ w[1] }}</option>
            </select>
            <select v-if="showRuleDay" v-model="ruleSched.day" class="fss-select fss-sched-sel" aria-label="选择日期">
              <option v-for="d in 31" :key="d" :value="String(d)">{{ d }} 日</option>
            </select>
            <select v-if="showRuleInterHour" v-model="ruleSched.interHour" class="fss-select fss-sched-sel" aria-label="间隔小时">
              <option v-for="h in ['1','2','3','4','6','8','12']" :key="h" :value="h">{{ h }}</option>
            </select>
            <select v-if="showRuleInterDay" v-model="ruleSched.interDay" class="fss-select fss-sched-sel" aria-label="间隔天数">
              <option v-for="d in 30" :key="d" :value="String(d)">{{ d }}</option>
            </select>
            <select v-if="showRuleInter" v-model="ruleSched.interPre" class="fss-select fss-sched-sel" aria-label="间隔单位">
              <option value="2">小时</option>
              <option value="3">天</option>
            </select>
            <input
              v-if="showRuleCustom"
              v-model="ruleSched.custom"
              type="text"
              class="fss-input fss-mono fss-sched-custom"
              placeholder="5,17"
              aria-label="自定义更新小时"
              autocomplete="off"
              data-1p-ignore="true"
              data-lpignore="true"
              data-bwignore="true"
            />
            <select v-if="showRuleHour" v-model="ruleSched.hour" class="fss-select fss-sched-sel" aria-label="选择小时">
              <option v-for="h in 24" :key="h - 1" :value="String(h - 1)">{{ String(h - 1).padStart(2, '0') }} 时</option>
            </select>
            <select v-if="showRuleMin" v-model="ruleSched.min" class="fss-select fss-sched-sel" aria-label="选择分钟">
              <option v-for="m in 60" :key="m - 1" :value="String(m - 1)">{{ String(m - 1).padStart(2, '0') }} 分</option>
            </select>
            <button
              type="button"
              class="fss-form-btn"
              :disabled="ruleSchedSaving || !ruleSchedulePreview.valid"
              @click="handleSaveRuleSchedule"
            >
              <FssIcon name="check" size="xs" />
              <span>{{ ruleSchedSaving ? '保存中…' : '保存定时设置' }}</span>
            </button>
          </div>
          <div
            v-if="ruleSched.mode !== '0' || !ruleSchedulePreview.valid"
            class="fss-sched-preview"
            :class="{ 'is-err': !ruleSchedulePreview.valid }"
          >
            <template v-if="!ruleSchedulePreview.valid">⚠️ {{ ruleSchedulePreview.error }}</template>
            <template v-else>
              <span>{{ ruleSchedulePreview.text }}</span>
              <code v-if="ruleSchedulePreview.cronExpr" class="fss-mono">{{ ruleSchedulePreview.cronExpr }}</code>
            </template>
          </div>
        </div>
      </div>

      <div class="fss-kv-row">
        <div class="fss-kv-key">规则手动更新</div>
        <div class="fss-kv-val">
          <div class="fss-kv-ctrl">
            <button type="button" class="fss-form-btn" @click="handleUpdateRulesNow">
              <FssIcon name="sync" size="xs" />
              <span>立即更新规则</span>
            </button>
            <button type="button" class="fss-form-btn" :disabled="ruleSummaryLoading" @click="refreshAll">
              <FssIcon name="file" size="xs" />
              <span>{{ ruleSummaryLoading ? '刷新中…' : '刷新统计' }}</span>
            </button>
            <button
              type="button"
              class="fss-rule-dl-chip"
              title="点击修改全局 GitHub 下载代理与加速源"
              @click="fssUi.openDownloadSource()"
            >
              <FssIcon name="globe" size="xs" />
              <span>{{ downloadChannelSummary }}</span>
            </button>
          </div>
        </div>
      </div>
      </template>

      <!-- Band 2: Subscription Update (preserving existing airport subscription experience + restored 3.5.11 promo) -->
      <div class="fss-kv-band">
        <span class="fss-kv-band-left">
          <span>订阅更新</span>
          <span class="fss-badge fss-badge--muted">{{ profiles.length }} 个订阅源</span>
        </span>
      </div>

      <div class="fss-kv-block fss-sub-block">
        <div class="fss-card-head">
          <div class="fss-sub-tabs" role="tablist">
            <button type="button" class="fss-tab-btn" :class="{ 'is-active': subTab === 'profiles' }" role="tab" @click="subTab = 'profiles'">
              <FssIcon name="link" size="xs" />
              <span>机场订阅 ({{ profiles.length }})</span>
            </button>
            <button type="button" class="fss-tab-btn" :class="{ 'is-active': subTab === 'uri' }" role="tab" @click="subTab = 'uri'">
              <FssIcon name="code" size="xs" />
              <span>链接 / JSON 导入</span>
            </button>
            <button type="button" class="fss-tab-btn" :class="{ 'is-active': subTab === 'file' }" role="tab" @click="subTab = 'file'">
              <FssIcon name="upload" size="xs" />
              <span>本地文件导入</span>
            </button>
          </div>

          <div v-if="subTab === 'profiles'" class="fss-sub-ops">
            <button type="button" class="fss-btn fss-btn--xs" :disabled="!profiles.length" @click="handleSyncAll">
              <FssIcon name="sync" size="xs" />
              <span>同步全部</span>
            </button>
            <button type="button" class="fss-btn fss-btn--primary fss-btn--xs" @click="openAddProfile">
              <FssIcon name="plus" size="xs" />
              <span>新增订阅</span>
            </button>
          </div>
        </div>

        <!-- Sub-tab A: Profiles -->
        <template v-if="subTab === 'profiles'">
          <div v-if="profilesLoading && !profiles.length" class="fss-sub-empty">正在读取订阅配置…</div>
          <div v-else-if="!profiles.length" class="fss-sub-empty">
            <strong>暂无机场订阅配置</strong>
            <p>点击右上角「新增订阅」添加机场链接，支持 Clash YAML、Base64 通用订阅、独立 UA 与定时更新策略。</p>
            <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="openAddProfile">
              <FssIcon name="plus" size="xs" /><span>新增第一个订阅</span>
            </button>
            <!-- Restored 3.5.11 Subscription Promotion Banner (shown only inside empty-subscription slot; disappears once any subscription is added) -->
            <a
              v-if="subPromoAd"
              :href="subPromoAd.url"
              target="_blank"
              rel="noopener noreferrer"
              class="fss-sub-promo"
              :title="subPromoAd.text"
            >
              <span class="fss-sub-promo-txt">
                <template v-for="(seg, idx) in subPromoAd.parts" :key="idx">
                  <strong v-if="seg.brand" class="fss-sub-promo-brand">{{ seg.text }}</strong>
                  <template v-else>{{ seg.text }}</template>
                </template>
              </span>
            </a>
          </div>
          <div v-else class="fss-prof-list">
            <div v-for="prof in profiles" :key="prof.id" class="fss-prof-card" :class="{ 'is-disabled': prof.enabled === false }">
              <div class="fss-prof-main">
                <div class="fss-prof-top">
                  <span class="fss-prof-dot" :class="prof.enabled === false ? 'is-off' : prof.last_error ? 'is-err' : 'is-ok'" />
                  <strong class="fss-prof-name">{{ prof.name || prof.id }}</strong>
                  <span class="fss-badge fss-badge--proxy">{{ prof.node_count || 0 }} 节点</span>
                  <span v-if="prof.enabled === false" class="fss-badge fss-badge--muted">已停用</span>
                  <span v-else class="fss-badge fss-badge--muted">{{ formatSubscriptionSchedule(prof) }}</span>
                  <button
                    v-if="profileAirportDnsId(prof)"
                    type="button"
                    class="fss-badge fss-badge--airport-dns"
                    title="检测到该机场节点专属 DNS，点击查看详情"
                    @click.stop="openAirportDns(prof)"
                  >
                    <FssIcon name="dns" size="xs" />
                    <span>专属DNS</span>
                  </button>
                </div>
                <div class="fss-prof-meta">
                  <span v-if="getSubscriptionHost(prof.url)" class="fss-mono">{{ getSubscriptionHost(prof.url) }}</span>
                  <span>最近同步：{{ formatSubscriptionTime(prof.last_ok_ts) }}</span>
                  <span v-if="prof.last_ua_preset">UA: {{ prof.last_ua_preset }}</span>
                  <span v-if="prof.exclude">排除: {{ prof.exclude }}</span>
                  <span v-if="prof.include">包含: {{ prof.include }}</span>
                </div>
                <div v-if="prof.last_error" class="fss-prof-err">最近错误：{{ prof.last_error }}</div>
              </div>

              <div class="fss-prof-actions">
                <template v-if="pendingDeleteId === prof.id">
                  <span class="fss-del-tip">确认连同节点一起删除？</span>
                  <button type="button" class="fss-btn fss-btn--xs fss-btn--danger" @click="confirmDeleteProfile(prof.id)">确认删除</button>
                  <button type="button" class="fss-btn fss-btn--xs" @click="pendingDeleteId = ''">取消</button>
                </template>
                <template v-else>
                  <button type="button" class="fss-btn fss-btn--xs" :disabled="prof.enabled === false" title="同步该订阅" @click="handleSyncOne(prof)">
                    <FssIcon name="sync" size="xs" /><span>同步</span>
                  </button>
                  <button type="button" class="fss-btn fss-btn--xs" title="编辑订阅配置" @click="openEditProfile(prof)">
                    <FssIcon name="edit" size="xs" /><span>编辑</span>
                  </button>
                  <button type="button" class="fss-icon-btn fss-icon-btn--danger" title="删除订阅" @click="pendingDeleteId = prof.id">
                    <FssIcon name="trash" size="xs" />
                  </button>
                </template>
              </div>
            </div>
          </div>
        </template>

        <!-- Sub-tab B: URI / JSON Import -->
        <template v-else-if="subTab === 'uri'">
          <div class="fss-import-box">
            <div class="fss-import-desc">
              <HintLabel text="支持逐行粘贴节点分享链接或完整 XDRIVE JSON" hint-key="sub_uri_import" />
            </div>
            <textarea
              v-model="uriInput"
              class="fss-textarea fss-mono"
              rows="9"
              spellcheck="false"
              autocomplete="off"
              data-1p-ignore="true"
              data-lpignore="true"
              data-bwignore="true"
              placeholder="vless://...&#10;hysteria2://...&#10;# 或粘贴完整 XDRIVE JSON"
            />
            <div class="fss-import-actions">
              <input ref="uriFileRef" type="file" accept=".json,.txt" style="display:none" @change="onPickJsonFile" />
              <button type="button" class="fss-btn fss-btn--xs" @click="uriFileRef?.click()">
                <FssIcon name="file" size="xs" /><span>读取本地 JSON / TXT</span>
              </button>
              <button type="button" class="fss-btn fss-btn--xs" :disabled="!uriInput" @click="uriInput = ''">清空</button>
              <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" style="margin-left:auto;" @click="handleImportUri">
                <FssIcon name="download" size="xs" /><span>解析并导入节点</span>
              </button>
            </div>
          </div>
        </template>

        <!-- Sub-tab C: Local File Upload -->
        <template v-else>
          <div class="fss-import-box">
            <input ref="importFileRef" type="file" accept=".yaml,.yml,.txt" style="display:none" @change="acceptImportFile($event.target.files)" />
            <div
              class="fss-dropzone"
              :class="{ 'is-dragging': importDragging, 'is-selected': Boolean(importFile) }"
              @click="importFileRef?.click()"
              @dragover.prevent="importDragging = true"
              @dragleave.prevent="importDragging = false"
              @drop.prevent="onFileDrop"
            >
              <FssIcon name="upload" size="lg" />
              <strong v-if="importFile">{{ importFile.name }}（{{ formatRuleBytes(importFile.size) }}）</strong>
              <strong v-else>点击选择或拖拽本地节点文件到此处</strong>
              <span>.yaml / .yml / .txt · ≤ 4 MiB</span>
            </div>
            <div class="fss-import-actions">
              <HintLabel text="支持格式说明" hint-key="sub_file_import" />
              <button v-if="importFile" type="button" class="fss-btn fss-btn--xs" @click="importFile = null">清除选择</button>
              <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" style="margin-left:auto;" :disabled="!importFile || importBusy" @click="handleSubmitFile">
                <FssIcon name="upload" size="xs" /><span>{{ importBusy ? '上传中…' : '上传并导入' }}</span>
              </button>
            </div>
          </div>
        </template>

        <!-- Danger Maintenance Strip (hidden when no nodes exist) -->
        <div v-if="!noNodes" class="fss-danger-strip">
          <span class="fss-danger-lbl">批量清理：</span>
          <template v-if="pendingDangerAction !== null">
            <span class="fss-del-tip">
              {{ pendingDangerAction === 0 ? '确定删除路由器内全部节点吗（含手动节点，不可恢复）？' : '确定删除全部由订阅导入的节点吗（不可恢复）？' }}
            </span>
            <button type="button" class="fss-btn fss-btn--xs fss-btn--danger" @click="executeDangerDelete(pendingDangerAction)">确认删除</button>
            <button type="button" class="fss-btn fss-btn--xs" @click="pendingDangerAction = null">取消</button>
          </template>
          <template v-else>
            <button type="button" class="fss-btn fss-btn--xs fss-btn--danger" @click="pendingDangerAction = 1">
              <FssIcon name="trash" size="xs" /><span>删除全部订阅节点</span>
            </button>
            <button type="button" class="fss-btn fss-btn--xs fss-btn--danger" @click="pendingDangerAction = 0">
              <FssIcon name="trash" size="xs" /><span>删除全部节点</span>
            </button>
          </template>
        </div>
      </div>
    </section>

    <SubscriptionEditorModal
      :open="editorOpen"
      :profile="editingProfile"
      :existing-profiles="profiles"
      :saving="editorSaving"
      @close="editorOpen = false"
      @save="handleSaveProfile"
    />
  </div>
</template>

<style scoped>
.fss-upd-page {
  display: flex;
  flex-direction: column;
  gap: 10px;
  padding: 0;
  border: none;
  background: transparent;
}

.fss-inline-notice {
  padding: 8px 12px;
  border-radius: var(--fss-radius-sm);
  font-size: 12px;
  border: 1px solid var(--fss-border);
}
.fss-inline-notice.is-success { background: var(--fss-direct-soft); border-color: var(--fss-direct-border); color: var(--fss-direct-text); }
.fss-inline-notice.is-warn { background: var(--fss-warn-soft); border-color: var(--fss-warn-border); color: var(--fss-warn-text); }
.fss-inline-notice.is-error { background: var(--fss-block-soft); border-color: var(--fss-block-border); color: var(--fss-block-text); }
.fss-inline-notice.is-info { background: var(--fss-proxy-soft); border-color: var(--fss-proxy-border); color: var(--fss-proxy-text); }

/* Rules KV Rows */
.fss-rule-line-main {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
  font-size: 12.5px;
  color: var(--fss-text);
}
.fss-rule-line-main a {
  color: var(--fss-brand-text);
  text-decoration: none;
}
.fss-rule-line-main a:hover {
  text-decoration: underline;
}
.fss-rule-sep {
  color: var(--fss-text-3);
  opacity: 0.6;
}
.fss-rule-line-sub {
  font-size: 11.5px;
  color: var(--fss-text-3);
}
.fss-rule-line-sub strong {
  color: var(--fss-text-2);
  font-weight: 600;
}

/* Rule Schedule Controls (matches AddonsApp compact single-row schedule) */
.fss-sched-controls {
  gap: 6px;
}
.fss-sched-sel {
  width: auto;
  field-sizing: content;
  min-width: 64px;
  max-width: 100%;
  padding-right: 26px;
}
.fss-sched-custom {
  width: 120px;
  max-width: 100%;
}
.fss-sched-preview {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
  margin-top: 2px;
  font-size: 11.5px;
  color: var(--fss-text-3);
}
.fss-sched-preview.is-err { color: var(--fss-warn-text); }
.fss-sched-preview code {
  padding: 1px 6px;
  border-radius: 3px;
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
  color: var(--fss-brand-text);
}

/* Subscriptions Block */
.fss-sub-block {
  gap: 10px;
}
.fss-card-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 8px;
}
.fss-sub-tabs,
.fss-sub-ops {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
}
.fss-tab-btn {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  height: 28px;
  padding: 0 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-btn-bg);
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

.fss-sub-empty {
  padding: 24px 14px;
  text-align: center;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  border: 1px dashed var(--fss-border-strong);
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 7px;
  font-size: 12.5px;
  color: var(--fss-text-2);
}
.fss-sub-empty p { margin: 0; font-size: 11.5px; color: var(--fss-text-3); max-width: 460px; }

.fss-prof-list {
  display: flex;
  flex-direction: column;
  gap: 8px;
}
.fss-prof-card {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 10px;
  padding: 10px 12px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
}
.fss-prof-card.is-disabled { opacity: 0.6; }
.fss-prof-main {
  display: flex;
  flex-direction: column;
  gap: 4px;
  min-width: 0;
  flex: 1 1 280px;
}
.fss-prof-top {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px;
}
.fss-prof-dot {
  width: 7px;
  height: 7px;
  border-radius: 50%;
  flex: none;
}
.fss-prof-dot.is-ok { background: var(--fss-direct); }
.fss-prof-dot.is-err { background: var(--fss-block); }
.fss-prof-dot.is-off { background: var(--fss-text-3); }
.fss-prof-name { font-size: 13px; color: var(--fss-text); }
.fss-badge--airport-dns {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  background: var(--fss-proxy-soft);
  border: 1px solid var(--fss-proxy-border);
  color: var(--fss-proxy-text);
  font: inherit;
  font-size: 11px;
  font-weight: 500;
  cursor: pointer;
  transition: background 0.14s ease, border-color 0.14s ease, color 0.14s ease;
}
.fss-badge--airport-dns:hover {
  background: var(--fss-brand-soft);
  border-color: var(--fss-brand-border);
  color: var(--fss-brand-text);
}
.fss-prof-meta {
  display: flex;
  flex-wrap: wrap;
  gap: 4px 12px;
  font-size: 11.5px;
  color: var(--fss-text-3);
}
.fss-prof-err {
  font-size: 11.5px;
  color: var(--fss-block-text);
}
.fss-prof-actions {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px;
}
.fss-del-tip {
  font-size: 11.5px;
  color: var(--fss-block-text);
  font-weight: 500;
}

/* Restored 3.5.11 Subscription Promo Banner (full-container clickable, warm amber-to-crimson gradient) */
.fss-sub-promo {
  display: flex;
  align-items: center;
  justify-content: center;
  width: 100%;
  min-height: 50px;
  padding: 13px 12px;
  border-radius: var(--fss-radius);
  border: 1px solid rgba(217, 132, 24, 0.56);
  background: linear-gradient(
    90deg,
    rgba(168, 104, 16, 0.30) 0%,
    rgba(134, 66, 24, 0.28) 52%,
    rgba(128, 30, 34, 0.34) 100%
  );
  color: #ffd166;
  text-decoration: none;
  text-align: center;
  cursor: pointer;
  transition: border-color 0.16s ease, background 0.16s ease, box-shadow 0.16s ease, transform 0.12s ease;
}
.fss-sub-promo:hover {
  border-color: rgba(255, 184, 64, 0.84);
  background: linear-gradient(
    90deg,
    rgba(192, 120, 20, 0.40) 0%,
    rgba(154, 78, 28, 0.38) 52%,
    rgba(150, 36, 40, 0.44) 100%
  );
  box-shadow: 0 4px 16px rgba(217, 132, 24, 0.16);
}
.fss-sub-promo:active {
  transform: translateY(1px);
}
.fss-sub-empty .fss-sub-promo {
  margin-top: 8px;
}
.fss-sub-promo-txt {
  display: inline-block;
  font-size: 13px;
  font-weight: 700;
  line-height: 1.4;
  letter-spacing: 0.1px;
  color: #ffd166;
}
.fss-sub-promo-brand {
  color: #ff8c1a;
  font-size: 14px;
  font-weight: 800;
  letter-spacing: 0.15px;
}

.fss-import-box {
  display: flex;
  flex-direction: column;
  gap: 8px;
}
.fss-import-desc {
  font-size: 11.5px;
  color: var(--fss-text-2);
  line-height: 1.5;
}
.fss-import-desc code {
  padding: 0 4px;
  border-radius: 3px;
  background: var(--fss-surface-2);
  font-family: var(--fss-mono);
  font-size: 11px;
}
.fss-import-actions {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px;
}

.fss-dropzone {
  padding: 28px 16px;
  border-radius: var(--fss-radius-sm);
  border: 1.5px dashed var(--fss-border-strong);
  background: var(--fss-surface-2);
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 6px;
  text-align: center;
  cursor: pointer;
  color: var(--fss-text-2);
  transition: border-color 0.15s ease, background 0.15s ease;
}
.fss-dropzone:hover,
.fss-dropzone.is-dragging {
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
}
.fss-dropzone.is-selected {
  border-color: var(--fss-direct-border);
  background: var(--fss-direct-soft);
  color: var(--fss-direct-text);
}
.fss-dropzone span { font-size: 11.5px; color: var(--fss-text-3); }

.fss-danger-strip {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 8px;
  padding-top: 10px;
  border-top: 1px solid var(--fss-border);
}
.fss-danger-lbl { font-size: 12px; color: var(--fss-text-3); }

.fss-rule-dl-chip {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  height: 28px;
  padding: 0 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px dashed var(--fss-border-strong);
  background: transparent;
  color: var(--fss-text-3);
  font-size: 11.5px;
  cursor: pointer;
  transition: color 0.15s ease, border-color 0.15s ease, background 0.15s ease;
}
.fss-rule-dl-chip:hover {
  color: var(--fss-brand-text);
  border-color: var(--fss-brand-border);
  background: var(--fss-brand-soft);
}
</style>
