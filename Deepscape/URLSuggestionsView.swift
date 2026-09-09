//
//  URLSuggestionsView.swift
//  Deepscape
//
//  The predictive-lookup popup shown under the URL bar: a context-menu-style list of
//  remembered locations matching what's typed, ranked by use.
//
//  Purely presentational (the usual dumb/business split): it takes the already-ranked
//  entries, the highlighted row, and plain colors — no history access, no theme
//  resolution — and reports intent through closures. The live wiring (querying a
//  `URLHistoryProviding`, driving keyboard selection) lives in `URLBarView`; a hardcoded
//  provider drives the same view in the DeepscapePreview target.
//

import SwiftUI

/// A dropdown of ranked history suggestions. Given entries + which row is highlighted, it
/// draws the menu and calls back on hover / click; it never fetches or ranks anything.
struct URLSuggestionsView: View {
    /// Ranked entries to show, best first. When empty the view renders nothing.
    var entries: [URLHistoryEntry]
    /// Index of the keyboard-highlighted row, or nil when none is (mouse-driven use).
    var selectedIndex: Int?
    /// Foreground / background colors, passed in so the popup matches its host's theme
    /// without depending on the theme system (keeps the view previewable in isolation).
    var fg: Color
    var bg: Color
    var font: Font
    /// A row was hovered — the host updates the highlighted index to follow the mouse.
    var onHover: (Int) -> Void
    /// A row was chosen (click or Return on the highlight) — the host navigates to its URL.
    var onSelect: (URLHistoryEntry) -> Void

    var body: some View {
        if entries.isEmpty {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    row(entry, isSelected: index == selectedIndex)
                        .contentShape(Rectangle())
                        .onHover { if $0 { onHover(index) } }
                        .onTapGesture { onSelect(entry) }
                }
            }
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(bg)
                    .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(fg.opacity(0.12), lineWidth: 1)
            )
        }
    }

    /// One suggestion row: title (or the URL when untitled) with the URL dimmed beside it,
    /// and the hit count trailing. The highlighted row gets a subtle fill.
    private func row(_ entry: URLHistoryEntry, isSelected: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 11))
                .foregroundStyle(fg.opacity(0.4))
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1) {
                Text(displayTitle(entry))
                    .font(font)
                    .foregroundStyle(fg.opacity(0.9))
                    .lineLimit(1)
                Text(displayURL(entry.url))
                    .font(.system(size: 11))
                    .foregroundStyle(fg.opacity(0.5))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if entry.hitCount > 1 {
                Text("\(entry.hitCount)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(fg.opacity(0.4))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(fg.opacity(0.08)))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(isSelected ? fg.opacity(0.1) : .clear)
                .padding(.horizontal, 4)
        )
    }

    /// The title if the page has one, else the URL sans scheme so the row is never blank.
    private func displayTitle(_ entry: URLHistoryEntry) -> String {
        entry.title.isEmpty ? displayURL(entry.url) : entry.title
    }

    /// The URL rendered without its scheme (and no lone trailing slash), matching how tabs
    /// label untitled pages.
    private func displayURL(_ url: URL) -> String {
        var s = url.absoluteString
        if let sep = s.range(of: "://") { s = String(s[sep.upperBound...]) }
        if s.hasSuffix("/") { s.removeLast() }
        return s
    }
}

#if DEBUG
/// A hardcoded provider so the view can be exercised in Xcode previews and the
/// DeepscapePreview target without a database. Ranks through the shared ranker, so it
/// behaves exactly like the real store.
final class SampleURLHistoryProvider: URLHistoryProviding {
    private let entries: [URLHistoryEntry]

    init(entries: [URLHistoryEntry] = SampleURLHistoryProvider.defaults) {
        self.entries = entries
    }

    func suggestions(for query: String, limit: Int) -> [URLHistoryEntry] {
        URLHistoryRanker.rank(entries, query: query, limit: limit)
    }

    static let defaults: [URLHistoryEntry] = {
        let now = Date()
        func e(_ url: String, _ title: String, hits: Int, daysAgo: Double) -> URLHistoryEntry {
            URLHistoryEntry(
                url: URL(string: url)!,
                title: title,
                addedAt: now.addingTimeInterval(-86_400 * 30),
                lastVisited: now.addingTimeInterval(-86_400 * daysAgo),
                hitCount: hits
            )
        }
        return [
            e("https://www.youtube.com/", "YouTube", hits: 142, daysAgo: 0.1),
            e("https://github.com/", "GitHub", hits: 98, daysAgo: 0.2),
            e("https://news.ycombinator.com/", "Hacker News", hits: 61, daysAgo: 1),
            e("https://www.google.com/", "Google", hits: 210, daysAgo: 0.05),
            e("https://mail.google.com/", "Gmail", hits: 88, daysAgo: 0.3),
            e("https://www.yelp.com/", "Yelp", hits: 12, daysAgo: 4),
            e("https://developer.apple.com/documentation/", "Apple Developer Documentation", hits: 33, daysAgo: 2),
            e("https://gist.github.com/", "GitHub Gist", hits: 7, daysAgo: 6),
        ]
    }()
}
#endif
