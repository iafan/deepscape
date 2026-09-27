# Keyboard Layers — How to Add a Leader Feature

This is the "start here" for the leader-key/keyboard system. It exists so a new keyboard
feature is built **on** the layer system, by extending its primitives, rather than by
special-casing `LeaderKeyManager`'s event loop.

## Mental model

Leader mode is a **base layer** of key bindings. After the leader key (e.g. Opt+Esc), ordinary
keys mean commands (`b` → new browser window, arrows → move focus between panes, `]` → next
tab). Layers stack on top of that base and temporarily re-map keys; lookup walks the active
stack top-down and **falls through** layers that don't bind a key (QMK transparency), so a
layer can rebind just a few keys while everything else still resolves below it.

Two files split the concern:

- **Data** — `resources/keyboard/keyboard.json`: which key, on which layer, on which edge, runs
  which command *by id*. Also each command's metadata and each chord, plus a `description` on
  every layer (how it's entered) and every entry (what the key does). The app ignores
  descriptions; the website generates its Keyboard Layers docs page from them.
- **Behavior** — Swift: a `LeaderKeyManager+<Feature>.swift` extension registers what each id
  *does*. `KeyboardConfig.buildStack` merges the two into the runtime `LayerStack`.

The runtime types: `KeyLayer` (one layer's per-edge maps), `LayerStack` (the active stack +
resolver), `KeyCommand` / `KeyCaptureCommand` (behavior), `KeyID` (a key identity — a keycode,
a modifier, or a recognized chord).

## The primitives

**Edges.** A layer binds actions on three edges: `keypress` (tap), `keydown` (press edge, used
to enter a held layer), `keyup` (release edge), plus two optional lifecycle commands: `enter`
(run as the layer is pushed, whether held or tap-persisted — the gesture's setup, like the resize
layer framing the window's current size) and `cancel` (run when the layer is torn down from
below — leader mode dismissed while the entering key is still held).

**Two ways to enter a layer:**

- **Hold (momentary)** — a `keydown` `{ "layer": "<name>" }` action pushes the layer while its
  key is held; releasing the key exits it. The `shift` resize layer works this way: hold Shift,
  the arrows resize; release Shift, the resize commits.
- **Tap-persist** — `LeaderKeyManager.pushPersistentLayer(_:)` pushes a layer that stays until
  the whole stack is torn down (leader mode ending), *not* until a key is released — for a layer
  entered by a tap. `popTopLayer()` ends it cleanly. Hint navigation's `n` works this way.

**Transparent vs. modal.** By default a layer is transparent (keys it doesn't bind fall through
to the layers beneath). A layer that declares a `capture` handler is **modal**: it owns every
key edge that reaches it — its own bindings resolve, and anything unbound goes to the capture
instead of falling through. A `KeyCaptureCommand` receives the pressed `KeyID`, so it's the one
way to act on *which* key was pressed (a `KeyCommand` is parameterless). Hint navigation forwards
typed letters this way while shadowing the leader shortcuts underneath.

**Exit is universal.** Releasing the leader key or pressing Esc collapses the whole stack (all
layers + leader mode) via `deactivate` → `tearDownAll`, which runs each on-demand layer's
`cancel`. Individual features don't need to hook this.

## Recipe 1 — add a leader command

A one-shot action on the base layer (like `b` → new browser window).

1. **Register the behavior** in the relevant `LeaderKeyManager+<Feature>.swift` extension's
   `register…Commands()`:
   ```swift
   registerCommand("tab.duplicate") { controller in
       controller.duplicateActiveTab()
   }
   ```
2. **Bind the key** in `keyboard.json` under the `leader` layer's `keypress`, describing it:
   ```json
   "keypress": {
     "d": { "command": "tab.duplicate", "description": "Duplicate the active tab." }
   }
   ```
   An entry may also be a bare id (`"d": "tab.duplicate"`) — the app accepts both, so older user
   overrides keep loading — but the shipped keymap uses the object form so every key is documented.
   Key names come from `KeyName.codes` (`KeyboardConfig.swift`) — add the name there if missing.
3. **Optional metadata** in the `commands` block: `"navigation": true` keeps the leader
   highlight up (focus/selection moves, no dismiss); `"exitsCommandMode": true` drops leader
   mode when invoked (e.g. opening a menu). Omit for a default one-shot.

## Recipe 2 — add a held (momentary) layer

A layer active only while a key is held (like Shift → window resize).

1. **Declare the layer** in `keyboard.json` `layers`, with the keys it rebinds and, usually, a
   `keyup` that commits and a `cancel` that discards. The layer's `description` says how it's
   entered:
   ```json
   "myLayer": {
     "description": "Entered by holding `Shift` in the `leader` layer.",
     "keypress": {
       "left": { "command": "my.left", "description": "…" },
       "right": { "command": "my.right", "description": "…" }
     },
     "keyup": { "shift": { "command": "my.commit", "description": "…" } },
     "cancel": { "command": "my.cancel", "description": "…" }
   }
   ```
2. **Enter it from the base layer** via a `keydown` action:
   ```json
   "leader": { "keydown": { "shift": { "layer": "myLayer", "description": "…" } } }
   ```
3. **Register** `my.left` / `my.commit` / `my.cancel` as commands. The layer exits automatically
   when the entering key is released (its `keyup` runs first, then a clean exit — no `cancel`);
   if leader mode ends mid-gesture, `cancel` runs instead.

## Recipe 3 — add a tap-persist / modal layer

A layer entered by a tap that stays until leader mode ends, and (optionally) grabs every key.
Hint navigation is the reference implementation — see `LeaderKeyManager+HintNavigation.swift`.

1. **Declare the layer** in `keyboard.json`, with any explicit key bindings, a `capture` id for
   the modal catch-all, and a `cancel` to clean up on teardown:
   ```json
   "hint": {
     "description": "Entered by pressing `N` in the `leader` layer.",
     "keypress": { "backspace": { "command": "hint.back", "description": "…" } },
     "capture": { "command": "hint.key", "description": "…" },
     "cancel": { "command": "hint.exit", "description": "…" }
   }
   ```
2. **Bind the entry key** on the base layer as a normal `keypress` command (not a `keydown`
   `enterLayer`, which would be hold-to-stay):
   ```json
   "leader": { "keypress": { "n": { "command": "hint.enter", "description": "…" } } }
   ```
3. **Register the entry command** to push the layer, and the capture to handle each key:
   ```swift
   registerCommand("hint.enter") { controller in
       // ...do the feature's setup...
       self.pushPersistentLayer("hint")   // switch into the modal layer
   }
   registerCapture("hint.key") { controller, key in
       guard case let .code(code) = key else { return }
       // act on which key: e.g. map to a letter via KeySpec.keyNameToCode
   }
   ```
   `hint.back` (Backspace) and `hint.exit` (the `cancel`) are ordinary `registerCommand`s. On a
   clean finish (e.g. the target was activated) call `popTopLayer()` to drop back to the base;
   otherwise leader teardown runs the `cancel` for you.

## Rules of thumb

- **Describe every layer and entry.** A layer's `description` says how you get to it; an entry's
  says what the key does. The website's docs generator warns about any that's missing.
- **No keycode literals in feature code.** Bind by name in `keyboard.json` (resolved via
  `KeyName.codes`); if you need the letter a key types, map through `KeySpec.keyNameToCode`, as
  hint navigation does — it's position-based, like every other binding.
- **Don't touch the leader event loop.** If an interaction doesn't seem to fit, add a small
  general primitive to the layer system (that's how `pushPersistentLayer` and `capture` were
  added), not an escape hatch in `handleKeyDown` / `handleFlagsChanged`.
- **Surface interaction assumptions first** — especially whether the leader key stays held. In
  this system it does, for every layer.
