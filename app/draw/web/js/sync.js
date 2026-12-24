// Keeps the drawing with the app's server, which holds it in the tab's draft and saves it to
// the tab's file, if it has one (see document.go), and brings in versions of the file that
// something else wrote.
import { fromSVG, toSVG } from './svg.js';

const sendDelay = 100, retryDelay = 3000;

export class Sync {
  /** The path of the tab's file, empty for an untitled drawing. */
  path = '';
  /** Whether the file can't be saved for now, which the user has been told. */
  blocked = false;

  #drawing; #view; #whenIdle; #onStatus;
  #loaded = false;
  // The drawing's revision the server has, or the file.
  #sentRevision = null;
  #timer = 0;
  #stale = false;
  // Fields for the next request besides the drawing's own (see update in document.go).
  #fields = {};
  // Requests go out one after another, so an older drawing can't arrive after a newer one.
  #lastRequest = Promise.resolve();
  #checking = false;
  #checkAgain = false;
  // The file's version last taken in or overwritten, until the server saves another.
  #seen = null;
  // A version of the file that the user chose neither to load nor to overwrite.
  #declined = null;

  /**
   * `whenIdle()` resolves once no drag is in progress, and `onStatus` runs when `blocked` or
   * the file changes.
   */
  constructor({ drawing, view, whenIdle, onStatus }) {
    this.#drawing = drawing;
    this.#view = view;
    this.#whenIdle = whenIdle;
    this.#onStatus = onStatus;
    addEventListener('pagehide', () => this.#flushLeaving());
    document.addEventListener('visibilitychange', () => { if (document.hidden) this.#flushLeaving(); });
  }

  /** The file's name for the tab's title and dialogs. */
  get fileName() {
    return this.path.split('/').at(-1);
  }

  /**
   * Loads the drawing and the view. Returns whether there was a view to restore. When it
   * throws, nothing of what is drawn is saved.
   */
  async load() {
    const response = await fetch('drawing');
    if (!response.ok) throw new Error(await response.text());
    const { file, svg, version, edited, view } = await response.json();
    this.path = file;
    let contents;
    try {
      contents = await fromSVG(svg);
    } catch (error) {
      if (!file || edited) throw error;
      // The version stays unseen, so the server asks before it is overwritten.
      this.#loaded = true;
      this.#drawing.load({ strokes: [], background: null });
      this.#sentRevision = this.#drawing.revision;
      alert(`“${this.fileName}” can’t be opened. ${error.message}`);
      return false;
    }
    if (view) this.#view.set(view.x, view.y, view.zoom);
    this.#drawing.load(contents, { edited });
    this.#loaded = true;
    if (edited) {
      this.schedule();
    } else {
      this.#sentRevision = this.#drawing.revision;
      if (file) this.#postSeen(version);
    }
    return !!view;
  }

  /** Sends the drawing and the view shortly, together with any changes that follow closely. */
  schedule(delay = sendDelay) {
    if (!this.#loaded) return;
    this.#stale = true;
    clearTimeout(this.#timer);
    this.#timer = setTimeout(() => this.flush(), delay);
  }

  /** Sends what hasn't been; resolves when the server has it. */
  flush() {
    clearTimeout(this.#timer);
    if (!this.#stale) return this.#lastRequest;
    return this.#post({});
  }

  /** Saves the tab's file now. */
  save() {
    if (!this.#loaded) return;
    this.#declined = null;
    this.#setBlocked(false);
    if (this.#drawing.edited) this.#post({ save: true });
  }

  /** Saves the drawing to the file at `path`, which becomes the tab's. Throws when it can't. */
  async saveTo(path) {
    // A file being left gets what was drawn so far, like any change to it.
    await this.flush();
    const { revision } = this.#drawing;
    const { x, y, zoom } = this.#view;
    await this.#chooseFile({ path, svg: toSVG(this.#drawing), revision, view: { x, y, zoom } });
    // Even if the tab's own drawing couldn't be loaded, there is a file to keep this one in.
    this.#loaded = true;
    this.path = path;
    this.#sentRevision = revision;
    this.#seen = this.#declined = null;
    this.#setBlocked(false);
    this.#drawing.markSaved(revision);
  }

  /** Makes the file at `path` the tab's, which loads the page again with it. */
  async open(path) {
    await this.flush();
    await this.#chooseFile({ path });
  }

  #chooseFile(choice) {
    const chosen = this.#lastRequest.then(async () => {
      const response = await fetch('file', { method: 'POST', body: JSON.stringify(choice) });
      if (!response.ok) throw new Error(await response.text());
    });
    // The caller handles a failure, which doesn't hold up later requests.
    this.#lastRequest = chosen.catch(() => {});
    return chosen;
  }

  /** Handles the server's messages (see pageMessage in document.go). */
  async receive({ type, revision, error }) {
    if (type === 'disk') {
      await this.#checkFile();
    } else if (type === 'saved') {
      this.#seen = null;
      this.#setBlocked(false);
      this.#drawing.markSaved(revision);
    } else if (type === 'saveFailed' && !this.blocked) {
      this.#setBlocked(true);
      alert(`“${this.fileName}” couldn’t be saved, and your changes are kept in this tab. ${error}`);
    }
  }

  #setBlocked(blocked) {
    this.blocked = blocked;
    this.#onStatus();
  }

  // One check at a time, as each may ask the user; the last one sees the latest version.
  async #checkFile() {
    this.#checkAgain = true;
    if (this.#checking || !this.#loaded) return;
    this.#checking = true;
    try {
      while (this.#checkAgain) {
        this.#checkAgain = false;
        await this.#takeFileVersion();
      }
    } finally {
      this.#checking = false;
    }
  }

  async #takeFileVersion() {
    const response = await fetch('file');
    if (!response.ok) return;
    const { svg, version } = await response.json();
    // A deleted file leaves the drawing as it is, to be written again with the next change.
    if (!version || version === this.#seen || version === this.#declined) return;
    const contents = await fromSVG(svg).catch(error => ({ error }));
    await this.#whenIdle();
    const { edited } = this.#drawing;

    if (contents.error) {
      // It may be half way through a merge, say, so an unchanged drawing just waits.
      if (!edited) return;
      if (confirm(`“${this.fileName}” can’t be read, so your changes aren’t being saved to it. ` +
                  `${contents.error.message} Replace it with this drawing?`)) {
        this.#postSeen(version, { save: true });
      } else {
        this.#declined = version;
        this.#setBlocked(true);
      }
      return;
    }

    if (edited && !confirm(`“${this.fileName}” was changed by another program, and you have unsaved changes. ` +
                           'Load the new version? Undo will bring yours back. Cancel keeps yours and replaces the file.')) {
      this.#postSeen(version, { save: true });
      return;
    }
    this.#drawing.replace(contents);
    this.#drawing.markSaved(this.#drawing.revision);
    this.#sentRevision = this.#drawing.revision;
    this.#setBlocked(false);
    this.#postSeen(version);
  }

  /** Reports a version of the file as taken in or, with `save`, as one to overwrite. */
  #postSeen(version, fields = {}) {
    this.#seen = version;
    return this.#post({ seen: version, ...fields });
  }

  /** Sends the changes since the last request, along with `fields`. */
  #post(fields) {
    Object.assign(this.#fields, fields);
    return this.#lastRequest = this.#lastRequest.then(async () => {
      if (!await this.#send()) this.schedule(retryDelay);
    });
  }

  async #send(keepalive = false) {
    this.#stale = false;
    const fields = this.#fields;
    this.#fields = {};
    const { revision } = this.#drawing;
    const { x, y, zoom } = this.#view;
    const message = { ...fields, revision, view: { x, y, zoom } };
    // Replacing the file, or saving it, takes the drawing itself even if the server has had it.
    if (fields.save || revision !== this.#sentRevision) message.svg = this.#contents();
    const body = JSON.stringify(message);
    // WebKit refuses a larger body on a request that outlives its page.
    const sent = await fetch('drawing', { method: 'POST', body, keepalive: keepalive && body.length < 60_000 })
      .then(r => r.ok, () => false);
    if (sent) {
      this.#sentRevision = revision;
    } else {
      this.#stale = true;
      this.#fields = { ...fields, ...this.#fields };
    }
    return sent;
  }

  // A page about to go can't wait for its turn.
  #flushLeaving() {
    if (!this.#loaded || !this.#stale) return;
    clearTimeout(this.#timer);
    this.#send(true);
  }

  /** An empty untitled canvas has no draft, which empty contents stand for. */
  #contents() {
    return this.path || this.#drawing.extent ? toSVG(this.#drawing) : '';
  }
}
