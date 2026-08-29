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
        // Arrow keys → spatial pane navigation (panes navigate like windows)
        registerBinding(keyCode: 123, action: LeaderAction(name: "navigateLeft", isNavigation: true) { [weak self] _ in
            self?.navigateToPane(direction: .left)
        })
        registerBinding(keyCode: 124, action: LeaderAction(name: "navigateRight", isNavigation: true) { [weak self] _ in
            self?.navigateToPane(direction: .right)
        })
        registerBinding(keyCode: 125, action: LeaderAction(name: "navigateDown", isNavigation: true) { [weak self] _ in
            self?.navigateToPane(direction: .down)
        })
        registerBinding(keyCode: 126, action: LeaderAction(name: "navigateUp", isNavigation: true) { [weak self] _ in
            self?.navigateToPane(direction: .up)
        })
    }

    private func navigateToPane(direction: NavigationDirection) {
        guard let source = currentPaneTarget() else { return }
        let cursor = navigationCursor ?? CGPoint(x: source.frame.midX, y: source.frame.midY)
        let dirVec = direction.vector
        let cosThreshold: CGFloat = 0.707 // cos(45°)

        var best: PaneTarget?
        var bestPerpDist = CGFloat.infinity
        var bestAlongDist = CGFloat.infinity

        for target in paneTargets() where target.group !== source.group {
            let frame = target.frame
            let dx = frame.midX - cursor.x
            let dy = frame.midY - cursor.y
            let centerDist = sqrt(dx * dx + dy * dy)
            guard centerDist > 0 else { continue }

            let projection = dx * dirVec.x + dy * dirVec.y
            guard projection > 0 else { continue }

            let cosAngle = projection / centerDist
            guard cosAngle >= cosThreshold else { continue }

            // Perpendicular distance from the direction line to the nearest
            // edge of the candidate pane. Panes whose range spans the cursor on
            // the cross-axis get perpDist=0, so adjacent panes aren't penalized
            // for a small center offset.
            let perpDist: CGFloat
            if abs(dirVec.x) > 0 {
                perpDist = max(0, frame.minY - cursor.y, cursor.y - frame.maxY)
            } else {
                perpDist = max(0, frame.minX - cursor.x, cursor.x - frame.maxX)
            }

            if perpDist < bestPerpDist || (perpDist == bestPerpDist && projection < bestAlongDist) {
                bestPerpDist = perpDist
                bestAlongDist = projection
                best = target
            }
        }

        if let target = best {
            // Update virtual cursor: snap the movement axis to the new pane's
            // center, preserve the cross-axis from where we were.
            let isHorizontal = (direction == .left || direction == .right)
            navigationCursor = CGPoint(
                x: isHorizontal ? target.frame.midX : cursor.x,
                y: isHorizontal ? cursor.y : target.frame.midY
            )
            focusPaneTarget(target)
            debugLog("LeaderKeyManager: navigated \(direction) to pane in window \(target.window?.windowNumber ?? -1)")
        }
    }
}
