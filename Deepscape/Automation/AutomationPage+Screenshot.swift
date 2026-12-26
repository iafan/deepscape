//
//  AutomationPage+Screenshot.swift
//  Deepscape
//
//  Takes a picture of a controlled page: the part of it in view, all of it, or one element.
//

import WebKit

extension AutomationPage {
    enum ImageFormat: String {
        case png, jpeg

        /// The format a file's name asks for.
        init(fileName: String) {
            self = ["jpg", "jpeg"].contains((fileName as NSString).pathExtension.lowercased()) ? .jpeg : .png
        }
    }

    enum Subject {
        case view
        /// All of it, with the images it puts off loading until they're scrolled to.
        case page
        /// Scrolled into view first, and whole even if it doesn't fit there.
        case element(Target)
    }

    struct Screenshot {
        let data: Data
        /// In pixels, which on a Retina display are two to a point.
        let width: Int, height: Int
    }

    /// How long the page's images may take, in seconds. Past that, it's taken without the rest.
    private static let imageWait: TimeInterval = 10

    func screenshot(of subject: Subject, format: ImageFormat) async throws -> Screenshot {
        if case .page = subject {
            let wait = min(Self.imageWait, max(0, deadline.timeIntervalSinceNow) / 2)
            _ = try await callScript("__dsPage.loadImages(options)", ["milliseconds": wait * 1000])
        }
        let pixels = try await still(subject)
        // Off the main thread, which a long page would hold up.
        let data = await Task.detached { Self.encode(pixels, format) }.value
        guard let data else { throw Self.failure(nil) }
        return Screenshot(data: data, width: pixels.width, height: pixels.height)
    }

    /// A picture of `subject` where it was before and after: a page that's still loading can move it
    /// in between, leaving the picture of something else. One that never rests is taken as it comes.
    private func still(_ subject: Subject) async throws -> CGImage {
        var area = try await measure(subject)
        for _ in 0..<10 {
            let picture = try await draw(area)
            let now = try await measure(subject)
            if now == area { return picture }
            area = now
            try await pause(waitingFor: "the page to hold still")
        }
        return try await draw(area)
    }

    // MARK: - Measuring

    private enum Area: Equatable {
        case view
        /// A part of the view.
        case inView(CGRect)
        /// A part of the page that doesn't fit in the view, or all of it, and the page's size.
        case onPage(CGRect, page: CGSize)
    }

    /// Where `subject` is, in the view's points.
    private func measure(_ subject: Subject) async throws -> Area {
        let found: [String: Any]
        switch subject {
        case .view: return .view
        case .page: found = try await callScript("__dsPage.extent()", [:])
        case .element(let target): found = try await callScript("__dsPage.show(options)", target.options)
        }
        // From the page's CSS pixels, zoomed.
        let zoom = webView.pageZoom * webView.magnification
        func rect(_ key: String) -> CGRect? {
            guard let numbers = found[key] as? [Double], numbers.count == 4,
                  numbers[2] >= 1, numbers[3] >= 1 else { return nil }
            return CGRect(x: numbers[0] * zoom, y: numbers[1] * zoom,
                          width: numbers[2] * zoom, height: numbers[3] * zoom)
        }
        if let visible = rect("view") { return .inView(visible) }
        if let part = rect("area"), let page = rect("page") { return .onPage(part, page: page.size) }
        guard case .element(let target) = subject else { throw Self.failure(nil) }
        throw AutomationError(code: "not-found", message: "\(target.description) isn’t visible")
    }

    // MARK: - Drawing

    /// The most pixels a page may have to be drawn whole, at four bytes each in memory.
    private static let maxPixels: CGFloat = 200_000_000

    private func draw(_ area: Area) async throws -> CGImage {
        let configuration = WKSnapshotConfiguration()
        switch area {
        case .view:
            return try await snapshot(configuration)
        case .inView(let rect):
            configuration.rect = rect
            return try await snapshot(configuration)
        case .onPage(let part, let page):
            // Without this private setting, all that's outside the view comes out blank. With it,
            // the picture is always of the whole page, so the part is cut from that.
            guard configuration.responds(to: Selector(("_setUsesContentsRect:"))) else {
                throw AutomationError(code: "failed", message: "this version of macOS can only take what’s in view")
            }
            let screenScale = webView.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
            guard page.width * page.height * screenScale * screenScale <= Self.maxPixels else {
                throw AutomationError(code: "too-large", message: "the page is too long to take a picture of")
            }
            configuration.setValue(true, forKey: "usesContentsRect")
            let whole = try await snapshot(configuration)
            let scale = CGFloat(whole.width) / page.width
            let cut = CGRect(x: (part.minX * scale).rounded(), y: (part.minY * scale).rounded(),
                             width: (part.width * scale).rounded(), height: (part.height * scale).rounded())
            guard let picture = whole.cropping(to: cut) else { throw Self.failure(nil) }
            return picture
        }
    }

    private func snapshot(_ configuration: WKSnapshotConfiguration) async throws -> CGImage {
        let image: NSImage = try await answer(waitingFor: "the screenshot") { finish in
            webView.takeSnapshot(with: configuration) { image, error in
                finish(image.map { .success($0) } ?? .failure(Self.failure(error)))
            }
        }
        guard let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw Self.failure(nil) }
        return pixels
    }

    private nonisolated static func encode(_ image: CGImage, _ format: ImageFormat) -> Data? {
        let bitmap = NSBitmapImageRep(cgImage: image)
        switch format {
        case .png: return bitmap.representation(using: .png, properties: [:])
        case .jpeg: return bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.85])
        }
    }

    private static func failure(_ error: Error?) -> AutomationError {
        AutomationError(code: "failed", message: error?.localizedDescription ?? "the page couldn’t be drawn")
    }
}
