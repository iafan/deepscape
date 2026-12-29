//
//  AppSearchModel.swift
//  Deepscape
//
//  The state of a tab type selector's app search: whether its field is open, what's typed, the
//  matching apps and the highlighted one. Owned by the selector's host (`NewTabHostView`), which
//  opens it with a key; drawn by `AppSearchField`.
//

import AppKit
import Combine

final class AppSearchModel: ObservableObject {
    @Published private(set) var isOpen = false
    @Published var query = "" {
        didSet { if query != oldValue { refresh() } }
    }
    @Published private(set) var matches: [String] = []
    /// The highlighted row. Return opens it, so there is one whenever anything matches.
    @Published private(set) var selectedIndex: Int?

    /// Lists the installed apps, read each time the search opens so one installed since shows up.
    private let loadApps: () -> [String]
    private var apps: [String] = []
    /// Where the pointer was when the keyboard last changed the list. Rows moving under a
    /// resting pointer report a hover, which must not take the highlight from the keyboard.
    private var restingPointer: NSPoint?

    init(loadApps: @escaping () -> [String]) {
        self.loadApps = loadApps
    }

    var hasApps: Bool { !apps.isEmpty }

    var selectedApp: String? {
        guard let selectedIndex, matches.indices.contains(selectedIndex) else { return nil }
        return matches[selectedIndex]
    }

    func open() {
        guard !isOpen else { return }
        apps = loadApps()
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
        matches = apps.filter { $0.matchesWordStarts(of: query) }
        selectedIndex = matches.isEmpty ? nil : 0
    }
}
