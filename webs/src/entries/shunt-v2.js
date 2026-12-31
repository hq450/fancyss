import { createApp } from 'vue';
import { createFssBridge } from '../shunt/host-bridge.js';
import '../styles/tokens.css';
import AppShell from '../components/AppShell.vue';
import { initFssRuntime, shellState } from '../runtime/host.js';
import { fssUi } from '../runtime/ui-state.js';

const mountedApps = new WeakMap();

export function mountAppShell(container, customBridge) {
  const el = typeof container === 'string' ? document.querySelector(container) : container;
  if (!el) throw new Error('FssShuntV2.mountAppShell: target container not found');
  unmountAppShell(el);
  const hostBridge = customBridge ?? (typeof window !== 'undefined' ? window.FssBridge : null);
  const app = createApp(AppShell, {
    bridge: hostBridge || null,
    productionGuard: import.meta.env.PROD || !customBridge,
  });
  app.mount(el);
  mountedApps.set(el, app);
  return app;
}

export function unmountAppShell(container) {
  const el = typeof container === 'string' ? document.querySelector(container) : container;
  if (!el) return;
  const prev = mountedApps.get(el);
  if (prev) {
    prev.unmount();
    mountedApps.delete(el);
  }
}

export const unmount = unmountAppShell;
export const initRuntime = initFssRuntime;
export { shellState, fssUi };

export const version = '3.7.5';
export const bridgeCompatibility = 2;
export const pageRevision = 's06.1';
export const cssFingerprint = '__FSS_CSS_FINGERPRINT__';

export { createFssBridge };
