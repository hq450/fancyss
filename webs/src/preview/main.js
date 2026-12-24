import { mountAppShell, unmountAppShell, shellState, fssUi } from '../entries/shunt-v2.js';
import { createMockBridge } from '../shunt/bridge.js';

function sessionBridge() {
  try {
    return createMockBridge({ session: window.sessionStorage });
  } catch {
    return createMockBridge();
  }
}

const ordinary = sessionBridge();
let bridge = ordinary;
const appRoot = document.getElementById('fss_app_v2');

function seedPreviewShellState(b) {
  shellState.ready = true;
  shellState.loading = false;
  shellState.loadError = '';
  shellState.skin = b.getSkin() || 'ASUSWRT';
  shellState.pkg.model = 'GS7';
  shellState.pkg.name = 'fancyss';
  shellState.pkg.arch = 'mtk';
  shellState.pkg.type = 'full';
  shellState.pkg.fullName = 'fancyss_mtk_full';
  shellState.pkg.versionLocal = '3.7.0';
  shellState.pkg.versionRemote = '3.7.0';
  shellState.pkg.hasUpdate = false;
  shellState.enabled = true;
  shellState.mode = String(b.getMainMode() || 7);
  const cur = b.getCurrentNode();
  const nodes = b.getNodes() || [];
  shellState.nodeCount = nodes.length;
  shellState.runningNodeId = cur ? String(cur.id) : '';
  shellState.selectedNodeId = cur ? String(cur.id) : '';
  shellState.runningNodeName = cur ? cur.name : '';
  shellState.runningNodeTypeLabel = cur ? (cur.typeLabel || 'Xray') : '';
  shellState.proxyIpv6 = !!b.getProxyIpv6();
  shellState.status.ipv6Mode = !!b.getProxyIpv6();
  shellState.status.foreignText = '国外连接 - 【2026-12-23 10:00:00】 ✓ 68 ms';
  shellState.status.foreignIpv6Text = '国外IPv6 - 【2026-12-23 10:00:00】 ✓ 74 ms';
  shellState.status.chinaText = '国内连接 - 【2026-12-23 10:00:00】 ✓ 14 ms';
  shellState.uptime.baseSeconds = 3 * 86400 + 14 * 3600 + 22 * 60 + 15;
  shellState.uptime.syncedAtMs = Date.now();
  shellState.uptime.heroTheme = (document.getElementById('heroBgSel')?.value) || 'globe';
  shellState.notices.enabled = true;
  shellState.notices.fixedItems = [];
  shellState.notices.scrollLines = 2;
  shellState.notices.scrollMs = 4000;
  shellState.notices.adsUrl1 = 'https://123s.co/#/register?code=yf6ozeEO';
  shellState.notices.adsDes1 = '🚀没有订阅地址？试试ssLinks机场，全中转 / 多国线路 / 流媒体解锁，优惠码: fancyss';
  shellState.notices.scrollItems = [
    { id: 'msg_3', html: "📺 广告：ChatGPT Plus、Netflix、Disney+、Spotify、YouTube等会员账号合租，输入优惠码: <i>fancyss</i> 享95折优惠，<a href='https://nf.video/9QQkT' target='_blank'>🛒<em>点此购买</em>🛒</a>" },
    { id: 'msg_4', html: "✈️ 广告：fancyss高速机场推荐：<a href='https://123s.co/#/register?code=yf6ozeEO' target='_blank'><i>ssLinks</i></a> | 性价比全中转机场 / 90+多国线路 / udp支持 / 流媒体解锁。<a href='https://123s.co/#/register?code=yf6ozeEO' target='_blank'>🛒<em>点此购买，9折优惠码: <i>fancyss</i></em>🛒</a>" },
    { id: 'msg_5', html: "🚀 广告：fancyss合作top机场：<i>Nexitally/奶昔</i> | 全中转机场 / 优质线路资源 / 支持udp / 解锁流媒体，ChatGPT。<a href='https://nexitally.com/?PartnerCode=af8f126dd490446e80737444dd0064f6' target='_blank'>🛒<em>点此注册购买</em>🛒</a>" },
  ];
  if (!shellState.userSwitchedTab) shellState.activeTab = 6;
}

window.FssUi = fssUi;
window.fssSwitchTab = (idx) => {
  shellState.userSwitchedTab = true;
  shellState.activeTab = Number(idx);
};
window.__FSS_PREVIEW_BRIDGE__ = bridge;
window.__FSS_PREVIEW_SWITCH_TAB__ = (next) => {
  const map = { account: 0, nodes: 1, shunt: 6, groups: 2, dns: 3, wblist: 4, update: 7, addons: 9, logs: 10 };
  const idx = typeof next === 'number' ? next : (map[next] ?? 6);
  window.fssSwitchTab(idx);
};
window.__FSS_PREVIEW_REMOUNT__ = (nextBridge) => {
  if (nextBridge) {
    bridge = nextBridge;
    window.__FSS_PREVIEW_BRIDGE__ = bridge;
  }
  unmountAppShell(appRoot);
  seedPreviewShellState(bridge);
  mountAppShell(appRoot, bridge);
};

seedPreviewShellState(bridge);
mountAppShell(appRoot, bridge);

const skinSel = document.getElementById('skinSel');
const modeSel = document.getElementById('modeSel');
const ipv6Sel = document.getElementById('ipv6Sel');
const widthSel = document.getElementById('widthSel');
const heroBgSel = document.getElementById('heroBgSel');
const simSel = document.getElementById('simSel');
const stage = document.getElementById('stage');

modeSel.value = String(bridge.getMainMode());
ipv6Sel.value = bridge.getProxyIpv6() ? '1' : '0';

function syncPreviewSkin(nextSkin) {
  document.body.dataset.previewSkin = nextSkin || 'ASUSWRT';
  shellState.skin = nextSkin || 'ASUSWRT';
}
syncPreviewSkin(skinSel.value);

skinSel.addEventListener('change', () => {
  syncPreviewSkin(skinSel.value);
  bridge.setSkin(skinSel.value);
});
modeSel.addEventListener('change', () => {
  shellState.mode = String(modeSel.value);
  bridge.setMainMode(Number(modeSel.value));
});
ipv6Sel.addEventListener('change', () => {
  const on = ipv6Sel.value === '1';
  shellState.proxyIpv6 = on;
  shellState.status.ipv6Mode = on;
  bridge.setProxyIpv6(on);
});
widthSel.addEventListener('change', () => {
  stage.style.width = widthSel.value;
});
if (heroBgSel) {
  window.__FSS_PREVIEW_SET_HERO_THEME__ = (next) => {
    const val = next === 'radar' || next === 'none' ? next : 'globe';
    shellState.uptime.heroTheme = val;
    heroBgSel.value = val;
  };
  heroBgSel.addEventListener('change', () => {
    shellState.uptime.heroTheme = heroBgSel.value || 'globe';
  });
}
simSel.addEventListener('change', () => {
  const v = simSel.value;
  if (v === 'normal' && bridge !== ordinary) {
    ordinary.sim.loadBehavior = 'ok';
    ordinary.sim.applyBehavior = 'ok';
    ordinary.sim.applyDelayMs = 0;
    modeSel.value = String(ordinary.getMainMode());
    ipv6Sel.value = ordinary.getProxyIpv6() ? '1' : '0';
    ordinary.setSkin(skinSel.value);
    window.__FSS_PREVIEW_REMOUNT__(ordinary);
    return;
  }
  if (v === 'reset') {
    const fresh = createMockBridge({
      skin: skinSel.value,
      mainMode: Number(modeSel.value),
      proxyIpv6: ipv6Sel.value === '1',
    });
    window.__FSS_PREVIEW_REMOUNT__(fresh);
    return;
  }
  bridge.sim.loadBehavior = v === 'load_error' ? 'error' : v === 'future_schema' ? 'future_schema' : 'ok';
  bridge.sim.applyDelayMs = v === 'delay' ? 1200 : 0;
  bridge.sim.applyBehavior =
    v === 'fail_rollback' || v === 'fail_rollback_error' || v === 'conflict' ? v : 'ok';
  if (v === 'stress') {
    const stress = createMockBridge({ skin: skinSel.value, mainMode: Number(modeSel.value), proxyIpv6: ipv6Sel.value === '1' });
    stress.loadStressDataset();
    window.__FSS_PREVIEW_REMOUNT__(stress);
  } else if (v === 'load_error' || v === 'future_schema' || v === 'normal') {
    window.__FSS_PREVIEW_REMOUNT__(bridge);
  }
});
