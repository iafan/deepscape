// The selected strokes, and how far a drag in progress has moved them. The strokes themselves
// change only when the drag ends.
import { boxAround } from './stroke.js';

export class Selection {
  strokes = new Set();
  /** The drag's distance, in canvas units. */
  offset = [0, 0];
  #onChange;

  constructor(onChange) {
    this.#onChange = onChange;
  }

  set(strokes) {
    this.strokes = new Set(strokes);
    this.offset = [0, 0];
    this.#onChange();
  }

  moveTo(dx, dy) {
    this.offset = [dx, dy];
    this.#onChange();
  }

  /** The box around the selected strokes where they're shown, or null when there are none. */
  get bounds() {
    const box = boxAround(this.strokes);
    if (!box) return null;
    const [dx, dy] = this.offset;
    return { left: box.left + dx, top: box.top + dy, right: box.right + dx, bottom: box.bottom + dy };
  }

  /**
   * Keeps up with an edit of the drawing, undone and redone ones included: a moved stroke is
   * replaced by one of the same order, which takes its place in the selection.
   */
  follow({ removed, added }) {
    const gone = removed.filter(s => this.strokes.has(s));
    if (!gone.length) return;
    const orders = new Set(gone.map(s => s.order));
    const kept = new Set(this.strokes);
    gone.forEach(s => kept.delete(s));
    this.set([...kept, ...added.filter(s => orders.has(s.order))]);
  }
}
