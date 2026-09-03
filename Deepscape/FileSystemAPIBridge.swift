//
//  FileSystemAPIBridge.swift
//  Deepscape
//
//  Native-backed polyfill for the File System Access API (showOpenFilePicker /
//  showSaveFilePicker). WebKit does not implement these Chromium APIs, so an
//  injected JS shim forwards to native NSOpenPanel/NSSavePanel dialogs here and
//  emulates FileSystemFileHandle / FileSystemWritableFileStream. Handles map to
//  real file URLs and live for the tab's lifetime (no persistence across restarts).
//

import WebKit
import UniformTypeIdentifiers

class FileSystemAPIBridge: NSObject, WKScriptMessageHandlerWithReply {
    weak var webView: WKWebView?

    /// Opaque handle id → the file URL a panel returned. Retained for the tab's
    /// lifetime so getFile/write can resolve a handle after the picker closed.
    private var handles: [String: URL] = [:]

    static let userScript = WKUserScript(
        source: jsSource,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: false
    )

    func userContentController(
        _ controller: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping (Any?, String?) -> Void
    ) {
        guard let body = message.body as? [String: Any],
              let action = body["action"] as? String else {
            replyHandler(nil, "Invalid message format")
            return
        }

        switch action {
        case "showOpenFilePicker": showOpenFilePicker(body, reply: replyHandler)
        case "showSaveFilePicker": showSaveFilePicker(body, reply: replyHandler)
        case "getFile": getFile(body, reply: replyHandler)
        case "write": write(body, reply: replyHandler)
        default: replyHandler(nil, "Unknown action: \(action)")
        }
    }

    // MARK: - Pickers

    private func showOpenFilePicker(_ body: [String: Any], reply: @escaping (Any?, String?) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = (body["multiple"] as? Bool) ?? false
        applyTypes(body, to: panel)

        present(panel) { [weak self] response in
            guard let self, response == .OK, !panel.urls.isEmpty else {
                reply(["aborted": true], nil)
                return
            }
            let handleList: [[String: String]] = panel.urls.map { url in
                let id = UUID().uuidString
                self.handles[id] = url
                return ["id": id, "name": url.lastPathComponent]
            }
            reply(["handles": handleList], nil)
        }
    }

    private func showSaveFilePicker(_ body: [String: Any], reply: @escaping (Any?, String?) -> Void) {
        let panel = NSSavePanel()
        if let name = body["suggestedName"] as? String, !name.isEmpty {
            panel.nameFieldStringValue = name
        }
        applyTypes(body, to: panel)

        present(panel) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else {
                reply(["aborted": true], nil)
                return
            }
            let id = UUID().uuidString
            self.handles[id] = url
            reply(["handle": ["id": id, "name": url.lastPathComponent]], nil)
        }
    }

    // MARK: - Read / Write

    private func getFile(_ body: [String: Any], reply: @escaping (Any?, String?) -> Void) {
        guard let id = body["id"] as? String, let url = handles[id] else {
            reply(["error": "Unknown handle"], nil)
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let modified = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? Date().timeIntervalSince1970
            let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? ""
            reply([
                "name": url.lastPathComponent,
                "size": data.count,
                "lastModified": Int(modified * 1000),
                "type": mime,
                "data": data.base64EncodedString()
            ], nil)
        } catch {
            reply(["error": error.localizedDescription], nil)
        }
    }

    private func write(_ body: [String: Any], reply: @escaping (Any?, String?) -> Void) {
        guard let id = body["id"] as? String, let url = handles[id] else {
            reply(nil, "Unknown handle")
            return
        }
        guard let data = Data(base64Encoded: body["data"] as? String ?? "") else {
            reply(nil, "Invalid data")
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            try data.write(to: url, options: .atomic)
            reply(["ok": true], nil)
        } catch {
            reply(nil, error.localizedDescription)
        }
    }

    // MARK: - Helpers

    /// Present a save/open panel as a sheet on the web view's window when possible.
    /// NSOpenPanel is an NSSavePanel subclass, so this serves both.
    private func present(_ panel: NSSavePanel, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        if let window = webView?.window {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
        }
    }

    /// Translate the API's `types[].accept` (MIME → [extension]) map into the
    /// panel's `allowedContentTypes`. Unknown extensions are dropped; if none
    /// resolve the panel stays unrestricted.
    private func applyTypes(_ body: [String: Any], to panel: NSSavePanel) {
        guard let types = body["types"] as? [[String: Any]] else { return }
        var extensions: [String] = []
        for type in types {
            guard let accept = type["accept"] as? [String: Any] else { continue }
            for value in accept.values {
                if let list = value as? [String] { extensions.append(contentsOf: list) }
                else if let single = value as? String { extensions.append(single) }
            }
        }
        let contentTypes = extensions.compactMap { ext -> UTType? in
            let clean = ext.hasPrefix(".") ? String(ext.dropFirst()) : ext
            return UTType(filenameExtension: clean)
        }
        guard !contentTypes.isEmpty else { return }
        panel.allowedContentTypes = contentTypes
        panel.allowsOtherFileTypes = !((body["excludeAcceptAllOption"] as? Bool) ?? false)
    }
}

// MARK: - Injected JS polyfill

private let jsSource = """
(function() {
    if (window.showOpenFilePicker) return;
    var mh = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.fileSystemAPI;
    if (!mh) return;

    function post(msg) { return mh.postMessage(msg); }

    function abortError() {
        return new DOMException('The user aborted a request.', 'AbortError');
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

        async queryPermission() { return 'granted'; }
        async requestPermission() { return 'granted'; }
        async isSameEntry(other) { return !!other && other._id === this._id; }
    }

    window.showOpenFilePicker = async function(options) {
        options = options || {};
        var res = await post({
            action: 'showOpenFilePicker',
            multiple: !!options.multiple,
            types: options.types || [],
            excludeAcceptAllOption: !!options.excludeAcceptAllOption
        });
        if (!res || res.aborted) throw abortError();
        return (res.handles || []).map(function(h) { return new FileSystemFileHandle(h.id, h.name); });
    };

    window.showSaveFilePicker = async function(options) {
        options = options || {};
        var res = await post({
            action: 'showSaveFilePicker',
            suggestedName: options.suggestedName || '',
            types: options.types || [],
            excludeAcceptAllOption: !!options.excludeAcceptAllOption
        });
        if (!res || res.aborted || !res.handle) throw abortError();
        return new FileSystemFileHandle(res.handle.id, res.handle.name);
    };

    window.FileSystemFileHandle = FileSystemFileHandle;
    window.FileSystemWritableFileStream = FileSystemWritableFileStream;
})();
"""
