//
//  TerminalLinks.swift
//  Deepscape
//
//  The links visible in a terminal's viewport, copied out of libghostty's
//  `ghostty_deepscape_viewport_links` (ghostty-ext) so they outlive the C list: OSC 8 hyperlinks
//  and the text the configured `link` regexes match (URLs and file paths). Keyboard hint
//  navigation (`TerminalHintController`) labels them.
//

import CoreGraphics
import GhosttyKit

struct TerminalLink: Equatable {
    enum Kind {
        /// An OSC 8 hyperlink; `text` is its target URI, whatever the visible text says.
        case hyperlink
        /// Output a `link` regex matched — a URL or a file path; `text` is the matched text.
        case detected
    }

    let kind: Kind
    let text: String
    /// First and last cell, inclusive, in viewport coordinates and reading order — a link that
    /// soft-wraps ends on a later row than it starts.
    let startCol: Int
    let startRow: Int
    let endCol: Int
    let endRow: Int
}

struct TerminalLinkSnapshot {
    /// In reading order, top to bottom then left to right, so labels are assigned the way the
    /// eye scans the screen.
    let links: [TerminalLink]
    let cellSize: CGSize
    /// The top-left of cell (0, 0) within the terminal view, past its padding.
    let origin: CGPoint

    static let empty = TerminalLinkSnapshot(links: [], cellSize: .zero, origin: .zero)

    /// The top-left corner of a link's first cell within the terminal view (flipped, so y grows
    /// downward).
    func topLeft(of link: TerminalLink) -> CGPoint {
        CGPoint(x: origin.x + CGFloat(link.startCol) * cellSize.width,
                y: origin.y + CGFloat(link.startRow) * cellSize.height)
    }

    /// The links on `surface`'s screen right now. Briefly takes the surface's renderer lock.
    static func collect(from surface: ghostty_surface_t) -> TerminalLinkSnapshot {
        var list = ghostty_deepscape_viewport_links(surface)
        defer { ghostty_deepscape_viewport_links_free(&list) }

        var links: [TerminalLink] = []
        if let base = list.links {
            for i in 0..<Int(list.len) {
                let c = base[i]
                guard let ptr = c.url else { continue }
                let text = String(decoding: UnsafeRawBufferPointer(start: ptr, count: Int(c.url_len)),
                                  as: UTF8.self)
                links.append(TerminalLink(
                    kind: c.kind == GHOSTTY_DEEPSCAPE_LINK_OSC8.rawValue ? .hyperlink : .detected,
                    text: text,
                    startCol: Int(c.start_col), startRow: Int(c.start_row),
                    endCol: Int(c.end_col), endRow: Int(c.end_row)))
            }
        }
        // libghostty lists every OSC 8 link before the regex matches.
        links.sort { ($0.startRow, $0.startCol) < ($1.startRow, $1.startCol) }

        return TerminalLinkSnapshot(
            links: links,
            cellSize: CGSize(width: list.cell_width, height: list.cell_height),
            origin: CGPoint(x: list.origin_x, y: list.origin_y))
    }
}
