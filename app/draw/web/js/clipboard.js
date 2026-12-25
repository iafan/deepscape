// Copying items as SVG text, which other programs can paste, and reading what a paste brings.
import { addArtwork, parseInHTML, parseRoot } from './artwork.js';
import { addImage, imageTypes } from './image.js';
import { boxAround, centerOf } from './item.js';
import { Picture } from './picture.js';
import { readOwn, toSVG } from './svg.js';

export function copyItems(items, clipboardData) {
  clipboardData.setData('text/plain', toSVG({ items }, { embedded: true }));
}

/**
 * Takes what can be pasted out of the clipboard, which is readable only during the event.
 * Returns a function that makes items of it, or null when there is nothing for the canvas.
 *
 * `make({ center, zoom, room })` puts the items around the canvas point `center`. Ones copied
 * from a drawing keep their size; others show at their natural size on screen at `zoom`,
 * or smaller to fit in `room`, `{ width, height }` in page pixels.
 */
export function readClipboard(clipboardData) {
  const text = clipboardData.getData('text/plain');
  if (/^\s*<(?:\?xml|!--|!doctype\s+svg|svg[\s>])/i.test(text) && /<svg[\s>]/i.test(text)) {
    return place => fromText(text, place);
  }
  const files = Array.from(clipboardData.files).filter(file => imageTypes.includes(file.type));
  if (!files.length) return null;
  return async place => {
    const items = [];
    for (const file of files) items.push(...await fromFile(file, place));
    return items;
  };
}

async function fromFile(file, place) {
  if (file.type === 'image/svg+xml') return fromText(await file.text(), place);
  const image = await addImage(file);
  // A screenshot has the display's pixels, several to a page pixel on a Retina one.
  const { naturalWidth, naturalHeight } = image.element;
  return [placed(image, naturalWidth / devicePixelRatio, naturalHeight / devicePixelRatio, place)];
}

async function fromText(text, place) {
  const strict = parseRoot(text);
  const own = strict && await readOwn(strict);
  if (own) return centered(own.items, place.center);
  const root = strict ?? parseInHTML(text);
  if (!root) throw new Error('It isn’t readable as SVG.');
  const { image, width, height } = await addArtwork(root);
  return [placed(image, width, height, place)];
}

function placed(image, width, height, { center: [x, y], zoom, room }) {
  const scale = Math.min(1, room.width / width, room.height / height) / zoom;
  width *= scale;
  height *= scale;
  return new Picture(image, { left: x - width / 2, top: y - height / 2, width, height });
}

function centered(items, [x, y]) {
  const box = boxAround(items);
  if (!box) return items;
  const [centerX, centerY] = centerOf(box);
  return items.map(item => item.movedBy(x - centerX, y - centerY));
}
