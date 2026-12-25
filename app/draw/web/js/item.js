// What a drawing is made of: strokes (stroke.js) and pictures (picture.js).
import { apply, similarity } from './matrix.js';

let nextId = 0;

/**
 * An item keeps its shape as it was drawn or pasted, and apart from that how it is turned and
 * resized around the shape's center. Moving it moves the shape. Items don't change: an edit
 * puts others in their place.
 *
 * A subclass has
 * - `center`, the middle of its shape, and `halfSize`, how far the shape reaches from there,
 *   `[across, down]`, before it's turned and resized;
 * - `bounds`, the box on the canvas around the item as it's shown;
 * - `with({ dx, dy, angle, scale, order })`, a copy moved by a distance and with some values changed;
 * - `isAt(x, y, reach)`, whether it is within `reach` of a point, and `isPickedBy(box)`,
 *   whether a box dragged with the select tool selects it.
 */
export class Item {
  /**
   * `id` is shared by the item's changed copies, and `order` is its place in the stack among
   * its kind. `angle` is in degrees clockwise.
   */
  constructor({ id = nextId++, order = id, angle = 0, scale = 1 } = {}) {
    this.id = id;
    this.order = order;
    this.angle = Number((((angle % 360) + 360) % 360).toFixed(3)) % 360;
    this.scale = Number(scale.toPrecision(6));
  }

  /** From the shape's coordinates to the canvas's. */
  get matrix() {
    return similarity(this.scale, this.angle, ...this.center);
  }

  movedBy(dx, dy) {
    return this.with({ dx, dy });
  }

  /** The item resized by `scale` and turned by `angle` around the canvas point (x, y). */
  transformedBy({ scale = 1, angle = 0 }, x, y) {
    const [centerX, centerY] = this.center;
    const [newX, newY] = apply(similarity(scale, angle, x, y), centerX, centerY);
    return this.with({
      dx: newX - centerX, dy: newY - centerY, scale: this.scale * scale, angle: this.angle + angle,
    });
  }
}

/** The box around all of `items`, or null when there are none. */
export function boxAround(items) {
  let box = null;
  for (const { bounds } of items) {
    box ??= { ...bounds };
    box.left = Math.min(box.left, bounds.left); box.right = Math.max(box.right, bounds.right);
    box.top = Math.min(box.top, bounds.top); box.bottom = Math.max(box.bottom, bounds.bottom);
  }
  return box;
}

export function centerOf({ left, top, right, bottom }) {
  return [(left + right) / 2, (top + bottom) / 2];
}
