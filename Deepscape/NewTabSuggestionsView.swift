//
//  NewTabSuggestionsView.swift
//  Deepscape
//
//  The dropdown under the tab type selector's search (`NewTabSearchField`): names of apps
//  or layouts, or a note when there are none to show. Purely presentational, like `URLSuggestionsView`.
//

import SwiftUI

struct NewTabSuggestionsView: View {
    var kind: NewTabSearchModel.Kind
    var names: [String]
    var emptyText: String
    var selectedIndex: Int?
    var fg: Color
    var bg: Color
    var onHover: (Int) -> Void
    var onSelect: (String) -> Void

    @ViewBuilder private var glyph: some View {
        switch kind {
        case .app: AppGlyph(size: 12)
        case .layout: Image(systemName: "rectangle.3.group").font(.system(size: 11))
        }
    }

    private struct Item: Identifiable { let id: String }

    var body: some View {
        if names.isEmpty {
            Text(emptyText)
                .font(.system(size: 13, weight: .light))
                .foregroundStyle(fg.opacity(0.5))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .suggestionsPanel(fg: fg, bg: bg)
        } else {
            SuggestionsList(items: names.map(Item.init), selectedIndex: selectedIndex, fg: fg, bg: bg,
                            scrolling: (rowHeight: 28, visibleRows: 8),
                            onHover: onHover, onSelect: { onSelect($0.id) }) { item in
                glyph
                    .foregroundStyle(fg.opacity(0.4))
                    .frame(width: 16)
                Text(item.id)
                    .font(.system(size: 13, weight: .light))
                    .foregroundStyle(fg.opacity(0.9))
                    .lineLimit(1)
            }
        }
    }
}
