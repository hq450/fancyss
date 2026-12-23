import {
  mount,
  unmount,
  mountGroups,
  unmountGroups,
  mountNodes,
  unmountNodes,
  mountAccount,
  unmountAccount,
  mountNodeModal,
  unmountNodeModal,
  mountDns,
  unmountDns,
  mountWblist,
  unmountWblist,
  mountUpdate,
  unmountUpdate,
  mountAddons,
  unmountAddons,
  mountLogs,
  unmountLogs,
} from '../entries/shunt-v2.js';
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
let activeTab = 'shunt';

const TABS = [
  { key: 'account', el: document.getElementById('appAccount'), btn: document.getElementById('tabAccount'), mount: mountAccount, unmount: unmountAccount, mounted: false },
  { key: 'nodes', el: document.getElementById('appNodes'), btn: document.getElementById('tabNodes'), mount: mountNodes, unmount: unmountNodes, mounted: false },
  { key: 'shunt', el: document.getElementById('app'), btn: document.getElementById('tabShunt'), mount, unmount, mounted: false },
  { key: 'groups', el: document.getElementById('appGroups'), btn: document.getElementById('tabGroups'), mount: mountGroups, unmount: unmountGroups, mounted: false },
  { key: 'dns', el: document.getElementById('appDns'), btn: document.getElementById('tabDns'), mount: mountDns, unmount: unmountDns, mounted: false },
  { key: 'wblist', el: document.getElementById('appWblist'), btn: document.getElementById('tabWblist'), mount: mountWblist, unmount: unmountWblist, mounted: false },
  { key: 'update', el: document.getElementById('appUpdate'), btn: document.getElementById('tabUpdate'), mount: mountUpdate, unmount: unmountUpdate, mounted: false },
  { key: 'addons', el: document.getElementById('appAddons'), btn: document.getElementById('tabAddons'), mount: mountAddons, unmount: unmountAddons, mounted: false },
  { key: 'logs', el: document.getElementById('appLogs'), btn: document.getElementById('tabLogs'), mount: mountLogs, unmount: unmountLogs, mounted: false },
];

function switchTab(next) {
  const valid = TABS.some((t) => t.key === next);
  activeTab = valid ? next : 'shunt';
  for (const t of TABS) {
    const isAct = t.key === activeTab;
    if (t.el) t.el.style.display = isAct ? '' : 'none';
    t.btn?.classList.toggle('active', isAct);
    t.btn?.setAttribute('aria-selected', String(isAct));
    if (isAct && !t.mounted && t.el) {
      t.mount(t.el, bridge);
      t.mounted = true;
    }
  }
}

for (const t of TABS) {
  t.btn?.addEventListener('click', () => switchTab(t.key));
}

window.__FSS_PREVIEW_BRIDGE__ = bridge;
window.__FSS_PREVIEW_SWITCH_TAB__ = switchTab;
window.__FSS_PREVIEW_REMOUNT__ = (nextBridge) => {
  if (nextBridge) {
    bridge = nextBridge;
    window.__FSS_PREVIEW_BRIDGE__ = bridge;
  }
  unmountNodeModal('#appNodeModal');
  for (const t of TABS) {
    if (t.mounted && t.el) {
      t.unmount(t.el);
      t.mounted = false;
    }
  }
  mountNodeModal('#appNodeModal', bridge);
  switchTab(activeTab);
};

mountNodeModal('#appNodeModal', bridge);
switchTab('shunt');

const skinSel = document.getElementById('skinSel');
const modeSel = document.getElementById('modeSel');
const ipv6Sel = document.getElementById('ipv6Sel');
const widthSel = document.getElementById('widthSel');
const simSel = document.getElementById('simSel');
const stage = document.getElementById('stage');

modeSel.value = String(bridge.getMainMode());
ipv6Sel.value = bridge.getProxyIpv6() ? '1' : '0';

function syncPreviewSkin(nextSkin) {
  document.body.dataset.previewSkin = nextSkin || 'ASUSWRT';
}
syncPreviewSkin(skinSel.value);

skinSel.addEventListener('change', () => {
  syncPreviewSkin(skinSel.value);
  bridge.setSkin(skinSel.value);
});
modeSel.addEventListener('change', () => bridge.setMainMode(Number(modeSel.value)));
ipv6Sel.addEventListener('change', () => bridge.setProxyIpv6(ipv6Sel.value === '1'));
widthSel.addEventListener('change', () => {
  stage.style.width = widthSel.value;
});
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
