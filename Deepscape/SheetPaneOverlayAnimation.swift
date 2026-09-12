//
//  SheetPaneOverlayAnimation.swift
//  Deepscape
//
//  The entrance/exit animation our page-originated JS dialogs (window.alert / confirm / prompt) use
//  when their card is shown over and dismissed from a pane. It's a `PaneOverlayAnimation` (see
//  WebView+BlockingOverlay.swift) — external to the overlay itself, which bakes in no animation and
//  just hands it the card's and scrim's already-framed backing layers.
//
//  Animating the *layers* (not a SwiftUI transform around the content) makes the whole card move as
//  one, including AppKit-drawn control backgrounds like button pills that a SwiftUI opacity/offset
//  leaves in place; and because it touches only `opacity` / `transform`, it never disturbs the
//  frames the overlay's `sync()` manages, so the card can still overflow a small pane unclipped.
//

import QuartzCore

/// A subtle system-sheet-style entrance and exit, mirror images of each other: on show the scrim
/// fades in and the card fades in while sliding down 8pt into place; on dismiss both fade out while
/// the card drifts back up 8pt. The 8pt offset assumes the overlay's y-up window content view (see
/// `PaneBlockingOverlay.sync()`).
let sheetPaneOverlayAnimation = PaneOverlayAnimation(
    entrance: { cardLayer, scrimLayer in
        // The time-reversal of the exit: same duration, eased the opposite way, opacity on the same
        // curve as the motion so they move together.
        let duration: CFTimeInterval = 0.1
        let ease = CAMediaTimingFunction(name: .easeOut)

        func fadeIn(_ layer: CALayer, key: String) {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = duration
            fade.timingFunction = ease
            layer.add(fade, forKey: key)
        }

        scrimLayer.map { fadeIn($0, key: "entrance") }
        fadeIn(cardLayer, key: "entranceOpacity")

        // Start 8pt above and slide down to 0.
        let slide = CABasicAnimation(keyPath: "transform.translation.y")
        slide.fromValue = 8
        slide.toValue = 0
        slide.duration = duration
        slide.timingFunction = ease
        cardLayer.add(slide, forKey: "entranceSlide")
    },
    exit: { cardLayer, scrimLayer, completion in
        let duration: CFTimeInterval = 0.1
        let ease = CAMediaTimingFunction(name: .easeIn)

        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)

        func fadeOut(_ layer: CALayer) {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = duration
            fade.timingFunction = ease
            // Hold the faded-out state so it doesn't flash back to full opacity before teardown.
            fade.fillMode = .forwards
            fade.isRemovedOnCompletion = false
            layer.add(fade, forKey: "exit")
        }

        scrimLayer.map(fadeOut)
        fadeOut(cardLayer)

        // The card drifts up 8pt as it fades.
        let slide = CABasicAnimation(keyPath: "transform.translation.y")
        slide.fromValue = 0
        slide.toValue = 8
        slide.duration = duration
        slide.timingFunction = ease
        slide.fillMode = .forwards
        slide.isRemovedOnCompletion = false
        cardLayer.add(slide, forKey: "exitSlide")

        CATransaction.commit()
    }
)
