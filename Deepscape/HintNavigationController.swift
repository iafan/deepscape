//
//  HintNavigationController.swift
//  Deepscape
//
//  The native coordinator for keyboard hint navigation, one per browser tab (owned by
//  `WebView.Coordinator`). The per-frame content script (`HintNavigation`) is autonomous —
//  it collects, paints, and activates in its own document — and this object orchestrates them:
//
//    - It's the `hintNav` message handler. Each frame posts `register` at load, so this learns
//      the frame's `WKFrameInfo` (there's no API to enumerate frames); frames also post `scroll`.
//    - On `enter`, it fans `collect` out to every frame (main + registered subframes), sums the
//      counts, generates one globally prefix-free label set, hands each frame its slice via
//      `paint`, and reports the total so the leader layer knows whether to stay up.
//    - On each typed letter it holds the buffer (matching is global), broadcasts `type`, and when
//      exactly one hint survives across all frames tells that frame to `activate`.
//    - On any frame's scroll it hides every overlay and, once scrolling stills, re-collects and
//      repaints — the new viewport (in any frame) may expose different elements.
//
//  Everything is driven with `evaluateJavaScript(in: frame, in: HintNavigation.world)`, so
//  coordination never touches the page world (see HintNavigation's header). `LeaderKeyManager`
//  drives this via `enter`/`type`/`backspace`/`exit` and gets the `onActivate` callback when a
//  target is clicked, to pop the hint layer.
//

import WebKit

final class HintNavigationController: NSObject, WKScriptMessageHandler {
    /// The tab's web view. Weak — the coordinator owns both.
    weak var webView: WKWebView?

    /// Called when a target is activated, so the leader layer can pop back to its base. Set by
    /// `LeaderKeyManager+HintNavigation` on each `enter`.
    var onActivate: (() -> Void)?

    /// Called instead of a same-tab click when a link is activated with the new-tab modifier held
    /// (the `hintShift` layer): the resolved absolute URL to open in a new tab. Set alongside
    /// `onActivate`. Only links carry a URL here — a non-link target still fires a normal click.
    var onOpenInNewTab: ((URL) -> Void)?

    /// Registered subframes, learned from their `register` messages. The main frame is addressed
    /// with `nil` (see `allFrames`), so it's never stored here. Cleared on main-frame navigation;
    /// dead handles are pruned when a `collect` to them fails.
    private var subframes: [WKFrameInfo] = []

    /// True while hints are live (between a successful `enter` and an `exit`/activation).
    private var active = false
    /// The letters typed so far. Native holds the buffer because matching is global across frames.
    private var buffer = ""
    /// Pending "scrolling stopped" recompute.
    private var settleTimer: Timer?

    /// Typed input is serialized: matching a keystroke is an async cross-frame round-trip that
    /// commits the buffer only on completion, so a second keystroke must wait for the first —
    /// otherwise both read the stale buffer and the first letter is lost. One op runs at a time.
    private enum InputOp { case type(String, Bool), backspace }
    private var pendingOps: [InputOp] = []
    private var processingInput = false

    /// Quiet period after the last scroll before hints are recomputed.
    private static let stillInterval: TimeInterval = 0.2

    // MARK: - Message handler (frames → native)

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "register":
            // Only subframes need a stored handle; the main frame is addressed with nil.
            if !message.frameInfo.isMainFrame { subframes.append(message.frameInfo) }
        case "scroll":
            handleMotion()
        case "explain":
            logExplain(body, isMain: message.frameInfo.isMainFrame)
        case "activate":
            logActivate(body, isMain: message.frameInfo.isMainFrame)
        default:
            break
        }
    }

    /// Dump one hint activation's diagnostics to the session log (gated by
    /// `HintNavigation.DEBUG_HINT_ACTIVATION`, the same switch that makes `fire` post `activate`).
    /// Names what was fired — a text-input focus, or a synthetic click with the anchor's
    /// href/target and whether a handler cancelled it — so a target that hints but doesn't respond
    /// (e.g. a link inside an editor) is traceable.
    private func logActivate(_ body: [String: Any], isMain: Bool) {
        guard HintNavigation.DEBUG_HINT_ACTIVATION else { return }
        let where_ = isMain ? "mainframe" : "subframe"
        let tag = body["tag"] as? String ?? "?"
        if (body["kind"] as? String) == "textinput" {
            sessionLog("HintNavigationController: activate <\(tag)> as text input (focus) in \(where_)")
            return
        }
        let href = body["href"] as? String ?? ""
        let target = body["target"] as? String ?? ""
        let editable = (body["editable"] as? NSNumber)?.boolValue ?? false
        let prevented = (body["clickPrevented"] as? NSNumber)?.boolValue ?? false
        sessionLog("HintNavigationController: activate <\(tag)> click in \(where_) href=\"\(href)\" target=\"\(target)\" editable=\(editable) clickPrevented=\(prevented)")
    }

    /// Dump one frame's per-target hint diagnostics to the session log (gated by
    /// `HintNavigation.DEBUG_EXPLAIN_HINTS`, the same switch that makes a frame post `explain`).
    /// Each line names the matching `clickableReason` rule, a terse selector, the target's rect,
    /// and a text snippet — so an over- or under-hinting rule is visible against the real page.
    private func logExplain(_ body: [String: Any], isMain: Bool) {
        guard HintNavigation.DEBUG_EXPLAIN_HINTS else { return }
        let url = body["url"] as? String ?? ""
        let targets = body["targets"] as? [[String: Any]] ?? []
        sessionLog("HintNavigationController: explain \(targets.count) target(s) in \(isMain ? "main" : "sub")frame \(url)")
        for t in targets {
            let reason = t["reason"] as? String ?? "?"
            let tag = t["tag"] as? String ?? "?"
            let id = t["id"] as? String ?? ""
            let cls = t["cls"] as? String ?? ""
            let text = t["text"] as? String ?? ""
            func num(_ key: String) -> Int { (t[key] as? NSNumber)?.intValue ?? 0 }
            var selector = tag
            if !id.isEmpty { selector += "#\(id)" }
            if !cls.isEmpty { selector += "." + cls.split(separator: " ").joined(separator: ".") }
            sessionLog("  [\(reason)] \(selector) @\(num("x")),\(num("y")) \(num("w"))x\(num("h")) \"\(text)\"")
        }
    }

    /// Drop all subframe handles — called on main-frame navigation, whose new document tree makes
    /// the old handles stale, and which also ends any in-flight hint session.
    func clearFrames() {
        subframes.removeAll()
        endSession()
    }

    // MARK: - Driven by LeaderKeyManager

    /// Paint hints across all frames and report the total target count (0 = nothing to hint, so
    /// the leader layer drops straight back off).
    func enter(completion: @escaping (Int) -> Void) {
        guard webView != nil else { completion(0); return }
        active = true
        buffer = ""
        recompute { [weak self] total in
            if total <= 0 { self?.active = false }   // recompute already cleared any overlays
            completion(total)
        }
    }

    /// Feed one typed letter (serialized — see `pendingOps`). Filters every frame's hints against
    /// the extended buffer; on an invalid key the buffer is left unchanged (visuals reverted), and
    /// once a single hint survives globally its frame activates it. `newTab` carries the modifier
    /// state of *this* keystroke (the `hintShift` layer) so the label-completing letter decides
    /// whether a link opens in a new tab — held with the queue, since activation is async.
    func type(_ letter: String, newTab: Bool) {
        guard active else { return }
        pendingOps.append(.type(letter, newTab))
        processNextInput()
    }

    /// Delete the last typed letter and re-filter (serialized with `type`).
    func backspace() {
        guard active else { return }
        pendingOps.append(.backspace)
        processNextInput()
    }

    private func processNextInput() {
        guard active, !processingInput, !pendingOps.isEmpty else { return }
        processingInput = true
        let op = pendingOps.removeFirst()
        let done: () -> Void = { [weak self] in
            self?.processingInput = false
            self?.processNextInput()
        }
        switch op {
        case .type(let letter, let newTab): applyType(letter, newTab: newTab, done: done)
        case .backspace: applyBackspace(done: done)
        }
    }

    private func applyType(_ letter: String, newTab: Bool, done: @escaping () -> Void) {
        let candidate = buffer + letter
        broadcastType(candidate) { [weak self] frames, counts in
            guard let self, self.active else { done(); return }
            let total = counts.reduce(0, +)
            if total == 0 {
                // Invalid key: restore the committed buffer's visuals, leave the buffer unchanged.
                self.broadcastType(self.buffer) { _, _ in }
                done()
                return
            }
            self.buffer = candidate
            if total == 1, let idx = counts.firstIndex(of: 1) {
                // `activate` returns the target's absolute href only when `newTab` is set and the
                // target is a link — otherwise it fires a normal same-tab click and returns "".
                // A returned URL is opened in a new tab natively (the page never navigates).
                let js = "window.__dsHints ? window.__dsHints.activate(\(Self.jsonString(candidate)), \(newTab)) : null"
                self.eval(js, in: frames[idx]) { [weak self] value, _ in
                    if let href = value as? String, !href.isEmpty, let url = URL(string: href) {
                        self?.onOpenInNewTab?(url)
                    }
                }
                for (j, other) in frames.enumerated() where j != idx {
                    self.eval("window.__dsHints && window.__dsHints.exit()", in: other)
                }
                self.finishActivation()
            }
            done()
        }
    }

    private func applyBackspace(done: @escaping () -> Void) {
        guard !buffer.isEmpty else { done(); return }
        buffer.removeLast()
        broadcastType(buffer) { _, _ in done() }
    }

    /// Tear the overlay down in every frame and end the session (Esc / leader key released).
    func exit() {
        endSession()
        for frame in allFrames() { eval("window.__dsHints && window.__dsHints.exit()", in: frame) }
    }

    /// Reset the session state (active flag, buffer, input queue, settle timer). Shared by `exit`,
    /// activation, and navigation.
    private func endSession() {
        active = false
        buffer = ""
        pendingOps.removeAll()
        processingInput = false
        settleTimer?.invalidate()
        settleTimer = nil
    }

    // MARK: - Coordination

    /// Frames to address, main frame first (nil), then the registered subframes.
    private func allFrames() -> [WKFrameInfo?] { [nil] + subframes.map { $0 } }

    /// A scroll in any frame: hide every overlay at once, then re-collect and repaint once
    /// scrolling stills (the new viewport may show different elements, in any frame).
    private func handleMotion() {
        guard active else { return }
        // Scrolling abandons the current typing: the labels are about to be regenerated.
        buffer = ""
        pendingOps.removeAll()
        for frame in allFrames() { eval("window.__dsHints && window.__dsHints.hide()", in: frame) }
        settleTimer?.invalidate()
        settleTimer = Timer.scheduledTimer(withTimeInterval: Self.stillInterval, repeats: false) { [weak self] _ in
            self?.recompute(nil)
        }
    }

    /// Collect across every frame, allocate one prefix-free label set sliced per frame by count,
    /// and paint. Prunes subframes whose `collect` fails (navigated away). `completion` gets the
    /// total, or 0 when nothing is hintable anywhere (overlays are cleared in that case).
    private func recompute(_ completion: ((Int) -> Void)?) {
        let opts = overlayOptsJSON()
        let frames = allFrames()
        var counts = [Int](repeating: 0, count: frames.count)
        var ids = [String?](repeating: nil, count: frames.count)
        var alive = [Bool](repeating: true, count: frames.count)
        let group = DispatchGroup()
        for (i, frame) in frames.enumerated() {
            group.enter()
            eval("window.__dsHints ? window.__dsHints.collect(\(opts)) : -1", in: frame) { value, ok in
                if !ok {
                    alive[i] = false
                } else if let dict = value as? [String: Any] {
                    counts[i] = max(0, (dict["n"] as? NSNumber)?.intValue ?? 0)
                    ids[i] = dict["id"] as? String
                } else {
                    counts[i] = max(0, (value as? NSNumber)?.intValue ?? 0)
                }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            guard let self else { completion?(0); return }
            // Keep the main frame and each alive frame with a fresh document id; drop dead frames
            // and DUPLICATE handles that resolve to the same document (a stale about:blank handle
            // for an <iframe> whose src/srcdoc later loaded still evaluates in the current
            // document, so two handles would double-count and push the match total past 1).
            var liveFrames: [WKFrameInfo?] = []
            var liveCounts: [Int] = []
            var keptSubframes: [WKFrameInfo] = []
            var seenIDs = Set<String>()
            for i in 0..<frames.count where alive[i] {
                if let id = ids[i] {
                    if seenIDs.contains(id) { continue }
                    seenIDs.insert(id)
                }
                liveFrames.append(frames[i])
                liveCounts.append(counts[i])
                if i >= 1, let subframe = frames[i] { keptSubframes.append(subframe) }
            }
            self.subframes = keptSubframes
            let total = liveCounts.reduce(0, +)
            if total <= 0 {
                for frame in liveFrames { self.eval("window.__dsHints && window.__dsHints.exit()", in: frame) }
                completion?(0)
                return
            }
            let labels = Self.hintStrings(total)
            var offset = 0
            for (idx, frame) in liveFrames.enumerated() {
                let n = liveCounts[idx]
                let slice = Array(labels[offset ..< offset + n])
                offset += n
                self.eval("window.__dsHints && window.__dsHints.paint(\(Self.jsonArray(slice)))", in: frame)
            }
            completion?(total)
        }
    }

    /// Broadcast the typed buffer to every frame's `type`, returning the frame list and the
    /// per-frame surviving-match counts (same order), so the caller can sum and locate a unique hit.
    private func broadcastType(_ buffer: String, _ completion: @escaping ([WKFrameInfo?], [Int]) -> Void) {
        let frames = allFrames()
        var counts = [Int](repeating: 0, count: frames.count)
        let group = DispatchGroup()
        let js = "window.__dsHints ? window.__dsHints.type(\(Self.jsonString(buffer))) : 0"
        for (i, frame) in frames.enumerated() {
            group.enter()
            eval(js, in: frame) { value, _ in
                counts[i] = (value as? NSNumber)?.intValue ?? 0
                group.leave()
            }
        }
        group.notify(queue: .main) { completion(frames, counts) }
    }

    private func finishActivation() {
        endSession()
        onActivate?()
    }

    // MARK: - Helpers

    private func eval(_ js: String, in frame: WKFrameInfo?, _ completion: ((Any?, Bool) -> Void)? = nil) {
        guard let webView else { completion?(nil, false); return }
        webView.evaluateJavaScript(js, in: frame, in: HintNavigation.world) { result in
            switch result {
            case .success(let value): completion?(value, true)
            case .failure: completion?(nil, false)
            }
        }
    }

    /// The badge style opts (`{bg,fg,font,fontSize}`) as a JS object literal, from the tab's
    /// find-match colors at the web view's resolved scheme (`TabContentContainerView` keeps
    /// `webView.appearance` in sync with the content theme), the regular UI font, and a size
    /// 0.75× the body size. JSON-encoded so the font stack's quotes can't break the embedding.
    private func overlayOptsJSON() -> String {
        let dark = webView?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let suffix = dark ? "dark" : "light"
        let store = SettingsStore.shared
        let baseSize = store.integer(forKey: "typography.fontSizeRegular")
        let opts: [String: Any] = [
            "bg": cssHex(store.string(forKey: "colors.matchBg.\(suffix)")),
            "fg": cssHex(store.string(forKey: "colors.matchFg.\(suffix)")),
            "font": store.string(forKey: "typography.fontRegular"),
            "fontSize": max(1, Int((Double(baseSize) * 0.75).rounded())),
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: opts),
              let json = String(data: data, encoding: .utf8) else { return "{}" }
        return json
    }

    /// Reduce a stored color to a bare `#`+hex CSS literal, dropping anything else so the value
    /// can't break out of the JS it's embedded in. Falls back to a visible color if non-hex.
    private func cssHex(_ raw: String) -> String {
        let hex = raw.filter { $0.isHexDigit }
        return hex.count >= 3 ? "#" + hex : "#888888"
    }

    private static func jsonArray(_ values: [String]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: values),
              let json = String(data: data, encoding: .utf8) else { return "[]" }
        return json
    }

    private static func jsonString(_ value: String) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let json = String(data: data, encoding: .utf8) else { return "\"\"" }
        return json
    }

    /// The prefix-free label set for `count` targets. Native allocates labels globally because it
    /// is the only party that sees every frame's count. Breadth-first over a home-row-biased
    /// alphabet, dropping every string used as a parent, then reversing each: the reverse is what
    /// makes the set prefix-free under left-to-right typing — a multi-char label's shared leading
    /// char is one consumed as a parent (so its single-char form isn't in the set), so `f` and `sf`
    /// coexist but `f` and `fs` never do, and a single-letter label fires the instant it's typed.
    static func hintStrings(_ count: Int) -> [String] {
        guard count > 0 else { return [] }
        let alphabet = Array("sadfjklewcmpgh")
        var out: [String] = [""]
        var offset = 0
        while out.count - offset < count || out.count == 1 {
            let parent = out[offset]
            offset += 1
            for ch in alphabet { out.append(String(ch) + parent) }
        }
        return out[offset ..< offset + count].map { String($0.reversed()) }.sorted()
    }
}
