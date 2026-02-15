//
//  FSEventDebouncer.swift
//  Deepscape
//

import Foundation

class FSEventDebouncer {
    private let delay: TimeInterval
    private var pendingWork: [String: DispatchWorkItem] = [:]

    init(delay: TimeInterval = 0.2) {
        self.delay = delay
    }

    func debounce(path: String, action: @escaping () -> Void) {
        pendingWork[path]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.pendingWork.removeValue(forKey: path)
            action()
        }
        pendingWork[path] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}
