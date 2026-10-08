//
//  HintNavigating.swift
//  Deepscape
//
//  One surface's side of keyboard hint navigation (leader `n`), as `LeaderKeyManager+HintNavigation`
//  drives it: paint labels on the surface's targets, filter them by the letters typed, and
//  activate the one a complete label names. Each surface kind conforms with its own way of
//  finding and painting targets (`HintNavigationController` for a browser tab,
//  `TerminalHintController` for a terminal); the labels themselves come from `HintLabels`, so
//  every surface uses the same alphabet.
//

import Foundation

protocol HintNavigating: AnyObject {
    /// Called when a target is activated, so the leader layer can pop back to its base. Set by
    /// `LeaderKeyManager+HintNavigation` on each `enter`.
    var onActivate: (() -> Void)? { get set }

    /// Called with a link's URL when it is activated with the alternate action (see `type`) and
    /// the surface's alternate is to open it in a new tab. Set alongside `onActivate`; a surface
    /// whose alternate needs no help from the window may ignore it.
    var onOpenInNewTab: ((URL) -> Void)? { get set }

    /// Paint labels on every target and report how many there are (0 = nothing to hint, so the
    /// leader layer drops straight back off).
    func enter(completion: @escaping (Int) -> Void)

    /// Feed one typed letter. A letter that matches no label is ignored; once a single label
    /// survives, its target activates. `alternate` is the modifier state of this keystroke (the
    /// `hintShift` layer), so the label-completing letter picks the surface's alternate action.
    func type(_ letter: String, alternate: Bool)

    /// Delete the last typed letter and re-filter.
    func backspace()

    /// Remove every label and end the session (Esc / leader key released / `n` again).
    func exit()
}

extension HintNavigating {
    /// How long a surface's content must stay still after it moves — a scroll, new output, a
    /// resize — before its targets are collected and labelled again. The badges hide as soon as
    /// it moves, since they no longer line up with their targets.
    static var settleInterval: TimeInterval { 0.2 }
}
