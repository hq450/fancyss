import { nextTick, onBeforeUnmount, ref, watch } from 'vue';

/**
 * Keep a teleported modal aligned horizontally with the fancyss plugin viewport
 * (matching AccountSettings .fss-kv-card width and left/right edges) and
 * vertically centered within the visible fancyss plugin body (.fss-shell-root),
 * instead of the raw browser window that includes the ASUS left sidebar.
 */
export function usePluginModalPosition(isOpenGetter, modalRef, options = {}) {
  const {
    fallbackWidth = 740,
    matchViewportWidth = true,
    applyWidth = true,
    maxWidth = 0,
    maxHeightRatio = 0.90,
    verticalAnchor = 'center', // 'center' | 'top' (fixed top anchor prevents vertical jump across tabs)
    topOffset = 20,
    maxTopRatio = 0.12,
    watchSources = null,
  } = options;

  const modalStyle = ref({});
  let listening = false;
  let resizeObs = null;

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
    const { widthRect, bodyRect } = findRects();
    const modalEl = modalRef.value;

    let targetW = matchViewportWidth && widthRect
      ? Math.round(widthRect.width)
      : fallbackWidth;
    if (maxWidth > 0) targetW = Math.min(targetW, maxWidth);
    const mw = Math.max(280, Math.min(targetW, vw - 24));
    const maxH = Math.max(240, Math.min(Math.round(vh * maxHeightRatio), vh - 24));
    const mh = modalEl ? Math.min(modalEl.offsetHeight || 500, maxH) : Math.min(500, maxH);

    const sizeStyle = applyWidth ? { width: `${mw}px` } : { maxWidth: `${mw}px` };

    if (!bodyRect) {
      if (verticalAnchor === 'top') {
        const topPx = Math.round(Math.max(20, Math.min(48, vh * maxTopRatio)));
        modalStyle.value = {
          ...sizeStyle,
          left: '50%',
          top: `${topPx}px`,
          ...(applyWidth ? { maxHeight: `${Math.max(240, vh - topPx - 20)}px` } : {}),
          transform: 'translateX(-50%)',
        };
        return;
      }
      modalStyle.value = {
        ...sizeStyle,
        left: '50%',
        top: '50%',
        transform: 'translate(-50%, -50%)',
      };
      return;
    }

    const hRef = widthRect || bodyRect;
    const visTop = Math.max(bodyRect.top, 12);
    const visBottom = Math.min(bodyRect.bottom, vh - 12);
    const actualW = !applyWidth && modalEl && modalEl.offsetWidth > 0 ? Math.min(modalEl.offsetWidth, mw) : mw;

    let cx = hRef.left + hRef.width / 2;
    cx = Math.max(actualW / 2 + 12, Math.min(vw - actualW / 2 - 12, cx));

    if (verticalAnchor === 'top') {
      // Anchor top edge cleanly inside visible plugin body; independent of modal height so tab switches never jump
      const topPx = Math.round(Math.max(20, Math.min(visTop + topOffset, vh * maxTopRatio)));
      const availH = Math.max(240, vh - topPx - 20);
      modalStyle.value = {
        ...sizeStyle,
        left: `${Math.round(cx)}px`,
        top: `${topPx}px`,
        ...(applyWidth ? { maxHeight: `${Math.min(maxH, availH)}px` } : {}),
        transform: 'translateX(-50%)',
      };
      return;
    }

    let cy = visBottom > visTop ? (visTop + visBottom) / 2 : vh / 2;
    cy = Math.max(mh / 2 + 12, Math.min(vh - mh / 2 - 12, cy));

    modalStyle.value = {
      ...sizeStyle,
      left: `${Math.round(cx)}px`,
      top: `${Math.round(cy)}px`,
      transform: 'translate(-50%, -50%)',
    };
  }

  function bind() {
    if (typeof window === 'undefined') return;
    if (!listening) {
      window.addEventListener('resize', updateModalPosition);
      window.addEventListener('scroll', updateModalPosition, true);
      listening = true;
    }
    if (verticalAnchor !== 'top' && !resizeObs && typeof ResizeObserver !== 'undefined' && modalRef.value) {
      resizeObs = new ResizeObserver(() => updateModalPosition());
      resizeObs.observe(modalRef.value);
    }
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

  if (typeof watchSources === 'function') {
    watch(watchSources, async () => {
      if (!isOpenGetter()) return;
      await nextTick();
      updateModalPosition();
    });
  }

  onBeforeUnmount(unbind);

  return { modalStyle, updateModalPosition };
}
