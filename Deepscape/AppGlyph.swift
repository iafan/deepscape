//
//  AppGlyph.swift
//  Deepscape
//
//  The icon that stands for an app: sparkles in a window outline.
//

import SwiftUI

struct AppGlyph: View {
    var size: CGFloat
    var weight: Font.Weight = .regular

    var body: some View {
        let sparkles = size * 20 / 36
        WindowGlyph(size: size, weight: weight) {
            Image(decorative: "AppSparkles")
                .renderingMode(.template)
                .resizable()
                .frame(width: sparkles, height: sparkles)
        }
    }
}
