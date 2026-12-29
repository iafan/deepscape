//
//  String+WordStarts.swift
//  Deepscape
//
//  Matching typed text against the beginnings of words, shared by the URL history ranking
//  (`URLHistoryRanker`) and the tab type selector's app search (`AppSearchModel`).
//

import Foundation

extension String {
    /// The first occurrence of `prefix` that begins a word — at the start of the string or right
    /// after a separator (".", "-", " ", "/", …) — at or after `start`. Case-sensitive: callers
    /// lowercase both sides.
    func rangeOfWordStart(_ prefix: String, from start: Index? = nil) -> Range<Index>? {
        var searchStart = start ?? startIndex
        while let range = range(of: prefix, range: searchStart..<endIndex) {
            if range.lowerBound == startIndex { return range }
            let before = self[index(before: range.lowerBound)]
            if !before.isLetter && !before.isNumber { return range }
            searchStart = index(after: range.lowerBound)
        }
        return nil
    }

    /// Whether every space-separated part of `query` begins a word of this string, in the order
    /// typed: "li wa" matches "live-wallpapers". An empty query matches everything.
    func matchesWordStarts(of query: String) -> Bool {
        let text = lowercased()
        var start = text.startIndex
        for part in query.lowercased().split(whereSeparator: \.isWhitespace) {
            guard let range = text.rangeOfWordStart(String(part), from: start) else { return false }
            start = range.upperBound
        }
        return true
    }
}
