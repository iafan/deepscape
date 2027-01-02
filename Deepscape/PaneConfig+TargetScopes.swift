//
//  PaneConfig+TargetScopes.swift
//  Deepscape
//
//  A copied layout (duplicate, paste, import) gets fresh named-target scopes, so a copy never
//  takes over the original's target panes (see `NamedTarget`). One mapping spans the whole
//  copy: an opener copied together with its targets keeps driving the copies, while a target
//  copied without its opener lands in a scope no pane opens — an ordinary tab. Moves (drag,
//  detach, session restore) don't come through here, so they keep their links.
//

import Foundation

extension PaneConfig {
    /// This layout with every target scope replaced through `fresh`, which maps each old scope
    /// to its new one and grows as new scopes are met — pass the same map across the windows
    /// of one copy.
    func withFreshTargetScopes(_ fresh: inout [String: String]) -> PaneConfig {
        withFreshTargetScopes(&fresh) { _ in TargetScope.mint() }
    }

    /// As above, with the new scopes made by `mint`, given how many there are so far.
    func withFreshTargetScopes(_ fresh: inout [String: String], mint: (Int) -> String) -> PaneConfig {
        switch self {
        case .surface(var surface):
            surface.targetScope = surface.targetScope.map { Self.freshScope(for: $0, in: &fresh, mint: mint) }
            if let target = surface.target {
                surface.target?.scope = Self.freshScope(for: target.scope, in: &fresh, mint: mint)
            }
            return .surface(surface)
        case .split(var split):
            split.children = split.children.map { $0.withFreshTargetScopes(&fresh, mint: mint) }
            return .split(split)
        case .group(var group):
            group.children = group.children.map { $0.withFreshTargetScopes(&fresh, mint: mint) }
            return .group(group)
        }
    }

    private static func freshScope(for old: String, in fresh: inout [String: String],
                                   mint: (Int) -> String) -> String {
        if let new = fresh[old] { return new }
        let new = mint(fresh.count)
        fresh[old] = new
        return new
    }
}
