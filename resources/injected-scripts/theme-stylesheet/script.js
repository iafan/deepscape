// Live theme stylesheet. See Deepscape/ThemeStylesheet.swift for the header and
// ThemeStylesheetController for the native side. Runs in the isolated
// `DeepscapeThemeStylesheet` world, in every frame, at document end.
(function () {
  var THEME = /^deepscape:\/\/theme\.css\/?(?:[?#]|$)/;

  // Links to theme.css already replaced by a newer copy still loading. Skipped by a
  // later refresh, so a quick run of changes swaps only the newest link each time
  // and one link is left once they load.
  var superseded = new WeakSet();

  function themeLinks() {
    return Array.prototype.filter.call(
      document.querySelectorAll('link[rel~="stylesheet"][href]'),
      function (link) { return THEME.test(link.href) && !superseded.has(link); });
  }

  // Re-fetches each theme.css link as `deepscape://theme.css?v=<version>`: the new URL
  // misses WebKit's cache, and Deepscape serves it ignoring the query. The fresh link
  // is added beside the old one, which is removed only once the fresh one loads, so
  // the page never shows unstyled.
  window.__dsThemeRefresh = function (version) {
    themeLinks().forEach(function (old) {
      var fresh = old.cloneNode(false);
      fresh.href = 'deepscape://theme.css?v=' + version;
      fresh.addEventListener('load', function () { old.remove(); });
      fresh.addEventListener('error', function () {
        superseded.delete(old);
        fresh.remove();
      });
      superseded.add(old);
      old.after(fresh);
    });
  };

  // Only a frame that links theme.css registers, so native refreshes just those.
  if (themeLinks().length) {
    try { window.webkit.messageHandlers.themeStylesheet.postMessage('register'); } catch (e) {}
  }
})();
