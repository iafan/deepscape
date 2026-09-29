//
//  PaneTreeView.swift
//  Deepscape
//
//  Recursive SwiftUI rendering of a split-view pane tree. A `.split` node lays
//  its children out with draggable (ephemeral) dividers; a `.group` node renders
//  a self-contained pane — its own in-content tab bar plus the selected tab's
//  surface.
//
//  See docs/internal/split-views-plan.md.
//

import Combine
import SwiftUI

/// Renders a live pane tree. Shared across all panes: one `TabViewStore` owns
/// every tab's surface, and `projectDir` comes from the window.
struct PaneTreeView: View {
    let node: PaneNode
    let store: TabViewStore
    let projectDir: String?
    @ObservedObject var windowController: WindowController
    /// The explicit style override an ancestor forced onto this subtree (the window
    /// override, or a parent tab's `styleOverride`), propagated unchanged through nodes
    /// that don't override. Nil on a pure-inherit chain, where the global style — and a
    /// terminal's own default theme — apply. See `AppSettings.toolbarColorScheme`.
    var inheritedScheme: ColorScheme? = nil
    /// Whether this node still belongs to the window's top-level layout (the window root
    /// and any split panes directly under it), as opposed to a pane nested inside a tab's
    /// own subdivision. Only top-level panes carry the window personalization. Tracked
    /// separately from `inheritedScheme` because a window-level override makes the root's
    /// inherited scheme non-nil while it is still top-level.
    var isTopLevel: Bool = true

    var body: some View {
        switch node {
        case .group(let group):
            PaneView(group: group, store: store, projectDir: projectDir,
                     windowController: windowController, inheritedScheme: inheritedScheme,
                     isTopLevel: isTopLevel)
        case .split(let split):
            // The split's dividers follow the inherited theme (the global style at the
            // root), so a themed subtree's gaps match its panes.
            let scheme = AppSettings.shared.toolbarColorScheme(forSelectedTab: nil, inherited: inheritedScheme)
            RatioSplitView(node: split, colorScheme: scheme) { child in
                // A split's children keep the parent's override chain and top-level status —
                // a split doesn't itself override or nest.
                PaneTreeView(node: child, store: store, projectDir: projectDir,
                             windowController: windowController, inheritedScheme: inheritedScheme,
                             isTopLevel: isTopLevel)
            }
        case .surface:
            // A bare surface as a tree node (not owned by a tab) isn't produced by the
            // current UI — splits are built from tab groups. Rendered empty for
            // exhaustiveness; hosting a bare surface would need store keying by surface id.
            Color.clear
        }
    }
}

/// Lays child panes out along one axis, sized by `node.ratios`, with draggable
/// dividers that adjust the ratios.
struct RatioSplitView<Child: View>: View {
    @ObservedObject var node: SplitNode
    /// Theme for the dividers between panes, so they match the subtree's scheme.
    var colorScheme: ColorScheme = .dark
    @ViewBuilder let child: (PaneNode) -> Child

    private let dividerThickness: CGFloat = 4
    private let minFraction: CGFloat = 0.05

    @State private var dragStartRatios: [Double]?

    /// A coordinate space fixed to this split's container. The divider drag is
    /// measured here, NOT in the divider's own (moving) frame — otherwise the
    /// divider trails the pointer and jitters as it re-lays-out mid-drag.
    private var spaceName: String { "split-\(node.id.uuidString)" }

    var body: some View {
        GeometryReader { geo in
            let horizontal = node.orientation == .horizontal
            let axisLength = horizontal ? geo.size.width : geo.size.height
            let dividerCount = max(node.children.count - 1, 0)
            let available = max(axisLength - dividerThickness * CGFloat(dividerCount), 0)

            let layout = horizontal
                ? AnyLayout(HStackLayout(spacing: 0))
                : AnyLayout(VStackLayout(spacing: 0))

            layout {
                ForEach(Array(node.children.enumerated()), id: \.element.id) { index, childNode in
                    let size = CGFloat(node.ratios[safe: index] ?? 0) * available
                    child(childNode)
                        .frame(
                            width: horizontal ? size : nil,
                            height: horizontal ? nil : size
                        )
                    if index < node.children.count - 1 {
                        divider(horizontal: horizontal, index: index, available: available)
                    }
                }
            }
            .coordinateSpace(name: spaceName)
        }
    }

    private func divider(horizontal: Bool, index: Int, available: CGFloat) -> some View {
        PaneDivider(
            orientation: horizontal ? .vertical : .horizontal,
            thickness: dividerThickness,
            colorScheme: colorScheme,
            coordinateSpace: .named(spaceName),
            onChanged: { translation in
                let start = dragStartRatios ?? node.ratios
                if dragStartRatios == nil { dragStartRatios = start }
                guard available > 0 else { return }
                let t = horizontal ? translation.width : translation.height
                var delta = Double(t / available)
                // Clamp so neither neighbor shrinks below the minimum.
                let minF = Double(minFraction)
                delta = max(delta, minF - start[index])
                delta = min(delta, start[index + 1] - minF)
                var updated = start
                updated[index] += delta
                updated[index + 1] -= delta
                node.ratios = updated
            },
            onEnded: {
                dragStartRatios = nil
                // The session watches groups, not splits (`observeGroups`), so without
                // this a resize alone would be lost to a crash before quit.
                SessionManager.shared.markDirty()
            }
        )
        // A split divider that runs under the window's top drag band carves a hole in it, so
        // hover + the resize drag reach the divider there instead of dragging the window (the
        // same opt-in tabs and the URL bar use). Square corners match the thin divider; a
        // divider away from the band publishes too and is simply clipped out by the overlay.
        .titleBarInteractive(cornerRadius: 0)
    }
}

/// A thin draggable resize handle shared by split panes and the vertical tab
/// sidebar. It blends with the theme background at rest and highlights while
/// hovered or dragged. Drag translation is reported in `coordinateSpace`, which
/// callers pin to a stable container so the handle doesn't jitter as it re-lays-out.
struct PaneDivider: View {
    /// `.vertical` = a tall thin bar dragged left/right (resizes width);
    /// `.horizontal` = a wide thin bar dragged up/down (resizes height).
    enum Orientation { case vertical, horizontal }

    let orientation: Orientation
    var thickness: CGFloat = 4
    /// Theme this divider is drawn in, so it matches the panes it sits between.
    var colorScheme: ColorScheme = .dark
    /// The divider's colors, resolved at its scheme.
    private var theme: ThemeContext { ThemeContext(scheme: colorScheme) }
    /// When true, the divider's fill is transparent so a gradient behind it (a
    /// top-level group's gradient background) shows through continuously.
    var transparentBackground: Bool = false
    let coordinateSpace: CoordinateSpace
    let onChanged: (_ translation: CGSize) -> Void
    let onEnded: () -> Void

    @State private var hovered = false
    @State private var dragging = false

    /// A 2px line down the middle of the divider that fades out over the last 24px at
    /// each end, in the given color.
    private func splitLine(color base: Color) -> some View {
        let vertical = orientation == .vertical
        return FadingLine(axis: vertical ? .vertical : .horizontal, color: base)
            .frame(width: vertical ? 2 : nil, height: vertical ? nil : 2)
    }

    var body: some View {
        let highlighted = hovered || dragging
        Rectangle()
            .fill(transparentBackground ? Color.clear : theme.bg)
            .frame(
                width: orientation == .vertical ? thickness : nil,
                height: orientation == .vertical ? nil : thickness
            )
            // The 2px line down the middle of the divider. When hovered/dragged it takes
            // the selection color to mark the active split; otherwise it's a faint
            // foreground line shown only when the "show split lines" setting is on.
            .overlay {
                if highlighted {
                    splitLine(color: theme.color("colors.selectionBg"))
                } else if AppSettings.shared.showSplitLines.boolValue {
                    splitLine(color: theme.fg.opacity(0.06))
                }
            }
            .contentShape(Rectangle())
            .onHover { inside in
                hovered = inside
                if inside {
                    (orientation == .vertical ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).push()
                } else {
                    NSCursor.pop()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: coordinateSpace)
                    .onChanged { value in
                        dragging = true
                        onChanged(value.translation)
                    }
                    .onEnded { _ in
                        dragging = false
                        onEnded()
                    }
            )
    }
}

/// A single pane: an optional in-content tab bar plus the selected tab's surface.
/// The tab bar reuses the exact `TabBar` configuration ContentView uses for the
/// window, so a pane's tabs look and behave identically to a window's tabs.
struct PaneView: View, ThemeResolvingHost {
    @ObservedObject var group: TabGroup
    let store: TabViewStore
    let projectDir: String?
    @ObservedObject var windowController: WindowController
    /// Explicit style override forced onto this pane by an ancestor (window or parent
    /// tab), or nil on a pure-inherit chain (see `PaneTreeView.inheritedScheme`).
    var inheritedScheme: ColorScheme? = nil
    /// Whether this pane belongs to the window's top-level layout (see
    /// `PaneTreeView.isTopLevel`). Only top-level panes carry the window personalization.
    var isTopLevel: Bool = true

    /// Width captured at the start of a sidebar-divider drag, so translation is applied
    /// against a stable base (mirrors RatioSplitView's `dragStartRatios`).
    @State private var dragStartWidth: CGFloat?

    /// The tab strip's natural content length (from `TabContentLengthPreference`), used to
    /// decide how much of a horizontal strip's traffic-light clearance can be mirrored on
    /// the far side to keep the tabs centered before they need the space.
    @State private var tabsContentLength: CGFloat = 0

    /// Stable coordinate space for measuring the sidebar-divider drag, pinned to this
    /// pane so the divider doesn't jitter as the strip width changes mid-drag.
    private var paneSpaceName: String { "pane-\(group.id.uuidString)" }

    /// Padding that keeps the tab strip clear of the window's obstructions (the traffic
    /// lights), given the overlap `ObstructionReader` measured for this strip. A vertical
    /// strip pushes its tabs *down* below the lights; a horizontal strip insets its leading
    /// edge past them and mirrors that inset on the trailing edge so the tabs stay centered
    /// — shrinking the mirror toward zero as the tabs fill the row, so they reclaim the
    /// space rather than scroll prematurely.
    private func stripObstructionPadding(_ insets: ObstructionInsets) -> EdgeInsets {
        if group.toolbarPosition.isVertical {
            return EdgeInsets(top: insets.top, leading: 0, bottom: 0, trailing: 0)
        }
        let lead = insets.leading
        guard lead > 0 else { return EdgeInsets() }
        // Room left on the row after clearing the lights and laying out the tabs.
        let slack = group.frameInWindow.width - lead - tabsContentLength
        let mirror = max(0, min(lead, slack))
        return EdgeInsets(top: 0, leading: lead, bottom: 0, trailing: mirror)
    }

    /// Breathing room between the tab strip and the pane edges, on all sides, so the
    /// strip doesn't touch the edges (applies to both horizontal and vertical strips).
    /// Shrinks with the toolbar size so Compact and Tiny read as progressively tighter.
    private var stripInset: CGFloat {
        switch group.toolbarStyle {
        case .large: 8
        case .compact: 5
        case .tiny: 3
        }
    }

    /// Thickness of the toolbar band (matching the tab strip's own size) used to place the
    /// personalization background behind the pane: the strip's intrinsic height for a
    /// horizontal toolbar, or the sidebar width for a vertical one.
    private var toolbarBandThickness: CGFloat {
        group.toolbarPosition.isVertical
            ? group.toolbarWidth
            : TabBar.intrinsicHeight(for: group.toolbarStyle.tabBarStyle) + stripInset * 2
    }

    /// Which edge the toolbar band hugs, so the personalization sits over the tab strip.
    private var toolbarBandAlignment: Alignment {
        switch group.toolbarPosition {
        case .top: return .top
        case .bottom: return .bottom
        case .left: return .leading
        case .right: return .trailing
        }
    }

    // ThemeResolvingHost: a pane resolves against its selected tab and the override its
    // ancestor forced on it. `contentTheme`/`toolbarTheme` (+ their schemes) come free.
    var themeSelectedTab: Tab? { group.selectedTab }
    var themeInheritedScheme: ColorScheme? { inheritedScheme }

    /// Whether this pane is the window's active pane. Only the active pane shows the
    /// focused tab-highlight, so a split reads like several independent windows.
    private var isActivePane: Bool {
        windowController.activeGroupID == group.id
    }

    /// Corner radius applied to a leaf surface when `roundedPaneCorners` is enabled.
    /// Shared with the full-screen window rounding so the two stay in sync.
    static let paneCornerRadius: CGFloat = 8

    /// How far the toolbar's fill bleeds past its content-facing edge — enough to cover
    /// the split bar between the strip and the content plus the content's rounded corner,
    /// so the fill sits behind that seam rather than stopping at the strip.
    private var gradientBleed: CGFloat { Self.paneCornerRadius + 4 }

    /// Which edge the toolbar's fill bleeds toward (the content-facing edge).
    private var gradientBleedEdge: Edge.Set {
        switch group.toolbarPosition {
        case .top: return .bottom
        case .bottom: return .top
        case .left: return .trailing
        case .right: return .leading
        }
    }

    /// The bleed as insets: how far the fill reaches past the strip, under the content, on
    /// each side.
    private var bleedInsets: EdgeInsets {
        let edge = gradientBleedEdge
        func inset(_ side: Edge.Set) -> CGFloat { edge.contains(side) ? gradientBleed : 0 }
        return EdgeInsets(top: inset(.top), leading: inset(.leading),
                          bottom: inset(.bottom), trailing: inset(.trailing))
    }

    /// Start (opaque) and end (transparent) of the gradient, mirrored per toolbar edge
    /// so it always runs toward the content: right → bottom-right to top-left;
    /// bottom → top-left to bottom-right; top/left → bottom-left to top-right.
    private var gradientDirection: (start: UnitPoint, end: UnitPoint) {
        switch group.toolbarPosition {
        case .right: return (.bottomTrailing, .topLeading)
        case .bottom: return (.topLeading, .bottomTrailing)
        case .top, .left: return (.bottomLeading, .topTrailing)
        }
    }

    /// Whether this pane draws the window's background fill behind its toolbar. Only
    /// top-level panes carry it, and only when the window defines a non-empty fill.
    private var hasPersonalization: Bool {
        isTopLevel && windowController.personalization?.background?.isEffectivelyEmpty == false
    }

    /// The top-level tab bar's color overrides, if any. Only the top-level toolbar carries
    /// them; nested split panes keep the theme defaults.
    private var tabBarColors: TabBarColors? {
        isTopLevel ? windowController.personalization?.tabBar : nil
    }

    /// The window's personalization drawn behind the toolbar area of top-level panes,
    /// bleeding past the strip so it also covers the split bar and the child pane's
    /// rounded corner. A solid color fills flatly; a gradient runs toward the content
    /// (a missing color reads as the theme background at full transparency, so a single
    /// color fades into nothing); an image is cover-fit (stretched to fill, cropped); a
    /// wallpaper app's page fills the same area.
    /// Empty for nested panes and undefined personalization.
    @ViewBuilder private var personalizationBackground: some View {
        if hasPersonalization, let background = windowController.personalization?.background {
            switch background {
            case .solid(let color):
                // A background is not clipped, so the negative padding overflows the
                // color past the strip's content-facing edge into the content region.
                color.color
                    .padding(gradientBleedEdge, -gradientBleed)
            case .gradient(let gradient):
                let bg = toolbarTheme.bg
                let start = gradient.start?.color ?? bg.opacity(0)
                let end = gradient.end?.color ?? bg.opacity(0)
                let direction = gradientDirection
                LinearGradient(
                    gradient: Gradient(colors: [start, end]),
                    startPoint: direction.start,
                    endPoint: direction.end
                )
                .padding(gradientBleedEdge, -gradientBleed)
            case .image:
                if let image = windowController.personalizationImage {
                    // Cover-fit: fill the strip extended by the bleed on the content edge,
                    // so the image reaches under the split bar and the child's rounded
                    // corner exactly like the solid/gradient fills. The negative padding
                    // must sit outside the clip so the clip region includes the bleed;
                    // clipping outside it would crop the image back to the bare strip.
                    Color.clear
                        .overlay(
                            Image(nsImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        )
                        .clipped()
                        .padding(gradientBleedEdge, -gradientBleed)
                }
            case .wallpaper(let wallpaper):
                // Each top-level pane runs its own instance of the app (see
                // `PluginWallpaperView`), sized to the strip plus the bleed like the fills above.
                PluginWallpaperView(wallpaper: wallpaper, projectDir: projectDir,
                                    appOverrides: store.appOverrides,
                                    reloadToken: windowController.pluginReloadToken,
                                    hiddenInsets: bleedInsets,
                                    colorScheme: toolbarColorScheme)
                    .padding(gradientBleedEdge, -gradientBleed)
            }
        }
    }

    var body: some View {
        paneLayout
            // The personalization + its bleed, drawn as a band at the toolbar edge BEHIND the
            // whole pane (so it shows under the content's rounded corners and seam). Kept
            // separate from the strip itself, which sits in front for hit-testing.
            .background(alignment: toolbarBandAlignment) {
                personalizationBackground
                    .frame(
                        width: group.toolbarPosition.isVertical ? toolbarBandThickness : nil,
                        height: group.toolbarPosition.isVertical ? nil : toolbarBandThickness
                    )
            }
            .background(toolbarTheme.bg)
            // Report this pane's window-relative frame so keyboard navigation can treat
            // panes like windows (converted to screen coords live, at navigation time).
            .background(PaneFrameReporter {
                group.frameInWindow = $0
                group.frameInWindowChanged.send($0)
            })
            // Each pane owns its color scheme (from its selected tab's toolbar style).
            .preferredColorScheme(toolbarColorScheme)
    }

    /// Arranges the tab strip and content according to `group.toolbarPosition`.
    /// Top/bottom stack vertically; left/right place a vertical strip beside the content.
    @ViewBuilder private var paneLayout: some View {
        if group.toolbarHidden {
            paneContent
        } else if group.tabs.isEmpty {
            // No tabs: render nothing — no tab strip (so no add-tab placeholder) and no
            // personalization (which is drawn behind the strip). A group is only ever
            // briefly empty at window creation, before its first tab is populated and
            // while the window is still invisible; the plain theme background from
            // `body` fills the pane until then.
            Color.clear
        } else {
            switch group.toolbarPosition {
            case .top:
                VStack(spacing: 0) { tabStrip; paneContent }
            case .bottom:
                VStack(spacing: 0) { paneContent; tabStrip }
            case .left:
                HStack(spacing: 0) { tabStrip; sidebarDivider; paneContent }
                    .coordinateSpace(name: paneSpaceName)
            case .right:
                HStack(spacing: 0) { paneContent; sidebarDivider; tabStrip }
                    .coordinateSpace(name: paneSpaceName)
            }
        }
    }

    /// Draggable divider between a vertical sidebar and the content. Adjusts the live
    /// `group.toolbarWidth` (points); dragging toward the content widens the sidebar.
    private var sidebarDivider: some View {
        PaneDivider(
            orientation: .vertical,
            colorScheme: toolbarColorScheme,
            transparentBackground: hasPersonalization,
            coordinateSpace: .named(paneSpaceName),
            onChanged: { translation in
                let start = dragStartWidth ?? group.toolbarWidth
                if dragStartWidth == nil { dragStartWidth = start }
                // Left sidebar grows as the divider moves right; right sidebar the reverse.
                let sign: CGFloat = group.toolbarPosition == .left ? 1 : -1
                let width = start + sign * translation.width
                group.toolbarWidth = min(max(width, TabGroup.minToolbarWidth), TabGroup.maxToolbarWidth)
            },
            onEnded: { dragStartWidth = nil }
        )
        // Like the split dividers: where the sidebar divider surfaces under the top drag band,
        // carve a hole so it stays draggable there rather than moving the window.
        .titleBarInteractive(cornerRadius: 0)
    }

    @ViewBuilder private var paneContent: some View {
        // INVARIANT: this is a single SwiftUI slot shared by whatever tab is selected in the
        // group. Switching between tabs of the SAME kind reuses the branch's view (and thus
        // its @State), because the structural identity is unchanged. So any per-surface,
        // *latching* @State a branch holds — a value that stays semantically wrong if carried
        // onto a different surface (e.g. TerminalPane's `isRunning`, BrowserPane's `didOpen`)
        // — MUST pin the branch's identity with `.id(tab.surfaceID)`, or a stale value/callback
        // from the previous tab leaks onto the new one. Transient state that self-corrects on
        // the next event/layout (divider drags, hover, measured sizes) doesn't need this, and
        // NSViewRepresentable hosts (TabContentContainerView) reconcile per-tab in updateNSView
        // and hold no SwiftUI @State — so plugin/app and start panes need no `.id`.
        ZStack {
            if let tab = group.selectedTab {
                switch tab.pane {
                case .surface:
                    // Round + clip the leaf surface (the app/plugin content) together with
                    // its own content-colored backdrop, so the corners the rounding cuts
                    // away reveal the pane's parent-colored background (below), letting the
                    // tab blend into its parent regardless of its own content style. SwiftUI's
                    // clip masks the backing layer subtree, so the embedded terminal/web
                    // NSViews are clipped natively — no overlaid corner masks needed.
                    ZStack {
                        contentTheme.bg
                        if tab.isDetachedPlaceholder {
                            // The tab's content has been detached into its own window; show a
                            // stand-in with Show / Bring it back (see focusDetachActiveTab).
                            PlaceholderMessage(
                                systemImage: "rectangle.on.rectangle",
                                text: "Content is open in another window",
                                buttons: [
                                    PlaceholderButton(title: "Show") {
                                        if let link = tab.detachLinkID {
                                            windowController.showDetachedContent(linkID: link)
                                        }
                                    },
                                    PlaceholderButton(title: "Bring it back") {
                                        if let link = tab.detachLinkID {
                                            windowController.bringBackDetachedContent(linkID: link)
                                        }
                                    },
                                ],
                                fgColor: contentTheme.fg
                            )
                        } else if tab.surface?.app == .terminal {
                            // Terminals route through TerminalPane, which shows either the
                            // live terminal or a "click to run" card for a manual command.
                            TerminalPane(
                                store: store,
                                tab: tab,
                                projectDir: projectDir,
                                style: contentTheme.styleName,
                                isActive: isActivePane && windowController.isWindowFocused,
                                bgColor: contentTheme.bg,
                                fgColor: contentTheme.fg
                            )
                            // Identify the pane by its surface so a tab switch within the
                            // group builds a fresh TerminalPane instead of reusing this
                            // slot's @State (isRunning) and its container callback. Without
                            // this, the reused isRunning is aliased across surfaces and a
                            // stale onRunningChanged from the previous tab's terminal (on its
                            // exit) flips the current tab's run card over its live surface.
                            .id(tab.surfaceID)
                        } else if tab.surface?.app == .browser {
                            // Browser tabs route through BrowserPane, which shows either the
                            // web view or a "click to open" card for a URL-bearing tab whose
                            // auto-open is off. The URL bar sits above the web view when
                            // toggled on, or whenever the tab has no URL yet — a fresh tab
                            // shows the (focused) address field in place of a chooser.
                            BrowserPane(
                                store: store,
                                surfaceID: tab.surfaceID,
                                initialUrl: tab.surface?.browser?.initialUrl,
                                browserURL: tab.surface?.browserURL,
                                autoOpen: tab.surface?.browser?.autoOpen ?? false,
                                startOpened: tab.surface?.browser?.startOpened ?? false,
                                suspension: tab.suspension,
                                onWake: { wakeSelected(tab) },
                                bgColor: contentTheme.bg,
                                fgColor: contentTheme.fg,
                                urlFont: ThemeFont.regular(),
                                isActive: isActivePane && windowController.isWindowFocused
                            ) {
                                VStack(spacing: 0) {
                                    if tab.showURLBar || tab.surface?.browserURL == nil {
                                        BrowserURLBar(
                                            store: store,
                                            surfaceID: tab.surfaceID,
                                            surfaceURL: tab.surface?.browserURL,
                                            initialURL: tab.surface?.browser?.initialUrl,
                                            theme: contentTheme,
                                            isActive: isActivePane && windowController.isWindowFocused,
                                            onCreateSurface: { url in
                                                // Typing an address into a fresh tab is navigation, not an
                                                // explicit seed — record it as the live location so
                                                // `initialUrl` stays unset (the Edit dialog shows it blank).
                                                // Leave the title alone: the tab stays auto-titled, so the
                                                // page's real title lands via applyAutoTitle once it loads.
                                                // Keep the bar shown so it doesn't blink out when the web
                                                // view appears (matching the navigated-away auto-reveal).
                                                // Typing into a fresh tab is explicit navigation, so
                                                // record this first load in history (unlike a config
                                                // seed or a restored tab, whose loads are auto-opens).
                                                if let id = tab.surfaceID {
                                                    store.markUserInitiatedInitialLoad(id)
                                                }
                                                setSelected {
                                                    $0.showURLBar = true
                                                    $0.updateSurface { $0.browser?.currentUrl = url }
                                                }
                                            }
                                        )
                                    }
                                    // Ad-block "reload to apply" notice, below the URL bar and
                                    // above the web view so it pushes content down. Renders
                                    // nothing (zero height) until the tab's page is out of sync
                                    // with the ad-block setting.
                                    BrowserAdBlockNotice(
                                        store: store,
                                        surfaceID: tab.surfaceID,
                                        theme: contentTheme
                                    )
                                    ZStack {
                                        TabContentContainerView(
                                            store: store,
                                            selectedTab: tab,
                                            projectDir: projectDir,
                                            style: contentTheme.styleName,
                                            isActive: isActivePane && windowController.isWindowFocused
                                        )
                                        paneStartOverlays
                                    }
                                }
                            }
                            // Distinct identity per surface so BrowserPane's `didOpen`
                            // @State doesn't carry over when this single selected-tab slot
                            // switches from one browser tab to another (which would let an
                            // opened tab's state auto-open the next one).
                            .id(tab.surfaceID)
                        } else if let suspension = tab.suspension {
                            // A suspended app tab: its web view is torn down (the store renders
                            // it blank), so stand in the open card until it's woken — the app
                            // counterpart of BrowserPane's suspended card.
                            OpenCard(
                                text: tab.displayTitle,
                                note: suspension.note,
                                font: ThemeFont.regular(),
                                bgColor: contentTheme.bg,
                                fgColor: contentTheme.fg,
                                isActive: isActivePane && windowController.isWindowFocused,
                                onOpen: {
                                    wakeSelected(tab)
                                    // Focus the page once SwiftUI has rebuilt it (a no-op until
                                    // the view exists), as BrowserPane's open does.
                                    DispatchQueue.main.async { store.focusView(for: tab.surfaceID) }
                                }
                            )
                            .id(tab.surfaceID)
                        } else {
                            TabContentContainerView(
                                store: store,
                                selectedTab: tab,
                                projectDir: projectDir,
                                style: contentTheme.styleName,
                                isActive: isActivePane && windowController.isWindowFocused
                            )
                            paneStartOverlays
                        }
                    }
                    .modifier(RoundedPaneClip(
                        enabled: AppSettings.shared.roundedPaneCorners.boolValue,
                        cornerRadius: Self.paneCornerRadius
                    ))
                case .split, .group:
                    // The tab is subdivided — render its nested pane tree in place of a
                    // single surface. Recurses back through PaneTreeView → PaneView, whose
                    // own leaves round themselves. Children inherit this tab's OWN style
                    // override (if it set one) or otherwise the override this pane already
                    // carries — never the resolved scheme — so a pure-inherit tab lets a
                    // nested terminal fall through to its own default theme, while a
                    // light/dark tab forces everything inside (terminals included) until a
                    // child redefines its style. The nested tree is no longer top-level.
                    // Round the split's OUTER boundary the same way a leaf surface is
                    // rounded, so a subdivided tab gets the same rounded, parent-backed
                    // corners — the clip reveals the pane's parent-colored background (below).
                    PaneTreeView(node: tab.pane, store: store, projectDir: projectDir,
                                 windowController: windowController,
                                 inheritedScheme: AppSettings.shared.schemeOverride(tab.styleOverride) ?? inheritedScheme,
                                 isTopLevel: false)
                        .modifier(RoundedPaneClip(
                            enabled: AppSettings.shared.roundedPaneCorners.boolValue,
                            cornerRadius: Self.paneCornerRadius
                        ))
                }
            }
        }
        // Report this pane's content region (window-relative) so a tab-content split
        // preview can highlight exactly the area it will subdivide.
        .background(PaneFrameReporter { group.contentFrameInWindow = $0 })
    }

    private var tabStrip: some View {
        ObstructionReader { insets in
            tabStripCore(obstruction: insets)
        }
    }

    private func tabStripCore(obstruction insets: ObstructionInsets) -> some View {
        ZStack {
            TabStripView(
                tabs: group.tabs,
                selectedTabID: group.selectedTabID,
                toolbarStyle: group.toolbarStyle,
                toolbarPosition: group.toolbarPosition,
                colorScheme: toolbarColorScheme,
                // Only the active pane of a focused window shows the focused highlight.
                isWindowFocused: windowController.isWindowFocused && isActivePane,
                accentedIndex: group.accentedIndex,
                tabBarColors: tabBarColors,
                // Inset the tabs from the pane edges *inside* the strip, so the strip's
                // right-click / drag area still reaches the edges (no dead border band).
                contentInset: stripInset,
                onSelect: { index in
                    windowController.activeGroupID = group.id
                    group.select(group.tabs[index].id)
                },
                onRightClick: { index, view, event in
                    windowController.showPaneTabContextMenu(group: group, tabIndex: index, from: view, event: event)
                },
                onBackgroundRightClick: { view, event in
                    windowController.showPaneBackgroundMenu(group: group, from: view, event: event)
                },
                onClose: { index in
                    guard index >= 0, index < group.tabs.count else { return }
                    windowController.closeTab(id: group.tabs[index].id, in: group)
                },
                // Clicking a mic/camera/audio glyph jumps to the surface producing it —
                // selecting it and every ancestor tab on the path, without raising the window.
                onNavigateToSurface: { windowController.focusSurfaceInPlace($0) },
                onDropTab: { tabID, index in
                    TabDragSession.drop(tabID: tabID, into: group, at: index, in: windowController)
                },
                onDetachTab: { tabID, frame in
                    TabDragSession.detach(tabID: tabID, frame: frame)
                },
                // Resolve the source pane's screen frame lazily at drag start (window base
                // coords → screen), so the detach preview matches this pane's live size.
                // `nil` when a drop wouldn't detach — the window's only tab has nowhere to
                // detach to (see `detachTab`'s `allTabs.count > 1` guard) — so no frame shows.
                paneScreenFrame: {
                    guard windowController.allTabs.count > 1,
                          let window = windowController.window else { return nil }
                    return window.convertToScreen(group.frameInWindow)
                }
            )
            .clipped()
            // Keep the tabs clear of the window traffic lights (down for a left sidebar,
            // leading + mirrored trailing for a horizontal strip, to stay centered).
            .padding(stripObstructionPadding(insets))
        }
        // A vertical strip fills the available height at a fixed width; a horizontal
        // strip hugs the TabBar's own height (which enforces its content minimum) so
        // it can't be trimmed, letting the content pane take the rest of the space.
        .frame(width: group.toolbarPosition.isVertical ? group.toolbarWidth : nil)
        .fixedSize(horizontal: false, vertical: !group.toolbarPosition.isVertical)
        // The bar's natural content length drives the centering mirror above.
        .onPreferenceChange(TabContentLengthPreference.self) { tabsContentLength = $0 }
        // Keep the strip (and its right-click / drag hit-testing) IN FRONT of the content:
        // SwiftUI routes events by zIndex, so a strip behind the content lets the content's
        // backing layer swallow clicks meant for the tabs. The personalization bleed that
        // used to require the strip to sit behind is now drawn separately, as a band behind
        // the whole pane (see the `personalizationBackground` layer in `body`).
        .zIndex(1)
    }

    /// Start-pane chooser for blank (`.new`) tabs. Browser tabs with no URL show a focused
    /// URL bar instead of a chooser (see the browser branch above).
    @ViewBuilder private var paneStartOverlays: some View {
        if let tab = group.selectedTab, tab.surface?.app == .new {
            StartPane(
                bgColor: contentTheme.bg,
                fgColor: contentTheme.fg,
                isActive: isActivePane && windowController.isWindowFocused,
                privacyMode: windowController.isPrivacy,
                colorScheme: contentColorScheme,
                // Leave the title empty and auto-managed: it shows the kind's default label
                // via `Tab.displayTitle`, and a browser tab re-labels itself from its page as
                // it navigates (see `applyAutoTitle`) instead of staying stuck on "Browser".
                // Choosing Browser commits the blank tab to the window's default profile, so a
                // browser tab born in a privacy window is private (and stays private if moved).
                onBrowser: { setSelected { $0.title = ""; $0.autoTitle = true; $0.updateSurface { $0.profileKind = windowController.profile.kind; $0.app = .browser } } },
                onTerminal: { setSelected { $0.title = ""; $0.autoTitle = true; $0.updateSurface { $0.app = .terminal } } },
                onLoadLayout: { windowController.loadLayoutIntoTab(in: group) },
                onPasteLayout: { windowController.pasteLayoutIntoTab(in: group) }
            )
        }
    }

    /// Wake the selected (suspended) tab: clear its registry suspension so the next render
    /// rebuilds its web view, and its model gate so the card gives way.
    private func wakeSelected(_ tab: Tab) {
        store.wake(surfaceID: tab.surfaceID)
        setSelected { $0.suspension = nil }
        sessionLog("PaneView: woke suspended tab \(tab.title)")
    }

    private func setSelected(_ mutate: (inout Tab) -> Void) {
        guard let index = group.tabs.firstIndex(where: { $0.id == group.selectedTabID }) else { return }
        mutate(&group.tabs[index])
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

/// Clips a pane to a rounded rectangle when enabled; a pass-through otherwise so a
/// disabled setting adds no mask. `.continuous` matches macOS's squircle corners.
private struct RoundedPaneClip: ViewModifier {
    let enabled: Bool
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        if enabled {
            content.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            content
        }
    }
}

/// Reports its frame in its window's base coordinate system whenever it lays out
/// or its window changes. Window-relative (not screen) so it stays valid across
/// window moves — callers convert to screen coords live via `window.convertToScreen`.
struct PaneFrameReporter: NSViewRepresentable {
    let onFrame: (CGRect) -> Void

    func makeNSView(context: Context) -> NSView {
        FrameReportingView(onFrame: onFrame)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? FrameReportingView)?.onFrame = onFrame
    }

    private final class FrameReportingView: NSView {
        var onFrame: (CGRect) -> Void
        private var lastReported: CGRect = .zero
        private var resizeObserver: NSObjectProtocol?

        init(onFrame: @escaping (CGRect) -> Void) {
            self.onFrame = onFrame
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        deinit {
            if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
        }

        // A measurement-only background: stay out of hit-testing so it never swallows events.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            report()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let resizeObserver {
                NotificationCenter.default.removeObserver(resizeObserver)
                self.resizeObserver = nil
            }
            // Our *window-space* frame also shifts when an ancestor resizes without changing our
            // own local frame — e.g. a top-anchored control when the window grows only in height
            // (a `window.open()` popup fitting its content). AppKit skips our `layout()` then, so
            // the cached frame would stay stale; observe the window's own resize to re-measure.
            if let window {
                resizeObserver = NotificationCenter.default.addObserver(
                    forName: NSWindow.didResizeNotification, object: window, queue: .main
                ) { [weak self] _ in self?.report() }
            }
            report()
        }

        private func report() {
            guard window != nil else { return }
            // Window base coordinates (independent of the window's screen position).
            let inWindow = convert(bounds, to: nil)
            guard inWindow != lastReported else { return }
            lastReported = inWindow
            onFrame(inWindow)
        }
    }
}
