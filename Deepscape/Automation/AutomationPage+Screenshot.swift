//
//  AutomationPage+Screenshot.swift
//  Deepscape
//
//  Takes a picture of a controlled page: the part of it in view, or one element.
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

    struct Screenshot {
        let data: Data
        /// In pixels, which on a Retina display are two to a point.
        let width: Int, height: Int
        /// Whether part of the element didn't fit in the page's view.
        let isCropped: Bool
    }

    /// The page as it looks, or the one element matching `selector`, scrolled into view first.
    func screenshot(of selector: String?, format: ImageFormat) async throws -> Screenshot {
        let configuration = WKSnapshotConfiguration()
        var isCropped = false
        if let selector {
            let area = try await callScript("__dsPage.show(options)", ["selector": selector])
            guard let numbers = area["rect"] as? [Double], numbers.count == 4, numbers[2] >= 1, numbers[3] >= 1 else {
                throw AutomationError(code: "not-found", message: "“\(selector)” isn’t visible")
            }
            // CSS pixels to the web view's points.
            let scale = webView.pageZoom * webView.magnification
            configuration.rect = CGRect(x: numbers[0] * scale, y: numbers[1] * scale,
                                        width: numbers[2] * scale, height: numbers[3] * scale)
            isCropped = area["cropped"] as? Bool ?? false
        }
        let image: NSImage = try await answer(waitingFor: "the screenshot") { finish in
            webView.takeSnapshot(with: configuration) { image, error in
                finish(image.map { .success($0) } ?? .failure(Self.failure(error)))
            }
        }
        guard let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let data = NSBitmapImageRep(cgImage: pixels).representation(
                  using: format == .png ? .png : .jpeg, properties: format == .png ? [:] : [.compressionFactor: 0.85])
        else { throw Self.failure(nil) }
        return Screenshot(data: data, width: pixels.width, height: pixels.height, isCropped: isCropped)
    }

    private static func failure(_ error: Error?) -> AutomationError {
        AutomationError(code: "failed", message: error?.localizedDescription ?? "the page couldn’t be drawn")
    }
}
