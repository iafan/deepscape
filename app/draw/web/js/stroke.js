// A stroke: a color number, a width and the points the pen passed, in canvas coordinates.
// Everything else — the curve drawn, its bounds, its SVG path — is derived from the points.
//
// The curve runs through the midpoints between neighboring points, each point being the
// control point of the quadratic segment around it. That rounds off the corners of a sampled
// line, and lets `parsePath` read the points back out of an SVG path exactly.

let nextOrder = 0;

export class Stroke {
  #path;
  #data;

  /** `points` is a flat [x0, y0, x1, y1, …], rounded here to what its file will hold. */
  constructor(color, width, points) {
    this.color = color;
    this.width = Number(width.toPrecision(4));
    // Hundredths of the stroke's own width or finer: a stroke drawn zoomed far in is tiny,
    // and fixed decimals would show as steps.
    this.decimals = Math.min(8, Math.max(0, Math.ceil(2 - Math.log10(this.width))));
    this.points = points.map(v => Number(v.toFixed(this.decimals)));
    // A line whose ends round to the same point is a dot; as a line it would draw nothing.
    const [x, y, endX, endY] = this.points;
    if (this.points.length === 4 && x === endX && y === endY) this.points.length = 2;
    // Strokes stack in the order they were drawn, which an undone erase restores.
    this.order = nextOrder++;
    this.bounds = boundsOf(this.points, this.width / 2);
  }

  /**
   * The curve relative to the first point. Path2D keeps single-precision coordinates, too
   * coarse for a small stroke far from the canvas's origin.
   */
  get path() {
    return this.#path ??= tracePath(this.points);
  }

  /** The same stroke elsewhere, at the same place in the stack. */
  movedBy(dx, dy) {
    // Rounded first, so rounding shifts every point alike and the shape stays exact.
    const [x, y] = [dx, dy].map(v => Number(v.toFixed(this.decimals)));
    const moved = new Stroke(this.color, this.width, this.points.map((v, i) => v + (i % 2 ? y : x)));
    moved.order = this.order;
    return moved;
  }

  /** The SVG path data. Kept, since a drawing is written out after every stroke. */
  get data() {
    return this.#data ??= pathData(this.points, this.decimals);
  }
}

function boundsOf(points, margin) {
  let left = Infinity, top = Infinity, right = -Infinity, bottom = -Infinity;
  for (let i = 0; i < points.length; i += 2) {
    left = Math.min(left, points[i]); right = Math.max(right, points[i]);
    top = Math.min(top, points[i + 1]); bottom = Math.max(bottom, points[i + 1]);
  }
  return { left: left - margin, top: top - margin, right: right + margin, bottom: bottom + margin };
}

/** The box around all of `strokes`, or null when there are none. */
export function boxAround(strokes) {
  let box = null;
  for (const { bounds } of strokes) {
    box ??= { ...bounds };
    box.left = Math.min(box.left, bounds.left); box.right = Math.max(box.right, bounds.right);
    box.top = Math.min(box.top, bounds.top); box.bottom = Math.max(box.bottom, bounds.bottom);
  }
  return box;
}

/** Walks the curve through `points`, calling `moveTo`, `lineTo` and `quadraticCurveTo` on `sink`. */
function trace(points, sink) {
  const last = points.length - 2;
  sink.moveTo(points[0], points[1]);
  if (last <= 2) {
    sink.lineTo(points[last], points[last + 1]);
    return;
  }
  for (let i = 2; i < last; i += 2) {
    const x = points[i], y = points[i + 1];
    // The last segment ends on the last point itself.
    const atEnd = i + 2 === last;
    const endX = atEnd ? points[last] : (x + points[i + 2]) / 2;
    const endY = atEnd ? points[last + 1] : (y + points[i + 3]) / 2;
    sink.quadraticCurveTo(x, y, endX, endY);
  }
}

export function tracePath(points) {
  const originX = points[0], originY = points[1];
  const path = new Path2D();
  trace(points.map((v, i) => v - (i % 2 ? originY : originX)), path);
  return path;
}

function pathData(points, decimals) {
  const n = v => String(Number(v.toFixed(decimals)));
  let d = '';
  trace(points, {
    moveTo: (x, y) => { d += `M${n(x)} ${n(y)}`; },
    lineTo: (x, y) => { d += `L${n(x)} ${n(y)}`; },
    quadraticCurveTo: (cx, cy, x, y) => { d += `Q${n(cx)} ${n(cy)} ${n(x)} ${n(y)}`; },
  });
  return d;
}

/** The points of a path `pathData` wrote, or null when it isn't one. */
export function parsePath(d) {
  const points = [];
  let end = null;
  for (const [, command, rest] of d.matchAll(/([A-DF-Za-df-z])([^A-DF-Za-df-z]*)/g)) {
    const v = rest.trim().split(/[\s,]+/).map(Number);
    if (!v.every(Number.isFinite)) return null;
    if (command === 'M' && v.length === 2 && !points.length) points.push(...v);
    else if (command === 'L' && v.length === 2 && points.length === 2) end = v;
    else if (command === 'Q' && v.length === 4 && points.length) { points.push(v[0], v[1]); end = [v[2], v[3]]; }
    else return null;
  }
  if (!end) return null;
  // A dot is written as a line to where it starts.
  const isDot = points.length === 2 && end[0] === points[0] && end[1] === points[1];
  return isDot ? points : points.concat(end);
}

/** Whether the segment (ax, ay)–(bx, by) comes within `reach` of the stroke's edge. */
export function crosses(stroke, ax, ay, bx, by, reach) {
  const { bounds, points } = stroke;
  if (Math.max(ax, bx) + reach < bounds.left || Math.min(ax, bx) - reach > bounds.right ||
      Math.max(ay, by) + reach < bounds.top || Math.min(ay, by) - reach > bounds.bottom) return false;
  const distance = reach + stroke.width / 2;
  if (points.length === 2) return pointToSegment(points[0], points[1], ax, ay, bx, by) <= distance;
  for (let i = 0; i + 3 < points.length; i += 2) {
    const px = points[i], py = points[i + 1], qx = points[i + 2], qy = points[i + 3];
    if (segmentsCross(ax, ay, bx, by, px, py, qx, qy) ||
        pointToSegment(ax, ay, px, py, qx, qy) <= distance ||
        pointToSegment(bx, by, px, py, qx, qy) <= distance ||
        pointToSegment(px, py, ax, ay, bx, by) <= distance ||
        pointToSegment(qx, qy, ax, ay, bx, by) <= distance) return true;
  }
  return false;
}

/** Whether any of the stroke is inside `box`. */
export function touches(stroke, { left, top, right, bottom }) {
  const { bounds, points } = stroke;
  if (bounds.left > right || bounds.right < left || bounds.top > bottom || bounds.bottom < top) return false;
  for (let i = 0; i < points.length; i += 2) {
    if (points[i] >= left && points[i] <= right && points[i + 1] >= top && points[i + 1] <= bottom) return true;
  }
  return crosses(stroke, left, top, right, top, 0) || crosses(stroke, right, top, right, bottom, 0) ||
         crosses(stroke, right, bottom, left, bottom, 0) || crosses(stroke, left, bottom, left, top, 0);
}

function pointToSegment(x, y, ax, ay, bx, by) {
  const dx = bx - ax, dy = by - ay;
  const lengthSquared = dx * dx + dy * dy;
  const t = lengthSquared ? Math.min(1, Math.max(0, ((x - ax) * dx + (y - ay) * dy) / lengthSquared)) : 0;
  return Math.hypot(x - ax - t * dx, y - ay - t * dy);
}

/** Whether two segments cross at a point inside both; touching ends are `pointToSegment`'s. */
function segmentsCross(ax, ay, bx, by, cx, cy, dx, dy) {
  const side = (px, py, qx, qy, rx, ry) => Math.sign((qx - px) * (ry - py) - (qy - py) * (rx - px));
  return side(ax, ay, bx, by, cx, cy) * side(ax, ay, bx, by, dx, dy) < 0 &&
         side(cx, cy, dx, dy, ax, ay) * side(cx, cy, dx, dy, bx, by) < 0;
}
