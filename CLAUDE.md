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

Build Release, then zip the `.app` with `ditto` (preserves bundle symlinks/permissions) into `~/Downloads` for transfer:

```
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -scheme Deepscape -configuration Release build -project Deepscape.xcodeproj
ditto -c -k --sequesterRsrc --keepParent \
  ~/Library/Developer/Xcode/DerivedData/Deepscape-*/Build/Products/Release/Deepscape.app \
  ~/Downloads/Deepscape.zip
```

The build is signed for local development only (not notarized), so on another machine Gatekeeper blocks first launch — right-click the app → Open to allow it.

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
