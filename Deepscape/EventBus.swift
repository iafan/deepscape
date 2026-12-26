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
    let payload: [String: String]
    let timestamp: Date

    var title: String? { payload["title"] }
    var body: String? { payload["body"] }
}

class EventBus: ObservableObject {
    static let shared = EventBus()

    /// The event types that ring a tab: a notification (terminal / web `Notification`) and a
    /// waiting JS dialog (alert / confirm / prompt). The tab strip highlights on either, and both
    /// are cleared when the tab comes into view. A dialog is a separate type so it rings the tab
    /// without `SystemNotificationForwarder` (which filters `type == "notification"`) mirroring it
    /// to a system banner — alert/confirm/prompt aren't consent-gated.
    static let tabAttentionTypes = ["notification", "dialog"]

    @Published private(set) var events: [Event] = []

    /// Per-event signal for non-UI subscribers (e.g. `SystemNotificationForwarder`) that
    /// want each event once as it is posted, rather than diffing the `@Published` array the
    /// tab-highlight UI observes. Both are driven from the same `post(...)`.
    let published = PassthroughSubject<Event, Never>()

    /// Post an event. `persist` controls whether it is stored in `events` (the durable state
    /// the tab-highlight ring reads via `has(...)`). A non-persisted event is delivered only
    /// through `published` — used for a notification that should fire a system banner but not
    /// ring the tab (e.g. one from the already-active tab).
    func post(
        type: String,
        sourceTabID: UUID? = nil,
        payload: [String: String] = [:],
        persist: Bool = true
    ) {
        let event = Event(
            id: UUID(),
            type: type,
            sourceTabID: sourceTabID,
            payload: payload,
            timestamp: Date()
        )
        sessionLog("EventBus: \(type) from tab \(sourceTabID?.uuidString ?? "nil") persist: \(persist) — \(payload)")
        if persist { events.append(event) }
        published.send(event)
    }

    func clear(id: UUID) {
        events.removeAll { $0.id == id }
    }

    /// Clears what was posted with `tag` in its payload.
    func clear(tag: String) {
        events.removeAll { $0.payload["tag"] == tag }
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
