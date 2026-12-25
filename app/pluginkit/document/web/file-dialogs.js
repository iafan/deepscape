// The open and save dialogs for a page's document, from the File System Access API. The picked
// file's path, which Deepscape gives an app's page, makes it the tab's file, and the app reads
// and writes it from there (docs/webapi/file-system-access-api.md).

export class FileDialogs {
  #sync; #editor; #types; #draftName;
  #busy = false;

  /**
   * `sync` is the page's `DocumentSync` and `editor` the one it has, which here also tells
   * whether the document `isEmpty`. `types` are the pickers' file types, and `draftName` is the
   * name offered for a draft that has none of its own.
   */
  constructor({ sync, editor, types, draftName }) {
    this.#sync = sync;
    this.#editor = editor;
    this.#types = types;
    this.#draftName = draftName;
  }

  /** Saves the document, asking where when it is a draft or `elsewhere` is set. */
  async save(elsewhere = false) {
    // The latest change may be the one that moves the tab to a draft.
    if (!this.#sync.isDraft) await this.#sync.flush();
    if (!elsewhere && !this.#sync.isDraft) {
      this.#sync.save();
      return;
    }
    await this.#run('The file couldn’t be saved.', async () => {
      const handle = await showSaveFilePicker({
        suggestedName: this.#sync.suggestedName || this.#draftName, types: this.#types, excludeAcceptAllOption: true,
      });
      await this.#sync.saveTo(window.deepscape.getPathForFile(handle));
    });
  }

  /** Opens a picked file in the tab, in place of its document. */
  open() {
    return this.#run('The file couldn’t be opened.', async () => {
      const [handle] = await showOpenFilePicker({ types: this.#types });
      // Read here first, so an unreadable file replaces nothing.
      await this.#editor.parse(await (await handle.getFile()).text());
      if (this.#sync.isDraft && !this.#editor.isEmpty &&
          !confirm(`Open “${handle.name}” in place of this draft? The draft stays in ${this.#sync.path}.`)) return;
      await this.#sync.open(window.deepscape.getPathForFile(handle));
    });
  }

  async #run(failure, action) {
    if (this.#busy) return;
    this.#busy = true;
    try {
      await action();
    } catch (error) {
      // The user canceled the dialog.
      if (error.name !== 'AbortError') alert(`${failure} ${error.message}`);
    } finally {
      this.#busy = false;
    }
  }
}
