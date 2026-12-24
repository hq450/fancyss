<script setup>
import { computed, inject, ref } from 'vue';

/**
 * Unified zero-dependency inline SVG icon component (Scheme D · Adaptive 4-Theme).
 * - ROG / TUF: Sharp Cyber / HUD angular geometry (miter joins, square caps)
 * - TS / TX / ASUSWRT: Duotone Glass rounded geometry (round caps, subtle 15% translucent fill)
 */
const props = defineProps({
  name: { type: String, required: true },
  size: { type: [String, Number], default: 'md' }, // xs(12) | sm(13.5) | md(15) | lg(18) | px number
  skin: { type: String, default: '' },
});

const injectedSkin = inject('fssSkin', ref('ASUSWRT'));

const activeSkin = computed(() => {
  const s = props.skin || injectedSkin?.value || 'ASUSWRT';
  return String(s).toUpperCase();
});

const isCyber = computed(() => activeSkin.value === 'ROG' || activeSkin.value === 'TUF');

const pxSize = computed(() => {
  if (typeof props.size === 'number') return `${props.size}px`;
  if (/^\d+$/.test(String(props.size))) return `${props.size}px`;
  if (props.size === 'xs') return '12px';
  if (props.size === 'sm') return '13.5px';
  if (props.size === 'lg') return '18px';
  return '15px';
});

const DUOTONE_PATHS = {
  eye: `<path d="M2 12s3.5-6.5 10-6.5S22 12 22 12s-3.5 6.5-10 6.5S2 12 2 12Z" fill="currentColor" fill-opacity="0.14"/><circle cx="12" cy="12" r="3.1" fill="currentColor" fill-opacity="0.28"/>`,
  'eye-off': `<path d="M2 12s3.5-6.5 10-6.5S22 12 22 12s-3.5 6.5-10 6.5S2 12 2 12Z" fill="currentColor" fill-opacity="0.10" stroke="none"/><path d="M9.88 9.88A3 3 0 0 0 14.12 14.12"/><path d="M10.73 5.08A10.4 10.4 0 0 1 12 5c6.5 0 10 7 10 7a17 17 0 0 1-2.85 3.68"/><path d="M6.61 6.61A16.5 16.5 0 0 0 2 12s3.5 7 10 7a9.7 9.7 0 0 0 5.39-1.61"/><line x1="2.5" y1="2.5" x2="21.5" y2="21.5"/>`,
  qr: `<rect x="3" y="3" width="6.5" height="6.5" rx="1.2" fill="currentColor" fill-opacity="0.18"/><rect x="14.5" y="3" width="6.5" height="6.5" rx="1.2" fill="currentColor" fill-opacity="0.18"/><rect x="3" y="14.5" width="6.5" height="6.5" rx="1.2" fill="currentColor" fill-opacity="0.18"/><rect x="5.2" y="5.2" width="2.1" height="2.1" rx=".4" fill="currentColor" stroke="none"/><rect x="16.7" y="5.2" width="2.1" height="2.1" rx=".4" fill="currentColor" stroke="none"/><rect x="5.2" y="16.7" width="2.1" height="2.1" rx=".4" fill="currentColor" stroke="none"/><path d="M14.5 14.5h3v3h-3z" fill="currentColor" fill-opacity="0.30"/><path d="M19.5 14.5h1.5M14.5 20.5h2M19.5 19.5h1.5v1.5"/>`,
  edit: `<path d="M16.5 3.5a2.12 2.12 0 1 1 3 3L7 19l-4 1 1-4Z" fill="currentColor" fill-opacity="0.18"/><path d="M13 20h8"/>`,
  trash: `<path d="M19 6l-1 14a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2L5 6Z" fill="currentColor" fill-opacity="0.15"/><path d="M3 6h18"/><path d="M8 6V4a1 1 0 0 1 1-1h6a1 1 0 0 1 1 1v2"/><path d="M10 11v6M14 11v6"/>`,
  speed: `<path d="M3.34 19a10 10 0 1 1 17.32 0Z" fill="currentColor" fill-opacity="0.14" stroke="none"/><path d="M3.34 19a10 10 0 1 1 17.32 0"/><path d="M12 14l4.5-4.5"/><circle cx="12" cy="14" r="2" fill="currentColor" fill-opacity="0.35"/>`,
  sync: `<circle cx="12" cy="12" r="8.5" fill="currentColor" fill-opacity="0.10" stroke="none"/><path d="M20.5 12a8.5 8.5 0 0 0-14.9-5.6L3.5 8.5"/><path d="M3.5 4v4.5H8"/><path d="M3.5 12a8.5 8.5 0 0 0 14.9 5.6l2.1-2.1"/><path d="M16 15.5h4.5V20"/>`,
  hint: `<circle cx="12" cy="12" r="9.5" fill="currentColor" fill-opacity="0.15"/><path d="M9.4 9.5a2.7 2.7 0 0 1 5.1.9c0 1.8-2.5 2.2-2.5 3.6"/><circle cx="12" cy="17.2" r=".95" fill="currentColor" stroke="none"/>`,
  plus: `<circle cx="12" cy="12" r="9" fill="currentColor" fill-opacity="0.14" stroke="none"/><path d="M12 5v14M5 12h14"/>`,
  copy: `<rect x="9" y="9" width="12" height="12" rx="2" fill="currentColor" fill-opacity="0.18"/><path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1"/>`,
  check: `<polyline points="4.5,12.5 9.5,17.5 19.5,6.5"/>`,
  batch: `<rect x="3.5" y="3.5" width="17" height="17" rx="3" fill="currentColor" fill-opacity="0.14"/><polyline points="8,12.5 10.8,15.3 16.5,9"/>`,
  stop: `<rect x="5" y="5" width="14" height="14" rx="2.5" fill="currentColor" fill-opacity="0.24"/>`,
  list: `<line x1="8" y1="6" x2="20" y2="6"/><line x1="8" y1="12" x2="20" y2="12"/><line x1="8" y1="18" x2="20" y2="18"/><circle cx="4.5" cy="6" r="1.1" fill="currentColor" stroke="none"/><circle cx="4.5" cy="12" r="1.1" fill="currentColor" stroke="none"/><circle cx="4.5" cy="18" r="1.1" fill="currentColor" stroke="none"/>`,
  grid: `<rect x="3" y="3" width="7.5" height="7.5" rx="1.5" fill="currentColor" fill-opacity="0.16"/><rect x="13.5" y="3" width="7.5" height="7.5" rx="1.5" fill="currentColor" fill-opacity="0.16"/><rect x="3" y="13.5" width="7.5" height="7.5" rx="1.5" fill="currentColor" fill-opacity="0.16"/><rect x="13.5" y="13.5" width="7.5" height="7.5" rx="1.5" fill="currentColor" fill-opacity="0.16"/>`,
  code: `<polyline points="8,7 3,12 8,17"/><polyline points="16,7 21,12 16,17"/><line x1="14" y1="5" x2="10" y2="19"/>`,
  zap: `<polygon points="13,2 4,13.5 11.5,13.5 10.5,22 20,10.5 12.5,10.5" fill="currentColor" fill-opacity="0.18"/>`,
  x: `<line x1="6" y1="6" x2="18" y2="18"/><line x1="18" y1="6" x2="6" y2="18"/>`,
  'chevron-down': `<polyline points="6,9 12,15 18,9"/>`,
  'chevron-up': `<polyline points="6,15 12,9 18,15"/>`,
  'chevron-right': `<polyline points="9,6 15,12 9,18"/>`,
  book: `<path d="M4 5.5A2.5 2.5 0 0 1 6.5 3H20v17H6.5A2.5 2.5 0 0 0 4 22Z" fill="currentColor" fill-opacity="0.15"/><path d="M4 5.5V20"/>`,
  dns: `<circle cx="12" cy="12" r="9" fill="currentColor" fill-opacity="0.13"/><ellipse cx="12" cy="12" rx="4.2" ry="9"/><line x1="3.5" y1="9" x2="20.5" y2="9"/><line x1="3.5" y1="15" x2="20.5" y2="15"/>`,
  database: `<ellipse cx="12" cy="5.5" rx="7.5" ry="3" fill="currentColor" fill-opacity="0.18"/><path d="M4.5 5.5v6.5c0 1.66 3.36 3 7.5 3s7.5-1.34 7.5-3V5.5"/><path d="M4.5 12v6.5c0 1.66 3.36 3 7.5 3s7.5-1.34 7.5-3V12"/>`,
  shield: `<path d="M12 3l7.5 3.2v5.6c0 4.6-3.2 8.2-7.5 9.7-4.3-1.5-7.5-5.1-7.5-9.7V6.2Z" fill="currentColor" fill-opacity="0.15"/><polyline points="8.8,12.2 11,14.5 15.5,9.8"/>`,
  terminal: `<rect x="3" y="4" width="18" height="16" rx="2.5" fill="currentColor" fill-opacity="0.14"/><polyline points="7.5,9.5 10.5,12 7.5,14.5"/><line x1="12.5" y1="14.5" x2="16.5" y2="14.5"/>`,
  search: `<circle cx="10.8" cy="10.8" r="6.5" fill="currentColor" fill-opacity="0.12"/><line x1="15.8" y1="15.8" x2="20.5" y2="20.5"/>`,
  download: `<path d="M12 4v11"/><polyline points="7.5,11 12,15.5 16.5,11"/><path d="M4.5 18.5h15"/>`,
  upload: `<path d="M12 15.5V4.5"/><polyline points="7.5,9 12,4.5 16.5,9"/><path d="M4.5 19h15"/>`,
  clock: `<circle cx="12" cy="12" r="9" fill="currentColor" fill-opacity="0.13"/><polyline points="12,7 12,12 15.8,14"/>`,
  sparkles: `<path d="M12 3l1.8 5.2L19 10l-5.2 1.8L12 17l-1.8-5.2L5 10l5.2-1.8Z" fill="currentColor" fill-opacity="0.18"/><path d="M19 16l.8 2.2L22 19l-2.2.8L19 22l-.8-2.2L16 19l2.2-.8Z"/>`,
  file: `<path d="M6 3h8l5 5v13H6Z" fill="currentColor" fill-opacity="0.14"/><polyline points="14,3 14,8 19,8"/><line x1="9" y1="13" x2="15" y2="13"/><line x1="9" y1="16.5" x2="13.5" y2="16.5"/>`,
  link: `<path d="M10 13.5a4.5 4.5 0 0 0 6.4 0l2.2-2.2a4.5 4.5 0 0 0-6.4-6.4L10.8 6.3"/><path d="M14 10.5a4.5 4.5 0 0 0-6.4 0l-2.2 2.2a4.5 4.5 0 0 0 6.4 6.4l1.4-1.4"/>`,
  alert: `<path d="M12 3.5L21 19.5H3Z" fill="currentColor" fill-opacity="0.16"/><line x1="12" y1="9.5" x2="12" y2="13.8"/><circle cx="12" cy="16.7" r=".85" fill="currentColor" stroke="none"/>`,
  sliders: `<line x1="4" y1="7" x2="20" y2="7"/><line x1="4" y1="12" x2="20" y2="12"/><line x1="4" y1="17" x2="20" y2="17"/><circle cx="9" cy="7" r="2" fill="currentColor"/><circle cx="15" cy="12" r="2" fill="currentColor"/><circle cx="10.5" cy="17" r="2" fill="currentColor"/>`,
  server: `<rect x="3.5" y="4" width="17" height="6.5" rx="1.5" fill="currentColor" fill-opacity="0.15"/><rect x="3.5" y="13.5" width="17" height="6.5" rx="1.5" fill="currentColor" fill-opacity="0.15"/><circle cx="7" cy="7.2" r="1" fill="currentColor" stroke="none"/><circle cx="7" cy="16.8" r="1" fill="currentColor" stroke="none"/>`,
  'external-link': `<path d="M14 4h6v6"/><line x1="20" y1="4" x2="11" y2="13"/><path d="M18 13v6a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V7a1 1 0 0 1 1-1h6"/>`,
  wrap: `<path d="M4 6h16"/><path d="M4 12h12a3 3 0 0 1 0 6h-3"/><polyline points="15,15.5 12.5,18 15,20.5"/><path d="M4 18h4"/>`,
  package: `<path d="M12 2.8L20.2 7.2v9.6L12 21.2 3.8 16.8V7.2Z" fill="currentColor" fill-opacity="0.14"/><polyline points="3.8,7.2 12,11.8 20.2,7.2"/><line x1="12" y1="11.8" x2="12" y2="21.2"/><line x1="7.8" y1="5.1" x2="16.2" y2="9.6"/>`,
  power: `<path d="M12 3.5v7.5"/><path d="M6.8 6.4a8 8 0 1 0 10.4 0"/>`,
  activity: `<polyline points="2.5,12 6.5,12 9.5,5 14.5,19 17.5,12 21.5,12"/>`,
  'arrow-left': `<line x1="19" y1="12" x2="5" y2="12"/><polyline points="11,6 5,12 11,18"/>`,
  info: `<circle cx="12" cy="12" r="9.5" fill="currentColor" fill-opacity="0.14"/><line x1="12" y1="11" x2="12" y2="16.5"/><circle cx="12" cy="7.6" r=".95" fill="currentColor" stroke="none"/>`,
  bell: `<path d="M18 9a6 6 0 0 0-12 0c0 6-2.5 7.5-2.5 7.5h17S18 15 18 9Z" fill="currentColor" fill-opacity="0.14"/><path d="M10.2 19.5a2 2 0 0 0 3.6 0"/>`,
  layers: `<polygon points="12,3 21,7.8 12,12.6 3,7.8" fill="currentColor" fill-opacity="0.18"/><polyline points="3,12.3 12,17.1 21,12.3"/><polyline points="3,16.5 12,21.3 21,16.5"/>`,
  refresh: `<path d="M20.5 11.5a8.5 8.5 0 1 1-2.2-5.7L20.5 8"/><polyline points="20.5,3.5 20.5,8 16,8"/>`,
  cpu: `<rect x="6.5" y="6.5" width="11" height="11" rx="1.8" fill="currentColor" fill-opacity="0.16"/><rect x="10" y="10" width="4" height="4" rx=".6" fill="currentColor" fill-opacity="0.28"/><path d="M9.5 3v3.5M14.5 3v3.5M9.5 17.5V21M14.5 17.5V21M3 9.5h3.5M3 14.5h3.5M17.5 9.5H21M17.5 14.5H21"/>`,
  pause: `<rect x="6" y="5" width="4" height="14" rx="1" fill="currentColor" fill-opacity="0.22"/><rect x="14" y="5" width="4" height="14" rx="1" fill="currentColor" fill-opacity="0.22"/>`,
  play: `<polygon points="7,4.5 19.5,12 7,19.5" fill="currentColor" fill-opacity="0.22"/>`,
  globe: `<circle cx="12" cy="12" r="9" fill="currentColor" fill-opacity="0.13"/><ellipse cx="12" cy="12" rx="4.2" ry="9"/><line x1="3.5" y1="9" x2="20.5" y2="9"/><line x1="3.5" y1="15" x2="20.5" y2="15"/>`,
  close: `<line x1="6" y1="6" x2="18" y2="18"/><line x1="18" y1="6" x2="6" y2="18"/>`,
  warn: `<path d="M12 3.5L21 19.5H3Z" fill="currentColor" fill-opacity="0.16"/><line x1="12" y1="9.5" x2="12" y2="13.8"/><circle cx="12" cy="16.7" r=".85" fill="currentColor" stroke="none"/>`,
  settings: `<circle cx="12" cy="12" r="3" fill="currentColor" fill-opacity="0.22"/><path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 1 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 1 1-4 0v-.09a1.65 1.65 0 0 0-1-1.51 1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 1 1-2.83-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 1 1 0-4h.09a1.65 1.65 0 0 0 1.51-1 1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 1 1 2.83-2.83l.06.06a1.65 1.65 0 0 0 1.82.33h.08a1.65 1.65 0 0 0 .92-1.51V3a2 2 0 1 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 1 1 2.83 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82v.08a1.65 1.65 0 0 0 1.51.92H21a2 2 0 1 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1Z" fill="currentColor" fill-opacity="0.10"/>`,
  lock: `<rect x="5" y="11" width="14" height="10" rx="2" fill="currentColor" fill-opacity="0.18"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/><circle cx="12" cy="16" r="1.1" fill="currentColor" stroke="none"/>`,
  unlock: `<rect x="5" y="11" width="14" height="10" rx="2" fill="currentColor" fill-opacity="0.16"/><path d="M8 11V7a4 4 0 0 1 7.6-1.7"/>`,
  pin: `<path d="M12 17v5"/><path d="M9 10.8V5l-1.5-2h9L15 5v5.8l2.5 2.5V15h-11v-1.7Z" fill="currentColor" fill-opacity="0.18"/>`,
};

const CYBER_PATHS = {
  eye: `<polygon points="2,12 6.5,6 17.5,6 22,12 17.5,18 6.5,18" fill="currentColor" fill-opacity="0.10"/><polygon points="12,8.5 15.5,12 12,15.5 8.5,12" fill="currentColor" fill-opacity="0.28"/>`,
  'eye-off': `<polyline points="17.5,18 6.5,18 2,12 5.2,7.8"/><polyline points="9.2,6 17.5,6 22,12 19.6,15.2"/><path d="M10 10l4 4"/><line x1="2.5" y1="2.5" x2="21.5" y2="21.5"/>`,
  qr: `<path d="M3 3h6.5v6.5H3zM14.5 3H21v6.5h-6.5zM3 14.5h6.5V21H3z" fill="currentColor" fill-opacity="0.12"/><path d="M5.2 5.2h2.1v2.1H5.2zM16.7 5.2h2.1v2.1h-2.1zM5.2 16.7h2.1v2.1H5.2z" fill="currentColor" stroke="none"/><path d="M14.5 14.5h3v3h-3zM19.5 14.5H21M14.5 20.5h3M20.5 18.5V21"/>`,
  edit: `<polygon points="16.5,3 21,7.5 8,20.5 3,21 3.5,16" fill="currentColor" fill-opacity="0.14"/><line x1="13.5" y1="6" x2="18" y2="10.5"/><line x1="13" y1="20.5" x2="21" y2="20.5"/>`,
  trash: `<polygon points="5,6 19,6 17.8,21 6.2,21" fill="currentColor" fill-opacity="0.12"/><line x1="3" y1="6" x2="21" y2="6"/><polyline points="8.5,6 9.5,3 14.5,3 15.5,6"/><line x1="10" y1="10.5" x2="10" y2="17"/><line x1="14" y1="10.5" x2="14" y2="17"/>`,
  speed: `<polygon points="13,2 4,13.5 11.5,13.5 10.5,22 20,10.5 12.5,10.5" fill="currentColor" fill-opacity="0.18"/>`,
  sync: `<polyline points="3.5,8.5 3.5,4.5 7.5,4.5"/><polyline points="3.5,4.5 16.5,4.5 20.5,8.5 20.5,11"/><polyline points="20.5,15.5 20.5,19.5 16.5,19.5"/><polyline points="20.5,19.5 7.5,19.5 3.5,15.5 3.5,13"/><polyline points="6.5,7.5 3.5,4.5"/><polyline points="17.5,16.5 20.5,19.5"/>`,
  hint: `<polygon points="7.5,2.5 16.5,2.5 21.5,7.5 21.5,16.5 16.5,21.5 7.5,21.5 2.5,16.5 2.5,7.5" fill="currentColor" fill-opacity="0.13"/><polyline points="9.5,9.5 10.8,8 13.8,8 14.8,9.5 14.8,11.2 12,12.8 12,14.2"/><rect x="11.1" y="16.2" width="1.8" height="1.8" fill="currentColor" stroke="none"/>`,
  plus: `<line x1="12" y1="4.5" x2="12" y2="19.5"/><line x1="4.5" y1="12" x2="19.5" y2="12"/>`,
  copy: `<polygon points="9,9 21,9 21,21 9,21" fill="currentColor" fill-opacity="0.14"/><polyline points="6,15 3,15 3,3 15,3 15,6"/>`,
  check: `<polyline points="4.5,12.5 9.5,17.5 19.5,6.5"/>`,
  batch: `<polygon points="3.5,3.5 20.5,3.5 20.5,20.5 3.5,20.5" fill="currentColor" fill-opacity="0.12"/><polyline points="7.5,12.5 10.8,15.8 16.8,8.5"/>`,
  stop: `<polygon points="5,5 19,5 19,19 5,19" fill="currentColor" fill-opacity="0.24"/>`,
  list: `<line x1="8" y1="6" x2="20.5" y2="6"/><line x1="8" y1="12" x2="20.5" y2="12"/><line x1="8" y1="18" x2="20.5" y2="18"/><rect x="3.5" y="5" width="2" height="2" fill="currentColor" stroke="none"/><rect x="3.5" y="11" width="2" height="2" fill="currentColor" stroke="none"/><rect x="3.5" y="17" width="2" height="2" fill="currentColor" stroke="none"/>`,
  grid: `<polygon points="3,3 10.5,3 10.5,10.5 3,10.5" fill="currentColor" fill-opacity="0.14"/><polygon points="13.5,3 21,3 21,10.5 13.5,10.5" fill="currentColor" fill-opacity="0.14"/><polygon points="3,13.5 10.5,13.5 10.5,21 3,21" fill="currentColor" fill-opacity="0.14"/><polygon points="13.5,13.5 21,13.5 21,21 13.5,21" fill="currentColor" fill-opacity="0.14"/>`,
  code: `<polyline points="8,7 3,12 8,17"/><polyline points="16,7 21,12 16,17"/><line x1="14" y1="5" x2="10" y2="19"/>`,
  zap: `<polygon points="13,2 4,13.5 11.5,13.5 10.5,22 20,10.5 12.5,10.5" fill="currentColor" fill-opacity="0.18"/>`,
  x: `<line x1="6" y1="6" x2="18" y2="18"/><line x1="18" y1="6" x2="6" y2="18"/>`,
  'chevron-down': `<polyline points="6,9 12,15 18,9"/>`,
  'chevron-up': `<polyline points="6,15 12,9 18,15"/>`,
  'chevron-right': `<polyline points="9,6 15,12 9,18"/>`,
  book: `<polygon points="4,3.5 20,3.5 20,20.5 4,20.5" fill="currentColor" fill-opacity="0.14"/><line x1="8" y1="3.5" x2="8" y2="20.5"/>`,
  dns: `<polygon points="7.5,3 16.5,3 21,7.5 21,16.5 16.5,21 7.5,21 3,16.5 3,7.5" fill="currentColor" fill-opacity="0.11"/><line x1="3.5" y1="9.5" x2="20.5" y2="9.5"/><line x1="3.5" y1="14.5" x2="20.5" y2="14.5"/><line x1="12" y1="3" x2="12" y2="21"/>`,
  database: `<polygon points="4,5.5 12,3 20,5.5 20,18.5 12,21 4,18.5" fill="currentColor" fill-opacity="0.13"/><polyline points="4,9.5 12,12 20,9.5"/><polyline points="4,14 12,16.5 20,14"/>`,
  shield: `<polygon points="12,3 20,6 20,13.5 12,21 4,13.5 4,6" fill="currentColor" fill-opacity="0.13"/><polyline points="8.5,12 11,14.5 15.8,9.5"/>`,
  terminal: `<polygon points="3,4 21,4 21,20 3,20" fill="currentColor" fill-opacity="0.12"/><polyline points="7,9.5 10.5,12 7,14.5"/><line x1="12.5" y1="14.5" x2="17" y2="14.5"/>`,
  search: `<polygon points="8,4 13.5,4 17.5,8 17.5,13.5 13.5,17.5 8,17.5 4,13.5 4,8" fill="currentColor" fill-opacity="0.11"/><line x1="15.8" y1="15.8" x2="20.5" y2="20.5"/>`,
  download: `<line x1="12" y1="4" x2="12" y2="15.5"/><polyline points="7.5,11 12,15.5 16.5,11"/><polyline points="4,16 4,19.5 20,19.5 20,16"/>`,
  upload: `<line x1="12" y1="15.5" x2="12" y2="4.5"/><polyline points="7.5,9 12,4.5 16.5,9"/><polyline points="4,16 4,19.5 20,19.5 20,16"/>`,
  clock: `<polygon points="7.5,3 16.5,3 21,7.5 21,16.5 16.5,21 7.5,21 3,16.5 3,7.5" fill="currentColor" fill-opacity="0.11"/><polyline points="12,7 12,12 16,14"/>`,
  sparkles: `<polygon points="12,3 14,9.5 20.5,11.5 14,13.5 12,20 10,13.5 3.5,11.5 10,9.5" fill="currentColor" fill-opacity="0.16"/>`,
  file: `<polygon points="5.5,3 14.5,3 19,7.5 19,21 5.5,21" fill="currentColor" fill-opacity="0.12"/><polyline points="14.5,3 14.5,7.5 19,7.5"/><line x1="9" y1="13" x2="15.5" y2="13"/><line x1="9" y1="16.5" x2="13.5" y2="16.5"/>`,
  link: `<polyline points="11,14 14,14 19.5,8.5 15.5,4.5 10,10"/><polyline points="13,10 10,10 4.5,15.5 8.5,19.5 14,14"/>`,
  alert: `<polygon points="12,3.5 21,19.5 3,19.5" fill="currentColor" fill-opacity="0.14"/><line x1="12" y1="9.5" x2="12" y2="14"/><rect x="11.1" y="16" width="1.8" height="1.8" fill="currentColor" stroke="none"/>`,
  sliders: `<line x1="4" y1="7" x2="20" y2="7"/><line x1="4" y1="12" x2="20" y2="12"/><line x1="4" y1="17" x2="20" y2="17"/><rect x="7.5" y="5.5" width="3" height="3" fill="currentColor"/><rect x="13.5" y="10.5" width="3" height="3" fill="currentColor"/><rect x="9" y="15.5" width="3" height="3" fill="currentColor"/>`,
  server: `<polygon points="3.5,4 20.5,4 20.5,10.5 3.5,10.5" fill="currentColor" fill-opacity="0.13"/><polygon points="3.5,13.5 20.5,13.5 20.5,20 3.5,20" fill="currentColor" fill-opacity="0.13"/><rect x="6" y="6.3" width="2" height="2" fill="currentColor" stroke="none"/><rect x="6" y="15.8" width="2" height="2" fill="currentColor" stroke="none"/>`,
  'external-link': `<polyline points="14,4 20,4 20,10"/><line x1="20" y1="4" x2="11" y2="13"/><polyline points="18,13 18,20 4,20 4,6 11,6"/>`,
  wrap: `<line x1="4" y1="6" x2="20" y2="6"/><polyline points="4,12 19,12 19,18 12.5,18"/><polyline points="15,15.5 12.5,18 15,20.5"/><line x1="4" y1="18" x2="8.5" y2="18"/>`,
  package: `<polygon points="12,2.8 20.2,7.2 20.2,16.8 12,21.2 3.8,16.8 3.8,7.2" fill="currentColor" fill-opacity="0.12"/><polyline points="3.8,7.2 12,11.8 20.2,7.2"/><line x1="12" y1="11.8" x2="12" y2="21.2"/><line x1="7.8" y1="5.1" x2="16.2" y2="9.6"/>`,
  power: `<line x1="12" y1="3.5" x2="12" y2="11"/><polyline points="7.2,6.2 4,9.5 4,15.5 8.5,20 15.5,20 20,15.5 20,9.5 16.8,6.2"/>`,
  activity: `<polyline points="2.5,12 6.5,12 9.5,5 14.5,19 17.5,12 21.5,12"/>`,
  'arrow-left': `<line x1="19" y1="12" x2="5" y2="12"/><polyline points="11,6 5,12 11,18"/>`,
  info: `<polygon points="7.5,2.5 16.5,2.5 21.5,7.5 21.5,16.5 16.5,21.5 7.5,21.5 2.5,16.5 2.5,7.5" fill="currentColor" fill-opacity="0.12"/><line x1="12" y1="11" x2="12" y2="16.5"/><rect x="11.1" y="7" width="1.8" height="1.8" fill="currentColor" stroke="none"/>`,
  bell: `<polygon points="6,10 9,4.5 15,4.5 18,10 19.5,16.5 4.5,16.5" fill="currentColor" fill-opacity="0.12"/><line x1="9.5" y1="19.5" x2="14.5" y2="19.5"/>`,
  layers: `<polygon points="12,3 21,7.8 12,12.6 3,7.8" fill="currentColor" fill-opacity="0.16"/><polyline points="3,12.3 12,17.1 21,12.3"/><polyline points="3,16.5 12,21.3 21,16.5"/>`,
  refresh: `<polyline points="20.5,3.5 20.5,8.5 15.5,8.5"/><polyline points="20.5,8.5 16.5,4.5 8,4.5 4,8.5 4,15.5 8,19.5 16,19.5 20,15.5"/>`,
  cpu: `<polygon points="6.5,6.5 17.5,6.5 17.5,17.5 6.5,17.5" fill="currentColor" fill-opacity="0.14"/><polygon points="10,10 14,10 14,14 10,14" fill="currentColor" fill-opacity="0.28"/><path d="M9.5 3v3.5M14.5 3v3.5M9.5 17.5V21M14.5 17.5V21M3 9.5h3.5M3 14.5h3.5M17.5 9.5H21M17.5 14.5H21"/>`,
  pause: `<polygon points="6,5 10,5 10,19 6,19" fill="currentColor" fill-opacity="0.20"/><polygon points="14,5 18,5 18,19 14,19" fill="currentColor" fill-opacity="0.20"/>`,
  play: `<polygon points="7,4.5 19.5,12 7,19.5" fill="currentColor" fill-opacity="0.20"/>`,
  globe: `<polygon points="7.5,3 16.5,3 21,7.5 21,16.5 16.5,21 7.5,21 3,16.5 3,7.5" fill="currentColor" fill-opacity="0.11"/><line x1="3.5" y1="9.5" x2="20.5" y2="9.5"/><line x1="3.5" y1="14.5" x2="20.5" y2="14.5"/><line x1="12" y1="3" x2="12" y2="21"/>`,
  close: `<line x1="6" y1="6" x2="18" y2="18"/><line x1="18" y1="6" x2="6" y2="18"/>`,
  warn: `<polygon points="12,3.5 21,19.5 3,19.5" fill="currentColor" fill-opacity="0.14"/><line x1="12" y1="9.5" x2="12" y2="14"/><rect x="11.1" y="16" width="1.8" height="1.8" fill="currentColor" stroke="none"/>`,
  settings: `<polygon points="9.5,2.5 14.5,2.5 15.3,5.2 17.6,6.4 20.1,5.2 21.8,8.5 19.8,10.5 19.8,13.5 21.8,15.5 20.1,18.8 17.6,17.6 15.3,18.8 14.5,21.5 9.5,21.5 8.7,18.8 6.4,17.6 3.9,18.8 2.2,15.5 4.2,13.5 4.2,10.5 2.2,8.5 3.9,5.2 6.4,6.4 8.7,5.2" fill="currentColor" fill-opacity="0.11"/><polygon points="10,8.5 14,8.5 15.5,12 14,15.5 10,15.5 8.5,12" fill="currentColor" fill-opacity="0.24"/>`,
  lock: `<polygon points="5,11 19,11 19,21 5,21" fill="currentColor" fill-opacity="0.15"/><polyline points="8,11 8,6.5 10,4.5 14,4.5 16,6.5 16,11"/><rect x="11" y="15" width="2" height="2.4" fill="currentColor" stroke="none"/>`,
  unlock: `<polygon points="5,11 19,11 19,21 5,21" fill="currentColor" fill-opacity="0.14"/><polyline points="8,11 8,6.5 10,4.5 14,4.5 15.5,6"/>`,
  pin: `<line x1="12" y1="16.5" x2="12" y2="21.5"/><polygon points="7.5,3 16.5,3 15,6 15,10.5 18,13.5 18,16 6,16 6,13.5 9,10.5 9,6" fill="currentColor" fill-opacity="0.16"/>`,
};

const markup = computed(() => {
  const dict = isCyber.value ? CYBER_PATHS : DUOTONE_PATHS;
  return dict[props.name] || DUOTONE_PATHS[props.name] || '';
});
</script>

<template>
  <!-- eslint-disable-next-line vue/no-v-html -->
  <svg
    class="fss-ico"
    :style="{ width: pxSize, height: pxSize }"
    viewBox="0 0 24 24"
    fill="none"
    stroke="currentColor"
    :stroke-width="isCyber ? '1.7' : '1.65'"
    :stroke-linecap="isCyber ? 'square' : 'round'"
    :stroke-linejoin="isCyber ? 'miter' : 'round'"
    aria-hidden="true"
    v-html="markup"
  />
</template>

<style scoped>
.fss-ico {
  display: inline-block;
  flex: none;
  vertical-align: middle;
}
</style>
