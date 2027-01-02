//
//  LayoutGlyph.swift
//  Deepscape
//
//  The icon that stands for a layout: a window outline split into three panes.
//

import AppKit
import SwiftUI

struct LayoutGlyph: View {
    var size: CGFloat
    var weight: Font.Weight = .regular

    var body: some View {
        WindowGlyph(size: size, weight: weight) {
            Path(Self.dividers(size)).windowStroke(size, weight)
        }
    }

    /// The icon for a menu item, which takes only an image.
    static func menuImage(size: CGFloat = 13) -> NSImage {
        let image = NSImage(size: WindowOutline.box(size), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(WindowOutline.path(size))
            context.addPath(dividers(size))
            context.setLineWidth(WindowOutline.lineWidth(size, .regular))
            context.strokePath()
            return true
        }
        image.isTemplate = true
        return image
    }

    /// One tall pane, and two stacked beside it.
    private static func dividers(_ size: CGFloat) -> CGPath {
        let rect = WindowOutline.rect(size)
        let split = rect.minX + rect.width * 0.42
        let path = CGMutablePath()
        path.addLines(between: [CGPoint(x: split, y: rect.minY), CGPoint(x: split, y: rect.maxY)])
        path.addLines(between: [CGPoint(x: split, y: rect.midY), CGPoint(x: rect.maxX, y: rect.midY)])
        return path
    }
}

#Preview {
    VStack(spacing: 24) {
        ForEach([36, 26, 12] as [CGFloat], id: \.self) { size in
            let weight: Font.Weight = size > 12 ? .light : .regular
            HStack(spacing: 32) {
                BrowserGlyph(size: size, weight: weight)
                TerminalGlyph(size: size, weight: weight)
                AppGlyph(size: size, weight: weight)
                LayoutGlyph(size: size, weight: weight)
            }
        }
    }
    .padding(40)
}
