# Stratos

## Build

```
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -scheme Stratos -configuration Debug build -project Stratos.xcodeproj
```

## Rules

- Recompile the project every time code is changed.
- Do not add Co-Authored-By to commit messages.
- When committing changes you just made in this session, skip the git status/diff/log checks and commit directly.
