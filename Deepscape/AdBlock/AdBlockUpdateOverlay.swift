//
//  AdBlockUpdateOverlay.swift
//  Deepscape
//
//  A small, draggable tool window shown while the ad-block engine performs a slow
//  (cache-miss) recompile of the filter lists. Purely informational — no traffic-light
//  buttons — it reports live progress (reading → converting → compiling) and auto-hides
//  when the compile finishes. Painted with Deepscape's theme colors (not the OS vibrancy),
//  the same way the Layout Tree tool window is, and forced to the preferred light/dark style.
//  AdBlockManager shows it only on the cache-miss path, so the fast cache-hit launch never
//  flashes it.
//

import AppKit
import Combine
import SwiftUI

/// Drives the overlay's status text and progress bar. `progress` is a 0…1 fraction, or nil
/// for an indeterminate (spinning) phase where there's no per-step count (the read/convert pass).
@MainActor
final class AdBlockUpdateModel: ObservableObject {
    @Published var status: String = "Reading filter lists…"
    @Published var progress: Double? = nil
}

@MainActor
final class AdBlockUpdateOverlay {
    static let shared = AdBlockUpdateOverlay()

    private var panel: NSPanel?
    let model = AdBlockUpdateModel()

    private init() {}

    /// Show the overlay centered on the main screen. Idempotent — a second call while it's
    /// already visible just keeps it up.
    func show() {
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

        // Force Deepscape's preferred light/dark style, like the Layout Tree window, so the
        // themed colors and the progress bar render for the right scheme.
        let isLight = AppSettings.shared.style.stringValue == "light"
        p.appearance = NSAppearance(named: isLight ? .aqua : .darkAqua)

        p.contentView = NSHostingView(rootView: AdBlockUpdateView(model: model))
        p.center()
        p.orderFrontRegardless()
        panel = p
    }

    /// Update the reported status line and progress (nil = indeterminate).
    func update(status: String, progress: Double?) {
        model.status = status
        model.progress = progress
    }

    /// Dismiss the overlay if it's showing.
    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

// MARK: - View

private struct AdBlockUpdateView: View {
    @ObservedObject var model: AdBlockUpdateModel

    // Deepscape theme colors (not the OS system colors), so the window matches the preferred
    // light/dark style from settings like every other Deepscape tool window.
    private var bg: Color { AppSettings.shared.themeColor("colors.bg") }
    private var fg: Color { AppSettings.shared.themeColor("colors.fg") }
    private var accent: Color { AppSettings.shared.themeColor("colors.selectionBg") }

    var body: some View {
        VStack(spacing: 12) {
            Text("Updating ad blocker definitions…")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(fg)

            // A determinate bar once we're compiling (per-list progress); a spinner during the
            // read/convert pass, which has no step count.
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
