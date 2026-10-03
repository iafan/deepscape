// Renders one session's banner: a string of text in the tab's font, size and
// colors, running up the page from its bottom-left corner (see banner.css).
//
// The session state arrives embedded in the page (`window.BANNER.state`), then
// as `{ type: 'state', state, query }` messages Deepscape posts to this window
// whenever the tab's settings change. The page writes `query` into its own URL,
// so a reload keeps the new settings.
(() => {
  const root = document.documentElement.style;
  const banner = document.getElementById('banner');

  // Sets a --banner-* variable to `value`, or removes it — falling back to the
  // theme — when `value` is empty or not valid CSS for `property`, so a mistyped
  // color (from a hand-edited config) shows the theme's rather than an unstyled page.
  function setVar(name, property, value) {
    if (value && CSS.supports(property, value)) root.setProperty(name, value);
    else root.removeProperty(name);
  }

  function render(state) {
    setVar('--banner-background', 'background-color', state.background);
    setVar('--banner-color', 'color', state.color);
    // The font is always a theme font role (`resolve` in state.go defaults it to
    // "regular"), naming the family theme.css defines for it, which follows
    // Settings → Typography live.
    root.setProperty('--banner-font', `var(--deepscape-font-${state.font})`);
    root.setProperty('--banner-size', `${state.size}px`);
    root.setProperty('--banner-x', `${state.xOffset}px`);
    root.setProperty('--banner-y', `${state.yOffset}px`);
    banner.textContent = state.text;
  }

  addEventListener('message', e => {
    // Deepscape posts into this window itself; ignore anything else.
    if (e.source !== window || !e.data || e.data.type !== 'state') return;
    history.replaceState(history.state, '', '?' + e.data.query);
    render(e.data.state);
  });

  render(window.BANNER.state);
})();
