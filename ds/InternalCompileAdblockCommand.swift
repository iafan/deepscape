import Foundation
import WebKit

/// Internal command Deepscape's ad blocker runs to compile filter lists in parallel. Not shown in
/// `ds help`.
///
/// WebKit compiles content rule lists one at a time per process, on a single serial queue shared
/// by every store, so the app can't use more than one core for it. The app instead starts several
/// of these helpers, which compile into the same store folder, then loads the results from that
/// folder (see `AdBlockListCompiler`).
///
/// Usage: ds internal-compile-adblock --store <dir>
///
/// Lists to compile arrive on stdin, one `<identifier>=<json file>` line at a time — the app hands
/// the next list to whichever helper finishes first — and the helper exits at the end of stdin.
/// Each list's outcome is written to stdout as one line once it's known:
///   ok <identifier> <milliseconds>
///   failed <identifier> <reason>
class InternalCompileAdblockCommand: Command {
    let name = "internal-compile-adblock"
    let aliases: [String] = []
    let shortDescription = "(internal) Compile ad-block filter lists"
    let longDescription = """
        Usage: ds internal-compile-adblock --store <dir>

        Internal command used by Deepscape's ad blocker. Reads "<identifier>=<json file>"
        lines from stdin and compiles each JSON content rule list into the WebKit
        content rule list store at --store, printing "ok <identifier> <milliseconds>"
        or "failed <identifier> <reason>" per list.
        """

    func run(arguments: [String]) throws {
        guard let flag = arguments.firstIndex(of: "--store"), flag + 1 < arguments.count,
              let store = WKContentRuleListStore(url: URL(fileURLWithPath: arguments[flag + 1])) else {
            FileHandle.standardError.write(Data("internal-compile-adblock: missing or invalid --store\n".utf8))
            exit(2)
        }

        while let line = readLine() {
            guard let eq = line.firstIndex(of: "=") else { continue }
            let identifier = String(line[..<eq])
            let file = String(line[line.index(after: eq)...])
            guard let json = try? String(contentsOfFile: file, encoding: .utf8) else {
                report("failed \(identifier) unreadable \(file)")
                continue
            }
            let start = Date()
            if let failure = compile(store: store, identifier: identifier, json: json) {
                report("failed \(identifier) \(failure)")
            } else {
                report("ok \(identifier) \(Int(Date().timeIntervalSince(start) * 1000))")
            }
        }
    }

    /// Compile one list, waiting for WebKit, which calls back on the main thread — so the main run
    /// loop is spun until it does. Returns WebKit's reason on failure, nil on success.
    private func compile(store: WKContentRuleListStore, identifier: String, json: String) -> String? {
        var done = false
        var failure: String?
        store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json) { _, error in
            if let error = error as NSError? {
                let detail = error.userInfo[NSHelpAnchorErrorKey] as? String ?? error.localizedDescription
                failure = detail.replacingOccurrences(of: "\n", with: " ")
            }
            done = true
        }
        while !done {
            RunLoop.main.run(mode: .default, before: .distantFuture)
        }
        return failure
    }

    /// One result line, flushed at once: the app sends the next list as soon as it reads it.
    private func report(_ line: String) {
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }
}
