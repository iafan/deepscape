import SwiftUI

@main
struct DeepscapePreviewApp: App {
    var body: some Scene {
        WindowGroup {
            // A simple switcher over the standalone view harnesses, so each dumb view can be
            // exercised in isolation from the DeepscapePreview scheme.
            TabView {
                URLBarPreview()
                    .tabItem { Text("URL Bar") }
                NoticePanelPreview()
                    .tabItem { Text("Notice Panel") }
                ExternalLinkSheetPreview()
                    .tabItem { Text("External Link") }
                TabEditSheetPreview()
                    .tabItem { Text("Tab Edit") }
                ProcessMonitorPreview()
                    .tabItem { Text("Processes") }
                HintBadgesPreview()
                    .tabItem { Text("Hint Badges") }
                TabWidthPreview()
                    .tabItem { Text("Tab Widths") }
                TabUsagePreview()
                    .tabItem { Text("Tab Usage") }
                TabTypeSelectorPreview()
                    .tabItem { Text("Tab Type Selector") }
            }
        }
    }
}
