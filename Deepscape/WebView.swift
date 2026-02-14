//
//  WebView.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import SwiftUI
import WebKit

private let customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.2 Safari/605.1.15"

struct WebView: NSViewRepresentable {
    let url: URL

    private static let consoleLoggerScript = WKUserScript(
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

    private static let injectCSSScript: WKUserScript = {
        let css = try! String(contentsOf: Bundle.main.url(forResource: "inject", withExtension: "css")!, encoding: .utf8)
        let escaped = css.replacingOccurrences(of: "\\", with: "\\\\")
                         .replacingOccurrences(of: "`", with: "\\`")
                         .replacingOccurrences(of: "$", with: "\\$")
        return WKUserScript(
            source: """
                (function() {
                    const style = document.createElement('style');
                    style.textContent = `\(escaped)`;
                    (document.head || document.documentElement).appendChild(style);
                })();
                """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
    }()

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let config = WKWebViewConfiguration()
        config.preferences.isElementFullscreenEnabled = true
        config.userContentController.addUserScript(Self.consoleLoggerScript)
        config.userContentController.add(context.coordinator, name: "logger")
        config.userContentController.addUserScript(Self.injectCSSScript)

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = customUserAgent
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.load(URLRequest(url: url))

        let container = WebViewContainer()
        container.addSubview(webView)
        context.coordinator.wkWebView = webView
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let webView = context.coordinator.wkWebView else { return }
        if webView.url != url {
            webView.load(URLRequest(url: url))
        }
    }

    class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
        weak var wkWebView: WKWebView?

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
