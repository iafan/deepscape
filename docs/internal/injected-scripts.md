# Injected Scripts — Resource Files with Debug Preprocessing

This is the "start here" for content scripts that Deepscape injects into web pages
(`WKUserScript`). It exists so a script with optional/debug-only code lives as a real `.js`
file whose debug regions are a **function of the build**, rather than a giant inline Swift
string with runtime `if (DEBUG)` guards over code that ships on every page regardless.

`HintNavigation` is the reference implementation.

## Mental model

An injected script is authored as a standalone `.js` file, loaded from the bundle at runtime,
and passed through `JSPreprocessor` before it becomes a `WKUserScript`. The preprocessor strips
`//#if <NAME>` … `//#endif` regions whose `NAME` is not defined true — so the exact source a
page receives depends on the Swift flags, and debug code is absent (not merely inert) unless its
switch is on.

Two pieces split the concern:

- **Script** — `resources/injected-scripts/<name>/script.js`: the DOM logic, with optional code
  fenced in `//#if <NAME>` regions. The markers are plain `//` comments, so the file stays valid,
  lintable JS on its own.
- **Wiring** — Swift: a `static let userScript` builds the script lazily on first access (that's
  when `WebView.addAllScripts` reads it) via `JSPreprocessor.loadScript(_:defines:)`, mapping each
  `//#if` name to a Swift flag.

## Where scripts live

`resources/` is a **folder reference** in the Xcode project (a blue folder copied into the bundle
preserving structure), so a new file under `resources/injected-scripts/<name>/` is bundled
automatically — no `project.pbxproj` edit. At runtime it resolves to
`Bundle.main.resourceURL/resources/injected-scripts/<name>/script.js`, which is what
`JSPreprocessor.loadScript` opens.

## Adding or migrating a script

1. Put the JS at `resources/injected-scripts/<name>/script.js`.
2. Fence any debug-only code in regions:

   ```js
   //#if DEBUG_TRACE
   function traceRecord(el) { … }
   //#endif
   ```

   Regions nest — a region inside a stripped region stays stripped. An `//#endif` with no open
   region is ignored; an unclosed region ends at EOF.
3. In the Swift owner, keep the flags as `static let` bools and build the script from them:

   ```swift
   static let DEBUG_TRACE = false

   static let userScript = WKUserScript(
       source: JSPreprocessor.loadScript("<name>", defines: ["DEBUG_TRACE": DEBUG_TRACE]),
       injectionTime: .atDocumentStart,
       forMainFrameOnly: false,
       in: world
   )
   ```

To use a trace: flip the flag to `true`, rebuild, reproduce, then `tail ~/.deepscape/session-debug.log`
(the debug build's file). Flip it back before committing.

## What this does and does not give you

- **Does**: keep debug code out of the page when the flag is off; flags stay one-line Swift
  constants (flip + rebuild); the script is a real editable/lintable file.
- **Does not**: remove the `.js` template from the `.app` bundle — the full source (debug regions
  included) still sits in `Contents/Resources/…`; it is simply never injected or run. Removing the
  text from the binary entirely would require a build-phase preprocessor keyed off a build setting
  (see `debug-vs-release-builds.md` for the build-config split), which trades the one-line Swift
  flag for a build setting. "Not injected, not running" was deemed enough here.

## Other inline bridges

Several bridges still hold their JS as inline Swift strings (`LinkHoverBridge`, `MediaWakeBridge`,
`NotificationAPIBridge`, `FileSystemAPIBridge`, …). They can migrate to this convention when
touched; `JSPreprocessor` and the `resources/injected-scripts/` layout are shared, not
hint-navigation-specific.

Not every script fits the single-`script.js` shape. The ad blocker keeps its engine parts at
`resources/injected-scripts/adblock/adblock-{common,cosmetic,scriptlets}.js` and reads them with
`JSPreprocessor.load("adblock/<part>.js")` (the shared lower-level reader), then assembles them
with an embedded rule slice in `AdBlockUserScripts` — a multi-file, assembled variant rather than a
single preprocessed script. `load(_:defines:)` is the common entry point for both shapes; `//#if`
stripping is simply a no-op when a file has no markers.
