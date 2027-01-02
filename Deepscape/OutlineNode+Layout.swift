//
//  OutlineNode+Layout.swift
//  Deepscape
//
//  How the parts of a layout look in an outline, whether they're live (the Layout Tree window) or in a
//  layout being saved (`ReusableLayout.outline`).
//

import AppKit

extension OutlineNode {
    static func split(id: String, orientation: PaneOrientation, children: [OutlineNode],
                      menu: (() -> NSMenu?)? = nil) -> OutlineNode {
        let isVertical = orientation == .vertical
        return OutlineNode(
            id: id, label: "Split · \(isVertical ? "Vertical" : "Horizontal")",
            icon: .symbol(isVertical ? "rectangle.split.1x2" : "rectangle.split.2x1"),
            detail: "\(children.count) panes", children: children, menu: menu
        )
    }

    /// A group; its children are its tabs.
    static func group(id: String, isToolbarHidden: Bool, children: [OutlineNode],
                      activate: (() -> Void)? = nil, menu: (() -> NSMenu?)? = nil) -> OutlineNode {
        OutlineNode(
            id: id, label: "Group", icon: .symbol("rectangle.stack"),
            detail: "\(children.count) tab\(children.count == 1 ? "" : "s")",
            badge: isToolbarHidden ? "eye.slash" : nil, children: children, activate: activate, menu: menu
        )
    }

    /// A tab is always denoted by the pill icon, whether it holds a single surface or a layout, which
    /// then shows beneath it.
    static func tab(id: String, label: String, detail: String? = nil, accented: Bool = false,
                    children: [OutlineNode], activate: (() -> Void)? = nil,
                    menu: (() -> NSMenu?)? = nil) -> OutlineNode {
        OutlineNode(id: id, label: label, icon: .symbol("capsule"), detail: detail, accented: accented,
                    children: children, activate: activate, menu: menu)
    }
}
