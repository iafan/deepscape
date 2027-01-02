//
//  NewTabSearchField.swift
//  Deepscape
//
//  The tab type selector's search for an app or a reusable layout: a field that takes focus as it
//  appears, with the matching names in a dropdown under it. Editing state lives in the
//  `NewTabSearchModel` it's handed.
//

import SwiftUI

struct NewTabSearchField: View {
    @ObservedObject var model: NewTabSearchModel
    var fg: Color
    var bg: Color
    var onPick: (NewTabSearchModel.Kind, String) -> Void
    /// Esc: close the search and hand keyboard focus back to the selector.
    var onCancel: () -> Void

    /// How long the search takes to appear: the selector fades the field in over it, and the
    /// dropdown fades in alongside.
    static let fadeIn: TimeInterval = 0.2

    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(model.kind == .app ? "Search apps" : "Search layouts", text: $model.query)
            .textFieldStyle(.plain)
            .singleLineInput($model.query)
            .font(.system(size: 13, weight: .light))
            .foregroundStyle(fg.opacity(0.8))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(fg.opacity(0.06)))
            .focused($isFocused)
            .background(FocusGrabber(isFocused: $isFocused))
            .background(
                SuggestionsAnchor(isVisible: isFocused && model.isOpen, fadeIn: Self.fadeIn) {
                    NewTabSuggestionsView(
                        kind: model.kind,
                        names: model.matches,
                        emptyText: emptyText,
                        selectedIndex: model.selectedIndex,
                        fg: fg,
                        bg: bg,
                        onHover: { model.hover($0) },
                        onSelect: { onPick(model.kind, $0) }
                    )
                }
            )
            // The search stays open only while its field has focus: with focus back on the
            // selector, its keys (B, T) would act behind an open search.
            .onChange(of: isFocused) { _, focused in
                if !focused { model.close() }
            }
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                // Modified arrows move the caret or select text. Arrow keys always carry
                // `.numericPad` and `.function`, so `isEmpty` can't tell them apart.
                guard press.modifiers.isDisjoint(with: [.shift, .option, .command, .control]) else {
                    return .ignored
                }
                model.moveSelection(press.key == .upArrow ? -1 : 1)
                return .handled
            }
            .onKeyPress(.escape) {
                onCancel()
                return .handled
            }
            .onSubmit {
                if let name = model.selectedName { onPick(model.kind, name) }
            }
    }

    private var emptyText: String {
        switch model.kind {
        case .app: model.hasNames ? "No matching apps" : "No apps installed"
        case .layout: model.hasNames ? "No matching layouts" : "No saved layouts"
        }
    }
}
