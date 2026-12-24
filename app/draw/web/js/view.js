// The part of the infinite canvas in view: the canvas point at the page's top left corner,
// and the zoom (page pixels per canvas unit).

const minZoom = 0.01, maxZoom = 40;

export class View {
  x = 0;
  y = 0;
  zoom = 1;
  #onChange;

  constructor(onChange) {
    this.#onChange = onChange;
  }

  toCanvas(pageX, pageY) {
    return [this.x + pageX / this.zoom, this.y + pageY / this.zoom];
  }

  /** Moves the drawing by a distance in page pixels. */
  panBy(dx, dy) {
    this.set(this.x - dx / this.zoom, this.y - dy / this.zoom, this.zoom);
  }

  /** Zooms by `factor`, keeping what's under the page point (pageX, pageY) in place. */
  zoomBy(factor, pageX, pageY) {
    const zoom = clampZoom(this.zoom * factor);
    const [x, y] = this.toCanvas(pageX, pageY);
    this.set(x - pageX / zoom, y - pageY / zoom, zoom);
  }

  /** Centers `box` in a page of the given size, at the zoom that fits it, up to `closest`. */
  show(box, width, height, closest = 1) {
    const margin = 48;
    const { left, top, right, bottom } = box ?? { left: 0, top: 0, right: width, bottom: height };
    const fit = box
      ? Math.min(closest, Math.max(1, width - 2 * margin) / (right - left), Math.max(1, height - 2 * margin) / (bottom - top))
      : 1;
    const zoom = clampZoom(fit);
    this.set((left + right - width / zoom) / 2, (top + bottom - height / zoom) / 2, zoom);
  }

  set(x, y, zoom) {
    if (![x, y, zoom].every(Number.isFinite)) return;
    this.x = x;
    this.y = y;
    this.zoom = clampZoom(zoom);
    this.#onChange();
  }
}

function clampZoom(zoom) {
  return Math.min(maxZoom, Math.max(minZoom, zoom));
}
