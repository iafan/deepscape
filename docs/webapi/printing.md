# Printing

`window.print()` does nothing in a stock embedded `WKWebView` — WebKit fires no
delegate and shows no panel — so a page that offers a "Print" button (invoices,
receipts, boarding passes, article "print" links) appears to do nothing when clicked.

Deepscape wires it up so `window.print()` raises the **standard macOS print panel**,
the same as Safari or a Chromium browser. From there the user can pick a printer,
adjust page setup, or **save the page as a PDF** (the print panel's Preview / PDF
menu).

This is implemented in `Deepscape/WebView+Print.swift`. WebKit routes `window.print()`
to the private `_webView:printFrame:…` UI-delegate SPI — the native hook a browser
embedder uses; the public `WKUIDelegate` has none. It hands us the frame that called
`print()`, which we render with WebKit's private per-frame operation
`_printOperationWithPrintInfo:forFrame:` so a `window.print()` from an iframe prints
only that frame's document (a top-frame call prints the whole page). The resulting
`NSPrintOperation` runs as a sheet over the tab's window — modal to just that tab, like
the [JavaScript dialogs](../user-interface.md) and the file picker.

Both SPIs are undocumented but long-stable, and used defensively: the frame handle is
treated as opaque, the delegate selectors are matched exactly, and the per-frame
operation is used only when the web view responds to it. A future macOS that renamed or
re-signed either one degrades — the print button does nothing, or prints the whole page
instead of the frame — rather than crashing.

## What's supported

- **`window.print()`** — from the main frame (prints the whole page) or any subframe
  (prints just that frame's document). Honors the page's `@media print` stylesheet and
  CSS page breaks.
- **Save as PDF** — via the print panel's PDF menu; no separate API needed.

## What's not supported

- **The browser's own Cmd-P / File → Print menu.** Printing is page-driven
  (`window.print()`) only; there is no app menu command yet.
- **Print styling beyond CSS.** `@page` size/margins and `@media print` rules apply as
  WebKit renders them; there is no native override of margins or scaling.

## Example

```js
// A "Print receipt" button:
document.getElementById('print').addEventListener('click', () => window.print());
```
