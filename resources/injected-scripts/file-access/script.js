// Local-file sandbox reporter. See Deepscape/FileAccessBridge.swift for the header and the
// native handler. Loaded from the bundle via JSPreprocessor (no debug regions).
(function () {
  if (location.protocol !== 'file:') return;
  function post(type, url) {
    try { window.webkit.messageHandlers.fileAccess.postMessage({ type: type, url: url }); } catch (err) {}
  }

  // Files the page failed to load. Load failures don't bubble, so one capturing listener on the
  // window sees them all, including elements added after the page loaded. The address is a
  // media element's chosen source, else the `src` of an image, script, <source> or <track>, the
  // `href` of a stylesheet, or an <object>'s data.
  var reported = {};
  window.addEventListener('error', function (e) {
    var el = e.target;
    if (!el || el === window || !el.tagName) return;
    var url = el.currentSrc || el.src || el.href || el.data || '';
    if (typeof url !== 'string' || url.indexOf('file:') !== 0 || reported[url]) return;
    reported[url] = true;
    post('blocked', url);
  }, true);

  // A plain click on a link to a local file outside the page's folder. WebKit drops such a
  // navigation inside the page's process, before the app is asked about it, so the app takes
  // it over here and decides itself. A click the page handled, or one meant for a new tab,
  // window or download, is left alone.
  var folder = decodeURIComponent(location.pathname.slice(0, location.pathname.lastIndexOf('/') + 1));
  window.addEventListener('click', function (e) {
    if (e.defaultPrevented || e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
    var a = e.target && e.target.closest ? e.target.closest('a[href]') : null;
    if (!a || a.hasAttribute('download')) return;
    var target = a.target;
    if (target && target !== '_self' && target !== '_top' && target !== '_parent') return;
    var url;
    try { url = new URL(a.href); } catch (err) { return; }
    if (url.protocol !== 'file:' || decodeURIComponent(url.pathname).indexOf(folder) === 0) return;
    e.preventDefault();
    post('link', url.href);
  });
})();
