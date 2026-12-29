// Pointer sorting for device headers, rules and outbounds. Keep clicks native
// until the pointer moves; commit a single index change only on a valid drop.
const rows = new WeakMap();
let active = null;

function eligible(e, row) {
  const opt = rows.get(row);
  const bar = opt.bar ? row.querySelector(opt.bar) : row;
  if (opt.disabled || !bar?.contains(e.target)) return false;
  const button = e.target.closest('button, a, select, input, textarea, [role="menu"]');
  return !button || button.matches('.fss-strip-main, .fss-rule-name');
}

function peers(row) {
  const { group } = rows.get(row);
  return Array.from(row.parentElement.children).filter(el =>
    rows.get(el)?.group === group && !rows.get(el).disabled
  );
}

function onKey(e) {
  if (!e.altKey || !['ArrowUp', 'ArrowDown'].includes(e.key) || !eligible(e, e.currentTarget)) return;
  const row = e.currentTarget;
  const list = peers(row);
  const target = list[list.indexOf(row) + (e.key === 'ArrowUp' ? -1 : 1)];
  if (target) {
    e.preventDefault();
    const { index, move } = rows.get(row);
    move({ from: index, to: rows.get(target).index });
  }
}

function scrollParent(el) {
  for (let p = el.parentElement; p; p = p.parentElement) {
    if (p.scrollHeight > p.clientHeight && /^(auto|scroll)$/.test(getComputedStyle(p).overflowY)) return p;
  }
  return document.scrollingElement;
}

function floatRow(source) {
  const floating = document.createElement('div');
  floating.className = 'fss-modal-portal fss-sort-float';
  floating.dataset.fssSkin = source.closest('.fss-adv-shunt').dataset.fssSkin;
  floating.inert = true;
  floating.setAttribute('aria-hidden', 'true');
  const copy = source.cloneNode(true);
  copy.removeAttribute('id');
  copy.querySelectorAll('[id]').forEach(n => n.removeAttribute('id'));
  copy.querySelectorAll('[role="menu"]').forEach(n => n.remove());
  floating.style.width = source.getBoundingClientRect().width + 'px';
  floating.appendChild(copy);
  document.body.appendChild(floating);
  return floating;
}

// The click synthesized after pointerup/touchend may be retargeted to the list itself.
// Disarm on the very next press, so quick subsequent clicks still work.
function suppressDropClick(pointerId) {
  const clear = () => {
    window.removeEventListener('click', swallow, true);
    window.removeEventListener('pointerdown', clear, true);
    window.removeEventListener('touchstart', clear, true);
    clearTimeout(timer);
  };
  function swallow(e) {
    if (e.detail === 0 || (pointerId != null && e.pointerId > 0 && e.pointerId !== pointerId)) return;
    e.preventDefault();
    e.stopImmediatePropagation();
    clear();
  }
  const timer = setTimeout(clear, 450);
  window.addEventListener('click', swallow, true);
  window.addEventListener('pointerdown', clear, true);
  window.addEventListener('touchstart', clear, true);
}

function findTouch(list, id) {
  for (let i = 0; i < list.length; i++) {
    if (list[i].identifier === id) return list[i];
  }
  return null;
}

function press(e) {
  const row = e.currentTarget;
  if (active || !e.isPrimary || e.button !== 0 || !eligible(e, row)) return;
  const opt = rows.get(row);
  // Long-press touch sorting is handled by touchPress() so native scrolling stays smooth.
  if (e.pointerType === 'touch') {
    if (opt.touchMode === 'longpress') return;
    // Keep native vertical scrolling outside the device name, rule grip or outbound title.
    if (!e.target.closest('[data-fss-grip], [data-fss-touch-drag]')) return;
  }
  const list = peers(row);
  if (list.length < 2) return;
  const source = opt.bar ? row.querySelector(opt.bar) : row;
  const bounds = source.getBoundingClientRect();
  const scroll = scrollParent(row);
  let x = e.clientX, y = e.clientY, ghost, marker, raf;

  function place() {
    ghost.style.transform = 'translate3d(' + (bounds.left + x - e.clientX) + 'px,' +
      (bounds.top + y - e.clientY) + 'px,0)';
    const next = list.find(el => {
      const rect = el.getBoundingClientRect();
      return y >= rect.top - 4 && y <= rect.bottom + 4 && x >= rect.left - 8 && x <= rect.right + 8;
    });
    if (marker === next) return;
    marker?.classList.remove('fss-insert-before', 'fss-insert-after');
    marker = next;
    if (marker && marker !== row) {
      marker.classList.add(rows.get(marker).index < opt.index ? 'fss-insert-before' : 'fss-insert-after');
    }
  }

  function pan() {
    const edge = scroll === document.scrollingElement ? {top: 0, bottom: innerHeight} : scroll.getBoundingClientRect();
    const gap = Math.max(0, edge.top) + 48 - y;
    const delta = gap > 0 ? -gap : Math.max(0, y - Math.min(innerHeight, edge.bottom) + 48);
    if (delta) {
      const old = scroll.scrollTop;
      scroll.scrollTop += Math.max(-18, Math.min(18, Math.round(delta / 3)));
      if (old !== scroll.scrollTop) place();
    }
    raf = requestAnimationFrame(pan);
  }

  function drag(ev) {
    if (ev.pointerId !== e.pointerId) return;
    x = ev.clientX;
    y = ev.clientY;
    if (!ghost) {
      if (Math.hypot(x - e.clientX, y - e.clientY) < 6) return;
      if (ev.buttons && row.setPointerCapture) {
        // The OS can cancel a touch before a queued move reaches the page.
        try { row.setPointerCapture(ev.pointerId); } catch { cancel(); return; }
      }
      ghost = floatRow(source);
      row.classList.add('fss-sort-source');
      raf = requestAnimationFrame(pan);
    }
    ev.preventDefault();
    place();
  }

  function cancel() {
    if (ghost) {
      cancelAnimationFrame(raf);
      marker?.classList.remove('fss-insert-before', 'fss-insert-after');
      row.classList.remove('fss-sort-source');
      ghost.remove();
      suppressDropClick(e.pointerId);
    }
    window.removeEventListener('pointermove', drag, true);
    window.removeEventListener('pointerup', drop, true);
    window.removeEventListener('pointercancel', abort, true);
    window.removeEventListener('keydown', escape, true);
    window.removeEventListener('blur', cancel);
    active = null;
    if (row.hasPointerCapture?.(e.pointerId)) row.releasePointerCapture(e.pointerId);
  }
  function abort(ev) { if (ev.pointerId === e.pointerId) cancel(); }
  function escape(ev) { if (ev.key === 'Escape') cancel(); }
  function drop(ev) {
    if (ev.pointerId !== e.pointerId) return;
    if (ghost) {
      x = ev.clientX;
      y = ev.clientY;
      place();
    }
    cancel();
    if (marker && marker !== row && rows.has(marker) && rows.get(row)?.index === opt.index) {
      opt.move({ from: opt.index, to: rows.get(marker).index });
    }
  }
  active = { list, cancel };
  window.addEventListener('pointermove', drag, true);
  window.addEventListener('pointerup', drop, true);
  window.addEventListener('pointercancel', abort, true);
  window.addEventListener('keydown', escape, true);
  window.addEventListener('blur', cancel);
}

// Long-press touch sorting (used by node cards): quick vertical/horizontal swipes keep
// 100% native scrolling; holding stationary for ~300ms lifts the card and locks scroll.
function touchPress(e) {
  const row = e.currentTarget;
  const opt = rows.get(row);
  if (!opt || opt.touchMode !== 'longpress' || active || !e.touches || e.touches.length !== 1 || !eligible(e, row)) return;
  const list = peers(row);
  if (list.length < 2) return;
  const source = opt.bar ? row.querySelector(opt.bar) : row;
  const scroll = scrollParent(row);
  const firstTouch = e.touches[0];
  const touchId = firstTouch.identifier;
  const delayMs = typeof opt.touchDelay === 'number' && opt.touchDelay > 0 ? opt.touchDelay : 300;
  let startX = firstTouch.clientX, startY = firstTouch.clientY;
  let x = startX, y = startY;
  let bounds = null, ghost = null, marker = null, raf = 0, armed = false, holdTimer = null;

  function place() {
    if (!ghost || !bounds) return;
    ghost.style.transform = 'translate3d(' + (bounds.left + x - startX) + 'px,' +
      (bounds.top + y - startY) + 'px,0)';
    const next = list.find(el => {
      const rect = el.getBoundingClientRect();
      return y >= rect.top - 4 && y <= rect.bottom + 4 && x >= rect.left - 8 && x <= rect.right + 8;
    });
    if (marker === next) return;
    marker?.classList.remove('fss-insert-before', 'fss-insert-after');
    marker = next;
    if (marker && marker !== row) {
      marker.classList.add(rows.get(marker).index < opt.index ? 'fss-insert-before' : 'fss-insert-after');
    }
  }

  function pan() {
    const edge = scroll === document.scrollingElement ? {top: 0, bottom: innerHeight} : scroll.getBoundingClientRect();
    const gap = Math.max(0, edge.top) + 48 - y;
    const delta = gap > 0 ? -gap : Math.max(0, y - Math.min(innerHeight, edge.bottom) + 48);
    if (delta) {
      const old = scroll.scrollTop;
      scroll.scrollTop += Math.max(-18, Math.min(18, Math.round(delta / 3)));
      if (old !== scroll.scrollTop) place();
    }
    raf = requestAnimationFrame(pan);
  }

  function blockContextMenu(ev) {
    ev.preventDefault();
  }

  function onScrollBeforeArm() {
    if (!armed) cancel();
  }

  function arm() {
    holdTimer = null;
    if (!active || active.cancel !== cancel) return;
    armed = true;
    window.removeEventListener('scroll', onScrollBeforeArm, true);
    bounds = source.getBoundingClientRect();
    startX = x;
    startY = y;
    ghost = floatRow(source);
    ghost.classList.add('is-touch-lifted');
    row.classList.add('fss-sort-source');
    place();
    raf = requestAnimationFrame(pan);
    try { if (typeof navigator !== 'undefined' && typeof navigator.vibrate === 'function') navigator.vibrate(15); } catch {}
  }

  function onTouchMove(ev) {
    if (ev.touches.length > 1) { cancel(); return; }
    const t = findTouch(ev.touches, touchId);
    if (!t) return;
    x = t.clientX;
    y = t.clientY;
    if (!armed) {
      if (Math.hypot(x - startX, y - startY) > 8) cancel();
      return;
    }
    ev.preventDefault();
    place();
  }

  function cancel() {
    if (holdTimer != null) { clearTimeout(holdTimer); holdTimer = null; }
    if (ghost) {
      cancelAnimationFrame(raf);
      marker?.classList.remove('fss-insert-before', 'fss-insert-after');
      row.classList.remove('fss-sort-source');
      ghost.remove();
      ghost = null;
      suppressDropClick(null);
    }
    window.removeEventListener('touchmove', onTouchMove, { passive: false, capture: true });
    window.removeEventListener('touchend', onTouchEnd, true);
    window.removeEventListener('touchcancel', onTouchCancel, true);
    window.removeEventListener('scroll', onScrollBeforeArm, true);
    window.removeEventListener('contextmenu', blockContextMenu, true);
    window.removeEventListener('blur', cancel);
    active = null;
  }

  function onTouchCancel(ev) {
    if (findTouch(ev.changedTouches, touchId)) cancel();
  }

  function onTouchEnd(ev) {
    const t = findTouch(ev.changedTouches, touchId);
    if (!t) return;
    const wasArmed = armed;
    if (wasArmed) {
      x = t.clientX;
      y = t.clientY;
      place();
    }
    const finalMarker = marker;
    cancel();
    if (wasArmed && finalMarker && finalMarker !== row && rows.has(finalMarker) && rows.get(row)?.index === opt.index) {
      opt.move({ from: opt.index, to: rows.get(finalMarker).index });
    }
  }

  active = { list, cancel };
  // Register non-passive touchmove synchronously inside touchstart so iOS Safari allows
  // preventDefault() once long-press arms without blocking immediate scroll swipes.
  window.addEventListener('touchmove', onTouchMove, { passive: false, capture: true });
  window.addEventListener('touchend', onTouchEnd, true);
  window.addEventListener('touchcancel', onTouchCancel, true);
  window.addEventListener('scroll', onScrollBeforeArm, true);
  window.addEventListener('contextmenu', blockContextMenu, true);
  window.addEventListener('blur', cancel);
  holdTimer = setTimeout(arm, delayMs);
}

export const vReorder = {
  mounted(el, { value }) {
    el.dataset.fssSort = value.group;
    rows.set(el, value);
    el.addEventListener('pointerdown', press);
    el.addEventListener('touchstart', touchPress, { passive: true });
    el.addEventListener('keydown', onKey);
  },
  updated(el, { value }) {
    if (active?.list.includes(el) && (value.disabled || rows.get(el).index !== value.index)) active.cancel();
    rows.set(el, value);
  },
  beforeUnmount(el) {
    if (active?.list.includes(el)) active.cancel();
    el.removeEventListener('pointerdown', press);
    el.removeEventListener('touchstart', touchPress, { passive: true });
    el.removeEventListener('keydown', onKey);
    rows.delete(el);
  },
};
