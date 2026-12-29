//
//  AppSearchField.swift
//  Deepscape
//
//  The tab type selector's app search: a field that takes focus as it appears, with the matching
//  apps in a dropdown under it. Editing state lives in the `AppSearchModel` it's handed.
//

import SwiftUI

struct AppSearchField: View {
    @ObservedObject var model: AppSearchModel
    var fg: Color
    var bg: Color
    var onOpenApp: (String) -> Void
    /// Esc: close the search and hand keyboard focus back to the selector.
    var onCancel: () -> Void

    /// How long the search takes to appear: the selector fades the field in over it, and the
    /// dropdown fades in alongside.
    static let fadeIn: TimeInterval = 0.2

    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("Search apps", text: $model.query)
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
                    AppSuggestionsView(
                        apps: model.matches,
                        emptyText: model.hasApps ? "No matching apps" : "No apps installed",
                        selectedIndex: model.selectedIndex,
                        fg: fg,
                        bg: bg,
                        onHover: { model.hover($0) },
                        onSelect: onOpenApp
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
                if let app = model.selectedApp { onOpenApp(app) }
            }
    }
}
