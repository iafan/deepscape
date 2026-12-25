// The drawing: its items (see item.js), its paper and the undo history. Every edit takes some
// items out and puts others in — a move does both — so undoing one is making the opposite change.
import { boxAround } from './item.js';
import { Picture } from './picture.js';
import { Stroke } from './stroke.js';

/** Sorts items as they're stacked: pictures under strokes, each in their own order. */
function byStacking(a, b) {
  return (a instanceof Stroke) - (b instanceof Stroke) || a.order - b.order;
}

export class Drawing {
  /** From the bottom of the stack to the top. */
  items = [];
  /** The paper chosen for it, 'light' or 'dark', or null to follow the tab's theme. */
  paper = null;
  #undone = [];
  #done = [];
  #nextRevision = 1;
  #baseRevision = 0;
  #savedRevision = 0;
  #onChange;

  /**
   * `onChange` runs after the items, or whether they're saved, change, with the items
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
  load({ items, paper }) {
    const removed = this.items;
    this.items = items;
    this.paper = paper;
    this.#done = [];
    this.#undone = [];
    this.#baseRevision = this.#nextRevision++;
    this.#savedRevision = this.#baseRevision;
    this.#onChange({ removed, added: items });
  }

  /** Changes to other contents, as an edit that can be undone. */
  replace({ items, paper }) { this.#edit(this.items, items, paper); }
  add(items) { this.#edit([], items); }
  remove(items) { this.#edit(items, []); }
  move(items, dx, dy) { this.change(items.map(item => [item, item.movedBy(dx, dy)])); }
  usePaper(paper) { this.#edit([], [], paper); }

  /** Puts changed items in place of others; `changes` are `[before, after]` pairs. */
  change(changes) {
    if (changes.length) this.#edit(changes.map(([before]) => before), changes.map(([, after]) => after));
  }

  undo() {
    const edit = this.#done.pop();
    if (!edit) return;
    this.#undone.push(edit);
    this.#apply(edit.added, edit.removed, edit.oldPaper);
  }

  redo() {
    const edit = this.#undone.pop();
    if (!edit) return;
    this.#done.push(edit);
    this.#apply(edit.removed, edit.added, edit.paper);
  }

  #edit(removed, added, paper = this.paper) {
    this.#done.push({ removed, added, paper, oldPaper: this.paper, revision: this.#nextRevision++ });
    this.#undone = [];
    this.#apply(removed, added, paper);
  }

  #apply(removed, added, paper) {
    const gone = new Set(removed);
    this.items = this.items.filter(item => !gone.has(item)).concat(added).sort(byStacking);
    this.paper = paper;
    this.#onChange({ removed, added });
  }

  get strokes() {
    return this.items.filter(item => item instanceof Stroke);
  }

  get pictures() {
    return this.items.filter(item => item instanceof Picture);
  }

  /** The box around everything, or null for an empty drawing. */
  get bounds() {
    return boxAround(this.items);
  }
}
