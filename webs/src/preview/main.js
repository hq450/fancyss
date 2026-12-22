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
let accountMounted = false;
let groupsMounted = false;
let nodesMounted = false;

const appAccount = document.getElementById('appAccount');
const appNodes = document.getElementById('appNodes');
const appShunt = document.getElementById('app');
const appGroups = document.getElementById('appGroups');
const tabAccountBtn = document.getElementById('tabAccount');
const tabNodesBtn = document.getElementById('tabNodes');
const tabShuntBtn = document.getElementById('tabShunt');
const tabGroupsBtn = document.getElementById('tabGroups');

function switchTab(next) {
  activeTab = next === 'account' ? 'account' : next === 'groups' ? 'groups' : next === 'nodes' ? 'nodes' : 'shunt';
  appAccount.style.display = activeTab === 'account' ? '' : 'none';
  appNodes.style.display = activeTab === 'nodes' ? '' : 'none';
  appShunt.style.display = activeTab === 'shunt' ? '' : 'none';
  appGroups.style.display = activeTab === 'groups' ? '' : 'none';
  tabAccountBtn?.classList.toggle('active', activeTab === 'account');
  tabNodesBtn?.classList.toggle('active', activeTab === 'nodes');
  tabShuntBtn?.classList.toggle('active', activeTab === 'shunt');
  tabGroupsBtn?.classList.toggle('active', activeTab === 'groups');
  tabAccountBtn?.setAttribute('aria-selected', String(activeTab === 'account'));
  tabNodesBtn?.setAttribute('aria-selected', String(activeTab === 'nodes'));
  tabShuntBtn?.setAttribute('aria-selected', String(activeTab === 'shunt'));
  tabGroupsBtn?.setAttribute('aria-selected', String(activeTab === 'groups'));
  if (activeTab === 'account' && !accountMounted) {
    mountAccount('#appAccount', bridge);
    accountMounted = true;
  }
  if (activeTab === 'nodes' && !nodesMounted) {
    mountNodes('#appNodes', bridge);
    nodesMounted = true;
  }
  if (activeTab === 'groups' && !groupsMounted) {
    mountGroups('#appGroups', bridge);
    groupsMounted = true;
  }
}

tabAccountBtn?.addEventListener('click', () => switchTab('account'));
tabNodesBtn?.addEventListener('click', () => switchTab('nodes'));
tabShuntBtn?.addEventListener('click', () => switchTab('shunt'));
tabGroupsBtn?.addEventListener('click', () => switchTab('groups'));

window.__FSS_PREVIEW_BRIDGE__ = bridge;
window.__FSS_PREVIEW_SWITCH_TAB__ = switchTab;
window.__FSS_PREVIEW_REMOUNT__ = (nextBridge) => {
  if (nextBridge) {
    bridge = nextBridge;
    window.__FSS_PREVIEW_BRIDGE__ = bridge;
  }
  unmount('#app');
  unmountNodeModal('#appNodeModal');
  if (accountMounted) {
    unmountAccount('#appAccount');
    accountMounted = false;
  }
  if (nodesMounted) {
    unmountNodes('#appNodes');
    nodesMounted = false;
  }
  if (groupsMounted) {
    unmountGroups('#appGroups');
    groupsMounted = false;
  }
  mount('#app', bridge);
  mountNodeModal('#appNodeModal', bridge);
  if (activeTab === 'account') {
    mountAccount('#appAccount', bridge);
    accountMounted = true;
  }
  if (activeTab === 'nodes') {
    mountNodes('#appNodes', bridge);
    nodesMounted = true;
  }
  if (activeTab === 'groups') {
    mountGroups('#appGroups', bridge);
    groupsMounted = true;
  }
};

mount('#app', bridge);
mountNodeModal('#appNodeModal', bridge);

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
    // A reset is an isolated demonstration. F5 restores the ordinary session.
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
