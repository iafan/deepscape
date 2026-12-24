//
//  TabPresenceAnimator.swift
//  Deepscape
//
//  Lets a horizontal tab pill grow in from zero width when it opens and collapse back to zero
//  in place when it closes, so its neighbors slide aside or over instead of jumping. Insertion
//  and removal transitions can't do this: SwiftUI takes a removed view out of layout at once
//  (its neighbors snap into its slot) and animates it as a detached layer on top. So the strip
//  keeps a closed tab as a `TabStripEntry` without an index, laid out like any other, until its
//  collapse finishes, and lays a new tab out at zero width for its first frame. Relies on tab
//  views being identified by tab id (`TabStripEntry.id`), so the entry that grows or collapses
//  is that tab's own.
//

import Combine
import SwiftUI

/// A tab as the strip lays it out: a live tab of `TabBar.items`, or a closed one collapsing.
struct TabStripEntry: Identifiable {
    /// The tab's identity (`TabBar.itemKey`), stable across reorders and closes.
    let id: AnyHashable
    let item: TabBar.Item
    /// The tab's position in `TabBar.items`; `nil` for a closing tab, which is no longer there.
    let index: Int?
    /// Whether the tab shows a close (X), kept on a closing tab so its width holds steady.
    let closeable: Bool
    /// Whether the tab is laid out at zero width: a new tab before it grows, a closing one once
    /// it starts collapsing. Animating this is what grows or collapses the pill.
    var collapsed = false

    var isClosing: Bool { index == nil }
}

@MainActor
final class TabPresenceAnimator: ObservableObject {
    /// Shared by growing and collapsing, so a close plays an open in reverse.
    static let animation = Animation.easeOut(duration: 0.3)

    /// Whether `entries(for:animated:)` has run: the tabs of a strip's first layout are already
    /// there, not opening.
    private var hasLaidOut = false
    /// The entries last returned by `entries(for:animated:)`, so the next call can tell which
    /// tabs opened or closed, and where each closed one sat.
    private var shown: [TabStripEntry] = []
    /// New tabs held at zero width until their growth starts.
    private var opening: Set<AnyHashable> = []
    /// Closed tabs still collapsing, by id.
    private var closing: [AnyHashable: TabStripEntry] = [:]
    /// Identifies each collapse, so a tab closed again after coming back isn't dropped by the
    /// completion of its earlier, interrupted collapse.
    private var collapseTokens: [AnyHashable: UUID] = [:]

    /// The tabs to lay out: `live`, a tab that opened since the last call held at zero width
    /// for its first frame, with every tab closed since kept in its old place — behind the tab
    /// that preceded it — until its collapse finishes. Called from `TabBar.body`, so it records
    /// changes in plain (unpublished) state and starts each animation on the next run-loop
    /// turn. Without `animated` (a sidebar) tabs just come and go.
    func entries(for live: [TabStripEntry], animated: Bool) -> [TabStripEntry] {
        defer { hasLaidOut = true }
        guard animated else {
            opening = []
            closing = [:]
            shown = live
            return live
        }
        let liveIDs = Set(live.map(\.id))
        let shownIDs = Set(shown.map(\.id))
        for entry in live where hasLaidOut && (!shownIDs.contains(entry.id) || closing[entry.id] != nil) {
            // New, or back before its collapse finished (dragged out and in again), which
            // grows from wherever the collapse got to.
            closing[entry.id] = nil
            if opening.insert(entry.id).inserted { startGrowth(entry.id) }
        }
        var result = live.map { entry in
            var entry = entry
            entry.collapsed = opening.contains(entry.id)
            return entry
        }
        for (position, old) in shown.enumerated() where !liveIDs.contains(old.id) {
            if closing[old.id] == nil {
                opening.remove(old.id)
                closing[old.id] = TabStripEntry(id: old.id, item: old.item, index: nil, closeable: old.closeable,
                                                collapsed: old.collapsed)
                startCollapse(old.id)
            }
            guard let entry = closing[old.id] else { continue }
            let predecessor = position > 0 ? shown[position - 1].id : nil
            let slot = predecessor.flatMap { id in result.firstIndex { $0.id == id } }.map { $0 + 1 } ?? 0
            result.insert(entry, at: slot)
        }
        shown = result
        return result
    }

    /// Deferred so the new tab first renders at zero width, giving the growth a start.
    private func startGrowth(_ id: AnyHashable) {
        DispatchQueue.main.async { [weak self] in
            guard let self, opening.contains(id) else { return }
            withAnimation(Self.animation) {
                self.objectWillChange.send()
                self.opening.remove(id)
            }
        }
    }

    /// Deferred so the closed tab first renders at its current width, giving the collapse a start.
    private func startCollapse(_ id: AnyHashable) {
        let token = UUID()
        collapseTokens[id] = token
        DispatchQueue.main.async { [weak self] in
            guard let self, closing[id] != nil, collapseTokens[id] == token else { return }
            withAnimation(Self.animation) {
                self.objectWillChange.send()
                self.closing[id]?.collapsed = true
            } completion: { [weak self] in
                guard let self, closing[id] != nil, collapseTokens[id] == token else { return }
                objectWillChange.send()
                closing[id] = nil
                collapseTokens[id] = nil
                shown.removeAll { $0.id == id }
            }
        }
    }
}

/// Draws a tab pill at `fraction` of its width (see `TabPresenceLayout`), faded only while
/// narrower than `fadeBelow` of it, so a tab fades in as it starts growing and out as it
/// finishes collapsing, readable most of the way. Animatable through `fraction`, so the width
/// and the opacity derived from it follow one curve frame by frame.
struct TabPresenceModifier: ViewModifier, Animatable {
    /// Whether this is a closing tab (`TabStripEntry.isClosing`).
    let closing: Bool
    var fraction: CGFloat

    private static let fadeBelow: CGFloat = 0.2

    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    func body(content: Content) -> some View {
        TabPresenceLayout(fraction: fraction) { content }
            .clipped()
            .opacity(min(fraction / Self.fadeBelow, 1))
            // A closing tab is no longer in `TabBar.items`: it takes no clicks and publishes no
            // frames or cutouts, which would otherwise route clicks and drops to a tab that's gone.
            .allowsHitTesting(!closing)
            .transformPreference(TabFramePreference.self) { if closing { $0 = [:] } }
            .transformPreference(TabButtonCutoutPreference.self) { if closing { $0 = [] } }
            .transformPreference(DragStripCutoutPreference.self) { if closing { $0 = [] } }
    }
}

/// Lays out its content at the content's own width but reports `fraction` of that width, so
/// the pill's slot in the strip grows or shrinks as `TabPresenceModifier` animates while the
/// pill itself keeps its shape, its trailing end clipped by the slot.
private struct TabPresenceLayout: Layout {
    var fraction: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let size = content.sizeThatFits(proposal)
        return CGSize(width: size.width * fraction, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let content = subviews.first else { return }
        content.place(at: bounds.origin, anchor: .topLeading,
                      proposal: ProposedViewSize(content.sizeThatFits(proposal)))
    }
}
