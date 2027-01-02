//
//  BrowserGlyph.swift
//  Deepscape
//
//  The icon that stands for a browser: a globe rising into a window outline.
//

import SwiftUI

struct BrowserGlyph: View {
    var size: CGFloat
    var weight: Font.Weight = .regular

    var body: some View {
        let globe = size * 0.8
        WindowGlyph(size: size, weight: weight) {
            Image(systemName: "globe")
                .font(.system(size: globe, weight: weight))
                .offset(y: globe * 0.3)
                .frame(width: globe, height: globe)
                .clipped()
        }
    }
}
