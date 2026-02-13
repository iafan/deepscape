//
//  ContentView.swift
//  Stratos
//
//  Created by Igor Afanasyev on 2/12/26.
//

import SwiftUI
import WebKit

struct WebView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> WKWebView {
        let webView = WKWebView()
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        if nsView.url != url {
            nsView.load(URLRequest(url: url))
        }
    }
}

struct ContentView: View {
    @State private var currentURL = URL(string: "https://netflix.com")!

    var body: some View {
        WebView(url: currentURL)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .preferredColorScheme(.dark)
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button("Netflix") {
                        currentURL = URL(string: "https://netflix.com")!
                    }
                }
                ToolbarItem(placement: .automatic) {
                    Button("Prime Video") {
                        currentURL = URL(string: "https://www.amazon.com/gp/video/storefront/")!
                    }
                }
            }
    }
}

#Preview {
    ContentView()
}
