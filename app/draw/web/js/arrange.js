// What the selection's menu does to the items (`selectionMenu` in main.js). Each function returns
// the changed items as `[before, after]` pairs, for `Drawing.change`.
import { frameAround, shareAngle } from './frame.js';
import { Picture } from './picture.js';

/** Turns the items together, clockwise in degrees. */
export function turn(items, angle) {
  return together(items, { angle }, frameAround(items).center);
}

/** Turns the items back to the angle they were drawn or pasted at. */
export function resetTurn(items) {
  return reset(items, shareAngle(items), item => item.angle !== 0, ({ angle }) => ({ angle: -angle }));
}

/** Gives the items the size they were drawn or pasted at. */
export function resetSize(items) {
  const shareScale = items.every(item => item.scale === items[0].scale);
  return reset(items, shareScale, item => item.scale !== 1, ({ scale }) => ({ scale: 1 / scale }));
}

/**
 * Items changed alike go back together, which also puts them back in place relative to each
 * other. Notes made on a single picture after it was changed go along with it. Any other items
 * go back each around its own center.
 */
function reset(items, isAlike, isChanged, inverseOf) {
  if (isAlike) return isChanged(items[0]) ? together(items, inverseOf(items[0]), frameAround(items).center) : [];
  const pictures = items.filter(item => item instanceof Picture);
  if (pictures.length === 1 && isChanged(pictures[0])) {
    return together(items, inverseOf(pictures[0]), pictures[0].center);
  }
  return items.filter(isChanged).flatMap(item => together([item], inverseOf(item), item.center));
}

function together(items, change, [x, y]) {
  return items.map(item => [item, item.transformedBy(change, x, y)]);
}

/**
 * Restacks the selected ones of all `pictures`, which are in stacking order: `where` is 'front',
 * 'forward', 'backward' or 'back'. Several keep their order among themselves.
 */
export function restack(pictures, selected, where) {
  const isSelected = picture => selected.has(picture);
  let stack = [...pictures];
  const rest = stack.filter(p => !isSelected(p));
  if (where === 'front') stack = [...rest, ...stack.filter(isSelected)];
  else if (where === 'back') stack = [...stack.filter(isSelected), ...rest];
  else {
    // From the end they go to, so that a group moves as one.
    if (where === 'forward') stack.reverse();
    for (let i = 1; i < stack.length; i++) {
      if (isSelected(stack[i]) && !isSelected(stack[i - 1])) [stack[i - 1], stack[i]] = [stack[i], stack[i - 1]];
    }
    if (where === 'forward') stack.reverse();
  }
  // The orders in use, dealt out anew.
  return stack.map((picture, i) => [picture, pictures[i].order])
    .filter(([picture, order]) => picture.order !== order)
    .map(([picture, order]) => [picture, picture.with({ order })]);
}
