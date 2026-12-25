# Documents

A Go package and page scripts for apps whose tabs edit a file, such as `draw` and `notes`.

- **The file.** A tab's `file` arg names it; it is created with the first change if it doesn't exist. A tab without one gets a draft, a file in the app's own folder that is treated like any other until the user saves the document somewhere, which removes it.
- **Saving.** The page sends its changes to the app within a moment, and the app holds them in memory. It writes the file 10 seconds after a change, with everything changed by then, and at once on ⌘S, when the tab closes and when the app stops. A crash can lose those 10 seconds. A failed save is reported once and retried.
- **Files that aren't the app's.** An app can open a file of a kind it doesn't write, such as an SVG made elsewhere in `draw`. Such a file is never written: the first change moves the tab to a new draft, which starts from it and offers a name of its own on ⌘S.
- **Changes from elsewhere.** When something else changes the file, the page loads the new version as an edit, so undo brings the previous one back — and saves it. With unsaved changes, it asks which version to keep. An unreadable version is never loaded, and overwritten only if the user agrees. A version the page hasn't seen is never overwritten.
- **Changes the file can't take** when the tab closes, as with a conflict not yet settled, go to a new draft. If the tab is still there, it says which.

## Using it

1. Declare `file` in the app's manifest as a property of type `file`, not required.
2. Create a `document.NewStore(draftDir, ".ext")` and return its `Hooks()` from `pluginkit.Run`'s setup.
3. Call `Open(tab, args)` when serving a tab's page, and pass its other requests to `Serve`.
4. In the page, give `DocumentSync` (`web/document-sync.js`) an `editor` for the app's kind of document, call `load()`, and `schedule()` after each change. `FileDialogs` (`web/file-dialogs.js`) has the actions for ⌘S, ⇧⌘S and ⌘O. Serve the scripts with `document.ServeScript`, or bundle them. An editor with `owns` and `annotatedName` tells which files aren't the app's.
