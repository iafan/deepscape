// Puts the page together: the drawing, its view and file, and the input that acts on them. The
// scripts in ../document/ are from app/pluginkit/document.
//
// `window.DRAW`, embedded in the page, has the settings kept for all drawings (settings.go).
import { DocumentSync } from '../document/document-sync.js';
import { FileDialogs } from '../document/file-dialogs.js';
import { resetSize, resetTurn, restack, turn } from './arrange.js';
import { copyItems, readClipboard } from './clipboard.js';
import { Drawing } from './drawing.js';
import {
  EraserGesture, PanGesture, PenGesture, ResizeGesture, SelectGesture, TurnGesture,
  cornerAt, cornerLook, isOverSelection, itemAt,
} from './gestures.js';
import { Menu } from './menu.js';
import { onSchemeChange, palette, showPaper, shownPaper } from './palette.js';
import { Pointer } from './pointer.js';
import { Renderer } from './renderer.js';
import { Selection } from './selection.js';
import { fromSVG, toSVG } from './svg.js';
import { Toolbar } from './toolbar.js';
import { View } from './view.js';

const stage = document.getElementById('stage');
const grids = ['none', 'small', 'large'];
// `mode` is 'pen', 'eraser' or 'select'.
const tool = { mode: 'pen', color: 0, grid: window.DRAW.grid };

const selection = new Selection(() => {
  renderer.refresh();
  pointer.refresh();
});
const drawing = new Drawing(edit => {
  selection.follow(edit);
  // The menu's entries are for the items as they were when it opened.
  menu.close();
  showPaper(drawing.paper);
  showTools();
  changed();
  // An emptied canvas has nothing left to erase or select.
  if (edit.removed.length && !drawing.items.length && tool.mode !== 'pen') setMode('pen');
});
const view = new View(() => {
  renderer.refresh();
  pointer.refresh();
});
// The drawing as the document that `DocumentSync` keeps in the tab's file.
const editor = {
  get revision() { return drawing.revision; },
  get edited() { return drawing.edited; },
  get isEmpty() { return !drawing.items.length; },
  markSaved: revision => drawing.markSaved(revision),
  text: () => toSVG(drawing),
  parse: fromSVG,
  load(contents) {
    drawing.load(contents);
    showWholeDrawing();
  },
  replace: contents => drawing.replace(contents),
  owns: contents => contents.isOwn,
  annotatedName: name => name.replace(/(?:\.annotated)?(?:\.svg)?$/i, '.annotated.svg'),
};
const sync = new DocumentSync({ editor, whenIdle, onStatus: showTitle });
const fileDialogs = new FileDialogs({
  sync, editor, draftName: 'Drawing.svg',
  types: [{ description: 'SVG drawing', accept: { 'image/svg+xml': ['.svg'] } }],
});
const renderer = new Renderer(drawing, view, selection, document.getElementById('scene'),
  document.getElementById('live'));
const pointer = new Pointer(stage, lookAt);
const context = { drawing, view, renderer, selection };
const toolbar = new Toolbar({
  onColor: pickColor,
  onEraser: toggleEraser,
  onSelect: () => setMode(tool.mode === 'select' ? 'pen' : 'select'),
  onPaper: switchPaper,
  onGrid: cycleGrid,
});

function changed() {
  renderer.refresh();
  pointer.refresh();
  sync.schedule();
}

/** Names the file, with a dot while it can't be saved. */
function showTitle() {
  const name = (sync.fileName || sync.suggestedName).replace(/\.svg$/i, '');
  document.title = name ? (sync.blocked ? `• ${name}` : name) : 'Draw';
}

// ── Tools ──────────────────────────────────────────────────────

function showTools() {
  renderer.grid = tool.grid;
  renderer.hasHandles = tool.mode === 'select';
  renderer.refresh();
  toolbar.show(tool);
  pointer.refresh();
}

function pickColor(index) {
  tool.color = index;
  setMode('pen');
}

function setMode(mode) {
  tool.mode = mode;
  if (mode !== 'select') selection.set([]);
  showTools();
}

function toggleEraser() {
  setMode(tool.mode === 'pen' ? 'eraser' : 'pen');
}

// Leaves the tool as it is: with the pen or the eraser the selection is there for one move or
// delete, and the tool carries on after it (see `endGesture`).
function selectAll() {
  selection.set(drawing.items);
}

/** Changes between light and dark; from then on the drawing has its own paper. */
function switchPaper() {
  drawing.usePaper(shownPaper() === 'dark' ? 'light' : 'dark');
}

let gridTimer = 0;
function cycleGrid() {
  tool.grid = grids[(grids.indexOf(tool.grid) + 1) % grids.length];
  showTools();
  // Kept for tabs opened later, once the cycling stops.
  clearTimeout(gridTimer);
  gridTimer = setTimeout(() => fetch('grid', { method: 'POST', body: tool.grid }).catch(() => {}), 400);
}

// A tab opened in the background has no size to fit the drawing to until it is shown.
let fitWhenSized = false;

function showWholeDrawing() {
  fitWhenSized = !stage.clientWidth;
  if (fitWhenSized) return;
  // Artwork can be in any units, such as an icon 24 across, so it fills the page.
  const closest = drawing.pictures.some(({ image }) => image.isVector) ? Infinity : 1;
  view.show(drawing.bounds, stage.clientWidth, stage.clientHeight, closest);
}

function zoomAtCenter(factor) {
  view.zoomBy(factor, stage.clientWidth / 2, stage.clientHeight / 2);
}

// ── Pointer ────────────────────────────────────────────────────

let gesture = null, gesturePointer = 0;
// The pointer's look when the gesture began, which it keeps to the end.
let gestureLook;
// Called when the gesture ends (see `whenIdle`).
let idleCallbacks = [];

/** Resolves once no gesture is in progress, for changes that would pull items from under it. */
function whenIdle() {
  return gesture ? new Promise(resolve => idleCallbacks.push(resolve)) : Promise.resolve();
}

/** What a press at a page point would do, as the pointer shows it (see pointer.js). */
function lookAt(x, y) {
  if (gesture) return gesture.look ?? gestureLook;
  const corner = tool.mode === 'select' && cornerAt(context, x, y);
  if (corner) return cornerLook(context, corner);
  const movable = isOverSelection(context, x, y) || (tool.mode === 'select' && itemAt(context, x, y));
  return movable ? { mode: 'move' } : tool;
}

stage.addEventListener('pointerdown', e => {
  if (gesture) return;
  if (e.button === 1 || (e.button === 0 && e.altKey)) {
    gestureLook = { mode: 'pan' };
    gesture = new PanGesture(context, e.clientX, e.clientY);
  } else if (e.button === 0 && !e.ctrlKey) {
    const movesSelection = isOverSelection(context, e.clientX, e.clientY);
    if (tool.mode !== 'select' && !movesSelection) selection.set([]);
    gestureLook = lookAt(e.clientX, e.clientY);
    const corner = tool.mode === 'select' && cornerAt(context, e.clientX, e.clientY);
    gesture = corner ? new (corner.turns ? TurnGesture : ResizeGesture)(context, corner, e.clientX, e.clientY)
      : tool.mode === 'select' ? new SelectGesture(context, e.shiftKey, e.clientX, e.clientY)
      : movesSelection ? new SelectGesture(context, false, e.clientX, e.clientY)
      : tool.mode === 'pen' ? new PenGesture(context, tool.color, e.clientX, e.clientY)
      : new EraserGesture(context, e.clientX, e.clientY);
  } else {
    return;
  }
  e.preventDefault();
  gesturePointer = e.pointerId;
  stage.setPointerCapture(e.pointerId);
  document.body.classList.add('busy');
  pointer.refresh();
});

stage.addEventListener('pointermove', e => {
  if (!gesture || e.pointerId !== gesturePointer) return;
  // A frame's worth of moves arrives as one event; the ones in between keep fast curves round.
  const moves = e.getCoalescedEvents?.() ?? [];
  for (const { clientX, clientY } of moves.length ? moves : [e]) gesture.move(clientX, clientY, e.shiftKey);
});

stage.addEventListener('pointerup', e => {
  if (!gesture || e.pointerId !== gesturePointer) return;
  gesture.move(e.clientX, e.clientY, e.shiftKey);
  endGesture('finish');
});
stage.addEventListener('pointercancel', e => {
  if (gesture && e.pointerId === gesturePointer) endGesture('cancel');
});

function endGesture(how) {
  const ended = gesture;
  gesture = null;
  document.body.classList.remove('busy');
  ended[how]();
  // With the pen or the eraser, a selection lasts for one move; panning leaves it.
  if (how === 'finish' && tool.mode !== 'select' && !(ended instanceof PanGesture)) selection.set([]);
  pointer.refresh();
  const callbacks = idleCallbacks;
  idleCallbacks = [];
  callbacks.forEach(callback => callback());
}

// ── Selection menu ─────────────────────────────────────────────

const menu = new Menu();

// Only on the selection: a pen tablet's side button is a right click, easily pressed by accident
// while drawing.
document.addEventListener('contextmenu', e => {
  e.preventDefault();
  if (gesture || tool.mode !== 'select' || !stage.contains(e.target)) return;
  if (isOverSelection(context, e.clientX, e.clientY)) menu.open(e.clientX, e.clientY, selectionMenu());
});

function selectionMenu() {
  const items = selection.stackedIn(drawing);
  const { pictures } = drawing;
  const hasPictures = pictures.some(picture => selection.items.has(picture));
  // An entry that would change nothing is dimmed.
  const change = (label, changes) => ({ label, action: changes.length ? () => drawing.change(changes) : null });
  return [
    [
      { label: 'Cut', keys: '⌘X', action: () => document.execCommand('cut') },
      { label: 'Copy', keys: '⌘C', action: () => document.execCommand('copy') },
      { label: 'Delete', keys: '⌫', action: () => drawing.remove(items) },
    ],
    [change('Rotate Left 90°', turn(items, -90)), change('Rotate Right 90°', turn(items, 90))],
    [change('Reset Size', resetSize(items)), change('Reset Rotation', resetTurn(items))],
    hasPictures ? [
      change('Bring to Front', restack(pictures, selection.items, 'front')),
      change('Bring Forward', restack(pictures, selection.items, 'forward')),
      change('Send Backward', restack(pictures, selection.items, 'backward')),
      change('Send to Back', restack(pictures, selection.items, 'back')),
    ] : [],
  ];
}

// ── Scrolling and pinching ─────────────────────────────────────

const pixelsPerLine = 16;

addEventListener('wheel', e => {
  e.preventDefault();
  const unit = e.deltaMode === WheelEvent.DOM_DELTA_LINE ? pixelsPerLine : 1;
  if (e.metaKey || e.ctrlKey) view.zoomBy(Math.exp(-e.deltaY * unit * 0.005), e.clientX, e.clientY);
  else view.panBy(-e.deltaX * unit, -e.deltaY * unit);
}, { passive: false });

// WebKit reports a trackpad pinch as gesture events, with the scale since the pinch began.
let pinchScale = 1;
addEventListener('gesturestart', e => {
  e.preventDefault();
  pinchScale = 1;
});
addEventListener('gesturechange', e => {
  e.preventDefault();
  view.zoomBy(e.scale / pinchScale, e.clientX, e.clientY);
  pinchScale = e.scale;
});
addEventListener('gestureend', e => e.preventDefault());

// ── Keyboard ───────────────────────────────────────────────────

/** Whether the event is the key for `letter`, also on a layout that types no Latin letters. */
function isLetter(e, letter) {
  return e.key.toLowerCase() === letter || (e.key > '\x7f' && e.code === `Key${letter.toUpperCase()}`);
}

/** The zoom action of a key, which works with and without ⌘. */
function zoomShortcut(e) {
  // Plus is typed with Shift on many layouts, so its key counts without it too.
  if (e.key === '+' || e.key === '=') return () => zoomAtCenter(1.25);
  if (e.key === '-') return () => zoomAtCenter(1 / 1.25);
  if (!e.shiftKey && (e.code === 'Digit0' || e.code === 'Numpad0')) return showWholeDrawing;
}

/** The action a key press stands for, or undefined to leave it to Deepscape. */
function shortcut(e) {
  if (e.altKey) return;
  if ((e.metaKey || e.ctrlKey) && !e.shiftKey && isLetter(e, 'a')) return selectAll;
  if (e.ctrlKey) return;
  const zoom = zoomShortcut(e);
  if (zoom) return zoom;
  if (e.metaKey) {
    if (isLetter(e, 'z')) return () => e.shiftKey ? drawing.redo() : drawing.undo();
    if (isLetter(e, 's')) return () => { if (!e.repeat) fileDialogs.save(e.shiftKey); };
    if (e.shiftKey) return;
    if (isLetter(e, 'o')) return () => { if (!e.repeat) fileDialogs.open(); };
    return;
  }
  if (e.code === 'Space') return () => { if (!e.repeat) toggleEraser(); };
  if (e.shiftKey) return;
  if (selection.items.size) {
    if (e.key === 'Backspace' || e.key === 'Delete') return () => drawing.remove([...selection.items]);
    if (e.key === 'Escape') return () => selection.set([]);
  }
  if (isLetter(e, 'v')) return () => setMode('select');
  if (isLetter(e, 'p')) return () => { if (!e.repeat) switchPaper(); };
  if (isLetter(e, 'g')) return () => { if (!e.repeat) cycleGrid(); };
  // The physical key, since some layouts type digits only with Shift.
  const digit = Number(/^(?:Digit|Numpad)([1-9])$/.exec(e.code)?.[1]);
  if (palette[digit - 1]) return () => pickColor(digit - 1);
}

// On the document: `Pointer` listens on the window, to see which keys were handled here.
document.addEventListener('keydown', e => {
  if (gesture) {
    // Mid-gesture, Esc drops it, and the app's other keys wait for it to end.
    if (e.key === 'Escape') endGesture('cancel');
    else if (!shortcut(e)) return;
    e.preventDefault();
    return;
  }
  const action = shortcut(e);
  if (!action) return;
  e.preventDefault();
  action();
});

// ── Clipboard ──────────────────────────────────────────────────

// ⌘C, ⌘X and ⌘V reach the page as these events.
for (const type of ['copy', 'cut']) {
  document.addEventListener(type, e => {
    if (gesture || !selection.items.size) return;
    e.preventDefault();
    const items = selection.stackedIn(drawing);
    copyItems(items, e.clipboardData);
    if (type === 'cut') drawing.remove(items);
  });
  // With no text selected, WebKit runs the menu's `execCommand` only if this is prevented.
  document.addEventListener(`before${type}`, e => {
    if (selection.items.size) e.preventDefault();
  });
}

document.addEventListener('paste', async e => {
  const makeItems = readClipboard(e.clipboardData);
  if (!makeItems) return;
  e.preventDefault();
  const width = stage.clientWidth, height = stage.clientHeight;
  const place = {
    center: view.toCanvas(...(pointer.position ?? [width / 2, height / 2])),
    zoom: view.zoom,
    room: { width: width * 0.9, height: height * 0.9 },
  };
  try {
    const items = await makeItems(place);
    if (!items.length) return;
    await whenIdle();
    drawing.add(items);
    // With the pen, the first stroke on a pasted picture would move it.
    setMode('select');
    selection.set(items);
  } catch (error) {
    alert(`That couldn’t be pasted. ${error.message}`);
  }
});

// ── Page ───────────────────────────────────────────────────────

new ResizeObserver(() => {
  if (fitWhenSized) showWholeDrawing();
  renderer.refresh();
}).observe(stage);
onSchemeChange(showTools);

// Moving to a display of another resolution leaves the page's size alone.
(function watchResolution() {
  matchMedia(`(resolution: ${devicePixelRatio}dppx)`).addEventListener('change', () => {
    renderer.refresh();
    watchResolution();
  }, { once: true });
})();

showTools();
sync.load().catch(error => {
  alert(`This tab’s drawing couldn’t be loaded, so what you draw here is kept only if you save it. ${error.message}`);
});
