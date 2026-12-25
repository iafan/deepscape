// Keeps a page's document in step with its file: sends the page's changes to the app, which
// saves them (see document.go in app/pluginkit/document), and brings in versions of the file
// that something else wrote. The page provides an `editor` that knows what the document is.

const retryDelay = 3000;

export class DocumentSync {
  /** The path of the document's file. */
  path = '';
  /** Whether that is a draft: the user has yet to choose a file. */
  isDraft = true;
  /** Whether the file can't be saved for now, which the user has been told. */
  blocked = false;

  #editor; #whenIdle; #onStatus; #sendDelay;
  #loaded = false;
  // Whether changes go to the document's file; if not, the first one starts a draft.
  #ownsFile = true;
  // The revision the app has, or the file.
  #sentRevision = null;
  #timer = 0;
  // Fields for the next request besides the document's own (see update in document.go).
  #fields = {};
  // Requests go out one after another, so older text can't arrive after newer.
  #lastRequest = Promise.resolve();
  #checking = false;
  #checkAgain = false;
  // The file's version last taken in or overwritten, until the app saves another.
  #seen = null;
  // A version of the file that the user chose neither to load nor to overwrite.
  #declined = null;

  /**
   * `editor` holds the document:
   * - `revision` names its current contents, and `edited` is whether they differ from the
   *   last ones passed to `markSaved(revision)`;
   * - `text()` is what goes into the file;
   * - `parse(text)` reads a file's text, and may be async and throw an error with a message
   *   for the user. The result goes to `load`, which starts over with it, or to `replace`,
   *   which makes it an edit that undo takes back. Both count as saved;
   * - `owns(contents)`, optional, is whether a file parsed to `contents` is one to save changes
   *   to. If not, the file is never written: the first change moves the tab to a new draft,
   *   which is offered for saving as `annotatedName(fileName)`.
   *
   * `whenIdle()` resolves once the document can be replaced, `onStatus` runs when `blocked` or
   * the file changes, and `sendDelay` is how many milliseconds of changes go out together.
   */
  constructor({ editor, whenIdle = async () => {}, onStatus = () => {}, sendDelay = 100 }) {
    this.#editor = editor;
    this.#whenIdle = whenIdle;
    this.#onStatus = onStatus;
    this.#sendDelay = sendDelay;
    addEventListener('message', e => {
      // Deepscape posts into this window itself; ignore anything else.
      if (e.source === window && e.data) this.receive(e.data);
    });
    addEventListener('pagehide', () => this.#sendLeaving());
    document.addEventListener('visibilitychange', () => { if (document.hidden) this.#sendLeaving(); });
  }

  /** The file's name, empty for a draft. */
  get fileName() {
    return this.isDraft ? '' : this.path.split('/').at(-1);
  }

  /** The name to offer when the document is saved elsewhere, empty for a plain draft. */
  get suggestedName() {
    if (!this.#ownsFile) return this.#editor.annotatedName(this.fileName);
    // A draft that continues a file has the name after its id (see newDraft in store.go).
    if (this.isDraft) return /^[0-9a-f]{16}-(.+)$/.exec(this.path.split('/').at(-1))?.[1] ?? '';
    return this.fileName;
  }

  #setOwnsFile(contents) {
    this.#ownsFile = this.isDraft || (this.#editor.owns?.(contents) ?? true);
  }

  get #quotedName() {
    return this.isDraft ? 'This draft' : `“${this.fileName}”`;
  }

  /** Loads the document. When it throws, nothing changed in the page is saved. */
  async load() {
    const { file, draft, text, version, recovered } = await this.#fetchDocument();
    this.path = file;
    this.isDraft = draft;
    let contents, unreadable;
    try {
      contents = await this.#editor.parse(text);
    } catch (error) {
      unreadable = error;
      contents = await this.#editor.parse('');
    }
    this.#editor.load(contents);
    this.#setOwnsFile(contents);
    this.#editor.markSaved(this.#editor.revision);
    this.#sentRevision = this.#editor.revision;
    this.#loaded = true;
    this.#onStatus();
    // An unreadable version stays unseen, so the app asks before it is overwritten.
    if (unreadable) alert(`${this.#quotedName} can’t be opened. ${unreadable.message}`);
    else this.#postSeen(version);
    if (recovered) {
      alert(`${this.#quotedName} couldn’t take the last changes made in this tab. They were saved as ${recovered}.`);
    }
  }

  async #fetchDocument() {
    const response = await fetch('document');
    if (!response.ok) throw new Error(await response.text());
    return response.json();
  }

  /** Sends the document shortly, together with any changes until then. */
  schedule(delay = this.#sendDelay) {
    if (this.#loaded) this.#timer ||= setTimeout(() => this.flush(), delay);
  }

  get #hasChanges() {
    return this.#loaded &&
      (this.#editor.revision !== this.#sentRevision || Object.keys(this.#fields).length > 0);
  }

  /** Sends what hasn't been; resolves when the app has it. */
  flush() {
    this.#stopTimer();
    return this.#hasChanges ? this.#post({}) : this.#lastRequest;
  }

  #stopTimer() {
    clearTimeout(this.#timer);
    this.#timer = 0;
  }

  /** Saves the file now. */
  save() {
    if (!this.#loaded) return;
    this.#declined = null;
    this.#setBlocked(false);
    if (this.#editor.edited) this.#post({ save: true });
  }

  /** Saves the document to the file at `path`, which becomes its own. Throws when it can't. */
  async saveTo(path) {
    // A file being left gets the changes so far, like any before them.
    await this.flush();
    const { revision } = this.#editor;
    await this.#chooseFile({ path, text: this.#editor.text() });
    // Even if the tab's own document couldn't be loaded, there is a file to keep this one in.
    this.#loaded = true;
    this.path = path;
    this.isDraft = false;
    this.#ownsFile = true;
    this.#sentRevision = revision;
    this.#seen = this.#declined = null;
    this.#editor.markSaved(revision);
    this.#setBlocked(false);
    this.schedule();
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

  /** Handles the app's messages (see document.go and store.go). */
  async receive({ type, revision, error, query }) {
    switch (type) {
      case 'url':
        history.replaceState(history.state, '', '?' + query);
        break;
      case 'args':
        // The tab gets another file; the page starts over with it (see pluginkit.ArgsChanged).
        await this.flush();
        location.replace('?' + query);
        break;
      case 'fileChanged':
        await this.#checkFile();
        break;
      case 'saved':
        this.#seen = null;
        this.#editor.markSaved(revision);
        this.#setBlocked(false);
        break;
      case 'saveFailed':
        if (this.blocked) return;
        this.#setBlocked(true);
        alert(`${this.#quotedName} couldn’t be saved, and your changes are only in this tab. ${error}`);
        break;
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
    const { text, version } = await this.#fetchDocument();
    // A deleted file leaves the document as it is, to be written again with the next change.
    if (!version || version === this.#seen || version === this.#declined) return;
    let contents, unreadable;
    try {
      contents = await this.#editor.parse(text);
    } catch (error) {
      unreadable = error;
    }
    await this.#whenIdle();
    const { edited } = this.#editor;
    // The changes are on their way to a draft, so they don't concern this file.
    if (edited && !this.#ownsFile) return;

    if (unreadable) {
      // It may be half way through a merge, say, so an unchanged document just waits.
      if (!edited) return;
      if (confirm(`${this.#quotedName} can’t be read, so your changes aren’t being saved to it. ` +
                  `${unreadable.message} Replace it with what is in this tab?`)) {
        this.#postSeen(version, { save: true });
      } else {
        this.#declined = version;
        this.#setBlocked(true);
      }
      return;
    }

    if (edited && !confirm(`${this.#quotedName} was changed by another program, and you have unsaved changes. ` +
                           'Load the new version? Undo will bring yours back. Cancel keeps yours and replaces the file.')) {
      this.#postSeen(version, { save: true });
      return;
    }
    this.#editor.replace(contents);
    this.#setOwnsFile(contents);
    this.#editor.markSaved(this.#editor.revision);
    this.#sentRevision = this.#editor.revision;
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

  async #send(leaving = false) {
    if (!this.#hasChanges) return true;
    const fields = this.#fields;
    this.#fields = {};
    const { revision } = this.#editor;
    if (!this.#ownsFile && revision !== this.#sentRevision) return this.#sendToDraft(revision, leaving);
    const message = { ...fields, revision };
    // Replacing the file, or saving it, takes the text itself even if the app has had it.
    if (fields.save || revision !== this.#sentRevision) message.text = this.#editor.text();
    const sent = !!await this.#request('document', message, leaving);
    if (sent) this.#sentRevision = revision;
    else this.#fields = { ...fields, ...this.#fields };
    return sent;
  }

  /** Moves the document to a new draft, which leaves its file as it is. */
  async #sendToDraft(revision, leaving) {
    const name = this.#editor.annotatedName(this.fileName);
    const response = await this.#request('draft', { revision, name, text: this.#editor.text() }, leaving);
    if (!response) return false;
    this.path = (await response.json()).path;
    this.isDraft = this.#ownsFile = true;
    this.#sentRevision = revision;
    this.#seen = this.#declined = null;
    this.#onStatus();
    return true;
  }

  /** Posts a message to the app; resolves to its response, or null when it didn't take it. */
  #request(name, message, leaving) {
    const body = JSON.stringify(message);
    // WebKit refuses a larger body on a request that outlives its page.
    const keepalive = leaving && body.length < 60_000;
    return fetch(name, { method: 'POST', body, keepalive }).then(r => r.ok ? r : null, () => null);
  }

  // A page about to go can't wait for its turn.
  #sendLeaving() {
    this.#stopTimer();
    this.#send(true);
  }
}
