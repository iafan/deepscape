// `window.deepscape.surfaces` on a plugin app's page: the panes the page owns. See
// Deepscape/OwnedSurfaces/OwnedSurfacesBridge.swift for the native side, which re-checks every
// request. Injected only into app pages, main frame only.
(function () {
  var native = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.ownedSurfaces;
  if (!native) return;

  // This page's handles, by key — one per key, so opening a key twice yields the same object.
  var handles = new Map();

  function send(op, fields) {
    return native.postMessage(Object.assign({ op: op }, fields));
  }

  function OwnedSurface(key, url, shown) {
    this.key = key;
    // The pane's page, kept current by `load` events.
    this.url = url;
    // Whether a window shows the pane, kept current by `shown` and `hidden` events.
    this.shown = shown;
    this._listeners = new Map();
  }

  OwnedSurface.prototype = {
    // Runs the pane script's `deepscape.handle(name, …)` handler with `args`, resolving with
    // what it returns. Rejects when the pane's page has no such handler — including while it
    // loads, or when its host matches none of the app's content scripts.
    call: function (name, args) {
      return send('call', { key: this.key, name: String(name), args: JSON.stringify(args === undefined ? null : args) })
        .then(function (result) { return JSON.parse(result); });
    },
    // Shows the pane beside the app's tab: `{ split: 'right' }` (or 'left', 'above', 'below'),
    // `{ window: true }`, or a tab by default. `focus: true` gives it the keyboard. A shown pane
    // stays where it is.
    show: function (options) {
      options = options || {};
      return send('show', { key: this.key, split: options.split, window: !!options.window, focus: !!options.focus });
    },
    // Brings a shown pane to the front, giving it the keyboard. Rejects for a hidden pane.
    focus: function () {
      return send('focus', { key: this.key });
    },
    // Takes the pane off screen; it keeps running. The user closing its tab or window does the
    // same.
    hide: function () {
      return send('hide', { key: this.key });
    },
    // `message` (from the pane script's `deepscape.post`), `load` (each page load, with its
    // URL), `shown`, `hidden` or `closed`.
    on: function (type, fn) {
      if (!this._listeners.has(type)) this._listeners.set(type, new Set());
      this._listeners.get(type).add(fn);
      return this;
    },
    off: function (type, fn) {
      var set = this._listeners.get(type);
      if (set) set.delete(fn);
      return this;
    },
    navigate: function (url) {
      return send('navigate', { key: this.key, url: new URL(url, document.baseURI).href });
    },
    reload: function () {
      return send('reload', { key: this.key });
    },
    close: function () {
      return send('close', { key: this.key });
    },
    _emit: function (type, detail) {
      var set = this._listeners.get(type);
      if (!set) return;
      set.forEach(function (fn) {
        try { fn(detail); } catch (e) { setTimeout(function () { throw e; }); }
      });
    },
  };

  // The page's handle for a pane native described (`{ key, url, shown }`), made on first sight.
  function handleFor(info) {
    var handle = handles.get(info.key);
    if (!handle) {
      handle = new OwnedSurface(info.key, info.url, !!info.shown);
      handles.set(info.key, handle);
    } else {
      handle.url = info.url;
      handle.shown = !!info.shown;
    }
    return handle;
  }

  function checkKey(key, method) {
    if (typeof key !== 'string' || key === '') throw new TypeError(method + ': key must be a non-empty string');
  }

  // Getting a pane by any of these reclaims it after the page reloads (see `open`).
  var surfaces = {
    // Opens the pane named `key`, hidden, loading `url`, or reclaims the page's existing pane of
    // that key as it is — a reloaded page gets its panes back without reloading them, and `url`
    // is then ignored.
    open: function (options) {
      var key = options && options.key;
      try { checkKey(key, 'open'); } catch (e) { return Promise.reject(e); }
      var url = options.url == null ? null : new URL(options.url, document.baseURI).href;
      return send('open', { key: key, url: url }).then(handleFor);
    },
    // The page's pane named `key`, or null when it has none.
    get: function (key) {
      try { checkKey(key, 'get'); } catch (e) { return Promise.reject(e); }
      return send('get', { key: key }).then(function (info) { return info ? handleFor(info) : null; });
    },
    // All of the page's panes, ordered by key.
    list: function () {
      return send('list', {}).then(function (infos) { return infos.map(handleFor); });
    },
  };

  // Native delivers the pane's events here: a `message` as the JSON text the pane script
  // posted, a lifecycle event with an object of its details.
  Object.defineProperty(surfaces, '_dispatch', {
    value: function (key, type, data) {
      var handle = handles.get(key);
      if (!handle) return;
      if (type === 'message') return handle._emit(type, JSON.parse(data));
      if (type === 'load') handle.url = data.url;
      if (type === 'shown' || type === 'hidden') handle.shown = type === 'shown';
      if (type === 'closed') handles.delete(key);
      handle._emit(type, Object.assign({ type: type }, data));
    },
  });

  window.deepscape = Object.assign(window.deepscape || {}, { surfaces: surfaces });
  // A new page of the app: native gives this page's predecessor's panes a short window to be
  // reclaimed with `open`.
  send('attach', {});
})();
