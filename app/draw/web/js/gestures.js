// What a drag on the canvas does. Each gesture gets the pointer's positions in page pixels:
// `move` for each one, then `finish`, or `cancel` to leave no trace.
import { Stroke, crosses, touches } from './stroke.js';

// On-screen sizes, whatever the zoom: zooming in gives a finer pen.
const penWidth = 3;
const eraserReach = 4;
const selectReach = 5;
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

/** The topmost stroke under a page point, if any. */
export function strokeAt({ drawing, view }, pageX, pageY) {
  const [x, y] = view.toCanvas(pageX, pageY);
  return drawing.strokes.findLast(s => crosses(s, x, y, x, y, selectReach / view.zoom));
}

/** Whether dragging from a page point moves the selection: anywhere in the box around it. */
export function isOverSelection({ view, selection }, pageX, pageY) {
  const box = selection.bounds;
  if (!box) return false;
  const [x, y] = view.toCanvas(pageX, pageY);
  const reach = selectReach / view.zoom;
  return x >= box.left - reach && x <= box.right + reach && y >= box.top - reach && y <= box.bottom + reach;
}

/**
 * Drags the selection, or a stroke it selects first; from empty canvas it selects the strokes
 * its box touches. A click selects one stroke, or none. With `extend` a click adds or takes
 * out one stroke, and a drag adds to the selection.
 */
export class SelectGesture {
  #drawing; #view; #renderer; #selection;
  #startX; #startY; #start;
  #hit; #extend; #moves;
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
    this.#before = [...this.#selection.strokes];
    this.#extend = extend;
    this.#hit = strokeAt(context, pageX, pageY);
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
      this.#selection.moveTo(x - startX, y - startY);
      return;
    }
    const box = {
      left: Math.min(x, startX), top: Math.min(y, startY),
      right: Math.max(x, startX), bottom: Math.max(y, startY),
    };
    this.#renderer.marquee = box;
    const touched = this.#drawing.strokes.filter(s => touches(s, box));
    this.#selection.set(this.#extend ? this.#before.concat(touched) : touched);
  }

  finish() {
    this.#renderer.marquee = null;
    this.#renderer.refreshLive();
    if (!this.#dragging) this.#click();
    else if (this.#moves) {
      const [dx, dy] = this.#selection.offset;
      // The selection follows the edit to the moved strokes, which clears its offset.
      this.#drawing.move([...this.#selection.strokes], dx, dy);
    }
  }

  cancel() {
    this.#renderer.marquee = null;
    this.#selection.set(this.#before);
  }

  #click() {
    const hit = this.#hit ? [this.#hit] : [];
    if (!this.#extend) this.#selection.set(hit);
    else if (this.#before.includes(this.#hit)) this.#selection.set(this.#before.filter(s => s !== this.#hit));
    else this.#selection.set(this.#before.concat(hit));
  }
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
