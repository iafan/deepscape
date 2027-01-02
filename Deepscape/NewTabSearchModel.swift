//
//  NewTabSearchModel.swift
//  Deepscape
//
//  The state of a tab type selector's search for an app or a reusable layout: whether its field is
//  open, what's typed, the matching names and the highlighted one. Owned by the selector's host
//  (`NewTabHostView`), which opens it with a key; drawn by `NewTabSearchField`.
//

import AppKit
import Combine

final class NewTabSearchModel: ObservableObject {
    enum Kind {
        case app
        case layout
    }

    /// What's being searched; it stays as the search closes, for the field fading out.
    @Published private(set) var kind = Kind.app
    @Published private(set) var isOpen = false
    @Published var query = "" {
        didSet { if query != oldValue { refresh() } }
    }
    @Published private(set) var matches: [String] = []
    /// The highlighted row. Return opens it, so there is one whenever anything matches.
    @Published private(set) var selectedIndex: Int?

    /// Lists the names of a kind, read each time the search opens so one added since shows up.
    private let load: (Kind) -> [String]
    private var names: [String] = []
    /// Where the pointer was when the keyboard last changed the list. Rows moving under a
    /// resting pointer report a hover, which must not take the highlight from the keyboard.
    private var restingPointer: NSPoint?

    init(load: @escaping (Kind) -> [String]) {
        self.load = load
    }

    /// Whether there's anything of this kind to find.
    var hasNames: Bool { !names.isEmpty }

    var selectedName: String? {
        guard let selectedIndex, matches.indices.contains(selectedIndex) else { return nil }
        return matches[selectedIndex]
    }

    func open(_ kind: Kind) {
        guard !isOpen else { return }
        self.kind = kind
        names = load(kind)
        query = ""
        refresh()
        isOpen = true
    }

    func close() {
        if isOpen { isOpen = false }
    }

    /// Move the highlight by `delta`, wrapping at the ends.
    func moveSelection(_ delta: Int) {
        guard !matches.isEmpty else { return }
        restingPointer = NSEvent.mouseLocation
        selectedIndex = ((selectedIndex ?? 0) + delta + matches.count) % matches.count
    }

    func hover(_ index: Int) {
        guard NSEvent.mouseLocation != restingPointer else { return }
        selectedIndex = index
    }

    private func refresh() {
        restingPointer = NSEvent.mouseLocation
        matches = names.filter { $0.matchesWordStarts(of: query) }
        selectedIndex = matches.isEmpty ? nil : 0
    }
}
