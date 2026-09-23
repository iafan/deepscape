//
//  Debouncer.swift
//  Deepscape
//

import Foundation

/// Runs an action on the main queue once `delay` has passed without another `debounce` call for
/// the same key, so a burst of events (file-watcher callbacks, settings writes) triggers one run.
class Debouncer {
    private let delay: TimeInterval
    private var pendingWork: [String: DispatchWorkItem] = [:]

    init(delay: TimeInterval = 0.2) {
        self.delay = delay
    }

    func debounce(key: String, action: @escaping () -> Void) {
        pendingWork[key]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.pendingWork.removeValue(forKey: key)
            action()
        }
        pendingWork[key] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}
