# Implementing print / print-to-PDF — findings & plan

Working notes on wiring `window.print()` into Deepscape's WebKit tabs, and on a
Chrome-style "print to PDF that fits the media" flow. Records what WebKit does and
does not give us, the dead ends we hit (so we don't re-try them), and the design we
landed on. Code lives in `Deepscape/WebView+Print.swift`.

## Goal

1. Make `window.print()` do something (a stock `WKWebView` shows no panel for it).
2. Beyond the system panel: a Chrome-like flow where `window.print()` produces a PDF
   whose **page size matches the content's own `@page` size** (e.g. a 16:9 slide),
   not the default printer paper.

## What WebKit gives us (and doesn't)

- **No public callback for `window.print()`.** The public `WKUIDelegate` has nothing;
  WebKit silently swallows the call.
- **Private UI-delegate SPI `_webView:printFrame:…`** *is* dispatched on
  `window.print()`. Two selector generations exist; we implement both and WebKit calls
  the most specific:
  - `_webView:printFrame:pdfFirstPageSize:completionHandler:` (current)
  - `_webView:printFrame:` (older)
  It hands us a `_WKFrameHandle` for the calling frame.
- **`pdfFirstPageSize` is always `0×0` in practice** — do not rely on it for the page
  size.
- **Private per-frame print operation `_printOperationWithPrintInfo:forFrame:`** builds
  an `NSPrintOperation` scoped to a single frame, using the handle from the SPI. This
  works and is how an iframe's `window.print()` prints only that frame.
- **WebKit ignores the CSS `@page { size }`** when it paginates — it always uses the
  `NSPrintInfo` paper (default Letter). So honoring `@page` size is *our* job: we must
  learn the size and set `NSPrintInfo.paperSize` ourselves.

All three private bits are undocumented but long-stable. We use them defensively: the
frame handle is treated as an opaque object (never dereferenced), selectors are matched
exactly, and each is guarded so a future macOS degrades rather than crashes.

## The PoC (current behavior)

`window.print()` → the SPI renders the calling frame to a **print-styled** PDF (WebKit's
real print pipeline redirected to a save-to-PDF job, so `@media print` + pagination
apply, unlike a screen-render `createPDF`) → saved to `~/Downloads` → opened in a new
Deepscape browser window at its `file:` URL. A real version would replace the new-window
step with our own preview/settings dialog.

### Gotchas baked into the code (each cost a debugging round)

- **Deadlock with `run()`.** Rendering a `WKWebView`'s pages needs the web content
  process over IPC serviced on the main runloop. Synchronous `NSPrintOperation.run()`
  spins its own nested loop and deadlocks (spinning pinwheel, force-quit). Use
  `runModal(for:…)`, which renders asynchronously.
- **Off-main-thread crash.** `runModal` runs the operation on a background thread, so its
  `didRun` callback fires off-main. Creating the result window there throws — hop back to
  the main thread first.
- **`runModal`'s `didRun` is a target/selector**, not a closure, and the operation
  outlives the delegate call — hence the small self-retaining `PrintToPDFCompletion`
  helper.

## Fitting the media: getting the page size right

Once we set `NSPrintInfo.paperSize` to the content's page size, several sub-pixel issues
surfaced. All are settled in `writePDFAndOpen`:

- **Round the paper to whole points, don't floor.** Content rasterizes on a 96dpi pixel
  grid, so a `13.333in` page is `1280px = exactly 960pt`. Flooring `959.976 → 959`
  undershoots that grid; WebKit then shrinks the content to fit the narrower width,
  leaving a ~1px white seam (content came up short in height). Rounding to `960` lands on
  the grid and fills the page exactly. An integer size also avoids fractional-page
  rounding in PDF viewers.
- **Turn off centering.** `NSPrintInfo` centers content by default
  (`isHorizontallyCentered` / `isVerticallyCentered` = true), which shifts full-bleed
  content by up to a pixel against a same-size page. Set both false (top-left origin).
- **Zero the margins.**
- **Edge-flush 1px lines are viewer-dependent.** After the above, output is pixel-correct
  in Deepscape (WebKit) and Chromium. macOS Preview still trims the outermost column of a
  line drawn *exactly* on the page boundary — a rasterizer edge behavior, not a PDF
  defect. Nothing in the print pipeline fixes it; real full-bleed content solves it with
  authored **bleed** (color extends past the page box), which is a document concern.

## The hard part: which frame is printing, and its `@page` size

To size the paper we need the **printing frame's own** `@page` size, resolved *before*
we render. This is where most of the design effort went. Approaches, in order tried:

### ❌ Parse `@page` on the native side
Rejected: brittle string work, and there's no resolved-DOM equivalent anyway. We resolve
in JS instead (the CSS engine's home turf) and return pixels. The resolver
(`PrintPageSizeProbe`) recurses into `@media`/grouping rules (a very common place for
`@page`) and maps keyword sizes (A4, letter, landscape, …).

### ❌ Probe the main frame + walk same-origin iframes
Rejected: not frame-accurate. It takes the *first* `@page` in the tree, so printing the
outer page (no `@page`) wrongly picks up an inner iframe's `@page`, and it can't reach
cross-origin frames. Confirmed misbehaving on the 3-slide test page.

### ❌ `beforeprint` DOM event (injected in all frames)
The idea: a `beforeprint` listener in the printing frame measures its own `@page` and
posts it to the host. **Fatal flaw, confirmed by logs: WebKit fires `beforeprint` during
the print *render*, ~2ms after `runModal` starts — i.e. after we've already had to choose
the paper size.** The event that tells us the size only fires while producing the output
we needed the size for. Chicken-and-egg; no timeout tuning fixes it.

### ❌ Private frame-eval SPI `_evaluateJavaScript:inFrame:inContentWorld:completionHandler:`
The idea: run the resolver in the exact printing frame using the `_WKFrameHandle` from the
print SPI. **Crashed on the first print.** `responds(to:)` only checks the selector
*name*; the real method's *signature* differs from what we declared (almost certainly
`inFrame:` takes a `WKFrameInfo`, not a `_WKFrameHandle` — and we only hold the handle).
Calling it through `unsafeBitCast` with the wrong types corrupts the call. **Takeaway:
never call a private method that takes a typed object + block via `unsafeBitCast`** — it's
categorically unsafe, unlike SPIs we implement ourselves or ones taking simple args.

## The plan: bridge `window.print()`

The frame that calls `window.print()` *is* the printing frame, and it can measure its own
`@page` before anything native happens. So inject an **all-frames `window.print()`
override** (capture the native `print` at document-start):

1. On call, the wrapper — running in the printing frame — resolves *that frame's* `@page`
   size in JS (`PrintPageSizeProbe`) and `postMessage`s it to the host.
2. Then it calls the **captured native `window.print()`**, which drives WebKit's normal
   path → fires the existing `_webView:printFrame:` SPI with a valid handle.
3. The SPI renders per-frame (`_printOperationWithPrintInfo:forFrame:`) using the size the
   wrapper just posted.

### Why the ordering works (and `beforeprint` didn't)
We control the order: the wrapper posts the size, *then* calls native print. Both travel
the same web→UI IPC connection, which is FIFO, so the size message is processed **before**
the print request reaches the SPI — the size is there when the SPI fires. `beforeprint`
failed because *WebKit* chose when to dispatch it (late, mid-render); here we post first,
before triggering print. Safety net: if the size hasn't landed, the SPI waits for it (it's
guaranteed in flight) — it never silently falls back to Letter when the wrapper ran.

### Why this is the right shape
- **Frame-accurate for free** — the wrapper *is* the printing frame; `message.frameInfo`
  confirms it.
- **Cross-origin iframes work** — user scripts inject into every frame regardless of
  origin, unlike CSSOM reads.
- **No new private surface** — uses only the two private SPIs that already work
  (`_webView:printFrame:` for the handle, `_printOperationWithPrintInfo:forFrame:` for the
  render); nothing that can crash on a signature change.
- **No degraded iframe printing.** Default paper only occurs if our wrapper never ran
  (e.g. a page that replaced `window.print` itself) — out of our control, and acceptable
  there.

### To validate when implementing
Log the message-vs-SPI order once to confirm the FIFO assumption (size handler runs before
the SPI). If it ever isn't ordered, the SPI simply waits for the size that's already en
route — still no degradation.

### Alternative (not chosen)
Drive the *entire* print from the message: the wrapper posts `{size}`, native uses
`message.frameInfo`'s private `_handle` to build the per-frame operation, skipping the
`_webView:printFrame:` SPI. Fully race-free (size + frame in one message) but reintroduces
a private property (`WKFrameInfo._handle`). Prefer keeping the SPI for the handle; fall
back to this only if the FIFO ordering turns out unreliable.

## Open product question

The PoC opens the PDF in a new window. The real feature is a Chrome-style
preview/settings dialog (destination, paper, scale, margins, background graphics), built
on this same pipeline — `NSPrintOperation` → temp PDF → `PDFView` preview, re-rendered on
each control change; "Save as PDF" keeps the file, "Print" sends the same `NSPrintInfo` to
a printer.
