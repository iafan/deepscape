# Terminal Windows

## Embedded Terminal

Deepscape includes a native terminal powered by [Ghostty](https://ghostty.org)'s libghostty. Set a tab's `app` field to `"terminal"` to embed a terminal. The working directory is always the project directory — both for the default shell and for custom commands.

### Basic Usage

```json
{
    "scene": {
        "type": "group",
        "children": [
            { "type": "surface", "title": "Shell", "kind": "terminal" }
        ]
    }
}
```

To run a specific command instead of the default shell, use the `command` field:

```json
{
    "scene": {
        "type": "group",
        "children": [
            { "type": "surface", "title": "Server", "kind": "terminal", "command": "npm run dev" }
        ]
    }
}
```

### Customizing Appearance

Terminal appearance — colors, font, cursor style, etc. — is controlled by a Ghostty configuration file at `~/.deepscape/ghostty.conf`. See [Configuration Files](configuration-files.md#terminal-configuration) for details.

### Environment Variables

Deepscape automatically sets the following environment variables in every embedded terminal session:

| Variable        | Description                                      |
|-----------------|--------------------------------------------------|
| `DS_FOLDER_ID`  | Stable 8-character identifier derived from the project folder path |
| `DS_PORT_BASE`  | Base port number assigned to the project (starts at 5180, increments by 10 per folder) |
| `DS_PATH`       | Full path to the project folder |

These are the same values available as macros in browser tab URLs (see [Macro Expansion in URLs](configuration-files.md#macro-expansion-in-urls)). They let each shell session know which Deepscape project it belongs to and what port range it can use — useful when multiple projects are open simultaneously and need unique server ports or hostnames.

For example, a shell script can read `$DS_PORT_BASE` to start a dev server on a project-specific port, or use `$DS_FOLDER_ID` to construct a unique localhost name (e.g. `$DS_FOLDER_ID.localhost`) that keeps local storage and cookies isolated between projects.
