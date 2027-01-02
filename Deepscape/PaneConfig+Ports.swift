//
//  PaneConfig+Ports.swift
//  Deepscape
//
//  Ports in a tab's layout. An open tab and the session have the real ones: the tab's `portBase`,
//  and addresses with its numbers. A layout file has `ownPorts` and macros instead (`PortMacros`).
//  Commands read the same in both, since the shell expands the variables.
//

import Foundation

extension PaneConfig {
    /// This tab with its ports settled, if it has any: those of the tab it updates (`current`), else
    /// its previous block or a new one. Every tab is built through here, so a block taken by
    /// another program in the meantime is replaced before anything in the tab starts.
    func settlingPorts(current: Int? = nil) -> PaneConfig {
        guard tabNode.portBase != nil || tabNode.ownPorts == true else { return self }
        let base = current ?? PortAllocator.shared.take(preferring: tabNode.portBase)
        return usingPorts(base).settingPorts(base: base, own: nil)
    }

    /// This open tab's layout with its port base, as the session keeps it.
    func withPortBase(_ base: Int?) -> PaneConfig { settingPorts(base: base, own: nil) }

    /// This layout as part of a tab whose ports start at `base`, with none of its own.
    func usingPorts(_ base: Int) -> PaneConfig {
        withPortMacros().strippingPorts().mappingSurfaces { $0.expandingPortMacros(base: base) }
    }

    /// This layout as a file holds it. `enclosing` is the port base of the open tab around it, whose
    /// ports its addresses can have.
    func withPortMacros(enclosing: Int? = nil) -> PaneConfig {
        let base = tabNode.portBase ?? enclosing
        let node = tabNode.portBase == nil ? self : settingPorts(base: nil, own: true)
        switch node {
        case .surface(let surface):
            return .surface(base.map { surface.insertingPortMacros(base: $0) } ?? surface)
        case .split(var split):
            split.children = split.children.map { $0.withPortMacros(enclosing: base) }
            return .split(split)
        case .group(var group):
            group.children = group.children.map { $0.withPortMacros(enclosing: base) }
            return .group(group)
        }
    }

    /// This layout, opened as one tab, marked as having its own ports when it names any that no tab
    /// inside it has — as a hand-written file, or the export of a pane from such a tab.
    func claimingPorts() -> PaneConfig {
        namesUnclaimedPorts ? settingPorts(base: nil, own: true) : self
    }

    /// The bases of all the tabs in this layout that have ports.
    var portBases: [Int] {
        (tabNode.portBase.map { [$0] } ?? []) + children.flatMap(\.portBases)
    }

    private var namesUnclaimedPorts: Bool {
        if tabNode.portBase != nil || tabNode.ownPorts == true { return false }
        if case .surface(let surface) = self { return surface.namesPorts }
        return children.contains(where: \.namesUnclaimedPorts)
    }

    private func strippingPorts() -> PaneConfig {
        switch settingPorts(base: nil, own: nil) {
        case .surface(let surface):
            return .surface(surface)
        case .split(var split):
            split.children = split.children.map { $0.strippingPorts() }
            return .split(split)
        case .group(var group):
            group.children = group.children.map { $0.strippingPorts() }
            return .group(group)
        }
    }

    private func settingPorts(base: Int?, own: Bool?) -> PaneConfig {
        switch self {
        case .surface(var surface):
            (surface.portBase, surface.ownPorts) = (base, own)
            return .surface(surface)
        case .split(var split):
            (split.portBase, split.ownPorts) = (base, own)
            return .split(split)
        case .group(var group):
            (group.portBase, group.ownPorts) = (base, own)
            return .group(group)
        }
    }
}

private extension PaneConfig.SurfaceConfig {
    var namesPorts: Bool {
        let texts = [browser?.rawURLString, browser?.rawCurrentURLString, terminal?.command].compactMap { $0 }
            + (args.map { Array($0.values) } ?? [])
            + (terminal?.sendSequence ?? []).compactMap { step in
                if case .text(let text) = step { return text }
                return nil
            }
        return texts.contains(where: PortMacros.isUsed)
    }

    func insertingPortMacros(base: Int) -> Self {
        var surface = self
        if let url = browser?.initialUrl, let text = PortMacros.insert(into: url.absoluteString, base: base) {
            surface.browser?.rawURLString = text
        }
        if let url = browser?.currentUrl, let text = PortMacros.insert(into: url.absoluteString, base: base) {
            surface.browser?.rawCurrentURLString = text
        }
        surface.args = args?.mapValues { PortMacros.insert(into: $0, base: base) ?? $0 }
        return surface
    }

    func expandingPortMacros(base: Int) -> Self {
        var surface = self
        if let raw = browser?.rawURLString {
            surface.browser?.initialUrl = Self.parseURL(PortMacros.expand(in: raw, base: base)).canonicalizedForBrowser
            surface.browser?.rawURLString = nil
        }
        if let raw = browser?.rawCurrentURLString {
            surface.browser?.currentUrl = Self.parseURL(PortMacros.expand(in: raw, base: base))
            surface.browser?.rawCurrentURLString = nil
        }
        surface.args = args?.mapValues { PortMacros.expand(in: $0, base: base) }
        return surface
    }
}
