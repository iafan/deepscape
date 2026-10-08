//
//  PassthroughHostingView.swift
//  Deepscape
//
//  Hosts SwiftUI content that covers a pane only to draw over it — a status bubble
//  (`PaneStatusBubble`), a terminal's hint badges (`TerminalHintController`) — without taking
//  mouse events, so the content beneath, and under the drawing itself, stays hoverable and
//  clickable.
//

import AppKit
import SwiftUI

final class PassthroughHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
