//
//  TabWidthStabilizer.swift
//  Deepscape
//
//  Keeps horizontal tab pills at a steady width while their mic/camera/audio glyphs come and
//  go, so the strip doesn't jitter and a tab's close (X) doesn't slide away from the pointer
//  aiming at it. A tab adopts its natural width on first layout and starts resizing right away
//  whenever its caption changes (a browser tab's title is already debounced at the source, see
//  `WebView.Coordinator.autoTitleDebouncer`). Any other change — the glyphs — is held until
//  the tab has been quiet for `settleDelay`; while the pointer is over the strip, that resize
//  waits until it leaves. Resizes ease out over a distance-timed `resizeAnimation(distance:)`.
//

import Combine
import SwiftUI

@MainActor
final class TabWidthStabilizer: ObservableObject {
    /// How long a tab's status glyphs must stay unchanged before its pill resizes to fit them.
    static let settleDelay: TimeInterval = 5
    /// How long after a tab first appears its width still follows its content outright. A new
    /// tab's layout converges over its first few passes (geometry measured back through
    /// preferences, such as the pill radius that places the X), and holding one of those
    /// interim widths would show the tab at a wrong size for the whole settle delay.
    static let appearanceGrace: TimeInterval = 0.5
    /// A resize, timed by how far the pill travels: a nudge of a few points is over quickly, a
    /// large change takes long enough to read as a calm adjustment rather than a jump. Linear
    /// between `(shortResize, shortDuration)` and `(longResize, longDuration)`, clamped.
    static func resizeAnimation(distance: CGFloat) -> Animation {
        let progress = min(max((distance - shortResize) / (longResize - shortResize), 0), 1)
        return .easeOut(duration: shortDuration + (longDuration - shortDuration) * progress)
    }
    private static let shortResize: CGFloat = 10
    private static let shortDuration: TimeInterval = 0.2
    private static let longResize: CGFloat = 100
    private static let longDuration: TimeInterval = 0.75

    /// The width each tab is drawn at, by `TabBar.itemKey`. Absent until the tab's first
    /// natural-width report, during which the pill hugs its content.
    @Published private(set) var heldWidths: [AnyHashable: CGFloat] = [:]
    /// The animation each tab's latest resize runs with (`nil` for an instant one), by
    /// `TabBar.itemKey`. Applied per tab (`.animation(_:value:)` on its held width) rather than
    /// through one `withAnimation`, so tabs released together when the pointer leaves still each
    /// move at their own pace.
    private(set) var resizeAnimations: [AnyHashable: Animation] = [:]
    /// The width each tab's content wants, as last measured by `HeldWidthLayout`'s probe.
    private var naturalWidths: [AnyHashable: CGFloat] = [:]
    /// Tabs whose glyphs settled while the pointer was over the strip; they resize when it leaves.
    private var awaitingPointerExit: Set<AnyHashable> = []
    private var isPointerInside = false
    /// When each tab's first width was measured, for `appearanceGrace`.
    private var firstMeasured: [AnyHashable: Date] = [:]
    /// Each tab's caption at its last report, so a width change can be told apart as a caption
    /// change (applied at once) or a glyph change (held).
    private var captions: [AnyHashable: String] = [:]
    private let debouncer = Debouncer(delay: settleDelay)

    /// Below this a width difference is layout rounding, not a content change worth a resize.
    private let tolerance: CGFloat = 0.5

    func reportNaturalWidth(_ width: CGFloat, caption: String, for key: AnyHashable) {
        // A zero width is the probe's pre-layout geometry, not content; holding it would pin
        // the tab at its minimum (the title collapsed to its ellipsis) until the first settle.
        guard width > 0 else { return }
        naturalWidths[key] = width
        let firstSeen = firstMeasured[key] ?? Date()
        firstMeasured[key] = firstSeen
        let captionChanged = captions[key] != caption
        captions[key] = caption
        awaitingPointerExit.remove(key)
        let isNew = heldWidths[key] == nil || Date().timeIntervalSince(firstSeen) <= Self.appearanceGrace
        guard !isNew, !captionChanged else {
            // A newly shown tab snaps to its content; a new caption resizes the pill right away,
            // animated. Either also covers any glyph change still held, so a pending settle finds
            // nothing to do.
            setHeldWidth(width, for: key, animated: !isNew)
            return
        }
        // Any glyph change restarts the quiet period, even one back to the held width, so
        // glyphs that keep flapping never resize the tab mid-burst; `settle` drops a no-op target.
        debouncer.debounce(key: "\(key)") { [weak self] in self?.settle(key) }
    }

    /// Whether the pointer is anywhere over the strip. Leaving releases every resize that
    /// settled meanwhile, so the tabs never move under a pointer about to click one.
    func setPointerInside(_ inside: Bool) {
        isPointerInside = inside
        guard !inside, !awaitingPointerExit.isEmpty else { return }
        let keys = awaitingPointerExit
        awaitingPointerExit = []
        for key in keys { applyNaturalWidth(for: key) }
    }

    /// Forgets tabs that left the strip, so a key reused later (an index fallback) starts fresh.
    func retain(_ keys: Set<AnyHashable>) {
        heldWidths = heldWidths.filter { keys.contains($0.key) }
        naturalWidths = naturalWidths.filter { keys.contains($0.key) }
        firstMeasured = firstMeasured.filter { keys.contains($0.key) }
        resizeAnimations = resizeAnimations.filter { keys.contains($0.key) }
        captions = captions.filter { keys.contains($0.key) }
        awaitingPointerExit.formIntersection(keys)
    }

    /// Drops every held width so each tab re-adopts its natural width immediately — for a
    /// change that resizes all tabs deliberately (the strip's style), where holding the old
    /// sizes would only delay the user's own choice.
    func reset() {
        heldWidths = [:]
        naturalWidths = [:]
        resizeAnimations = [:]
        firstMeasured = [:]
        captions = [:]
        awaitingPointerExit = []
    }

    private func settle(_ key: AnyHashable) {
        guard let natural = naturalWidths[key], let held = heldWidths[key],
              abs(natural - held) > tolerance else { return }
        if isPointerInside {
            awaitingPointerExit.insert(key)
            return
        }
        applyNaturalWidth(for: key)
    }

    private func applyNaturalWidth(for key: AnyHashable) {
        guard let natural = naturalWidths[key], heldWidths[key] != nil else { return }
        setHeldWidth(natural, for: key, animated: true)
    }

    /// Moves a tab to `width`, eased by `resizeAnimation(distance:)` when `animated` (the
    /// animation is recorded first, so the view reads it in the same update as the new width).
    /// An instant change runs with animations disabled, so one that happens to fall inside an
    /// animated transaction (a tab inserted with animation, say) doesn't grow in from zero.
    private func setHeldWidth(_ width: CGFloat, for key: AnyHashable, animated: Bool) {
        if animated, let held = heldWidths[key] {
            resizeAnimations[key] = Self.resizeAnimation(distance: abs(width - held))
            heldWidths[key] = width
            return
        }
        resizeAnimations[key] = nil
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { heldWidths[key] = width }
    }
}

/// Lays out a tab pill's content (the first subview) at a held `width` instead of its natural
/// width, and places the second subview — a zero-height probe — at the content's natural width,
/// so the probe's measured width reports what the content wants without rendering a hidden twin
/// of the tab (whose buttons would publish duplicate click-through cutouts).
///
/// Animatable, so an animated width change re-lays the content every frame: the trailing glyphs
/// and X ride the pill's moving edge while the label, in a `ClippedTabLabelLayout`, keeps its
/// glyphs in place and is clipped rather than re-truncated. A `nil` width hugs the natural width.
struct HeldWidthLayout: Layout {
    var width: CGFloat?

    var animatableData: CGFloat {
        get { width ?? 0 }
        set { if width != nil { width = newValue } }
    }

    /// The width the pill is drawn at: the held width, but never narrower than the content's
    /// minimum (label truncated to nothing) — a glyph added while held grows the pill at once
    /// rather than spilling out over the neighboring tab.
    private func resolvedWidth(_ content: LayoutSubview, natural: CGSize, height: CGFloat?) -> CGFloat {
        guard let width else { return natural.width }
        let minimum = content.sizeThatFits(ProposedViewSize(width: 0, height: height)).width
        return max(width, minimum)
    }

    /// A horizontal pill hugs its content by design, so its natural width is its ideal width
    /// regardless of what the strip proposes.
    private func naturalSize(_ content: LayoutSubview, height: CGFloat?) -> CGSize {
        content.sizeThatFits(ProposedViewSize(width: nil, height: height))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let natural = naturalSize(content, height: proposal.height)
        let width = resolvedWidth(content, natural: natural, height: proposal.height)
        let height = content.sizeThatFits(ProposedViewSize(width: width, height: proposal.height)).height
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let content = subviews.first else { return }
        content.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
        if subviews.count > 1 {
            let natural = naturalSize(content, height: proposal.height)
            subviews[1].place(at: bounds.origin, anchor: .topLeading,
                              proposal: ProposedViewSize(width: natural.width, height: 0))
        }
    }
}

/// Holds a tab label (its single subview) at its natural width inside whatever slot the pill
/// gives it, clipped to that slot: centered when it fits, leading-aligned when it doesn't, so a
/// pill held or animating narrower than its title cuts off the title's end. Truncating instead
/// would re-break the text at every animation frame, ticking the ellipsis along letter by letter.
struct ClippedTabLabelLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let label = subviews.first else { return .zero }
        let natural = label.sizeThatFits(.unspecified)
        return CGSize(width: proposal.width ?? natural.width, height: natural.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let label = subviews.first else { return }
        let natural = label.sizeThatFits(.unspecified)
        let x = natural.width <= bounds.width ? bounds.midX - natural.width / 2 : bounds.minX
        label.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(natural))
    }
}

/// What `heldTabWidth`'s probe reports: the content's natural width and the caption it holds.
private nonisolated struct HeldTabContent: Equatable, Sendable {
    var naturalWidth: CGFloat
    var caption: String
}

extension View {
    /// Draws this tab pill at `width` (its natural width when `nil`), reporting the pill's natural
    /// width and `caption` through `onContentChange` whenever either changes — the caption too, so
    /// a caption change that leaves the width alone is still recorded and a later glyph change
    /// isn't mistaken for a caption change. The held width is passed by value, read in the
    /// caller's body: a view that only received the `TabWidthStabilizer` would compare equal
    /// across updates and never re-read it. See `TabWidthStabilizer`.
    func heldTabWidth(_ width: CGFloat?, caption: String,
                      onContentChange: @escaping (_ naturalWidth: CGFloat, _ caption: String) -> Void) -> some View {
        HeldWidthLayout(width: width) {
            self
            Color.clear
                .allowsHitTesting(false)
                .onGeometryChange(for: HeldTabContent.self, of: {
                    HeldTabContent(naturalWidth: $0.size.width, caption: caption)
                }) { onContentChange($0.naturalWidth, $0.caption) }
        }
    }
}
