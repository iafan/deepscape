# Session File

Deepscape saves your open windows to `~/.deepscape/session.json` and restores them the next time
it launches.

## What’s kept

Each window comes back where it was — on its display and desktop — with its splits, tabs, the
selected tab, its tab bar settings, style and personalization. Inside:

- a **browser tab** reopens at the page it was last showing — or at its starting URL, if it has one
  (see [Pinned tabs with pre-configured URLs](../browser/pinned-tabs.md));
- a **terminal** reopens in the folder its shell was last in (or its initial working directory) as
  a fresh shell — scrollback and running programs aren’t kept;
- an **app tab** reopens with its settings;
- a **popped-out tab** and the placeholder it left behind stay linked.

Not kept: privacy windows, windows holding only a blank New Tab, and the layout undo history.

## When it’s written

Deepscape notes every change and writes the file at most every five minutes while something has
changed, and once more when you quit. A change made in the last few minutes before a crash or
force quit may be lost; quitting normally always saves.

## When it’s restored

At launch, when nothing else asks for windows. When Deepscape is launched to open something
specific — `ds open`, a link from another app — that opens instead and the saved session is left
alone.

## The format

The session file uses the same format as exported layouts and project workspace configs: a
`windows` array, each window with its `scene` tree (see [Session / layout config file format](../technical/config-file-format.md)). That
means a session can be inspected, edited while Deepscape isn’t running, or copied into a project as
a starting workspace. **Layout → Session → Export…** saves a copy of the current one anywhere.

The file is read only at launch; editing it while Deepscape runs has no effect, and the next save
overwrites it.

Next: [Browser History and Permissions](history-and-permissions.md)
