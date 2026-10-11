//
//  TerminalContainer+Links.swift
//  Deepscape
//
//  Opening links in the terminal — OSC 8 hyperlinks, and the URLs and file paths libghostty
//  detects in the output — whether ⌘-clicked or picked by keyboard hint navigation.
//

import Cocoa

/// Where a terminal link leads. A ⌘-click opens one (`openDetectedLink`); keyboard hint
/// navigation (`TerminalHintController`) opens or copies one without the pointer.
enum TerminalLinkTarget: Equatable {
    /// An OSC 8 hyperlink's target, opened under `openHyperlink`'s rules.
    case hyperlink(String)
    /// A web URL in the output, opened in a browser tab.
    case web(URL)
    /// A file path in the output naming an existing file or folder, opened in its default app.
    case file(URL)
    /// Any other scheme URL in the output (mailto:, ssh:, …), handed to the system.
    case other(URL)

    /// The text to put on the clipboard for this link: its address, or a file's absolute path.
    var copyText: String {
        switch self {
        case .hyperlink(let value): return value
        case .web(let url), .other(let url): return url.absoluteString
        case .file(let url): return url.path
        }
    }
}

extension TerminalContainer {
    /// Open an OSC 8 hyperlink target. The target is producer-controlled terminal output —
    /// its visible text can differ from where it leads — so only web links open directly, in a
    /// browser tab. Anything else (mailto:, file://, an app's custom scheme) could hand control
    /// to another application, so it's confirmed first, as a browser pane does (`LinkRouter`).
    func openHyperlink(_ value: String) {
        // Require an explicit scheme so a relative or bare-path target can't be
        // reinterpreted as a local file by Launch Services.
        guard let url = URL(string: value), url.scheme != nil else { return }
        if LinkRouter.isWeb(url) {
            LinkRouter.openWeb(url)
        } else {
            LinkRouter.confirmExternal(url, on: window)
        }
    }

    /// Open a link libghostty detected in the output (not an OSC 8 hyperlink) and the user
    /// ⌘-clicked, resolved by `target(forDetected:)` just as a hint's is, so a click and a hint
    /// on the same text always lead to the same place. Text that leads nowhere (a path naming
    /// no file) is ignored.
    func openDetectedLink(_ value: String) {
        if let target = target(forDetected: value) { open(target) }
    }

    /// Where `link` leads, or nil when it leads nowhere (see `target(forDetected:)`).
    func target(of link: TerminalLink) -> TerminalLinkTarget? {
        link.kind == .hyperlink ? .hyperlink(link.text) : target(forDetected: link.text)
    }

    /// Where text libghostty detected in the output leads, or nil when it leads nowhere — a path
    /// naming no existing file. A path resolves as libghostty resolves a clicked one
    /// (`Surface.resolvePathForOpening`): a relative path against the shell's working directory.
    /// `~/` also expands to the home folder. A clicked path arrives already resolved when it
    /// exists, and resolves the same way here. A location in a file — `path:line` or
    /// `path:line:column`, as compilers, linters and grep print them — opens the file itself.
    func target(forDetected text: String) -> TerminalLinkTarget? {
        let url = URL(string: text)
        if let url, LinkRouter.isWeb(url) { return .web(url) }
        // Files come before the scheme case: `main.swift:12` also parses as a URL whose scheme
        // is `main.swift`.
        // libghostty's path regex keeps a sentence's closing punctuation (`see ~/notes.txt.`),
        // which its URL branch drops, so each form is also tried without it.
        let trimmed = Self.droppingTrailingPunctuation(text)
        let candidates = [text, Self.droppingLineSuffix(text), trimmed, Self.droppingLineSuffix(trimmed)]
        if let file = candidates.lazy.compactMap({ Self.existingFile($0, relativeTo: self.currentPwd) }).first {
            return .file(file)
        }
        // A path has no scheme (`/abs`, `./rel`, `~/x`, `dir/file.ext`), so one that names no
        // file leads nowhere.
        guard let url, url.scheme != nil else { return nil }
        return .other(url)
    }

    /// `text` without a trailing `:line` or `:line:column`, or unchanged when it has none.
    static func droppingLineSuffix(_ text: String) -> String {
        guard let range = text.range(of: #":\d+(:\d+)?$"#, options: .regularExpression) else {
            return text
        }
        return String(text[..<range.lowerBound])
    }

    /// `text` without trailing `.`, `,`, `;` or `:`, or unchanged when it has none.
    static func droppingTrailingPunctuation(_ text: String) -> String {
        guard let range = text.range(of: #"[.,;:]+$"#, options: .regularExpression) else {
            return text
        }
        return String(text[..<range.lowerBound])
    }

    /// Open a resolved link: an OSC 8 target under `openHyperlink`'s rules, a web URL in a
    /// browser tab, and a path or other scheme in its default app.
    func open(_ target: TerminalLinkTarget) {
        switch target {
        case .hyperlink(let value): openHyperlink(value)
        case .web(let url): LinkRouter.openWeb(url)
        case .file(let url), .other(let url): NSWorkspace.shared.open(url)
        }
    }

    /// `path` as an existing file or folder: `~/` expanded, a relative path joined to `pwd`.
    static func existingFile(_ path: String, relativeTo pwd: String?) -> URL? {
        let expanded = (path as NSString).expandingTildeInPath
        let absolute: String
        if expanded.hasPrefix("/") {
            absolute = expanded
        } else if let pwd {
            absolute = (pwd as NSString).appendingPathComponent(expanded)
        } else {
            return nil
        }
        let standardized = (absolute as NSString).standardizingPath
        guard FileManager.default.fileExists(atPath: standardized) else { return nil }
        return URL(fileURLWithPath: standardized)
    }
}
