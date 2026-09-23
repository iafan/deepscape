# Environment variable migration: `DS_*` → `DEEPSCAPE_*`

Deepscape's environment variables are moving from the `DS_` prefix to `DEEPSCAPE_`.
`DEEPSCAPE_SURFACE_ID` already uses the new prefix; everything below still uses `DS_`.

## Variables to migrate

| Current          | New                      | Set for                          | Set in                                      |
|------------------|--------------------------|----------------------------------|---------------------------------------------|
| `DS_PATH`        | `DEEPSCAPE_PATH`         | terminal panes, plugin apps      | `TabViewStore.terminalEnvVars`, `PluginManager` |
| `DS_FOLDER_ID`   | `DEEPSCAPE_FOLDER_ID`    | terminal panes, plugin apps      | `TabViewStore.terminalEnvVars`, `PluginManager` |
| `DS_PORT_BASE`   | `DEEPSCAPE_PORT_BASE`    | terminal panes only              | `TabViewStore.terminalEnvVars`               |

All three are set only when the window has a project folder.

## URL / config macros

The same names are config-file macros, expanded by `MacroExpander` (both the literal
`{{…}}` form and its percent-encoded `%7B%7B…%7D%7D` form). Rename them together with the
variables so the two naming schemes don't diverge:

| Current                    | New                               |
|----------------------------|-----------------------------------|
| `{{DS_FOLDER_ID}}`         | `{{DEEPSCAPE_FOLDER_ID}}`         |
| `{{DS_PORT_BASE}}`         | `{{DEEPSCAPE_PORT_BASE}}`         |
| `{{DS_PATH}}`              | `{{DEEPSCAPE_PATH}}`              |
| `{{DS_PATH_URLENCODED}}`   | `{{DEEPSCAPE_PATH_URLENCODED}}`   |

## Compatibility

Users' shell scripts, `.deepscape/*.json` configs and plugin apps read the old names.
For a transition period, set both prefixes on the environment and expand both macro
spellings, and document the old names as deprecated. Decide on a removal release before
starting.

## Unify the project variables first

`PluginManager` (plugin launch) and `TabViewStore.terminalEnvVars` each build the
`DS_PATH` / `DS_FOLDER_ID` pair independently from `FolderRegistry.shared.register(projectDir)`,
and only the terminal side adds `DS_PORT_BASE`. Extract one helper (e.g. a
`projectEnvVars(projectDir:)` on `FolderRegistry` or a small `DeepscapeEnv` type) that both
call, so the rename — and emitting both old and new names during the transition — happens
in one place. Decide there whether plugin apps should also receive `PORT_BASE`.

## Fix the statusbar app's wording

The statusbar app doesn't read `DS_PATH` from its environment: `app/statusbar/main.go`
takes the project path from its `path` argument (`args["path"]`). Two places still say
otherwise and should be corrected rather than renamed:

- `app/statusbar/widgets/project.go` — the "Project path must be defined via DS_PATH"
  message shown when the path is empty.
- `app/statusbar/README.md` — the `project` widget's "Path comes from the `DS_PATH`
  environment variable".

## Places that reference the names

- Code: `Deepscape/TabViewStore.swift`, `Deepscape/PluginManager.swift`,
  `Deepscape/MacroExpander.swift`, the doc comment in `Deepscape/WindowConfig.swift`.
- Plugin apps: `app/statusbar/widgets/project.go` and `app/statusbar/README.md` (see
  above).
- Docs: `docs/terminal-emulator-windows.md`, `docs/plugin-apps.md`, `docs/configuration-files.md`,
  `docs/recipes.md`, `docs/skill.md`.

## Not in scope

These names share the prefix but are not environment variables:

- `DS_ALT`, `DS_CTRL`, `DS_SHIFT`, `DS_SUPER`, `DS_CAPS`, `DS_NONE` —
  keyboard-modifier constants in `TerminalView.swift`.
- `DS_ADBLOCK_HOST`, `DS_ADBLOCK_RULES` — placeholders in `AdBlock/AdBlockUserScripts.swift`.
- `DS_SCRIPTLETS` — mentioned only in `docs/internal/adblock-plan.md`.
