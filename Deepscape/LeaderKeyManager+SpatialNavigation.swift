//
//  LeaderKeyManager+SpatialNavigation.swift
//  Deepscape
//

import Cocoa

private enum NavigationDirection {
    case left, right, up, down

    var vector: CGPoint {
        switch self {
        case .right: return CGPoint(x: 1, y: 0)
        case .left:  return CGPoint(x: -1, y: 0)
        case .up:    return CGPoint(x: 0, y: 1)
        case .down:  return CGPoint(x: 0, y: -1)
        }
    }
}

extension LeaderKeyManager {
    func registerSpatialNavigationBindings() {
        // Arrow keys → spatial window navigation
        registerBinding(keyCode: 123, action: LeaderAction(name: "navigateLeft", isNavigation: true) { [weak self] _ in
            self?.navigateToWindow(direction: .left)
        })
        registerBinding(keyCode: 124, action: LeaderAction(name: "navigateRight", isNavigation: true) { [weak self] _ in
            self?.navigateToWindow(direction: .right)
        })
        registerBinding(keyCode: 125, action: LeaderAction(name: "navigateDown", isNavigation: true) { [weak self] _ in
            self?.navigateToWindow(direction: .down)
        })
        registerBinding(keyCode: 126, action: LeaderAction(name: "navigateUp", isNavigation: true) { [weak self] _ in
            self?.navigateToWindow(direction: .up)
        })
    }

    private func navigateToWindow(direction: NavigationDirection) {
        guard let sourceWindow = NSApp.keyWindow else { return }
        let cursor = navigationCursor ?? CGPoint(x: sourceWindow.frame.midX, y: sourceWindow.frame.midY)
        let dirVec = direction.vector
        let cosThreshold: CGFloat = 0.707 // cos(45°)

        var bestWindow: NSWindow?
        var bestPerpDist = CGFloat.infinity
        var bestAlongDist = CGFloat.infinity

        for controller in WindowController.allControllers {
            guard controller.focusable,
                  let window = controller.window,
                  window !== sourceWindow,
                  window.isOnActiveSpace,
                  !window.isMiniaturized,
                  window.isVisible else { continue }

            let dx = window.frame.midX - cursor.x
            let dy = window.frame.midY - cursor.y
            let centerDist = sqrt(dx * dx + dy * dy)
            guard centerDist > 0 else { continue }

            let projection = dx * dirVec.x + dy * dirVec.y
            guard projection > 0 else { continue }

            let cosAngle = projection / centerDist
            guard cosAngle >= cosThreshold else { continue }

            // Perpendicular distance from the direction line to the nearest
            // edge of the candidate window. Windows whose range spans the
            // cursor on the cross-axis get perpDist=0, so nearby windows
            // aren't penalized for a 1px center offset.
            let perpDist: CGFloat
            if abs(dirVec.x) > 0 {
                perpDist = max(0, window.frame.minY - cursor.y, cursor.y - window.frame.maxY)
            } else {
                perpDist = max(0, window.frame.minX - cursor.x, cursor.x - window.frame.maxX)
            }

            if perpDist < bestPerpDist || (perpDist == bestPerpDist && projection < bestAlongDist) {
                bestPerpDist = perpDist
                bestAlongDist = projection
                bestWindow = window
            }
        }

        if let target = bestWindow {
            // Update virtual cursor: snap the movement axis to the new
            // window's center, preserve the cross-axis from where we were.
            let isHorizontal = (direction == .left || direction == .right)
            let newCursor = CGPoint(
                x: isHorizontal ? target.frame.midX : cursor.x,
                y: isHorizontal ? cursor.y : target.frame.midY
            )
            navigationCursor = newCursor
            target.makeKeyAndOrderFront(nil)
            updateFocusedWindow(target)
            debugLog("LeaderKeyManager: navigated \(direction) to window \(target.windowNumber)")
        }
    }
}
