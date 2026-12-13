//
//  AddressFieldModel.swift
//  Deepscape
//
//  The editing state of a browser tab's address field — the user's unsubmitted text, the
//  predictive suggestions and their keyboard highlight, the caret, and whether the field holds
//  focus — together with the logic that edits it. It lives on the tab's surface
//  (`SurfaceRegistry.Entry.addressField`), not in `URLBarView`: the bar is rebuilt every time
//  its tab is shown again or moves to another window, and an edit in progress must come back
//  exactly as it was left.
//

import Combine
import Foundation

final class AddressFieldModel: ObservableObject {
    /// The page's address, as the browser reports it (`BrowserNavState`). The field shows it
    /// while nothing is edited.
    @Published private(set) var pageURL = ""
    /// What the field shows in place of `pageURL`: the user's text, or an arrowed-to
    /// suggestion's URL previewed over it. Nil while the field shows the page's address.
    @Published private(set) var editedText: String?
    /// What the user typed, held while the field previews an arrowed-to suggestion's URL in
    /// its place. The popup stays matched against it, and arrowing back out of the list (or
    /// Esc) puts it back. Nil while the field shows the user's own text.
    @Published private(set) var typedText: String?
    /// Predictive matches for the typed text; empty while the popup is closed.
    @Published private(set) var suggestions: [URLHistoryEntry] = []
    /// The highlighted row — put there by the keyboard (with `typedText` held) or a hover.
    @Published var selectedIndex: Int?
    /// The field editor's selection while the field is focused; restored with an edit.
    var selection: NSRange?
    /// Whether the field holds keyboard focus — or held it when its bar was torn down, so
    /// the rebuilt bar takes it back.
    @Published private(set) var wantsFocus = false

    /// The bar currently showing this field (see `barAppeared`), so a focus loss that is really
    /// that bar being torn down can be told from the user moving focus elsewhere.
    private var activeBar: UUID?
    /// Set by an accepted submit: the address it navigates to replaces the edit, even though
    /// the field may still hold focus when the page reports it.
    private var submitted = false

    private let historyProvider: URLHistoryProviding?
    /// Max rows shown in the popup.
    private let suggestionLimit = 8

    init(historyProvider: URLHistoryProviding?) {
        self.historyProvider = historyProvider
    }

    /// The field's text.
    var text: String { editedText ?? pageURL }

    /// The highlighted row, but only when the keyboard put it there — i.e. its URL is
    /// previewed in the field (`typedText` is held). A hover highlights a row without touching
    /// the text, so a pointer resting over the popup must not make Return open that row or
    /// fn-Delete forget it while the field still shows what the user typed.
    var keyboardSelection: Int? {
        guard typedText != nil, let i = selectedIndex, suggestions.indices.contains(i) else { return nil }
        return i
    }

    // MARK: - Page

    /// The page's address changed. A real navigation drops the edit — it was meant for the page
    /// being left — unless the user is still typing in the field; a submitted edit is replaced
    /// by where it led either way.
    func pageURLChanged(_ url: String) {
        guard url != pageURL else { return }
        pageURL = url
        if editedText != nil, !wantsFocus || submitted { discardEdit() }
        submitted = false
    }

    // MARK: - Bar lifecycle and focus

    func barAppeared(_ bar: UUID) { activeBar = bar }

    func barDisappeared(_ bar: UUID) {
        if activeBar == bar { activeBar = nil }
    }

    func focusGained() { wantsFocus = true }

    /// The field lost focus. Acted on a turn later, and only if `bar` is still the one showing
    /// the field: a bar being torn down (its tab switched away, moved to another window) loses
    /// focus too, and that must keep the edit, its popup and its claim on focus for the bar
    /// that replaces it.
    func focusLost(by bar: UUID) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.activeBar == bar else { return }
            self.wantsFocus = false
            self.dismissSuggestions()
        }
    }

    // MARK: - Editing

    /// The user changed the field's text. A pasted multi-line value collapses to its first
    /// non-empty line, so a URL wrapped in whitespace/newlines lands clean. Any edit — including
    /// one to a previewed suggestion's URL — makes the text the query, so there's no typed text
    /// to go back to, and the highlight is dropped so Return submits what was edited.
    func userEdited(_ newValue: String) {
        let value = newValue.contains(where: \.isNewline)
            ? newValue.split(whereSeparator: \.isNewline).lazy
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty } ?? ""
            : newValue
        guard value != text else { return }
        editedText = value
        typedText = nil
        selectedIndex = nil
        submitted = false
        refreshSuggestions()
    }

    /// Re-query the provider for the current text. An empty field shows nothing — the popup
    /// only appears once something is typed; anything typed is matched.
    private func refreshSuggestions() {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, let historyProvider else {
            suggestions = []
            selectedIndex = nil
            return
        }
        suggestions = historyProvider.suggestions(for: query, limit: suggestionLimit)
    }

    /// Move the keyboard highlight by `delta`, wrapping through a "nothing selected" state
    /// at the ends so the user can arrow back out to their typed text.
    func moveSelection(_ delta: Int) {
        guard !suggestions.isEmpty else { return }
        switch selectedIndex {
        case nil:
            selectedIndex = delta > 0 ? 0 : suggestions.count - 1
        case .some(let i):
            let next = i + delta
            selectedIndex = (next < 0 || next >= suggestions.count) ? nil : next
        }
        previewSelection()
    }

    /// Show the keyboard-highlighted suggestion's URL in the field, or the user's typed text
    /// when nothing is highlighted. Only keyboard moves call this — a hover highlights a row
    /// without touching the text, so passing the mouse over the list doesn't rewrite it.
    private func previewSelection() {
        if let i = selectedIndex, suggestions.indices.contains(i) {
            if typedText == nil { typedText = text }
            editedText = suggestions[i].url.absoluteString
        } else {
            restoreTypedText()
        }
    }

    /// Put back the text a suggestion preview replaced, if one is showing.
    private func restoreTypedText() {
        guard let typedText else { return }
        self.typedText = nil
        editedText = typedText
    }

    /// Forget the arrowed-to suggestion (`forget` removes it from history) and drop it from
    /// the list, keeping the highlight on the row that slides into its place so repeated
    /// deletes work.
    func deleteSelectedSuggestion(forget: (URLHistoryEntry) -> Void) {
        guard let i = keyboardSelection else { return }
        forget(suggestions[i])
        suggestions.remove(at: i)
        selectedIndex = suggestions.isEmpty ? nil : min(i, suggestions.count - 1)
        previewSelection()
    }

    /// Return: navigate to the arrowed-to suggestion, or else submit the field's text, through
    /// `submit`. Returns whether the address was accepted — the popup then closes, and the
    /// field gives up focus.
    func commit(submit: (String) -> Bool) -> Bool {
        if let i = keyboardSelection { return choose(suggestions[i], submit: submit) }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, submit(trimmed) else { return false }
        accepted()
        return true
    }

    /// Navigate to a chosen suggestion, reflecting it in the field first.
    func choose(_ entry: URLHistoryEntry, submit: (String) -> Bool) -> Bool {
        let address = entry.url.absoluteString
        editedText = address
        guard submit(address) else { return false }
        accepted()
        return true
    }

    private func accepted() {
        submitted = true
        dismissSuggestions()
    }

    /// Esc: while a suggestion is arrowed to, step back out of the list to the typed text
    /// (the popup stays open). Otherwise discard whatever was typed and restore the page's
    /// address. Returns whether the edit was discarded, so the bar highlights the address
    /// for the user to start over (matching a browser's address bar).
    func escape() -> Bool {
        if keyboardSelection != nil {
            selectedIndex = nil
            restoreTypedText()
            return false
        }
        discardEdit()
        return true
    }

    func dismissSuggestions() {
        suggestions = []
        selectedIndex = nil
        typedText = nil
    }

    private func discardEdit() {
        dismissSuggestions()
        editedText = nil
        selection = nil
    }
}
