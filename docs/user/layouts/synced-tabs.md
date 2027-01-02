# Keeping a Tab in a File

A tab set up for a project takes up room even on days you don’t work on it. Closing it would lose the
setup. So Deepscape can keep a tab’s layout in a file and update the file as the tab changes: close the
whole tab when you’re done, and open the file to get it back as it was.

## Turning it on

1. Right-click the tab and choose **Layout → Sync with File → Choose File…**.
2. Choose where to keep the file. Deepscape suggests `deepscape.local.json` in the project’s folder, and
   it can be anywhere else. If the file already has a different layout, choose **Load File** to put it in
   this tab, or **Overwrite** to replace it with the tab’s.

From then on the **Sync with File** menu shows the file’s name and whether the tab is up to date in it;
click that line to show the file in Finder. **Choose File…** moves to another file.
**Unlink from File** stops syncing; the file stays.

A tab made from a [reusable layout](reusable-layouts.md) is kept in `deepscape.local.json` in its project
folder from the start, unless you turn off the checkbox when choosing the folder.

## Getting the tab back

On a **New Tab**, press **⌘O** and pick the file. The tab opens with its pages, folders and arrangement, and
goes on updating the file. If the tab is already open, Deepscape shows it instead of opening a second one.

A tab with [ports of its own](../terminal/README.md#ports-for-dev-servers) asks for the same ones as last
time, and gets others if a program is using them.

## What’s in the file

Everything an [exported tab](undo-and-layout-files.md#saving-a-layout-to-a-file) has, including the page each
browser tab is on. Paths inside the file’s folder are relative to it, so a project can be moved together
with its file.

The file changes often and can hold private addresses. Whether to commit it or add it to `.gitignore` is
up to you.

## Files from someone else

A file that comes with a cloned repository could run any command as you open it. So commands and pages
that are new to this Mac wait behind a card, even if the file says to start them right away. Click the card,
or press **Enter**, to run the command or open the page. From then on it starts by itself.

What you add to the tab yourself needs no approval. If something else changes a command in the file, that
command waits again.

## When the file and the tab disagree

A strip across the top of the tab tells you when its latest layout isn’t in the file:

- **The file can’t be saved**, for example because its folder is gone. Deepscape tries again with each
  change. **Save Elsewhere…** moves to another file.
- **Something else changed the file**, such as `git pull` or a coding agent. Syncing pauses until you
  choose: **Load File** replaces the tab with the file’s layout, and **Overwrite** replaces the file with the
  tab’s.

Closing the tab before that’s settled asks first.

## Limits

- A tab kept in a file, or one with ports of its own, can’t be inside another such tab. An ordinary tab can
  hold several.
- A private tab can’t be kept in a file.

Next: [Customizing the Look](../look/README.md)
