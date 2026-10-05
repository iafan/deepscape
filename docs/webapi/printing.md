# Printing

`window.print()` does nothing in a stock embedded `WKWebView` — WebKit fires no
delegate and shows no panel — so a page that offers a "Print" button (invoices,
receipts, boarding passes, article "print" links) appears to do nothing when clicked.

Deepscape wires it up Chrome-style: `window.print()` renders the document to a **PDF**
in `~/Downloads` and opens it in a new Deepscape window. The PDF comes from WebKit's
real print pipeline, so `@media print` rules and page breaks apply, and its page size
follows the document's CSS `@page { size }` (e.g. a 16:9 slide deck), falling back to
the default paper when there is none. (This replaces the macOS print panel for now; a
custom preview/settings dialog is planned.)

This is implemented in `Deepscape/WebView+Print.swift`. WebKit routes `window.print()`
to the private `_webView:printFrame:…` UI-delegate SPI — the native hook a browser
embedder uses; the public `WKUIDelegate` has none. It hands us the frame that called
`print()`, which we render with WebKit's private per-frame operation
`_printOperationWithPrintInfo:forFrame:` so a `window.print()` from an iframe prints
only that frame's document (a top-frame call prints the whole page). The resulting
`NSPrintOperation` is redirected to save a PDF rather than drive a printer.

Both SPIs are undocumented but long-stable, and used defensively: the frame handle is
treated as opaque, the delegate selectors are matched exactly, and the per-frame
operation is used only when the web view responds to it. A future macOS that renamed or
re-signed either one degrades — the print button does nothing, or prints the whole page
instead of the frame — rather than crashing.

## What's supported

- **`window.print()`** — from the main frame (prints the whole page) or any subframe
  (prints just that frame's document). Honors the page's `@media print` stylesheet and
  CSS page breaks.
- **⌘P / File → Print…** — prints the focused browser tab's top-level document through
  the same PDF flow, as if the page had called `window.print()` — even on a page that
  replaced `window.print` with its own handler. The item is enabled only while a browser
  page has focus; it greys out for terminals and other surfaces.

## What's not supported

- **Print styling beyond CSS.** `@page` size/margins and `@media print` rules apply as
  WebKit renders them; there is no native override of margins or scaling.

## Example

```js
// A "Print receipt" button:
document.getElementById('print').addEventListener('click', () => window.print());
```

Next: [Named Targets](named-targets.md)
