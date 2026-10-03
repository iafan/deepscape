// The runtime of an app-owned pane, run in the app's isolated world before the app's own
// scripts. See Deepscape/OwnedSurfaces/OwnedSurfaceScripts.swift. It defines the `deepscape`
// object those scripts use — `handle` answers the owning page's `call`, `post` sends it an
// event — and reports each page load, so the owning page learns when the scripts it relies on
// are back. Only the app's world sees `deepscape` and the `ownedSurface` handler.
(function () {
  if (globalThis.deepscape) return;
  var native = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.ownedSurface;
  if (!native) return;

  var handlers = new Map();

  // `example.com` matches that host only; `*.example.com` matches it and every subdomain.
  function hostMatches(host, pattern) {
    pattern = String(pattern).toLowerCase();
    if (pattern.indexOf('*.') === 0) {
      var domain = pattern.slice(2);
      return host === domain || host.slice(-(domain.length + 1)) === '.' + domain;
    }
    return host === pattern;
  }

  var api = {
    // Answers the owning page's `call(name, args)` with `fn(args)`, awaited when it returns a
    // promise. A later `handle` with the same name replaces the earlier one.
    handle: function (name, fn) {
      if (typeof fn !== 'function') throw new TypeError('deepscape.handle: handler must be a function');
      handlers.set(String(name), fn);
    },
    // Sends `message` (anything JSON can hold) to the owning page's `on('message')` listeners.
    post: function (message) {
      native.postMessage({ type: 'message', data: JSON.stringify(message === undefined ? null : message) });
    },
  };

  // The fence around each injected script (see OwnedSurfaceScripts.load).
  Object.defineProperty(api, '_matches', {
    value: function (patterns) {
      var host = location.hostname.toLowerCase();
      return patterns.some(function (p) { return hostMatches(host, p); });
    },
  });

  // Native runs a `call` through here (callAsyncJavaScript in this world). Args and the result
  // cross as JSON text, so a value JSON can't hold fails here, with a message, rather than in
  // WebKit's conversion.
  Object.defineProperty(api, '_dispatch', {
    value: async function (name, argsJSON) {
      var fn = handlers.get(name);
      if (!fn) throw new Error('No handler for "' + name + '" on this page');
      var result = await fn(JSON.parse(argsJSON));
      return JSON.stringify(result === undefined ? null : result);
    },
  });

  globalThis.deepscape = api;
  // Posted before the app's scripts run, but they all run in this same turn, so their
  // handlers are in place by the time the owning page can react.
  native.postMessage({ type: 'load', url: location.href });
})();
