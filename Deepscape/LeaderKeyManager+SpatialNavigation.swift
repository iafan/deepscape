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
        let sourceCenter = CGPoint(x: sourceWindow.frame.midX, y: sourceWindow.frame.midY)
        let dirVec = direction.vector
        let cosThreshold: CGFloat = 0.707 // cos(45°)

        var bestWindow: NSWindow?
        var bestDistance = CGFloat.infinity

        for controller in WindowController.allControllers {
            guard controller.focusable,
                  let window = controller.window,
                  window !== sourceWindow,
                  window.isOnActiveSpace,
                  !window.isMiniaturized,
                  window.isVisible else { continue }

            let dx = window.frame.midX - sourceCenter.x
            let dy = window.frame.midY - sourceCenter.y
            let distance = sqrt(dx * dx + dy * dy)
            guard distance > 0 else { continue }

            let projection = dx * dirVec.x + dy * dirVec.y
            guard projection > 0 else { continue }

            let cosAngle = projection / distance
            guard cosAngle >= cosThreshold else { continue }

            if distance < bestDistance {
                bestDistance = distance
                bestWindow = window
            }
        }

        if let target = bestWindow {
            target.makeKeyAndOrderFront(nil)
            updateFocusedWindow(target)
            debugLog("LeaderKeyManager: navigated \(direction) to window \(target.windowNumber)")
        }
    }
}
