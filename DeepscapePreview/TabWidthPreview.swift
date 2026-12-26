//
//  TabWidthPreview.swift
//  DeepscapePreview
//
//  A standalone harness for the tab strip's width holding (`TabWidthStabilizer`): buttons change
//  one tab's caption (a burst, like a redirect chain) and/or its mic/camera/audio glyphs, so you
//  can watch a caption resize the pill at once while a glyph change holds its width for the
//  settle delay — longer while the pointer is over the strip. Closing a tab checks the X stays
//  put to aim at. (In the app, a browser tab's title is also debounced before it gets here.)
//

import SwiftUI

struct TabWidthPreview: View {
    private struct PreviewTab {
        let id = UUID()
        var title: String
        var statuses: [String] = []
    }

    /// A redirect chain's successive titles — short, long, and in between — ending on the page's
    /// real title.
    private static let redirectTitles = [
        "Loading…",
        "accounts.example.com",
        "Sign in — Example Accounts",
        "Redirecting…",
        "oauth.example.com/authorize?client_id=deepscape&scope=openid",
        "app.example.com",
        "Inbox (3) — Example Mail",
    ]
    private static let mediaSymbols = ["mic.fill", "video.fill", "speaker.wave.2.fill"]

    /// The strip's starting tabs, fresh ids each call (so Reset also resets their held widths).
    private static func initialTabs() -> [PreviewTab] {
        ["YouTube", "Example Mail", "Hacker News", "Docs"].map { PreviewTab(title: $0) }
    }

    @State private var tabs: [PreviewTab] = initialTabs()
    @State private var selectedIndex: Int? = 1
    @State private var targetIndex = 1
    @State private var style: TabBar.Style = .compact
    @State private var scheme: ColorScheme = .dark
    /// The running burst; replaced (cancelling the old one) when a new burst starts.
    @State private var burst: Task<Void, Never>?
    /// Where the next redirect step reads from `redirectTitles`; advancing across clicks makes
    /// each burst land on a caption other than the one it started from.
    @State private var titleCursor = 0
    /// Which subset of `mediaSymbols` (a bitmask, 0…7) the next icon change shows.
    @State private var iconMask = 1
    @State private var burstStatus = "Idle"

    /// The step between caption changes in a burst.
    private let stepInterval: Duration = .milliseconds(150)
    /// Caption changes per redirect-chain click.
    private let redirectSteps = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("TabBar — held tab widths").font(.headline)

            HStack(spacing: 16) {
                Picker("Scheme", selection: $scheme) {
                    Text("Dark").tag(ColorScheme.dark)
                    Text("Light").tag(ColorScheme.light)
                }
                .pickerStyle(.segmented)
                .frame(width: 160)
                Picker("Style", selection: $style) {
                    ForEach(TabBar.Style.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                .frame(width: 160)
                Picker("Target tab", selection: $targetIndex) {
                    ForEach(tabs.indices, id: \.self) { Text(tabs[$0].title).tag($0) }
                }
                .frame(width: 260)
            }

            TabBar(
                style: style,
                items: tabs.map { tab in
                    .init(content: .text(tab.title),
                          trailingStatuses: tab.statuses.map { .init(glyph: .symbol($0), surfaceID: tab.id) },
                          id: tab.id)
                },
                selectedIndex: selectedIndex,
                fgColor: scheme == .dark ? .white : Color(white: 0.15),
                headingColor: scheme == .dark ? .white : Color(white: 0.05),
                backgroundColor: background,
                selectionColor: .orange,
                animateSelection: true,
                onSelect: { selectedIndex = $0 },
                closeableTabs: Set(tabs.indices),
                onClose: close,
                onStatusClick: { _ in }
            )
            .frame(height: 44)
            .background(Color.secondary.opacity(0.08))

            HStack(spacing: 12) {
                Button("Redirect chain") { startBurst(captionSteps: redirectSteps, changesIcons: false) }
                Button("Change media icons") { startBurst(captionSteps: 0, changesIcons: true) }
                Button("Both") { startBurst(captionSteps: redirectSteps, changesIcons: true) }
                Button("Single caption change") { startBurst(captionSteps: 1, changesIcons: false) }
                Button("Add tab") { tabs.append(.init(title: "New Tab")) }
                Button("Reset", action: reset)
            }
            Text(burstStatus)
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(.secondary)
            Text("A caption change resizes the tab at once. A change of media icons alone holds its width until the icons have been unchanged for \(Int(TabWidthStabilizer.settleDelay)) s; keep the pointer over the strip to postpone that resize until it leaves.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer()
        }
        .padding(16)
        .frame(width: 820, height: 460, alignment: .topLeading)
        .background(background)
        .environment(\.colorScheme, scheme)
    }

    private var background: Color { scheme == .dark ? Color(white: 0.12) : Color(white: 0.95) }

    /// Changes the target tab's caption `captionSteps` times, `stepInterval` apart, continuing
    /// through `redirectTitles` from the previous click, and — with `changesIcons` — switches its
    /// glyphs once, on the first step. A glyph-only change then counts down to its settle (a
    /// caption change resizes the tab at once, taking any held glyph change with it).
    private func startBurst(captionSteps: Int, changesIcons: Bool) {
        burst?.cancel()
        let id = tabs.indices.contains(targetIndex) ? tabs[targetIndex].id : nil
        let steps = max(captionSteps, changesIcons ? 1 : 0)
        burst = Task { @MainActor in
            for step in 0..<steps {
                guard !Task.isCancelled, let index = tabs.firstIndex(where: { $0.id == id }) else { return }
                burstStatus = "Changing… step \(step + 1) of \(steps)"
                if step < captionSteps {
                    tabs[index].title = Self.redirectTitles[titleCursor % Self.redirectTitles.count]
                    titleCursor += 1
                }
                if changesIcons, step == 0 {
                    tabs[index].statuses = Self.mediaSymbols.enumerated()
                        .filter { iconMask & (1 << $0.offset) != 0 }.map(\.element)
                    // Step through every subset, so each click both adds and removes glyphs.
                    iconMask = (iconMask + 3) % 8
                }
                if step < steps - 1 { try? await Task.sleep(for: stepInterval) }
            }
            guard !Task.isCancelled else { return }
            guard captionSteps == 0 else { burstStatus = "Idle"; return }
            let settle = Date().addingTimeInterval(TabWidthStabilizer.settleDelay)
            while !Task.isCancelled, Date() < settle {
                burstStatus = String(format: "Holding — resize due in %.1f s (later if the pointer is over the strip)",
                                     settle.timeIntervalSinceNow)
                try? await Task.sleep(for: .milliseconds(100))
            }
            if !Task.isCancelled { burstStatus = "Idle" }
        }
    }

    private func close(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        tabs.remove(at: index)
        if let selected = selectedIndex, selected >= tabs.count { selectedIndex = tabs.isEmpty ? nil : tabs.count - 1 }
        targetIndex = min(targetIndex, max(tabs.count - 1, 0))
    }

    private func reset() {
        burst?.cancel()
        burstStatus = "Idle"
        tabs = Self.initialTabs()
        selectedIndex = 1
        targetIndex = 1
    }
}

#Preview {
    TabWidthPreview()
}
