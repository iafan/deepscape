// The artwork of an SVG file made elsewhere, which the drawing's strokes go on top of. It is
// kept as the file's own text, and saving puts the strokes' group into that text, so the rest
// of the file stays exactly as it was.
//
// The size on the root element is the one exception. Other viewers cut off what is outside it,
// so strokes past the artwork's edge enlarge it. The group then carries the original values,
// which are put back when the file is read.

const svgNamespace = 'http://www.w3.org/2000/svg';
// Pixels per unit of a root's width and height.
const pixelsPer = { '': 1, px: 1, pt: 4 / 3, pc: 16, in: 96, cm: 96 / 2.54, mm: 96 / 25.4, em: 16, ex: 8 };
const defaultWidth = 300, defaultHeight = 150;

/** Parses SVG text to its root element, or returns null when it isn't readable as SVG. */
export function parseRoot(text) {
  const parsed = new DOMParser().parseFromString(text, 'image/svg+xml');
  const root = parsed.documentElement;
  const isReadable = root?.localName === 'svg' && root.namespaceURI === svgNamespace &&
    !parsed.querySelector('parsererror');
  return isReadable ? root : null;
}

export class Background {
  /** Where the artwork is on the canvas, whose units are the file's user units. */
  box;
  /** The artwork as an image, to fill `box`. */
  image;
  // The file's text before and after the place for the strokes' group.
  #before;
  #after;

  /**
   * Reads the artwork from a file's text. `group` is where the strokes' group is in it,
   * `{ start, end, original }`, with `original` the root's size before it was enlarged, if it
   * was; null for a file without one.
   */
  static async read(text, group) {
    const background = new Background();
    // Without one, the group's place is before the root's closing tag.
    const start = group?.start ?? text.lastIndexOf('</');
    background.#before = text.slice(0, start);
    background.#after = text.slice(group?.end ?? start);
    if (group?.original) background.#before = withRootSize(background.#before, group.original);

    // Checked by reading back a file put together that way: text can be laid out so that the
    // search above goes wrong, and saving must not damage the file.
    const probe = parseRoot(`${background.#before}<g xmlns="${svgNamespace}" id="probe"/>${background.#after}`);
    if (probe?.lastElementChild?.id !== 'probe' || !findRootTag(background.#before)) {
      throw new Error('It is laid out in a way Draw can’t add strokes to.');
    }

    background.box = boxOf(rootSize(probe));
    background.image = await loadImage(background.#imageText());
    return background;
  }

  /** The file's text without any strokes, as it was before the first. */
  get text() {
    return this.#before + this.#after;
  }

  /**
   * The file's text with strokes that take up `bounds`. `makeGroup(original)` returns their
   * group's markup, given the root's original size if this enlarges it, or null.
   */
  textWith(bounds, makeGroup) {
    const original = rootSize(parseRoot(this.text));
    const enlarged = enlarge(original, this.box, bounds);
    if (!enlarged) return this.#before + makeGroup(null) + this.#after;
    return withRootSize(this.#before, enlarged) + makeGroup(original) + this.#after;
  }

  /** The artwork at a size that maps its box onto the image exactly. */
  #imageText() {
    const { left, top, right, bottom } = this.box;
    const width = right - left, height = bottom - top;
    const size = { viewBox: [left, top, width, height].join(' '), width, height, preserveAspectRatio: 'none' };
    return withRootSize(this.#before, size) + this.#after;
  }
}

/** The root's size attributes, null for the ones it doesn't have. */
function rootSize(root) {
  return Object.fromEntries(['viewBox', 'width', 'height'].map(name => [name, root.getAttribute(name)]));
}

function boxOf({ viewBox, width, height }) {
  const [x, y, w, h] = (viewBox ?? '').trim().split(/[\s,]+/).map(Number);
  if (w > 0 && h > 0 && Number.isFinite(x + y + w + h)) return { left: x, top: y, right: x + w, bottom: y + h };
  return { left: 0, top: 0, right: pixels(width) ?? defaultWidth, bottom: pixels(height) ?? defaultHeight };
}

/** A length as its number and unit, or null for one that isn't absolute, such as 100%. */
function parseLength(length) {
  const [, number, unit] = /^\s*(\d*\.?\d+(?:e[+-]?\d+)?)\s*([a-z]*)\s*$/i.exec(length ?? '') ?? [];
  return Number(number) > 0 && unit in pixelsPer ? { number: Number(number), unit } : null;
}

function pixels(length) {
  const parsed = parseLength(length);
  return parsed && parsed.number * pixelsPer[parsed.unit];
}

/** The size that takes in `bounds` at the artwork's scale, or null when `box` already does. */
function enlarge({ width, height }, box, bounds) {
  if (bounds.left >= box.left && bounds.top >= box.top &&
      bounds.right <= box.right && bounds.bottom <= box.bottom) return null;
  const round = v => Number(v.toFixed(3));
  const left = Math.floor(Math.min(box.left, bounds.left)), top = Math.floor(Math.min(box.top, bounds.top));
  const newWidth = Math.ceil(Math.max(box.right, bounds.right)) - left;
  const newHeight = Math.ceil(Math.max(box.bottom, bounds.bottom)) - top;
  const scaled = (length, factor) => {
    const parsed = parseLength(length);
    return parsed ? round(parsed.number * factor) + parsed.unit : length;
  };
  return {
    viewBox: [left, top, newWidth, newHeight].join(' '),
    width: scaled(width, newWidth / (box.right - box.left)),
    height: scaled(height, newHeight / (box.bottom - box.top)),
  };
}

/** `text` with attributes of its root tag set, or taken out where the value is null. */
function withRootSize(text, attributes) {
  const tag = findRootTag(text);
  if (!tag) return text;
  let markup = text.slice(tag.start, tag.end);
  for (const [name, value] of Object.entries(attributes)) markup = withAttribute(markup, name, value);
  return text.slice(0, tag.start) + markup + text.slice(tag.end);
}

/** Finds the root's start tag, past comments, processing instructions and a doctype. */
function findRootTag(text) {
  const parts = /<!--[\s\S]*?-->|<\?[\s\S]*?\?>|<!DOCTYPE(?:[^[>]|\[[\s\S]*?\]\s*(?=>))*>|<[^\s!?/>](?:[^>"']|"[^"]*"|'[^']*')*>/g;
  for (const { 0: part, index } of text.matchAll(parts)) {
    if (!/^<[!?]/.test(part)) return { start: index, end: index + part.length };
  }
  return null;
}

function withAttribute(tag, name, value) {
  for (const match of tag.matchAll(/\s+([^\s=/>"']+)\s*=\s*("[^"]*"|'[^']*')/g)) {
    if (match[1] !== name) continue;
    const end = match.index + match[0].length;
    if (value === null) return tag.slice(0, match.index) + tag.slice(end);
    // The file's own quotes, so that putting the original size back restores its text.
    const quote = match[2][0];
    return tag.slice(0, end - match[2].length) + quote + escapeAttribute(value) + quote + tag.slice(end);
  }
  return value === null ? tag : tag.replace(/>$/, () => ` ${name}="${escapeAttribute(value)}">`);
}

export function escapeAttribute(value) {
  return String(value).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/"/g, '&quot;').replace(/'/g, '&#39;');
}

/** An SVG in an image runs no scripts and loads nothing from outside the file. */
function loadImage(text) {
  const url = URL.createObjectURL(new Blob([text], { type: 'image/svg+xml' }));
  const image = new Image();
  return new Promise((resolve, reject) => {
    image.onload = () => resolve(image);
    image.onerror = () => reject(new Error('Its artwork can’t be shown.'));
    image.src = url;
  }).finally(() => URL.revokeObjectURL(url));
}
