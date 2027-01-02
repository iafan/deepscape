//
//  LayoutSync.swift
//  Deepscape
//
//  Keeps tabs' layouts in files: each tab with a `TabClaims.syncFile` is written to it shortly after it
//  changes and before it closes, so that it can be closed and opened again at any time. The tab is
//  what counts; a file something else has changed is never overwritten without asking.
//

import AppKit
import Combine

final class LayoutSync: ObservableObject {
    static let shared = LayoutSync()

    /// Why a tab's latest layout isn't in its file.
    enum Problem: Equatable {
        case unwritable(reason: String)
        /// Something other than Deepscape changed the file, and syncing waits for the user's choice.
        case changedOutside
    }

    /// An open tab kept in a file, and where it is.
    struct SyncedTab {
        let controller: WindowController
        let group: TabGroup
        let tab: Tab
        let file: String
    }

    @Published private(set) var problems: [String: Problem] = [:]
    /// Files whose problem the user has hidden the notice of; a new problem shows again.
    @Published private var hidden: Set<String> = []

    private let changes = PassthroughSubject<Void, Never>()
    private var observer: AnyCancellable?

    private init() {}

    func start() {
        observer = SessionManager.shared.didChange.merge(with: changes)
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { [weak self] in self?.syncAll() }
    }

    /// Note a change that isn't one of the window's structure, such as a page going to another address.
    func noteChange() { changes.send() }

    /// One spelling for a file, with links followed so that writing to it keeps them.
    static func canonicalPath(_ url: URL) -> String {
        RelativePath.standardized(url.resolvingSymlinksInPath().path)
    }

    // MARK: - Open tabs

    private var syncedTabs: [SyncedTab] {
        WindowController.allControllers.flatMap { controller in
            controller.rootPane.allGroups.flatMap { group in
                group.tabs.compactMap { tab in
                    tab.claims.syncFile.map { SyncedTab(controller: controller, group: group, tab: tab, file: $0) }
                }
            }
        }
    }

    func openTab(for file: String) -> SyncedTab? { syncedTabs.first { $0.file == file } }

    /// The problem to tell the user about in the tab kept in `file`.
    func visibleProblem(of file: String) -> Problem? { hidden.contains(file) ? nil : problems[file] }

    func hideProblem(of file: String) { hidden.insert(file) }

    // MARK: - Writing

    func syncAll() {
        var written: Set<String> = []
        let tabs = syncedTabs
        // Undo can bring back a tab whose file another one has taken over: the first keeps it.
        for synced in tabs where written.insert(synced.file).inserted { write(synced) }
        let files = Set(tabs.map(\.file))
        if problems.keys.contains(where: { !files.contains($0) }) { problems = problems.filter { files.contains($0.key) } }
        hidden.formIntersection(files)
    }

    /// Write the synced tabs among `tabs` and inside them now, as they're about to close.
    func flush(_ tabs: [Tab]) {
        let ids = Set(tabs.flatMap(\.subtreeTabs).filter { $0.claims.syncFile != nil }.map(\.id))
        guard !ids.isEmpty else { return }
        for synced in syncedTabs where ids.contains(synced.tab.id) { write(synced) }
    }

    /// Write the window's synced tabs for the last time, as they're about to be taken apart.
    func letGo(of controller: WindowController) {
        for synced in syncedTabs where synced.controller === controller {
            write(synced)
            setProblem(nil, file: synced.file)
            if let index = synced.group.tabs.firstIndex(where: { $0.id == synced.tab.id }) {
                synced.group.tabs[index].claims.syncFile = nil
            }
        }
    }

    private func write(_ synced: SyncedTab) {
        let file = URL(fileURLWithPath: synced.file)
        let folder = file.deletingLastPathComponent().path
        let layout = synced.controller.wholeTabConfig(of: synced.tab)
        guard let data = SyncedLayout.data(layout, folder: folder) else { return }
        let onDisk = try? Data(contentsOf: file)
        let hash = SyncedLayout.contentHash(data), hashOnDisk = onDisk.map(SyncedLayout.contentHash)
        let store = SyncedLayoutStore.shared
        store.update(synced.file) {
            $0.approved = SyncedLayout.approved(in: layout, folder: folder)
            $0.portBase = synced.tab.claims.portBase ?? $0.portBase
        }
        if let hashOnDisk, hashOnDisk != hash, hashOnDisk != store[synced.file]?.contentHash {
            return setProblem(.changedOutside, file: synced.file)
        }
        // A file that holds the same layout is left with its own formatting.
        if hashOnDisk != hash {
            do {
                try data.write(to: file, options: .atomic)
                sessionLog("LayoutSync: wrote \(synced.file)")
                // After a crash the session's tab would otherwise be older than the file, and replace it.
                SessionManager.shared.saveSoon()
            } catch {
                return setProblem(.unwritable(reason: Self.reason(error)), file: synced.file)
            }
        }
        store.update(synced.file) { $0.contentHash = hash }
        setProblem(nil, file: synced.file)
    }

    /// The system's own words say which file it was, which the notice does already.
    private static func reason(_ error: Error) -> String {
        let underlying = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError
        guard let underlying, underlying.domain == NSPOSIXErrorDomain else { return error.localizedDescription }
        return String(cString: strerror(Int32(underlying.code))).lowercased()
    }

    private func setProblem(_ problem: Problem?, file: String) {
        guard problems[file] != problem else { return }
        if let problem { sessionLog("LayoutSync: \(problem) — \(file)") }
        problems[file] = problem
        hidden.remove(file)
    }

    // MARK: - Turning on and off

    /// Keep the tab in `file` from now on, replacing what the file holds. Everything in the tab counts
    /// as approved: the user has it open.
    func turnOn(tabID: UUID, in group: TabGroup, file: String) {
        guard let index = group.tabs.firstIndex(where: { $0.id == tabID }) else { return }
        if let old = group.tabs[index].claims.syncFile { setProblem(nil, file: old) }
        acceptContents(of: file)
        group.tabs[index].claims.syncFile = file
        syncAll()
    }

    /// What a file the user picks for a tab holds, compared with the tab.
    enum Existing {
        /// There's no file, or it has the tab's layout.
        case nothingToLose
        case otherLayout
        /// It can't be opened as a layout, so there's nothing to load.
        case notALayout
    }

    func existing(in file: String, for tab: Tab, of controller: WindowController) -> Existing {
        let url = URL(fileURLWithPath: file)
        guard let onDisk = try? Data(contentsOf: url) else {
            return FileManager.default.fileExists(atPath: file) ? .notALayout : .nothingToLose
        }
        let folder = url.deletingLastPathComponent().path
        if let data = SyncedLayout.data(controller.wholeTabConfig(of: tab), folder: folder),
           SyncedLayout.contentHash(onDisk) == SyncedLayout.contentHash(data) { return .nothingToLose }
        return (try? LayoutFile.decode(from: onDisk, baseDir: folder)) == nil ? .notALayout : .otherLayout
    }

    /// Keep the tab in `file` from now on, with what the file holds in place of the tab's contents. Its
    /// unapproved commands wait, as when the file is opened.
    func turnOn(tabID: UUID, in group: TabGroup, loading file: String) {
        guard let index = group.tabs.firstIndex(where: { $0.id == tabID }) else { return }
        if let old = group.tabs[index].claims.syncFile { setProblem(nil, file: old) }
        group.tabs[index].claims.syncFile = file
        WindowController.reloadSyncedTab(from: file)
    }

    func turnOff(tabID: UUID, in group: TabGroup) {
        guard let index = group.tabs.firstIndex(where: { $0.id == tabID }),
              let file = group.tabs[index].claims.syncFile else { return }
        setProblem(nil, file: file)
        group.tabs[index].claims.syncFile = nil
        // Nothing checks approval after this, so what has none must not start by itself.
        group.tabs[index].disarmUnapproved()
    }

    // MARK: - Changes from outside

    /// Write the tab over what something else put in its file.
    func overwrite(_ file: String) {
        acceptContents(of: file)
        syncAll()
    }

    private func acceptContents(of file: String) {
        let data = try? Data(contentsOf: URL(fileURLWithPath: file))
        SyncedLayoutStore.shared.update(file) { $0.contentHash = data.map(SyncedLayout.contentHash) }
    }

    /// The layout in `file` for a tab that will be kept in it, with the ports it had last time. Its
    /// unapproved commands and pages are held back as the tab is built (`PaneConfig.settlingClaims`).
    func read(_ file: String) throws -> PaneConfig {
        let url = URL(fileURLWithPath: file)
        let data = try Data(contentsOf: url)
        let layout = try LayoutFile.decode(from: data, baseDir: url.deletingLastPathComponent().path).asTabContent
        SyncedLayoutStore.shared.update(file) { $0.contentHash = SyncedLayout.contentHash(data) }
        return layout.keptIn(file, portBase: SyncedLayoutStore.shared[file]?.portBase)
    }

    /// Whether opening `url` should keep the tab in it: it has been kept there before on this Mac, or has
    /// the name such files get.
    static func keepsTab(_ url: URL) -> Bool {
        url.lastPathComponent == SyncedLayout.defaultName || SyncedLayoutStore.shared[canonicalPath(url)] != nil
    }
}
