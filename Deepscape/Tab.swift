//
//  Tab.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import Foundation

/// A labeled, selectable entry in a tab bar. A tab always contains a `pane`:
/// `.surface` for a single app view (the common case), or `.split` when the tab
/// has been subdivided into a nested pane layout. The surface fields that used to
/// live here now live on `Surface`, reached through the `.surface` pane.
struct Tab: Identifiable, Hashable {
    let id: UUID
    var title: String
    /// Whether `title` is auto-managed rather than user-chosen. `true` for programmatic
    /// and default titles (a new tab, a browser tab labeled from its page/URL): these may
    /// be overwritten automatically — e.g. a browser tab re-labels itself as the page
    /// title changes — and are excluded from the undo signature so navigation doesn't spam
    /// the undo stack. `false` once the user renames the tab: the title becomes sticky
    /// (never auto-changed) and counts as an undoable edit. A config/session carrying an
    /// explicit title but omitting the flag is treated as user-chosen (sticky).
    var autoTitle: Bool
    var configKey: String
    /// This tab's content. `.surface` renders one app; `.split` renders sub-panes.
    var pane: PaneNode
    /// Per-tab theme override: nil = inherit, "light", "dark". Lives on the tab (like
    /// `title`) rather than the surface so a subdivided tab (`.split`/`.group`) can carry
    /// it too, setting the base theme for everything inside it.
    var styleOverride: String?
    /// Whether a browser tab shows the in-content URL bar (back/forward/reload/address)
    /// above its web view. Toggled from the tab context menu; only meaningful for a
    /// `.browser` surface. Ephemeral UI state (not serialized), so it resets to hidden
    /// on relaunch.
    var showURLBar: Bool
    /// Why this web-backed (browser or app) tab is suspended, or nil while it's live: its web
    /// view (and web content process) have been torn down to reclaim memory, and the "Enter to
    /// open" card is shown in its place until the user opens it. Ephemeral UI state (not
    /// serialized), like `showURLBar`.
    var suspension: TabSuspension?
    /// Shared token linking a detached tab to the placeholder left in its old spot
    /// (leader+Enter "focus a tab"). Both the placeholder tab (whose pane is a
    /// `.detachedPlaceholder` surface) and the detached content tab carry the same value;
    /// the placeholder is distinguished by `isDetachedPlaceholder`. nil for a normal tab.
    /// Serialized as tab-level metadata (like `styleOverride`) so the link survives restart.
    /// See `WindowController.focusDetachActiveTab`.
    var detachLinkID: UUID?
    /// The ports and the file this tab has for itself.
    var claims: TabClaims

    init(id: UUID = UUID(), title: String, autoTitle: Bool = true, configKey: String = "",
         styleOverride: String? = nil, showURLBar: Bool = false, detachLinkID: UUID? = nil,
         claims: TabClaims = TabClaims(), pane: PaneNode) {
        self.id = id
        self.title = title
        self.autoTitle = autoTitle
        self.configKey = configKey
        self.styleOverride = styleOverride
        self.showURLBar = showURLBar
        self.detachLinkID = detachLinkID
        self.claims = claims
        self.pane = pane
    }

    /// Convenience for the common leaf case: a tab showing a single surface.
    init(id: UUID = UUID(), title: String, autoTitle: Bool = true, surface: Surface,
         configKey: String = "", styleOverride: String? = nil, showURLBar: Bool = false,
         detachLinkID: UUID? = nil) {
        self.init(id: id, title: title, autoTitle: autoTitle, configKey: configKey,
                  styleOverride: styleOverride, showURLBar: showURLBar,
                  detachLinkID: detachLinkID, pane: .surface(surface))
    }

    /// Build a leaf tab from a surface config, labeling it from the config's title
    /// (falling back to a name derived from the surface kind). A config that carries an
    /// explicit title but omits `autoTitle` is treated as user-chosen (sticky); a config
    /// with no title at all gets an auto-derived, auto-managed one.
    init(id: UUID = UUID(), from config: PaneConfig.SurfaceConfig, configKey: String) {
        self.init(id: id, title: config.title ?? PaneBuilder.defaultTitle(forKind: config.kind),
                  autoTitle: config.autoTitle ?? (config.title == nil),
                  configKey: configKey, styleOverride: config.style,
                  detachLinkID: config.detachLinkID.flatMap(UUID.init(uuidString:)),
                  claims: config.claims, pane: .surface(Surface(from: config)))
    }

    /// A tab carrying `other`'s surface as it moves down into a sub-pane (`splitTab`,
    /// `wrapTab`): the surface itself and the state that describes it — its automatic
    /// label, the URL bar toggle, and why it's suspended. What belongs to the tab's slot in the
    /// layout stays with `other`: a name the user gave it, its style override (which the sub-pane
    /// inherits from it anyway), config key, detach link and claims. A renamed tab's sub-pane starts with
    /// an empty automatic title, for the caller to fill from the live page.
    /// See `becomeContainer(of:)` for the tab left behind and `adoptSurface(of:)` for the way
    /// back up.
    init(carryingSurfaceOf other: Tab) {
        self.init(title: other.autoTitle ? other.title : "", showURLBar: other.showURLBar,
                  pane: other.pane)
        suspension = other.suspension
    }

    /// Turn this tab into a container holding `pane` (a split or group) once its surface has
    /// moved down to a leaf (`init(carryingSurfaceOf:)`). A name the user gave the tab stays; an
    /// automatic label moved with the surface, so the tab wears the default container title.
    /// The surface's state describes nothing here, so it's dropped.
    mutating func becomeContainer(of pane: PaneNode) {
        self.pane = pane
        if autoTitle { title = PaneBuilder.defaultContainerTitle }
        showURLBar = false
        suspension = nil
    }

    /// Take back `leaf`'s surface and the state that describes it, as an in-tab split or
    /// group collapses to that one leaf — the inverse of `init(carryingSurfaceOf:)`. A name the
    /// user gave this tab wins over the leaf's.
    mutating func adoptSurface(of leaf: Tab) {
        pane = leaf.pane
        if autoTitle {
            title = leaf.title
            autoTitle = leaf.autoTitle
        }
        showURLBar = leaf.showURLBar
        suspension = leaf.suspension
    }

    /// Take the place of `inner`, the only tab of the group this tab holds, as that group is
    /// unwrapped: its content, and whatever of its name, style, detach link and claims this tab
    /// doesn't have its own of.
    mutating func absorb(_ inner: Tab) {
        if inner.surface != nil {
            adoptSurface(of: inner)
        } else {
            pane = inner.pane
            // An automatic label only names the level being removed.
            if autoTitle && !inner.autoTitle {
                title = inner.title
                autoTitle = false
            }
        }
        styleOverride = styleOverride ?? inner.styleOverride
        detachLinkID = detachLinkID ?? inner.detachLinkID
        if claims.isEmpty { claims = inner.claims }
    }

    /// A fresh, empty "New Tab" — the default tab a window/pane falls back to so a
    /// group is never left without tabs (new window, closed last tab, empty config).
    static func newTab() -> Tab {
        Tab(title: "New Tab", surface: Surface(content: .new))
    }

    /// The title to show wherever this tab is presented to the user (tab pills, menus,
    /// the "Move to" section header). When `title` is empty — the canonical state of an
    /// auto-titled tab that has no explicit label yet, e.g. a fresh Browser/Terminal tab
    /// or one whose title the user cleared — it falls back to the surface kind's default
    /// name ("Browser"/"Terminal"/…), or "Group" for a container (`.split`/`.group`) tab.
    /// A browser tab re-labels itself from its page as it loads (see `applyAutoTitle`), so
    /// this fallback is only what shows before then. Single source of truth for the default
    /// label, so the stored `title` can stay empty rather than duplicating the label string.
    var displayTitle: String {
        if !title.isEmpty { return title }
        return surface.map { PaneBuilder.defaultTitle(forKind: $0.app) } ?? PaneBuilder.defaultContainerTitle
    }

    /// Whether the tab shows its "Enter to open" card instead of its page: it's suspended, its page
    /// needs the user's approval (`Surface.needsApproval`), or it's a browser tab with a seed URL and
    /// auto-open off that hasn't been opened this session (`startOpened`). The one rule behind both the card (`TabViewStore.syncWebHost`)
    /// and the pane hiding the URL bar while it shows — so a tab whose page is live must never
    /// match it, which is why turning auto-open off on a live tab also marks it opened.
    var awaitsOpen: Bool {
        if suspension != nil { return true }
        guard let surface, let browser = surface.browser else { return false }
        if surface.needsApproval, browser.url != nil { return true }
        return browser.initialUrl != nil && !browser.autoOpen && !browser.startOpened
    }

    /// The surface this tab shows, or nil when the tab is subdivided (`.split`).
    var surface: Surface? {
        if case .surface(let s) = pane { return s }
        return nil
    }

    /// Stable id of the surface this tab shows — the key under which the surface's
    /// live view is stored (see `TabViewStore`). nil when the tab is subdivided
    /// (`.split`/`.group`), which has no surface of its own. Unlike the tab id, this
    /// survives the surface moving between tabs (split/collapse, and later cross-window
    /// moves), so the live view is never recreated.
    var surfaceID: UUID? { surface?.id }

    /// Keep whatever still needs approval (`Surface.needsApproval`) from starting by itself, by its own
    /// settings, everywhere in this tab.
    mutating func disarmUnapproved() {
        updateSurface { $0.disarmIfUnapproved() }
        for group in pane.allGroups {
            for index in group.tabs.indices { group.tabs[index].updateSurface { $0.disarmIfUnapproved() } }
        }
    }

    /// This tab followed by every tab nested inside it, at any depth. A tab holding a layout
    /// stands for what's inside it, so per-tab state shown on its pill — the attention ring,
    /// media icons, usage indicator — is gathered over this.
    var subtreeTabs: [Tab] { [self] + pane.allGroups.flatMap(\.tabs) }

    /// Whether `group` is nested anywhere inside this tab. Such a group can't take this tab: the
    /// tab would contain itself, and every walk of the pane tree would recurse until the stack
    /// overflows.
    func contains(_ group: TabGroup) -> Bool { pane.allGroups.contains { $0 === group } }

    /// A blank "New Tab" — the tab type selector, with nothing loaded into it yet. Used to
    /// decide when closing the tab is pointless (it would only be replaced by another).
    var isNewTab: Bool { surface?.app == .new }

    /// Whether this tab is a placeholder standing in for content detached into another
    /// window (leader+Enter "focus a tab"). Its content lives in the detached tab that
    /// shares its `detachLinkID`.
    var isDetachedPlaceholder: Bool { surface?.app == .detachedPlaceholder }

    /// Whether the tab shows the inline close (X). Every tab is closeable **except a "pinned"
    /// one** — a tab that carries something the user deliberately set up, judged on the tab's
    /// own fields only ("directly"), never its descendants. A tab is *not* closeable when it
    /// has a custom (user-chosen) title, is a browser with a seed `initialUrl`, is a terminal
    /// with a seed `command`, or is a detached placeholder (a system stub). Everything else — a
    /// blank New Tab, an auto-titled browser/terminal/plugin, or an un-renamed split/group
    /// container — is closeable; closing a container this way closes its whole subtree (same
    /// path as the context-menu Close).
    var isCloseable: Bool {
        if isDetachedPlaceholder { return false }
        if !autoTitle { return false }           // a custom, user-chosen (sticky) title
        switch surface?.content {
        case .browser(let b): return b.initialUrl == nil
        case .terminal(let t): return t.command == nil
        default: return true                     // .new, .plugin, or a container tab (nil surface)
        }
    }

    /// Mutate this tab's surface in place. No-op when the tab is subdivided.
    mutating func updateSurface(_ mutate: (inout Surface) -> Void) {
        guard case .surface(var s) = pane else { return }
        mutate(&s)
        pane = .surface(s)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: Tab, rhs: Tab) -> Bool {
        lhs.id == rhs.id
            && lhs.title == rhs.title
            && lhs.autoTitle == rhs.autoTitle
            && lhs.configKey == rhs.configKey
            && lhs.styleOverride == rhs.styleOverride
            && lhs.showURLBar == rhs.showURLBar
            && lhs.suspension == rhs.suspension
            && lhs.detachLinkID == rhs.detachLinkID
            && lhs.claims == rhs.claims
            && lhs.pane == rhs.pane
    }
}
