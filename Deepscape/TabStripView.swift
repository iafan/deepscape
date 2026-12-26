//
//  TabStripView.swift
//  Deepscape
//
//  The single source of truth for how a tab bar is configured — items, colors,
//  active-tab highlight, notification dots, inactive dimming, and the click /
//  right-click wiring. Both the window's tab bar (ContentView) and split-pane tab
//  bars (PaneView) render this, so their appearance and behavior can't drift.
//
//  It renders only the configured `TabBar`; callers own the surrounding chrome
//  (frame height, background, drag strip).
//

import AppKit
import SwiftUI

/// The privacy-mode badge shown before a tab's label on incognito tabs. A concrete
/// `TabBar.TabBadge` living on the app side so the dumb `TabBar` stays free of the `Profile`
/// model (and previewable): it names the asset from `Profile.privacyIconAssetName`, the single
/// source of truth for that glyph.
struct PrivacyBadge: TabBar.TabBadge {
    var opacity: Double = 0.5
    var assetName: String { Profile.privacyIconAssetName }
}

struct TabStripView: View {
    let tabs: [Tab]
    let selectedTabID: UUID?
    let toolbarStyle: ToolbarStyle
    /// Where the strip sits; `left`/`right` render the tabs vertically.
    var toolbarPosition: ToolbarPosition = .top
    /// Toolbar color scheme, from `AppSettings.toolbarColorScheme(forSelectedTab:)`.
    let colorScheme: ColorScheme
    let isWindowFocused: Bool
    /// Index accented while its context menu is open, or nil.
    let accentedIndex: Int?
    /// Per-window color overrides for this tab bar; `nil` for each color keeps the theme
    /// default. Only the top-level toolbar receives these (nested panes pass `nil`).
    var tabBarColors: TabBarColors? = nil
    /// Breathing room between the visible tabs and the strip's outer edges. Applied inside
    /// the strip so the reactive area still reaches the edges — see `TabBar.contentInset`.
    var contentInset: CGFloat = 0

    /// Selecting an existing tab at the given index. Fires on every click, including a
    /// click on the already-selected tab (so a container tab can re-activate its pane).
    var onSelect: (Int) -> Void
    /// Double-clicking the tab at the given index.
    var onDoubleClick: ((Int) -> Void)? = nil
    /// Right-clicking the tab at the given index.
    var onRightClick: (Int, NSView, NSEvent) -> Void
    /// Right-clicking the tab bar background (not on a tab).
    var onBackgroundRightClick: (NSView, NSEvent) -> Void
    /// Closing the tab at the given index via its inline X button. `nil` disables the
    /// close affordance entirely (no X shown on any tab).
    var onClose: ((Int) -> Void)? = nil
    /// Clicking a tab's mic/camera/audio status glyph: navigate to the given surface (the first
    /// one at/under that tab actually producing the signal). `nil` leaves the glyphs as plain,
    /// non-interactive indicators.
    var onNavigateToSurface: ((UUID) -> Void)? = nil
    /// Whether the dragged tab may be dropped onto this strip.
    var canDropTab: (UUID) -> Bool = { _ in true }
    /// A tab was dropped onto this strip at the given insertion index (drag-and-drop).
    var onDropTab: ((UUID, Int) -> Void)? = nil
    /// Files were dropped onto this strip at the given insertion index — open them as tabs.
    var onDropFiles: (([URL], Int) -> Void)? = nil
    /// A tab dragged out of this strip was dropped in empty space — detach it into a new
    /// window at the given screen frame (the detach-preview frame the drag was showing).
    var onDetachTab: ((UUID, CGRect?) -> Void)? = nil
    /// The source pane's frame in screen coordinates, evaluated lazily at drag start.
    var paneScreenFrame: (() -> CGRect?)? = nil

    @ObservedObject private var eventBus = EventBus.shared
    @ObservedObject private var mediaStore = SurfaceMediaStateStore.shared
    @ObservedObject private var controlStore = SurfaceControlStore.shared

    /// Each tab's usage-indicator level by tab id, its share of this strip's tabs' total; a tab
    /// without one shows no indicator. Held as state, not observed from `TabUsageTracker`, so a
    /// token only redraws the strip when it changes this strip's levels — see
    /// `refreshUsageLevels`. Keyed by id so tabs added before the next refresh just go without.
    @State private var usageLevels: [UUID: Double] = [:]

    /// Recompute `usageLevels` from a snapshot of `TabUsageTracker.counts`, assigning only on a
    /// change so an equal result leaves the strip untouched. `counts` is empty while "Highlight
    /// recently used tabs" is off, which leaves every level `nil`.
    private func refreshUsageLevels(_ counts: [UUID: Int]) {
        let levels = TabUsageIndicator.levels(for: tabs.map { TabUsageTracker.tokens(in: $0, from: counts) })
        let byID = Dictionary(zip(tabs, levels).compactMap { tab, level in
            level.map { (tab.id, $0) }
        }, uniquingKeysWith: { first, _ in first })
        if byID != usageLevels { usageLevels = byID }
    }

    private var highlightedTabs: Set<Int> {
        Set(tabs.enumerated().compactMap { i, tab in
            hasNotification(tab) ? i : nil
        })
    }

    /// Whether a tab has an attention cue — a notification or a waiting JS dialog (see
    /// `EventBus.tabAttentionTypes`); both ring the tab identically.
    private func hasAttention(_ tabID: UUID) -> Bool {
        EventBus.tabAttentionTypes.contains { eventBus.has(sourceTabID: tabID, type: $0) }
    }

    /// True if the tab has an attention cue itself, or — for a tab that hosts a
    /// nested split/group — if any of its descendant tabs does.
    private func hasNotification(_ tab: Tab) -> Bool {
        tab.subtreeTabs.contains { hasAttention($0.id) }
    }

    /// The first surface at or beneath `tab` that `matches` — the tab's own surface first, then its
    /// descendants (a group/split tab reflects what its hidden children are doing), in
    /// `Tab.subtreeTabs` order. `nil` if none, so a non-nil result both means "show this icon" and
    /// names where a click should navigate.
    private func firstSurface(in tab: Tab, where matches: (UUID) -> Bool) -> UUID? {
        tab.subtreeTabs.lazy.compactMap(\.surfaceID).first(where: matches)
    }

    /// The clickable status glyphs for what a tab is doing — controlled by a program, using media —
    /// in a stable order. Each carries the surface a click should navigate to.
    private func statuses(_ tab: Tab) -> [TabBar.StatusIcon] {
        var statuses: [TabBar.StatusIcon] = []
        func add(_ glyph: RoundGlyphButton.Glyph, where matches: (UUID) -> Bool) {
            if let sid = firstSurface(in: tab, where: matches) {
                statuses.append(.init(glyph: glyph, surfaceID: sid))
            }
        }
        add(.asset("ControlledTab")) { controlStore.isControlled($0) }
        add(.symbol("mic.fill")) { mediaStore.state(for: $0).microphone }
        add(.symbol("video.fill")) { mediaStore.state(for: $0).camera }
        add(.symbol("speaker.wave.2.fill")) { mediaStore.state(for: $0).playingAudio }
        return statuses
    }

    var body: some View {
        let settings = AppSettings.shared
        let theme = ThemeContext(scheme: colorScheme)
        let highlightActive = settings.highlightActiveTab.boolValue && isWindowFocused
        // The dumb `TabBar` carries the strip's whole appearance; `DraggableTabBar` wraps it
        // with the tab drag-and-drop mechanics (which pull in the window/AppKit stack) so the
        // presentation stays a single, previewable source of truth.
        DraggableTabBar(
            base: TabBar(
                style: toolbarStyle.tabBarStyle,
                axis: toolbarPosition.isVertical ? .vertical : .horizontal,
                tooltipPlacement: toolbarPosition.tooltipPlacement,
                // Each item carries the full title; TabBar limits and truncates it per axis and
                // shows the full text in a tooltip when it's clipped.
                items: tabs.map { tab in
                    // A browser tab carries the privacy-mode badge when its own profile is private —
                    // per-tab, so it follows the tab when moved to another window.
                    let badge: (any TabBar.TabBadge)? = (tab.surface?.app == .browser && tab.surface?.profileKind.isPrivate == true)
                        ? PrivacyBadge() : nil
                    return .init(content: .text(tab.displayTitle), leadingBadge: badge,
                                 trailingStatuses: statuses(tab), usage: usageLevels[tab.id], id: tab.id)
                },
                selectedIndex: tabs.firstIndex { $0.id == selectedTabID },
                highlightBgColor: highlightActive ? theme.color("colors.selectionBg") : nil,
                highlightFgColor: highlightActive ? theme.color("colors.selectionFg") : nil,
                fgColor: theme.fg,
                headingColor: theme.color("colors.heading"),
                backgroundColor: theme.bg,
                selectionColor: theme.color("colors.selectionBg"),
                animateSelection: settings.animateTabSelection.boolValue,
                tabBarBackgroundColor: tabBarColors?.background?.color,
                inactiveButtonBackgroundColor: tabBarColors?.inactiveButtonBackground?.color,
                inactiveButtonTextColor: tabBarColors?.inactiveButtonText?.color,
                activeButtonBackgroundColor: tabBarColors?.activeButtonBackground?.color,
                activeButtonTextColor: tabBarColors?.activeButtonText?.color,
                highlightedTabs: highlightedTabs,
                animateHighlightedTabs: settings.animateHighlightedTabs.boolValue,
                dimmed: settings.dimInactiveWindowTabs.boolValue && !isWindowFocused,
                onSelect: { index in
                    if index >= 0, index < tabs.count { onSelect(index) }
                },
                onRightClick: onRightClick,
                onBackgroundRightClick: onBackgroundRightClick,
                accentedIndex: accentedIndex,
                // Every tab that isn't "pinned" (see `Tab.isCloseable`: a custom title, or a seed
                // URL/command) gets an inline close button — closing it discards nothing the user
                // deliberately configured. Only wired when the host supplies an `onClose`.
                closeableTabs: onClose == nil ? [] : Set(tabs.enumerated().compactMap { i, tab in
                    tab.isCloseable ? i : nil
                }),
                alwaysShowCloseButtons: settings.alwaysShowTabCloseButtons.boolValue,
                tintCloseableTabs: settings.tintNonPinnedTabs.boolValue,
                onClose: onClose,
                onStatusClick: onNavigateToSurface,
                contentInset: contentInset
            ),
            tabIDs: tabs.map(\.id),
            onDoubleClick: onDoubleClick.map { handler in
                { index in if index >= 0, index < tabs.count { handler(index) } }
            },
            canDropTab: canDropTab,
            onDropTab: onDropTab,
            onDropFiles: onDropFiles,
            onDetachTab: onDetachTab,
            paneScreenFrame: paneScreenFrame,
            visualizeDragAreas: settings.visualizeDragAreas.boolValue
        )
        .onReceive(TabUsageTracker.shared.$counts) { refreshUsageLevels($0) }
        // A tab added, closed or moved in or out of a nested group changes whose tokens sum
        // into which pill, with no token recorded.
        .onChange(of: tabs.map { $0.subtreeTabs.map(\.id) }) {
            refreshUsageLevels(TabUsageTracker.shared.counts)
        }
    }
}
