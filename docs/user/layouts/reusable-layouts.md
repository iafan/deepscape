# Reusable Layouts

Projects often need the same set of panes: a file browser with a preview beside it, a coding agent, a
terminal running the dev server and a browser showing the result. A **reusable layout** saves such a tab
once, so you can make the same one for any other project.

It’s a saved tab whose paths are relative to a project folder. Each time you open it, you choose the
folder, and everything in the new tab points there.

## Saving one

Suppose you have a tab for a website: its files, a terminal running `npm run dev -- --port 4001`, and a
browser at `http://localhost:4001`.

1. Right-click the tab and choose **Layout → Save as Reusable…**.
2. Give the layout a name, such as *Website*.
3. Check the project root folder. Deepscape suggests the one that most of the tab is in; **Choose
   folder…** picks another.
4. Look over **Saved in the layout**: an outline of the splits, groups and tabs, and under each tab what it
   starts with, such as its URL, directory and command. Change anything that should be different in the
   layout; the open tab stays as it is. `<root>/` stands for the project folder.
5. Click **Save**.

## Opening one

1. Press **⌘T** for a New Tab, then **L** (or click **Layout**).
2. Type a few letters of the layout’s name and press **Enter**.
3. Choose the new project’s folder. With the checkbox on, the tab is also [kept in a
   file](synced-tabs.md) there, so you can close it and get it back later.

The New Tab becomes the layout, named after the folder. Commands set to auto-run start right away.

## What’s saved

- **Paths** inside the project folder point to the same place in the new project. A path to anywhere
  else on your Mac stays the same in every project.
- **Names** you gave to tabs are kept. Automatic ones come from the new content.
- **Commands**, pinned addresses, the arrangement and the links between panes are kept.
- **Terminals** start in the project folder, unless they have an initial folder of their own.
- A browser tab that isn’t pinned keeps its page only if it’s part of the project: a file in it, or an
  address on this Mac. To keep any other page, [pin the tab](../browser/pinned-tabs.md) first.

## Ports

If two projects ran their dev servers on port 4001, only one could start. So a layout can give each
project [ports of its own](../terminal/README.md#ports-for-dev-servers).

The dialog lists the ports in the tab’s addresses, each with the name that takes its place, such as
`4001 → DS_PORT_BASE`. With its checkbox on, the address and the command both follow:

```
npm run dev -- --port $DS_PORT_BASE
```

This is on from the start when a command mentions the port. When none does, as with a plain `npm run dev`
that uses the server’s default port, turn it on and add the port to the command in the dialog yourself.

## Where they’re kept

Each layout is a file in `~/.deepscape/layouts/`. Rename or delete it there, or copy it to another Mac.
The files use the [Session / layout config file format](../technical/config-file-format.md).

Next: [Keeping a Tab in a File](synced-tabs.md)
