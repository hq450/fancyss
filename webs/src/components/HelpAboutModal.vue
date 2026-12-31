<script setup>
import { computed, ref } from 'vue';
import FssIcon from './FssIcon.vue';
import { uiState, fssUi } from '../runtime/ui-state.js';
import { shellState } from '../runtime/host.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';

const props = defineProps({
  skin: { type: String, default: 'ASUSWRT' },
});

const modalRef = ref(null);
const open = computed(() => uiState.helpModal.open);
const { modalStyle } = usePluginModalPosition(() => open.value, modalRef, {
  fallbackWidth: 560,
  matchViewportWidth: false,
  verticalAnchor: 'center',
  maxHeightRatio: 0.88,
});
const isLite = computed(() => String(shellState.pkg.type || 'full').toLowerCase() === 'lite');

const protocols = computed(() => {
  const base = [
    { name: 'Shadowsocks (SS)', url: 'https://github.com/shadowsocks/shadowsocks-libev' },
    { name: 'ShadowsocksR (SSR)', url: 'https://github.com/shadowsocksrr/shadowsocksr-libev' },
    { name: 'VMess / VLESS / Xray', url: 'https://github.com/XTLS/Xray-core' },
    { name: 'Trojan', url: 'https://github.com/trojan-gfw/trojan' },
    { name: 'Hysteria2', url: 'https://v2.hysteria.network/' },
    { name: 'AnyTLS', url: 'https://github.com/anytls/anytls-go' },
    { name: 'Mieru', url: 'https://github.com/enfein/mieru' },
    { name: 'WireGuard', url: 'https://www.wireguard.com/' },
    { name: 'SOCKS5 / 链式代理', url: 'https://github.com/hq450/fancyss' },
  ];
  if (!isLite.value) {
    base.splice(4, 0,
      { name: 'NaïveProxy', url: 'https://github.com/klzgrad/naiveproxy' },
      { name: 'TUIC', url: 'https://github.com/EAimTY/tuic' }
    );
  }
  return base;
});
</script>

<template>
  <Teleport to="body">
    <div v-if="open" class="fss-modal-portal fss-help-mask" :data-fss-skin="skin" @click.self="fssUi.closeHelp()">
      <div ref="modalRef" class="fss-modal fss-help-modal" :style="modalStyle" role="dialog" aria-modal="true" aria-label="关于与帮助">
        <div class="fss-modal-head fss-help-head">
          <div class="fss-help-title-wrap">
            <FssIcon name="info" :size="16" />
            <h3>科学上网插件 · 帮助与关于</h3>
          </div>
          <button type="button" class="fss-icon-btn" aria-label="关闭" @click="fssUi.closeHelp()">
            <FssIcon name="close" :size="15" />
          </button>
        </div>

        <div class="fss-help-body">
          <div class="fss-help-meta">
            <div class="fss-help-kv">
              <span>路由器型号</span>
              <strong>{{ shellState.pkg.model }}</strong>
            </div>
            <div class="fss-help-kv">
              <span>安装包版本</span>
              <strong>{{ shellState.pkg.fullName }} · v{{ shellState.pkg.versionLocal || '3.7.5' }}</strong>
            </div>
          </div>

          <div class="fss-help-sec">
            <div class="fss-help-sec-title">当前版本支持协议</div>
            <div class="fss-help-chips">
              <a
                v-for="p in protocols"
                :key="p.name"
                :href="p.url"
                target="_blank"
                rel="noopener noreferrer"
                class="fss-help-chip"
              >
                {{ p.name }}
              </a>
            </div>
          </div>

          <div class="fss-help-sec">
            <div class="fss-help-sec-title">常用资源与反馈通道</div>
            <ul class="fss-help-links">
              <li>
                <a href="https://github.com/hq450/fancyss" target="_blank" rel="noopener noreferrer">
                  GitHub 项目主页（hq450/fancyss）↗
                </a>
              </li>
              <li>
                <a href="https://github.com/hq450/fancyss/blob/3.0/Changelog.txt" target="_blank" rel="noopener noreferrer">
                  版本更新日志（Changelog.txt）↗
                </a>
              </li>
              <li>
                <a href="https://github.com/hq450/fancyss/issues" target="_blank" rel="noopener noreferrer">
                  问题反馈（提交 Issue 建议附上「详细状态」脱敏诊断看板）↗
                </a>
              </li>
              <li>
                <a href="https://t.me/+QLumBX28909wnh0n" target="_blank" rel="noopener noreferrer">
                  Telegram 交流群 ↗
                </a>
              </li>
              <li>
                <a href="https://www.koolcenter.com/" target="_blank" rel="noopener noreferrer">
                  KoolCenter 社区 ↗
                </a>
              </li>
            </ul>
          </div>
        </div>

        <div class="fss-modal-foot fss-help-foot">
          <span class="fss-help-motto">Across the Great Wall we can reach every corner in the world!</span>
          <button type="button" class="fss-btn fss-btn--primary fss-btn--sm" @click="fssUi.closeHelp()">关闭</button>
        </div>
      </div>
    </div>
  </Teleport>
</template>

<style scoped>
.fss-help-mask {
  position: fixed;
  inset: 0;
  z-index: 9510;
  background: var(--fss-mask);
  backdrop-filter: blur(5px);
  -webkit-backdrop-filter: blur(5px);
}

.fss-help-modal {
  position: fixed;
  width: min(560px, calc(100vw - 24px));
  max-height: 88vh;
  display: flex;
  flex-direction: column;
  overflow: hidden;
}

.fss-help-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 12px 16px;
  border-bottom: 1px solid var(--fss-border);
}

.fss-help-title-wrap {
  display: flex;
  align-items: center;
  gap: 8px;
  color: var(--fss-brand-text);
}

.fss-help-title-wrap h3 {
  margin: 0;
  font-size: 14px;
  font-weight: 600;
  color: var(--fss-text);
}

.fss-help-body {
  padding: 16px;
  display: flex;
  flex-direction: column;
  gap: 14px;
}

.fss-help-meta {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(200px, 1fr));
  gap: 8px;
}

.fss-help-kv {
  padding: 9px 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  display: flex;
  flex-direction: column;
  gap: 3px;
}

.fss-help-kv span {
  font-size: 11px;
  color: var(--fss-text-3);
}

.fss-help-kv strong {
  font-size: 12.5px;
  color: var(--fss-text);
}

.fss-help-sec-title {
  font-size: 12px;
  font-weight: 600;
  color: var(--fss-text-2);
  margin-bottom: 8px;
}

.fss-help-chips {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}

.fss-help-chip {
  padding: 4px 9px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-btn-bg);
  color: var(--fss-text);
  font-size: 12px;
  text-decoration: none;
}

.fss-help-chip:hover {
  border-color: var(--fss-brand-border);
  color: var(--fss-brand-text);
}

.fss-help-links {
  margin: 0;
  padding-left: 16px;
  display: flex;
  flex-direction: column;
  gap: 6px;
  font-size: 12.5px;
}

.fss-help-links a {
  color: var(--fss-brand-text);
  text-decoration: none;
}

.fss-help-links a:hover {
  text-decoration: underline;
}

.fss-help-foot {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 10px 16px;
  border-top: 1px solid var(--fss-border);
}

.fss-help-motto {
  font-size: 11px;
  color: var(--fss-text-3);
  font-style: italic;
}
</style>
