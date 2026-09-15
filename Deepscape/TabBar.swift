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

    /// The privacy-mode badge shown before a tab's label on incognito tabs.
    struct PrivacyBadge: TabBadge {
        var opacity: Double = 0.5
        var assetName: String { Profile.privacyIconAssetName }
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

    /// Indices of tabs that show a trailing close (X) button — visible on hover, and
    /// always visible while the tab is selected. Non-closeable tabs get no X and reserve
    /// no room for one. Empty by default (previews / hosts that opt out).
    var closeableTabs: Set<Int> = []
    /// Pressing a tab's close (X) button. Receives the tab index; `nil` disables closing
    /// even for `closeableTabs` (they then render no X).
    var onClose: ((Int) -> Void)? = nil
    /// Clicking a tab's trailing status glyph (mic/camera/audio). Receives the `surfaceID` the
    /// glyph points at — the first descendant actually producing that signal — for the host to
    /// navigate to. `nil` makes the glyphs non-interactive (plain indicators).
    var onStatusClick: ((UUID) -> Void)? = nil

    /// Stable tab ids, parallel to `items`. Supplied by real tab strips to enable
    /// drag-and-drop; empty in previews (which then get no drag overlay).
    var tabIDs: [UUID] = []
    /// A tab was dropped onto this strip at the given insertion index — perform the move.
    var onDropTab: ((UUID, Int) -> Void)? = nil
    /// A tab dragged from this strip was dropped in empty space — detach it into a new
    /// window at the given screen frame (the detach-preview frame the drag was showing).
    var onDetachTab: ((UUID, CGRect?) -> Void)? = nil
    /// The source pane's frame in screen coordinates, evaluated lazily at drag start. Drives
    /// the detach-preview overlay's size and position. `nil` in previews (no overlay).
    var paneScreenFrame: (() -> CGRect?)? = nil
    /// Breathing room between the visible tabs and the strip's outer edges, on all sides.
    /// Applied *inside* the strip (around the tab content only), so the reactive area — the
    /// right-click / drag / drop overlays, which fill the full frame — still extends to the
    /// edges. Hosts pass their edge inset here rather than padding the strip from outside,
    /// which would leave that band unreactive.
    var contentInset: CGFloat = 0
    /// Debug: when true, tint this strip's tab-drag region yellow with the per-button cutouts
    /// showing through, mirroring the window band's blue tint. Passed in (rather than read from
    /// AppSettings) so this view stays previewable. See the "Visualize draggable areas" setting.
    var visualizeDragAreas: Bool = false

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

    @Namespace private var highlight
    @State private var animationsEnabled = false

    var body: some View {
        let axisIsVertical = axis == .vertical
        let layout = axisIsVertical
            ? AnyLayout(VStackLayout(spacing: 1))
            : AnyLayout(HStackLayout(spacing: 1))
        let strip = layout {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                let isSelected = index == selectedIndex
                // A notified tab's body fill is shrunk so the attention ring's inner gap
                // is a real see-through hole (showing the panel below), not painted over.
                let bodyInset: CGFloat = highlightedTabs.contains(index) ? Self.notificationBodyInset : 0
                let tabFg: Color = isSelected
                    ? (activeButtonTextColor ?? highlightFgColor ?? headingColor)
                    : (inactiveButtonTextColor ?? fgColor.opacity(0.7))
                let showsClose = onClose != nil && closeableTabs.contains(index)
                // Concentric with the pill's trailing cap: the round X shares the cap's
                // center, so its gap to the top, bottom, and trailing edges is equal. The
                // cap radius is the pill's half-height (`pillRadius`); the disc is a fixed
                // size across styles, centered in each style's cap via `closeMargin`.
                let capRadius = pillRadius
                let closeDiameter = Self.closeButtonDiameter(for: style)
                let closeMargin = max(capRadius - closeDiameter / 2, 0)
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
                                        let nsFont = NSFont.systemFont(ofSize: fontSize, weight: .light)
                                        Text(Self.truncatedToWidth(title, maxWidth: Self.maxHorizontalLabelWidth, font: nsFont))
                                            .lineLimit(1)
                                            .fixedSize()
                                    }
                                }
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
                        HStack(spacing: 1) {
                            ForEach(Array(item.trailingStatuses.enumerated()), id: \.offset) { _, status in
                                statusIcon(status, color: tabFg)
                            }
                        }
                        // The X is always laid out for a closeable tab (space reserved) but
                        // only shown on hover or while selected, so its appearance never
                        // shifts the tabs. Its own trailing padding — not the pill's
                        // horizontal padding — sets the gap to the cap, keeping it concentric.
                        if showsClose {
                            closeButton(
                                index: index,
                                diameter: closeDiameter,
                                color: tabFg,
                                visible: isSelected || hoveredIndex == index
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
                    .contentShape(Rectangle())
                    .matchedGeometryEffect(id: index, in: highlight, isSource: true)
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
            }
        }
        .background {
            if let selectedIndex {
                // An explicit override wins; otherwise the focused-highlight color, then
                // the neutral fallback pill. When the selected tab is also notified, the
                // pill is inset (padding before the geometry effect) so it shrinks within
                // the matched frame and clears the attention ring's see-through gap.
                let inset: CGFloat = highlightedTabs.contains(selectedIndex) ? Self.notificationBodyInset : 0
                Capsule().fill(activeButtonBackgroundColor ?? highlightBgColor ?? fgColor.opacity(0.3))
                    .padding(inset)
                    .matchedGeometryEffect(id: selectedIndex, in: highlight, isSource: false)
                    .animation(animationsEnabled && animateSelection ? .spring(response: 0.15, dampingFraction: 0.75) : .none, value: selectedIndex)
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
                    // Drag source + drop target for the tabs. Layered above RightClickArea
                    // (which it lets right-clicks fall through to) so it owns left-drag and
                    // click. Only real strips (with tab ids and a drop handler) get it.
                    .overlay {
                        if let onDropTab, !tabIDs.isEmpty {
                            TabDragArea(
                                tabFrames: tabFrames,
                                tabIDs: tabIDs,
                                cutouts: buttonCutouts,
                                axis: axis,
                                indicatorColor: NSColor(selectionColor),
                                onSelect: onSelect,
                                onDropTab: onDropTab,
                                onDetachTab: onDetachTab,
                                paneScreenFrame: paneScreenFrame
                            )
                            // Debug: tint the actual drag region — the tab pills minus the
                            // per-button cutouts — so the click-through holes are observable.
                            .overlay {
                                if visualizeDragAreas {
                                    TabDragRegionShape(tabFrames: tabFrames, cutouts: buttonCutouts)
                                        .fill(Color.yellow.opacity(0.35), style: TabDragRegionShape.fillStyle)
                                        .allowsHitTesting(false)
                                }
                            }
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

private struct TabFramePreference: PreferenceKey {
    static var defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

/// Per-button click-through cutouts (in the "tabBar" space) that a tab's interactive glyphs —
/// the close (X) and each status icon — publish so the drag overlay punches them out and their
/// clicks fall through. A flat list of `DragStripCutout`s: each cutout carries its own shape, so
/// the overlay only asks "is this point in a cutout", not which button it belongs to.
private struct TabButtonCutoutPreference: PreferenceKey {
    static var defaultValue: [DragStripCutout] = []
    static func reduce(value: inout [DragStripCutout], nextValue: () -> [DragStripCutout]) {
        value.append(contentsOf: nextValue())
    }
}

/// Debug shape for the "Visualize draggable areas" setting: the tab-drag region — every tab
/// pill (a capsule) with the per-button cutouts wound in as holes — so an even-odd fill tints
/// exactly the area the drag overlay claims, the click-through holes reading as gaps. Mirrors
/// `HolePunchedBand` for the window band. Frames are in the "tabBar" space, which this overlay
/// shares, so the rects are used as absolute coordinates.
private struct TabDragRegionShape: Shape {
    var tabFrames: [Int: CGRect]
    var cutouts: [DragStripCutout]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for frame in tabFrames.values {
            let r = min(frame.width, frame.height) / 2   // a pill: corner radius = half height
            path.addRoundedRect(in: frame, cornerSize: CGSize(width: r, height: r))
        }
        for cutout in cutouts { cutout.addPath(to: &path) }
        return path
    }

    /// Even-odd, so the button cutouts punch holes in the pills regardless of winding.
    static let fillStyle = FillStyle(eoFill: true)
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

// MARK: - Drag & drop

/// The WindowController-free half of tab drag-and-drop, so this file (which is also a
/// member of the DeepscapePreview target) doesn't pull the whole window stack in. The
/// model-level hand-off lives in `TabDragSession` (`TabDragging.swift`, main target only).
enum TabDragPasteboard {
    /// Custom pasteboard type carrying the dragged tab's `id`. Private to this process.
    static let type = NSPasteboard.PasteboardType("com.deepscape.tab")
    /// The tab currently being dragged; drives the "dropped in empty space → detach" path.
    static var draggedTabID: UUID?
    /// True while the pointer is over a strip that would accept the drop (a real move,
    /// reorder, or self-drop no-op). The drag source reads it to hide the detach-preview
    /// overlay — dropping on a strip won't create a new window. Set by the destination's
    /// `draggingUpdated` / `draggingExited`; the source resets it at drag start/end.
    static var activeDropTarget = false
}

/// Transparent AppKit overlay covering the tab strip that turns a left-drag on a tab
/// into an `NSDraggingSession` (the source) and accepts drops of tabs (the destination).
/// It also owns plain left-clicks (forwarding them to `onSelect`), since it sits above the
/// SwiftUI tab buttons and consumes their left mouse events. Right-clicks and scroll fall
/// through to the layers below.
private struct TabDragArea: NSViewRepresentable {
    var tabFrames: [Int: CGRect]
    var tabIDs: [UUID]
    /// Per-button click-through cutouts (SwiftUI "tabBar" space): a left-click landing in one
    /// falls through to the SwiftUI button beneath (a close X or a status glyph) rather than
    /// selecting/dragging the tab. Each carries its own rounded-rect shape.
    var cutouts: [DragStripCutout]
    var axis: Axis
    /// Color of the drop insertion line — the theme's selection color, passed in (rather
    /// than read from AppSettings) so this file stays previewable.
    var indicatorColor: NSColor
    var onSelect: (Int) -> Void
    var onDropTab: (UUID, Int) -> Void
    var onDetachTab: ((UUID, CGRect?) -> Void)?
    var paneScreenFrame: (() -> CGRect?)?

    func makeNSView(context: Context) -> TabDragAreaView {
        let view = TabDragAreaView()
        view.registerForDraggedTypes([TabDragPasteboard.type])
        view.apply(self)
        return view
    }

    func updateNSView(_ nsView: TabDragAreaView, context: Context) {
        nsView.apply(self)
    }
}

private final class TabDragAreaView: NSView, NSDraggingSource {
    private var tabFrames: [Int: CGRect] = [:]
    private var tabIDs: [UUID] = []
    private var cutouts: [DragStripCutout] = []
    private var axis: Axis = .horizontal
    private var onSelect: ((Int) -> Void)?
    private var onDropTab: ((UUID, Int) -> Void)?
    private var onDetachTab: ((UUID, CGRect?) -> Void)?
    private var paneScreenFrame: (() -> CGRect?)?
    private var indicatorColor: NSColor = .controlAccentColor

    private let indicator = CALayer()

    /// The detach-preview overlay shown during a drag that would create a new window,
    /// plus the geometry that keeps it under the cursor (the grab offset from the source
    /// pane's origin to the mouse at drag start). Live only for the duration of a drag.
    private var detachPreview: TabDetachPreviewWindow?
    private var grabOffset: CGPoint = .zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        indicator.isHidden = true
        indicator.cornerRadius = 1
        layer?.addSublayer(indicator)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    fileprivate func apply(_ config: TabDragArea) {
        tabFrames = config.tabFrames
        tabIDs = config.tabIDs
        cutouts = config.cutouts
        axis = config.axis
        indicatorColor = config.indicatorColor
        onSelect = config.onSelect
        onDropTab = config.onDropTab
        onDetachTab = config.onDetachTab
        paneScreenFrame = config.paneScreenFrame
    }

    // Claim a left-click/drag only when it starts *on a tab*, leaving the strip's empty
    // background to the layers below; accept drops anywhere on the strip. Right-clicks and
    // scroll also fall through (to RightClickArea, the ScrollView).
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let type = NSApp.currentEvent?.type else { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        switch type {
        case .leftMouseDown:
            let sp = CGPoint(x: local.x, y: bounds.height - local.y)
            // A click on a per-button cutout (a visible close X or a status glyph) falls through
            // to the SwiftUI button beneath, which owns its own feedback and fires its action —
            // the same rounded-rect hole-test the window-drag band uses for its cutouts.
            if cutouts.contains(where: { roundedRectContains($0.rect, $0.cornerRadius, sp) }) { return nil }
            return tabFrames.values.contains { $0.contains(sp) } ? self : nil
        case .leftMouseDragged, .leftMouseUp:
            // Drop-target hit-testing during an active drag session — accept the whole strip.
            return self
        default:
            return nil
        }
    }

    // MARK: Geometry (tab frames are SwiftUI y-down; this view is AppKit y-up)

    private func swiftUIPoint(fromWindow location: NSPoint) -> CGPoint {
        let p = convert(location, from: nil)
        return CGPoint(x: p.x, y: bounds.height - p.y)
    }

    private func tabIndex(atWindow location: NSPoint) -> Int? {
        let sp = swiftUIPoint(fromWindow: location)
        return tabFrames.first { $0.value.contains(sp) }?.key
    }

    /// Insertion index for a drop at `location`: the first tab whose midpoint the pointer
    /// is before, else past the end.
    private func insertionIndex(atWindow location: NSPoint) -> Int {
        let sp = swiftUIPoint(fromWindow: location)
        for (i, frame) in tabFrames.sorted(by: { $0.key < $1.key }) {
            let mid = axis == .vertical ? frame.midY : frame.midX
            let coord = axis == .vertical ? sp.y : sp.x
            if coord < mid { return i }
        }
        return tabIDs.count
    }

    // MARK: Left click vs. drag

    override func mouseDown(with event: NSEvent) {
        guard let index = tabIndex(atWindow: event.locationInWindow) else { return }
        let start = event.locationInWindow
        let threshold: CGFloat = 4
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp {
                onSelect?(index)   // released without moving → a plain click
                return
            }
            let p = next.locationInWindow
            if abs(p.x - start.x) > threshold || abs(p.y - start.y) > threshold {
                beginDrag(tabIndex: index, event: next)
                return
            }
        }
    }

    private func beginDrag(tabIndex index: Int, event: NSEvent) {
        guard tabIDs.indices.contains(index), let frame = tabFrames[index] else { return }
        let tabID = tabIDs[index]
        let item = NSPasteboardItem()
        item.setString(tabID.uuidString, forType: TabDragPasteboard.type)
        let dragItem = NSDraggingItem(pasteboardWriter: item)
        // Convert the tab's SwiftUI (y-down) frame to this view's AppKit (y-up) coords.
        let dragFrame = CGRect(x: frame.minX, y: bounds.height - frame.maxY,
                               width: frame.width, height: frame.height)
        dragItem.setDraggingFrame(dragFrame, contents: dragImage(ofTabRect: dragFrame))
        TabDragPasteboard.draggedTabID = tabID
        // We begin the drag on a tab, i.e. over the source strip (a drop target), so the
        // detach preview starts hidden and only appears once the drag leaves every strip.
        TabDragPasteboard.activeDropTarget = true
        setUpDetachPreview(mouseDownEvent: event)
        let session = beginDraggingSession(with: [dragItem], event: event, source: self)
        // A drop in empty space ends the session "unaccepted" (operation == []) and we detach
        // there. Suppress AppKit's slide-back-to-origin animation for that case, so the tab
        // doesn't fly back before the detached window appears — the window opens instantly.
        session.animatesToStartingPositionsOnCancelOrFail = false
    }

    /// Build the detach-preview overlay (sized to the source pane) and record the grab
    /// offset from the pane's origin to the mouse, so the preview tracks the cursor with the
    /// tab held at the same spot the drag started. Kept hidden until the drag leaves a strip.
    private func setUpDetachPreview(mouseDownEvent event: NSEvent) {
        // A `nil` frame means a drop wouldn't detach (the window's only tab has nowhere to go)
        // → no preview, so the drag shows no new-window affordance.
        guard let paneScreenFrame, let window, let paneFrame = paneScreenFrame(),
              paneFrame.width > 1, paneFrame.height > 1 else { return }
        let mouseScreen = window.convertPoint(toScreen: event.locationInWindow)
        grabOffset = CGPoint(x: mouseScreen.x - paneFrame.minX, y: mouseScreen.y - paneFrame.minY)
        let preview = TabDetachPreviewWindow(size: paneFrame.size, color: indicatorColor)
        preview.setFrameOrigin(paneFrame.origin)
        detachPreview = preview   // created hidden; shown by the first movedTo off a strip
    }

    /// The detach-preview overlay's current screen frame — where a detach drop will place
    /// the new window. `nil` when there is no preview (previews / degenerate pane frame).
    private var detachPreviewFrame: CGRect? { detachPreview?.frame }

    /// A snapshot of the strip's rendered content under the tab (its pill + label), clipped
    /// to a capsule so the drag image reads as just the pill — the rectangular strip
    /// background around it is masked away to transparency.
    private func dragImage(ofTabRect rect: CGRect) -> NSImage? {
        guard let content = window?.contentView else { return nil }
        let rectInContent = content.convert(rect, from: self)
        guard let rep = content.bitmapImageRepForCachingDisplay(in: rectInContent) else { return nil }
        content.cacheDisplay(in: rectInContent, to: rep)

        let image = NSImage(size: rect.size)
        image.lockFocus()
        let bounds = CGRect(origin: .zero, size: rect.size)
        let radius = min(bounds.width, bounds.height) / 2   // a pill: corner radius = half height
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).addClip()
        rep.draw(in: bounds)
        image.unlockFocus()
        return image
    }

    // MARK: Drag source

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .move
    }

    /// Follow the cursor with the detach preview and toggle it against `activeDropTarget`:
    /// hidden while over a strip that would accept the drop, shown otherwise (where a drop
    /// would detach). It ignores mouse events, so it never blocks the drag from reaching a
    /// strip beneath it — which is what keeps `activeDropTarget` accurate.
    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        guard let preview = detachPreview else { return }
        let mouse = NSEvent.mouseLocation
        preview.setFrameOrigin(CGPoint(x: mouse.x - grabOffset.x, y: mouse.y - grabOffset.y))
        if TabDragPasteboard.activeDropTarget {
            if preview.isVisible { preview.orderOut(nil) }
        } else if !preview.isVisible {
            preview.orderFront(nil)
        }
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let tabID = TabDragPasteboard.draggedTabID
        let frame = detachPreviewFrame
        TabDragPasteboard.draggedTabID = nil
        TabDragPasteboard.activeDropTarget = false
        detachPreview?.orderOut(nil)
        detachPreview = nil
        // No destination accepted the drop (empty space, this window's content, the desktop)
        // → detach the tab into its own new window at the preview frame (a nil frame lets
        // the detach fall back to the default placement).
        if operation == [], let tabID {
            onDetachTab?(tabID, frame)
        }
    }

    // MARK: Drop destination

    /// What dropping at the current pointer location would do on this strip.
    private enum DropDecision {
        /// A real reorder / cross-strip move landing at `index` — show the line, perform it.
        case move(index: Int)
        /// Recognized as our tab but the drop wouldn't change anything (dropping it right
        /// before or after itself in its own strip) — cancel it quietly: no line, no reorder,
        /// and crucially no detach.
        case suppress
        /// Nothing this strip handles (no tab payload).
        case none
    }

    private func dropDecision(for sender: NSDraggingInfo) -> DropDecision {
        guard let dragged = TabDragPasteboard.draggedTabID else { return .none }
        let index = insertionIndex(atWindow: sender.draggingLocation)
        // Same strip and the slot is the tab's own or the one just past it → no change.
        if let d = tabIDs.firstIndex(of: dragged), index == d || index == d + 1 {
            return .suppress
        }
        return .move(index: index)
    }

    /// Map a decision to the operation reported to AppKit. `.suppress` reports `.move` even
    /// though nothing happens: the source detaches only when the session ends *unaccepted*
    /// (`operation == []`), so a suppressed no-op must still read as accepted — otherwise
    /// dropping a tab back on itself would detach it into a new window.
    private func operation(for decision: DropDecision) -> NSDragOperation {
        switch decision {
        case .move, .suppress: return .move
        case .none: return []
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let decision = dropDecision(for: sender)
        if case .move(let index) = decision { showIndicator(at: index) } else { indicator.isHidden = true }
        // This strip accepts the drop (a move, reorder, or self-drop no-op) → tell the source
        // to hide its detach preview; `.none` isn't ours, so leave the flag untouched.
        if case .none = decision {} else { TabDragPasteboard.activeDropTarget = true }
        return operation(for: decision)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        indicator.isHidden = true
        // Left this strip → a drop here is no longer on offer; the source may show the
        // detach preview again until the pointer enters another strip.
        TabDragPasteboard.activeDropTarget = false
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        indicator.isHidden = true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        indicator.isHidden = true
        switch dropDecision(for: sender) {
        case .move(let index):
            guard let string = sender.draggingPasteboard.string(forType: TabDragPasteboard.type),
                  let tabID = UUID(uuidString: string) else { return false }
            onDropTab?(tabID, index)
            return true
        case .suppress:
            return true   // accepted, but intentionally does nothing (and so won't detach)
        case .none:
            return false
        }
    }

    /// Draw the insertion line at the boundary before `index`.
    private func showIndicator(at index: Int) {
        guard !tabFrames.isEmpty else { indicator.isHidden = true; return }
        let ordered = tabFrames.sorted { $0.key < $1.key }
        let thickness: CGFloat = 2
        // A representative frame to size the line's cross-axis span.
        let ref = tabFrames[min(index, tabIDs.count - 1)] ?? ordered.first!.value
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if axis == .vertical {
            let y: CGFloat = index <= 0 ? ordered.first!.value.minY
                : index >= tabIDs.count ? ordered.last!.value.maxY
                : (tabFrames[index]?.minY ?? ordered.last!.value.maxY)
            indicator.frame = CGRect(x: ref.minX, y: bounds.height - y - thickness / 2,
                                     width: ref.width, height: thickness)
        } else {
            let x: CGFloat = index <= 0 ? ordered.first!.value.minX
                : index >= tabIDs.count ? ordered.last!.value.maxX
                : (tabFrames[index]?.minX ?? ordered.last!.value.maxX)
            indicator.frame = CGRect(x: x - thickness / 2, y: bounds.height - ref.maxY,
                                     width: thickness, height: ref.height)
        }
        indicator.backgroundColor = indicatorColor.cgColor
        indicator.isHidden = false
        CATransaction.commit()
    }
}

/// A borderless overlay window that previews the detached window a drag will create: a
/// rounded accent frame the size of the source pane, tracking the cursor while a drop
/// would detach (no strip accepts it). On drop, its frame becomes the new window's frame.
/// It ignores mouse events, so it never blocks the drag from reaching a strip beneath it.
private final class TabDetachPreviewWindow: NSWindow {
    init(size: NSSize, color: NSColor) {
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: .borderless, backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = .floating
        collectionBehavior = [.transient, .ignoresCycle]
        let view = TabDetachPreviewView()
        view.strokeColor = color
        contentView = view
    }

    // Borderless windows can't become key by default; be explicit so tracking the drag
    // never steals focus from the window the tab is leaving.
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The content of `TabDetachPreviewWindow`: a translucent accent fill with a solid rounded
/// accent border, drawn to read as the outline of the window that will appear on drop.
private final class TabDetachPreviewView: NSView {
    var strokeColor: NSColor = .controlAccentColor { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let lineWidth: CGFloat = 3
        let radius: CGFloat = 10
        let rect = bounds.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        strokeColor.withAlphaComponent(0.12).setFill()
        path.fill()
        strokeColor.setStroke()
        path.lineWidth = lineWidth
        path.stroke()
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

/// The round close (X) affordance on a closeable tab: an `xmark` centered in a circle whose
/// fill is transparent at rest, a faint wash of `color` on hover, and a stronger wash while
/// pressed. Owns its own hover state; the pressed state comes from the button style. In real
/// strips the tab-drag overlay lets clicks on this button fall through (see
/// `TabDragAreaView.hitTest`), so its hover/press feedback and action fire normally.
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

    /// The same tabs, each carrying the privacy-mode badge — mirrors how a privacy
    /// (incognito) window badges its browser tabs. Uses the "PrivacyMode" asset.
    static let privacyItems: [TabBar.Item] = items.map {
        var item = $0
        item.leadingBadge = TabBar.PrivacyBadge()
        return item
    }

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

    var body: some View {
        VStack(spacing: 40) {
            ForEach(TabBar.Style.allCases, id: \.self) { style in
                VStack(spacing: 4) {
                    Text(style.rawValue.capitalized)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TabBar(
                        style: style,
                        items: showPrivacyBadge ? Self.privacyItems : Self.items,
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
