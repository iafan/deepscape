//
//  WebView+Print.swift
//  Deepscape
//
//  Printing support for browser tabs. WKWebView's public API has no callback for a page's
//  `window.print()` — it fires nothing and shows no panel — so we implement WebKit's private
//  `_webView:printFrame:…` UI-delegate SPI, the native hook WebKit dispatches `window.print()`
//  to. It hands us the frame that called print, which we render via WebKit's private per-frame
//  operation `_printOperationWithPrintInfo:forFrame:` so a `window.print()` from an iframe covers
//  only that frame's document (a top-frame call covers the whole page), matching a real browser.
//
//  PROOF OF CONCEPT — a Chrome-style "print to PDF" flow in place of macOS's printer-oriented
//  panel: instead of showing the print dialog, `window.print()` renders the page to a PDF in
//  ~/Downloads (WebKit's real print pipeline redirected to a save-to-PDF job, so print CSS and
//  pagination apply) and opens it in a new Deepscape browser window pointed at the file: URL.
//  A future version replaces this with our own preview/settings dialog.
//
//  Fitting the media: WebKit paginates onto NSPrintInfo's paper (default Letter) and ignores the
//  page's CSS `@page { size }`, and reports `pdfFirstPageSize` as zero — so we resolve the page size
//  ourselves and set it as the paper size, with zero margins, so the PDF pages match the content's
//  declared size (e.g. a 16:9 slide). We resolve it frame-accurately by **bridging `window.print()`**:
//  an all-frames injected wrapper (see PrintPageSizeProbe) runs in the frame that calls print,
//  resolves *that frame's* `@page` size in JS (recursing `@media`, mapping keyword sizes like A4),
//  posts it to the host, then calls the native print that fires this SPI. Because the wrapper posts
//  the size *before* triggering print, and both travel the same FIFO web→UI IPC connection, the size
//  is already here when the SPI fires (`resolvePrintPageSize` waits briefly otherwise). A frame with
//  no `@page`, or a page that replaced `window.print` so our wrapper never ran, uses default paper.
//  (`beforeprint` can't do this — WebKit fires it during the print render, too late to size the
//  paper; a private frame-eval SPI crashes on a signature mismatch. See docs/internal/implementing-print.md.)
//
//  Both print SPIs are undocumented but long-stable, and used defensively: the frame handle is
//  treated as an opaque object (never dereferenced), the delegate selectors are matched exactly, and
//  the per-frame operation is used only when the web view responds to it — falling back to the public
//  whole-view `printOperation(with:)` otherwise. So a future macOS that renamed or re-signed either
//  SPI degrades rather than crashing.
//

import WebKit
import AppKit

extension WebView.Coordinator {

    /// Current WebKit: `size` (pdfFirstPageSize) arrives zero in practice, so it's ignored and the
    /// page size comes from the `window.print()` wrapper's report (see exportPDFAndOpen). The
    /// completion handler must be called once printing finishes so the web process's blocking
    /// `window.print()` returns.
    @objc(_webView:printFrame:pdfFirstPageSize:completionHandler:)
    func _webView(_ webView: WKWebView, printFrame frame: Any,
                  pdfFirstPageSize size: CGSize, completionHandler: @escaping () -> Void) {
        defer { completionHandler() }
        exportPDFAndOpen(for: webView, frame: frame)
    }

    /// Older WebKit: fire-and-forget, no completion handler.
    @objc(_webView:printFrame:)
    func _webView(_ webView: WKWebView, printFrame frame: Any) {
        exportPDFAndOpen(for: webView, frame: frame)
    }

    /// PoC: render the calling frame to a PDF in ~/Downloads and open it in a new Deepscape
    /// browser window. Uses WebKit's print pipeline (via a save-to-PDF job) so the output honors
    /// the page's `@media print` stylesheet and CSS pagination, unlike a screen-render `createPDF`.
    ///
    /// Sizes the paper from the printing frame's own `@page`, reported by the `window.print()`
    /// wrapper (see resolvePrintPageSize), else the default paper. The write uses `runModal(for:…)`,
    /// not `run()`: rendering a WKWebView's pages needs the web content process over IPC serviced on
    /// the main runloop, so synchronous `run()` — which spins its own nested loop — deadlocks.
    private func exportPDFAndOpen(for webView: WKWebView, frame: Any) {
        guard let window = webView.window else {
            sessionLog("WebView: cannot export print PDF — no host window")
            return
        }
        resolvePrintPageSize { [weak self] pageSize in
            self?.writePDFAndOpen(for: webView, frame: frame, window: window, pageSize: pageSize)
        }
    }

    /// The printing frame's `@page` size in points, as reported by the `window.print()` wrapper. The
    /// wrapper posts it just before triggering the native print that fired this SPI, so — FIFO IPC —
    /// it's usually already stored; if not, wait briefly for it (it's guaranteed in flight). A report
    /// of nil (frame has no `@page`) or a timeout (the wrapper never ran, e.g. the page replaced
    /// `window.print`) both yield `.zero` → default paper.
    private func resolvePrintPageSize(_ completion: @escaping (CGSize) -> Void) {
        let toPoints: (CGSize?) -> CGSize = { px in
            px.map { CGSize(width: $0.width * 0.75, height: $0.height * 0.75) } ?? .zero
        }
        var done = false
        let finish: (CGSize?, String) -> Void = { [weak self] px, how in
            guard !done else { return }
            done = true
            self?.awaitingPrintPageSize = nil
            self?.pendingPrintPageSizePx = nil
            self?.pendingPrintPageSizeReportedAt = nil
            sessionLog("WebView: @page size \(how)")
            completion(toPoints(px))
        }
        // Install the waiter first so a report arriving now is caught.
        awaitingPrintPageSize = { px in finish(px, "from print wrapper") }
        // Usually the report (posted before native print) is already here — FIFO ordering.
        if let at = pendingPrintPageSizeReportedAt, Date().timeIntervalSince(at) < 0.5 {
            finish(pendingPrintPageSizePx, "already present (FIFO)")
            return
        }
        // Otherwise it's in flight; wait briefly, then treat absence as "wrapper didn't run".
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { finish(nil, "wrapper didn't report — default paper") }
    }

    private func writePDFAndOpen(for webView: WKWebView, frame: Any, window: NSWindow, pageSize: CGSize) {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        let pdfURL = downloads.appendingPathComponent(pdfFilename(for: webView))

        // Copy the shared print info so per-print tweaks don't mutate the app-wide default, then
        // redirect the job from a printer to a saved PDF at pdfURL.
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .automatic
        info.verticalPagination = .automatic
        // Place content at the paper's top-left, not centered: NSPrintInfo centers by default,
        // which shifts full-bleed content by up to a pixel against a same-size page.
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        // Fit the paper to the content's own page size with zero margins, so the PDF matches the
        // media instead of paginating onto the default printer paper. Round to whole points: the
        // content is rasterized on a 96dpi pixel grid, so its natural size in points is pixel-
        // aligned (a 13.333in page renders as 1280px = 960pt). Rounding lands on that grid, so the
        // content fills the page exactly; flooring undershoots it and WebKit shrinks to fit, leaving
        // a ~1px seam. An integer size also avoids fractional-page rounding in PDF viewers. Zero
        // size means none was found — keep the shared default paper then.
        if pageSize.width > 0, pageSize.height > 0 {
            info.paperSize = CGSize(width: pageSize.width.rounded(),
                                    height: pageSize.height.rounded())
            info.topMargin = 0; info.bottomMargin = 0; info.leftMargin = 0; info.rightMargin = 0
            sessionLog("WebView: fitting PDF to page size \(Int(info.paperSize.width))×\(Int(info.paperSize.height)) pt")
        } else {
            sessionLog("WebView: no @page size found — using default paper \(Int(info.paperSize.width))×\(Int(info.paperSize.height)) pt")
        }
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = pdfURL as NSURL

        let operation = printOperation(for: webView, frame: frame, info: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false

        sessionLog("WebView: exporting print PDF → \(pdfURL.path)")
        // Open the saved PDF in a new Deepscape browser window (WKWebView renders PDFs natively)
        // once the async operation finishes. onOpenLinkInNewWindow is wired for browser surfaces;
        // fall back to the system handler for an unwired surface so the PoC still surfaces the file.
        // runModal runs the operation on a background thread, so `didRun` fires off-main — hop back
        // to the main thread before touching AppKit (creating the window off-main throws).
        let completion = PrintToPDFCompletion { [weak self] success in
            DispatchQueue.main.async {
                guard success else {
                    sessionLog("WebView: PDF export failed for \(pdfURL.lastPathComponent)")
                    return
                }
                if let openInNewWindow = self?.onOpenLinkInNewWindow {
                    openInNewWindow(pdfURL, window.frame)
                } else {
                    NSWorkspace.shared.open(pdfURL)
                }
            }
        }
        operation.runModal(for: window, delegate: completion,
                           didRun: #selector(PrintToPDFCompletion.printOperationDidRun(_:success:contextInfo:)),
                           contextInfo: nil)
    }

    /// A filename-safe name for the exported PDF: the page title (or host, else "print"),
    /// plus a timestamp so repeated prints of one page don't collide.
    private func pdfFilename(for webView: WKWebView) -> String {
        let base: String
        if let title = webView.title, !title.isEmpty {
            base = title
        } else if let host = webView.url?.host {
            base = host
        } else {
            base = "print"
        }
        let safe = base.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        return "\(safe) \(formatter.string(from: Date())).pdf"
    }

    /// A print operation scoped to the calling frame via WebKit's private
    /// `_printOperationWithPrintInfo:forFrame:`, so an iframe's `window.print()` covers only that
    /// frame. Falls back to the public whole-view operation when that SPI is absent or returns
    /// nothing — guarded by `responds(to:)`, so an SPI that's gone just takes the fallback.
    private func printOperation(for webView: WKWebView, frame: Any, info: NSPrintInfo) -> NSPrintOperation {
        let selector = NSSelectorFromString("_printOperationWithPrintInfo:forFrame:")
        if webView.responds(to: selector),
           let result = webView.perform(selector, with: info, with: frame)?.takeUnretainedValue() as? NSPrintOperation {
            return result
        }
        return webView.printOperation(with: info)
    }
}

// MARK: - Page-size probe (JS)

/// Bridges `window.print()` to report the printing frame's own `@page` size. An all-frames wrapper
/// (see `userScript`) resolves the size *in the frame that calls print* — the CSS engine's home turf,
/// so it returns resolved pixels and Swift does no CSS parsing — posts it to the `printPageSize`
/// handler, then calls the native print that fires the print SPI. The resolver recurses into
/// `@media`/grouping rules (a very common place for `@page`) and maps keyword sizes (A4, letter,
/// landscape, …).
enum PrintPageSizeProbe {
    static let handlerName = "printPageSize"

    /// Injected into every frame at document start: wrap `window.print()` so that, when the page
    /// calls it, we first resolve *this frame's* `@page` size and post it to the host, then invoke
    /// the captured native `window.print()` (which fires the print SPI). Posting before the native
    /// call is what puts the size ahead of the SPI on the FIFO IPC connection.
    static let userScript = WKUserScript(
        source: """
            (function() {
                if (window.__dsPrintWrapped) return;
                window.__dsPrintWrapped = true;
                var mh = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(handlerName);
                if (!mh) return;
                var nativePrint = (typeof window.print === 'function') ? window.print.bind(window) : null;
                \(coreJS)
                window.print = function() {
                    try { var s = computePageSize(document); mh.postMessage(s ? [s.w, s.h] : null); }
                    catch (e) { try { mh.postMessage(null); } catch (e2) {} }
                    if (nativePrint) nativePrint();
                };
            })();
            """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: false
    )

    /// Defines `computePageSize(doc)` → `{w, h}` in CSS px, or null. `size` is read from the rule's
    /// `size` descriptor (falling back to a cssText scan, since it isn't reliably exposed on
    /// `CSSPageRule.style`); named sizes resolve to their physical dimensions.
    private static let coreJS = """
        function pageSizeToPx(sizeStr) {
            var tokens = String(sizeStr).trim().toLowerCase().split(/\\s+/);
            var mm = 96 / 25.4;
            var named = { a5:[148,210], a4:[210,297], a3:[297,420], b5:[176,250], b4:[250,353],
                'jis-b5':[182,257], 'jis-b4':[257,364], letter:[215.9,279.4],
                legal:[215.9,355.6], ledger:[279.4,431.8] };
            var factor = { px:1, in:96, cm:96/2.54, mm:mm, pt:96/72, pc:16, q:mm/4 };
            var lens = [], name = null, orient = null;
            for (var i = 0; i < tokens.length; i++) {
                var t = tokens[i];
                if (named[t]) { name = t; continue; }
                if (t === 'landscape' || t === 'portrait') { orient = t; continue; }
                var m = /^([0-9.]+)(px|in|cm|mm|pt|pc|q)$/.exec(t);
                if (m) lens.push(parseFloat(m[1]) * factor[m[2]]);
            }
            if (lens.length >= 2) return { w: lens[0], h: lens[1] };
            if (lens.length === 1) return { w: lens[0], h: lens[0] };
            if (name) {
                var d = named[name], w = d[0] * mm, h = d[1] * mm;
                if (orient === 'landscape') { var x = w; w = h; h = x; }
                return { w: w, h: h };
            }
            return null;
        }
        function findPageSize(rules) {
            for (var i = 0; i < rules.length; i++) {
                var r = rules[i];
                var isPage = r.type === 6 || (r.constructor && r.constructor.name === 'CSSPageRule');
                if (isPage) {
                    var sz = '';
                    try { sz = (r.style && (r.style.getPropertyValue ? r.style.getPropertyValue('size') : r.style.size)) || ''; } catch (e) {}
                    if (!sz) { var m = /size:\\s*([^;}]+)/i.exec(r.cssText || ''); if (m) sz = m[1]; }
                    if (sz) { var px = pageSizeToPx(sz); if (px) return px; }
                }
                var sub = null; try { sub = r.cssRules; } catch (e) {}
                if (sub && sub.length) {
                    var mt = ''; try { mt = (r.media && r.media.mediaText) || ''; } catch (e) {}
                    if (!mt || /print|all/.test(mt)) { var got = findPageSize(sub); if (got) return got; }
                }
            }
            return null;
        }
        function computePageSize(doc) {
            try {
                for (var i = 0; i < doc.styleSheets.length; i++) {
                    var rules; try { rules = doc.styleSheets[i].cssRules; } catch (e) { continue; }
                    if (!rules) continue;
                    var got = findPageSize(rules); if (got) return got;
                }
            } catch (e) {}
            return null;
        }
        """

    /// Decode a `[w, h]` CSS-px pair posted by the wrapper into a size, or nil for a
    /// null/malformed/non-positive message body.
    static func pixels(from body: Any?) -> CGSize? {
        guard let pair = body as? [NSNumber], pair.count == 2 else { return nil }
        let w = pair[0].doubleValue, h = pair[1].doubleValue
        guard w > 0, h > 0 else { return nil }
        return CGSize(width: w, height: h)
    }
}

/// Carries an `NSPrintOperation.runModal(for:…)` completion, whose `didRun` is a target/selector
/// rather than a closure. It retains itself until the callback fires (the operation outlives the
/// delegate call, and the coordinator — reached through an extension — has no place to store it),
/// then invokes `onFinish(success)` and releases.
private final class PrintToPDFCompletion: NSObject {
    private let onFinish: (Bool) -> Void
    private var keepAlive: PrintToPDFCompletion?

    init(onFinish: @escaping (Bool) -> Void) {
        self.onFinish = onFinish
        super.init()
        keepAlive = self
    }

    @objc func printOperationDidRun(_ operation: NSPrintOperation, success: Bool,
                                    contextInfo: UnsafeMutableRawPointer?) {
        onFinish(success)
        keepAlive = nil
    }
}
