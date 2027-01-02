//
//  WindowOutline.swift
//  Deepscape
//
//  The window that the icons for a tab's content are drawn in: `BrowserGlyph`, `TerminalGlyph`,
//  `AppGlyph` and `LayoutGlyph`. One drawing, so that the icons are alike side by side. It has the
//  size, corners and line weight of the SF Symbol `rectangle`, for those that sit among symbols.
//

import SwiftUI

struct WindowOutline: View {
    var size: CGFloat
    var weight: Font.Weight = .regular

    var body: some View {
        Path(Self.path(size)).windowStroke(size, weight)
    }

    /// The space the icon takes, the outline centered in it.
    static func box(_ size: CGFloat) -> CGSize { CGSize(width: size * 1.39, height: size * 1.08) }

    static func lineWidth(_ size: CGFloat, _ weight: Font.Weight) -> CGFloat {
        size * (weight == .light ? 0.06 : 0.08)
    }

    /// The middle of the outline's line.
    static func rect(_ size: CGFloat) -> CGRect {
        let box = box(size)
        return CGRect(x: 0, y: 0, width: box.width, height: box.height)
            .insetBy(dx: (box.width - size * 1.085) / 2, dy: (box.height - size * 0.825) / 2)
    }

    static func path(_ size: CGFloat) -> CGPath {
        Path(roundedRect: rect(size), cornerRadius: size * 0.108, style: .continuous).cgPath
    }
}

/// An icon made of the outline with `content` in it. The two are one silhouette, colored once: drawn
/// one over the other in a translucent color, they would show darker wherever they overlap.
struct WindowGlyph<Content: View>: View {
    var size: CGFloat
    var weight: Font.Weight
    @ViewBuilder var content: Content

    var body: some View {
        let box = WindowOutline.box(size)
        Rectangle()
            .fill(.foreground)
            .frame(width: box.width, height: box.height)
            .mask {
                ZStack {
                    WindowOutline(size: size, weight: weight)
                    content
                }
                .foregroundStyle(.black)
            }
    }
}

extension Path {
    /// Draws lines in the outline's weight, in the space it takes.
    func windowStroke(_ size: CGFloat, _ weight: Font.Weight) -> some View {
        let box = WindowOutline.box(size)
        return stroke(style: StrokeStyle(lineWidth: WindowOutline.lineWidth(size, weight),
                                         lineCap: .round, lineJoin: .round))
            .frame(width: box.width, height: box.height)
    }
}
