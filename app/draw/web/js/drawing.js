// The drawing: its strokes, the artwork under them and the undo history. Every edit takes some
// strokes out and puts others in — a move does both — so undoing one is making the opposite
// change.
import { boxAround } from './stroke.js';

export class Drawing {
  strokes = [];
  /** The artwork the strokes are on top of (see background.js), or null. */
  background = null;
  #undone = [];
  #done = [];
  #nextRevision = 1;
  #baseRevision = 0;
  #savedRevision = 0;
  #onChange;

  /**
   * `onChange` runs after the strokes, or whether they're saved, change, with the strokes
   * `{ removed, added }`.
   */
  constructor(onChange) {
    this.#onChange = onChange;
  }

  /** Names the current contents: undoing back to an earlier state gives its revision again. */
  get revision() {
    return this.#done.at(-1)?.revision ?? this.#baseRevision;
  }

  /** Whether the contents differ from the file's. */
  get edited() {
    return this.revision !== this.#savedRevision;
  }

  /** Records that the file holds `revision`, which may be older than the current one. */
  markSaved(revision) {
    this.#savedRevision = revision;
    this.#onChange({ removed: [], added: [] });
  }

  /** Starts over with other contents and no history. */
  load({ strokes, background }, { edited = false } = {}) {
    const removed = this.strokes;
    this.strokes = strokes;
    this.background = background;
    this.#done = [];
    this.#undone = [];
    this.#baseRevision = this.#nextRevision++;
    this.#savedRevision = edited ? -1 : this.#baseRevision;
    this.#onChange({ removed, added: strokes });
  }

  /** Changes to other contents, as an edit that can be undone. */
  replace({ strokes, background }) { this.#edit(this.strokes, strokes, background); }
  add(strokes) { this.#edit([], strokes); }
  remove(strokes) { this.#edit(strokes, []); }
  move(strokes, dx, dy) { this.#edit(strokes, strokes.map(s => s.movedBy(dx, dy))); }

  undo() {
    const edit = this.#done.pop();
    if (!edit) return;
    this.#undone.push(edit);
    this.#apply(edit.added, edit.removed, edit.oldBackground);
  }

  redo() {
    const edit = this.#undone.pop();
    if (!edit) return;
    this.#done.push(edit);
    this.#apply(edit.removed, edit.added, edit.background);
  }

  #edit(removed, added, background = this.background) {
    this.#done.push({ removed, added, background, oldBackground: this.background, revision: this.#nextRevision++ });
    this.#undone = [];
    this.#apply(removed, added, background);
  }

  #apply(removed, added, background) {
    const gone = new Set(removed);
    this.strokes = this.strokes.filter(s => !gone.has(s)).concat(added).sort((a, b) => a.order - b.order);
    this.background = background;
    this.#onChange({ removed, added });
  }

  /** The box around all strokes, or null without any. */
  get bounds() {
    return boxAround(this.strokes);
  }

  /** The box around the strokes and the artwork under them, or null for an empty drawing. */
  get extent() {
    const boxes = [this.bounds, this.background?.box].filter(Boolean);
    return boxAround(boxes.map(bounds => ({ bounds })));
  }
}
