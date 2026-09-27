// Named link targets. See Deepscape/NamedTargetBridge.swift for the header and the native
// handler. Loaded from the bundle via JSPreprocessor; the APP_PAGE region is kept only in a
// plugin app's page.
(function () {
  var handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.namedTarget;
  if (!handler) return;
  // Any page gets <a target>; a trusted page also gets window.open(), with its placement features.
  // This only decides what to intercept — the native handler re-checks both.
  var trusted = location.protocol === 'deepscape:' || location.protocol === 'file:';
  //#if APP_PAGE
  trusted = true;
  //#endif

  // A name the page resolves itself stays with the page: the reserved `_…` keywords, and the
  // names of its own frames.
  function isNamedTarget(name) {
    if (typeof name !== 'string' || name === '' || name.charAt(0) === '_') return false;
    var frames = document.querySelectorAll('iframe[name], frame[name]');
    for (var i = 0; i < frames.length; i++) {
      if (frames[i].name === name) return false;
    }
    return true;
  }

  // The absolute URL when a pane can show it; null for a scheme that hands off to another app
  // (mailto:, zoommtg:), which the page's own navigation prompts for. Only a trusted page may
  // open local files and apps in a pane.
  var paneSchemes = trusted ? /^(https?|file|deepscape):$/ : /^https?:$/;
  function paneURL(href) {
    var u;
    try { u = new URL(href, document.baseURI); } catch (e) { return null; }
    return paneSchemes.test(u.protocol) ? u.href : null;
  }

  function post(url, name, features, via) {
    handler.postMessage({ url: url, name: name, features: features || '', via: via });
  }

  // On window, in the bubble phase, so the page's own click handlers run first and a link
  // they cancel stays cancelled. Modified and non-primary clicks keep their new-tab meaning.
  window.addEventListener('click', function (e) {
    if (e.defaultPrevented || e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
    var a = e.target && e.target.closest ? e.target.closest('a[href], area[href]') : null;
    if (!a || a.hasAttribute('download')) return;
    var base = document.querySelector('base[target]');
    var name = a.getAttribute('target') || (base ? base.getAttribute('target') : '');
    if (!isNamedTarget(name)) return;
    var url = paneURL(a.href);
    if (!url) return;
    e.preventDefault();
    post(url, name, '', 'link');
  });

  if (!trusted) return;

  // window.open(url, name) on a named target returns null: the target is another pane, which
  // the page can't script. Everything else — no name, `_blank`, a popup with no URL — keeps
  // the native behavior.
  var nativeOpen = window.open;
  window.open = function (url, name, features) {
    var target = name == null ? '' : String(name);
    var resolved = url == null || url === '' ? null : paneURL(String(url));
    if (!isNamedTarget(target) || !resolved) return nativeOpen.apply(window, arguments);
    post(resolved, target, features == null ? '' : String(features), 'open');
    return null;
  };
})();
