// Matrices [a, b, c, d, e, f] as a canvas and SVG have them: (x, y) goes to
// (a * x + c * y + e, b * x + d * y + f). Angles are in degrees, clockwise.

export const identity = [1, 0, 0, 1, 0, 0];

export function translation(dx, dy) {
  return [1, 0, 0, 1, dx, dy];
}

/** Resizes by `scale` and turns by `angle` around the point (x, y). */
export function similarity(scale, angle, x, y) {
  const radians = angle * Math.PI / 180;
  const cos = scale * Math.cos(radians), sin = scale * Math.sin(radians);
  return [cos, sin, -sin, cos, x - cos * x + sin * y, y - sin * x - cos * y];
}

/** The matrix that does `second` and then `first`. */
export function multiply(first, second) {
  const [a, b, c, d, e, f] = first, [A, B, C, D, E, F] = second;
  return [a * A + c * B, b * A + d * B, a * C + c * D, b * C + d * D, a * E + c * F + e, b * E + d * F + f];
}

/** The vector (x, y) turned by `angle`. */
export function rotate(x, y, angle) {
  return apply(similarity(1, angle, 0, 0), x, y);
}

export function apply([a, b, c, d, e, f], x, y) {
  return [a * x + c * y + e, b * x + d * y + f];
}
