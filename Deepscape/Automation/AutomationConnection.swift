//
//  AutomationConnection.swift
//  Deepscape
//
//  One program's connection to the automation socket: a JSON object per line in each direction.
//  A request is `{"id": …, "cmd": "tree", …}` and its reply `{"id": …, "ok": true, "result": …}`
//  or `{"id": …, "ok": false, "error": {"code": …, "message": …}}`. The first valid request asks
//  the user for permission (`AutomationApproval`); requests wait, in order, for the answer.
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
        case .granted:
            run(request)
        case .asking:
            guard waiting.count < Self.maxWaiting else {
                return refuse(.init(code: "too-many-requests", message: "too many requests before an answer"))
            }
            waiting.append(request)
        case .notAsked:
            waiting.append(request)
            askPermission()
        }
    }

    // MARK: - Permission

    private func askPermission() {
        permission = .asking(AutomationApproval.shared.ask(about: AutomationCaller(pid: pid)) { [weak self] in
            self?.permissionAnswered($0)
        })
        // The end of input doesn't tell a peer that finished sending from one that's gone, so the
        // process is watched too: its prompt would otherwise outlive it.
        let watcher = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        watcher.setEventHandler { [weak self] in self?.close() }
        watcher.activate()
        exitWatcher = watcher
        send(["status": "waiting-for-approval"])
    }

    private func permissionAnswered(_ answer: AutomationApproval.Answer) {
        exitWatcher?.cancel()
        exitWatcher = nil
        permission = .notAsked
        switch answer {
        case .allowed:
            permission = .granted
            let requests = waiting
            waiting = []
            for request in requests where !isClosed { run(request) }
            closeIfFinished()
        case .denied:
            refuse(.init(code: "denied", message: "you weren’t allowed to control Deepscape"))
        case .noWindow:
            refuse(.init(code: "no-window", message: "Deepscape has no open window to ask for permission on"))
        case .interrupted:
            refuse(.init(code: "interrupted", message: "the window asking for permission was closed"))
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
            let result = try request.command.run(request.parameters, in: session)
            var message: [String: Any] = ["ok": true, "result": result]
            message["id"] = request.id
            send(message)
        } catch let error as AutomationError {
            reply(id: request.id, error: error)
        } catch {
            reply(id: request.id, error: .init(code: "failed", message: error.localizedDescription))
        }
    }

    private func reply(id: Any?, error: AutomationError) {
        var message: [String: Any] = ["ok": false, "error": ["code": error.code, "message": error.message]]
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
        if inputEnded, waiting.isEmpty, output.isEmpty { close() }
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
