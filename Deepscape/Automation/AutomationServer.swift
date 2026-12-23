//
//  AutomationServer.swift
//  Deepscape
//
//  The local socket programs control Deepscape through, open only while Settings → Automation →
//  "Let programs control Deepscape" is on. Only the user's own processes can connect, and each
//  connection asks before it can do anything (see `AutomationConnection`).
//

import Darwin
import Foundation

final class AutomationServer {
    static let shared = AutomationServer()

    private var listener: DispatchSourceRead?
    private var connections: [ObjectIdentifier: AutomationConnection] = [:]
    private let path = AppEnvironment.automationSocket.path

    private init() {}

    /// Opens or closes the socket to match the setting.
    func settingsDidChange() {
        let enabled = AppSettings.shared.automationEnabled.boolValue
        guard enabled != (listener != nil) else { return }
        if enabled { start() } else { stop() }
    }

    /// Closes the socket and every connection, withdrawing any prompt on screen.
    func stop() {
        guard let listener else { return }
        self.listener = nil
        unlink(path)
        listener.cancel()
        for connection in connections.values { connection.close() }
        AutomationApproval.shared.unblockAll()
        sessionLog("AutomationServer: stopped")
    }

    private func start() {
        guard let descriptor = listen() else { return }
        let listener = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .main)
        listener.setEventHandler { [weak self] in self?.acceptConnections(on: descriptor) }
        listener.setCancelHandler { close(descriptor) }
        listener.activate()
        self.listener = listener
        sessionLog("AutomationServer: listening on \(path)")
    }

    /// A listening socket at `path`, or nil (logged) when it can't be made.
    private func listen() -> Int32? {
        guard var address = Self.address(path) else {
            sessionLog("AutomationServer: the socket path is too long: \(path)")
            return nil
        }
        // A socket file outlives a crash, and must be removed to bind again — unless another
        // copy of the app is answering on it.
        if Self.isAnswering(address) {
            sessionLog("AutomationServer: another Deepscape is listening on \(path)")
            return nil
        }
        unlink(path)
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        Self.configure(descriptor)
        // Nobody can connect until listen(), so the socket is never open to other users.
        guard Self.withSockaddr(&address, { bind(descriptor, $0, $1) }) == 0,
              chmod(path, 0o600) == 0,
              Darwin.listen(descriptor, 16) == 0 else {
            sessionLog("AutomationServer: can't listen on \(path): \(String(cString: strerror(errno)))")
            close(descriptor)
            return nil
        }
        return descriptor
    }

    private func acceptConnections(on listener: Int32) {
        while true {
            let descriptor = accept(listener, nil, nil)
            guard descriptor >= 0 else { return }
            Self.configure(descriptor)
            guard let pid = Self.peer(of: descriptor) else {
                close(descriptor)
                continue
            }
            let connection = AutomationConnection(descriptor: descriptor, pid: pid) { [weak self] in
                self?.connections[ObjectIdentifier($0)] = nil
            }
            connections[ObjectIdentifier(connection)] = connection
        }
    }

    // MARK: - Sockets

    /// Non-blocking, since everything runs on the main queue; no SIGPIPE when the peer is gone;
    /// and closed in child processes, or a terminal's shell could inherit an allowed connection.
    private static func configure(_ descriptor: Int32) {
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    /// The connected process, or nil when it belongs to another user.
    private static func peer(of descriptor: Int32) -> pid_t? {
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(descriptor, &uid, &gid) == 0, uid == getuid() else { return nil }
        var pid: pid_t = 0
        var size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0, pid > 0 else { return nil }
        return pid
    }

    private static func isAnswering(_ address: sockaddr_un) -> Bool {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var address = address
        return withSockaddr(&address) { connect(descriptor, $0, $1) } == 0
    }

    private static func address(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8) + [0]
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }

    private static func withSockaddr(_ address: inout sockaddr_un,
                                     _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }
}
