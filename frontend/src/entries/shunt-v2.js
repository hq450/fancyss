import { createApp } from 'vue';
import '../styles/tokens.css';
import AdvancedShuntApp from '../components/AdvancedShuntApp.vue';
import { resolveBridge } from '../shunt/bridge.js';

const mountedApps = new WeakMap();

export function mount(container, customBridge) {
  const el = typeof container === 'string' ? document.querySelector(container) : container;
  if (!el) throw new Error('FssShuntV2.mount: target container not found');
  unmount(el);
  const bridge = resolveBridge(customBridge);
  const app = createApp(AdvancedShuntApp, { bridge });
  app.mount(el);
  mountedApps.set(el, app);
  return app;
}

export function unmount(container) {
  const el = typeof container === 'string' ? document.querySelector(container) : container;
  if (!el) return;
  const prev = mountedApps.get(el);
  if (prev) {
    prev.unmount();
    mountedApps.delete(el);
  }
}

export const version = '3.6.11';
