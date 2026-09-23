// Print page-size probe. See Deepscape/WebView+Print.swift for the header and the native SPI it
// feeds, and docs/internal/implementing-print.md. Wraps window.print() so the frame that calls it
// first resolves its own @page size and posts it to the printPageSize handler (ahead of the native
// print on the FIFO IPC connection), then invokes the captured native print. Loaded from the
// bundle via JSPreprocessor (no debug regions).
(function() {
    if (window.__dsPrintWrapped) return;
    window.__dsPrintWrapped = true;
    var mh = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.printPageSize;
    if (!mh) return;
    var nativePrint = (typeof window.print === 'function') ? window.print.bind(window) : null;

    // computePageSize(doc) → {w, h} in CSS px, or null. `size` is read from the rule's `size`
    // descriptor (falling back to a cssText scan, since it isn't reliably exposed on
    // CSSPageRule.style); named sizes resolve to their physical dimensions.
    function pageSizeToPx(sizeStr) {
        var tokens = String(sizeStr).trim().toLowerCase().split(/\s+/);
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
                if (!sz) { var m = /size:\s*([^;}]+)/i.exec(r.cssText || ''); if (m) sz = m[1]; }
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

    function dsPrint() {
        try { var s = computePageSize(document); mh.postMessage(s ? [s.w, s.h] : null); }
        catch (e) { try { mh.postMessage(null); } catch (e2) {} }
        if (nativePrint) nativePrint();
    }
    // The host's File > Print (Cmd+P) calls __dsPrint rather than window.print, so it prints this
    // document even on a page that replaced window.print with its own handler. Defined
    // non-writable and non-configurable so the page can't overwrite or delete it.
    try { Object.defineProperty(window, '__dsPrint', { value: dsPrint }); } catch (e) {}
    window.print = dsPrint;
})();
