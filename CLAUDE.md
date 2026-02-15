# Deepscape

## Build

```
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -scheme Deepscape -configuration Debug build -project Deepscape.xcodeproj
```

## Rules

- Recompile the project every time code is changed.
- Do not add Co-Authored-By to commit messages.
- When committing changes you just made in this session, skip the git status/diff/log checks and commit directly.
- Always check if changed functionality needs to be reflected in user-facing docs (`docs/` folder).
