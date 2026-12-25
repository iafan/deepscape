// The box around selected items, which can be at an angle:
// `{ center: [x, y], halfWidth, halfHeight, angle }`, in canvas units and degrees.
import { boxAround, centerOf } from './item.js';
import { rotate } from './matrix.js';

/** Whether all items are at one angle, as they are after they were turned together. */
export function shareAngle(items) {
  return items.every(item => item.angle === items[0].angle);
}

/** The frame around `items`, at their angle if they share one; null when there are none. */
export function frameAround(items) {
  if (!items.length) return null;
  const angle = shareAngle(items) ? items[0].angle : 0;
  // Upright, turned around the canvas's origin, items at one angle are plain boxes.
  const box = !angle ? boxAround(items) : boxAround(items.map(({ center, halfSize, scale }) => {
    const [x, y] = rotate(...center, -angle);
    const [across, down] = halfSize.map(v => v * scale);
    return { bounds: { left: x - across, top: y - down, right: x + across, bottom: y + down } };
  }));
  return {
    center: rotate(...centerOf(box), angle),
    halfWidth: (box.right - box.left) / 2, halfHeight: (box.bottom - box.top) / 2, angle,
  };
}

/** Where a canvas point is in the frame, from its center and along its sides. */
export function toFrame({ center: [centerX, centerY], angle }, x, y) {
  return rotate(x - centerX, y - centerY, -angle);
}

/** The canvas point of the corner at `sideX` (-1 left, 1 right) and `sideY` (-1 top, 1 bottom). */
export function cornerOf({ center: [centerX, centerY], halfWidth, halfHeight, angle }, sideX, sideY) {
  const [x, y] = rotate(sideX * halfWidth, sideY * halfHeight, angle);
  return [centerX + x, centerY + y];
}
