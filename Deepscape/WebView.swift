//
//  WebView.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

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
