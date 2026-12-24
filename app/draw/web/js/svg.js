// The drawing's file format: an SVG whose last element is a group with one <path> per stroke,
// a stroke to a line. The group's data-deepscape-draw attribute marks it as the strokes, and a
// path's data-color is its palette number; `stroke` holds the light variant for other viewers,
// which mostly show an SVG on white. Anything else in the file is a `Background`.
import { Background, escapeAttribute, parseRoot } from './background.js';
import { palette } from './palette.js';
import { Stroke, parsePath } from './stroke.js';

const marker = 'data-deepscape-draw';
// Carry the root's original size when strokes enlarged it (see background.js).
const enlargedMarker = 'data-enlarged';
const originalSize = { viewBox: 'data-root-viewbox', width: 'data-root-width', height: 'data-root-height' };
const margin = 16;

/** The contents as an SVG file. `bounds` is the box around the strokes, null without any. */
export function toSVG({ strokes, background, bounds }) {
  const paths = strokes.map(s =>
    `<path data-color="${s.color + 1}" stroke="${palette[s.color].light}" stroke-width="${s.width}" d="${s.data}"/>\n`);
  const makeGroup = original => {
    const kept = original ? ` ${enlargedMarker}="1"` + Object.entries(originalSize)
      .filter(([name]) => original[name] !== null)
      .map(([name, attribute]) => ` ${attribute}="${escapeAttribute(original[name])}"`).join('') : '';
    return `<g xmlns="http://www.w3.org/2000/svg" ${marker}="1"${kept} fill="none" ` +
      `stroke-linecap="round" stroke-linejoin="round">\n${paths.join('')}</g>\n`;
  };

  if (background) return strokes.length ? background.textWith(bounds, makeGroup) : background.text;
  const { left, top, right, bottom } = bounds ?? { left: 0, top: 0, right: 0, bottom: 0 };
  const [x, y, width, height] = [left - margin, top - margin, right - left + 2 * margin, bottom - top + 2 * margin]
    .map(v => Number(v.toFixed(2)));
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="${x} ${y} ${width} ${height}" ` +
    `width="${width}" height="${height}">\n${makeGroup(null)}</svg>\n`;
}

/**
 * Reads an SVG file's `{ strokes, background }`; empty text is an empty drawing. Throws, with
 * a message for the user, when it can't be read or added to.
 */
export async function fromSVG(text) {
  if (!text.trim()) return { strokes: [], background: null };
  const root = parseRoot(text);
  if (!root) throw new Error('It isn’t a readable SVG file.');

  // Files from before strokes had a group of their own mark the root.
  const container = root.hasAttribute(marker) ? root : lastGroup(root);
  const strokes = container && readStrokes(container);
  if (strokes && (container === root || root.childElementCount === 1)) return { strokes, background: null };

  const group = strokes && container !== root ? findGroup(text, root) : null;
  // Strokes another program rewrote beyond recognition stay in the artwork.
  if (!group) return { strokes: [], background: await Background.read(text, null) };
  const original = container.hasAttribute(enlargedMarker) ? Object.fromEntries(
    Object.entries(originalSize).map(([name, attribute]) => [name, container.getAttribute(attribute)])) : null;
  return { strokes, background: await Background.read(text, { ...group, original }) };
}

/** The strokes' group: it is last, as anything after it would be covered by later strokes. */
function lastGroup(root) {
  const last = root.lastElementChild;
  return last?.localName === 'g' && last.hasAttribute(marker) && !last.hasAttribute('transform') ? last : null;
}

/** The strokes in an element, or null when it holds anything else. */
function readStrokes(container) {
  const strokes = Array.from(container.children, path => {
    const color = Number(path.getAttribute('data-color')) - 1;
    const width = Number(path.getAttribute('stroke-width'));
    const points = path.localName === 'path' && !path.hasAttribute('transform') &&
      parsePath(path.getAttribute('d') ?? '');
    return palette[color] && width > 0 && width < Infinity && points ? new Stroke(color, width, points) : null;
  });
  return strokes.includes(null) ? null : strokes;
}

/** Where the last strokes' group is in the file's text, or null when the search isn't certain. */
function findGroup(text, root) {
  const groups = [...text.matchAll(/<g\s[^>]*\bdata-deepscape-draw=[^>]*(?:\/>|>[\s\S]*?<\/g\s*>)\n?/g)];
  if (groups.length !== root.querySelectorAll(`g[${marker}]`).length) return null;
  const { 0: markup, index } = groups.at(-1);
  return { start: index, end: index + markup.length };
}
