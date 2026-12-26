import { nextTick, onBeforeUnmount, ref, watch } from 'vue';

/**
 * Unified modal positioning helper for fancyss Vue 3 dialogs:
 * - horizontalAlign:
 *     'plugin' (default, for dialogs <= 760px): horizontally centers against the fancyss
 *       main content column (.fss-shell-viewport / .fss-shell-root / #FormTitle), not the
 *       raw browser window that includes the ASUS left sidebar.
 *     'page' (for wide dialogs > 760px): horizontally centers in the browser viewport.
 * - verticalAnchor:
 *     'center': vertically centers inside the visible plugin body (or viewport).
 *     'top': pins the modal top edge to a stable position so switching tabs or stepping
 *       through multi-step wizards never shifts the header/content vertically.
 * - fixedHeight (optional, used with 'top' or 'center'):
 *     keeps total modal height constant across tabs/steps (clamped cleanly to viewport
 *     height on smaller screens) so footer buttons never jump up or down either.
 */
export function usePluginModalPosition(isOpenGetter, modalRef, options = {}) {
  const {
    fallbackWidth = 740,
    matchViewportWidth = true,
    horizontalAlign = 'plugin', // 'plugin' | 'page'
    applyWidth = true,
    maxWidth = 0,
    maxHeightRatio = 0.90,
    verticalAnchor = 'center', // 'center' | 'top' | (() => 'center' | 'top')
    topOffset = 20,
    maxTopRatio = 0.12,
    fixedHeight = 0, // number | (() => number), effective when verticalAnchor resolves to 'top'
    watchSources = null,
  } = options;

  const modalStyle = ref({});
  let listening = false;
  let resizeObs = null;

  const resolveNum = (val, dft = 0) => {
    const v = typeof val === 'function' ? val() : val;
    const n = Number(v);
    return Number.isFinite(n) ? n : dft;
  };
  const resolveAnchor = () => (typeof verticalAnchor === 'function' ? verticalAnchor() : verticalAnchor);

  function findRects() {
    if (typeof document === 'undefined') return { widthRect: null, bodyRect: null };
    const pickVisible = (els) => {
      for (const el of els) {
        if (!el) continue;
        const r = el.getBoundingClientRect();
        if (r.width > 120 && r.height > 80) return r;
      }
      return null;
    };
    const widthRect = pickVisible([
      document.querySelector('.fss-shell-viewport'),
      document.querySelector('.fss-acc-page .fss-kv-card'),
      document.querySelector('.fss-shell-root'),
      ...document.querySelectorAll('.fss-adv-shunt'),
      document.getElementById('FormTitle'),
      document.querySelector('table.FormTitle'),
    ]);
    const bodyRect = pickVisible([
      document.querySelector('.fss-shell-root'),
      document.querySelector('.fss-shell-viewport'),
      ...document.querySelectorAll('.fss-adv-shunt'),
      document.getElementById('FormTitle'),
      document.querySelector('table.FormTitle'),
    ]) || widthRect;
    return { widthRect, bodyRect };
  }

  function updateModalPosition() {
    if (typeof window === 'undefined' || !isOpenGetter()) return;
    const vw = window.innerWidth;
    const vh = window.innerHeight;
    const anchor = resolveAnchor();
    const { widthRect, bodyRect } = findRects();
    const modalEl = modalRef.value;

    const baseW = resolveNum(fallbackWidth, 740);
    let targetW = matchViewportWidth && widthRect && horizontalAlign === 'plugin'
      ? Math.round(widthRect.width)
      : baseW;
    if (maxWidth > 0) targetW = Math.min(targetW, maxWidth);
    const mw = Math.max(280, Math.min(targetW, vw - 24));
    const maxH = Math.max(240, Math.min(Math.round(vh * maxHeightRatio), vh - 24));
    const mh = modalEl ? Math.min(modalEl.offsetHeight || 500, maxH) : Math.min(500, maxH);

    const sizeStyle = applyWidth ? { width: `${mw}px` } : { maxWidth: `${mw}px` };

    // Compute horizontal center: plugin main content column (<= 760px) vs full viewport (> 760px)
    let leftStyle;
    if (horizontalAlign === 'page' || !bodyRect) {
      leftStyle = '50%';
    } else {
      const hRef = widthRect || bodyRect;
      const actualW = !applyWidth && modalEl && modalEl.offsetWidth > 0 ? Math.min(modalEl.offsetWidth, mw) : mw;
      let cx = hRef.left + hRef.width / 2;
      cx = Math.max(actualW / 2 + 12, Math.min(vw - actualW / 2 - 12, cx));
      leftStyle = `${Math.round(cx)}px`;
    }

    if (anchor === 'top') {
      // Pin top edge stably so switching tabs or advancing wizard steps never causes vertical jump
      const visTop = bodyRect ? Math.max(bodyRect.top, 12) : 20;
      const topLimit = Math.max(20, Math.round(vh * maxTopRatio));
      const topPx = horizontalAlign === 'page' || !bodyRect
        ? Math.round(Math.max(20, Math.min(48, topLimit)))
        : Math.round(Math.max(20, Math.min(visTop + topOffset, topLimit)));
      const availH = Math.max(240, Math.min(maxH, vh - topPx - 20));
      const wantFixedH = resolveNum(fixedHeight, 0);
      const heightStyle = applyWidth
        ? (wantFixedH > 0
          ? { height: `${Math.min(wantFixedH, availH)}px`, maxHeight: `${availH}px` }
          : { maxHeight: `${availH}px` })
        : {};
      modalStyle.value = {
        ...sizeStyle,
        ...heightStyle,
        left: leftStyle,
        top: `${topPx}px`,
        transform: 'translateX(-50%)',
      };
      return;
    }

    const wantFixedH = resolveNum(fixedHeight, 0);
    const centerHeightStyle = applyWidth && wantFixedH > 0
      ? { height: `${Math.min(wantFixedH, maxH)}px`, maxHeight: `${maxH}px` }
      : {};
    const effectiveMh = wantFixedH > 0 ? Math.min(wantFixedH, maxH) : mh;

    if (horizontalAlign === 'page' || !bodyRect) {
      modalStyle.value = {
        ...sizeStyle,
        ...centerHeightStyle,
        left: leftStyle,
        top: '50%',
        transform: 'translate(-50%, -50%)',
      };
      return;
    }

    const visTop = Math.max(bodyRect.top, 12);
    const visBottom = Math.min(bodyRect.bottom, vh - 12);
    let cy = visBottom > visTop ? (visTop + visBottom) / 2 : vh / 2;
    cy = Math.max(effectiveMh / 2 + 12, Math.min(vh - effectiveMh / 2 - 12, cy));

    modalStyle.value = {
      ...sizeStyle,
      ...centerHeightStyle,
      left: leftStyle,
      top: `${Math.round(cy)}px`,
      transform: 'translate(-50%, -50%)',
    };
  }

  function syncResizeObserver() {
    if (typeof ResizeObserver === 'undefined') return;
    if (resolveAnchor() === 'top') {
      if (resizeObs) {
        resizeObs.disconnect();
        resizeObs = null;
      }
      return;
    }
    if (!resizeObs && modalRef.value) {
      resizeObs = new ResizeObserver(() => updateModalPosition());
      resizeObs.observe(modalRef.value);
    }
  }

  function bind() {
    if (typeof window === 'undefined') return;
    if (!listening) {
      window.addEventListener('resize', updateModalPosition);
      window.addEventListener('scroll', updateModalPosition, true);
      listening = true;
    }
    syncResizeObserver();
  }

  function unbind() {
    if (listening && typeof window !== 'undefined') {
      window.removeEventListener('resize', updateModalPosition);
      window.removeEventListener('scroll', updateModalPosition, true);
      listening = false;
    }
    if (resizeObs) {
      resizeObs.disconnect();
      resizeObs = null;
    }
  }

  watch(
    isOpenGetter,
    async (open) => {
      if (open) {
        updateModalPosition();
        await nextTick();
        bind();
        updateModalPosition();
      } else {
        unbind();
      }
    },
    { immediate: true }
  );

  if (typeof watchSources === 'function' || (Array.isArray(watchSources) && watchSources.length > 0)) {
    watch(watchSources, async () => {
      if (!isOpenGetter()) return;
      await nextTick();
      syncResizeObserver();
      updateModalPosition();
    });
  }

  onBeforeUnmount(unbind);

  return { modalStyle, updateModalPosition };
}
