// The selected items, and how a drag in progress has moved, resized or turned them. The items
// themselves change only when the drag ends.
import { frameAround } from './frame.js';
import { apply, identity, similarity, translation } from './matrix.js';

const unshifted = { matrix: identity, scale: 1, angle: 0 };

export class Selection {
  items = new Set();
  /** What the drag does to the items: a matrix, and the scale and angle in it. */
  shift = unshifted;
  #frame = null;
  #onChange;

  constructor(onChange) {
    this.#onChange = onChange;
  }

  set(items) {
    this.items = new Set(items);
    this.#frame = frameAround([...this.items]);
    this.#shiftBy(unshifted);
  }

  moveTo(dx, dy) {
    this.#shiftBy({ ...unshifted, matrix: translation(dx, dy) });
  }

  /** The items as `drawing` stacks them, which their order of selection doesn't tell. */
  stackedIn(drawing) {
    return drawing.items.filter(item => this.items.has(item));
  }

  /** Resizes by `scale` and turns by `angle` around the point (x, y). */
  transformTo({ scale = 1, angle = 0 }, x, y) {
    this.#shiftBy({ matrix: similarity(scale, angle, x, y), scale, angle });
  }

  #shiftBy(shift) {
    this.shift = shift;
    this.#onChange();
  }

  /** The box around the items where they're shown (see frame.js), or null when there are none. */
  get frame() {
    if (!this.#frame) return null;
    const { center, halfWidth, halfHeight, angle } = this.#frame;
    const { matrix, scale, angle: turned } = this.shift;
    return {
      center: apply(matrix, ...center),
      halfWidth: halfWidth * scale, halfHeight: halfHeight * scale, angle: angle + turned,
    };
  }

  /**
   * Keeps up with an edit of the drawing, undone and redone ones included: a changed item is
   * replaced by one of the same id, which takes its place in the selection.
   */
  follow({ removed, added }) {
    const gone = removed.filter(item => this.items.has(item));
    if (!gone.length) return;
    const ids = new Set(gone.map(item => item.id));
    const kept = new Set(this.items);
    gone.forEach(item => kept.delete(item));
    this.set([...kept, ...added.filter(item => ids.has(item.id))]);
  }
}
