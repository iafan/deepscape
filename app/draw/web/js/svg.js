// The drawing's file format: an SVG with one group, which has an <image> per picture and then a
// <path> per stroke, an item to a line. The group's data-deepscape-draw attribute marks it, and
// a path's data-color is its palette number; `stroke` holds the light variant for other viewers,
// which mostly show an SVG on white. The group's data-paper is the paper chosen for the drawing.
// Paths and images are as they were drawn or pasted; an item that was turned or resized since has
// that as its `transform`.
//
// An image's `href` is its data, as a data URL. In the text the page exchanges with the app it
// is the image's id instead (see image.js).
import { addArtwork, parseRoot } from './artwork.js';
import { addImageData, imageById } from './image.js';
import { boxAround } from './item.js';
import { palette } from './palette.js';
import { Picture } from './picture.js';
import { Stroke, parsePath } from './stroke.js';

const marker = 'data-deepscape-draw';
const imageRef = 'image:';
const margin = 16;

/** Items, in stacking order, as an SVG. `embedded` puts in the images' data, not their ids. */
export function toSVG({ items, paper = null }, { embedded = false } = {}) {
  const lines = items.map(item => (item instanceof Picture ? pictureTag(item, embedded) : strokeTag(item)) + '\n');
  const { left, top, right, bottom } = boxAround(items) ?? { left: 0, top: 0, right: 0, bottom: 0 };
  const [x, y, width, height] = [left - margin, top - margin, right - left + 2 * margin, bottom - top + 2 * margin]
    .map(v => Number(v.toFixed(2)));
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="${x} ${y} ${width} ${height}" ` +
    `width="${width}" height="${height}">\n` +
    `<g xmlns="http://www.w3.org/2000/svg" ${marker}="1"${paper ? ` data-paper="${paper}"` : ''} ` +
    `fill="none" stroke-linecap="round" stroke-linejoin="round">\n` +
    `${lines.join('')}</g>\n</svg>\n`;
}

function strokeTag(stroke) {
  const { color, width, data } = stroke;
  return `<path data-color="${color + 1}" stroke="${palette[color].light}" stroke-width="${width}"` +
    `${transformAttribute(stroke)} d="${data}"/>`;
}

function pictureTag(picture, embedded) {
  const { box, image } = picture;
  return `<image x="${box.left}" y="${box.top}" width="${box.width}" height="${box.height}"` +
    `${transformAttribute(picture)} preserveAspectRatio="none" href="${embedded ? image.data : imageRef + image.id}"/>`;
}

function transformAttribute(item) {
  const transform = transformOf(item);
  return transform && ` transform="${transform}"`;
}

function transformOf({ angle, scale, center, decimals }) {
  // A center is half way between two rounded numbers, which takes another digit.
  const [x, y] = center.map(v => Number(v.toFixed(decimals + 1)));
  if (scale === 1) return angle ? `rotate(${angle} ${x} ${y})` : '';
  return `translate(${x} ${y}) ${angle ? `rotate(${angle}) ` : ''}scale(${scale}) translate(${-x} ${-y})`;
}

/**
 * Reads a file's `{ items, paper, isOwn }`; empty text is an empty drawing. An SVG that has
 * anything Draw doesn't write isn't its own: that becomes a picture. Throws, with a message for
 * the user, when the file can't be read.
 */
export async function fromSVG(text) {
  if (!text.trim()) return { items: [], paper: null, isOwn: true };
  const root = parseRoot(text);
  if (!root) throw new Error('It isn’t a readable SVG file.');
  const own = await readOwn(root);
  if (own) return { ...own, isOwn: true };

  // Strokes drawn on artwork by versions of Draw that saved them into its file.
  const group = lastGroup(root);
  const strokes = group && readElements(group);
  const canLift = strokes?.every(s => s instanceof Stroke);
  if (canLift) {
    group.remove();
    restoreSize(root, group);
  }
  const { image, box } = await addArtwork(root);
  return { items: [new Picture(image, box), ...(canLift ? strokes : [])], paper: null, isOwn: false };
}

/** The `{ items, paper }` of an SVG that has only what Draw writes, or null for any other. */
export async function readOwn(root) {
  // Files from before the items had a group of their own mark the root.
  const container = root.hasAttribute(marker) ? root : lastGroup(root);
  if (!container || root.ownerDocument.childNodes.length > 1 || !hasOnly(root, rootAttributes)) return null;
  if (container !== root && (!hasOnlyElements(root, 1) || !hasOnly(container, groupAttributes))) return null;
  if (!hasOnlyElements(container, container.childElementCount)) return null;
  const paper = container.getAttribute('data-paper');
  if (![null, 'light', 'dark'].includes(paper)) return null;
  const elements = readElements(container);
  if (!elements) return null;
  const items = await Promise.all(elements.map(async item => {
    if (item instanceof Stroke) return item;
    const { href, picture } = item;
    const image = await (href.startsWith(imageRef) ? imageById(href.slice(imageRef.length)) : addImageData(href));
    return new Picture(image, picture.box, picture);
  }));
  return { items, paper };
}

const groupAttributes = ['xmlns', marker, 'data-paper', 'fill', 'stroke-linecap', 'stroke-linejoin'];
const rootAttributes = [...groupAttributes, 'viewBox', 'width', 'height'];

function hasOnly(element, attributes) {
  return element.getAttributeNames().every(name => attributes.includes(name));
}

/** Whether an element has `count` child elements and otherwise only space between them. */
function hasOnlyElements(element, count) {
  return element.childElementCount === count && Array.from(element.childNodes).every(node =>
    node.nodeType === Node.ELEMENT_NODE || (node.nodeType === Node.TEXT_NODE && !node.data.trim()));
}

function lastGroup(root) {
  const last = root.lastElementChild;
  return last?.localName === 'g' && last.hasAttribute(marker) && !last.hasAttribute('transform') ? last : null;
}

/**
 * Strokes, and pictures as `{ href, picture }`, with the picture lacking its image; null when
 * there is anything else.
 */
function readElements(container) {
  const items = Array.from(container.children, element =>
    element.localName === 'path' ? readStroke(element) : element.localName === 'image' ? readPicture(element) : null);
  return items.includes(null) ? null : items;
}

const strokeAttributes = ['data-color', 'stroke', 'stroke-width', 'transform', 'd'];
const pictureAttributes = ['x', 'y', 'width', 'height', 'transform', 'preserveAspectRatio', 'href'];

function readStroke(path) {
  if (!hasOnly(path, strokeAttributes) || path.childNodes.length) return null;
  const color = Number(path.getAttribute('data-color')) - 1;
  const width = Number(path.getAttribute('stroke-width'));
  const points = parsePath(path.getAttribute('d') ?? '');
  if (!palette[color] || !(width > 0 && width < Infinity) || !points) return null;
  return checked(new Stroke(color, width, points, readTransform(path)), path);
}

function readPicture(element) {
  if (!hasOnly(element, pictureAttributes) || element.childNodes.length) return null;
  const [left, top, width, height] = ['x', 'y', 'width', 'height'].map(name => parseFloat(element.getAttribute(name)));
  const href = element.getAttribute('href') ?? '';
  const isImage = href.startsWith(imageRef) || href.startsWith('data:image/');
  if (!isImage || !(width > 0 && height > 0) || !Number.isFinite(left + top + width + height)) return null;

  const picture = checked(new Picture(null, { left, top, width, height }, readTransform(element)), element);
  return picture && { href, picture };
}

function readTransform(element) {
  const transform = element.getAttribute('transform') ?? '';
  const angle = Number(/rotate\(([^ )]+)/.exec(transform)?.[1] ?? 0);
  const scale = Number(/scale\(([^)]+)\)/.exec(transform)?.[1] ?? 1);
  return Number.isFinite(angle) && scale > 0 && scale < Infinity ? { angle, scale } : {};
}

/** The item, or null if `element` has another transform than Draw writes for it. */
function checked(item, element) {
  return transformOf(item) === (element.getAttribute('transform') ?? '') ? item : null;
}

/** Puts back the artwork's size, which strokes past its edge had enlarged. */
function restoreSize(root, group) {
  if (!group.hasAttribute('data-enlarged')) return;
  for (const name of ['viewBox', 'width', 'height']) {
    const original = group.getAttribute(`data-root-${name.toLowerCase()}`);
    if (original === null) root.removeAttribute(name);
    else root.setAttribute(name, original);
  }
}
