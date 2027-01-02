//
//  PortAllocator.swift
//  Deepscape
//
//  Assigns tabs the blocks of ports their layouts ask for (see `PortMacros`), so that several
//  projects can run their dev servers at once.
//

import Foundation

final class PortAllocator {
    static let shared = PortAllocator()

    static let blockSize = 10

    /// The first ports of the blocks, in the order they're assigned. The ranges avoid ports browsers
    /// refuse to open (6665-6669 among them), the defaults of common services (6379 for Redis) and
    /// plugin apps' ports (`AppEnvironment.pluginBasePort`).
    private static let blocks = [7200...7990, 6700...6990, 6100...6360]
        .flatMap { stride(from: $0.lowerBound, through: $0.upperBound, by: blockSize) }

    /// Blocks assigned since launch or reserved (`reserve`), including those of closed tabs, which
    /// undo can bring back.
    private var issued: Set<Int> = []

    /// Keep `bases` for tabs about to ask for them, so that an earlier tab needing a new block
    /// doesn't get one of theirs.
    func reserve(_ bases: [Int]) {
        issued.formUnion(bases)
    }

    /// The first port of a block no open tab has and no program listens on: `preferred`, the
    /// tab's previous one, if it still qualifies.
    func take(preferring preferred: Int?) -> Int {
        let held = Self.heldByOpenTabs()
        if let preferred, !held.contains(preferred), Self.isQuiet(preferred) { return claim(preferred) }
        // The two builds can't see each other's tabs, so they start from opposite ends.
        let blocks = AppEnvironment.isDebugBuild ? Self.blocks.reversed() : Self.blocks
        let free = blocks.filter { !held.contains($0) }
        let base = free.first { !issued.contains($0) && Self.isQuiet($0) }
            ?? free.first(where: Self.isQuiet)
            ?? blocks[0]
        if let preferred { sessionLog("PortAllocator: ports from \(preferred) are in use, assigned \(base)") }
        return claim(base)
    }

    private func claim(_ base: Int) -> Int {
        issued.insert(base)
        return base
    }

    private static func heldByOpenTabs() -> Set<Int> {
        Set(WindowController.allControllers.flatMap(\.allTabs).compactMap(\.claims.portBase))
    }

    /// Whether nothing listens on any of the block's ports.
    private static func isQuiet(_ base: Int) -> Bool {
        (base..<base + blockSize).allSatisfy { !isListening(on: UInt16($0)) }
    }

    /// Connecting tells a listener from a port that's only cooling down after its server quit, which
    /// binding to it wouldn't: a tab would then lose its ports by reopening soon after.
    private static func isListening(on port: UInt16) -> Bool {
        var v4 = sockaddr_in()
        v4.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        v4.sin_family = sa_family_t(AF_INET)
        v4.sin_port = port.bigEndian
        v4.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        var v6 = sockaddr_in6()
        v6.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        v6.sin6_family = sa_family_t(AF_INET6)
        v6.sin6_port = port.bigEndian
        v6.sin6_addr = in6addr_loopback
        return accepts(v4, family: AF_INET) || accepts(v6, family: AF_INET6)
    }

    private static func accepts<Address>(_ address: Address, family: Int32) -> Bool {
        let descriptor = socket(family, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        // A listener with a full queue never answers; waiting for it would hang the app.
        _ = fcntl(descriptor, F_SETFL, O_NONBLOCK)
        let result = withUnsafePointer(to: address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<Address>.size))
            }
        }
        if result == 0 { return true }
        guard errno == EINPROGRESS else { return false }
        var poller = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
        guard poll(&poller, 1, 50) > 0 else { return true }
        var failure: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &failure, &length)
        return failure == 0
    }
}
