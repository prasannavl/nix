/**
 * Supply trigger geometry in browsers without CSS anchor positioning.
 * An already-open native popover keeps its position when the app adopts it.
 * @param {HTMLElement} anchor
 * @param {HTMLElement} panel
 */
export function observePopoverPosition(anchor, panel) {
  const view = anchor.ownerDocument.defaultView;
  if (!view || view.CSS?.supports('(top: anchor(bottom)) and (position-anchor: --popover-invoker)')) return;

  function position() {
    const rect = anchor.getBoundingClientRect();
    panel.style.setProperty('--popover-anchor-left', rect.left + 'px');
    panel.style.setProperty('--popover-anchor-bottom', rect.bottom + 'px');
  }
  const opening = event => { if (event.newState === 'open') position(); };
  const reposition = () => { if (panel.matches(':popover-open')) position(); };
  // The native trigger may already have opened the panel before hydration.
  reposition();
  panel.addEventListener('beforetoggle', opening);
  view.addEventListener('resize', reposition);
  view.addEventListener('scroll', reposition, true);
  return () => {
    panel.removeEventListener('beforetoggle', opening);
    view.removeEventListener('resize', reposition);
    view.removeEventListener('scroll', reposition, true);
  };
}
