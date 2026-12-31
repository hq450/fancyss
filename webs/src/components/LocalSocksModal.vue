<script setup>
import { computed, onBeforeUnmount, ref, watch } from 'vue';
import FssIcon from './FssIcon.vue';
import HintLabel from './HintLabel.vue';
import { useModalA11y } from '../shunt/useModalA11y.js';
import { usePluginModalPosition } from '../shunt/usePluginModalPosition.js';

const props = defineProps({
  open: { type: Boolean, default: false },
  skin: { type: String, default: 'ASUSWRT' },
  bridge: { type: Object, default: null },
  pluginEnabled: { type: Boolean, default: false },
});

const emit = defineEmits(['close', 'saved']);

const modalRef = ref(null);
const enabled = ref(false);
const port = ref('10808');
const scope = ref('lan'); // 'lan' | 'wan'
const mode = ref('proxy'); // 'proxy' | 'direct'
const user = ref('');
const pass = ref('');
const showPass = ref(false);
const activePort = ref('');
const lanIp = ref('192.168.50.1');
const savedSnapshot = ref({
  enabled: false,
  port: '10808',
  scope: 'lan',
  mode: 'proxy',
  user: '',
  pass: '',
});

const busy = ref(false);
const copied = ref(false);
const overlay = ref({ visible: false, state: 'loading', title: '', sub: '' });
let overlayTimer = null;
let copyTimer = null;

const pagesHost = computed(() => props.bridge?.pagesHost || null);

const portNum = computed(() => {
  const s = String(port.value ?? '').trim();
  if (!/^\d{4,5}$/.test(s)) return NaN;
  const n = Number(s);
  return n >= 1024 && n <= 65535 ? n : NaN;
});

const trimmedUser = computed(() => String(user.value || '').replace(/[\r\n\t]/g, ''));
const trimmedPass = computed(() => String(pass.value || '').replace(/[\r\n]/g, ''));

const validationError = computed(() => {
  if (!enabled.value) return '';
  if (!Number.isFinite(portNum.value)) return '监听端口须为 1024–65535 之间的整数';
  if (trimmedUser.value.length > 128 || trimmedPass.value.length > 128) return '账号或密码长度不能超过 128 个字符';
  if (scope.value === 'wan' && (!trimmedUser.value || !trimmedPass.value)) {
    return '监听范围包含 WAN 时，必须同时设置账号和密码';
  }
  if (Boolean(trimmedUser.value) !== Boolean(trimmedPass.value)) {
    return '账号和密码需要同时填写，或同时留空';
  }
  return '';
});

const isStandaloneSkipped = computed(() => Boolean(props.pluginEnabled && savedSnapshot.value.enabled && activePort.value === 'standalone'));
const runningPortNum = computed(() => (/^\d{4,5}$/.test(activePort.value) ? activePort.value : ''));
const isPortShifted = computed(() => Boolean(
  props.pluginEnabled &&
  savedSnapshot.value.enabled &&
  runningPortNum.value &&
  runningPortNum.value !== String(savedSnapshot.value.port || '10808')
));

const headBadge = computed(() => {
  if (!props.pluginEnabled) return { cls: 'fss-badge--muted', text: savedSnapshot.value.enabled ? '插件未启动' : '已关闭' };
  if (isStandaloneSkipped.value) return { cls: 'fss-badge--warn', text: '独立核心已跳过' };
  if (runningPortNum.value) {
    return isPortShifted.value
      ? { cls: 'fss-badge--warn', text: `运行中 :${runningPortNum.value}（已顺延）` }
      : { cls: 'fss-badge--ok', text: `运行中 :${runningPortNum.value}` };
  }
  return { cls: 'fss-badge--muted', text: savedSnapshot.value.enabled ? '待应用' : '已关闭' };
});

const willLiveApply = computed(() => Boolean(props.pluginEnabled && (savedSnapshot.value.enabled || enabled.value)));

const isHotModeOnlyChange = computed(() => {
  if (!props.pluginEnabled || !savedSnapshot.value.enabled || !enabled.value || isStandaloneSkipped.value) return false;
  const s = savedSnapshot.value;
  return (
    String(portNum.value) === String(s.port) &&
    scope.value === s.scope &&
    trimmedUser.value === s.user &&
    trimmedPass.value === s.pass &&
    mode.value !== s.mode
  );
});

const effectivePreviewPort = computed(() => {
  if (
    enabled.value &&
    savedSnapshot.value.enabled &&
    String(portNum.value) === String(savedSnapshot.value.port) &&
    runningPortNum.value
  ) {
    return runningPortNum.value;
  }
  return Number.isFinite(portNum.value) ? String(portNum.value) : '10808';
});

const shareLinkFull = computed(() => {
  if (!enabled.value || validationError.value) return '';
  const host = lanIp.value || '192.168.50.1';
  const authPart = trimmedUser.value && trimmedPass.value
    ? `${encodeURIComponent(trimmedUser.value)}:${encodeURIComponent(trimmedPass.value)}@`
    : '';
  return `socks5://${authPart}${host}:${effectivePreviewPort.value}`;
});

const shareLinkDisplay = computed(() => {
  const host = lanIp.value || '192.168.50.1';
  if (trimmedUser.value && trimmedPass.value) {
    const shownPass = showPass.value ? encodeURIComponent(trimmedPass.value) : '••••••';
    return `socks5://${encodeURIComponent(trimmedUser.value)}:${shownPass}@${host}:${effectivePreviewPort.value}`;
  }
  return `socks5://${host}:${effectivePreviewPort.value}`;
});

const footerNote = computed(() => {
  if (validationError.value) return validationError.value;
  if (!willLiveApply.value) return '仅保存配置，将在启动插件后生效';
  if (isHotModeOnlyChange.value) return '仅变更转发方式，保存后将通过 Xray 热重载即时生效（不断流）';
  return '保存后将受控重启 Xray 并同步防火墙规则';
});

function clearOverlay() {
  if (overlayTimer) {
    clearTimeout(overlayTimer);
    overlayTimer = null;
  }
  overlay.value = { visible: false, state: 'loading', title: '', sub: '' };
}

function showOverlay(state, title, sub = '', autoHideMs = 0) {
  if (overlayTimer) {
    clearTimeout(overlayTimer);
    overlayTimer = null;
  }
  overlay.value = { visible: true, state, title, sub };
  if (autoHideMs > 0) {
    overlayTimer = setTimeout(() => {
      overlayTimer = null;
      overlay.value = { ...overlay.value, visible: false };
    }, autoHideMs);
  }
}

function dismissOverlay() {
  if (overlay.value.state === 'loading') return;
  clearOverlay();
}

useModalA11y(() => props.open, modalRef, () => {
  if (busy.value) return;
  if (overlay.value.visible) {
    dismissOverlay();
    return;
  }
  emit('close');
});

onBeforeUnmount(() => {
  if (overlayTimer) clearTimeout(overlayTimer);
  if (copyTimer) clearTimeout(copyTimer);
});

const { modalStyle } = usePluginModalPosition(() => props.open, modalRef, {
  fallbackWidth: 660,
  matchViewportWidth: true,
  maxWidth: 720,
  maxHeightRatio: 0.88,
  verticalAnchor: 'center',
});

function hydrate() {
  const snap = pagesHost.value?.getAddonsSnapshot?.() || {};
  const ls = snap.localSocks || {};
  enabled.value = Boolean(ls.enabled);
  port.value = String(ls.port || '10808');
  scope.value = ls.scope === 'wan' ? 'wan' : 'lan';
  mode.value = ls.mode === 'direct' ? 'direct' : 'proxy';
  user.value = String(ls.user || '');
  pass.value = String(ls.pass || '');
  activePort.value = String(ls.activePort || '');
  lanIp.value = String(snap.lanIp || '192.168.50.1');
  savedSnapshot.value = {
    enabled: enabled.value,
    port: port.value,
    scope: scope.value,
    mode: mode.value,
    user: user.value,
    pass: pass.value,
  };
  showPass.value = false;
  copied.value = false;
  clearOverlay();
}

watch(
  () => props.open,
  (isOpen) => {
    if (isOpen) hydrate();
    else clearOverlay();
  },
  { immediate: true }
);

function generateRandomPassword() {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789';
  let out = '';
  const buf = new Uint8Array(16);
  if (typeof crypto !== 'undefined' && typeof crypto.getRandomValues === 'function') {
    crypto.getRandomValues(buf);
    for (let i = 0; i < buf.length; i += 1) out += alphabet[buf[i] % alphabet.length];
  } else {
    for (let i = 0; i < 16; i += 1) out += alphabet[Math.floor(Math.random() * alphabet.length)];
  }
  if (!user.value.trim()) user.value = 'fancyss';
  pass.value = out;
  showPass.value = true;
}

async function copyShareLink() {
  const text = shareLinkFull.value;
  if (!text) return;
  let ok = false;
  try {
    if (navigator?.clipboard?.writeText) {
      await navigator.clipboard.writeText(text);
      ok = true;
    }
  } catch (_) {}
  if (!ok) {
    try {
      const ta = document.createElement('textarea');
      ta.value = text;
      ta.setAttribute('readonly', '');
      ta.style.position = 'fixed';
      ta.style.opacity = '0';
      document.body.appendChild(ta);
      ta.select();
      ok = document.execCommand('copy');
      document.body.removeChild(ta);
    } catch (_) {}
  }
  if (ok) {
    copied.value = true;
    if (copyTimer) clearTimeout(copyTimer);
    copyTimer = setTimeout(() => { copied.value = false; }, 1800);
  }
}

async function handleSave() {
  if (busy.value || validationError.value) return;
  const payload = {
    enabled: Boolean(enabled.value),
    port: Number.isFinite(portNum.value) ? String(portNum.value) : '10808',
    scope: scope.value === 'wan' ? 'wan' : 'lan',
    mode: mode.value === 'direct' ? 'direct' : 'proxy',
    user: trimmedUser.value,
    pass: trimmedPass.value,
  };
  busy.value = true;
  if (!willLiveApply.value) {
    showOverlay('loading', '正在保存本机 SOCKS5 配置…', '正在写入配置到路由器');
  }
  try {
    const res = await pagesHost.value?.saveLocalSocks?.(payload);
    if (res?.ok) {
      savedSnapshot.value = { ...payload };
      emit('saved', payload);
      if (res.result === 'ok:applying') {
        clearOverlay();
        emit('close');
      } else {
        showOverlay(
          'success',
          '本机 SOCKS5 配置已保存',
          payload.enabled ? '将在启动插件后生效' : '本机 SOCKS5 保持关闭状态',
          1800
        );
      }
    } else {
      showOverlay('error', '保存失败', res?.message || '请检查配置项后重试', 0);
    }
  } catch (e) {
    showOverlay('error', '保存异常', e?.message || '请稍后重试', 0);
  } finally {
    busy.value = false;
  }
}
</script>

<template>
  <Teleport to="body">
    <div v-if="open" class="fss-modal-portal" :data-fss-skin="skin">
      <div class="fss-modal-mask" @click.self="!busy && emit('close')">
        <div
          ref="modalRef"
          class="fss-modal fss-lsocks-modal"
          :style="modalStyle"
          role="dialog"
          aria-modal="true"
          aria-label="本机 SOCKS5 配置"
          tabindex="-1"
        >
          <header class="fss-modal-head">
            <div class="fss-lsocks-head-left">
              <FssIcon name="server" size="md" />
              <strong>本机 SOCKS5</strong>
              <span class="fss-badge" :class="headBadge.cls">{{ headBadge.text }}</span>
            </div>
            <button type="button" class="fss-icon-btn" :disabled="busy" aria-label="关闭" @click="emit('close')">
              <FssIcon name="x" size="sm" />
            </button>
          </header>

          <div class="fss-lsocks-body">
            <div v-if="isStandaloneSkipped" class="fss-lsocks-banner is-warn">
              当前主节点正在使用独立非 Xray 核心（SSR / Naïve / TUIC / AnyTLS / SS-obfs-tls），本机 SOCKS5 已自动跳过且未开放端口与防火墙。切换为 Xray 承载节点或使用「Xray 分流模式」后将自动生效。
            </div>
            <div v-else-if="isPortShifted" class="fss-lsocks-banner is-warn">
              设定端口 <code>{{ savedSnapshot.port }}</code> 已被其他进程占用或属于保留端口，当前已自动顺延至端口 <code>{{ runningPortNum }}</code> 运行。
            </div>

            <!-- Band 1: Basic Settings -->
            <div class="fss-kv-band">
              <span class="fss-kv-band-left">监听与转发设置</span>
              <span class="fss-kv-band-right">
                <span class="fss-badge fss-badge--muted">复用 Xray · 零额外进程</span>
              </span>
            </div>

            <div class="fss-kv-row">
              <div class="fss-kv-key">启用本机 SOCKS5</div>
              <div class="fss-kv-val">
                <label class="fss-kv-check">
                  <input v-model="enabled" type="checkbox" :disabled="busy" />
                  <span>开启 SOCKS5 入站服务（TCP + UDP）</span>
                </label>
              </div>
            </div>

            <div class="fss-kv-row" :class="{ 'is-dim': !enabled }">
              <div class="fss-kv-key">监听端口</div>
              <div class="fss-kv-val">
                <div class="fss-lsocks-inline">
                  <input
                    v-model="port"
                    type="text"
                    inputmode="numeric"
                    class="fss-input fss-mono fss-lsocks-port"
                    :disabled="busy || !enabled"
                    placeholder="10808"
                    maxlength="5"
                    autocomplete="off"
                  />
                  <span class="fss-lsocks-hint">范围 1024–65535；冲突时启动自动 +1 顺延</span>
                </div>
              </div>
            </div>

            <div class="fss-kv-row" :class="{ 'is-dim': !enabled }">
              <div class="fss-kv-key"><HintLabel text="监听范围" hint-key="addons_local_socks_scope" /></div>
              <div class="fss-kv-val">
                <div class="fss-lsocks-choices">
                  <label class="fss-lsocks-choice" :class="{ 'is-active': scope === 'lan' }">
                    <input v-model="scope" type="radio" value="lan" :disabled="busy || !enabled" />
                    <span>仅 LAN（推荐）</span>
                  </label>
                  <label class="fss-lsocks-choice" :class="{ 'is-active': scope === 'wan' }">
                    <input v-model="scope" type="radio" value="wan" :disabled="busy || !enabled" />
                    <span>LAN &amp; WAN</span>
                  </label>
                </div>
              </div>
            </div>

            <div class="fss-kv-row" :class="{ 'is-dim': !enabled }">
              <div class="fss-kv-key"><HintLabel text="流量转发方式" hint-key="addons_local_socks_mode" /></div>
              <div class="fss-kv-val">
                <div class="fss-lsocks-choices">
                  <label class="fss-lsocks-choice" :class="{ 'is-active': mode === 'proxy' }">
                    <input v-model="mode" type="radio" value="proxy" :disabled="busy || !enabled" />
                    <span>转发主节点流量（默认）</span>
                  </label>
                  <label class="fss-lsocks-choice" :class="{ 'is-active': mode === 'direct' }">
                    <input v-model="mode" type="radio" value="direct" :disabled="busy || !enabled" />
                    <span>转发本地 WAN 流量</span>
                  </label>
                </div>
              </div>
            </div>

            <!-- Band 2: Authentication -->
            <div class="fss-kv-band">
              <span class="fss-kv-band-left">身份认证</span>
              <span class="fss-kv-band-right">
                <span class="fss-badge" :class="scope === 'wan' && enabled ? 'fss-badge--warn' : 'fss-badge--muted'">
                  {{ scope === 'wan' ? 'WAN 模式必填' : '仅 LAN 时选填' }}
                </span>
              </span>
            </div>

            <div class="fss-kv-row" :class="{ 'is-dim': !enabled }">
              <div class="fss-kv-key">账号</div>
              <div class="fss-kv-val">
                <input
                  v-model="user"
                  type="text"
                  class="fss-input fss-mono fss-lsocks-field"
                  :disabled="busy || !enabled"
                  :placeholder="scope === 'wan' ? '必填，如 fancyss' : '留空表示无认证'"
                  maxlength="128"
                  autocomplete="off"
                  spellcheck="false"
                  data-1p-ignore="true"
                  data-lpignore="true"
                  data-bwignore="true"
                />
              </div>
            </div>

            <div class="fss-kv-row" :class="{ 'is-dim': !enabled }">
              <div class="fss-kv-key">密码</div>
              <div class="fss-kv-val">
                <div class="fss-lsocks-inline">
                  <input
                    v-model="pass"
                    :type="showPass ? 'text' : 'password'"
                    class="fss-input fss-mono fss-lsocks-field"
                    :disabled="busy || !enabled"
                    :placeholder="scope === 'wan' ? '必填，建议使用随机强密码' : '与账号同时填写或留空'"
                    maxlength="128"
                    autocomplete="new-password"
                    spellcheck="false"
                    data-1p-ignore="true"
                    data-lpignore="true"
                    data-bwignore="true"
                  />
                  <button
                    type="button"
                    class="fss-form-btn fss-form-btn--sm"
                    :disabled="busy || !enabled"
                    :title="showPass ? '隐藏密码' : '显示密码'"
                    @click="showPass = !showPass"
                  >
                    <FssIcon :name="showPass ? 'eye-off' : 'eye'" size="xs" />
                  </button>
                  <button
                    type="button"
                    class="fss-form-btn fss-form-btn--sm"
                    :disabled="busy || !enabled"
                    @click="generateRandomPassword"
                  >
                    <FssIcon name="sparkles" size="xs" />
                    <span>随机密码</span>
                  </button>
                </div>
              </div>
            </div>

            <!-- Band 3: Share link preview (always mounted to prevent modal height jump) -->
            <div class="fss-kv-band" :class="{ 'is-dim': !enabled }">
              <span class="fss-kv-band-left">快捷连接地址</span>
              <span class="fss-kv-band-right">
                <button
                  type="button"
                  class="fss-form-btn fss-form-btn--sm"
                  :disabled="!enabled || !shareLinkFull"
                  @click="copyShareLink"
                >
                  <FssIcon :name="copied ? 'check' : 'copy'" size="xs" />
                  <span>{{ copied ? '已复制链接' : '复制 SOCKS5 链接' }}</span>
                </button>
              </span>
            </div>
            <div class="fss-kv-block" :class="{ 'is-dim': !enabled || !shareLinkFull }">
              <code class="fss-lsocks-uri fss-mono">{{ shareLinkDisplay }}</code>
              <div class="fss-lsocks-desc">
                局域网或 VPN 可直接使用；公网或异地路由器导入时，请将地址中的 <code>{{ lanIp }}</code> 替换为本机公网 IP / DDNS 域名。
              </div>
            </div>

            <!-- Compatibility note -->
            <div class="fss-kv-block fss-lsocks-note-block">
              <div class="fss-lsocks-desc">
                <strong>适用边界：</strong>支持所有 Xray 承载的运行模式（含 Xray 分流模式及使用 Xray 作为主程序的模式 1/2/3/5/6）；若当前主节点处于非 Xray 独立核心模式（SSR / Naïve / TUIC / AnyTLS / SS-obfs-tls），启动时将自动跳过本机 SOCKS5 且不开放防火墙端口。
              </div>
            </div>
          </div>

          <footer class="fss-modal-foot">
            <span class="fss-lsocks-foot-note" :class="{ 'is-err': Boolean(validationError) }">{{ footerNote }}</span>
            <div class="fss-lsocks-foot-ops">
              <button type="button" class="fss-btn fss-btn--sm" :disabled="busy" @click="emit('close')">关闭</button>
              <button
                type="button"
                class="fss-btn fss-btn--primary fss-btn--sm"
                :disabled="busy || Boolean(validationError)"
                @click="handleSave"
              >
                {{ busy ? '保存中…' : (willLiveApply ? '保存并应用' : '保存配置') }}
              </button>
            </div>
          </footer>

          <div v-if="overlay.visible" class="fss-lsocks-overlay" @click.self="dismissOverlay">
            <div class="fss-lsocks-overlay-card" :class="`is-${overlay.state}`">
              <div v-if="overlay.state === 'loading'" class="fss-lsocks-spinner" />
              <div v-else-if="overlay.state === 'success'" class="fss-lsocks-icon is-ok">
                <FssIcon name="check" size="md" />
              </div>
              <div v-else class="fss-lsocks-icon is-err">
                <FssIcon name="x" size="md" />
              </div>
              <strong class="fss-lsocks-overlay-title">{{ overlay.title }}</strong>
              <p v-if="overlay.sub" class="fss-lsocks-overlay-sub">{{ overlay.sub }}</p>
              <button
                v-if="overlay.state !== 'loading'"
                type="button"
                class="fss-btn fss-btn--sm"
                @click="dismissOverlay"
              >知道了</button>
            </div>
          </div>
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
  -webkit-backdrop-filter: blur(4px);
}
.fss-lsocks-modal {
  position: fixed;
  left: 50%;
  top: 50%;
  transform: translate(-50%, -50%);
  width: min(660px, calc(100vw - 24px));
  max-height: min(88vh, calc(100vh - 24px));
  display: flex;
  flex-direction: column;
  border-radius: var(--fss-radius);
  overflow: hidden;
  outline: none;
  color: var(--fss-text);
}
.fss-modal-head {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 11px 14px;
  border-bottom: 1px solid var(--fss-border);
}
.fss-lsocks-head-left {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  font-size: 14px;
  min-width: 0;
}
.fss-lsocks-body {
  flex: 1 1 auto;
  min-height: 0;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
}
.fss-lsocks-body > .fss-kv-band:first-child {
  border-top: 0;
}
.fss-lsocks-banner {
  padding: 8px 14px;
  font-size: 12px;
  line-height: 1.5;
  border-bottom: 1px solid var(--fss-border);
}
.fss-lsocks-banner.is-warn {
  color: var(--fss-warn-text);
  background: var(--fss-warn-soft);
  border-bottom-color: var(--fss-warn-border);
}
.fss-lsocks-banner.is-err {
  color: var(--fss-block-text);
  background: var(--fss-block-soft);
  border-top: 1px solid var(--fss-block-border);
  border-bottom-color: var(--fss-block-border);
}
.fss-lsocks-banner code,
.fss-lsocks-desc code {
  padding: 0 4px;
  border-radius: 3px;
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
  color: var(--fss-text-2);
  font-size: 11px;
}
.fss-kv-row.is-dim,
.fss-kv-band.is-dim,
.fss-kv-block.is-dim {
  opacity: 0.56;
}
.fss-lsocks-inline {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}
.fss-lsocks-port {
  width: 110px;
}
.fss-lsocks-field {
  width: min(260px, 100%);
}
.fss-lsocks-hint {
  font-size: 11.5px;
  color: var(--fss-text-3);
}
.fss-lsocks-choices {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}
.fss-lsocks-choice {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 5px 11px;
  border-radius: var(--fss-radius-sm);
  border: 1px solid var(--fss-border);
  background: var(--fss-surface-2);
  font-size: 12.5px;
  color: var(--fss-text);
  cursor: pointer;
  transition: border-color 0.15s ease, background 0.15s ease;
}
.fss-lsocks-choice.is-active {
  border-color: var(--fss-brand);
  background: var(--fss-brand-soft, rgba(59, 130, 246, 0.1));
}
.fss-lsocks-choice input[type='radio'] {
  margin: 0;
  flex-shrink: 0;
}
.fss-lsocks-uri {
  display: block;
  padding: 7px 10px;
  border-radius: var(--fss-radius-sm);
  background: var(--fss-surface-2);
  border: 1px solid var(--fss-border);
  color: var(--fss-text);
  font-size: 12px;
  word-break: break-all;
  margin-bottom: 6px;
}
.fss-lsocks-desc {
  font-size: 11.5px;
  color: var(--fss-text-3);
  line-height: 1.55;
}
.fss-lsocks-desc strong {
  color: var(--fss-text-2);
  font-weight: 600;
}
.fss-lsocks-note-block {
  border-top: 1px solid var(--fss-border);
  background: var(--fss-surface-1);
}
.fss-modal-foot {
  flex-shrink: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 10px 14px;
  border-top: 1px solid var(--fss-border);
  flex-wrap: wrap;
}
.fss-lsocks-foot-note {
  font-size: 11.5px;
  color: var(--fss-text-3);
}
.fss-lsocks-foot-note.is-err {
  color: var(--fss-block-text);
  font-weight: 500;
}
.fss-lsocks-foot-ops {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  margin-left: auto;
}
.fss-lsocks-overlay {
  position: absolute;
  inset: 0;
  z-index: 30;
  background: rgba(10, 19, 28, 0.72);
  backdrop-filter: blur(6px);
  -webkit-backdrop-filter: blur(6px);
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 20px;
}
.fss-modal-portal[data-fss-skin="ROG"] .fss-lsocks-overlay {
  background: rgba(18, 6, 10, 0.76);
}
.fss-modal-portal[data-fss-skin="TUF"] .fss-lsocks-overlay {
  background: rgba(20, 15, 8, 0.76);
}
.fss-modal-portal[data-fss-skin="TX"] .fss-lsocks-overlay,
.fss-modal-portal[data-fss-skin="TS"] .fss-lsocks-overlay {
  background: rgba(8, 22, 27, 0.74);
}
.fss-lsocks-overlay-card {
  width: min(360px, 100%);
  padding: 18px 20px;
  border-radius: var(--fss-radius);
  background: var(--fss-modal-bg);
  border: 1px solid var(--fss-border-strong);
  box-shadow: 0 12px 32px rgba(0, 0, 0, 0.45);
  display: flex;
  flex-direction: column;
  align-items: center;
  text-align: center;
  gap: 10px;
}
.fss-lsocks-spinner {
  width: 28px;
  height: 28px;
  border-radius: 50%;
  border: 2.5px solid var(--fss-border-strong);
  border-top-color: var(--fss-brand);
  animation: fss-ls-spin 0.8s linear infinite;
}
@keyframes fss-ls-spin {
  to { transform: rotate(360deg); }
}
.fss-lsocks-icon {
  width: 34px;
  height: 34px;
  border-radius: 50%;
  display: inline-flex;
  align-items: center;
  justify-content: center;
}
.fss-lsocks-icon.is-ok {
  background: var(--fss-direct-soft);
  border: 1px solid var(--fss-direct-border);
  color: var(--fss-direct-text);
}
.fss-lsocks-icon.is-err {
  background: var(--fss-block-soft);
  border: 1px solid var(--fss-block-border);
  color: var(--fss-block-text);
}
.fss-lsocks-overlay-title {
  font-size: 13.5px;
  color: var(--fss-text);
}
.fss-lsocks-overlay-sub {
  margin: 0;
  font-size: 12px;
  color: var(--fss-text-2);
  line-height: 1.5;
}
</style>
