// The open and save dialogs, from the File System Access API. The picked file's path, which
// Deepscape gives an app's page, makes it the tab's file, and the app reads and writes it from
// there (docs/webapi/file-system-access-api.md).
import { fromSVG } from './svg.js';

const types = [{ description: 'SVG drawing', accept: { 'image/svg+xml': ['.svg'] } }];

export class FileDialogs {
  #drawing;
  #sync;
  #busy = false;

  constructor(drawing, sync) {
    this.#drawing = drawing;
    this.#sync = sync;
  }

  /** Saves the drawing to a picked file, which becomes the tab's. */
  save() {
    return this.#run('The drawing couldn’t be saved.', async () => {
      const suggestedName = this.#sync.fileName || 'Drawing.svg';
      const handle = await showSaveFilePicker({ suggestedName, types, excludeAcceptAllOption: true });
      await this.#sync.saveTo(window.deepscape.getPathForFile(handle));
    });
  }

  /** Opens a picked file in the tab, in place of its drawing. */
  open() {
    return this.#run('The file couldn’t be opened.', async () => {
      const [handle] = await showOpenFilePicker({ types });
      // Read here first, so an unreadable file replaces nothing.
      await fromSVG(await (await handle.getFile()).text());
      // A tab's own file has its drawing, so only an untitled one can be lost.
      if (!this.#sync.path && this.#drawing.extent &&
          !confirm(`Replace the current drawing with “${handle.name}”? It hasn’t been saved to a file.`)) return;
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
