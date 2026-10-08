//
//  HintLabels.swift
//  Deepscape
//
//  The letter labels keyboard hint navigation paints on its targets, shared by every surface
//  that offers hints (`HintNavigating`) so a browser tab and a terminal label alike.
//

enum HintLabels {
    /// The letters labels are built from, home-row first. `n` is deliberately absent: it is the
    /// key that toggles hints off again in the `hint` layer (`hint.toggleOff`), so it must never
    /// complete a label.
    static let alphabet = Array("sadfjklewcmpgh")

    /// The prefix-free label set for `count` targets. Breadth-first over `alphabet`, dropping
    /// every string used as a parent, then reversing each: the reverse is what makes the set
    /// prefix-free under left-to-right typing — a multi-char label's shared leading char is one
    /// consumed as a parent (so its single-char form isn't in the set), so `f` and `sf` coexist
    /// but `f` and `fs` never do, and a single-letter label fires the instant it's typed.
    static func generate(_ count: Int) -> [String] {
        guard count > 0 else { return [] }
        var out: [String] = [""]
        var offset = 0
        while out.count - offset < count || out.count == 1 {
            let parent = out[offset]
            offset += 1
            for ch in alphabet { out.append(String(ch) + parent) }
        }
        return out[offset ..< offset + count].map { String($0.reversed()) }.sorted()
    }
}
