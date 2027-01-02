//
//  TerminalGlyph.swift
//  Deepscape
//
//  The icon that stands for a terminal: a prompt in a window outline, as in the SF Symbol `terminal`.
//

import SwiftUI

struct TerminalGlyph: View {
    var size: CGFloat
    var weight: Font.Weight = .regular

    var body: some View {
        WindowGlyph(size: size, weight: weight) {
            prompt.windowStroke(size, weight)
        }
    }

    private var prompt: Path {
        let rect = WindowOutline.rect(size)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + size * x, y: rect.minY + size * y) }
        return Path { path in
            path.addLines([point(0.185, 0.155), point(0.332, 0.258), point(0.185, 0.36)])
            path.move(to: point(0.4, 0.385))
            path.addLine(to: point(0.575, 0.385))
        }
    }
}
