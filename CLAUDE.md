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

Plugin apps embed their frontend assets into the Go binary, so after any frontend change you must rebuild the Go binary — a `touch` alone is not sufficient. Deepscape detects the updated binary and reloads the app.

## Release

Run the release script to produce a **notarized, stapled** `~/Downloads/Deepscape.zip`
that opens on any Mac with no Gatekeeper prompt:

```
scripts/release.sh
```

It archives Release (arm64-only — the bundled GhosttyKit.xcframework has no x86_64
slice), re-signs with the Developer ID Application identity + hardened runtime, submits
to Apple's notary service (`--wait`), staples the ticket onto the `.app`, and packages it
with `ditto`.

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

## Logging

Use `debugLog("message")` (defined in `DebugLog.swift`) for debug logging.
Logs are written to `~/.deepscape/debug.log` with millisecond timestamps and
auto-cleared on each app launch. Messages should start with the class name,
e.g. `debugLog("ConfigSyncManager: loaded 3 config(s)")`.

## Workspace Interaction

You can interact with the user visually by modifying the Deepscape workspace — show files for review, open URLs, display status banners, etc. by creating or editing JSON configs in the project's `.deepscape/` directory. See `docs/skill.md` for the full config schema and examples.

## DeepscapePreview Target

The DeepscapePreview target only syncs the `DeepscapePreview/` folder by default. Files from `Deepscape/` are included individually via `membershipExceptions` in the pbxproj (under "Exceptions for Deepscape folder in DeepscapePreview target"). When adding a new view or file that should be previewable in the DeepscapePreview scheme, add it (and its dependencies) to that `membershipExceptions` list.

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
