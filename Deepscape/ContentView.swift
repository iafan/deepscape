//
//  ContentView.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import Combine
import SwiftUI
import WebKit

struct WebView: NSViewRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.preferences.isElementFullscreenEnabled = true
        let script = WKUserScript(
            source: """
                (function() {
                    const levels = ['log', 'warn', 'error', 'info', 'debug'];
                    levels.forEach(function(level) {
                        const original = console[level];
                        console[level] = function() {
                            const args = Array.from(arguments).map(function(a) {
                                try { return typeof a === 'object' ? JSON.stringify(a) : String(a); }
                                catch(e) { return String(a); }
                            });
                            window.webkit.messageHandlers.logger.postMessage(level + ': ' + args.join(' '));
                            original.apply(console, arguments);
                        };
                    });
                    window.addEventListener('error', function(e) {
                        window.webkit.messageHandlers.logger.postMessage(
                            'uncaught: ' + e.message + ' at ' + e.filename + ':' + e.lineno + ':' + e.colno
                        );
                    });
                    window.addEventListener('unhandledrejection', function(e) {
                        window.webkit.messageHandlers.logger.postMessage(
                            'unhandledrejection: ' + String(e.reason)
                        );
                    });
                })();
                """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        config.userContentController.addUserScript(script)
        config.userContentController.add(context.coordinator, name: "logger")

        let scrollbarCSS = WKUserScript(
            source: """
                (function() {
                    const style = document.createElement('style');
                    style.textContent = `
                        ::-webkit-scrollbar { width: 8px; height: 8px; }
                        ::-webkit-scrollbar-track { background: #1e1e1e; }
                        ::-webkit-scrollbar-thumb { background: rgba(255,255,255,0.15); border-radius: 4px; }
                        ::-webkit-scrollbar-thumb:hover { background: rgba(255,255,255,0.3); }
                        ::-webkit-scrollbar-corner { background: #1e1e1e; }
                    `;
                    (document.head || document.documentElement).appendChild(style);
                })();
                """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        config.userContentController.addUserScript(scrollbarCSS)

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.2 Safari/605.1.15"
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        if nsView.url != url {
            nsView.load(URLRequest(url: url))
        }
    }

    class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            NSLog("[WebView JS] %@", String(describing: message.body))
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!,
                      withError error: Error) {
            NSLog("[WebView Nav] %@", error.localizedDescription)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                      withError error: Error) {
            NSLog("[WebView Nav] %@", error.localizedDescription)
        }
    }
}

struct Tab: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var url: URL
}

class ToolbarMenuManager: NSObject, NSMenuDelegate, ObservableObject {
    private static let registry = NSHashTable<ToolbarMenuManager>.weakObjects()
    static var allManagers: [ToolbarMenuManager] { registry.allObjects }

    @Published var tabs: [Tab] = []
    @Published var selectedTabID: UUID?
    @Published var toolbarHidden = false
    var alwaysOnTop = false
    var compactToolbar = false
    var trafficLightsHidden = false
    var configPath: String?
    weak var window: NSWindow?
    private var eventMonitor: Any?
    private lazy var urlInputPanel = URLInputPanel()

    override init() {
        super.init()
        Self.registry.add(self)
        selectedTabID = tabs.first?.id
    }

    private static let blankIcon: NSImage = {
        let size = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)?.size ?? NSSize(width: 16, height: 16)
        return NSImage(size: size)
    }()

    private lazy var alwaysOnTopItem: NSMenuItem = {
        let item = NSMenuItem(title: "Always on top", action: #selector(toggleAlwaysOnTop(_:)), keyEquivalent: "")
        item.target = self
        item.image = Self.blankIcon
        return item
    }()

    private lazy var compactToolbarItem: NSMenuItem = {
        let item = NSMenuItem(title: "Compact toolbar", action: #selector(toggleCompactToolbar(_:)), keyEquivalent: "")
        item.target = self
        item.image = Self.blankIcon
        return item
    }()

    private lazy var toolbarItem: NSMenuItem = {
        let item = NSMenuItem(title: "Hide toolbar", action: #selector(toggleToolbar(_:)), keyEquivalent: "")
        item.target = self
        item.image = Self.blankIcon
        return item
    }()

    private lazy var trafficLightsItem: NSMenuItem = {
        let item = NSMenuItem(title: "Hide traffic lights", action: #selector(toggleTrafficLights(_:)), keyEquivalent: "")
        item.target = self
        item.image = Self.blankIcon
        return item
    }()

    private lazy var editTabItem: NSMenuItem = {
        let item = NSMenuItem(title: "Edit current tab\u{2026}", action: #selector(editTab(_:)), keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: "character.textbox", accessibilityDescription: nil)
        return item
    }()

    private lazy var addTabItem: NSMenuItem = {
        let item = NSMenuItem(title: "Add tab\u{2026}", action: #selector(addTab(_:)), keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        return item
    }()

    private lazy var removeTabItem: NSMenuItem = {
        let item = NSMenuItem(title: "Remove current tab", action: #selector(closeTab(_:)), keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
        return item
    }()

    lazy var menu: NSMenu = {
        let m = NSMenu()
        m.addItem(alwaysOnTopItem)
        m.addItem(compactToolbarItem)
        m.addItem(toolbarItem)
        m.addItem(trafficLightsItem)
        m.addItem(NSMenuItem.separator())
        m.addItem(editTabItem)
        m.addItem(NSMenuItem.separator())
        m.addItem(addTabItem)
        m.addItem(removeTabItem)
        m.delegate = self
        return m
    }()

    @objc func toggleAlwaysOnTop(_ sender: NSMenuItem) {
        alwaysOnTop.toggle()
        window?.level = alwaysOnTop ? .floating : .normal
    }

    @objc func toggleCompactToolbar(_ sender: NSMenuItem) {
        compactToolbar.toggle()
        window?.toolbarStyle = compactToolbar ? .unifiedCompact : .unified
    }

    @objc func toggleToolbar(_ sender: NSMenuItem) {
        guard let window else { return }
        let frame = window.frame
        toolbarHidden.toggle()
        if toolbarHidden {
            window.toolbar?.isVisible = false
            window.titlebarAppearsTransparent = true
            window.styleMask.insert(.fullSizeContentView)
        } else {
            window.toolbar?.isVisible = true
            window.titlebarAppearsTransparent = false
            window.styleMask.remove(.fullSizeContentView)
        }
        window.setFrame(frame, display: true)
    }

    @objc func toggleTrafficLights(_ sender: NSMenuItem) {
        guard let window else { return }
        trafficLightsHidden.toggle()
        for buttonType: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(buttonType)?.isHidden = trafficLightsHidden
        }
    }

    @objc func closeTab(_ sender: NSMenuItem) {
        guard let index = tabs.firstIndex(where: { $0.id == selectedTabID }) else { return }
        tabs.remove(at: index)
        if tabs.isEmpty {
            selectedTabID = nil
        } else {
            selectedTabID = tabs[min(index, tabs.count - 1)].id
        }
    }

    @objc func editTab(_ sender: NSMenuItem) {
        guard let window,
              let index = tabs.firstIndex(where: { $0.id == selectedTabID }) else { return }
        let tab = tabs[index]
        urlInputPanel.onSubmit = { [weak self] (url: URL, title: String) in
            guard let self else { return }
            self.tabs[index].title = title
            self.tabs[index].url = url
        }
        urlInputPanel.present(relativeTo: window, url: tab.url.absoluteString, title: tab.title)
    }

    @objc func addTab(_ sender: NSMenuItem) {
        guard let window else { return }
        urlInputPanel.onSubmit = { [weak self] (url: URL, title: String) in
            guard let self else { return }
            let tab = Tab(title: title, url: url)
            self.tabs.append(tab)
            self.selectedTabID = tab.id
        }
        urlInputPanel.present(relativeTo: window)
    }

    private static let tabMenuItemTag = 999

    @objc func selectTab(_ sender: NSMenuItem) {
        let index = sender.representedObject as! Int
        selectedTabID = tabs[index].id
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        // Remove previous dynamic tab items
        menu.items.filter { $0.tag == Self.tabMenuItemTag }.forEach { menu.removeItem($0) }

        // Insert tab items at the top when toolbar is hidden
        if toolbarHidden && !tabs.isEmpty {
            for (i, tab) in tabs.enumerated().reversed() {
                let item = NSMenuItem(title: tab.title, action: #selector(selectTab(_:)), keyEquivalent: "")
                item.target = self
                item.tag = Self.tabMenuItemTag
                item.representedObject = i
                item.state = tab.id == selectedTabID ? .on : .off
                item.image = Self.blankIcon
                menu.insertItem(item, at: 0)
            }
            let sep = NSMenuItem.separator()
            sep.tag = Self.tabMenuItemTag
            menu.insertItem(sep, at: tabs.count)
        }

        // Update static items
        alwaysOnTopItem.state = alwaysOnTop ? .on : .off
        compactToolbarItem.state = compactToolbar ? .on : .off
        toolbarItem.title = toolbarHidden ? "Show toolbar" : "Hide toolbar"
        trafficLightsItem.title = trafficLightsHidden ? "Show traffic lights" : "Hide traffic lights"
        let hasTab = selectedTabID != nil
        editTabItem.isEnabled = hasTab
        removeTabItem.isEnabled = hasTab
    }

    func install(on window: NSWindow) {
        guard self.window == nil else { return }
        self.window = window

        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { [weak self] event in
            guard let self, let window = self.window, event.window === window else { return event }
            let contentRect = window.contentLayoutRect
            if event.locationInWindow.y > contentRect.maxY {
                let point = window.contentView!.convert(event.locationInWindow, from: nil)
                self.menu.popUp(positioning: nil, at: point, in: window.contentView!)
                return nil
            }
            return event
        }
    }

    func apply(_ config: WindowConfig) {
        if let tabConfigs = config.tabs {
            tabs = tabConfigs.map { Tab(title: $0.title, url: $0.url) }
            selectedTabID = tabs.first?.id
        }
        if let value = config.alwaysOnTop {
            alwaysOnTop = value
            window?.level = value ? .floating : .normal
        }
        if let value = config.compactToolbar {
            compactToolbar = value
            window?.toolbarStyle = value ? .unifiedCompact : .unified
        }
        if let value = config.toolbarHidden, value != toolbarHidden {
            toggleToolbar(NSMenuItem())
        }
        if let value = config.trafficLightsHidden {
            trafficLightsHidden = value
            for buttonType: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
                window?.standardWindowButton(buttonType)?.isHidden = value
            }
        }
        if let frame = config.window, let window {
            let current = window.frame
            let x = frame.x ?? current.origin.x
            let y = frame.y ?? current.origin.y
            let w = frame.width ?? current.size.width
            let h = frame.height ?? current.size.height
            window.setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)
        }
    }

    deinit {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }
}

struct WindowAccessor: NSViewRepresentable {
    let menuManager: ToolbarMenuManager

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                menuManager.install(on: window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

class WindowDragView: NSView {
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        NSCursor.closedHand.set()
        window?.performDrag(with: event)
        resetCursorRects()
    }
}

struct WindowDragStrip: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowDragView {
        WindowDragView()
    }

    func updateNSView(_ nsView: WindowDragView, context: Context) {}
}

struct ContentView: View {
    @StateObject private var menuManager = ToolbarMenuManager()

    private static let blankURL = Bundle.main.url(forResource: "blank", withExtension: "html")!

    var body: some View {
        WebView(url: menuManager.tabs.first { $0.id == menuManager.selectedTabID }?.url ?? Self.blankURL)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(.container, edges: menuManager.toolbarHidden ? .top : [])
        .overlay(alignment: .top) {
            if menuManager.toolbarHidden {
                WindowDragStrip()
                    .frame(height: 10)
                    .ignoresSafeArea(.container, edges: .top)
            }
        }
        .preferredColorScheme(.dark)
        .background(WindowAccessor(menuManager: menuManager))
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItem(placement: .principal) {
                if menuManager.tabs.isEmpty {
                    Button(action: { menuManager.addTab(NSMenuItem()) }) {
                        Image(systemName: "plus")
                            .frame(minWidth: 40)
                    }
                    .buttonStyle(.borderless)
                } else {
                    Picker("Tab", selection: $menuManager.selectedTabID) {
                        ForEach(menuManager.tabs) { tab in
                            Text(tab.title).tag(Optional(tab.id))
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .configureCurrentWindow)) { _ in
            let isKey = menuManager.window?.isKeyWindow ?? true
            NSLog("[Deepscape] configureCurrentWindow received, isKeyWindow=%@, pendingConfig=%@",
                  isKey ? "true" : "false",
                  AppDelegate.shared.pendingConfig != nil ? "set" : "nil")
            guard isKey else { return }
            let path = AppDelegate.shared.pendingConfigPath
            guard let config = AppDelegate.shared.claimPendingConfig() else { return }
            NSLog("[Deepscape] Applying config (%d tabs)", config.tabs?.count ?? 0)
            menuManager.configPath = path
            menuManager.apply(config)
        }
    }
}

#Preview {
    ContentView()
}
