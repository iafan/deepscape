//
//  AutomationCaller.swift
//  Deepscape
//
//  Names the program behind an automation connection, for the permission prompt. The connecting
//  process is often a go-between (`nc` run by a shell run by the real program), so the name comes
//  from the nearest ancestor that isn't one, and an interpreter goes by the script it runs.
//
//  This is a description for the user to judge, not proof of identity: a program can arrange its
//  ancestors and arguments as it likes. Nothing is granted by name — a permission belongs to the
//  one connection it was asked for.
//

import Foundation

struct AutomationCaller {
    /// What the prompt calls the program: a script's or an executable's file name.
    let name: String
    let path: String
    /// The interpreter running `path`, when it's a script.
    let interpreter: String?
    /// The terminal pane it runs in, and where that pane sits ("Window → Tab").
    let surfaceID: UUID?
    let location: String?
    /// What a refusal blocks: the program, or — when only go-betweens were found, so the user is
    /// typing the commands — that program in this pane.
    let blockKey: String

    init(pid: pid_t) {
        let parents = ProcessTree.parents()
        let root = TerminalPaneProcesses.root(of: pid, parents: parents)
        surfaceID = root.flatMap { TerminalPaneProcesses.surfaces(parents: parents)[$0] }
        location = surfaceID.flatMap { TerminalPaneProcesses.surfaceLocations()[$0] }?.joined(separator: " → ")

        var program: Program?
        var current: pid_t? = pid
        while let candidate = current, candidate > 1, candidate != getpid(), program == nil {
            program = Program(pid: candidate)
            current = parents[candidate]
        }
        if let program {
            path = program.path
            interpreter = program.interpreter
            blockKey = program.path
        } else {
            path = ProcessTree.executablePath(of: pid) ?? "pid \(pid)"
            interpreter = nil
            blockKey = "\(path)|\(surfaceID?.uuidString ?? "")"
        }
        name = (path as NSString).lastPathComponent
    }

    /// The program a process stands for, or nil for a go-between.
    private struct Program {
        let path: String
        var interpreter: String?

        private static let goBetweens: Set<String> = [
            "nc", "ncat", "socat", "login", "env", "sudo", "xargs", "timeout",
        ]
        private static let shells: Set<String> = [
            "sh", "bash", "zsh", "dash", "fish", "ksh", "csh", "tcsh", "nu",
        ]
        private static let interpreters: Set<String> = [
            "node", "deno", "bun", "python", "ruby", "perl", "php", "lua", "osascript",
        ]

        init?(pid: pid_t) {
            guard let executable = ProcessTree.executablePath(of: pid) else { return nil }
            let name = (executable as NSString).lastPathComponent.lowercased()
            // "python3.13" → "python"
            let family = name.prefix { !$0.isNumber }.description
            let isShell = Self.shells.contains(name)
            if Self.goBetweens.contains(name) { return nil }
            if isShell || Self.interpreters.contains(family), let script = Self.script(runBy: pid) {
                path = script
                interpreter = (executable as NSString).lastPathComponent
            } else if isShell {
                return nil
            } else {
                path = executable
            }
        }

        /// The script file in an interpreter's arguments: the first one naming a file, unless the
        /// code comes from the command line (`-c`, `-e`) or a module name (`-m`).
        private static func script(runBy pid: pid_t) -> String? {
            let directory = ProcessTree.workingDirectory(of: pid) ?? "/"
            for argument in ProcessTree.arguments(of: pid).dropFirst() {
                if ["-c", "-lc", "-ic", "-e", "-p", "-m", "--eval", "--print"].contains(argument) { return nil }
                if argument.hasPrefix("-") { continue }
                let path = argument.hasPrefix("/") ? argument
                    : (directory as NSString).appendingPathComponent(argument)
                var isFolder: ObjCBool = false
                if FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), !isFolder.boolValue {
                    return (path as NSString).standardizingPath
                }
            }
            return nil
        }
    }
}
