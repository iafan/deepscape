# Ghostty Clipboard Permissions — Findings & Improvement Notes

Notes from the libghostty upgrade to `7b47213f9`, which redesigned the
clipboard C API. This documents how the new API works, what Deepscape
currently does, and what we could adopt.

## What changed in the API

The old callbacks passed clipboard data as a single null-terminated C string
(implicitly `text/plain`, not binary-safe):

- `read_clipboard_cb(userdata, loc, state) -> bool`
- `confirm_read_clipboard_cb(userdata, str, state, request)`
- completed via `ghostty_surface_complete_clipboard_request(surface, cString, state, confirmed)`

The new API is MIME-aware, binary-safe, and structured around:

```c
typedef struct {
  const char *mime;   // e.g. "text/plain", "image/png"
  const char *data;   // binary-safe, NOT necessarily null-terminated
  size_t len;         // explicit length
} ghostty_clipboard_content_s;
```

Key differences:

1. **Multiple representations** per read/write (plain text *and* an image, etc.).
2. **Binary-safe** (`data` + explicit `len`) — supports embedded NULs and
   non-text payloads (images via the Kitty protocol).
3. **Requested-MIME awareness** — `read_clipboard_cb` receives the MIME types
   the terminal wants (`mimes`, `mimesLen`) plus a `list` flag (does it want an
   enumeration of *available* types?), so an app can serve only what's asked.
4. **Structured completion** — fill a `ghostty_clipboard_complete_s`
   (`contents`/`contents_len`, `available`/`available_len`, `confirmed`,
   `remember`) and pass a pointer to
   `ghostty_surface_complete_clipboard_request(surface, &complete, state)`.
5. **Richer confirmation** — `confirm_read_clipboard_cb` receives a
   `ghostty_clipboard_confirm_s` describing exactly what *would* be disclosed:
   the contents, available types, the requesting program's `name`, and a
   `can_remember` flag.
6. **Typed read result** — `read_clipboard_cb` returns
   `ghostty_clipboard_read_result_e`: `STARTED` / `UNAVAILABLE` / `UNSUPPORTED`
   (was a `bool`).

## What Deepscape does now (`TerminalApp.swift`)

Deepscape is a much simpler consumer than upstream Ghostty — plain text only,
on the general pasteboard, **auto-approving all reads** (which it always did).
The upgrade preserved that behavior on the new API:

- **`read_clipboard_cb`**: reads `NSPasteboard.general.string(forType: .string)`.
  No text → `UNAVAILABLE`. Otherwise builds a single `text/plain` content entry,
  wraps it in a `complete_s` with `confirmed: true, remember: false`, completes,
  and returns `STARTED`. Ignores the requested-MIME list and `list` flag.
- **`confirm_read_clipboard_cb`**: with `confirmed: true` on the read, this
  normally won't fire, but it's implemented safely — re-completes with the
  contents libghostty offered (`confirm.pointee.contents`), auto-approved, or
  denies via `ghostty_surface_deny_clipboard_request` if the payload is missing.
  Completes synchronously, so it reuses libghostty's borrowed pointers directly.
- **`write_clipboard_cb`**: unchanged — reads the first entry's `data` as a
  string onto the pasteboard.

## OSC 52 background

OSC ("Operating System Command") escape sequences have the form
`ESC ] <number> ; <args> ST`. **OSC 52** is the clipboard one, emitted by a
program running *inside* the terminal, over the PTY:

- **Write:** `ESC ] 52 ; c ; <base64> ST` — put data on the clipboard (how
  tmux/vim yank to the system clipboard, even over SSH).
- **Read:** `ESC ] 52 ; c ; ? ST` — ask the terminal to send back the current
  clipboard contents on the PTY.

It's a **terminal-level** protocol, not an OS feature — identical on macOS,
Linux, over SSH, inside tmux. OSC 5522 is Kitty's richer clipboard protocol
(can carry images and a program name).

## Who owns the confirm-or-not policy

The **libghostty core** owns it, driven by config (`src/config/Config.zig`):

- `clipboard-read` — default **`ask`**
- `clipboard-write` — default **`allow`**

Values are `allow` / `ask` / `deny`. The app-runtime's `read_clipboard_cb`
returns data with a `confirmed` flag; the core applies policy — `allow`
completes immediately, `deny` refuses, `ask` invokes
`confirm_read_clipboard_cb` so the app can prompt. **The apprt supplies the UI,
the core supplies the decision.**

**Deepscape catch:** its `read_clipboard_cb` sets `confirmed: true`, asserting
"the user already approved," which short-circuits the `ask` policy. So Deepscape
effectively **forces `allow` regardless of `clipboard-read`** — the confirm
machinery never engages.

## What the upstream dialog shows

From `Ghostty.ClipboardConfirmationRequest.swift`, the confirmation carries:

- **A message** naming direction and origin — *"\"name\" is attempting to read
  from the clipboard"* — but the name is filled only *when the protocol carries
  one*. **OSC 52 does not carry a program name**, so plain OSC 52 reads fall
  back to *"An application is attempting to read…"*. Only Kitty (OSC 5522)
  supplies a real `name`. (The terminal genuinely can't know the requesting
  process; the escape just arrives on the PTY with no attribution.)
- **A preview of the contents** to be disclosed — the text, or a scaled **image
  preview** if the payload decodes to an image.
- **A "remember"** (session-grant) option when `can_remember` is set.

This is distinct from *paste protection* (`clipboard-paste-protection`, default
`true`, the `.paste` case), which warns when pasted text *looks like executable
commands* — that's clipboard→terminal, not a program reading your clipboard.

## Relevance on macOS

- **OSC 52 read/write: fully relevant.** Terminal-level; `NSPasteboard.general`
  is the standard clipboard and behaves as on Linux.
- **Image on the clipboard: works.** macOS `NSPasteboard` supports image UTIs
  (`public.png`, etc.), so binary/multi-MIME payloads would work if implemented.
- **Multiple clipboards (`SELECTION`, `PRIMARY`): mostly N/A.** Primary/selection
  clipboards are an X11/Linux concept (middle-click paste). macOS has one general
  pasteboard, so that dimension of the API is essentially inert on Mac. Advertised
  via the `supports_selection_clipboard` runtime flag.

## Security consideration & possible improvements

The load-bearing part of this API on macOS is **OSC 52 read confirmation** — a
clipboard-exfiltration guard. Any program you run (including something over SSH
or a compromised binary) can emit an OSC 52 read and, if answered, exfiltrate
whatever is on your clipboard (passwords, tokens) back over the PTY. This is why
Ghostty defaults `clipboard-read` to `ask`.

Deepscape currently **auto-approves every clipboard read.** For a local dev
terminal that's usually acceptable; for untrusted code or remote sessions it's a
mild exfiltration surface.

Options, in rough order of effort:

1. **Deny reads by default** — return `UNSUPPORTED`/`UNAVAILABLE` from
   `read_clipboard_cb` (or `ghostty_surface_deny_clipboard_request`) so OSC 52
   reads are simply refused. Writes stay as-is.
2. **Honor the core policy** — pass `confirmed: false` from `read_clipboard_cb`
   and let `clipboard-read` (from `ghostty.conf`) decide, implementing
   `confirm_read_clipboard_cb` with a real prompt.
3. **Full parity** — build a confirmation dialog (contents/image preview,
   program name for Kitty, remember option) matching upstream, and optionally
   add image/multi-MIME support for the Kitty clipboard protocol.

The multi-MIME/image and selection-clipboard parts are either niche (Kitty
images) or Linux-only (primary selection), so #1 or #2 is the practical
improvement for Deepscape.
