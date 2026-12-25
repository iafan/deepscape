//
//  ThemedProgressPanel.swift
//  Deepscape
//
//  A small, draggable, informational tool window that reports a title, a live status line, and a
//  progress bar (determinate or indeterminate). Painted with Deepscape's theme colors (not the OS
//  vibrancy) and forced to the preferred light/dark style, the same way the Layout Tree tool window
//  is. Shared by the ad-block recompile overlay (AdBlockUpdateOverlay) and the self-updater's
//  download/install progress — a single source of truth for this panel's look and behavior.
//

import AppKit
import Combine
import SwiftUI

/// Drives the panel's title, status text, and progress bar. `progress` is a 0…1 fraction, or nil for
/// an indeterminate (spinning) phase where there's no per-step count.
@MainActor
final class ProgressPanelModel: ObservableObject {
    @Published var title: String
    @Published var status: String
    @Published var progress: Double?

    init(title: String = "", status: String = "", progress: Double? = nil) {
        self.title = title
        self.status = status
        self.progress = progress
    }
}

@MainActor
final class ThemedProgressPanel {
    private var panel: NSPanel?
    let model = ProgressPanelModel()

    init() {}

    /// Show the panel centered on the main screen with the given title. Idempotent — a second call
    /// while it's already visible just updates the title and keeps it up.
    func show(title: String) {
        model.title = title

        if let panel {
            panel.orderFrontRegardless()
            return
        }

        // A real titled tool window: the system draws proper rounded corners (no square-backing
        // bleed), gives us window chrome to drag by, and lets us just hide the traffic lights.
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 130),
            styleMask: [.titled, .utilityWindow, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isReleasedWhenClosed = false
        p.isFloatingPanel = true
        p.level = .floating
        p.hidesOnDeactivate = false
        p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        // No title, transparent title bar, no traffic-light buttons — just the content.
        p.title = ""
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.isMovableByWindowBackground = true // draggable from anywhere on the panel
        p.standardWindowButton(.closeButton)?.isHidden = true
        p.standardWindowButton(.miniaturizeButton)?.isHidden = true
        p.standardWindowButton(.zoomButton)?.isHidden = true

        // Force Deepscape's preferred light/dark style, like the Layout Tree window, so the themed
        // colors and the progress bar render for the right scheme.
        p.appearance = AppSettings.shared.globalTheme.appearance

        p.contentView = NSHostingView(rootView: ThemedProgressView(model: model))
        p.center()
        p.orderFrontRegardless()
        panel = p
    }

    /// Raise the panel above other windows if it's showing.
    func bringForward() {
        panel?.orderFrontRegardless()
    }

    /// Update the reported status line and progress (nil = indeterminate).
    func update(status: String, progress: Double?) {
        model.status = status
        model.progress = progress
    }

    /// Update the top title line (e.g. "Downloading new version…" → "Installing…").
    func update(title: String) {
        model.title = title
    }

    /// Dismiss the panel if it's showing.
    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

// MARK: - View

private struct ThemedProgressView: View {
    @ObservedObject var model: ProgressPanelModel

    // Deepscape theme colors (not the OS system colors), so the window matches the preferred
    // light/dark style from settings like every other Deepscape tool window.
    private var bg: Color { AppSettings.shared.globalTheme.bg }
    private var fg: Color { AppSettings.shared.globalTheme.fg }
    private var accent: Color { AppSettings.shared.globalTheme.color("colors.selectionBg") }

    var body: some View {
        VStack(spacing: 12) {
            Text(model.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(fg)

            // A determinate bar once we have a fraction; a spinner during an indeterminate phase
            // that has no step count.
            if let progress = model.progress {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .tint(accent)
                    .frame(width: 280)
            } else {
                ProgressView()
                    .progressViewStyle(.linear)
                    .tint(accent)
                    .frame(width: 280)
            }

            Text(model.status)
                .font(.system(size: 12))
                .foregroundStyle(fg.opacity(0.55))
                .lineLimit(1)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(bg)
    }
}
