// File System Access API polyfill (showOpenFilePicker / showSaveFilePicker). See
// Deepscape/FileSystemAPIBridge.swift for the header and the native handler. Loaded from the
// bundle via JSPreprocessor; the APP_PAGE region is kept only in a plugin app's page.
(function() {
    if (window.showOpenFilePicker) return;
    // Secure contexts only (native side enforces this too).
    if (!window.isSecureContext) return;
    var mh = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.fileSystemAPI;
    if (!mh) return;

    function post(msg) { return mh.postMessage(msg); }

    function abortError() {
        return new DOMException('The user aborted a request.', 'AbortError');
    }

    // A picker must be triggered by a user gesture. Enforce only when the
    // UserActivation API is present (Safari 16.4+); older WebKit skips the check.
    function requireUserActivation() {
        if (navigator.userActivation && !navigator.userActivation.isActive) {
            throw new DOMException('Must be handling a user gesture to show a file picker.', 'SecurityError');
        }
    }

    function base64ToBytes(b64) {
        var bin = atob(b64 || '');
        var len = bin.length;
        var bytes = new Uint8Array(len);
        for (var i = 0; i < len; i++) bytes[i] = bin.charCodeAt(i);
        return bytes;
    }

    function bytesToBase64(bytes) {
        var binary = '';
        var chunk = 0x8000;
        for (var i = 0; i < bytes.length; i += chunk) {
            binary += String.fromCharCode.apply(null, bytes.subarray(i, i + chunk));
        }
        return btoa(binary);
    }

    class FileSystemWritableFileStream {
        constructor(id) {
            this._id = id;
            this._buf = new Uint8Array(0);
            this._size = 0;
            this._pos = 0;
            this._closed = false;
        }

        _ensure(capacity) {
            if (capacity <= this._buf.length) return;
            var cap = this._buf.length || 1024;
            while (cap < capacity) cap *= 2;
            var next = new Uint8Array(cap);
            next.set(this._buf.subarray(0, this._size));
            this._buf = next;
        }

        async _toBytes(data) {
            if (data == null) return new Uint8Array(0);
            if (typeof data === 'string') return new TextEncoder().encode(data);
            if (data instanceof Blob) return new Uint8Array(await data.arrayBuffer());
            if (data instanceof ArrayBuffer) return new Uint8Array(data);
            if (ArrayBuffer.isView(data)) return new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
            throw new TypeError('Unsupported write data');
        }

        _writeBytes(bytes) {
            var end = this._pos + bytes.length;
            this._ensure(end);
            if (this._pos > this._size) this._buf.fill(0, this._size, this._pos);
            this._buf.set(bytes, this._pos);
            this._pos = end;
            if (end > this._size) this._size = end;
        }

        _truncate(size) {
            this._ensure(size);
            if (size > this._size) this._buf.fill(0, this._size, size);
            this._size = size;
            if (this._pos > size) this._pos = size;
        }

        async write(data) {
            if (this._closed) throw new DOMException('Stream closed', 'InvalidStateError');
            if (data && typeof data === 'object' && !(data instanceof Blob) &&
                !(data instanceof ArrayBuffer) && !ArrayBuffer.isView(data) && 'type' in data) {
                if (data.type === 'seek') { this._pos = data.position >>> 0; return; }
                if (data.type === 'truncate') { this._truncate(data.size >>> 0); return; }
                if (data.type === 'write') {
                    if (typeof data.position === 'number') this._pos = data.position >>> 0;
                    this._writeBytes(await this._toBytes(data.data));
                    return;
                }
                throw new TypeError('Invalid write params');
            }
            this._writeBytes(await this._toBytes(data));
        }

        async seek(position) { this._pos = position >>> 0; }
        async truncate(size) { this._truncate(size >>> 0); }

        async close() {
            if (this._closed) return;
            this._closed = true;
            var res = await post({ action: 'write', id: this._id, data: bytesToBase64(this._buf.subarray(0, this._size)) });
            if (!res || !res.ok) throw new DOMException('Write failed', 'InvalidStateError');
        }

        async abort() { this._closed = true; }
    }

    class FileSystemFileHandle {
        constructor(id, name) {
            this._id = id;
            this.kind = 'file';
            this.name = name;
        }

        async getFile() {
            var res = await post({ action: 'getFile', id: this._id });
            if (!res || res.error) throw new DOMException((res && res.error) || 'Read failed', 'NotReadableError');
            var bytes = base64ToBytes(res.data);
            return new File([bytes], res.name || this.name, {
                type: res.type || '',
                lastModified: res.lastModified || Date.now()
            });
        }

        async createWritable(options) {
            var perm = await this.requestPermission({ mode: 'readwrite' });
            if (perm !== 'granted') {
                throw new DOMException('Write permission was not granted.', 'NotAllowedError');
            }
            var stream = new FileSystemWritableFileStream(this._id);
            if (options && options.keepExistingData) {
                var res = await post({ action: 'getFile', id: this._id });
                if (res && res.data && !res.error) {
                    var bytes = base64ToBytes(res.data);
                    stream._ensure(bytes.length);
                    stream._buf.set(bytes, 0);
                    stream._size = bytes.length;
                }
            }
            return stream;
        }

        async queryPermission(descriptor) {
            var mode = (descriptor && descriptor.mode) || 'read';
            var res = await post({ action: 'queryPermission', id: this._id, mode: mode });
            return (res && res.state) || 'denied';
        }

        async requestPermission(descriptor) {
            var mode = (descriptor && descriptor.mode) || 'read';
            if (mode !== 'readwrite') return 'granted';
            var res = await post({ action: 'requestWritePermission', id: this._id });
            return (res && res.state) || 'denied';
        }
        async isSameEntry(other) { return !!other && other._id === this._id; }
    }

    function makeHandle(description) {
        var handle = new FileSystemFileHandle(description.id, description.name);
        //#if APP_PAGE
        if (description.path) paths.set(handle, description.path);
        //#endif
        return handle;
    }

    //#if APP_PAGE
    // The paths of picked files, which native sends only to the app's own page, in the main
    // frame (see FileSystemAPIBridge.appPage). Kept beside the handles, which stay standard.
    var paths = new WeakMap();
    if (window === window.top) {
        window.deepscape = Object.assign(window.deepscape || {}, {
            getPathForFile: function(handle) { return paths.get(handle) || null; }
        });
    }
    //#endif

    window.showOpenFilePicker = async function(options) {
        requireUserActivation();
        options = options || {};
        var res = await post({
            action: 'showOpenFilePicker',
            multiple: !!options.multiple,
            types: options.types || [],
            excludeAcceptAllOption: !!options.excludeAcceptAllOption
        });
        if (!res || res.aborted) throw abortError();
        return (res.handles || []).map(makeHandle);
    };

    window.showSaveFilePicker = async function(options) {
        requireUserActivation();
        options = options || {};
        var res = await post({
            action: 'showSaveFilePicker',
            suggestedName: options.suggestedName || '',
            types: options.types || [],
            excludeAcceptAllOption: !!options.excludeAcceptAllOption
        });
        if (!res || res.aborted || !res.handle) throw abortError();
        return makeHandle(res.handle);
    };

    window.FileSystemFileHandle = FileSystemFileHandle;
    window.FileSystemWritableFileStream = FileSystemWritableFileStream;
})();
