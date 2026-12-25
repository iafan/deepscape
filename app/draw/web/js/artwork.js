// Reads SVG made by other programs, to become a picture.
import { addImage } from './image.js';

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

/** Finds SVG written as it is in HTML, without namespaces. Returns its root element, or null. */
export function parseInHTML(text) {
  return new DOMParser().parseFromString(text, 'text/html').querySelector('svg');
}

/**
 * Registers the artwork under `root` as an image. Returns `{ image, box, width, height }`: the
 * box it takes up in its own units, and its size in pixels.
 */
export async function addArtwork(root) {
  const box = boxOf(root);
  const width = pixels(root.getAttribute('width')) ?? box.width;
  // With the size spelled out, every program maps the box onto the picture the same way.
  root.setAttribute('viewBox', [box.left, box.top, box.width, box.height].join(' '));
  root.setAttribute('width', box.width);
  root.setAttribute('height', box.height);
  root.setAttribute('preserveAspectRatio', 'none');
  const text = new XMLSerializer().serializeToString(root);
  const image = await addImage(new Blob([text], { type: 'image/svg+xml' }));
  return { image, box, width, height: width * box.height / box.width };
}

function boxOf(root) {
  const [left, top, width, height] = (root.getAttribute('viewBox') ?? '').trim().split(/[\s,]+/).map(Number);
  if (width > 0 && height > 0 && Number.isFinite(left + top + width + height)) return { left, top, width, height };
  return {
    left: 0, top: 0,
    width: pixels(root.getAttribute('width')) ?? defaultWidth,
    height: pixels(root.getAttribute('height')) ?? defaultHeight,
  };
}

/** A length in pixels, or null for one that isn't absolute, such as 100%. */
function pixels(length) {
  const [, number, unit] = /^\s*(\d*\.?\d+(?:e[+-]?\d+)?)\s*([a-z]*)\s*$/i.exec(length ?? '') ?? [];
  return Number(number) > 0 && unit in pixelsPer ? Number(number) * pixelsPer[unit] : null;
}
