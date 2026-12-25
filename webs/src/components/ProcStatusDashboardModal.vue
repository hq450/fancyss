<script setup>
import { ref, computed } from 'vue';
import FssIcon from './FssIcon.vue';
import { uiState, fssUi } from '../runtime/ui-state.js';
import { shellState, close_proc_status, get_proc_status } from '../runtime/host.js';
import {
  buildProcStatusHtmlReport,
  fallback_copy_text,
  parseProcStatusOutput,
  sanitizeProcStatusText,
} from '../runtime/utils.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';

const props = defineProps({
  skin: { type: String, default: 'ASUSWRT' },
});

const modalRef = ref(null);
const activeSubTab = ref('overview'); // overview | processes | binaries | raw
const sanitize = ref(true);
const copied = ref(false);

const st = computed(() => uiState.procStatus);
const { modalStyle } = usePluginModalPosition(() => st.value.open, modalRef, {
  fallbackWidth: 920,
  matchViewportWidth: false,
  horizontalAlign: 'page',
  verticalAnchor: 'top',
  topOffset: 24,
  maxTopRatio: 0.08,
  maxHeightRatio: 0.90,
  fixedHeight: 680,
});

const displayText = computed(() => {
  const raw = st.value.rawText || '';
  return sanitize.value ? sanitizeProcStatusText(raw) : raw;
});

const parsed = computed(() => parseProcStatusOutput(displayText.value));

const runningProcCount = computed(() => parsed.value.processes.filter((p) => p.running).length);

const modeNameMap = {
  '1': 'GFWList 模式',
  '2': '大陆白名单模式',
  '3': '游戏模式',
  '5': '全局模式',
  '6': '回国模式',
  '7': 'Xray 分流模式',
};

const overviewCards = computed(() => {
  const base = [
    { label: '路由器型号', value: shellState.pkg.model || '-' },
    { label: '插件版本', value: `${shellState.pkg.versionLocal || '-'} (${shellState.pkg.fullName || '-'})` },
    { label: '运行开关', value: shellState.enabled ? '已开启' : '未开启', accent: shellState.enabled ? 'direct' : 'warn' },
    { label: '主代理模式', value: modeNameMap[shellState.mode] || `Mode ${shellState.mode}` },
    { label: '主节点', value: sanitize.value ? (shellState.runningNodeTypeLabel ? `[${shellState.runningNodeTypeLabel}] (已脱敏)` : '已隐藏') : (shellState.runningNodeName || '未选择') },
    { label: '节点总数', value: `${shellState.nodeCount} 个` },
    { label: 'IPv6 代理', value: shellState.proxyIpv6 ? '开启' : '关闭' },
    { label: '传输通道', value: shellState.wsAvailable ? 'WebSocket (:803)' : 'HTTP /_api/ 回退' },
  ];
  const dupLabels = new Set(['路由型号', '路由器型号', '插件版本', '代理模式', '主代理模式', '当前节点', '主节点']);
  for (const item of parsed.value.meta || []) {
    if (base.length >= 14) break;
    if (!dupLabels.has(item.label) && !base.some((b) => b.label === item.label)) {
      base.push(item);
    }
  }
  return base;
});

async function copyReport() {
  const header = [
    `# fancyss 诊断快照 (${sanitize.value ? '已脱敏' : '原始输出'})`,
    `型号: ${shellState.pkg.model} | 版本: ${shellState.pkg.versionLocal} (${shellState.pkg.fullName})`,
    `模式: ${modeNameMap[shellState.mode] || shellState.mode} | 节点数: ${shellState.nodeCount} | IPv6: ${shellState.proxyIpv6 ? '开' : '关'}`,
    '',
  ].join('\n');
  const ok = await fallback_copy_text(header + displayText.value);
  if (ok) {
    copied.value = true;
    fssUi.msg(sanitize.value ? '已复制脱敏诊断报告，可直接用于交流或反馈 Bug' : '已复制原始诊断报告', { tone: 'success' });
    setTimeout(() => { copied.value = false; }, 1600);
  }
}

function exportHtmlBoard() {
  const html = buildProcStatusHtmlReport(st.value.rawText || '', {
    model: shellState.pkg.model,
    pkgName: shellState.pkg.fullName,
    version: shellState.pkg.versionLocal,
    mode: modeNameMap[shellState.mode] || shellState.mode,
    nodeCount: shellState.nodeCount,
    enabled: shellState.enabled,
    proxyIpv6: shellState.proxyIpv6,
    sanitize: sanitize.value,
  });
  const blob = new Blob([html], { type: 'text/html;charset=utf-8' });
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  const now = new Date();
  const ts = `${now.getFullYear()}${String(now.getMonth() + 1).padStart(2, '0')}${String(now.getDate()).padStart(2, '0')}-${String(now.getHours()).padStart(2, '0')}${String(now.getMinutes()).padStart(2, '0')}`;
  a.href = url;
  a.download = `fancyss_diag_${sanitize.value ? 'sanitized' : 'raw'}_${ts}.html`;
  document.body.appendChild(a);
  a.click();
  document.body.removeChild(a);
  setTimeout(() => URL.revokeObjectURL(url), 1500);
  fssUi.msg('诊断看板 HTML 已导出，可离线打开或截图反馈', { tone: 'success' });
}
</script>

<template>
  <Teleport to="body">
    <div v-if="st.open" class="fss-modal-portal fss-diag-mask" :data-fss-skin="skin" @click.self="close_proc_status">
      <div ref="modalRef" class="fss-modal fss-diag-modal" :style="modalStyle" role="dialog" aria-modal="true" aria-label="fancyss 运行状态诊断看板">
        <div class="fss-modal-head fss-diag-head">
          <div class="fss-diag-title-wrap">
            <FssIcon name="cpu" :size="17" />
            <div>
              <h3>运行状态诊断看板</h3>
              <p class="fss-diag-sub">结构化概览 · 进程与规则核验 · 支持一键脱敏与静态 HTML 看板导出</p>
            </div>
          </div>
          <div class="fss-diag-head-acts">
            <label class="fss-diag-san-toggle" title="自动打码公网 IP、域名、UUID 与敏感路径，适合截图发帖或提交 Issue">
              <input v-model="sanitize" type="checkbox" class="fss-check" />
              <span>分享脱敏</span>
            </label>
            <button type="button" class="fss-btn fss-btn--sm" :disabled="st.loading" @click="get_proc_status">
              <FssIcon name="refresh" :size="13" />
              刷新
            </button>
            <button type="button" class="fss-icon-btn" aria-label="关闭" @click="close_proc_status">
              <FssIcon name="close" :size="15" />
            </button>
          </div>
        </div>

        <div class="fss-diag-tabs">
          <button type="button" class="fss-diag-tab" :class="{ 'is-active': activeSubTab === 'overview' }" @click="activeSubTab = 'overview'">
            概览看板
          </button>
          <button type="button" class="fss-diag-tab" :class="{ 'is-active': activeSubTab === 'processes' }" @click="activeSubTab = 'processes'">
            核心进程
            <span v-if="parsed.processes.length" class="fss-diag-badge">{{ runningProcCount }}/{{ parsed.processes.length }}</span>
          </button>
          <button type="button" class="fss-diag-tab" :class="{ 'is-active': activeSubTab === 'binaries' }" @click="activeSubTab = 'binaries'">
            组件版本
            <span v-if="parsed.binaries.length" class="fss-diag-badge">{{ parsed.binaries.length }}</span>
          </button>
          <button type="button" class="fss-diag-tab" :class="{ 'is-active': activeSubTab === 'raw' }" @click="activeSubTab = 'raw'">
            防火墙与原始输出
          </button>
        </div>

        <div class="fss-diag-body">
          <div v-if="st.loading && !st.rawText" class="fss-diag-loading">
            正在实时采集路由器运行状态、进程与防火墙链信息…
          </div>
          <div v-else-if="st.error" class="fss-diag-err">
            <FssIcon name="warn" :size="16" />
            <span>{{ st.error }}</span>
          </div>

          <template v-else>
            <!-- Tab 1: Overview Dashboard -->
            <div v-if="activeSubTab === 'overview'" class="fss-diag-overview">
              <div class="fss-diag-kpi-grid">
                <div v-for="card in overviewCards" :key="card.label" class="fss-diag-kpi">
                  <div class="fss-diag-kpi-lbl">{{ card.label }}</div>
                  <div class="fss-diag-kpi-val" :class="card.accent ? `is-${card.accent}` : ''">{{ card.value }}</div>
                </div>
              </div>

              <div v-if="parsed.processes.length" class="fss-diag-mini-sec">
                <div class="fss-diag-sec-title">核心服务进程速览</div>
                <div class="fss-diag-proc-pills">
                  <div
                    v-for="p in parsed.processes"
                    :key="p.name + p.pid"
                    class="fss-diag-proc-pill"
                    :class="p.running ? 'is-up' : 'is-down'"
                  >
                    <span class="fss-diag-pdot"></span>
                    <span class="fss-diag-pname">{{ p.name }}</span>
                    <span v-if="p.pid" class="fss-diag-ppid">PID {{ p.pid }}</span>
                    <span v-else class="fss-diag-ppid">{{ p.status }}</span>
                  </div>
                </div>
              </div>

              <div v-if="parsed.sections.length" class="fss-diag-mini-sec">
                <div class="fss-diag-sec-title">采集分区摘要（共 {{ parsed.sections.length }} 段）</div>
                <div class="fss-diag-sec-chips">
                  <button
                    v-for="sec in parsed.sections"
                    :key="sec.title"
                    type="button"
                    class="fss-diag-sec-chip"
                    @click="activeSubTab = 'raw'"
                  >
                    {{ sec.title }} ({{ sec.lines.length }} 行)
                  </button>
                </div>
              </div>
            </div>

            <!-- Tab 2: Processes Table -->
            <div v-else-if="activeSubTab === 'processes'" class="fss-diag-table-wrap">
              <table v-if="parsed.processes.length" class="fss-diag-table">
                <thead>
                  <tr>
                    <th>服务 / 进程</th>
                    <th>运行状态</th>
                    <th>PID</th>
                    <th>详情</th>
                  </tr>
                </thead>
                <tbody>
                  <tr v-for="(p, idx) in parsed.processes" :key="idx">
                    <td class="is-mono">{{ p.name }}</td>
                    <td>
                      <span class="fss-diag-state" :class="p.running ? 'is-up' : 'is-down'">
                        {{ p.running ? '运行中' : '未运行' }}
                      </span>
                    </td>
                    <td class="is-mono">{{ p.pid || '-' }}</td>
                    <td class="is-muted">{{ p.detail || p.status || '-' }}</td>
                  </tr>
                </tbody>
              </table>
              <div v-else class="fss-diag-empty">
                未识别到标准进程表格行，请切换到「防火墙与原始输出」查看完整文本。
              </div>
            </div>

            <!-- Tab 3: Binaries Versions -->
            <div v-else-if="activeSubTab === 'binaries'" class="fss-diag-bin-grid">
              <div v-for="(b, idx) in parsed.binaries" :key="idx" class="fss-diag-bin-card">
                <span class="fss-diag-bin-name">{{ b.name }}</span>
                <code class="fss-diag-bin-ver">{{ b.version }}</code>
              </div>
              <div v-if="!parsed.binaries.length" class="fss-diag-empty">
                当前输出未包含单独版本清单，请在「防火墙与原始输出」中查阅。
              </div>
            </div>

            <!-- Tab 4: Firewall & Raw Output -->
            <div v-else class="fss-diag-raw-wrap">
              <div v-if="parsed.sections.length > 1" class="fss-diag-accordions">
                <details v-for="(sec, i) in parsed.sections" :key="i" class="fss-diag-acc" :open="i < 2">
                  <summary class="fss-diag-acc-sum">
                    <span>{{ sec.title }}</span>
                    <span class="fss-diag-acc-cnt">{{ sec.lines.length }} 行</span>
                  </summary>
                  <pre class="fss-diag-pre">{{ sec.lines.join('\n') }}</pre>
                </details>
              </div>
              <pre v-else class="fss-diag-pre">{{ displayText }}</pre>
            </div>
          </template>
        </div>

        <div class="fss-modal-foot fss-diag-foot">
          <span class="fss-diag-foot-note">
            <FssIcon name="shield" :size="13" />
            {{ sanitize ? '已开启脱敏模式：公网 IP、域名与凭据已自动隐藏' : '当前显示未脱敏原始输出，公开分享前请勾选「分享脱敏」' }}
          </span>
          <div class="fss-diag-foot-btns">
            <button type="button" class="fss-btn fss-btn--sm" :disabled="!st.rawText" @click="copyReport">
              <FssIcon :name="copied ? 'check' : 'copy'" :size="13" />
              {{ copied ? '已复制' : (sanitize ? '复制脱敏报告' : '复制报告') }}
            </button>
            <button type="button" class="fss-btn fss-btn--sm" :disabled="!st.rawText" @click="exportHtmlBoard">
              <FssIcon name="download" :size="13" />
              导出 HTML 看板
            </button>
            <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="close_proc_status">关闭</button>
          </div>
        </div>
      </div>
    </div>
  </Teleport>
</template>

<style scoped>
.fss-diag-mask {
  position: fixed;
  inset: 0;
  z-index: 9540;
  background: var(--fss-mask);
  backdrop-filter: blur(5px);
  -webkit-backdrop-filter: blur(5px);
}

.fss-diag-modal {
  position: fixed;
  width: min(920px, calc(100vw - 24px));
  max-height: min(740px, 90vh);
  display: flex;
  flex-direction: column;
  overflow: hidden;
}

.fss-diag-head {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 12px 16px;
  border-bottom: 1px solid var(--fss-border);
  flex-wrap: wrap;
}

.fss-diag-title-wrap {
  display: flex;
  align-items: center;
  gap: 10px;
  color: var(--fss-brand-text);
}

.fss-diag-title-wrap h3 {
  margin: 0;
  font-size: 14.5px;
  font-weight: 600;
  color: var(--fss-text);
}

.fss-diag-sub {
  margin: 2px 0 0;
  font-size: 11.5px;
  color: var(--fss-text-3);
}

.fss-diag-head-acts {
  display: flex;
  align-items: center;
  gap: 10px;
}

.fss-diag-san-toggle {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 12px;
  color: var(--fss-direct-text);
  cursor: pointer;
  user-select: none;
  padding: 4px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-direct-border);
  background: var(--fss-direct-soft);
}

.fss-diag-tabs {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  gap: 4px;
  padding: 8px 16px 0;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  overflow-x: auto;
}

.fss-diag-tab {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 7px 12px;
  border: none;
  border-bottom: 2px solid transparent;
  background: transparent;
  color: var(--fss-text-2);
  font-size: 12.5px;
  font-weight: 500;
  cursor: pointer;
  white-space: nowrap;
}

.fss-diag-tab.is-active {
  color: var(--fss-brand-text);
  border-bottom-color: var(--fss-brand);
  font-weight: 600;
}

.fss-diag-badge {
  font-size: 10.5px;
  padding: 1px 6px;
  border-radius: 999px;
  background: var(--fss-brand-soft);
  color: var(--fss-brand-text);
}

.fss-diag-body {
  flex: 1 1 auto;
  min-height: 0;
  overflow-y: auto;
  padding: 14px 16px;
}

.fss-diag-loading,
.fss-diag-empty {
  padding: 42px 16px;
  text-align: center;
  color: var(--fss-text-3);
  font-size: 13px;
}

.fss-diag-err {
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 12px 14px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-block-border);
  background: var(--fss-block-soft);
  color: var(--fss-block-text);
}

.fss-diag-kpi-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(185px, 1fr));
  gap: 9px;
}

.fss-diag-kpi {
  padding: 10px 12px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}

.fss-diag-kpi-lbl {
  font-size: 11px;
  color: var(--fss-text-3);
  margin-bottom: 4px;
}

.fss-diag-kpi-val {
  font-size: 13px;
  font-weight: 600;
  color: var(--fss-text);
  word-break: break-all;
}

.fss-diag-kpi-val.is-direct { color: var(--fss-direct-text); }
.fss-diag-kpi-val.is-warn { color: var(--fss-warn-text); }

.fss-diag-mini-sec {
  margin-top: 14px;
}

.fss-diag-sec-title {
  font-size: 12px;
  font-weight: 600;
  color: var(--fss-text-2);
  margin-bottom: 8px;
}

.fss-diag-proc-pills {
  display: flex;
  flex-wrap: wrap;
  gap: 7px;
}

.fss-diag-proc-pill {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 5px 10px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  font-size: 12px;
}

.fss-diag-proc-pill.is-up { border-color: var(--fss-direct-border); }
.fss-diag-proc-pill.is-down { border-color: var(--fss-block-border); opacity: 0.78; }

.fss-diag-pdot {
  width: 7px;
  height: 7px;
  border-radius: 50%;
  background: var(--fss-direct);
}
.fss-diag-proc-pill.is-down .fss-diag-pdot { background: var(--fss-block); }

.fss-diag-pname { font-weight: 600; color: var(--fss-text); }
.fss-diag-ppid { font-family: var(--fss-mono); font-size: 11px; color: var(--fss-text-3); }

.fss-diag-sec-chips {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}

.fss-diag-sec-chip {
  padding: 4px 10px;
  border-radius: var(--fss-radius-pill);
  border: 1px solid var(--fss-border);
  background: var(--fss-btn-bg);
  color: var(--fss-text-2);
  font-size: 11.5px;
  cursor: pointer;
}

.fss-diag-sec-chip:hover {
  border-color: var(--fss-brand-border);
  color: var(--fss-brand-text);
}

.fss-diag-table {
  width: 100%;
  border-collapse: collapse;
  font-size: 12px;
}

.fss-diag-table th,
.fss-diag-table td {
  text-align: left;
  padding: 8px 10px;
  border-bottom: 1px solid var(--fss-border);
}

.fss-diag-table th {
  color: var(--fss-text-3);
  font-weight: 600;
  background: var(--fss-surface-2);
}

.fss-diag-table .is-mono { font-family: var(--fss-mono); }
.fss-diag-table .is-muted { color: var(--fss-text-2); word-break: break-all; }

.fss-diag-state {
  display: inline-block;
  padding: 2px 7px;
  border-radius: var(--fss-radius-pill);
  font-size: 11px;
  font-weight: 600;
}

.fss-diag-state.is-up { background: var(--fss-direct-soft); color: var(--fss-direct-text); }
.fss-diag-state.is-down { background: var(--fss-block-soft); color: var(--fss-block-text); }

.fss-diag-bin-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(220px, 1fr));
  gap: 8px;
}

.fss-diag-bin-card {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 9px 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}

.fss-diag-bin-name { font-weight: 600; font-size: 12.5px; }
.fss-diag-bin-ver { font-family: var(--fss-mono); font-size: 11.5px; color: var(--fss-brand-text); }

.fss-diag-accordions {
  display: flex;
  flex-direction: column;
  gap: 8px;
}

.fss-diag-acc {
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
  overflow: hidden;
  background: var(--fss-surface-2);
}

.fss-diag-acc-sum {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 8px 12px;
  cursor: pointer;
  font-size: 12.5px;
  font-weight: 600;
  color: var(--fss-brand-text);
  user-select: none;
}

.fss-diag-acc-cnt {
  font-size: 11px;
  color: var(--fss-text-3);
  font-weight: 400;
}

.fss-diag-pre {
  margin: 0;
  padding: 10px 12px;
  background: rgba(0, 0, 0, 0.32);
  color: var(--fss-text);
  font-family: var(--fss-mono);
  font-size: 11.2px;
  line-height: 1.5;
  overflow-x: auto;
  white-space: pre-wrap;
  word-break: break-all;
}

.fss-diag-foot {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 10px 16px;
  border-top: 1px solid var(--fss-border);
  flex-wrap: wrap;
}

.fss-diag-foot-note {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 11.5px;
  color: var(--fss-text-3);
}

.fss-diag-foot-btns {
  display: flex;
  align-items: center;
  gap: 8px;
  margin-left: auto;
  flex-wrap: wrap;
}
</style>
