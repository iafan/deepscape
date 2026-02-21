//
//  EventBus.swift
//  Deepscape
//
//  General-purpose event bus for tab notifications and other events.
//

import Combine
import Foundation

struct Event: Identifiable {
    let id: UUID
    let type: String
    let sourceTabID: UUID?
    let configPath: String?
    let payload: [String: String]
    let timestamp: Date

    var title: String? { payload["title"] }
    var body: String? { payload["body"] }
}

class EventBus: ObservableObject {
    static let shared = EventBus()
    @Published private(set) var events: [Event] = []

    func post(
        type: String,
        sourceTabID: UUID? = nil,
        configPath: String? = nil,
        payload: [String: String] = [:]
    ) {
        let event = Event(
            id: UUID(),
            type: type,
            sourceTabID: sourceTabID,
            configPath: configPath,
            payload: payload,
            timestamp: Date()
        )
        debugLog("EventBus: \(type) from tab \(sourceTabID?.uuidString ?? "nil") config: \(configPath ?? "nil") — \(payload)")
        events.append(event)
    }

    func clear(id: UUID) {
        events.removeAll { $0.id == id }
    }

    func clear(sourceTabID: UUID, type: String? = nil) {
        events.removeAll { event in
            event.sourceTabID == sourceTabID
                && (type == nil || event.type == type)
        }
    }

    func has(sourceTabID: UUID, type: String? = nil) -> Bool {
        events.contains { event in
            event.sourceTabID == sourceTabID
                && (type == nil || event.type == type)
        }
    }
}
