//
//  TabBar.swift
//  Deepscape
//

import SwiftUI

struct TabBar: View {
    enum ItemContent {
        case text(String)
        case image(systemName: String)
    }

    struct Item {
        var content: ItemContent
    }

    var style: ToolbarStyle
    var items: [Item]
    var selectedIndex: Int?
    var onSelect: (Int) -> Void
    var onReselect: ((Int) -> Void)?

    private var fontSize: CGFloat {
        switch style {
        case .large: 15
        case .compact: 13
        case .tiny: 12
        }
    }

    private var verticalPadding: CGFloat {
        switch style {
        case .large: 5
        case .compact: 4
        case .tiny: 3
        }
    }

    private var horizontalPadding: CGFloat {
        switch style {
        case .large: 14
        case .compact: 12
        case .tiny: 10
        }
    }

    var body: some View {
        HStack(spacing: 1) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                let isSelected = index == selectedIndex
                Button(action: {
                    if isSelected {
                        onReselect?(index)
                    } else {
                        onSelect(index)
                    }
                }) {
                    Group {
                        switch item.content {
                        case .text(let title):
                            Text(title)
                        case .image(let name):
                            Image(systemName: name)
                        }
                    }
                    .font(.system(size: fontSize, weight: .light))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .padding(.horizontal, horizontalPadding)
                    .padding(.vertical, verticalPadding)
                    .background(
                        isSelected
                            ? Capsule().fill(.white.opacity(0.1))
                            : nil
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(1)
        .background(Capsule().fill(.white.opacity(0.06)))
    }
}

#Preview {
    let items: [TabBar.Item] = [
        .init(content: .text("YouTube")),
        .init(content: .text("Reddit")),
        .init(content: .text("Hacker News")),
    ]
    let emptyItems: [TabBar.Item] = [
        .init(content: .image(systemName: "plus")),
    ]
    VStack(spacing: 40) {
        ForEach(ToolbarStyle.allCases, id: \.self) { style in
            VStack(spacing: 4) {
                Text(style.rawValue.capitalized)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TabBar(
                    style: style,
                    items: items,
                    selectedIndex: 0,
                    onSelect: { _ in }
                )
            }
        }
        VStack(spacing: 4) {
            Text("Empty")
                .font(.caption)
                .foregroundStyle(.secondary)
            TabBar(
                style: .large,
                items: emptyItems,
                onSelect: { _ in }
            )
        }
    }
    .padding(40)
    .frame(width: 500)
    .preferredColorScheme(.dark)
}
