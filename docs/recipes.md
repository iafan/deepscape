# Recipes

Useful tricks for getting more out of Deepscape.

## Short Paths in Embedded Terminals

By default, embedded terminals show the full absolute path in your prompt. Add the following line to your `~/.zshrc` to register the project directory as a named directory:

```bash
hash -d .=$DS_PATH
```

This gives you two benefits:

- **Short prompts** — zsh will display paths relative to the project root using `~.` notation (e.g. `~./src/` instead of `/Users/you/Projects/myapp/src/`).
- **Quick navigation** — type `cd ~.` from anywhere to jump back to the project root.

The `$DS_PATH` variable is [automatically set](tty-windows.md#environment-variables) in every embedded terminal session, so this works across all your Deepscape projects without any per-project setup.
