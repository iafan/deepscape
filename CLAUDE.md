# Deepscape

## Build

```
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -scheme Deepscape -configuration Debug build -project Deepscape.xcodeproj
```

### Plugin apps

Plugin apps live under `app/<name>/`. Build output goes to `dist/` (which is symlinked from `~/.deepscape/apps/<name>`):

```
cd app/preview && go build -o dist/ds-preview .
```

Plugin apps embed their frontend assets into the Go binary, so after any frontend change you must rebuild the Go binary — a `touch` alone is not sufficient. An app with a `frontend/` npm project (`notes`, `codespace`, `preview`) needs `npm install && npm run build` there before `go build`. Deepscape detects the updated binary and reloads the app.

The plugin protocol (launch flags, stdout/stdin events, the `/<token>/…` URL layout) lives once in `app/pluginkit/`, which each app pulls in through a `replace` in its `go.mod`. It also holds each app's per-tab state — `ArgsStore`, the open tabs' args, from which an app derives everything else — and `pluginkit/watch`, which watches the folders those tabs use. `pluginkit/document` keeps the files that tabs edit: saving, reloading and drafts (see its README). `WriteFile` saves a file without ever leaving it half written. Put protocol plumbing there rather than in an app, and after changing it rebuild every app under `app/`.

## Release

When I say "release" (or "publish"), run `scripts/release.sh` and publish the update —
this does not mean "commit".

Run the release script to produce a **notarized, stapled** `~/Downloads/Deepscape.zip`
that opens on any Mac with no Gatekeeper prompt:

```
scripts/release.sh
```

It archives Release (arm64-only — the bundled GhosttyKit.xcframework has no x86_64
slice), re-signs with the Developer ID Application identity + hardened runtime, submits
to Apple's notary service (`--wait`), staples the ticket onto the `.app`, and packages it
with `ditto`.
It also keeps the archive's dSYMs in `~/.deepscape-release/dsyms/<build>/`, and publishes them
beside the update zip as `Deepscape-<build>.dSYM.zip` (see Software Updates); to symbolicate a
hang or crash report from a shipped build, run `node scripts/symbolicate.mjs <report>` (crash
reports are the `.ips` files in `~/Library/Logs/DiagnosticReports/`). On another Mac, unzip that
file into a folder and point `DSYM_STORE` at it. The same works on `~/.deepscape/exit-trace.log`,
where `ExitTrace` records the stack of an unexpected `exit()` (e.g. a SwiftUI/AttributeGraph
precondition failure, which leaves no crash report).

One-time setup: a "Developer ID Application" certificate in the login keychain, and a
stored notary profile:

```
xcrun notarytool store-credentials "deepscape-notary" --apple-id <you@example.com> --team-id 6B85G693M7
```

(uses an app-specific password from appleid.apple.com). `exportArchive` is intentionally
not used — this Xcode won't offer a Developer ID export path for this app, so the script
signs the archived product directly.

For a quick **local, unsigned** build instead (Gatekeeper blocks first launch — right-click
→ Open), just `ditto` the Release build product from DerivedData into `~/Downloads`.

## Software Updates

Deepscape has an in-house auto-updater (no Sparkle). The app signs each release with an
Ed25519 key and verifies downloads with CryptoKit; **Deepscape → Check for Updates…** fetches a
manifest from R2, downloads + verifies the zip, and installs via the `ds apply-update` helper
(swaps the app in place, with an admin-auth fallback, then relaunches). User docs:
`docs/user/technical/README.md` (Software updates). Code: `Deepscape/Update/`, `ds/UpdateApplyCommand.swift`.

`scripts/release.sh` publishes the update at the end of a normal release run. It signs the
notarized zip with `scripts/sign-update.mjs`, uploads
`Deepscape-<build>.zip`, `Deepscape-<build>.dSYM.zip`, then `manifest.json` to R2 via `rclone`
(zips first, manifest last), and prunes to the newest `KEEP` (default 3) builds, each zip with its
dSYMs. The build number lives in the `version` file at
the repo root (not the git commit count, so history can be rewritten freely); `release.sh`
increments it before archiving, and the "Set Build Info" phase compiles that number into
`BuildInfo.build`, while "Stamp Build Number" writes it to the app's `Info.plist`; local
builds carry the last release's number. After a successful publish, `release.sh` commits just that
file as `release: bump build to <n>` (it doesn't push).

### Promoting a build to beta

`release.sh` publishes to the `tip` channel. `scripts/promote.sh` promotes whatever `tip` currently
advertises to the `beta` channel: it reads `tip/manifest.json`, server-side copies that build's zip
into the `beta/` folder, rewrites the manifest's `zipURL` to the beta path (via
`scripts/promote-update.mjs`), and uploads `Deepscape-<build>.zip` (with its `.dSYM.zip`),
`manifest.js`, then `manifest.json` (manifest last), pruning beta to the newest `KEEP`. Nothing is
rebuilt or re-signed — the Ed25519 signature covers the raw zip bytes, so it stays valid served from
another folder, and no signing key is required. Overridable env vars: `R2_REMOTE`, `R2_BUCKET`,
`FROM_CHANNEL` (default `tip`), `TO_CHANNEL` (default `beta`), `PUBLIC_BASE_URL`, `KEEP`. Users pick
which channel the app follows via **Settings → Updates → Update channel** (the `updateChannel`
setting); `Updater` resolves it per check through `UpdateChannel(setting:)`, so both `tip` and `beta`
folders are live consumers.

One-time setup:

1. **Generate the signing key** (once, ever): `node scripts/gen-update-keys.mjs`. It writes the
   private key to `~/.deepscape-release/update-private-key.pem` (0600, never committed) and prints
   the base64 public key — paste it into `publicKeyBase64` in `Deepscape/Update/Updater.swift`.
   Rotating the key invalidates every shipped app's ability to verify updates until they're
   rebuilt with the new public key.
2. **Configure rclone** for the R2 bucket: `rclone config` (S3-compatible remote). The release
   script's defaults are overridable via env vars: `R2_REMOTE` (rclone remote name, default `r2`),
   `R2_BUCKET` (default `deepscape-autoupdate`), `R2_CHANNEL` (default `tip`), `PUBLIC_BASE_URL`
   (default the `pub-….r2.dev` host), `KEEP`, `UPDATE_KEY`.
3. **Confirm the client URL**: the channel manifest URL derived in `UpdateChannel`
   (`Deepscape/Update/UpdateManifest.swift` — `publicBaseURL` + channel `folder` + `manifest.json`)
   must match `PUBLIC_BASE_URL`/`R2_CHANNEL` above. `manifest.json` serves with a short/no-cache
   `Cache-Control` (the script sets it on upload) so version flips propagate; the versioned zips are
   immutable and can cache forever.

## Logging

Use `sessionLog("message")` (defined in `SessionLog.swift`) for session logging.
Logs are written to the session log with millisecond timestamps and auto-cleared
on each app launch. There are two, so a debug build running beside a stable copy
never overwrites its trace: a release build writes `~/.deepscape/session.log`, a
debug build writes `~/.deepscape/session-debug.log` (the path comes from
`AppEnvironment.logFile`). Messages should start with the class name,
e.g. `sessionLog("ConfigSyncManager: loaded 3 config(s)")`.

When debugging event loops or UI timing issues (focus, first-responder, mouse
up/down, ordering of callbacks), add `sessionLog` instrumentation to capture the
actual sequence of events before guessing at a fix — the millisecond timestamps
make the ordering explicit. When reading back the trace of a build you just ran,
tail `~/.deepscape/session-debug.log` (the debug build's file), not
`~/.deepscape/session.log` (the stable/release build's) — both exist side by side. Remove the temporary instrumentation only once the
user confirms the issue is resolved — not merely when you believe it is fixed.

## Workspace Interaction

You can interact with the user visually by modifying the Deepscape workspace — show files for review, open URLs, display status banners, etc. by creating or editing JSON configs in the project's `.deepscape/` directory. See `docs/skill.md` for the full config schema and examples.

## DeepscapePreview Target

The DeepscapePreview target only syncs the `DeepscapePreview/` folder by default. Files from `Deepscape/` are included individually via `membershipExceptions` in the pbxproj (under "Exceptions for Deepscape folder in DeepscapePreview target"). When adding a new view or file that should be previewable in the DeepscapePreview scheme, add it (and its dependencies) to that `membershipExceptions` list.

## Code Organization

- Avoid god classes. Split code that can be semantically isolated into multiple files —
  one concern per file. When you notice a file dealing with multiple concerns, suggest
  refactoring it (offer; don't force — see the global "Architecture" preference).
- Keep dumb presentation components separate from the business logic that renders them.
  Make dumb components previewable in the DeepscapePreview target (see below).
- Follow good established patterns when you notice them. Example: `LeaderKeyManager`
  keeps only shared state and lifecycle in `LeaderKeyManager.swift`, while each feature
  lives in a `LeaderKeyManager+<Feature>.swift` extension owning its `register…Bindings()`
  and its own logic.
- Keyboard/leader features are data-driven **layers**: a layer in `keyboard.json` +
  a `LeaderKeyManager+<Feature>.swift` extension + handlers registered by id
  (`registerCommand` / `registerCapture`). Extend the layer system — add a small primitive
  when a new interaction shape is needed — rather than special-casing `LeaderKeyManager`'s
  event loop.

## Comments

Write comments that still make sense a year from now, to a reader with no memory of
the change that introduced them.

- Explain **why**, not what the code plainly says. State the invariant or the reason a
  line exists, and the concrete failure it prevents (e.g. "an auto-derived browser page
  title left on a group").
- Describe the code's **steady state / roles**, not a transition. Avoid "now", "used to
  be", "no longer", "changed to" — those narrate the edit, which is invisible later. Say
  what a thing *is* ("the outer tab holds a group, so it wears the container title"), not
  what it became.
- Don't over-state or restate. If one sentence already conveys the point, a contrasting
  clause ("…, not a surface") is noise — cut it.
- Cross-reference sibling code by name when it shares the pattern (e.g. "mirrors
  `splitTab`") — durable pointers survive; chat context doesn't.

## Git

The `.deepscape/` directory is gitignored — it contains local workspace configs and should not be committed.

## Xcode Project

Xcode auto-registers new Swift files — do not manually edit `project.pbxproj` to add source files.

## Rules

- Recompile the project every time code is changed.
- Do not add Co-Authored-By to commit messages.
- When committing changes you just made in this session, skip the git status/diff/log checks and commit directly.
- Always check if changed functionality needs to be reflected in user-facing docs (`docs/` folder).
- When renaming a file, use `git mv old new` first, then edit the renamed file. This preserves git history and produces a clean diff.
- Never commit immediately — always give the user a chance to test first.
- Never launch or quit the Deepscape app yourself — ask the user to run tests in the app and report back.
