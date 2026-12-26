//
//  AutomationConnection.swift
//  Deepscape
//
//  One program's connection to the automation socket: a JSON object per line in each direction.
//  A request is `{"id": …, "cmd": "tree", …}` and its reply `{"id": …, "ok": true, "result": …}`
//  or `{"id": …, "ok": false, "error": {"code": …, "message": …}}`. The first valid request asks
//  the user for permission (`AutomationApproval`); requests wait, in order, for the answer. Commands
//  run in order too, so those after one that takes time wait for it.
//
//  The peer may finish sending before it has its replies (`echo … | nc -U`), so the end of its
//  input closes the connection only once every request is answered.
//

import Darwin
import Foundation

final class AutomationConnection {
    private enum Permission {
        case notAsked
        case asking(UUID)
        case granted
    }

    private struct Request {
        let id: Any?
        let command: AutomationCommand
        let parameters: [String: Any]
    }

    /// Caps on what an unapproved or careless peer can make the app hold in memory.
    private static let maxInput = 8 << 20
    private static let maxOutput = 32 << 20
    private static let maxWaiting = 1000

    private var descriptor: Int32
    private let pid: pid_t
    private let onClose: (AutomationConnection) -> Void

    private let session = AutomationSession()
    private var permission = Permission.notAsked
    private var waiting: [Request] = []
    /// The command being carried out, when it takes time.
    private var running: Task<Void, Never>?
    private var input = Data()
    private var output = Data()

    private var reader: DispatchSourceRead?
    private var writer: DispatchSourceWrite?
    private var exitWatcher: DispatchSourceProcess?
    /// Dispatch sources still holding the descriptor, which may only be closed after they cancel.
    private var openSources = 0
    /// No more requests are read: the peer ended its input, or was refused.
    private var inputEnded = false
    private var isClosed = false

    /// Takes over `descriptor`, a connected non-blocking socket whose peer is `pid`.
    init(descriptor: Int32, pid: pid_t, onClose: @escaping (AutomationConnection) -> Void) {
        self.descriptor = descriptor
        self.pid = pid
        self.onClose = onClose
        session.onAsking = { [weak self] in self?.askingAboutTab($0) }
        let reader = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .main)
        reader.setEventHandler { [weak self] in self?.read() }
        self.reader = reader
        activate(reader)
    }

    /// Ends the connection at once, dropping unanswered requests and withdrawing its prompt.
    func close() {
        guard !isClosed else { return }
        isClosed = true
        if case .asking(let question) = permission { AutomationApproval.shared.cancel(question) }
        waiting = []
        running?.cancel()
        running = nil
        session.end()
        reader?.cancel()
        writer?.cancel()
        exitWatcher?.cancel()
        (reader, writer, exitWatcher) = (nil, nil, nil)
        closeDescriptorIfUnused()
        onClose(self)
    }

    // MARK: - Input

    private func read() {
        var chunk = [UInt8](repeating: 0, count: 64 << 10)
        while !isClosed, !inputEnded {
            let count = Darwin.read(descriptor, &chunk, chunk.count)
            if count > 0 {
                input.append(contentsOf: chunk[0..<count])
                takeLines()
                if input.count > Self.maxInput {
                    refuse(AutomationError(code: "too-large", message: "a request is over \(Self.maxInput) bytes"))
                }
            } else if count == 0 {
                endInput()
            } else if errno == EAGAIN {
                return
            } else if errno != EINTR {
                return close()
            }
        }
    }

    private func takeLines() {
        while !inputEnded, let newline = input.firstIndex(of: UInt8(ascii: "\n")) {
            let line = Data(input[input.startIndex..<newline])
            input = Data(input[(newline + 1)...])
            receive(line)
        }
    }

    private func endInput() {
        // A last request without a newline still counts.
        let line = input
        input = Data()
        receive(line)
        stopReading()
        closeIfFinished()
    }

    private func stopReading() {
        inputEnded = true
        reader?.cancel()
        reader = nil
    }

    private func receive(_ line: Data) {
        guard line.contains(where: { !Character(UnicodeScalar($0)).isWhitespace }) else { return }
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            return reply(id: nil, error: .init(code: "bad-request", message: "each line must be a JSON object"))
        }
        let name = object["cmd"] as? String ?? ""
        guard let command = AutomationCommand(rawValue: name) else {
            return reply(id: object["id"], error: .init(code: "unknown-command", message: "no command “\(name)”"))
        }
        let request = Request(id: object["id"], command: command, parameters: object)
        switch permission {
        case .granted where running == nil:
            run(request)
        case .granted, .asking:
            guard waiting.count < Self.maxWaiting else {
                return refuse(.init(code: "too-many-requests", message: "too many requests waiting"))
            }
            waiting.append(request)
        case .notAsked:
            waiting.append(request)
            askPermission()
        }
    }

    // MARK: - Permission

    private func askPermission() {
        let caller = AutomationCaller(pid: pid)
        session.caller = caller
        permission = .asking(AutomationApproval.shared.ask(about: caller) { [weak self] in
            self?.permissionAnswered($0)
        })
        watchPeer()
        send(["status": "waiting-for-approval"])
    }

    /// `tab` is the one the user is asked about, or nil once that question is settled.
    private func askingAboutTab(_ tab: UUID?) {
        guard !isClosed else { return }
        guard let tab else { return unwatchPeer() }
        watchPeer()
        send(["status": "waiting-for-approval", "tab": tab.uuidString])
    }

    /// Closes the connection when its process exits, while a question shows. The end of input
    /// doesn't tell a peer that finished sending from one that's gone, whose question would
    /// otherwise outlive it.
    private func watchPeer() {
        let watcher = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        watcher.setEventHandler { [weak self] in self?.close() }
        watcher.activate()
        exitWatcher = watcher
    }

    private func unwatchPeer() {
        exitWatcher?.cancel()
        exitWatcher = nil
    }

    private func permissionAnswered(_ answer: AutomationApproval.Answer) {
        unwatchPeer()
        permission = .notAsked
        switch answer {
        case .allowed:
            permission = .granted
            runWaiting()
        case .denied:
            refuse(.init(code: "denied", message: "you weren’t allowed to control Deepscape"))
        }
    }

    /// Answers every waiting request with `error`, then closes once the replies are sent.
    private func refuse(_ error: AutomationError) {
        if case .asking(let question) = permission { AutomationApproval.shared.cancel(question) }
        permission = .notAsked
        let requests = waiting
        waiting = []
        if requests.isEmpty { reply(id: nil, error: error) }
        for request in requests { reply(id: request.id, error: error) }
        stopReading()
        closeIfFinished()
    }

    // MARK: - Output

    private func run(_ request: Request) {
        do {
            switch try request.command.start(request.parameters, in: session) {
            case .finished(let result):
                reply(id: request.id, result: .success(result))
            case .running(let work):
                running = Task { [weak self] in
                    let result: Result<[String: Any], Error>
                    do { result = .success(try await work()) } catch { result = .failure(error) }
                    guard let self, !isClosed else { return }
                    running = nil
                    reply(id: request.id, result: result)
                    runWaiting()
                }
            }
        } catch {
            reply(id: request.id, result: .failure(error))
        }
    }

    /// Runs the waiting requests, up to one that takes time.
    private func runWaiting() {
        while running == nil, !isClosed, !waiting.isEmpty { run(waiting.removeFirst()) }
        closeIfFinished()
    }

    private func reply(id: Any?, result: Result<[String: Any], Error>) {
        switch result {
        case .success(let result):
            var message: [String: Any] = ["ok": true, "result": result]
            message["id"] = id
            send(message)
        case .failure(let error):
            reply(id: id, error: error as? AutomationError
                ?? .init(code: "failed", message: error.localizedDescription))
        }
    }

    private func reply(id: Any?, error: AutomationError) {
        let details = error.details.merging(["code": error.code, "message": error.message]) { $1 }
        var message: [String: Any] = ["ok": false, "error": details]
        message["id"] = id
        send(message)
    }

    private func send(_ message: [String: Any]) {
        guard !isClosed, let data = try? JSONSerialization.data(
            withJSONObject: message, options: [.sortedKeys, .withoutEscapingSlashes]) else { return }
        output.append(data)
        output.append(UInt8(ascii: "\n"))
        // A peer that sends requests without reading the replies.
        guard output.count <= Self.maxOutput else { return close() }
        write()
    }

    private func write() {
        while !isClosed, !output.isEmpty {
            let count = output.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
            if count >= 0 {
                output = Data(output.dropFirst(count))
            } else if errno == EAGAIN {
                return waitToWrite()
            } else if errno != EINTR {
                return close()
            }
        }
        writer?.cancel()
        writer = nil
    }

    private func waitToWrite() {
        guard writer == nil else { return }
        let writer = DispatchSource.makeWriteSource(fileDescriptor: descriptor, queue: .main)
        writer.setEventHandler { [weak self] in
            self?.write()
            self?.closeIfFinished()
        }
        self.writer = writer
        activate(writer)
    }

    // MARK: - Closing

    private func closeIfFinished() {
        if case .asking = permission { return }
        if inputEnded, running == nil, waiting.isEmpty, output.isEmpty { close() }
    }

    private func activate(_ source: DispatchSourceProtocol) {
        openSources += 1
        // Strong, so the descriptor is closed even when nothing else holds the connection.
        source.setCancelHandler {
            self.openSources -= 1
            self.closeDescriptorIfUnused()
        }
        source.activate()
    }

    private func closeDescriptorIfUnused() {
        guard isClosed, openSources == 0, descriptor >= 0 else { return }
        Darwin.close(descriptor)
        descriptor = -1
    }
}
