<script setup>
import { computed, provide, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';
import { useShuntStore } from '../shared/useShuntStore.js';
import {
  RULE_IP_LABELS,
  RULE_IP_ORDER,
  RULE_SITE_DIRECT_ORDER,
  RULE_SITE_GROUP_ORDER,
  RULE_SITE_INTERNAL_ORDER,
  RULE_SITE_LABELS,
  formatRuleBytes,
  formatRuleNum,
  getRuleCategoryGroup,
} from '../shunt/pages-utils.js';

const props = defineProps({
  bridge: { type: Object, default: null },
  productionGuard: { type: Boolean, default: false },
});

const store = useShuntStore(props.bridge, props.productionGuard);
const { skin, rulesDetailModalState, closeRulesDetailModal } = store;
provide('fssSkin', skin);

const modalRef = ref(null);
const isOpen = computed(() => Boolean(rulesDetailModalState.value?.open));
const pagesHost = computed(() => props.bridge?.pagesHost || null);

useModalA11y(() => isOpen.value, modalRef, () => closeRulesDetailModal());

const activeTab = ref('site'); // 'site' | 'ip'
const { modalStyle } = usePluginModalPosition(() => isOpen.value, modalRef, {
  fallbackWidth: 740,
  matchViewportWidth: true,
  verticalAnchor: 'top',
  topOffset: 20,
  maxTopRatio: 0.10,
  maxHeightRatio: 0.86,
  fixedHeight: 600,
  watchSources: [activeTab],
});
const keyword = ref('');
const summary = ref(null);
const loading = ref(false);

watch(
  () => [isOpen.value, rulesDetailModalState.value?.initialTab, rulesDetailModalState.value?.summary],
  async ([open, initTab, passedSummary]) => {
    if (!open) return;
    activeTab.value = initTab === 'ip' ? 'ip' : 'site';
    keyword.value = '';
    if (passedSummary && passedSummary.site && passedSummary.ip) {
      summary.value = passedSummary;
      return;
    }
    const snap = pagesHost.value?.getUpdateSnapshot?.();
    if (snap?.ruleSummary?.site && snap?.ruleSummary?.ip) {
      summary.value = snap.ruleSummary;
      return;
    }
    if (pagesHost.value?.refreshRuleSummary) {
      loading.value = true;
      try {
        summary.value = await pagesHost.value.refreshRuleSummary();
      } catch { /* ignore */ } finally {
        loading.value = false;
      }
    }
  },
  { immediate: true }
);

const siteCount = computed(() => Object.keys(summary.value?.site || {}).length);
const ipCount = computed(() => Object.keys(summary.value?.ip || {}).length);

const currentDatInfo = computed(() => {
  const dat = summary.value?.dat || {};
  return activeTab.value === 'ip' ? (dat['geoip.dat'] || {}) : (dat['geosite.dat'] || {});
});

const siteGroups = computed(() => {
  const siteMap = summary.value?.site || {};
  const q = keyword.value.trim().toLowerCase();
  const buckets = {};
  for (const k of Object.keys(siteMap)) {
    const label = RULE_SITE_LABELS[k] || '';
    if (q && !k.toLowerCase().includes(q) && !label.toLowerCase().includes(q)) continue;
    const g = getRuleCategoryGroup(k);
    if (!buckets[g]) buckets[g] = [];
    buckets[g].push({
      id: k,
      label,
      total: siteMap[k]?.total ?? 0,
      url: `https://github.com/hq450/fancyss/blob/3.0/rules_ng2/site/${encodeURIComponent(k)}.txt`,
    });
  }
  const out = [];
  for (const gName of RULE_SITE_GROUP_ORDER) {
    const list = buckets[gName];
    if (!list?.length) continue;
    list.sort((a, b) => {
      if (gName === '系统内部规则') {
        const ia = RULE_SITE_INTERNAL_ORDER.indexOf(a.id);
        const ib = RULE_SITE_INTERNAL_ORDER.indexOf(b.id);
        return (ia === -1 ? 999 : ia) - (ib === -1 ? 999 : ib);
      }
      if (gName === '直连推荐') {
        const ba = RULE_SITE_DIRECT_ORDER.indexOf(a.id);
        const bb = RULE_SITE_DIRECT_ORDER.indexOf(b.id);
        return (ba === -1 ? 999 : ba) - (bb === -1 ? 999 : bb);
      }
      return a.id.localeCompare(b.id);
    });
    out.push({
      name: gName,
      subtitle: gName === '系统内部规则' ? '供插件全局策略内部使用' : '',
      items: list,
    });
  }
  return out;
});

const ipRows = computed(() => {
  const ipMap = summary.value?.ip || {};
  const keys = Object.keys(ipMap);
  const seen = new Set();
  const ordered = [];
  for (const k of RULE_IP_ORDER) {
    if (ipMap[k]) { ordered.push(k); seen.add(k); }
  }
  for (const k of keys.filter((x) => !seen.has(x)).sort()) ordered.push(k);
  return ordered.map((k) => {
    const it = ipMap[k] || {};
    return {
      id: k,
      label: RULE_IP_LABELS[k] || '-',
      ipv4: it.ipv4 || 0,
      ipv6: it.ipv6 || 0,
      total: it.total || 0,
      ipv4Ips: it.ipv4_ips || 0,
      url: `https://github.com/hq450/fancyss/blob/3.0/rules_ng2/ip/${encodeURIComponent(k)}.txt`,
    };
  });
});
</script>

<template>
  <Teleport to="body">
    <div v-if="isOpen" class="fss-modal-portal" :data-fss-skin="skin">
      <div class="fss-modal-mask" @click.self="closeRulesDetailModal">
        <div
          ref="modalRef"
          class="fss-modal fss-rd-modal"
          :style="modalStyle"
          role="dialog"
          aria-modal="true"
          aria-label="规则库分类明细"
          tabindex="-1"
        >
          <header class="fss-modal-head">
            <div class="fss-head-row">
              <FssIcon name="file" size="md" />
              <strong>规则库分类明细（rules_ng2）</strong>
              <span v-if="summary?.date" class="fss-badge fss-badge--proxy">{{ summary.date }}</span>
            </div>
            <button type="button" class="fss-icon-btn" aria-label="关闭" @click="closeRulesDetailModal">
              <FssIcon name="x" size="sm" />
            </button>
          </header>

          <div class="fss-rd-bar">
            <div class="fss-rd-tabs" role="tablist">
              <button type="button" class="fss-tab-btn" :class="{ 'is-active': activeTab === 'site' }" role="tab" @click="activeTab = 'site'">
                geosite.dat（{{ siteCount }} 分类）
              </button>
              <button type="button" class="fss-tab-btn" :class="{ 'is-active': activeTab === 'ip' }" role="tab" @click="activeTab = 'ip'">
                geoip.dat（{{ ipCount }} 分类）
              </button>
            </div>
            <div class="fss-rd-meta">
              <span v-if="currentDatInfo.size">大小：{{ formatRuleBytes(currentDatInfo.size) }}</span>
              <span v-if="currentDatInfo.md5" class="fss-mono" :title="`MD5: ${currentDatInfo.md5}`">MD5：{{ String(currentDatInfo.md5).slice(0, 8) }}</span>
              <a
                :href="`https://github.com/hq450/fancyss/tree/3.0/rules_ng2/${activeTab === 'ip' ? 'ip' : 'site'}`"
                target="_blank"
                rel="noopener"
                class="fss-rd-ext"
              >
                <span>rules_ng2 源码</span>
                <FssIcon name="external-link" size="xs" />
              </a>
            </div>
          </div>

          <div v-if="activeTab === 'site'" class="fss-rd-search-bar">
            <input
              v-model="keyword"
              type="text"
              class="fss-input fss-rd-search"
              placeholder="筛选分类名或中文说明，如 ai / google / cn…"
              autocomplete="off"
              data-1p-ignore="true"
              data-lpignore="true"
            />
            <span class="fss-rd-tip">点击分类名可在 GitHub 查看原始规则</span>
          </div>

          <div class="fss-rd-body">
            <div v-if="loading" class="fss-rd-empty">正在读取规则库明细…</div>
            <template v-else-if="activeTab === 'site'">
              <div v-if="!siteGroups.length" class="fss-rd-empty">未找到匹配的域名规则分类</div>
              <div v-for="grp in siteGroups" :key="grp.name" class="fss-rd-section">
                <div class="fss-rd-sec-title">
                  <strong>{{ grp.name }}</strong>
                  <span class="fss-badge fss-badge--muted">{{ grp.items.length }}</span>
                  <span v-if="grp.subtitle" class="fss-rd-sec-sub">{{ grp.subtitle }}</span>
                </div>
                <div class="fss-rd-grid">
                  <div v-for="it in grp.items" :key="it.id" class="fss-rd-item">
                    <div class="fss-rd-item-left">
                      <a :href="it.url" target="_blank" rel="noopener" class="fss-rd-cat fss-mono">{{ it.id }}</a>
                      <span v-if="it.label" class="fss-rd-desc" :title="it.label">{{ it.label }}</span>
                    </div>
                    <span class="fss-rd-cnt fss-mono">{{ formatRuleNum(it.total) }} 条</span>
                  </div>
                </div>
              </div>
            </template>

            <template v-else>
              <div v-if="!ipRows.length" class="fss-rd-empty">暂无 IP 规则分类数据</div>
              <table v-else class="fss-rd-table">
                <thead>
                  <tr>
                    <th>分类</th>
                    <th>说明</th>
                    <th class="is-num">IPv4 段</th>
                    <th class="is-num">IPv6 段</th>
                    <th class="is-num">合计</th>
                  </tr>
                </thead>
                <tbody>
                  <tr v-for="row in ipRows" :key="row.id">
                    <td><a :href="row.url" target="_blank" rel="noopener" class="fss-rd-cat fss-mono">{{ row.id }}</a></td>
                    <td>
                      <div>{{ row.label }}</div>
                      <div v-if="row.ipv4Ips" class="fss-rd-subnote">
                        约 {{ (row.ipv4Ips / 100000000).toFixed(2) }} 亿（{{ formatRuleNum(row.ipv4Ips) }} 个 IP）
                      </div>
                    </td>
                    <td class="is-num fss-mono">{{ formatRuleNum(row.ipv4) }}</td>
                    <td class="is-num fss-mono">{{ formatRuleNum(row.ipv6) }}</td>
                    <td class="is-num fss-mono">{{ formatRuleNum(row.total) }}</td>
                  </tr>
                </tbody>
              </table>
            </template>
          </div>

          <footer class="fss-modal-foot">
            <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="closeRulesDetailModal">关闭</button>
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
.fss-rd-modal {
  position: fixed;
  left: 50%;
  top: 24px;
  transform: translateX(-50%);
  width: min(740px, calc(100vw - 24px));
  max-height: min(86vh, 660px);
  display: flex;
  flex-direction: column;
  overflow: hidden;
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
.fss-rd-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 8px;
  padding: 8px 14px;
  background: var(--fss-surface);
  border-bottom: 1px solid var(--fss-border);
}
.fss-rd-tabs { display: flex; gap: 6px; }
.fss-tab-btn {
  height: 27px;
  padding: 0 11px;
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
.fss-rd-meta {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 10px;
  font-size: 11.5px;
  color: var(--fss-text-3);
}
.fss-rd-ext {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  color: var(--fss-brand-text);
  text-decoration: none;
}
.fss-rd-ext:hover { text-decoration: underline; }
.fss-rd-search-bar {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 8px;
  padding: 8px 14px;
  border-bottom: 1px solid var(--fss-border);
}
.fss-rd-search { flex: 1 1 220px; height: 28px; }
.fss-rd-tip { font-size: 11.5px; color: var(--fss-text-3); }

.fss-rd-body {
  flex: 1 1 auto;
  min-height: 0;
  overflow-y: auto;
  padding: 12px 14px;
  display: flex;
  flex-direction: column;
  gap: 12px;
}
.fss-rd-empty {
  padding: 28px 12px;
  text-align: center;
  color: var(--fss-text-3);
  font-size: 12.5px;
}
.fss-rd-section { display: flex; flex-direction: column; gap: 7px; }
.fss-rd-sec-title {
  display: flex;
  align-items: center;
  gap: 7px;
  font-size: 12.5px;
  color: var(--fss-text);
}
.fss-rd-sec-sub { font-size: 11px; color: var(--fss-text-3); }
.fss-rd-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 6px;
}
@media (max-width: 600px) {
  .fss-rd-grid { grid-template-columns: 1fr; }
}
.fss-rd-item {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 6px 10px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface);
  border: 1px solid var(--fss-border);
}
.fss-rd-item-left {
  display: flex;
  flex-direction: column;
  min-width: 0;
}
.fss-rd-cat {
  font-size: 12px;
  font-weight: 600;
  color: var(--fss-brand-text);
  text-decoration: none;
}
.fss-rd-cat:hover { text-decoration: underline; }
.fss-rd-desc {
  font-size: 11px;
  color: var(--fss-text-3);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.fss-rd-cnt {
  font-size: 11.5px;
  color: var(--fss-text-2);
  white-space: nowrap;
}

.fss-rd-table {
  width: 100%;
  border-collapse: collapse;
  font-size: 12px;
}
.fss-rd-table th {
  text-align: left;
  padding: 7px 8px;
  border-bottom: 1px solid var(--fss-border-strong);
  color: var(--fss-text-2);
}
.fss-rd-table td {
  padding: 7px 8px;
  border-bottom: 1px solid var(--fss-border);
}
.fss-rd-table .is-num { text-align: right; white-space: nowrap; }
.fss-rd-subnote { font-size: 11px; color: var(--fss-text-3); margin-top: 2px; }

.fss-modal-foot {
  display: flex;
  justify-content: flex-end;
  padding: 10px 14px;
  border-top: 1px solid var(--fss-border);
}
</style>
