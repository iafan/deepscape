//
//  AppSuggestionsView.swift
//  Deepscape
//
//  The dropdown under the New Tab chooser's app search (`AppSearchField`): app names, or
//  a note when there are none to show. Purely presentational, like `URLSuggestionsView`.
//

import SwiftUI

struct AppSuggestionsView: View {
    var apps: [String]
    var emptyText: String
    var selectedIndex: Int?
    var fg: Color
    var bg: Color
    var onHover: (Int) -> Void
    var onSelect: (String) -> Void

    private struct Item: Identifiable { let id: String }

    var body: some View {
        if apps.isEmpty {
            Text(emptyText)
                .font(.system(size: 13, weight: .light))
                .foregroundStyle(fg.opacity(0.5))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .suggestionsPanel(fg: fg, bg: bg)
        } else {
            SuggestionsList(items: apps.map(Item.init), selectedIndex: selectedIndex, fg: fg, bg: bg,
                            scrolling: (rowHeight: 28, visibleRows: 8),
                            onHover: onHover, onSelect: { onSelect($0.id) }) { app in
                Image(systemName: "puzzlepiece")
                    .font(.system(size: 11))
                    .foregroundStyle(fg.opacity(0.4))
                    .frame(width: 16)
                Text(app.id)
                    .font(.system(size: 13, weight: .light))
                    .foregroundStyle(fg.opacity(0.9))
                    .lineLimit(1)
            }
        }
    }
}
