//
//  TabClaims.swift
//  Deepscape
//

import Foundation

/// What a tab has for itself, for everything in it: two tabs can't share any of it, so it isn't
/// copied with the tab, and a tab with claims can't be inside another. Belongs to the tab's slot,
/// like its style, so splitting the tab keeps it around both halves.
struct TabClaims: Equatable {
    /// The first of the block of ports assigned to the tab (`PortAllocator`), when its layout asks
    /// for ports.
    var portBase: Int?
    /// The file the tab's layout is kept in (`LayoutSync`), as a full path.
    var syncFile: String?

    var isEmpty: Bool { portBase == nil && syncFile == nil }
}
