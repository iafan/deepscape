// Link-hover status bridge. See Deepscape/LinkHoverBridge.swift for the header and the native
// handler. Loaded from the bundle via JSPreprocessor (no debug regions).
(function () {
  // One delegated listener set per frame. mouseover/out bubble, so a single pair on the
  // document catches every link without per-element wiring, and survives DOM churn.
  var last;
  function post(href) {
    if (href === last) return;             // collapse repeats from nested spans
    last = href;
    try { window.webkit.messageHandlers.linkHover.postMessage(href == null ? null : href); } catch (e) {}
  }
  function linkFor(node) {
    var a = node && node.closest ? node.closest('a[href]') : null;
    if (!a) return null;
    // `a.href` is the browser-resolved absolute URL (honors <base> and relative paths).
    // Skip pure in-page anchors and javascript: so the bar doesn't flicker on them.
    var h = a.href || '';
    if (!h || h.charAt(0) === '#' || h.indexOf('javascript:') === 0) return null;
    return h;
  }
  document.addEventListener('mouseover', function (e) { post(linkFor(e.target)); }, true);
  document.addEventListener('mouseout', function (e) {
    // Leaving a link for a non-link clears; moving link→link is handled by mouseover.
    if (!linkFor(e.relatedTarget)) post(null);
  }, true);
  // Keyboard focus mirrors hover, matching real browsers' status bar.
  document.addEventListener('focusin', function (e) { post(linkFor(e.target)); }, true);
  document.addEventListener('focusout', function () { post(null); }, true);
  // A scrolled/hidden/unloaded page must not leave a stale URL pinned.
  window.addEventListener('scroll', function () { post(null); }, true);
  document.addEventListener('visibilitychange', function () { if (document.hidden) post(null); });
  window.addEventListener('pagehide', function () { post(null); });
})();
