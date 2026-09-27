//
//  NamedTarget.swift
//  Deepscape
//
//  Named link targets: `<a target="name">` and `window.open(url, "name")` load into the pane
//  that carries that name, creating it on first use (see `SurfaceRegistry+NamedTargets`).
//
//  A name is scoped by the pane that opened it: the opener carries a saved `targetScope`, and
//  each pane it names carries `NamedTarget(scope:name:)`. Two unrelated pages that both say
//  `target="discussion"` therefore never share (or steal) a pane, while the lookup itself
//  spans every window — a target moved to another window or display is still found. A copied
//  layout gets fresh scopes (`PaneConfig.withFreshTargetScopes`), so a copy never takes over
//  the original's panes.
//

import Foundation

/// A pane's identity as a link target: the opener's scope plus the name the page used.
struct NamedTarget: Codable, Equatable, Hashable {
    var scope: String
    var name: String
}

enum TargetScope {
    /// A fresh scope id: short, random, and only ever compared for equality.
    static func mint() -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<10).map { _ in alphabet.randomElement()! })
    }
}

/// How a target pane is created when no pane carries its name yet — the third argument of
/// `window.open`. Ignored when the pane exists, except `focus`.
struct TargetFeatures: Equatable {
    enum Edge: String {
        case left, right, above, below

        var orientation: PaneOrientation {
            switch self {
            case .left, .right: return .horizontal
            case .above, .below: return .vertical
            }
        }

        /// Whether the new pane goes before its anchor in the split.
        var leading: Bool { self == .left || self == .above }
    }

    enum Placement: Equatable {
        /// A new tab beside the opener (or `of` pane), as a browser opens a named window.
        case tab
        case split(Edge)
        case window
    }

    var placement: Placement = .tab
    /// Name (in the opener's scope) of the pane to place the new one beside, instead of the
    /// opener.
    var of: String?
    /// Give the target keyboard focus and raise its window. Off by default, so a list driving
    /// other panes keeps the keyboard.
    var focus = false

    /// The prefix on Deepscape's own feature keys, so they can't collide with the standard
    /// `window.open` features (`popup`, `noopener`, `width`, …) or a future one.
    static let keyPrefix = "x-deepscape-"

    init() {}

    /// Parse a `window.open` features string: comma-separated `key=value` or bare `key`
    /// tokens (`"x-deepscape-split=right,x-deepscape-of=discussion,x-deepscape-focus"`).
    /// Tokens without the prefix — such as the `width`/`height` a page sends for a popup —
    /// are ignored.
    init(parsing string: String) {
        for token in string.split(separator: ",") {
            let parts = token.split(separator: "=", maxSplits: 1)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard let prefixed = parts.first?.lowercased(), prefixed.hasPrefix(Self.keyPrefix) else { continue }
            let key = prefixed.dropFirst(Self.keyPrefix.count)
            let value = parts.count > 1 ? parts[1] : nil
            switch key {
            case "split":
                if let edge = value.flatMap({ Edge(rawValue: $0.lowercased()) }) { placement = .split(edge) }
            case "tab":
                placement = .tab
            case "window":
                placement = .window
            case "of":
                of = value.flatMap { $0.isEmpty ? nil : $0 }
            case "focus":
                focus = value.map { !["0", "no", "false"].contains($0.lowercased()) } ?? true
            default:
                break
            }
        }
    }
}

/// What a target pane shows for a URL: a `deepscape://app/<name>/?<args>` URL is that plugin
/// app with those args (the scheme nested apps already use); any other URL is a browser page.
enum TargetContent: Equatable {
    case browser(URL)
    case plugin(name: String, args: [String: String])

    /// nil for a URL a pane can't show — one that hands off to another app (`mailto:`,
    /// `zoommtg:`), which the page's own navigation handles instead.
    init?(url: URL) {
        switch url.scheme?.lowercased() {
        case "deepscape" where url.host == "app":
            guard let name = url.pathComponents.dropFirst().first, !name.isEmpty else { return nil }
            var args: [String: String] = [:]
            for item in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] {
                args[item.name] = item.value ?? ""
            }
            self = .plugin(name: name, args: args)
        case "http", "https", "file", "deepscape":
            self = .browser(url)
        default:
            return nil
        }
    }

    /// The surface content and args this shows.
    var surfaceContent: (content: Surface.Content, args: [String: String]) {
        switch self {
        case .browser(let url): return (.browser(Surface.Browser(currentUrl: url)), [:])
        case .plugin(let name, let args): return (.plugin(name: name), args)
        }
    }
}
