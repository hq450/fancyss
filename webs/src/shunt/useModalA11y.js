// Lightweight modal accessibility helper: Esc close, focus trap, and focus restoration.
import { watch, nextTick, onBeforeUnmount } from 'vue';

// Teleported dialogs share document listeners. Only the upper dialog may
// handle Escape and Tab, including when the guide opens over an editor.
const dialogStack = [];
const FOCUSABLE_SEL =
  'button:not([disabled]), [href], input:not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])';

export function useModalA11y(isOpenGetter, containerRef, onClose) {
  let prevFocused = null;
  let bound = false;

  function onKeyDown(e) {
    if (!isOpenGetter() || dialogStack[dialogStack.length - 1] !== onKeyDown) return;
    if (e.key === 'Escape') {
      e.preventDefault();
      e.stopPropagation();
      onClose?.();
      return;
    }
    if (e.key === 'Tab' && containerRef.value) {
      const nodes = Array.from(containerRef.value.querySelectorAll(FOCUSABLE_SEL)).filter(
        (el) => el.offsetParent !== null
      );
      if (!nodes.length) return;
      const first = nodes[0];
      const last = nodes[nodes.length - 1];
      if (e.shiftKey) {
        if (document.activeElement === first || !containerRef.value.contains(document.activeElement)) {
          e.preventDefault();
          last.focus();
        }
      } else if (document.activeElement === last || !containerRef.value.contains(document.activeElement)) {
        e.preventDefault();
        first.focus();
      }
    }
  }

  function bind() {
    if (bound || typeof document === 'undefined') return;
    dialogStack.push(onKeyDown);
    document.addEventListener('keydown', onKeyDown, true);
    bound = true;
  }

  function unbind() {
    if (!bound || typeof document === 'undefined') return;
    document.removeEventListener('keydown', onKeyDown, true);
    const at = dialogStack.indexOf(onKeyDown);
    if (at !== -1) dialogStack.splice(at, 1);
    bound = false;
  }

  watch(
    isOpenGetter,
    async (open, wasOpen) => {
      if (open) {
        if (typeof document !== 'undefined') {
          prevFocused = document.activeElement instanceof HTMLElement ? document.activeElement : null;
        }
        bind();
        await nextTick();
        if (containerRef.value && dialogStack[dialogStack.length - 1] === onKeyDown) {
          const first = containerRef.value.querySelector(FOCUSABLE_SEL);
          if (first && typeof first.focus === 'function') {
            first.focus();
          } else {
            containerRef.value.focus?.();
          }
        }
      } else if (wasOpen) {
        const restore = dialogStack[dialogStack.length - 1] === onKeyDown;
        unbind();
        if (restore && prevFocused?.isConnected && typeof prevFocused.focus === 'function') {
          prevFocused.focus();
        }
        prevFocused = null;
      }
    },
    { immediate: true }
  );

  onBeforeUnmount(() => {
    unbind();
  });
}
