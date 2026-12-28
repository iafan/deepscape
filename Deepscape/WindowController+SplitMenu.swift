//
//  WindowController+SplitMenu.swift
//  Deepscape
//
//  The context menu of a split: adding a pane to it, swapping its panes, evening out their
//  sizes and wrapping it in a group. The same menu opens as "Current split" in the group and
//  window menus, from a divider, and from a split's row in the Layout Tree. Every command acts
//  on one split; the commands that divide a single pane are in `WindowController+PaneTabMenu`.
//

import AppKit

/// What a split menu's item does, carried as its `representedObject` so the hover highlight
/// previews exactly what the click performs.
struct SplitMenuAction {
    enum Command {
        /// Add a pane that lands at this index.
        case addPane(at: Int)
        /// Swap the pane at this index with the one after it.
        case swapPanes(at: Int)
        case makeEven
        case wrap
    }

    let split: SplitNode
    let command: Command
}

extension WindowController {

    // MARK: - Menus

    /// The "Current split" item of a group's menu; nil unless the group is a pane of a split.
    func currentSplitItem(for group: TabGroup) -> NSMenuItem? {
        guard let menu = currentSplitMenu(for: group) else { return nil }
        let item = makeCurrentSplitItem()
        item.submenu = menu
        return item
    }

    /// The "Current split" item without its submenu.
    func makeCurrentSplitItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Current split", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: nil)
        return item
    }

    /// The menu of the split that directly contains `group`: a pane is added before or after the
    /// group, and swaps are with its neighbors. nil unless the group is a pane of a split.
    func currentSplitMenu(for group: TabGroup) -> NSMenu? {
        guard let (split, index) = splitContaining(group) else { return nil }
        let hasPrevious = index > 0
        let hasNext = index < split.children.count - 1
        var swaps: [(title: String, index: Int)] = []
        if hasPrevious && hasNext {
            let sideBySide = split.orientation == .horizontal
            swaps = [(sideBySide ? "Swap with Left Pane" : "Swap with Pane Above", index - 1),
                     (sideBySide ? "Swap with Right Pane" : "Swap with Pane Below", index)]
        } else if hasPrevious || hasNext {
            swaps = [("Swap Panes", hasNext ? index : index - 1)]
        }
        let kind = paneKind(in: split)
        return buildSplitMenu(for: split, adds: [("Add \(kind) Before", index), ("Add \(kind) After", index + 1)],
                              swaps: swaps)
    }

    /// The menu of the divider after the pane at `index`, acting on the two panes beside it.
    func dividerMenu(for split: SplitNode, after index: Int) -> NSMenu {
        buildSplitMenu(for: split, adds: [("Add \(paneKind(in: split))", index + 1)],
                       swaps: [("Swap Panes", index)])
    }

    /// The menu of a split as a whole. Only a split of two panes offers a swap: in a larger one
    /// nothing says which two.
    func splitMenu(for split: SplitNode) -> NSMenu {
        buildSplitMenu(for: split, adds: [("Add \(paneKind(in: split))", split.children.count)],
                       swaps: split.children.count == 2 ? [("Swap Panes", 0)] : [])
    }

    /// What a pane of `split` is called in its menu.
    private func paneKind(in split: SplitNode) -> String {
        split.orientation == .horizontal ? "Column" : "Row"
    }

    /// `adds` are the places a pane can be added at, and `swaps` the first of each pair to swap.
    private func buildSplitMenu(for split: SplitNode, adds: [(title: String, slot: Int)],
                                swaps: [(title: String, index: Int)]) -> NSMenu {
        let sideBySide = split.orientation == .horizontal
        let menu = NSMenu()
        // Keep Make Panes Equal's own disabled state instead of auto-enabling.
        menu.autoenablesItems = false
        menu.addIdentityHeader(MenuIdentity.split)

        @discardableResult
        func add(_ title: String, symbol: String, _ command: SplitMenuAction.Command) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: #selector(performSplitMenuAction(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = SplitMenuAction(split: split, command: command)
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(item)
            return item
        }

        for place in adds {
            add(place.title, symbol: "plus.rectangle", .addPane(at: place.slot))
        }
        for swap in swaps {
            add(swap.title, symbol: sideBySide ? "arrow.left.arrow.right" : "arrow.up.arrow.down",
                .swapPanes(at: swap.index))
        }
        add("Make Panes Equal", symbol: "equal.square", .makeEven).isEnabled = !split.isEven
        menu.addItem(.separator())
        add("Wrap in Group", symbol: "square.on.square", .wrap)

        installMenuHoverHighlight(on: menu)
        return menu
    }

    // MARK: - Highlight

    /// The area `action` affects, in window coordinates, and what to draw in it; nil when the
    /// split isn't on screen (the Layout Tree also lists those inside unselected tabs).
    func highlight(for action: SplitMenuAction) -> (frameInWindow: CGRect, mode: PaneHighlightMode?)? {
        let split = action.split
        switch action.command {
        case .addPane(let slot):
            guard let frame = frameInWindow(of: split.children) else { return nil }
            return (frame, .panes(split.orientation, ratios: split.ratios(insertingAt: slot), added: slot))
        case .swapPanes(let index):
            guard split.children.indices.contains(index + 1), split.ratios.indices.contains(index + 1),
                  let frame = frameInWindow(of: Array(split.children[index...index + 1])) else { return nil }
            let pair = SplitNode.normalize(Array(split.ratios[index...index + 1]), count: 2)
            return (frame, .swap(split.orientation, ratios: pair))
        case .makeEven:
            guard let frame = frameInWindow(of: split.children) else { return nil }
            return (frame, .panes(split.orientation,
                                  ratios: SplitNode.normalize(nil, count: split.children.count)))
        case .wrap:
            guard let frame = frameInWindow(of: split.children) else { return nil }
            return (frame, nil)
        }
    }

    /// The area neighboring panes cover together, in window coordinates; nil unless all of it is
    /// on screen, since a hidden group's measured frame is stale.
    private func frameInWindow(of panes: [PaneNode]) -> CGRect? {
        let groups = panes.flatMap(\.tiledGroups)
        let visible = Set((visibleLeafGroups + visibleContainerGroups).map(\.id))
        guard let first = groups.first,
              groups.allSatisfy({ visible.contains($0.id) && $0.frameInWindow != .zero }) else { return nil }
        return groups.dropFirst().reduce(first.frameInWindow) { $0.union($1.frameInWindow) }
    }

    // MARK: - Actions

    @objc private func performSplitMenuAction(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? SplitMenuAction else { return }
        let split = action.split
        switch action.command {
        case .addPane(let slot): addPane(to: split, at: slot)
        case .swapPanes(let index): swapPanes(in: split, at: index)
        case .makeEven: resizePanes(of: split, to: nil)
        case .wrap: wrapSplit(split)
        }
    }

    /// Swap the pane at `index` with the one after it. Each keeps its size.
    func swapPanes(in split: SplitNode, at index: Int) {
        split.swapChildren(at: index)
        commitLayoutChange()
        sessionLog("WindowController: swapped panes \(index) and \(index + 1)")
    }

    /// Size the panes of `split` in proportion to `ratios`, or equally when nil.
    func resizePanes(of split: SplitNode, to ratios: [Double]?) {
        split.ratios = SplitNode.normalize(ratios, count: split.children.count)
        // The session watches groups, not splits (`observeGroups`), and this changes only the split.
        SessionManager.shared.markDirty()
    }

    /// Add a focused blank pane to `split` at `slot`. All its panes make room (see
    /// `SplitNode.ratios(insertingAt:)`), and closing the new pane gives the space back.
    @discardableResult
    func addPane(to split: SplitNode, at slot: Int) -> TabGroup {
        let neighbor = split.children[max(slot - 1, 0)].tiledGroups.last ?? activeGroup
        let newGroup = blankGroup(matching: neighbor)
        split.insertChild(.group(newGroup), at: slot)
        commitLayoutChange()
        activeGroupID = newGroup.id
        sessionLog("WindowController: added a pane to a \(split.orientation) split")
        return newGroup
    }
}
