//
//  TabBar.swift
//  Deepscape
//

import SwiftUI

struct TabBar: View {
    enum Style: String, CaseIterable {
        case large, compact, tiny
    }

    enum ItemContent {
        case text(String)
        case image(systemName: String)
    }

    /// The contract for a small template-image badge drawn before a tab's label. A concrete
    /// badge supplies its asset and the opacity of the foreground tint; the value travels
    /// with the badge, not the renderer, so it reads at the intended strength wherever it's
    /// shown.
    protocol TabBadge {
        /// Asset-catalog image resource name, rendered as a template image.
        var assetName: String { get }
        /// Opacity applied to the foreground tint (0…1).
        var opacity: Double { get }
    }

    struct Item {
        var content: ItemContent
        /// The badge drawn at the pill's leading edge, before the label (e.g. a
        /// `PrivacyBadge` on incognito tabs). `nil` for no badge.
        var leadingBadge: (any TabBadge)? = nil
        /// Clickable status glyphs at the pill's trailing edge, after the label and before the
        /// close button (e.g. mic/camera/audio activity). Empty for none; multiple show side by
        /// side in order. Clicking one navigates to `surfaceID` (see `TabBar.onStatusClick`).
        var trailingStatuses: [StatusIcon] = []
        /// The tab's recent-use level (0…1) for its `TabUsageIndicator`, after the status glyphs.
        /// `nil` for no indicator.
        var usage: Double? = nil
        /// A stable identity for the tab (the app passes its `Tab.id`), so per-tab state such
        /// as a held pill width follows the tab when tabs are reordered or closed. `nil` falls
        /// back to the tab's position.
        var id: UUID? = nil
    }

    /// A small, clickable status glyph on a tab: an SF Symbol plus the surface a click should
    /// navigate to (the first descendant actually producing that signal).
    struct StatusIcon: Equatable {
        var symbol: String
        var surfaceID: UUID
    }

    var style: Style
    /// Layout axis: `.horizontal` (top/bottom edges) or `.vertical` (left/right sidebar).
    var axis: Axis = .horizontal
    /// Which side of a tab a truncation tooltip appears on — set from the strip's edge so the
    /// bubble reaches away from the tabs (below a top strip, right of a left sidebar, …).
    var tooltipPlacement: TooltipPlacement = .bottom
    var items: [Item]
    var selectedIndex: Int?
    var highlightBgColor: Color? = nil
    var highlightFgColor: Color? = nil
    var fgColor: Color = .white
    var headingColor: Color = .white
    /// The strip's background color — used for the edge fade gradients that hint at
    /// scrolled-away tabs. Defaults to clear (no visible fade).
    var backgroundColor: Color = .clear
    /// The selection color, used for the attention outlines and scroll-indicator arrows.
    /// Passed in (rather than read from AppSettings) so this view stays previewable.
    var selectionColor: Color = .white
    /// Whether to animate the moving selection pill. Passed in from the app's settings.
    var animateSelection: Bool = false
    /// Per-window color overrides (from window personalization). Each is `nil` to keep the
    /// default: the panel behind the tabs, the rest fill behind non-selected tabs (none by
    /// default), the non-selected label color, the selected pill fill, and the selected
    /// label color.
    var tabBarBackgroundColor: Color? = nil
    var inactiveButtonBackgroundColor: Color? = nil
    var inactiveButtonTextColor: Color? = nil
    var activeButtonBackgroundColor: Color? = nil
    var activeButtonTextColor: Color? = nil
    var highlightedTabs: Set<Int> = []

    /// Whether attention (highlighted) tabs get the animated "light-flick" sweep on
    /// their outline. When false, the outline is drawn static.
    var animateHighlightedTabs: Bool = true
    /// When true, the strip's tabs render de-emphasized (inactive pane / unfocused
    /// window). The attention outlines stay fully opaque on top regardless.
    var dimmed: Bool = false
    /// Fires on every tab click, including a click on the already-selected tab.
    var onSelect: (Int) -> Void
    var onRightClick: ((Int, NSView, NSEvent) -> Void)? = nil
    var onBackgroundRightClick: ((NSView, NSEvent) -> Void)? = nil
    var accentedIndex: Int? = nil

    /// Indices of tabs that show a trailing close (X) button — visible on hover and while
    /// the tab is selected, or always with `alwaysShowCloseButtons`. Non-closeable tabs get
    /// no X and reserve no room for one. Empty by default (previews / hosts that opt out).
    var closeableTabs: Set<Int> = []
    /// Shows every closeable tab's X at all times instead of only on hover or selection, so
    /// the tabs that can be closed (the non-pinned ones) stand apart from the pinned ones.
    var alwaysShowCloseButtons: Bool = false
    /// Tints each non-selected closeable tab's label and X halfway toward `selectionColor`,
    /// setting the non-pinned tabs apart. A selected tab keeps its usual color: its pill is
    /// often filled with the selection color, which a half-selection-colored label would barely
    /// stand out from — and the selection already sets that tab apart.
    var tintCloseableTabs: Bool = false
    /// Pressing a tab's close (X) button. Receives the tab index; `nil` disables closing
    /// even for `closeableTabs` (they then render no X).
    var onClose: ((Int) -> Void)? = nil
    /// Clicking a tab's trailing status glyph (mic/camera/audio). Receives the `surfaceID` the
    /// glyph points at — the first descendant actually producing that signal — for the host to
    /// navigate to. `nil` makes the glyphs non-interactive (plain indicators).
    var onStatusClick: ((UUID) -> Void)? = nil

    /// A host-supplied interaction overlay layered over the tab content — placed *inside* the
    /// strip's scroll content and the "tabBar" coordinate space, so it scrolls and clips with
    /// the tabs and its geometry lines up with theirs. It receives the live tab frames (in
    /// "tabBar" space) and the per-button click-through cutouts. Empty by default: the dumb
    /// strip carries no drag/drop mechanics — `DraggableTabBar` injects the `TabDragArea`
    /// layer here, keeping the heavy AppKit drag stack out of this previewable view.
    var dragOverlay: ((_ tabFrames: [Int: CGRect], _ cutouts: [DragStripCutout]) -> AnyView)? = nil
    /// Breathing room between the visible tabs and the strip's outer edges, on all sides.
    /// Applied *inside* the strip (around the tab content only), so the reactive area — the
    /// right-click / drag / drop overlays, which fill the full frame — still extends to the
    /// edges. Hosts pass their edge inset here rather than padding the strip from outside,
    /// which would leave that band unreactive.
    var contentInset: CGFloat = 0

    @State private var tabFrames: [Int: CGRect] = [:]
    /// Interactive per-button cutouts (in the "tabBar" space) that the drag overlay — which owns
    /// left-clicks on the strip — punches out so a click on a close (X) or status glyph falls
    /// through to that button instead of selecting/dragging the tab. Each button publishes its
    /// own rounded-rect cutout (the same `DragStripCutout` vocabulary the window-drag band uses);
    /// the overlay knows nothing about which button a cutout belongs to, only its shape.
    @State private var buttonCutouts: [DragStripCutout] = []
    /// The tab the pointer is currently over, or nil. Drives showing the close (X) button
    /// on hover (the selected tab shows its X regardless).
    @State private var hoveredIndex: Int? = nil
    /// A leading-edge probe's frame in the scroll viewport's coordinate space; its
    /// negative origin is the scroll offset. Drives the edge fade gradients.
    @State private var scrollProbeFrame: CGRect = .zero
    /// Each tab's rect in the shared "windowContent" space, collected from the tabs before
    /// they're clipped to this strip's viewport and published as window-drag cutouts. Kept
    /// local so scroll-clipping happens here, not in the window-level overlay.
    @State private var tabHoleFrames: [CGRect] = []

    /// Length of an edge fade gradient (shown whenever tabs overflow that edge).
    private let fadeLength: CGFloat = 24

    /// The widest a horizontal pill's label may be. A longer title is truncated (with an
    /// ellipsis) to this point width, so one tab can't dominate the strip while a short title
    /// still hugs its text. (A vertical sidebar row is bounded by the sidebar width instead.)
    static let maxHorizontalLabelWidth: CGFloat = 220

    /// Truncates `text` with a trailing ellipsis so it fits within `maxWidth` points when drawn
    /// in `font`, measured synchronously (no layout round-trip, so it tracks the text with no
    /// resize lag). Returns `text` unchanged when it already fits.
    static func truncatedToWidth(_ text: String, maxWidth: CGFloat, font: NSFont) -> String {
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        func width(_ s: String) -> CGFloat { (s as NSString).size(withAttributes: attrs).width }
        guard width(text) > maxWidth else { return text }
        let ellipsis = "…"
        let budget = maxWidth - width(ellipsis)
        guard budget > 0 else { return ellipsis }
        // Longest prefix whose width fits the budget (binary search; titles are short).
        let chars = Array(text)
        var lo = 0, hi = chars.count
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if width(String(chars[0..<mid])) <= budget { lo = mid } else { hi = mid - 1 }
        }
        return String(chars[0..<lo]) + ellipsis
    }

    static func fontSize(for style: Style) -> CGFloat {
        switch style {
        case .large: 15
        case .compact: 13
        case .tiny: 12
        }
    }

    static func verticalPadding(for style: Style) -> CGFloat {
        switch style {
        case .large: 5
        case .compact: 4
        case .tiny: 3
        }
    }

    static func horizontalPadding(for style: Style) -> CGFloat {
        switch style {
        case .large: 14
        case .compact: 12
        case .tiny: 10
        }
    }

    /// Inset between the tab buttons and the enclosing panel background. Same in
    /// both axes — the only layout difference is HStack vs VStack.
    static let panelPadding: CGFloat = 1

    /// The close (X) button's diameter per tab style — larger in the roomier strips. Each
    /// style centers the disc in its own cap via an equal margin, so it stays concentric
    /// regardless of pill height.
    static func closeButtonDiameter(for style: Style) -> CGFloat {
        switch style {
        case .large: 20
        case .compact: 18
        case .tiny: 16
        }
    }

    /// Intrinsic height of a horizontal strip at a given style: the pill height
    /// (text line height + vertical button padding) plus the panel padding on each
    /// side. Callers that give the strip a fixed frame use this so the buttons fit
    /// fully instead of being trimmed.
    static func intrinsicHeight(for style: Style) -> CGFloat {
        fontSize(for: style) * 1.2 + verticalPadding(for: style) * 2 + panelPadding * 2
    }

    private var fontSize: CGFloat { Self.fontSize(for: style) }
    private var verticalPadding: CGFloat { Self.verticalPadding(for: style) }
    private var horizontalPadding: CGFloat { Self.horizontalPadding(for: style) }
    private var panelPadding: CGFloat { Self.panelPadding }

    /// Notification (attention) ring geometry, the single source of truth shared by the
    /// `AttentionOutline` overlay that draws the ring and the body-fill inset below.
    /// The ring is a selection-colored line at the tab's outer edge; inside it a
    /// see-through gap lets the panel/background below show through, and the tab body is
    /// shrunk by `notificationBodyInset` so it stops short of that gap (rather than the
    /// gap being painted over with a flat background color).
    static let notificationRingWidth: CGFloat = 1.5
    static let notificationGap: CGFloat = 1.5
    static var notificationBodyInset: CGFloat { notificationRingWidth + notificationGap }

    /// A tab button is always a pill (Capsule): its corner radius is half its height.
    /// Measured from a laid-out tab frame, with a font-based estimate before layout.
    private var pillRadius: CGFloat {
        let measured = tabFrames.values.first?.height ?? 0
        let height = measured > 0 ? measured : fontSize * 1.2 + verticalPadding * 2
        return height / 2
    }

    /// Panel behind all buttons, concentric with the pills: radius = pill radius +
    /// padding. A horizontal strip's Capsule already yields exactly this; a vertical
    /// strip needs a rounded rectangle since a Capsule would round its long sides.
    private var panelShape: AnyShape {
        axis == .vertical
            ? AnyShape(RoundedRectangle(cornerRadius: pillRadius + panelPadding, style: .continuous))
            : AnyShape(Capsule())
    }

    /// Holds horizontal pills at a steady width while their status glyphs churn.
    @StateObject private var widthStabilizer = TabWidthStabilizer()

    /// Grows new pills in from zero width and keeps closed ones in the strip while they collapse.
    @StateObject private var presenceAnimator = TabPresenceAnimator()

    /// The key a tab's view identity and per-tab state (its held width) are filed under: its
    /// `id`, else its index.
    static func itemKey(_ item: Item, index: Int) -> AnyHashable {
        item.id.map(AnyHashable.init) ?? AnyHashable(index)
    }

    /// The live tabs keyed by `itemKey`, so the strip's `ForEach` identifies each tab view by
    /// the tab rather than its slot. Keyed by slot, closing a tab would hand every later slot
    /// its right neighbor, and each `HeldWidthLayout` would animate to that neighbor's width.
    private var liveEntries: [TabStripEntry] {
        items.enumerated().map {
            TabStripEntry(id: Self.itemKey($1, index: $0), item: $1, index: $0,
                          closeable: closeableTabs.contains($0))
        }
    }

    /// What a tab's label shows, which `TabWidthStabilizer` resizes for at once (unlike glyphs).
    private static func caption(_ item: Item) -> String {
        switch item.content {
        case .text(let title): title
        case .image(let systemName): systemName
        }
    }

    @Namespace private var highlight
    @State private var animationsEnabled = false

    var body: some View {
        let axisIsVertical = axis == .vertical
        let layout = axisIsVertical
            ? AnyLayout(VStackLayout(spacing: 1))
            : AnyLayout(HStackLayout(spacing: 1))
        let entries = presenceAnimator.entries(for: liveEntries, animated: !axisIsVertical)
        let strip = layout {
            ForEach(entries) { entry in
                // A closing tab has no index; -1 matches no selection, highlight, or hover.
                let index = entry.index ?? -1
                let item = entry.item
                let isSelected = index == selectedIndex
                // A notified tab's body fill is shrunk so the attention ring's inner gap
                // is a real see-through hole (showing the panel below), not painted over.
                let bodyInset: CGFloat = highlightedTabs.contains(index) ? Self.notificationBodyInset : 0
                let tabFg: Color = isSelected
                    ? (activeButtonTextColor ?? highlightFgColor ?? headingColor)
                    : (inactiveButtonTextColor ?? fgColor.opacity(0.7))
                let showsClose = onClose != nil && entry.closeable
                let labelColor = tintCloseableTabs && entry.closeable && !isSelected
                    ? tabFg.mix(with: selectionColor, by: 0.5)
                    : tabFg
                // Concentric with the pill's trailing cap: the round X shares the cap's
                // center, so its gap to the top, bottom, and trailing edges is equal. The
                // cap radius is the pill's half-height (`pillRadius`); the disc is a fixed
                // size across styles, centered in each style's cap via `closeMargin`.
                let capRadius = pillRadius
                let closeDiameter = Self.closeButtonDiameter(for: style)
                let closeMargin = max(capRadius - closeDiameter / 2, 0)
                let itemKey = entry.id
                Button(action: {
                    onSelect(index)
                }) {
                    HStack(spacing: horizontalPadding * 0.4) {
                        if let badge = item.leadingBadge {
                            leadingBadgeView(badge)
                        }
                        Group {
                            switch item.content {
                            case .text(let title):
                                // The caption is the full title, limited per axis: a vertical row
                                // fills the sidebar and tail-truncates to it; a horizontal pill is
                                // truncated to `maxHorizontalLabelWidth` points. A clipped label
                                // shows the full title in a hover tooltip.
                                let labelFont = Font.system(size: fontSize, weight: .light)
                                let tipStyle = TooltipStyle(placement: tooltipPlacement)
                                Group {
                                    if axis == .vertical {
                                        Text(title).lineLimit(1).truncationMode(.tail)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    } else {
                                        // A horizontal pill hugs its content, so truncate the
                                        // string to the point cap rather than bounding the frame.
                                        // Within a pill held or animating at another width
                                        // (`heldTabWidth`) the label is clipped, not re-truncated,
                                        // while the glyphs and X keep to the trailing cap.
                                        let nsFont = NSFont.systemFont(ofSize: fontSize, weight: .light)
                                        ClippedTabLabelLayout {
                                            Text(Self.truncatedToWidth(title, maxWidth: Self.maxHorizontalLabelWidth, font: nsFont))
                                                .lineLimit(1)
                                        }
                                        .clipped()
                                    }
                                }
                                .foregroundStyle(labelColor)
                                .truncationTooltip(title, font: labelFont, style: tipStyle)
                            case .image(let name):
                                Image(systemName: name)
                            }
                        }
                        // Live status glyphs (mic/camera/audio), between the label and the X.
                        // Each is a button that navigates to the surface actually producing the
                        // signal; its frame is published so the drag overlay routes the click
                        // through (like the close button), instead of selecting the tab. Grouped
                        // in their own tight HStack (1pt apart) so the discs sit close together,
                        // independent of the wider spacing between the label and the group.
                        // Omitted entirely when empty so the enclosing HStack adds no inter-item
                        // spacing for it — a phantom trailing gap would leave the label off-center.
                        // The usage indicator joins the group so it sits alongside the glyphs.
                        if !item.trailingStatuses.isEmpty || item.usage != nil {
                            HStack(spacing: 1) {
                                ForEach(Array(item.trailingStatuses.enumerated()), id: \.offset) { _, status in
                                    statusIcon(status, color: tabFg)
                                }
                                if let usage = item.usage {
                                    // In the label's color so a tinted closeable tab's indicator
                                    // matches its title and X.
                                    TabUsageIndicator(level: usage, diameter: closeDiameter, color: labelColor)
                                }
                            }
                        }
                        // The X is always laid out for a closeable tab (space reserved) but
                        // shown only on hover, while selected, or with `alwaysShowCloseButtons`,
                        // so its appearance never shifts the tabs. Its own trailing padding — not
                        // the pill's horizontal padding — sets the gap to the cap, keeping it
                        // concentric.
                        if showsClose {
                            closeButton(
                                index: index,
                                diameter: closeDiameter,
                                color: labelColor,
                                visible: alwaysShowCloseButtons || isSelected || hoveredIndex == index
                            )
                            .padding(.trailing, closeMargin)
                        }
                    }
                    .font(.system(size: fontSize, weight: .light))
                    .foregroundStyle(tabFg)
                    .padding(.leading, horizontalPadding)
                    .padding(.trailing, showsClose ? 0 : horizontalPadding)
                    .padding(.vertical, verticalPadding)
                    .frame(maxWidth: axis == .vertical ? .infinity : nil, alignment: .leading)
                    // A sidebar row is sized by the sidebar, so only a horizontal pill holds its width.
                    .modifier(HeldTabWidthIf(
                        enabled: !axisIsVertical,
                        width: widthStabilizer.heldWidths[itemKey],
                        caption: Self.caption(item),
                        onContentChange: { widthStabilizer.reportNaturalWidth($0, caption: $1, for: itemKey) }
                    ))
                    // Each tab resizes with its own, distance-timed animation.
                    .animation(widthStabilizer.resizeAnimations[itemKey], value: widthStabilizer.heldWidths[itemKey])
                    .contentShape(Rectangle())
                    .matchedGeometryEffect(id: itemKey, in: highlight, isSource: true)
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside { hoveredIndex = index }
                    else if hoveredIndex == index { hoveredIndex = nil }
                }
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .preference(
                                key: TabFramePreference.self,
                                value: [index: geo.frame(in: .named("tabBar"))]
                            )
                            // Also publish the tab's rect in the shared "windowContent" space,
                            // collected by this strip (see `tabHoleFrames`) and turned into a
                            // window-drag cutout — clipped to the strip's viewport — so hover +
                            // clicks reach a tab sitting under the window's top band. See
                            // WindowDragStripBar / titleBarInteractive.
                            .preference(
                                key: TabHoleFramePreference.self,
                                value: [geo.frame(in: .named("windowContent"))]
                            )
                    }
                )
                .background {
                    // A per-window rest fill behind every non-selected tab (off by default).
                    // Inset for a notified tab so its fill clears the attention ring's gap.
                    if let inactiveButtonBackgroundColor, !isSelected {
                        Capsule().fill(inactiveButtonBackgroundColor).padding(bodyInset)
                    }
                    if accentedIndex == index && !isSelected {
                        if let highlightBgColor {
                            Capsule().fill(highlightBgColor.opacity(0.2)).padding(bodyInset)
                        } else {
                            Capsule().fill(fgColor.opacity(0.05)).padding(bodyInset)
                        }
                    }
                }
                .modifier(TabPresenceModifier(closing: entry.isClosing, fraction: entry.collapsed ? 0 : 1))
            }
        }
        .background {
            if let selectedIndex, items.indices.contains(selectedIndex) {
                let selectedKey = Self.itemKey(items[selectedIndex], index: selectedIndex)
                // An explicit override wins; otherwise the focused-highlight color, then
                // the neutral fallback pill. When the selected tab is also notified, the
                // pill is inset (padding before the geometry effect) so it shrinks within
                // the matched frame and clears the attention ring's see-through gap.
                let inset: CGFloat = highlightedTabs.contains(selectedIndex) ? Self.notificationBodyInset : 0
                Capsule().fill(activeButtonBackgroundColor ?? highlightBgColor ?? fgColor.opacity(0.3))
                    .padding(inset)
                    // Matched by tab, not slot: a tab closing ahead of the selection shifts its
                    // index, yet the pill stays on it as it slides over.
                    .matchedGeometryEffect(id: selectedKey, in: highlight, isSource: false)
                    .animation(animationsEnabled && animateSelection ? .spring(response: 0.15, dampingFraction: 0.75) : .none, value: selectedKey)
            }
        }
        .padding(panelPadding)
        // Always darken the area behind the tabs (never lighten it), so in dark mode —
        // where the foreground is light — the panel doesn't read as a lighter patch. A
        // per-window override replaces the wash outright.
        .background(panelShape.fill(tabBarBackgroundColor ?? Color.black.opacity(0.06)))
        // Dim the tabs themselves when inactive; the attention outlines below are
        // layered after this so they stay fully opaque.
        .opacity(dimmed ? 0.5 : 1)

        // The bar owns its own scrolling: it fills the space it is given and scrolls
        // its tabs within it (no visible indicators) — a horizontal bar scrolls
        // horizontally, a vertical one vertically — so a long tab list never grows
        // the bar or pushes sibling content aside. When the tabs fit, they fill the
        // cross axis and stay centered (horizontal) or top-aligned (vertical).
        //
        // The "tabBar" coordinate space, tab-frame capture, and the overlays are all
        // pinned to the viewport-sized frame *inside* the scroll content, so they
        // scroll with the tabs and stay aligned whether the tabs overflow or are
        // centered in extra space.
        return GeometryReader { geo in
            let viewport = axisIsVertical ? geo.size.height : geo.size.width
            // Content length comes from the (reliable) tab frames; the scroll offset comes
            // from a leading probe measured in the ScrollView's coordinate space, whose
            // origin goes negative as you scroll.
            let contentEnd = tabFrames.values.map { axisIsVertical ? $0.maxY : $0.maxX }.max() ?? 0
            let contentLength = contentEnd + panelPadding
            let offset = max(0, axisIsVertical ? -scrollProbeFrame.minY : -scrollProbeFrame.minX)
            let leadingHidden = offset
            let trailingHidden = max(0, contentLength - viewport - offset)
            // A notification tab is (partially) hidden past an edge when its frame
            // extends beyond the visible window [offset, offset + viewport].
            let notifiedLeading = highlightedTabs.contains { idx in
                guard let f = tabFrames[idx] else { return false }
                return (axisIsVertical ? f.minY : f.minX) < offset - 1
            }
            let notifiedTrailing = highlightedTabs.contains { idx in
                guard let f = tabFrames[idx] else { return false }
                return (axisIsVertical ? f.maxY : f.maxX) > offset + viewport + 1
            }

            ScrollView(axisIsVertical ? .vertical : .horizontal, showsIndicators: false) {
                strip
                    // Inset the visible tabs from the edges here (not on the host), so the
                    // overlays below — which fill this frame — stay reactive edge to edge.
                    .padding(contentInset)
                    .frame(
                        minWidth: geo.size.width,
                        minHeight: geo.size.height,
                        alignment: axisIsVertical ? .top : .center
                    )
                    .coordinateSpace(name: "tabBar")
                    // Attention outlines: a selection-colored ring at each notified tab's
                    // edge, with a see-through gap inside it (the tab body is inset to clear
                    // it), drawn at full opacity above the dimmed tabs.
                    .overlay {
                        ForEach(Array(highlightedTabs), id: \.self) { index in
                            if let frame = tabFrames[index] {
                                AttentionOutline(
                                    width: frame.width,
                                    height: frame.height,
                                    selectionColor: selectionColor,
                                    animate: animateHighlightedTabs
                                )
                                .position(x: frame.midX, y: frame.midY)
                            }
                        }
                        .allowsHitTesting(false)
                    }
                    .overlay {
                        if onRightClick != nil || onBackgroundRightClick != nil {
                            RightClickArea { view, event in
                                handleRightClick(view: view, event: event)
                            }
                        }
                    }
                    // A host-injected interaction layer (the tab drag/drop overlay). Layered
                    // above RightClickArea — which it lets right-clicks fall through to — so it
                    // owns left-drag and click. Sits inside the scroll content and "tabBar"
                    // space so it tracks the tabs; the dumb strip itself knows nothing of it.
                    .overlay {
                        if let dragOverlay {
                            dragOverlay(tabFrames, buttonCutouts)
                        }
                    }
                    .onPreferenceChange(TabFramePreference.self) { tabFrames = $0 }
                    .onPreferenceChange(TabButtonCutoutPreference.self) { buttonCutouts = $0 }
                    // Collect the tabs' window-space rects here so this strip can clip them to
                    // its own viewport before publishing drag cutouts (below) — keeping
                    // scroll-awareness local instead of in the window-level overlay.
                    .onPreferenceChange(TabHoleFramePreference.self) { tabHoleFrames = $0 }
                    // A 1pt probe pinned to the content's leading edge; its position in
                    // the ScrollView's coordinate space is the scroll offset.
                    .overlay(alignment: axisIsVertical ? .top : .leading) {
                        GeometryReader { p in
                            Color.clear.preference(
                                key: ScrollContentFramePreference.self,
                                value: p.frame(in: .named("tabBarScroll"))
                            )
                        }
                        .frame(width: 1, height: 1)
                    }
                    .onPreferenceChange(ScrollContentFramePreference.self) { scrollProbeFrame = $0 }
            }
            .coordinateSpace(name: "tabBarScroll")
            // Publish the tabs' natural length so a host can lay out around them (e.g. a
            // centering inset that clears the traffic lights). Stable against the frame we
            // get, since horizontal tabs keep their natural width, so no relayout loop.
            .background(Color.clear.preference(key: TabContentLengthPreference.self, value: contentLength))
            // Publish this strip's window-drag cutouts: each tab clipped to the strip's scroll
            // viewport (this GeometryReader's frame in the shared window space), so a scrolled-
            // off tab punches no hole and a partly-scrolled one is trimmed to what's visible.
            // Each cutout carries a capsule radius (half the shorter side) matching the pill.
            .background(Color.clear.preference(
                key: DragStripCutoutPreference.self,
                value: tabDragCutouts(viewport: geo.frame(in: .named("windowContent")))
            ))
            // Fade the tabs themselves to transparency at any edge they're scrolled past,
            // revealing whatever sits behind the strip (rather than painting over them).
            .mask(edgeFadeMask(leadingHidden: leadingHidden, trailingHidden: trailingHidden, vertical: axisIsVertical))
            // Point a triangle toward a notification tab hidden past that edge, inviting
            // the user to scroll that way.
            .overlay(alignment: axisIsVertical ? .top : .leading) {
                notificationArrow(leading: true, vertical: axisIsVertical, visible: notifiedLeading)
            }
            .overlay(alignment: axisIsVertical ? .bottom : .trailing) {
                notificationArrow(leading: false, vertical: axisIsVertical, visible: notifiedTrailing)
            }
        }
        // A horizontal strip refuses to shrink below its content: minHeight also
        // raises the view's ideal height, so a host that lets it hug (rather than
        // forcing a height) gets exactly the content height. The tabs inside fill
        // whatever height the strip is given. Vertical strips size to their width
        // and fill the available height, so they impose no minimum here.
        .frame(minHeight: axisIsVertical ? nil : Self.intrinsicHeight(for: style) + contentInset * 2)
        // Anywhere over the strip defers pending width settles, so tabs hold still while the
        // user aims at one (or at its X).
        .onHover { widthStabilizer.setPointerInside($0) }
        // Closing tabs included, so a collapsing pill keeps its held width.
        .onChange(of: Set(entries.map(\.id))) { widthStabilizer.retain($1) }
        // A style switch resizes every tab on purpose; apply it at once instead of holding.
        .onChange(of: style) { widthStabilizer.reset() }
        .onAppear { DispatchQueue.main.async { animationsEnabled = true } }
    }

    /// A leading badge drawn before a tab's label, sized to roughly the label's cap height
    /// and scaled with the strip style. Rendered as a template image tinted with the strip's
    /// foreground color at the badge's own opacity, so it reads as a muted glyph in either
    /// theme.
    private func leadingBadgeView(_ badge: any TabBadge) -> some View {
        let diameter = fontSize * 1.15
        return Image(badge.assetName)
            .renderingMode(.template)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: diameter, height: diameter)
            .foregroundStyle(fgColor.opacity(badge.opacity))
    }

    /// A trailing status glyph (mic/camera/audio) that navigates to the producing surface. Uses
    /// the same round-icon button, diameter, and hover/press wash as the close (X) so the two
    /// read as one family. Publishes a circular cutout in the "tabBar" space so the drag overlay
    /// lets the click through to this button rather than selecting the tab (like the close X).
    private func statusIcon(_ status: StatusIcon, color: Color) -> some View {
        let diameter = Self.closeButtonDiameter(for: style)
        return RoundGlyphButton(symbol: status.symbol, diameter: diameter, color: color) {
            onStatusClick?(status.surfaceID)
        }
        .disabled(onStatusClick == nil)
        .background(
            GeometryReader { geo in
                // A circular cutout (radius = half the diameter) matching the disc.
                Color.clear.preference(
                    key: TabButtonCutoutPreference.self,
                    value: [DragStripCutout(rect: geo.frame(in: .named("tabBar")), cornerRadius: diameter / 2)]
                )
            }
        )
    }

    /// A round close (X) button for a closeable tab, `diameter` across in the theme's `color`.
    /// Laid out (space reserved) whenever the tab is closeable, but faded out and
    /// non-interactive unless `visible`. Its circle frame is published so the drag overlay —
    /// which owns the strip's left-clicks — lets a click on a visible X fall through to this
    /// button (which then owns its own hover/pressed feedback and fires `onClose`).
    @ViewBuilder
    private func closeButton(index: Int, diameter: CGFloat, color: Color, visible: Bool) -> some View {
        CloseButton(diameter: diameter, color: color) { onClose?(index) }
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
            .background(
                GeometryReader { geo in
                    // Publish the circle as a cutout only while the X is visible, so the drag
                    // overlay punches a click-through hole only where a live X actually is. The
                    // radius is half the diameter → a circular cutout matching the disc.
                    Color.clear.preference(
                        key: TabButtonCutoutPreference.self,
                        value: visible
                            ? [DragStripCutout(rect: geo.frame(in: .named("tabBar")), cornerRadius: diameter / 2)]
                            : []
                    )
                }
            )
    }

    /// This strip's window-drag cutouts: each collected tab rect intersected with the strip's
    /// scroll `viewport` (both in the shared "windowContent" space), so a scrolled-away tab
    /// drops out and a partly-scrolled one is trimmed to its visible part. Tabs keep their
    /// natural height (the viewport is taller than a pill, so clipping is horizontal); the
    /// capsule radius is half the shorter side of what remains, matching the drawn pill.
    private func tabDragCutouts(viewport: CGRect) -> [DragStripCutout] {
        tabHoleFrames.compactMap { pill in
            let visible = pill.intersection(viewport)
            guard !visible.isNull, visible.width > 0, visible.height > 0 else { return nil }
            return DragStripCutout(rect: visible, cornerRadius: min(visible.width, visible.height) / 2)
        }
    }

    /// Alpha mask for the scroll viewport: opaque everywhere except a `fadeLength` ramp to
    /// clear at each edge the tabs are scrolled past, so the tab content fades to
    /// transparency there. An edge with nothing hidden stays fully opaque (no fade).
    private func edgeFadeMask(leadingHidden: CGFloat, trailingHidden: CGFloat, vertical: Bool) -> some View {
        let leadingStart: Color = leadingHidden > 0 ? .clear : .black
        let trailingEnd: Color = trailingHidden > 0 ? .clear : .black
        let leadingRamp = LinearGradient(colors: [leadingStart, .black],
                                         startPoint: vertical ? .top : .leading,
                                         endPoint: vertical ? .bottom : .trailing)
        let trailingRamp = LinearGradient(colors: [.black, trailingEnd],
                                          startPoint: vertical ? .top : .leading,
                                          endPoint: vertical ? .bottom : .trailing)
        return Group {
            if vertical {
                VStack(spacing: 0) {
                    leadingRamp.frame(height: fadeLength)
                    Rectangle().fill(Color.black)
                    trailingRamp.frame(height: fadeLength)
                }
            } else {
                HStack(spacing: 0) {
                    leadingRamp.frame(width: fadeLength)
                    Rectangle().fill(Color.black)
                    trailingRamp.frame(width: fadeLength)
                }
            }
        }
    }

    /// A small triangle pointing toward the given edge, shown over the fade when a
    /// notification tab is scrolled past that edge. Uses the selection color to match
    /// the notification outline.
    @ViewBuilder
    private func notificationArrow(leading: Bool, vertical: Bool, visible: Bool) -> some View {
        if visible {
            let symbol = vertical
                ? (leading ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                : (leading ? "arrowtriangle.left.fill" : "arrowtriangle.right.fill")
            ZStack {
                // A slightly larger background-colored copy forms a theme-aware outline.
                Image(systemName: symbol).foregroundStyle(backgroundColor).scaleEffect(1.7)
                Image(systemName: symbol).foregroundStyle(selectionColor)
            }
            .font(.system(size: 8))
            .padding(vertical ? .vertical : .horizontal, 2)
            .allowsHitTesting(false)
        }
    }

    private func handleRightClick(view: NSView, event: NSEvent) {
        let locationInView = view.convert(event.locationInWindow, from: nil)
        // NSView Y is flipped relative to SwiftUI
        let point = CGPoint(x: locationInView.x, y: view.bounds.height - locationInView.y)
        for (index, frame) in tabFrames {
            if frame.contains(point) {
                onRightClick?(index, view, event)
                return
            }
        }
        onBackgroundRightClick?(view, event)
    }
}

/// Applies `heldTabWidth` only when `enabled`, so the vertical sidebar keeps its plain layout.
private struct HeldTabWidthIf: ViewModifier {
    let enabled: Bool
    let width: CGFloat?
    let caption: String
    let onContentChange: (_ naturalWidth: CGFloat, _ caption: String) -> Void

    func body(content: Content) -> some View {
        if enabled {
            content.heldTabWidth(width, caption: caption, onContentChange: onContentChange)
        } else {
            content
        }
    }
}

struct TabFramePreference: PreferenceKey {
    static var defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

/// Per-button click-through cutouts (in the "tabBar" space) that a tab's interactive glyphs —
/// the close (X) and each status icon — publish so the drag overlay punches them out and their
/// clicks fall through. A flat list of `DragStripCutout`s: each cutout carries its own shape, so
/// the overlay only asks "is this point in a cutout", not which button it belongs to.
struct TabButtonCutoutPreference: PreferenceKey {
    static var defaultValue: [DragStripCutout] = []
    static func reduce(value: inout [DragStripCutout], nextValue: () -> [DragStripCutout]) {
        value.append(contentsOf: nextValue())
    }
}

private struct ScrollContentFramePreference: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

/// The bar's natural content length along its main axis (tabs + panel padding, before any
/// scrolling), published so a host can size decorations around the tabs — e.g. how much
/// the tabs would occupy when deciding a centering inset. Bubbles up the view tree; the
/// bar itself stays unaware of who reads it.
struct TabContentLengthPreference: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Tab-button frames in the shared "windowContent" coordinate space. Aggregated (unioned)
/// across the tabs of one strip and consumed by that strip (see `tabHoleFrames`), which clips
/// each to its own scroll viewport and republishes the result as `DragStripCutoutPreference`
/// — so scroll-awareness stays local to the strip and the window overlay sees only final
/// cutouts.
struct TabHoleFramePreference: PreferenceKey {
    static var defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) {
        value.append(contentsOf: nextValue())
    }
}

private struct RightClickArea: NSViewRepresentable {
    var action: (NSView, NSEvent) -> Void

    func makeNSView(context: Context) -> RightClickAreaView {
        let view = RightClickAreaView()
        view.action = action
        return view
    }

    func updateNSView(_ nsView: RightClickAreaView, context: Context) {
        nsView.action = action
    }
}

private class RightClickAreaView: NSView {
    var action: ((NSView, NSEvent) -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Only capture right-clicks; let left-clicks pass through
        guard let event = NSApp.currentEvent, event.type == .rightMouseDown else { return nil }
        return super.hitTest(point)
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeKeyAndOrderFront(nil)
        action?(self, event)
    }
}

/// The pill outline drawn around a tab that needs attention: a selection-colored line at
/// the tab's outer edge plus a "light-flick" — a bright diagonal band that sweeps along
/// the ring roughly every 3 seconds, so the tab catches the eye without being on
/// constantly. The see-through gap inside the line is produced by insetting the tab's own
/// body fill (see `notificationBodyInset`), not by this view painting a spacer.
private struct AttentionOutline: View {
    let width: CGFloat
    let height: CGFloat
    let selectionColor: Color
    /// The selection-line thickness. The see-through gap between it and the shrunk tab
    /// body comes from the body inset, not from this view — this view only draws the line.
    var lineWidth: CGFloat = TabBar.notificationRingWidth
    /// When false, only the static ring is drawn — no sweeping light-flick.
    var animate: Bool = true

    /// Drives the sweep. Animated from -1 (band off the leading edge) to +1 (off the
    /// trailing edge); the band is only over the tab for a fraction of the cycle, which
    /// gives the periodic "flick" rather than a constantly travelling light.
    @State private var sweep: CGFloat = -1

    /// How far past the tab edges the band travels. The larger this is relative to the
    /// visible crossing, the longer the band dwells offscreen between flicks.
    private var travel: CGFloat { width * 1.5 + bandWidth }
    private var bandWidth: CGFloat { max(22, width * 0.28) }

    var body: some View {
        // Only the selection line — no background-colored spacer. The gap inside the
        // line is a real hole (the tab body is shrunk to clear it), so it shows the
        // panel/background below rather than a painted-over color.
        Capsule().strokeBorder(selectionColor, lineWidth: lineWidth)
        .frame(width: width, height: height)
        // The moving highlight: a soft diagonal white band, clipped to the ring so it
        // reads as light running along the outline itself. Kept as an overlay (not a
        // ZStack sibling) so the tall band can't drive the ring's size.
        .overlay {
            if animate {
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [.clear, .white.opacity(0.95), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: bandWidth, height: height * 2)
                    .rotationEffect(.degrees(20))
                    .offset(x: sweep * travel)
                    .frame(width: width, height: height)
                    // Confine the flick to the selection line, so it lights just that stroke.
                    .mask(Capsule().strokeBorder(Color.white, lineWidth: lineWidth))
                    .blendMode(.plusLighter)
                    .onAppear {
                        // One quick pass across, then hold offscreen until the 3s cycle repeats.
                        withAnimation(.easeIn(duration: 3).repeatForever(autoreverses: false)) {
                            sweep = 1
                        }
                    }
            }
        }
    }
}

private struct TabBarPreview: View {
    /// The previewed appearance. `mixed` uses the dark scheme but paints the window
    /// with a diagonal blue→purple gradient instead of a flat surface.
    enum Appearance { case dark, light, mixed }

    let appearance: Appearance

    /// The base color scheme the appearance builds on.
    var colorScheme: ColorScheme { appearance == .light ? .light : .dark }

    static let items: [TabBar.Item] = [
        .init(content: .text("YouTube")),
        .init(content: .text("Reddit")),
        .init(content: .text("Hacker News")),
    ]

    /// A stand-in badge for the preview — the dumb strip has no concrete badge of its own (the
    /// app's `PrivacyBadge` lives in `TabStripView`, out of this previewable target). The asset
    /// name matches `Profile.privacyIconAssetName`, which this target can't see.
    struct PreviewBadge: TabBar.TabBadge {
        var opacity: Double = 0.5
        var assetName: String { "PrivacyMode" }
    }

    /// The same tabs, each carrying the privacy-mode badge — mirrors how a privacy
    /// (incognito) window badges its browser tabs.
    static let privacyItems: [TabBar.Item] = items.map {
        var item = $0
        item.leadingBadge = PreviewBadge()
        return item
    }

    /// Representative trailing status glyphs per tab, applied when "Show status icons" is on:
    /// one lone glyph, a stacked pair, then another lone one — so the preview shows both the
    /// single-icon and multi-icon layouts, and (against the icon-free tab) the label centering.
    static let statusSets: [[String]] = [
        ["mic.fill"],
        ["video.fill", "speaker.wave.2.fill"],
        [],
    ]

    /// Representative usage levels per tab, applied when "Show usage indicators" is on: shares
    /// of one strip's time, adding up to 1 as the app's do — a busy tab, a middling one, and one
    /// barely visited.
    static let usageLevels: [Double] = [0.7, 0.25, 0.05]

    /// The tab bar's selection accent and the surface it sits on — passed to every
    /// TabBar so the attention outline reads as it would in the app (selection-colored
    /// outer stroke, background-colored inner spacer).
    static let selection = Color.orange

    /// The solid color the strip uses for its edge-fade gradients — a representative
    /// tone of the previewed surface (for `mixed`, a mid point of the gradient).
    var background: Color {
        switch appearance {
        case .dark: return Color(white: 0.12)
        case .light: return Color(white: 0.92)
        case .mixed: return Color(red: 0.18, green: 0.13, blue: 0.32)
        }
    }

    /// The window backdrop behind the whole preview. Flat for dark/light; a diagonal
    /// blue→purple gradient for `mixed`.
    @ViewBuilder var windowBackground: some View {
        switch appearance {
        case .dark, .light:
            background
        case .mixed:
            LinearGradient(
                colors: [Color(red: 0.10, green: 0.20, blue: 0.55),
                         Color(red: 0.35, green: 0.10, blue: 0.55)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    /// Label color for non-selected tabs, matched to the previewed appearance.
    var foreground: Color {
        colorScheme == .dark ? .white : Color(white: 0.15)
    }

    /// Label color for the selected tab / heading, matched to the previewed appearance.
    var heading: Color {
        colorScheme == .dark ? .white : Color(white: 0.05)
    }

    @State private var selectedIndices: [TabBar.Style: Int] = [
        .large: 0, .compact: 0, .tiny: 0,
    ]
    @State private var showNotification = false
    @State private var animateSelection = true
    @State private var showPrivacyBadge = true
    @State private var showStatusIcons = false
    @State private var showUsageIndicators = false
    @State private var tintCloseableTabs = true

    /// The previewed tabs with the current toggles applied — the privacy badge, the trailing
    /// status glyphs and the usage indicators. The surface ids are throwaway (the preview never
    /// navigates); the glyphs render identically whether or not `onStatusClick` is wired.
    private var previewItems: [TabBar.Item] {
        (showPrivacyBadge ? Self.privacyItems : Self.items).enumerated().map { index, item in
            var item = item
            if showStatusIcons, index < Self.statusSets.count {
                item.trailingStatuses = Self.statusSets[index].map {
                    .init(symbol: $0, surfaceID: UUID())
                }
            }
            if showUsageIndicators, index < Self.usageLevels.count {
                item.usage = Self.usageLevels[index]
            }
            return item
        }
    }

    var body: some View {
        VStack(spacing: 40) {
            ForEach(TabBar.Style.allCases, id: \.self) { style in
                VStack(spacing: 4) {
                    Text(style.rawValue.capitalized)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TabBar(
                        style: style,
                        items: previewItems,
                        selectedIndex: selectedIndices[style],
                        highlightBgColor: style == .compact ? Self.selection : nil,
                        fgColor: foreground,
                        headingColor: heading,
                        backgroundColor: background,
                        selectionColor: Self.selection,
                        animateSelection: animateSelection,
                        highlightedTabs: showNotification ? [0, 1] : [],
                        onSelect: { selectedIndices[style] = $0 },
                        accentedIndex: style == .large ? 2 : nil,
                        closeableTabs: [0, 2],
                        tintCloseableTabs: tintCloseableTabs,
                        onClose: { _ in }
                    )
                    // TabBar fills its space and scrolls internally; give it a height in the preview.
                    .frame(height: 44)
                    .opacity(style == .tiny ? 0.5 : 1)
                }
            }
            VStack(spacing: 4) {
                Text("Empty")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TabBar(
                    style: .large,
                    items: [.init(content: .image(systemName: "plus"))],
                    fgColor: foreground,
                    headingColor: heading,
                    onSelect: { _ in }
                )
                .frame(height: 44)
            }
            Button(showNotification ? "Disable notifications" : "Enable notifications") {
                showNotification.toggle()
            }
            Toggle("Animate tab selection", isOn: $animateSelection)
                .toggleStyle(.checkbox)
                .fixedSize()
            Toggle("Show privacy badge", isOn: $showPrivacyBadge)
                .toggleStyle(.checkbox)
                .fixedSize()
            Toggle("Show status icons", isOn: $showStatusIcons)
                .toggleStyle(.checkbox)
                .fixedSize()
            Toggle("Show usage indicators", isOn: $showUsageIndicators)
                .toggleStyle(.checkbox)
                .fixedSize()
            Toggle("Tint closeable tabs", isOn: $tintCloseableTabs)
                .toggleStyle(.checkbox)
                .fixedSize()
        }
        .padding(40)
        .frame(width: 500)
        .background(windowBackground)
        .preferredColorScheme(colorScheme)
    }
}

#Preview("Dark") {
    TabBarPreview(appearance: .dark)
}

#Preview("Light") {
    TabBarPreview(appearance: .light)
}

#Preview("Mixed") {
    TabBarPreview(appearance: .mixed)
}
