// Web Notifications API polyfill. See Deepscape/NotificationAPIBridge.swift for the header and
// the native handler, and docs/internal/notifications-api-bridge.md. Loaded from the bundle via
// JSPreprocessor (no debug regions).
(function() {
    if (window.Notification && window.Notification.__deepscape) return;
    // Secure contexts only (native side enforces this too).
    if (!window.isSecureContext) return;
    var mh = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.notificationAPI;
    if (!mh) return;

    function post(msg) { return mh.postMessage(msg); }

    var permission = 'default';
    // Live instances by id, so native can dispatch click/close/show back to the right one.
    var instances = {};

    // Ask native for this origin's stored decision (async — the getter returns the cached
    // value until this lands, which matches how a fresh, undecided origin already reads).
    post({ action: 'queryPermission' }).then(function(res) {
        if (res && res.permission) permission = res.permission;
    }).catch(function() {});

    function uid() {
        return 'n-' + Date.now().toString(36) + '-' + Math.random().toString(36).slice(2);
    }

    function requestPermission(callback) {
        var p = post({ action: 'requestPermission' }).then(function(res) {
            permission = (res && res.permission) || 'default';
            if (typeof callback === 'function') callback(permission);
            return permission;
        });
        // Support both the callback and Promise forms.
        return callback ? undefined : p;
    }

    function Notification(title, options) {
        options = options || {};
        this.title = String(title == null ? '' : title);
        this.body = options.body || '';
        this.icon = options.icon || '';
        this.tag = options.tag || '';
        this.data = options.data;
        this.lang = options.lang || '';
        this.dir = options.dir || 'auto';
        this.onclick = null;
        this.onshow = null;
        this.onclose = null;
        this.onerror = null;
        this._id = uid();
        this._listeners = {};
        instances[this._id] = this;

        var self = this;
        post({ action: 'show', id: this._id, title: this.title, options: options })
            .then(function(res) {
                var granted = res && res.permission === 'granted';
                self._dispatch(granted ? 'show' : 'error');
                if (!granted) delete instances[self._id];
            })
            .catch(function() { self._dispatch('error'); });
    }

    Notification.prototype.close = function() {
        post({ action: 'close', id: this._id }).catch(function() {});
        this._dispatch('close');
        delete instances[this._id];
    };

    Notification.prototype.addEventListener = function(type, fn) {
        (this._listeners[type] = this._listeners[type] || []).push(fn);
    };

    Notification.prototype.removeEventListener = function(type, fn) {
        var list = this._listeners[type];
        if (!list) return;
        this._listeners[type] = list.filter(function(f) { return f !== fn; });
    };

    Notification.prototype._dispatch = function(type) {
        var evt;
        try { evt = new Event(type); } catch (e) { evt = { type: type }; }
        try { evt.target = this; } catch (e) {}
        var handler = this['on' + type];
        if (typeof handler === 'function') { try { handler.call(this, evt); } catch (e) {} }
        (this._listeners[type] || []).forEach(function(fn) { try { fn.call(this, evt); } catch (e) {} }, this);
    };

    Object.defineProperty(Notification, 'permission', {
        get: function() { return permission; },
        enumerable: true
    });
    Notification.requestPermission = requestPermission;
    Notification.maxActions = 0;
    Notification.__deepscape = true;

    // Native → page: dispatch an event to a live instance (e.g. a banner click).
    window.__dsNotify = {
        _emit: function(id, type) {
            var inst = instances[id];
            if (inst) inst._dispatch(type);
        }
    };

    window.Notification = Notification;
})();
