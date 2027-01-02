//
//  PaneConfig+Claims.swift
//  Deepscape
//
//  A tab's claims (`TabClaims`) in its layout. The session keeps them as an open tab has them: its
//  `syncFile`, its `portBase`, and addresses with the real port numbers. A layout file can be opened
//  anywhere, so it has no `syncFile`, and `ownPorts` and macros (`PortMacros`) in place of numbers.
//  Commands read the same in both, since the shell expands the variables.
//

import Foundation

extension PaneConfig {
    /// This tab with its claims settled. Every tab is built through here, so that before anything in it
    /// starts, ports another program has taken are replaced, and what its file may not start by itself
    /// is held back. `current` has the claims of the tab it updates, which it keeps.
    func settlingClaims(current: TabClaims = TabClaims()) -> PaneConfig {
        var claims = tabNode.claims
        if let file = claims.syncFile, file != current.syncFile, LayoutSync.shared.openTab(for: file) != nil {
            claims.syncFile = nil
        }
        // Claims don't nest: ports wanted inside a tab kept in a file are that tab's.
        let wantsPorts = claims.portBase != nil || tabNode.ownPorts == true
            || claims.syncFile != nil && children.contains(where: \.wantsPorts)
        claims.portBase = wantsPorts ? current.portBase ?? PortAllocator.shared.take(preferring: claims.portBase) : nil
        guard !claims.isEmpty else { return settingClaims(claims, own: nil) }
        let settled = (claims.portBase.map(usingPorts) ?? strippingClaims()).withClaims(claims)
        guard let file = claims.syncFile else { return settled }
        return SyncedLayout.holding(settled, folder: (file as NSString).deletingLastPathComponent,
                                    approved: SyncedLayoutStore.shared[file]?.approved ?? [])
    }

    /// Whether a tab here, this one or one inside it, has ports of its own.
    var wantsPorts: Bool {
        tabNode.portBase != nil || tabNode.ownPorts == true || children.contains(where: \.wantsPorts)
    }

    /// This open tab's layout with its claims, as the session keeps it.
    func withClaims(_ claims: TabClaims) -> PaneConfig { settingClaims(claims, own: nil) }

    /// This layout for a tab kept in `file`, which had its ports at `portBase` last time.
    func keptIn(_ file: String, portBase: Int?) -> PaneConfig {
        let asked = tabNode.ownPorts == true ? portBase : nil
        return settingClaims(TabClaims(portBase: asked, syncFile: file), own: tabNode.ownPorts)
    }

    /// This layout as part of a tab whose ports start at `base`, with none of its own.
    func usingPorts(_ base: Int) -> PaneConfig {
        withPortMacros().strippingClaims().mappingSurfaces { $0.expandingPortMacros(base: base) }
    }

    /// This layout as a file holds it. `enclosing` is the port base of the open tab around it, whose
    /// ports its addresses can have.
    func withPortMacros(enclosing: Int? = nil) -> PaneConfig {
        let base = tabNode.portBase ?? enclosing
        let node = settingClaims(TabClaims(), own: tabNode.portBase == nil ? tabNode.ownPorts : true)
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
        namesUnclaimedPorts ? settingClaims(tabNode.claims, own: true) : self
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

    /// This layout without any claims, as part of another tab.
    func strippingClaims() -> PaneConfig {
        switch settingClaims(TabClaims(), own: nil) {
        case .surface(let surface):
            return .surface(surface)
        case .split(var split):
            split.children = split.children.map { $0.strippingClaims() }
            return .split(split)
        case .group(var group):
            group.children = group.children.map { $0.strippingClaims() }
            return .group(group)
        }
    }

    private func settingClaims(_ claims: TabClaims, own: Bool?) -> PaneConfig {
        switch self {
        case .surface(var surface):
            (surface.portBase, surface.syncFile, surface.ownPorts) = (claims.portBase, claims.syncFile, own)
            return .surface(surface)
        case .split(var split):
            (split.portBase, split.syncFile, split.ownPorts) = (claims.portBase, claims.syncFile, own)
            return .split(split)
        case .group(var group):
            (group.portBase, group.syncFile, group.ownPorts) = (claims.portBase, claims.syncFile, own)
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
