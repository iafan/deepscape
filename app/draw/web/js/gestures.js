// What a drag on the canvas does. Each gesture gets the pointer's positions in page pixels,
// and whether ⇧ is held: `move` for each one, then `finish`, or `cancel` to leave no trace.
import { cornerOf, toFrame } from './frame.js';
import { boxMargin } from './renderer.js';
import { Stroke, crosses } from './stroke.js';

// On-screen sizes, whatever the zoom: zooming in gives a finer pen.
const penWidth = 3;
const eraserReach = 4;
const selectReach = 5;
// How far from a corner of the selection's box a press resizes it, and how small it can get.
const cornerReach = 8;
const smallestSize = 8;
// How far around the corner a press turns it, and the angles, in degrees, it can snap to.
const turnReach = 28;
const angleStep = 15;
// A press that moves less than this is a click.
const dragDistance = 3;
// Points closer together than this carry the hand's jitter and the mouse's whole-pixel steps.
const pointSpacing = 2;
// How far each point moves from the last one toward the pointer. Below 1 it smooths the line;
// the pen's tip still follows the pointer exactly.
const follow = 0.6;

export class PenGesture {
  #drawing; #view; #renderer; #color; #width;
  #points = [];
  #tip;

  constructor({ drawing, view, renderer }, color, pageX, pageY) {
    this.#drawing = drawing;
    this.#view = view;
    this.#renderer = renderer;
    this.#color = color;
    this.#width = penWidth / view.zoom;
    this.#tip = view.toCanvas(pageX, pageY);
    this.#points.push(...this.#tip);
    this.#show();
  }

  move(pageX, pageY) {
    const [x, y] = this.#tip = this.#view.toCanvas(pageX, pageY);
    const [lastX, lastY] = this.#points.slice(-2);
    if (Math.hypot(x - lastX, y - lastY) * this.#view.zoom >= pointSpacing) {
      this.#points.push(lastX + (x - lastX) * follow, lastY + (y - lastY) * follow);
    }
    this.#show();
  }

  finish() {
    this.#renderer.live = null;
    this.#drawing.add([new Stroke(this.#color, this.#width, this.#pointsToTip())]);
  }

  cancel() {
    this.#renderer.live = null;
    this.#renderer.refreshLive();
  }

  #pointsToTip() {
    const [x, y] = this.#tip;
    const [lastX, lastY] = this.#points.slice(-2);
    return x === lastX && y === lastY ? this.#points : this.#points.concat(x, y);
  }

  #show() {
    this.#renderer.live = { color: this.#color, width: this.#width, points: this.#pointsToTip() };
    this.#renderer.refreshLive();
  }
}

/** Marks the strokes it crosses, and removes them all as one edit at the end. */
export class EraserGesture {
  #drawing; #view; #renderer;
  #last;

  constructor({ drawing, view, renderer }, pageX, pageY) {
    this.#drawing = drawing;
    this.#view = view;
    this.#renderer = renderer;
    this.#last = view.toCanvas(pageX, pageY);
    this.move(pageX, pageY);
  }

  move(pageX, pageY) {
    const [x, y] = this.#view.toCanvas(pageX, pageY);
    const [lastX, lastY] = this.#last;
    this.#last = [x, y];
    const { marked } = this.#renderer;
    const before = marked.size;
    for (const stroke of this.#drawing.strokes) {
      if (!marked.has(stroke) && crosses(stroke, lastX, lastY, x, y, eraserReach / this.#view.zoom)) marked.add(stroke);
    }
    if (marked.size !== before) this.#renderer.refresh();
  }

  finish() {
    const strokes = [...this.#renderer.marked];
    this.cancel();
    if (strokes.length) this.#drawing.remove(strokes);
  }

  cancel() {
    this.#renderer.marked.clear();
    this.#renderer.refresh();
  }
}

/** The topmost item under a page point, if any. */
export function itemAt({ drawing, view }, pageX, pageY) {
  const [x, y] = view.toCanvas(pageX, pageY);
  return drawing.items.findLast(item => item.isAt(x, y, selectReach / view.zoom));
}

/** Whether dragging from a page point moves the selection: anywhere in the box around it. */
export function isOverSelection({ view, selection }, pageX, pageY) {
  const { frame } = selection;
  if (!frame) return false;
  const [across, down] = toFrame(frame, ...view.toCanvas(pageX, pageY));
  const reach = selectReach / view.zoom;
  return Math.abs(across) <= frame.halfWidth + reach && Math.abs(down) <= frame.halfHeight + reach;
}

/**
 * Drags the selection, or an item it selects first; from empty canvas it selects the items its
 * box picks. A click selects one item, or none. With `extend` a click adds or takes out one
 * item, and a drag adds to the selection, wherever it starts.
 */
export class SelectGesture {
  #drawing; #view; #renderer; #selection;
  #startX; #startY; #start;
  #hit; #extend; #moves; #moved;
  #before;
  #dragging = false;

  constructor(context, extend, pageX, pageY) {
    this.#drawing = context.drawing;
    this.#view = context.view;
    this.#renderer = context.renderer;
    this.#selection = context.selection;
    this.#startX = pageX;
    this.#startY = pageY;
    this.#start = this.#view.toCanvas(pageX, pageY);
    this.#before = [...this.#selection.items];
    this.#extend = extend;
    this.#hit = itemAt(context, pageX, pageY);
    const overSelection = isOverSelection(context, pageX, pageY);
    this.#moves = !extend && (overSelection || !!this.#hit);
    if (this.#moves && !overSelection) this.#selection.set([this.#hit]);
  }

  move(pageX, pageY) {
    this.#dragging ||= Math.hypot(pageX - this.#startX, pageY - this.#startY) >= dragDistance;
    if (!this.#dragging) return;
    const [x, y] = this.#view.toCanvas(pageX, pageY);
    const [startX, startY] = this.#start;
    if (this.#moves) {
      this.#moved = [x - startX, y - startY];
      this.#selection.moveTo(...this.#moved);
      return;
    }
    const box = {
      left: Math.min(x, startX), top: Math.min(y, startY),
      right: Math.max(x, startX), bottom: Math.max(y, startY),
    };
    this.#renderer.marquee = box;
    const picked = this.#drawing.items.filter(item => item.isPickedBy(box));
    this.#selection.set(this.#extend ? this.#before.concat(picked) : picked);
  }

  finish() {
    this.#renderer.marquee = null;
    this.#renderer.refreshLive();
    if (!this.#dragging) this.#click();
    else if (this.#moves) {
      // The selection follows the edit to the moved items, which ends its shift.
      this.#drawing.move([...this.#selection.items], ...this.#moved);
    }
  }

  cancel() {
    this.#renderer.marquee = null;
    this.#selection.set(this.#before);
  }

  #click() {
    const hit = this.#hit ? [this.#hit] : [];
    if (!this.#extend) this.#selection.set(hit);
    else if (this.#before.includes(this.#hit)) this.#selection.set(this.#before.filter(item => item !== this.#hit));
    else this.#selection.set(this.#before.concat(hit));
  }
}

/**
 * What dragging from a page point at a corner of the selection's box does, or null away from
 * them: `{ turns, sideX, sideY }`. On the corner's square it resizes the selection, and around
 * it, outside the box, it `turns` it. The sides are as in `cornerOf`.
 */
export function cornerAt({ view, selection }, pageX, pageY) {
  const { frame } = selection;
  if (!frame) return null;
  const [across, down] = toFrame(frame, ...view.toCanvas(pageX, pageY)).map(v => v * view.zoom);
  // From the square's center, outward being positive.
  const outX = Math.abs(across) - frame.halfWidth * view.zoom - boxMargin;
  const outY = Math.abs(down) - frame.halfHeight * view.zoom - boxMargin;
  const corner = { sideX: across < 0 ? -1 : 1, sideY: down < 0 ? -1 : 1 };
  if (Math.max(Math.abs(outX), Math.abs(outY)) <= cornerReach) return { turns: false, ...corner };
  if (Math.max(outX, outY) > 0 && Math.hypot(outX, outY) <= turnReach) return { turns: true, ...corner };
  return null;
}

/** The pointer's look at a corner (see pointer.js). */
export function cornerLook({ selection: { frame } }, { turns, sideX, sideY }) {
  // The direction from the box's center, for a square one.
  const outward = Math.atan2(sideY, sideX) * 180 / Math.PI + frame.angle;
  return { mode: turns ? 'turn' : 'resize', angle: outward };
}

/** Drags a corner of the selection's box, which resizes the items in proportion. */
export class ResizeGesture {
  #drawing; #view; #selection;
  #start; #anchor; #diagonal; #smallest;
  #scale = 1;

  constructor({ drawing, view, selection }, { sideX, sideY }, pageX, pageY) {
    this.#drawing = drawing;
    this.#view = view;
    this.#selection = selection;
    this.#start = view.toCanvas(pageX, pageY);
    const { frame } = selection;
    // The opposite corner stays where it is.
    this.#anchor = cornerOf(frame, -sideX, -sideY);
    this.#diagonal = cornerOf(frame, sideX, sideY).map((v, i) => v - this.#anchor[i]);
    this.#smallest = Math.min(1, smallestSize / view.zoom / 2 / Math.max(frame.halfWidth, frame.halfHeight));
  }

  move(pageX, pageY) {
    const [x, y] = this.#view.toCanvas(pageX, pageY);
    const [width, height] = this.#diagonal;
    // How far along the box's diagonal the pointer has gone.
    const along = ((x - this.#start[0]) * width + (y - this.#start[1]) * height) / (width ** 2 + height ** 2);
    this.#scale = Math.max(this.#smallest, 1 + along);
    this.#selection.transformTo({ scale: this.#scale }, ...this.#anchor);
  }

  finish() {
    if (this.#scale !== 1) transformSelection(this.#drawing, this.#selection, { scale: this.#scale }, this.#anchor);
  }

  cancel() {
    this.#selection.set(this.#selection.items);
  }
}

/** Drags around the center of the selection's box, which turns the items. */
export class TurnGesture {
  #drawing; #view; #selection;
  #center; #frameAngle; #lookAngle; #startDirection;
  #angle = 0;

  constructor(context, corner, pageX, pageY) {
    this.#drawing = context.drawing;
    this.#view = context.view;
    this.#selection = context.selection;
    this.#center = context.selection.frame.center;
    this.#frameAngle = context.selection.frame.angle;
    this.#lookAngle = cornerLook(context, corner).angle;
    this.#startDirection = this.#directionOf(pageX, pageY);
  }

  #directionOf(pageX, pageY) {
    const [x, y] = this.#view.toCanvas(pageX, pageY);
    return Math.atan2(y - this.#center[1], x - this.#center[0]) * 180 / Math.PI;
  }

  /** With `snaps` the box stops at every 15 degrees from upright. */
  move(pageX, pageY, snaps) {
    const angle = this.#frameAngle + this.#directionOf(pageX, pageY) - this.#startDirection;
    this.#angle = (snaps ? Math.round(angle / angleStep) * angleStep : angle) - this.#frameAngle;
    this.#selection.transformTo({ angle: this.#angle }, ...this.#center);
  }

  /** The pointer keeps pointing away from the center. */
  get look() {
    return { mode: 'turn', angle: this.#lookAngle + this.#angle };
  }

  finish() {
    if (this.#angle % 360) transformSelection(this.#drawing, this.#selection, { angle: this.#angle }, this.#center);
    else this.cancel();
  }

  cancel() {
    this.#selection.set(this.#selection.items);
  }
}

function transformSelection(drawing, selection, change, [x, y]) {
  drawing.change([...selection.items].map(item => [item, item.transformedBy(change, x, y)]));
}

export class PanGesture {
  #view; #x; #y;

  constructor({ view }, pageX, pageY) {
    this.#view = view;
    this.#x = pageX;
    this.#y = pageY;
  }

  move(pageX, pageY) {
    this.#view.panBy(pageX - this.#x, pageY - this.#y);
    this.#x = pageX;
    this.#y = pageY;
  }

  finish() {}
  cancel() {}
}
