# File System Access API — Security Findings & Hardening Notes

Notes from a security review of Deepscape's File System Access API polyfill
(`Deepscape/FileSystemAPIBridge.swift`, added in commit `b0858ce`), comparing it
to how Chromium gates the same API. This documents the gaps, why they matter for
Deepscape specifically, and how to close them.

## Threat model

Deepscape's browser tabs load **arbitrary web content, including third-party
iframes** (ads, embeds, trackers). So "a malicious page" and "a malicious nested
frame" are both in scope — these are not hypothetical for a general-purpose
browser. The macOS app sandbox is a backstop (powerbox limits access to
user-selected files), but it does **not** replace the per-origin, per-gesture
gating that the web API is supposed to provide.

Chromium enforces a layered model: secure-context only, cross-origin iframes
blocked by default (Permissions-Policy), a transient user-activation requirement,
separate read vs. readwrite permissions with prompts on upgrade, and a blocklist
of sensitive files/directories. Our polyfill currently implements none of these —
it relies solely on the sandbox plus the fact that the user picks a file in a
native panel.

## Findings

Ranked by severity.

### 1. Read-handle → silent write escalation (most serious)

**Chromium:** `showOpenFilePicker()` grants **read-only**. Getting write access
requires `requestPermission({ mode: 'readwrite' })`, which shows a prompt.

**Deepscape:** we do not separate read from write. `createWritable()` / `close()`
will overwrite any handle, including one returned by `showOpenFilePicker`.
`queryPermission()` / `requestPermission()` are hardcoded to return `'granted'`.
Compounding this, macOS **powerbox grants read-write** access on `NSOpenPanel`
selections, so the sandbox does not stop the write either.

**Impact:** a page convinces the user to "open" a file to view it, then silently
overwrites it — no second dialog, no gesture. The user believes they granted read
access only.

**Fix:** track per-handle write authorization. Mark handles from the open picker
as read-only; handles from the save picker as writable. In the native `write`
handler, reject a write to a read-only handle unless it has been explicitly
upgraded. Wire `requestPermission({ mode: 'readwrite' })` to a native confirmation
(an `NSAlert` or a real save panel) that flips the flag, and make
`queryPermission` report the true state.

### 2. No cross-origin iframe restriction

**Chromium:** the pickers are blocked in cross-origin iframes by default, gated by
Permissions-Policy.

**Deepscape:** the polyfill is injected with `forMainFrameOnly: false`, and the
native handler performs **no** frame or origin check at all. (Contrast
`DeepscapeBridge`, which checks `message.frameInfo.isMainFrame` and the URL scheme
on every message.) So an embedded ad/tracker iframe can trigger native file
dialogs.

**Fix:** enforce in the native `userContentController(...)` handler — require
`message.frameInfo.isMainFrame` (or, if nested frames must be supported, that the
frame is same-origin with the top document) before presenting any panel. Native
enforcement is the real boundary; a JS-side check can be redefined by a compromised
page.

### 3. No secure-context requirement

**Chromium:** available only in secure contexts (HTTPS / localhost / `file:`).

**Deepscape:** the polyfill installs on any scheme, `http:` included. A plaintext
or MITM'd page gets native file access.

**Fix:** gate injection on `window.isSecureContext` in the polyfill, and/or reject
in the native handler when the frame origin's scheme is not
https / localhost / file / deepscape.

### 4. No transient user-activation requirement

**Chromium:** requires a user gesture (transient activation) to open a picker.

**Deepscape:** the panel is shown whenever JS calls the method — a page can open a
dialog on load or spam them. Lower impact on its own (the user still has to pick a
file), but combined with finding #2 it lets an iframe surprise the user with a
native dialog.

**Fix:** check `navigator.userActivation.isActive` in the polyfill before posting
to native.

### 5. No sensitive-path blocklist

**Chromium:** blocks or warns on dangerous targets even when user-picked — system
directories, dotfiles, `~/.ssh`, `~/Library`, executables, etc.

**Deepscape:** relies solely on the sandbox plus the user's selection, which still
permits overwriting `~/.zshrc`, `~/.ssh/config`, shell profiles, and similar if the
user confirms in the panel.

**Impact / priority:** lowest — there is always a native confirmation dialog, and
fully matching Chromium's blocklist is a large, OS-specific effort. A small denylist
covering the worst offenders (home-directory dotfiles, `~/.ssh`) would still help.

**Fix:** validate the chosen URL against a denylist in the native `write` (and
optionally `getFile`) handler before proceeding.

## Documentation gap

`docs/webapi/file-system-access-api.md` currently frames the sandbox as the safety
story ("no extra entitlements required") without noting these deviations from
standard browser behavior. Whatever gating we adopt, the "What's not supported"
section there should also enumerate the intentional security differences so page
authors are not misled about the guarantees.

## Recommended order of work

- **Do first (before this is exposed to untrusted sites):** findings **#1** and
  **#2**. These allow genuinely surprising outcomes — silent overwrite, and
  third-party-iframe-initiated access.
- **Cheap to add alongside:** **#3** and **#4**.
- **Later / best-effort:** **#5**.

All of #1–#4 live in `Deepscape/FileSystemAPIBridge.swift` (the native handler is
the enforcement point; the polyfill provides the matching JS surface). Update
`docs/webapi/file-system-access-api.md` in the same change.
