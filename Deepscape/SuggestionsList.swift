//
//  SuggestionsList.swift
//  Deepscape
//
//  The look and mouse handling of a dropdown under a text field: a bordered menu of rows with
//  one highlighted. What a row shows is up to its user — `URLSuggestionsView` and
//  `NewTabSuggestionsView`. Purely presentational; `SuggestionsAnchor` floats it under the field.
//

import SwiftUI

struct SuggestionsList<Item: Identifiable, Row: View>: View {
    var items: [Item]
    /// Index of the highlighted row, or nil when none is.
    var selectedIndex: Int?
    var fg: Color
    var bg: Color
    /// When set, the list is at most this tall and scrolls, keeping the highlighted row in
    /// view. Rows then all take `rowHeight`, since the popup is sized from it.
    var scrolling: (rowHeight: CGFloat, visibleRows: Int)?
    /// A row was hovered — the host updates the highlighted index to follow the mouse.
    var onHover: (Int) -> Void
    var onSelect: (Item) -> Void
    @ViewBuilder var row: (Item) -> Row

    var body: some View {
        Group {
            if let scrolling {
                ScrollViewReader { proxy in
                    ScrollView { rows }
                        .frame(height: scrolling.rowHeight * CGFloat(min(items.count, scrolling.visibleRows)))
                        .onChange(of: selectedIndex) { _, index in
                            guard let index, items.indices.contains(index) else { return }
                            proxy.scrollTo(items[index].id)
                        }
                }
            } else {
                rows
            }
        }
        .padding(.vertical, 4)
        .suggestionsPanel(fg: fg, bg: bg)
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                HStack(spacing: 8) {
                    row(item)
                    Spacer(minLength: 8)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .frame(height: scrolling?.rowHeight)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(index == selectedIndex ? fg.opacity(0.1) : .clear)
                        .padding(.horizontal, 4)
                )
                .contentShape(Rectangle())
                .onHover { if $0 { onHover(index) } }
                .onTapGesture { onSelect(item) }
            }
        }
    }
}

extension View {
    /// The dropdown's filled and bordered background. Its shadow is the panel's own (see
    /// `SuggestionsAnchor`): the panel is exactly this size, so one drawn here would be cut off
    /// at its edges, leaving dark squares behind the rounded corners.
    func suggestionsPanel(fg: Color, bg: Color) -> some View {
        background(
            RoundedRectangle(cornerRadius: 8)
                .fill(bg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(fg.opacity(0.12), lineWidth: 1)
        )
    }
}
