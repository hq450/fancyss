import { mount } from '../entries/shunt-v2.js';
import { createMockBridge } from '../shunt/bridge.js';

const bridge = createMockBridge();
window.__FSS_PREVIEW_BRIDGE__ = bridge;

mount('#app', bridge);

const skinSel = document.getElementById('skinSel');
const modeSel = document.getElementById('modeSel');
const widthSel = document.getElementById('widthSel');
const stage = document.getElementById('stage');

skinSel.addEventListener('change', () => bridge.setSkin(skinSel.value));
modeSel.addEventListener('change', () => bridge.setMainMode(Number(modeSel.value)));
widthSel.addEventListener('change', () => {
  stage.style.width = widthSel.value;
});
