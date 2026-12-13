import SwiftUI

extension View {
    /// Shows the pointing-hand cursor while the pointer is over this view, the macOS cue that a
    /// plain-styled control (a link, a clickable row) is clickable.
    func pointingHandOnHover() -> some View {
        onHover { hovering in
            if hovering { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
    }
}
