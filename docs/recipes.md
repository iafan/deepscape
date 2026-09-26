---
website-description: Useful tricks for getting more out of Deepscape.
---

# Recipes

## Short Paths in Embedded Terminals

By default, embedded terminals show the full absolute path in your prompt. Add the following line to your `~/.zshrc` to register the project directory as a named directory:

```bash
hash -d .=$DS_PATH
```

This gives you two benefits:

- **Short prompts** — zsh will display paths relative to the project root using `~.` notation (e.g. `~./src/` instead of `/Users/you/Projects/myapp/src/`).
- **Quick navigation** — type `cd ~.` from anywhere to jump back to the project root.

The `$DS_PATH` variable is [automatically set](terminal-emulator-windows.md#environment-variables) in every embedded terminal session, so this works across all your Deepscape projects without any per-project setup.

## Live Git Diff Stats

Display a continuously-updating summary of changed files in your working tree:

```bash
cmd="git diff --stat --color=always HEAD" && clear && eval $cmd && fswatch -o . | while read -r _; do clear; eval $cmd; done
```

This clears the terminal, shows the current diff stat, then uses `fswatch` to re-run `git diff --stat HEAD` every time a file changes — giving you a live overview of uncommitted work. Install `fswatch` with `brew install fswatch`.
