<script setup>
import { ref, watch, onMounted, onBeforeUnmount, nextTick } from 'vue';

/**
 * Modular Hero Backdrop Component for fancyss D3-D Command Center Card.
 * Extensible theme slots:
 *   - 'globe' (default): True 3D right-tilted (23.5°) slowly rotating partial wireframe Earth
 *                        with surface-pinned elevated great-circle point-to-point flying arcs.
 *   - 'radar' (preserved): D3-D tactical concentric radar + live ECG probe pulse wave.
 *   - Future seasonal themes (e.g. 'christmas', 'spring') can be added cleanly as self-contained renderers.
 */
const props = defineProps({
  theme: { type: String, default: 'globe' },
  skin: { type: String, default: 'ASUSWRT' },
  enabled: { type: Boolean, default: false },
  alert: { type: Boolean, default: false },
  suspended: { type: Boolean, default: false },
});

const canvasRef = ref(null);

const SKIN_PALETTE = {
  ROG:     { wire: [255, 78, 92],  arc1: [255, 168, 174], rim: [255, 53, 53] },
  TUF:     { wire: [255, 168, 42], arc1: [255, 220, 148], rim: [255, 158, 27] },
  TS:      { wire: [46, 217, 195], arc1: [165, 248, 236], rim: [46, 217, 195] },
  TX:      { wire: [46, 217, 195], arc1: [165, 248, 236], rim: [46, 217, 195] },
  ASUSWRT: { wire: [92, 188, 255], arc1: [176, 232, 255], rim: [76, 181, 255] },
};

// 4 distributed great-circle routes pinned to the spinning sphere's surface
const ROUTES = [
  { a: [24, -48], b: [44, 24],  phase: 0.00, speed: 0.24, alt: 0.28 },
  { a: [14, 38],  b: [48, 114], phase: 0.36, speed: 0.21, alt: 0.26 },
  { a: [32, 132], b: [16, 206], phase: 0.68, speed: 0.23, alt: 0.27 },
  { a: [22, 228], b: [46, 302], phase: 0.18, speed: 0.20, alt: 0.26 },
];

const DEG = Math.PI / 180;
const AXIAL_TILT = 23.5 * DEG; // Right-leaning polar axis (↗)
const VIEW_PITCH = 14 * DEG;
const cosTilt = Math.cos(AXIAL_TILT);
const sinTilt = Math.sin(AXIAL_TILT);
const cosPitch = Math.cos(VIEW_PITCH);
const sinPitch = Math.sin(VIEW_PITCH);

let rafId = 0;
let globeRot = 0.55;
let lastFrameMs = 0;
let reducedMotion = false;

function rgba(rgb, a) {
  return `rgba(${rgb[0]},${rgb[1]},${rgb[2]},${a.toFixed(3)})`;
}

function project(latRad, lonRad, R, cx, cy, rMult = 1) {
  const r = R * rMult;
  const cosLat = Math.cos(latRad);
  const sinLat = Math.sin(latRad);
  const x0 = r * cosLat * Math.sin(lonRad);
  const y0 = r * sinLat;
  const z0 = r * cosLat * Math.cos(lonRad);
  const y1 = y0 * cosPitch - z0 * sinPitch;
  const z1 = y0 * sinPitch + z0 * cosPitch;
  const sx = x0 * cosTilt - -y1 * sinTilt;
  const sy = x0 * sinTilt + -y1 * cosTilt;
  return { x: cx + sx, y: cy + sy, z: z1 / r };
}

function slerpLatLon(lat1, lon1, lat2, lon2, t) {
  const p1 = [Math.cos(lat1) * Math.sin(lon1), Math.sin(lat1), Math.cos(lat1) * Math.cos(lon1)];
  const p2 = [Math.cos(lat2) * Math.sin(lon2), Math.sin(lat2), Math.cos(lat2) * Math.cos(lon2)];
  const dot = Math.max(-1, Math.min(1, p1[0] * p2[0] + p1[1] * p2[1] + p1[2] * p2[2]));
  const omega = Math.acos(dot);
  let x;
  let y;
  let z;
  if (omega < 1e-4) {
    [x, y, z] = p1;
  } else {
    const s0 = Math.sin((1 - t) * omega) / Math.sin(omega);
    const s1 = Math.sin(t * omega) / Math.sin(omega);
    x = s0 * p1[0] + s1 * p2[0];
    y = s0 * p1[1] + s1 * p2[1];
    z = s0 * p1[2] + s1 * p2[2];
  }
  return [Math.asin(Math.max(-1, Math.min(1, y))), Math.atan2(x, z)];
}

function drawGlobeFrame(nowMs) {
  const canvas = canvasRef.value;
  if (!canvas) return;
  const rect = canvas.getBoundingClientRect();
  const w = Math.max(180, Math.round(rect.width || 340));
  const h = Math.max(96, Math.round(rect.height || 132));
  const dpr = Math.min((typeof window !== 'undefined' && window.devicePixelRatio) || 1, 2);
  if (canvas.width !== w * dpr || canvas.height !== h * dpr) {
    canvas.width = w * dpr;
    canvas.height = h * dpr;
  }
  const ctx = canvas.getContext('2d');
  if (!ctx) return;
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  ctx.clearRect(0, 0, w, h);

  const skinKey = String(props.skin || 'ASUSWRT').toUpperCase();
  const pal = SKIN_PALETTE[skinKey] || SKIN_PALETTE.ASUSWRT;
  const on = props.enabled;
  const susp = Boolean(on && props.suspended);
  const dim = on ? 1 : 0.30;
  const tSec = nowMs / 1000;
  const wireRgb = susp && skinKey === 'ROG' ? [210, 142, 152] : pal.wire;
  const wireDim = susp ? dim * 0.72 : dim;
  const rimRgb = susp ? [255, 62, 72] : pal.rim;
  const rimPulse = susp ? (0.14 + 0.05 * Math.sin(tSec * 2.2)) : 0.14;

  // Dome horizon geometry: upper ~60% partial globe emerging from mid-right bottom
  const R = Math.min(104, Math.max(76, Math.round(h * 0.79)));
  const cx = w * 0.56;
  const cy = h - 4;

  // 1. Subtle atmospheric horizon glow
  const atmo = ctx.createRadialGradient(cx, cy, R * 0.72, cx, cy, R * 1.18);
  atmo.addColorStop(0, rgba(rimRgb, 0.02 * dim));
  atmo.addColorStop(0.68, rgba(rimRgb, rimPulse * dim));
  atmo.addColorStop(1, rgba(rimRgb, 0));
  ctx.fillStyle = atmo;
  ctx.beginPath();
  ctx.arc(cx, cy, R * 1.18, 0, Math.PI * 2);
  ctx.fill();

  // 2. Subtle right-tilted polar axis hairline (↗)
  const pTop = project(90 * DEG, 0, R, cx, cy, 1.16);
  const pPole = project(90 * DEG, 0, R, cx, cy, 1.0);
  ctx.strokeStyle = rgba(wireRgb, 0.24 * wireDim);
  ctx.lineWidth = 1;
  ctx.setLineDash([2, 3]);
  ctx.beginPath();
  ctx.moveTo(pPole.x, pPole.y);
  ctx.lineTo(pTop.x, pTop.y);
  ctx.stroke();
  ctx.setLineDash([]);

  // 3. Latitude parallels (back & front depth split)
  const lats = [-15, 5, 25, 45, 65];
  for (let li = 0; li < lats.length; li++) {
    const latR = lats[li] * DEG;
    const steps = 60;
    for (let pass = 0; pass < 2; pass++) {
      ctx.beginPath();
      let started = false;
      for (let i = 0; i <= steps; i++) {
        const lon = (i / steps) * Math.PI * 2;
        const pt = project(latR, lon, R, cx, cy, 1);
        const isFront = pt.z >= 0;
        if ((pass === 0 && !isFront) || (pass === 1 && isFront)) {
          if (!started) { ctx.moveTo(pt.x, pt.y); started = true; }
          else ctx.lineTo(pt.x, pt.y);
        } else {
          started = false;
        }
      }
      ctx.strokeStyle = rgba(wireRgb, (pass === 1 ? 0.30 : 0.09) * wireDim);
      ctx.lineWidth = pass === 1 ? 0.95 : 0.7;
      ctx.stroke();
    }
  }

  // 4. Slowly rotating longitude meridians (12 meridians, every 30°)
  const numMeridians = 12;
  for (let m = 0; m < numMeridians; m++) {
    const lon = globeRot + (m / numMeridians) * Math.PI * 2;
    const steps = 38;
    for (let pass = 0; pass < 2; pass++) {
      ctx.beginPath();
      let started = false;
      for (let i = 0; i <= steps; i++) {
        const lat = (-75 + (i / steps) * 155) * DEG;
        const pt = project(lat, lon, R, cx, cy, 1);
        const isFront = pt.z >= 0;
        if ((pass === 0 && !isFront) || (pass === 1 && isFront)) {
          if (!started) { ctx.moveTo(pt.x, pt.y); started = true; }
          else ctx.lineTo(pt.x, pt.y);
        } else {
          started = false;
        }
      }
      ctx.strokeStyle = rgba(wireRgb, (pass === 1 ? 0.34 : 0.09) * wireDim);
      ctx.lineWidth = pass === 1 ? 0.95 : 0.7;
      ctx.stroke();
    }
  }

  // 5. Outer limb arc
  ctx.beginPath();
  ctx.arc(cx, cy, R, 0, Math.PI * 2);
  ctx.strokeStyle = rgba(susp ? [255, 88, 96] : wireRgb, (susp ? 0.52 : 0.42) * dim);
  ctx.lineWidth = 1.15;
  ctx.stroke();

  // 6. Elevated 3D point-to-point flying arcs pinned to rotating surface
  if (!on) return;
  const arcRgb = susp ? [255, 72, 82] : (props.alert ? [255, 118, 118] : pal.arc1);

  for (let ri = 0; ri < ROUTES.length; ri++) {
    const route = ROUTES[ri];
    const latA = route.a[0] * DEG;
    const lonA = route.a[1] * DEG + globeRot;
    const latB = route.b[0] * DEG;
    const lonB = route.b[1] * DEG + globeRot;
    const pA = project(latA, lonA, R, cx, cy, 1);
    const pB = project(latB, lonB, R, cx, cy, 1);

    const minZ = Math.min(pA.z, pB.z);
    const maxZ = Math.max(pA.z, pB.z);
    if (maxZ < -0.05) continue;
    const vis = Math.max(0, Math.min(1, (minZ + 0.35) / 0.55));
    if (vis < 0.04) continue;

    const segs = 30;
    const pts = [];
    for (let i = 0; i <= segs; i++) {
      const u = i / segs;
      const [lat, lon] = slerpLatLon(latA, lonA, latB, lonB, u);
      const lift = 1 + Math.sin(Math.PI * u) * route.alt;
      pts.push(project(lat, lon, R, cx, cy, lift));
    }

    ctx.beginPath();
    for (let i = 0; i < pts.length; i++) {
      if (i === 0) ctx.moveTo(pts[i].x, pts[i].y);
      else ctx.lineTo(pts[i].x, pts[i].y);
    }
    ctx.strokeStyle = rgba(arcRgb, 0.22 * vis);
    ctx.lineWidth = 1;
    ctx.stroke();

    if (pA.z > -0.05) {
      ctx.fillStyle = rgba(arcRgb, 0.72 * vis);
      ctx.beginPath();
      ctx.arc(pA.x, pA.y, 2.2, 0, Math.PI * 2);
      ctx.fill();
    }
    if (pB.z > -0.05) {
      ctx.fillStyle = rgba(arcRgb, 0.78 * vis);
      ctx.beginPath();
      ctx.arc(pB.x, pB.y, 2.3, 0, Math.PI * 2);
      ctx.fill();
    }

    if (reducedMotion) continue;

    const cycle = (tSec * route.speed + route.phase) % 1.35;
    if (cycle <= 1.0) {
      const headIdx = cycle * segs;
      const tailSpan = segs * 0.34;
      const startIdx = Math.max(0, headIdx - tailSpan);

      for (let i = Math.floor(startIdx); i < Math.ceil(headIdx) && i < segs; i++) {
        const segAlpha = Math.max(0, Math.min(1, (i - startIdx) / tailSpan));
        ctx.beginPath();
        ctx.moveTo(pts[i].x, pts[i].y);
        ctx.lineTo(pts[i + 1].x, pts[i + 1].y);
        ctx.strokeStyle = rgba(arcRgb, segAlpha * 0.92 * vis);
        ctx.lineWidth = 1.1 + segAlpha * 1.3;
        ctx.stroke();
      }

      const hi = Math.min(segs - 1, Math.floor(headIdx));
      const frac = headIdx - hi;
      const hx = pts[hi].x + (pts[hi + 1].x - pts[hi].x) * frac;
      const hy = pts[hi].y + (pts[hi + 1].y - pts[hi].y) * frac;
      ctx.fillStyle = rgba(arcRgb, 0.26 * vis);
      ctx.beginPath();
      ctx.arc(hx, hy, 5.2, 0, Math.PI * 2);
      ctx.fill();
      ctx.fillStyle = `rgba(255,255,255,${(0.95 * vis).toFixed(3)})`;
      ctx.beginPath();
      ctx.arc(hx, hy, 1.9, 0, Math.PI * 2);
      ctx.fill();
    } else if (pB.z > -0.05) {
      const k = (cycle - 1.0) / 0.35;
      ctx.strokeStyle = rgba(arcRgb, (1 - k) * 0.72 * vis);
      ctx.lineWidth = 1.2;
      ctx.beginPath();
      ctx.arc(pB.x, pB.y, 2.5 + k * 10, 0, Math.PI * 2);
      ctx.stroke();
    }
  }
}

function stopLoop() {
  if (rafId) {
    cancelAnimationFrame(rafId);
    rafId = 0;
  }
}

function tick(now) {
  if (props.theme !== 'globe' || !props.enabled || reducedMotion || (typeof document !== 'undefined' && document.hidden)) {
    rafId = 0;
    return;
  }
  rafId = requestAnimationFrame(tick);
  if (now - lastFrameMs < 32) return; // ~30fps cap for minimal CPU
  const dt = Math.min(0.1, (now - lastFrameMs) / 1000);
  lastFrameMs = now;
  globeRot += dt * 0.13; // ~48s per full serene rotation
  drawGlobeFrame(now);
}

function syncGlobeRenderer() {
  stopLoop();
  if (props.theme !== 'globe') return;
  drawGlobeFrame(typeof performance !== 'undefined' ? performance.now() : 0);
  if (props.enabled && !reducedMotion && (typeof document === 'undefined' || !document.hidden)) {
    lastFrameMs = typeof performance !== 'undefined' ? performance.now() : 0;
    rafId = requestAnimationFrame(tick);
  }
}

function onVisibilityChange() {
  if (typeof document !== 'undefined' && document.hidden) stopLoop();
  else syncGlobeRenderer();
}

watch(
  () => [props.theme, props.skin, props.enabled, props.alert, props.suspended],
  async () => {
    await nextTick();
    syncGlobeRenderer();
  }
);

onMounted(() => {
  if (typeof window !== 'undefined' && window.matchMedia) {
    reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  }
  if (typeof document !== 'undefined') {
    document.addEventListener('visibilitychange', onVisibilityChange);
  }
  syncGlobeRenderer();
});

onBeforeUnmount(() => {
  stopLoop();
  if (typeof document !== 'undefined') {
    document.removeEventListener('visibilitychange', onVisibilityChange);
  }
});
</script>

<template>
  <!-- Theme 1 (Default): 3D Right-Tilted Rotating Partial Wireframe Globe + Point-to-Point Flying Arcs -->
  <canvas
    v-if="theme === 'globe'"
    ref="canvasRef"
    class="fss-hero-backdrop fss-hero-globe"
    aria-hidden="true"
  ></canvas>

  <!-- Theme 2 (Preserved D3-D Variant): Tactical Concentric Radar + Live Probe Pulse Wave -->
  <svg
    v-else-if="theme === 'radar'"
    class="fss-hero-backdrop fss-hero-radar"
    :class="{ 'is-off': !enabled, 'is-alert': alert, 'is-suspended': enabled && suspended }"
    viewBox="0 0 280 86"
    fill="none"
    aria-hidden="true"
  >
    <defs>
      <linearGradient id="fss_radar_ecg_grad" x1="0" y1="0" x2="1" y2="0">
        <stop offset="0" stop-color="currentColor" stop-opacity="0" />
        <stop offset="0.3" stop-color="currentColor" stop-opacity="0.85" />
        <stop offset="0.85" stop-color="currentColor" stop-opacity="0.85" />
        <stop offset="1" stop-color="currentColor" stop-opacity="0" />
      </linearGradient>
    </defs>
    <g class="fss-radar-grid" stroke-width="1">
      <circle cx="188" cy="44" r="18" />
      <circle cx="188" cy="44" r="33" stroke-dasharray="3 4" />
      <line x1="145" y1="44" x2="231" y2="44" />
      <line x1="188" y1="8" x2="188" y2="80" />
    </g>
    <circle cx="188" cy="44" r="22" stroke="currentColor" stroke-width="1.1" class="fss-radar-ring" />
    <path
      d="M10 44 H78 L90 44 L98 22 L108 64 L117 34 L124 44 H168 L178 44 L184 28 L192 58 L200 38 L206 44 H270"
      stroke="currentColor"
      stroke-width="1"
      opacity="0.22"
    />
    <path
      d="M10 44 H78 L90 44 L98 22 L108 64 L117 34 L124 44 H168 L178 44 L184 28 L192 58 L200 38 L206 44 H270"
      stroke="url(#fss_radar_ecg_grad)"
      stroke-width="1.9"
      stroke-linecap="round"
      stroke-linejoin="round"
      class="fss-radar-ecg"
    />
  </svg>
</template>

<style scoped>
.fss-hero-backdrop {
  position: absolute;
  z-index: 1;
  pointer-events: none;
}

.fss-hero-globe {
  top: 0;
  right: 88px;
  width: 340px;
  height: 100%;
}

.fss-hero-radar {
  top: 0;
  right: 98px;
  width: 280px;
  height: 86px;
  color: var(--fss-direct);
  opacity: 0.88;
  transition: opacity 0.3s ease;
}

.fss-hero-radar.is-alert,
.fss-hero-radar.is-suspended {
  color: var(--fss-block);
}

.fss-hero-radar.is-suspended .fss-radar-grid {
  stroke: var(--fss-block);
  opacity: 0.36;
}

.fss-hero-radar.is-off {
  opacity: 0.22;
}

.fss-radar-grid {
  stroke: var(--fss-hero-accent, var(--fss-brand));
  opacity: 0.28;
}

.fss-radar-ecg {
  stroke-dasharray: 95 225;
  animation: fss-ecg-flow 3.6s linear infinite;
}

.fss-radar-ring {
  transform-origin: 188px 44px;
  animation: fss-radar-ring 3.6s ease-out infinite;
}

.fss-hero-radar.is-off .fss-radar-ecg,
.fss-hero-radar.is-off .fss-radar-ring {
  animation: none;
  opacity: 0;
}

@keyframes fss-ecg-flow {
  from { stroke-dashoffset: 320; }
  to { stroke-dashoffset: 0; }
}

@keyframes fss-radar-ring {
  0% { opacity: 0.45; transform: scale(0.75); }
  100% { opacity: 0; transform: scale(1.45); }
}

@container fss-root (max-width: 560px) {
  .fss-hero-globe {
    right: -20px;
    width: 240px;
    opacity: 0.55;
  }
  .fss-hero-radar {
    right: 0;
    width: 200px;
    opacity: 0.45;
  }
}
</style>
