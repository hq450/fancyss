<script setup>
import { computed, provide, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import HintLabel from './HintLabel.vue';
import { uiState, fssUi } from '../runtime/ui-state.js';
import {
  shellState,
  check_plugin_update,
  save_update_settings,
  update_ss,
} from '../runtime/host.js';
import {
  UPDATE_CHANNEL_OPTIONS,
  formatDownloadChannelSummary,
  formatUpdateMirrorLabel,
} from '../runtime/utils.js';
import { formatRuleBytes } from '../shunt/pages-utils.js';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';
import { useShuntStore } from '../shared/useShuntStore.js';

const props = defineProps({
  skin: { type: String, default: 'ASUSWRT' },
  bridge: { type: Object, default: null },
});

const store = useShuntStore(props.bridge, false);
provide('fssSkin', computed(() => props.skin || store.skin.value));
provide('fssOpenHint', store.openHintModal);

const modalRef = ref(null);
const channelSaving = ref(false);
const channelSaved = ref(false);
let savedTimer = null;

const open = computed(() => uiState.pluginUpdate.open);
const checking = computed(() => shellState.updateCheck.loading);
const checkData = computed(() => shellState.updateCheck.data);
const checkOk = computed(() => Boolean(shellState.updateCheck.ok && checkData.value));
const checkError = computed(() => shellState.updateCheck.error || '');

const localInfo = computed(() => {
  const l = checkData.value?.local || {};
  return {
    version: l.version || shellState.pkg.versionLocal || '3.7.1',
    arch: l.arch || shellState.pkg.arch || 'unknown',
    edition: l.edition || shellState.pkg.type || 'full',
    jffsAvailKb: Number(l.jffs_avail_kb || 0),
    socksReady: l.socks_ready != null ? Boolean(l.socks_ready) : shellState.enabled,
  };
});

const stableEntry = computed(() => {
  const s = checkData.value?.stable;
  return s && typeof s === 'object' && s.version ? s : null;
});

const preEntry = computed(() => {
  const p = checkData.value?.prerelease;
  if (!p || typeof p !== 'object' || !p.version) return null;
  if (p.newer_than_stable || p.is_newer || p.version === localInfo.value.version) return p;
  return null;
});

const anyUpgradable = computed(() =>
  Boolean((stableEntry.value?.is_newer && stableEntry.value?.has_pkg) || (preEntry.value?.is_newer && preEntry.value?.has_pkg))
);

const jffsAvailText = computed(() => {
  const kb = localInfo.value.jffsAvailKb;
  if (!kb || kb <= 0) return '';
  return kb >= 1024 ? `${(kb / 1024).toFixed(1)} MB` : `${kb} KB`;
});

const jffsLowWarning = computed(() => {
  const kb = localInfo.value.jffsAvailKb;
  return kb > 0 && kb < 4096;
});

const channelSummary = computed(() => formatDownloadChannelSummary(shellState.updateSettings));

const fetchSourceText = computed(() => {
  const src = checkData.value?.source;
  if (!src || !src.mirror) return '';
  const m = formatUpdateMirrorLabel(src.mirror, shellState.updateSettings.customMirror);
  const via = src.via === 'proxy' ? '代理' : '直连';
  return `${m} · ${via}${src.cached ? '（缓存）' : ''}`;
});

function formatPubDate(raw) {
  const s = String(raw || '').trim();
  if (!s) return '';
  return s.replace('T', ' ').replace(/Z$/, ' UTC').slice(0, 16);
}

function formatPkgSize(bytes) {
  const n = Number(bytes || 0);
  if (!Number.isFinite(n) || n <= 0) return '';
  return formatRuleBytes(n);
}

function releaseUrl(tag) {
  return `https://github.com/hq450/fancyss/releases/tag/${encodeURIComponent(String(tag || ''))}`;
}

useModalA11y(() => open.value && !uiState.downloadSource.open, modalRef, handleClose);

const { modalStyle } = usePluginModalPosition(() => open.value, modalRef, {
  fallbackWidth: 660,
  matchViewportWidth: false,
  verticalAnchor: 'center',
  maxHeightRatio: 0.88,
  watchSources: [
    () => checking.value,
    () => checkOk.value,
    () => Boolean(stableEntry.value),
    () => Boolean(preEntry.value),
    () => checkError.value,
  ],
});

watch(open, (val) => {
  if (!val) return;
  if (!shellState.updateCheck.checked || !shellState.updateCheck.ok) {
    check_plugin_update(true);
  }
});

async function handleRecheck() {
  if (checking.value) return;
  await check_plugin_update(true);
}

async function handleChannelChange(e) {
  const val = e?.target?.value === 'all' ? 'all' : 'stable';
  if (channelSaving.value) return;
  channelSaving.value = true;
  channelSaved.value = false;
  try {
    const res = await save_update_settings({ channel: val });
    if (!res?.ok) {
      fssUi.msg(res?.message || '保存提醒设置失败', { tone: 'danger' });
      return;
    }
    channelSaved.value = true;
    if (savedTimer) clearTimeout(savedTimer);
    savedTimer = setTimeout(() => { channelSaved.value = false; }, 2200);
  } finally {
    channelSaving.value = false;
  }
}

function handleOpenDownloadSource() {
  fssUi.openDownloadSource({
    onSaved: () => {
      if (uiState.pluginUpdate.open) {
        check_plugin_update(true);
      }
    },
  });
}

function handleStartUpgrade(channel) {
  fssUi.closePluginUpdate();
  update_ss(channel);
}

function handleClose() {
  fssUi.closePluginUpdate();
}
</script>

<template>
  <Teleport to="body">
    <div v-if="open" class="fss-modal-portal" :data-fss-skin="skin">
      <div class="fss-pu-mask" @click.self="handleClose">
        <div
          ref="modalRef"
          class="fss-modal fss-pu-modal"
          :style="modalStyle"
          role="dialog"
          aria-modal="true"
          aria-label="检查插件更新"
          tabindex="-1"
        >
          <header class="fss-modal-head">
            <div class="fss-head-row">
              <FssIcon name="download" size="md" />
              <strong>检查插件更新</strong>
              <span class="fss-badge fss-badge--muted">GitHub Releases</span>
            </div>
            <div class="fss-pu-head-acts">
              <button
                type="button"
                class="fss-btn fss-btn--xs"
                :disabled="checking"
                title="强制向远端重新检测最新版本"
                @click="handleRecheck"
              >
                <FssIcon name="refresh" size="xs" :class="{ 'fss-spin': checking }" />
                <span>{{ checking ? '检测中…' : '重新检测' }}</span>
              </button>
              <button type="button" class="fss-icon-btn" aria-label="关闭" @click="handleClose">
                <FssIcon name="x" size="sm" />
              </button>
            </div>
          </header>

          <div class="fss-pu-body">
            <!-- Current installed environment summary -->
            <div class="fss-pu-env">
              <div class="fss-pu-env-left">
                <span class="fss-pu-env-ver">当前版本 <b>v{{ localInfo.version }}</b></span>
                <span class="fss-pu-sep">·</span>
                <span class="fss-mono">{{ localInfo.arch }} / {{ localInfo.edition }}</span>
                <template v-if="jffsAvailText">
                  <span class="fss-pu-sep">·</span>
                  <span>/jffs 可用 <b>{{ jffsAvailText }}</b></span>
                </template>
              </div>
              <span v-if="fetchSourceText && !checking" class="fss-pu-src" title="本次版本索引来源">
                {{ fetchSourceText }}
              </span>
            </div>

            <!-- Checking / Error / Release cards -->
            <div class="fss-pu-cards">
              <div v-if="checking && !checkData" class="fss-pu-state">
                <FssIcon name="refresh" size="sm" class="fss-spin" />
                <span>正在从 GitHub Releases 检测最新版本…</span>
              </div>

              <div v-else-if="!checkOk" class="fss-pu-err">
                <div class="fss-pu-err-row">
                  <FssIcon name="warn" size="sm" />
                  <span>{{ checkError || '无法获取版本信息，请检查网络或切换加速源。' }}</span>
                </div>
                <div class="fss-pu-err-acts">
                  <button type="button" class="fss-btn fss-btn--xs" :disabled="checking" @click="handleRecheck">重试检测</button>
                  <button type="button" class="fss-btn fss-btn--xs" @click="handleOpenDownloadSource">修改加速源</button>
                </div>
              </div>

              <template v-else>
                <div v-if="jffsLowWarning" class="fss-pu-warn">
                  <FssIcon name="warn" size="xs" />
                  <span>当前 /jffs 可用空间较低（{{ jffsAvailText }}），更新前建议先检查存储余量；安装程序会在写入前做增量空间核验并保护现有文件。</span>
                </div>

                <!-- Stable Release Card -->
                <div v-if="stableEntry" class="fss-pu-card" :class="{ 'is-upgradable': stableEntry.is_newer && stableEntry.has_pkg }">
                  <div class="fss-pu-card-top">
                    <div class="fss-pu-card-title">
                      <span class="fss-pu-ch-tag is-stable">正式版</span>
                      <strong>v{{ stableEntry.version }}</strong>
                      <span v-if="stableEntry.is_newer" class="fss-badge fss-badge--direct">可更新</span>
                      <span v-else-if="stableEntry.cmp === 0" class="fss-badge fss-badge--muted">当前版本</span>
                      <span v-else class="fss-badge fss-badge--muted">早于当前版本</span>
                    </div>
                    <div class="fss-pu-card-meta">
                      <span v-if="formatPkgSize(stableEntry.size)">{{ formatPkgSize(stableEntry.size) }}</span>
                      <span v-if="formatPubDate(stableEntry.published_at)">{{ formatPubDate(stableEntry.published_at) }}</span>
                      <a :href="releaseUrl(stableEntry.tag)" target="_blank" rel="noopener noreferrer" class="fss-pu-link">
                        Release ↗
                      </a>
                    </div>
                  </div>
                  <ul v-if="stableEntry.notes?.length" class="fss-pu-notes">
                    <li v-for="(line, i) in stableEntry.notes.slice(0, 5)" :key="i">{{ line }}</li>
                  </ul>
                  <div class="fss-pu-card-foot">
                    <span class="fss-pu-foot-hint">
                      <template v-if="stableEntry.is_newer && !stableEntry.has_pkg">
                        该版本暂未包含当前包型（{{ localInfo.arch }}_{{ localInfo.edition }}）的离线包
                      </template>
                      <template v-else-if="stableEntry.is_newer">
                        下载后自动核验 SHA-256 签名并执行增量原子更新
                      </template>
                      <template v-else-if="stableEntry.cmp === 0">
                        当前已是最新正式版
                      </template>
                      <template v-else>
                        当前版本高于此正式版（在线更新不支持降级）
                      </template>
                    </span>
                    <button
                      v-if="stableEntry.is_newer && stableEntry.has_pkg"
                      type="button"
                      class="fss-btn fss-btn--primary fss-btn--sm"
                      @click="handleStartUpgrade('stable')"
                    >
                      <FssIcon name="download" size="xs" />
                      <span>更新到 v{{ stableEntry.version }}</span>
                    </button>
                  </div>
                </div>

                <!-- Pre-release Card (always visible inside modal when present & relevant, even if alert is stable-only) -->
                <div v-if="preEntry" class="fss-pu-card is-pre" :class="{ 'is-upgradable': preEntry.is_newer && preEntry.has_pkg }">
                  <div class="fss-pu-card-top">
                    <div class="fss-pu-card-title">
                      <span class="fss-pu-ch-tag is-pre">Pre-release 测试版</span>
                      <strong>v{{ preEntry.version }}</strong>
                      <span v-if="preEntry.is_newer" class="fss-badge fss-badge--warn">可尝鲜更新</span>
                      <span v-else-if="preEntry.cmp === 0" class="fss-badge fss-badge--muted">当前测试版</span>
                    </div>
                    <div class="fss-pu-card-meta">
                      <span v-if="formatPkgSize(preEntry.size)">{{ formatPkgSize(preEntry.size) }}</span>
                      <span v-if="formatPubDate(preEntry.published_at)">{{ formatPubDate(preEntry.published_at) }}</span>
                      <a :href="releaseUrl(preEntry.tag)" target="_blank" rel="noopener noreferrer" class="fss-pu-link">
                        Release ↗
                      </a>
                    </div>
                  </div>
                  <ul v-if="preEntry.notes?.length" class="fss-pu-notes">
                    <li v-for="(line, i) in preEntry.notes.slice(0, 5)" :key="i">{{ line }}</li>
                  </ul>
                  <div class="fss-pu-card-foot">
                    <span class="fss-pu-foot-hint">
                      <template v-if="preEntry.is_newer && !preEntry.has_pkg">
                        该测试版暂未包含当前包型（{{ localInfo.arch }}_{{ localInfo.edition }}）
                      </template>
                      <template v-else-if="preEntry.is_newer && shellState.updateSettings.channel === 'stable'">
                        已设为「仅提醒正式版」，顶栏不打扰；如需体验可在此手动更新
                      </template>
                      <template v-else-if="preEntry.is_newer">
                        预发布测试版适合尝鲜与反馈问题，下载后同样校验 SHA-256
                      </template>
                      <template v-else>
                        当前已安装此预发布测试版
                      </template>
                    </span>
                    <button
                      v-if="preEntry.is_newer && preEntry.has_pkg"
                      type="button"
                      class="fss-btn fss-btn--sm"
                      :class="{ 'fss-btn--primary': !stableEntry?.is_newer }"
                      @click="handleStartUpgrade('prerelease')"
                    >
                      <FssIcon name="download" size="xs" />
                      <span>更新到测试版 v{{ preEntry.version }}</span>
                    </button>
                  </div>
                </div>

                <div v-if="!anyUpgradable && (stableEntry || preEntry)" class="fss-pu-latest-banner">
                  <FssIcon name="check" size="xs" />
                  <span>当前插件已是最新版本，无需更新。</span>
                </div>
              </template>
            </div>

            <!-- Settings & Read-Only Download Channel Strip -->
            <div class="fss-pu-settings">
              <div class="fss-kv-row">
                <div class="fss-kv-key">
                  <HintLabel text="更新提醒范围" hint-key="update_channel_hint" />
                </div>
                <div class="fss-kv-val fss-pu-inline-val">
                  <select
                    :value="shellState.updateSettings.channel"
                    class="fss-select fss-pu-chan-sel"
                    :disabled="channelSaving"
                    aria-label="更新提醒范围"
                    @change="handleChannelChange"
                  >
                    <option v-for="opt in UPDATE_CHANNEL_OPTIONS" :key="opt.value" :value="opt.value">
                      {{ opt.label }}
                    </option>
                  </select>
                  <span v-if="channelSaved" class="fss-badge fss-badge--direct">已保存</span>
                </div>
              </div>

              <div class="fss-kv-row">
                <div class="fss-kv-key">GitHub 下载通道</div>
                <div class="fss-kv-val fss-pu-channel-bar">
                  <div class="fss-pu-channel-info">
                    <span class="fss-pu-channel-txt">{{ channelSummary }}</span>
                    <span v-if="shellState.updateSettings.proxy && !localInfo.socksReady" class="fss-badge fss-badge--muted">
                      代理未就绪 · 将自动直连
                    </span>
                  </div>
                  <button type="button" class="fss-btn fss-btn--xs" @click="handleOpenDownloadSource">
                    去修改 →
                  </button>
                </div>
              </div>
            </div>
          </div>

          <footer class="fss-modal-foot">
            <div class="fss-pu-foot-left">
              <HintLabel text="如何降级到历史版本？" hint-key="update_downgrade" />
              <span class="fss-pu-sep">·</span>
              <a
                href="https://github.com/hq450/fancyss/releases"
                target="_blank"
                rel="noopener noreferrer"
                class="fss-pu-link"
              >全部 Releases ↗</a>
            </div>
            <button type="button" class="fss-btn fss-btn--sm" @click="handleClose">关闭</button>
          </footer>
        </div>
      </div>
    </div>
  </Teleport>
</template>

<style scoped>
.fss-pu-mask {
  position: fixed;
  inset: 0;
  z-index: 9560;
  background: var(--fss-mask);
  backdrop-filter: blur(5px);
  -webkit-backdrop-filter: blur(5px);
}

.fss-pu-modal {
  position: fixed;
  width: min(660px, calc(100vw - 24px));
  max-height: 88vh;
  display: flex;
  flex-direction: column;
  overflow: hidden;
  outline: none;
}

.fss-modal-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 11px 16px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  flex: none;
}

.fss-head-row {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  font-size: 14px;
  color: var(--fss-text);
}

.fss-pu-head-acts {
  display: inline-flex;
  align-items: center;
  gap: 8px;
}

.fss-pu-body {
  overflow-y: auto;
  display: flex;
  flex-direction: column;
}

.fss-pu-env {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 6px 12px;
  padding: 9px 16px;
  font-size: 12px;
  color: var(--fss-text-2);
  border-bottom: 1px solid var(--fss-border);
  background: color-mix(in srgb, var(--fss-surface-2) 60%, transparent);
}

.fss-pu-env-left {
  display: inline-flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px;
}

.fss-pu-env-ver b {
  color: var(--fss-text);
}

.fss-pu-sep {
  opacity: 0.45;
}

.fss-pu-src {
  font-size: 11px;
  color: var(--fss-text-3);
}

.fss-pu-cards {
  display: flex;
  flex-direction: column;
  gap: 10px;
  padding: 12px 16px;
}

.fss-pu-state {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 8px;
  padding: 22px 12px;
  font-size: 12.5px;
  color: var(--fss-text-2);
}

.fss-pu-err {
  display: flex;
  flex-direction: column;
  gap: 10px;
  padding: 12px 14px;
  border-radius: 7px;
  border: 1px solid color-mix(in srgb, var(--fss-danger) 40%, var(--fss-border));
  background: color-mix(in srgb, var(--fss-danger) 9%, var(--fss-surface-2));
  color: var(--fss-danger);
  font-size: 12.5px;
}

.fss-pu-err-row {
  display: flex;
  align-items: flex-start;
  gap: 8px;
  line-height: 1.5;
}

.fss-pu-err-acts {
  display: flex;
  gap: 8px;
}

.fss-pu-warn {
  display: flex;
  align-items: flex-start;
  gap: 7px;
  padding: 8px 11px;
  border-radius: 6px;
  border: 1px solid color-mix(in srgb, var(--fss-warn) 42%, var(--fss-border));
  background: color-mix(in srgb, var(--fss-warn) 10%, var(--fss-surface-2));
  color: var(--fss-warn);
  font-size: 12px;
  line-height: 1.5;
}

.fss-pu-card {
  display: flex;
  flex-direction: column;
  gap: 8px;
  padding: 11px 13px;
  border-radius: 8px;
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}

.fss-pu-card.is-upgradable {
  border-color: color-mix(in srgb, var(--fss-brand) 48%, var(--fss-border));
  background: color-mix(in srgb, var(--fss-brand) 6%, var(--fss-surface-2));
}

.fss-pu-card.is-pre.is-upgradable {
  border-color: color-mix(in srgb, var(--fss-warn) 48%, var(--fss-border));
  background: color-mix(in srgb, var(--fss-warn) 6%, var(--fss-surface-2));
}

.fss-pu-card-top {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 6px 10px;
}

.fss-pu-card-title {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  font-size: 13.5px;
  color: var(--fss-text);
}

.fss-pu-ch-tag {
  display: inline-flex;
  align-items: center;
  padding: 1px 7px;
  border-radius: 999px;
  font-size: 11px;
  font-weight: 600;
}

.fss-pu-ch-tag.is-stable {
  color: var(--fss-direct);
  background: color-mix(in srgb, var(--fss-direct) 14%, transparent);
  border: 1px solid color-mix(in srgb, var(--fss-direct) 35%, transparent);
}

.fss-pu-ch-tag.is-pre {
  color: var(--fss-warn);
  background: color-mix(in srgb, var(--fss-warn) 14%, transparent);
  border: 1px solid color-mix(in srgb, var(--fss-warn) 38%, transparent);
}

.fss-pu-card-meta {
  display: inline-flex;
  align-items: center;
  gap: 10px;
  font-size: 11.5px;
  color: var(--fss-text-3);
}

.fss-pu-link {
  color: var(--fss-brand-text);
  text-decoration: none;
}

.fss-pu-link:hover {
  text-decoration: underline;
}

.fss-pu-notes {
  margin: 0;
  padding-left: 17px;
  display: flex;
  flex-direction: column;
  gap: 3px;
  font-size: 12px;
  line-height: 1.5;
  color: var(--fss-text-2);
}

.fss-pu-card-foot {
  display: flex;
  align-items: center;
  justify-content: space-between;
  flex-wrap: wrap;
  gap: 8px;
  padding-top: 4px;
  border-top: 1px dashed var(--fss-border);
}

.fss-pu-foot-hint {
  font-size: 11.5px;
  color: var(--fss-text-3);
}

.fss-pu-latest-banner {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 7px 11px;
  border-radius: 6px;
  font-size: 12px;
  color: var(--fss-direct);
  background: color-mix(in srgb, var(--fss-direct) 9%, var(--fss-surface-2));
  border: 1px solid color-mix(in srgb, var(--fss-direct) 28%, var(--fss-border));
}

.fss-pu-settings {
  border-top: 1px solid var(--fss-border);
}

.fss-pu-inline-val {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}

.fss-pu-chan-sel {
  min-width: 240px;
  max-width: 100%;
}

.fss-pu-channel-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  flex-wrap: wrap;
  width: 100%;
}

.fss-pu-channel-info {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}

.fss-pu-channel-txt {
  font-size: 12.5px;
  color: var(--fss-text-2);
}

.fss-modal-foot {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 10px 16px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  flex: none;
}

.fss-pu-foot-left {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  font-size: 12px;
  color: var(--fss-text-3);
}

.fss-spin {
  animation: fss-pu-spin 0.9s linear infinite;
}

@keyframes fss-pu-spin {
  from { transform: rotate(0deg); }
  to { transform: rotate(360deg); }
}
</style>
