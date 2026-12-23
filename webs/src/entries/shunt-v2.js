import { createApp } from 'vue';
import { createFssBridge } from '../shunt/host-bridge.js';
import '../styles/tokens.css';
import AdvancedShuntApp from '../components/AdvancedShuntApp.vue';
import NodeGroupsApp from '../components/NodeGroupsApp.vue';
import NodesApp from '../components/NodesApp.vue';
import AccountSettingsApp from '../components/AccountSettingsApp.vue';
import NodeEditorModal from '../components/NodeEditorModal.vue';
import DnsSettingsApp from '../components/DnsSettingsApp.vue';
import WblistApp from '../components/WblistApp.vue';
import UpdateManagerApp from '../components/UpdateManagerApp.vue';
import AddonsApp from '../components/AddonsApp.vue';
import LogsApp from '../components/LogsApp.vue';
import AppShell from '../components/AppShell.vue';
import { initFssRuntime, shellState } from '../runtime/host.js';
import { fssUi } from '../runtime/ui-state.js';

const mountedApps = new WeakMap();

/**
 * Production mount entry for Module_shadowsocks.asp (#tablet_6 高级分流).
 * NEVER falls back to MockBridge when window.FssBridge is missing or invalid;
 * instead passes null so the UI enters a safe read-only recovery view.
 */
export function mount(container, customBridge) {
  const el = typeof container === 'string' ? document.querySelector(container) : container;
  if (!el) throw new Error('FssShuntV2.mount: target container not found');
  unmount(el);

  const hostBridge = customBridge ?? (typeof window !== 'undefined' ? window.FssBridge : null);
  const app = createApp(AdvancedShuntApp, {
    bridge: hostBridge || null,
    productionGuard: import.meta.env.PROD || !customBridge,
  });
  app.mount(el);
  mountedApps.set(el, app);
  return app;
}

/**
 * Production mount entry for Module_shadowsocks.asp (#tablet_2 节点分组).
 * Shares the exact same Vue runtime & reactive useShuntStore as AdvancedShuntApp.
 */
export function mountGroups(container, customBridge) {
  const el = typeof container === 'string' ? document.querySelector(container) : container;
  if (!el) throw new Error('FssShuntV2.mountGroups: target container not found');
  unmount(el);

  const hostBridge = customBridge ?? (typeof window !== 'undefined' ? window.FssBridge : null);
  const app = createApp(NodeGroupsApp, {
    bridge: hostBridge || null,
    productionGuard: import.meta.env.PROD || !customBridge,
  });
  app.mount(el);
  mountedApps.set(el, app);
  return app;
}

/**
 * Production mount entry for Module_shadowsocks.asp (#tablet_1 节点管理).
 * Shares the exact same Vue runtime, bridge & reactive useShuntStore as
 * AdvancedShuntApp and NodeGroupsApp.
 */
export function mountNodes(container, customBridge) {
  const el = typeof container === 'string' ? document.querySelector(container) : container;
  if (!el) throw new Error('FssShuntV2.mountNodes: target container not found');
  unmount(el);

  const hostBridge = customBridge ?? (typeof window !== 'undefined' ? window.FssBridge : null);
  const app = createApp(NodesApp, {
    bridge: hostBridge || null,
    productionGuard: import.meta.env.PROD || !customBridge,
  });
  app.mount(el);
  mountedApps.set(el, app);
  return app;
}

/**
 * Production mount entry for Module_shadowsocks.asp (#tablet_0 帐号设置).
 * Shares the exact same 11-protocol NodeProtocolForm and reactive useShuntStore.
 */
export function mountAccount(container, customBridge) {
  const el = typeof container === 'string' ? document.querySelector(container) : container;
  if (!el) throw new Error('FssShuntV2.mountAccount: target container not found');
  unmount(el);

  const hostBridge = customBridge ?? (typeof window !== 'undefined' ? window.FssBridge : null);
  const app = createApp(AccountSettingsApp, {
    bridge: hostBridge || null,
    productionGuard: import.meta.env.PROD || !customBridge,
  });
  app.mount(el);
  mountedApps.set(el, app);
  return app;
}

/**
 * Shared teleported Add/Edit Node modal mounted once per page host.
 */
export function mountNodeModal(container, customBridge) {
  const el = typeof container === 'string' ? document.querySelector(container) : container;
  if (!el) throw new Error('FssShuntV2.mountNodeModal: target container not found');
  unmount(el);

  const hostBridge = customBridge ?? (typeof window !== 'undefined' ? window.FssBridge : null);
  const app = createApp(NodeEditorModal, {
    bridge: hostBridge || null,
    productionGuard: import.meta.env.PROD || !customBridge,
  });
  app.mount(el);
  mountedApps.set(el, app);
  return app;
}

function mountPageComponent(Component, name, container, customBridge) {
  const el = typeof container === 'string' ? document.querySelector(container) : container;
  if (!el) throw new Error(`FssShuntV2.${name}: target container not found`);
  unmount(el);
  const hostBridge = customBridge ?? (typeof window !== 'undefined' ? window.FssBridge : null);
  const app = createApp(Component, {
    bridge: hostBridge || null,
    productionGuard: import.meta.env.PROD || !customBridge,
  });
  app.mount(el);
  mountedApps.set(el, app);
  return app;
}

export const mountDns = (container, customBridge) => mountPageComponent(DnsSettingsApp, 'mountDns', container, customBridge);
export const mountWblist = (container, customBridge) => mountPageComponent(WblistApp, 'mountWblist', container, customBridge);
export const mountUpdate = (container, customBridge) => mountPageComponent(UpdateManagerApp, 'mountUpdate', container, customBridge);
export const mountAddons = (container, customBridge) => mountPageComponent(AddonsApp, 'mountAddons', container, customBridge);
export const mountLogs = (container, customBridge) => mountPageComponent(LogsApp, 'mountLogs', container, customBridge);
export const mountAppShell = (container, customBridge) => mountPageComponent(AppShell, 'mountAppShell', container, customBridge);

export function unmount(container) {
  const el = typeof container === 'string' ? document.querySelector(container) : container;
  if (!el) return;
  const prev = mountedApps.get(el);
  if (prev) {
    prev.unmount();
    mountedApps.delete(el);
  }
}

export const unmountGroups = unmount;
export const unmountNodes = unmount;
export const unmountAccount = unmount;
export const unmountNodeModal = unmount;
export const unmountDns = unmount;
export const unmountWblist = unmount;
export const unmountUpdate = unmount;
export const unmountAddons = unmount;
export const unmountLogs = unmount;
export const unmountAppShell = unmount;
export const initRuntime = initFssRuntime;
export { shellState, fssUi };

export const version = '3.6.12';
export const bridgeCompatibility = 2;
export const pageRevision = 's06.1';
export const cssFingerprint = '__FSS_CSS_FINGERPRINT__';

export { createFssBridge };
// The legacy page owns the decision to load this bundle. Never replace a
// bridge installed explicitly by a host or initialize the demo implicitly.
if (typeof window !== 'undefined' && !window.FssBridge && typeof window.fssAdminProfileGrant === 'function') {
  window.FssBridge = createFssBridge();
}
