<script setup>
import { ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';

const props = defineProps({
  open: { type: Boolean, default: false },
  initialTab: { type: String, default: 'overview' },
});

const emit = defineEmits(['close']);

const modalRef = ref(null);
useModalA11y(() => props.open, modalRef, () => emit('close'));

const activeTab = ref('overview');
const { modalStyle } = usePluginModalPosition(() => props.open, modalRef, {
  fallbackWidth: 780,
  matchViewportWidth: false,
  horizontalAlign: 'page',
  verticalAnchor: 'top',
  topOffset: 24,
  maxTopRatio: 0.08,
  maxHeightRatio: 0.88,
  fixedHeight: 640,
  watchSources: () => activeTab.value,
});

watch(
  () => [props.open, props.initialTab],
  () => {
    if (props.open) {
      activeTab.value = ['overview', 'chnroute', 'on_demand', 'all'].includes(props.initialTab)
        ? props.initialTab
        : 'overview';
    }
  },
  { immediate: true }
);

const tabs = [
  { id: 'overview', label: '📊 总览与选型对比' },
  { id: 'chnroute', label: '🌐 大陆白名单引流' },
  { id: 'on_demand', label: '🎯 按需引流' },
  { id: 'all', label: '⚡ 全局引流' },
];
</script>

<template>
  <div v-if="open" class="fss-guide-mask" @click.self="emit('close')">
    <div
      ref="modalRef"
      class="fss-guide-modal"
      :style="modalStyle"
      role="dialog"
      aria-modal="true"
      aria-label="三种引流模式技术原理详解"
      tabindex="-1"
    >
      <div class="fss-guide-head">
        <div class="fss-guide-title-wrap">
          <span class="fss-guide-ico">📖</span>
          <div>
            <div class="fss-guide-title">三种引流模式 · 完全技术详解</div>
            <div class="fss-guide-sub">每张 Xray 精细分流卡片均在「入口闸门」独立决定哪些流量从内核导入 Xray</div>
          </div>
        </div>
        <button type="button" class="fss-icon-btn" aria-label="关闭" @click="emit('close')">
          <FssIcon name="x" size="sm" />
        </button>
      </div>

      <div class="fss-guide-tabs" role="tablist">
        <button
          v-for="t in tabs"
          :key="t.id"
          type="button"
          role="tab"
          :aria-selected="activeTab === t.id"
          class="fss-guide-tab"
          :class="{ 'is-active': activeTab === t.id }"
          @click="activeTab = t.id"
        >
          {{ t.label }}
        </button>
      </div>

      <div class="fss-guide-body">
        <!-- TAB 0: OVERVIEW -->
        <template v-if="activeTab === 'overview'">
          <div class="fss-guide-callout">
            <div class="fss-guide-callout-title">统一工作前提：两级流水线与内核真实顺序</div>
            <div class="fss-guide-pipe">
              <span class="fss-pipe-node">局域网设备</span>
              <span class="fss-pipe-arr">→</span>
              <span class="fss-pipe-node is-gate">① 端口 / UDP 闸口</span>
              <span class="fss-pipe-arr">→</span>
              <span class="fss-pipe-node is-ipt">② 内核集合 (白优先于黑)</span>
              <span class="fss-pipe-arr">→</span>
              <span class="fss-pipe-node is-xray">③ Xray 规则树与出站</span>
            </div>
            <p class="fss-guide-p">
              卡片内按上下两区解耦展示：<strong>01 内核分流</strong>按真实 iptables 顺序先放行 <code class="fss-code">ignlist</code> 与 <code class="fss-code">white_list</code>（走 <code class="fss-code">内核直连</code>），再由 <code class="fss-code">black_list</code> 强制拉入代理集合（压过 <code class="fss-code">chnroute</code>）；进入代理前的海外 UDP 443 可在 filter 表 <code class="fss-code">REJECT</code>（促使回退 TCP）。<strong>02 Xray 分流</strong>按本卡规则自上而下依次匹配；自定义白名单优先直连，未命中用户规则的全局黑名单走主节点，其余走卡片兜底。
            </p>
            <p class="fss-guide-p">
              <strong>IPv4 + IPv6 双栈</strong>　启用全局 IPv6 代理后，设备通过 MAC 匹配 IPv6，和 IPv4 共用分流规则与兜底出站。只填写 IPv4 地址或网段的规则仅匹配 IPv4，IPv6 会继续匹配后续规则。设备匹配方式不改变 DNS 返回的 A 或 AAAA 记录。
            </p>
          </div>

          <div class="fss-guide-table-wrap">
            <table class="fss-guide-table">
              <thead>
                <tr>
                  <th>对比维度</th>
                  <th class="is-col-chn">大陆白名单引流（默认）</th>
                  <th class="is-col-od">按需引流（共享候选池）</th>
                  <th class="is-col-all">全局引流（高级）</th>
                </tr>
              </thead>
              <tbody>
                <tr>
                  <td class="fss-td-key">核心定位</td>
                  <td>最均衡、开箱即用的国内外分流</td>
                  <td>只引流黑名单与规则候选集合，其余直连</td>
                  <td>除私有与白名单外全进 Xray，适合极客编排</td>
                </tr>
                <tr>
                  <td class="fss-td-key">内核引流集合</td>
                  <td><code class="fss-code">非 chnroute</code> + <code class="fss-code">black_list</code></td>
                  <td><code class="fss-code">black_list</code> + 全局共享 <code class="fss-code">shunt_od_dyn / shunt_od_static</code></td>
                  <td>除 <code class="fss-code">ignlist / white_list</code> 外的全量 IP</td>
                </tr>
                <tr>
                  <td class="fss-td-key">多设备隔离性</td>
                  <td><span class="fss-tag-best">完全独立</span>（互不影响）</td>
                  <td><span class="fss-tag-good">出口独立 / 候选池共享</span>（同 CDN IP 可能顺带进入 Xray 后走隐式直连）</td>
                  <td><span class="fss-tag-best">完全独立</span>（互不影响）</td>
                </tr>
                <tr>
                  <td class="fss-td-key">路由器 CPU 开销</td>
                  <td><span class="fss-tag-good">低</span>（国内大流量内核直连）</td>
                  <td><span class="fss-tag-best">极低</span>（普通流量不进 Xray）</td>
                  <td><span class="fss-tag-warn">较高</span>（国内下载也经 Xray 转发）</td>
                </tr>
                <tr>
                  <td class="fss-td-key">纯协议 / 正则规则</td>
                  <td>海外流量支持嗅探</td>
                  <td>无法在内核独立触发引流（仅对已进 Xray 的连接生效）</td>
                  <td>全量支持</td>
                </tr>
                <tr>
                  <td class="fss-td-key">典型推荐设备</td>
                  <td>主力 PC、手机、平板、全屋「剩余主机」</td>
                  <td>客厅电视（流媒体）、NAS（GitHub/Docker）</td>
                  <td>海外测试机、需要自排国内外规则的极客主机</td>
                </tr>
              </tbody>
            </table>
          </div>
        </template>

        <!-- TAB 1: CHNROUTE -->
        <template v-else-if="activeTab === 'chnroute'">
          <div class="fss-detail-hero is-chn">
            <div class="fss-detail-badge">默认推荐 · 最均衡</div>
            <h3>🌐 大陆白名单引流（chnroute）</h3>
            <p>内核层利用大陆 IP 段集合（chnroute）将国内流量短路直连，仅将海外 IP 与全局黑名单送入 Xray 精细分流。</p>
          </div>
          <div class="fss-detail-sec">
            <h4>🔧 真实执行顺序</h4>
            <ul class="fss-detail-list">
              <li><strong>内核筛选链</strong>：<code class="fss-code">ignlist (直连)</code> → <code class="fss-code">white_list (直连)</code> → <code class="fss-code">black_list (进 Xray)</code> → <code class="fss-code">chnroute (直连)</code> → <code class="fss-code">其余海外流量 (进 Xray)</code>。</li>
              <li><strong>白优先于黑</strong>：全局白名单强制直连；全局黑名单压过 <code class="fss-code">chnroute</code>，解决被大陆 IP 表误收录的海外地址。</li>
              <li><strong>Xray 内部分流</strong>：开启 <code class="fss-code">sniffing</code> 还原域名，自上而下匹配本卡规则，未命中时黑名单走主节点，其余走卡片兜底。</li>
            </ul>
          </div>
        </template>

        <!-- TAB 2: ON DEMAND -->
        <template v-else-if="activeTab === 'on_demand'">
          <div class="fss-detail-hero is-od">
            <div class="fss-detail-badge">共享候选池 · 轻量直观</div>
            <h3>🎯 按需引流（On-Demand）</h3>
            <p>仅将全局黑名单与按需规则涉及的域名/IP 加入内核候选集合导入 Xray，其余普通流量留在内核直连，无需配置卡片兜底出站。</p>
          </div>

          <div class="fss-detail-sec">
            <h4>🔧 技术实现链路（双集合精准引流 + 尾部隐式直连）</h4>
            <ul class="fss-detail-list">
              <li><strong>静态集合 <code class="fss-code">shunt_od_static</code></strong>：规则中的静态 IP/CIDR 与 GeoIP 在应用时通过 <code class="fss-code">ipset -R</code> 预装，避免与 DNS 动态回填冲突。</li>
              <li><strong>动态集合 <code class="fss-code">shunt_od_dyn / shunt_od_dyn6</code></strong>：域名规则经 ChinaDNS-NG 独立组（<code class="fss-code">group ondemand</code> + <code class="fss-code">group-upstream=${FDNS_LINE}</code>）或 SmartDNS（<code class="fss-code">domain-set:shunt_od</code>）防污染解析后实时写入。</li>
              <li><strong>每卡独立出口隔离</strong>：进入 Xray 后按每张卡专属 <code class="fss-code">inboundTag</code> 仅匹配本卡规则，末尾自动附加隐式 <code class="fss-code">inboundTag → direct</code>，确保其它按需设备触发的共享 CDN IP 不会误走代理。</li>
            </ul>
          </div>

          <div class="fss-pros-cons">
            <div class="fss-pc-box is-pro">
              <h5>✅ 优势</h5>
              <ul>
                <li><strong>心智模型直观</strong>：无需纠结兜底出站，写什么规则代理什么。</li>
                <li><strong>CPU 占用最低</strong>：绝大多数普通流量与国内大流量留在内核零拷贝直连。</li>
                <li><strong>DNS 资源友好</strong>：多台按需设备仅消耗 1 个 ChinaDNS-NG 自定义组配额。</li>
              </ul>
            </div>
            <div class="fss-pc-box is-con">
              <h5>⚠️ 明确技术边界（请知悉）</h5>
              <ul>
                <li><strong>多卡共用候选池</strong>：设备 A 与设备 B 均开按需引流时共用 <code class="fss-code">shunt_od_*</code> 候选集。若设备 B 仅因共享 CDN IP 被顺带导入 Xray，会命中尾部隐式直连（略有少量 CPU 开销）；若同时开启「拦截 UDP 443」，该共享 IP 的 UDP 443 可能在内核被提前 REJECT 回退 TCP。</li>
                <li><strong>依赖路由器 DNS</strong>：硬编码 IP 或绕过路由器 DNS（客户端自用 DoH）无法触发动态回填。</li>
                <li><strong>不支持纯协议 / 正则独立引流</strong>：BitTorrent、纯端口或 <code class="fss-code">regexp:</code> 规则无法投射到内核 ipset。</li>
              </ul>
            </div>
          </div>
        </template>

        <!-- TAB 3: ALL -->
        <template v-else>
          <div class="fss-detail-hero is-all">
            <div class="fss-detail-badge">极客专用 · 全量掌控</div>
            <h3>⚡ 全局引流（All Traffic）</h3>
            <p>内核层跳过 <code class="fss-code">chnroute</code>，除私有 IP 与全局白名单外，将含国内在内的全部流量完整送入 Xray，由规则树全权掌控。</p>
          </div>
          <div class="fss-detail-sec">
            <h4>⚠️ 配置风险提醒</h4>
            <ul class="fss-detail-list">
              <li><strong>必须关注国内直连保护</strong>：若兜底指向代理节点且未配置生效的 <code class="fss-code">国内常见 (chnlist) → 直连</code> 规则，国内视频与下载将全部走代理消耗流量。</li>
              <li><strong>较高路由器 CPU 负载</strong>：国内满速下载也会经过 Xray 用户态转发，建议仅对特定需要全局编排的主机启用。</li>
            </ul>
          </div>
        </template>
      </div>

      <div class="fss-guide-foot">
        <span class="fss-guide-foot-tip">💡 设备选用 Xray 分流后，可以独立选择引流模式。</span>
        <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="emit('close')">我知道了</button>
      </div>
    </div>
  </div>
</template>

<style scoped>
.fss-guide-mask {
  position: fixed;
  inset: 0;
  z-index: 10010;
  background: var(--fss-mask);
  backdrop-filter: blur(5px);
  -webkit-backdrop-filter: blur(5px);
}

.fss-guide-modal {
  position: fixed;
  width: min(780px, calc(100vw - 24px));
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

.fss-guide-head {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 11px 14px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
}
.fss-guide-title-wrap {
  display: flex;
  align-items: center;
  gap: 9px;
}
.fss-guide-ico {
  font-size: 18px;
  line-height: 1;
}
.fss-guide-title {
  font-size: 13.5px;
  font-weight: 600;
}
.fss-guide-sub {
  font-size: 11px;
  color: var(--fss-text-3);
  margin-top: 1px;
}

.fss-guide-tabs {
  flex-shrink: 0;
  display: flex;
  gap: 4px;
  padding: 8px 14px;
  border-bottom: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  flex-wrap: wrap;
}
.fss-guide-tab {
  padding: 5px 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid transparent;
  background: transparent;
  color: var(--fss-text-2);
  font-size: 11.5px;
  font-family: inherit;
  cursor: pointer;
}
.fss-guide-tab:hover {
  background: rgba(255, 255, 255, 0.05);
  color: var(--fss-text);
}
.fss-guide-tab.is-active {
  background: var(--fss-brand-soft);
  border-color: var(--fss-brand);
  color: var(--fss-brand-text);
  font-weight: 600;
}

.fss-guide-body {
  flex: 1;
  min-height: 0;
  padding: 14px;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 12px;
}
.fss-guide-body > * {
  flex-shrink: 0;
}

.fss-guide-callout {
  padding: 10px 12px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
  display: flex;
  flex-direction: column;
  gap: 8px;
}
.fss-guide-callout-title {
  font-size: 12px;
  font-weight: 600;
}
.fss-guide-pipe {
  display: flex;
  align-items: center;
  gap: 5px;
  flex-wrap: wrap;
}
.fss-pipe-node {
  padding: 3px 8px;
  border-radius: var(--fss-radius-pill);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  font-size: 10.5px;
  color: var(--fss-text-2);
}
.fss-pipe-node.is-gate {
  border-color: var(--fss-proxy-border);
  background: var(--fss-proxy-soft);
  color: var(--fss-proxy-text);
}
.fss-pipe-node.is-ipt {
  border-color: var(--fss-warn-border);
  background: var(--fss-warn-soft);
  color: var(--fss-warn-text);
}
.fss-pipe-node.is-xray {
  border-color: var(--fss-direct-border);
  background: var(--fss-direct-soft);
  color: var(--fss-direct-text);
}
.fss-pipe-arr {
  color: var(--fss-text-3);
  font-size: 11px;
}
.fss-guide-p {
  margin: 0;
  font-size: 11.5px;
  color: var(--fss-text-2);
  line-height: 1.55;
}
.fss-code {
  font-family: var(--fss-mono);
  font-size: 10.5px;
  padding: 1px 5px;
  border-radius: 3px;
  background: rgba(0, 0, 0, 0.28);
  border: 1px solid rgba(255, 255, 255, 0.08);
  color: var(--fss-proxy-text);
}

.fss-guide-table-wrap {
  overflow-x: auto;
  border: 1px solid var(--fss-border);
  border-radius: var(--fss-radius-sm);
}
.fss-guide-table {
  width: 100%;
  border-collapse: collapse;
  font-size: 11px;
  min-width: 580px;
}
.fss-guide-table th,
.fss-guide-table td {
  padding: 7px 9px;
  text-align: left;
  border-bottom: 1px solid var(--fss-border);
  vertical-align: top;
  line-height: 1.48;
}
.fss-guide-table thead th {
  background: var(--fss-surface);
  font-weight: 600;
  font-size: 11.5px;
}
.fss-guide-table thead th.is-col-chn {
  color: var(--fss-proxy-text);
}
.fss-guide-table thead th.is-col-od {
  color: var(--fss-direct-text);
}
.fss-guide-table thead th.is-col-all {
  color: var(--fss-warn-text);
}
.fss-td-key {
  font-weight: 600;
  white-space: nowrap;
  width: 106px;
}
.fss-tag-best,
.fss-tag-good,
.fss-tag-warn {
  display: inline-block;
  padding: 0 5px;
  border-radius: 3px;
  font-size: 10px;
  margin-right: 3px;
}
.fss-tag-best {
  background: var(--fss-direct-soft);
  border: 1px solid var(--fss-direct-border);
  color: var(--fss-direct-text);
}
.fss-tag-good {
  background: var(--fss-proxy-soft);
  border: 1px solid var(--fss-proxy-border);
  color: var(--fss-proxy-text);
}
.fss-tag-warn {
  background: var(--fss-warn-soft);
  border: 1px solid var(--fss-warn-border);
  color: var(--fss-warn-text);
}

.fss-detail-hero {
  padding: 12px 14px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
}
.fss-detail-hero.is-chn { border-left: 3px solid var(--fss-proxy); }
.fss-detail-hero.is-od { border-left: 3px solid var(--fss-direct); }
.fss-detail-hero.is-all { border-left: 3px solid var(--fss-warn); }
.fss-detail-badge {
  display: inline-block;
  padding: 1px 7px;
  border-radius: var(--fss-radius-pill);
  font-size: 10px;
  margin-bottom: 5px;
  background: var(--fss-surface-2);
  color: var(--fss-text-2);
}
.fss-detail-hero h3 {
  margin: 0 0 4px 0;
  font-size: 14px;
}
.fss-detail-hero p {
  margin: 0;
  font-size: 11.5px;
  color: var(--fss-text-2);
  line-height: 1.55;
}

.fss-detail-sec {
  padding: 11px 12px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  display: flex;
  flex-direction: column;
  gap: 8px;
}
.fss-detail-sec h4 {
  margin: 0;
  font-size: 12px;
}
.fss-detail-list {
  margin: 0;
  padding-left: 16px;
  display: flex;
  flex-direction: column;
  gap: 6px;
  font-size: 11.5px;
  color: var(--fss-text-2);
  line-height: 1.55;
}
.fss-detail-list strong {
  color: var(--fss-text);
}

.fss-pros-cons {
  display: grid;
  grid-template-columns: 1fr 1fr;
  gap: 10px;
}
.fss-pc-box {
  padding: 10px 12px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface);
}
.fss-pc-box.is-pro { border-color: var(--fss-direct-border); }
.fss-pc-box.is-con { border-color: var(--fss-warn-border); }
.fss-pc-box h5 { margin: 0 0 6px 0; font-size: 12px; }
.fss-pc-box ul {
  margin: 0;
  padding-left: 15px;
  display: flex;
  flex-direction: column;
  gap: 5px;
  font-size: 11px;
  color: var(--fss-text-2);
  line-height: 1.5;
}
.fss-pc-box strong { color: var(--fss-text); }

.fss-guide-foot {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 9px 14px;
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  flex-wrap: wrap;
}
.fss-guide-foot-tip {
  font-size: 11px;
  color: var(--fss-text-3);
}

@media (max-width: 640px) {
  .fss-pros-cons {
    grid-template-columns: 1fr;
  }
}
</style>
