// The characters and their speech: an agent in any pose, the building's cat,
// speech and thought bubbles with their icons. These only draw what they're
// told; agent.js and cat.js decide the poses.
import { mix } from './pixel.js';

// --- Agents --------------------------------------------------------------
//
// A blocky critter in the spirit of Claude's mascot: a wide body, two tall
// eyes, stubby arms and four little legs. (x, y) is the middle of its feet.

export const BODY_W = 14;
export const BODY_H = 8;
export const LEG_H = 3;

const EYE = '#2a1b16';
// The border around the whole figure (see drawAgent).
const OUTLINE = '#100a08';

// The colors a tenant is drawn in, from its base color.
export function agentLook(base, accessory) {
  return {
    body: base,
    light: mix(base, '#ffffff', 0.28),
    dark: mix(base, '#000000', 0.25),
    accessory,
  };
}

// pose:
//   dy       body offset (negative is up), for jumps and bobbing
//   legs     'stand', 'walkA', 'walkB', 'spread', 'dangle', 'none' (seated), or
//            'kickA'/'kickB' (seated, swinging them to push the chair)
//   armL/R   'down', 'side', 'up', 'forward', 'chin' or 'hold'
//   armDy    {l, r} extra lift for typing and waving
//   eyes     'open', 'closed', 'happy', 'x', 'wide', 'up', 'down'
//   look     -1, 0 or 1: where the eyes point
//   squash   1 to breathe or land: a row shorter
//   shake    sideways offset, for panic
//   hat      overrides the tenant's accessory ('nightcap', 'party', 'band', null)
//   headphones  worn over whatever is on its head (see Tenant.phones)
//   hold     an item in the right hand ('mug', 'book', 'can', 'dumbbell', 'trophy', 'sign', 'phone')
//   back     seen from behind: no face
export function drawAgent(p, x, y, pose, look) {
  // A near-black border around the whole figure keeps it clear of the room.
  p.outlined(OUTLINE, () => drawFront(p, x, y, pose, look));
}

// The top row of the body of an agent posed `pose` at y: (x, y) is the feet,
// except seated, where it's the seat.
export function bodyTop(y, pose) {
  const standing = pose.legs !== 'none' && pose.legs !== 'kickA' && pose.legs !== 'kickB';
  return y - (standing ? LEG_H : 0) + (pose.dy || 0) - BODY_H + (pose.squash || 0);
}

function drawFront(p, x, y, pose, look) {
  const legsShown = pose.legs !== 'none';
  const squash = pose.squash || 0;
  const bx = x - BODY_W / 2 + (pose.shake || 0);
  const top = bodyTop(y, pose);
  const bottom = top + BODY_H - squash;
  const bh = BODY_H - squash;

  if (legsShown) drawLegs(p, bx, bottom, pose.legs, look);

  // The arms go first, so the body covers where they join it.
  const armDy = pose.armDy || {};
  drawArm(p, bx - 2, top, pose.armL || 'side', armDy.l || 0, -1, look);
  drawArm(p, bx + BODY_W, top, pose.armR || 'side', armDy.r || 0, 1, look);

  p.rect(bx, top, BODY_W, bh, look.body);
  p.rect(bx, top, BODY_W, 1, look.light);
  p.rect(bx, top + bh - 1, BODY_W, 1, look.dark);
  p.rect(bx, top + 1, 1, bh - 2, look.light);

  if (!pose.back) drawEyes(p, bx, top, pose.eyes || 'open', pose.look || 0);

  const hat = pose.hat !== undefined ? pose.hat : look.accessory;
  if (hat && !(pose.back && hat === 'glasses')) drawHat(p, bx, top, hat, pose.look || 0, look);
  if (pose.headphones && hat !== 'headphones') drawHat(p, bx, top, 'headphones', pose.look || 0, look);
  if (pose.hold) drawHeld(p, bx + BODY_W + 1, top, pose.hold, pose.armR, armDy.r || 0);
}

function drawLegs(p, bx, bottom, legs, look) {
  const xs = [1, 4, 9, 12];
  xs.forEach((lx, i) => {
    let h = LEG_H, dx = 0;
    if (legs === 'walkA' && i % 2 === 0) h -= 1;
    if (legs === 'walkB' && i % 2 === 1) h -= 1;
    if (legs === 'spread') dx = i < 2 ? -2 + i : 1 + (i - 2);
    if (legs === 'dangle') h = 2;
    // Seated legs swing out in pairs, front and back.
    if (legs === 'kickA') { h = 2; dx = i % 2 ? 1 : -1; }
    if (legs === 'kickB') { h = 2; dx = i % 2 ? -1 : 1; }
    p.rect(bx + lx + dx, bottom, 1, h, look.dark);
  });
}

function drawArm(p, ax, top, kind, lift, side, look) {
  const c = look.body;
  switch (kind) {
    case 'up':
      p.rect(ax, top - 3 - lift, 2, 5, c);
      p.rect(ax, top - 3 - lift, 2, 1, look.light);
      break;
    case 'forward':
      // Reaching out in front, as onto a keyboard.
      p.rect(side > 0 ? ax : ax - 1, top + 4 - lift, 3, 2, c);
      break;
    case 'chin':
      p.rect(side > 0 ? ax - 1 : ax + 1, top + 2 - lift, 2, 3, c);
      break;
    case 'hold':
      p.rect(ax, top + 3 - lift, 2, 2, c);
      break;
    case 'down':
      p.rect(ax, top + 5 - lift, 2, 2, c);
      break;
    default: // 'side'
      p.rect(ax, top + 4 - lift, 2, 2, c);
  }
}

function drawEyes(p, bx, top, eyes, look) {
  for (const ex of [bx + 3 + look, bx + BODY_W - 4 + look]) drawEye(p, ex, top + 2, eyes);
}

function drawEye(p, ex, ey, eyes) {
  switch (eyes) {
    case 'closed':
      p.rect(ex - 1, ey + 1, 2, 1, EYE);
      break;
    case 'happy':
      p.px(ex - 1, ey + 1, EYE); p.px(ex, ey, EYE); p.px(ex + 1, ey + 1, EYE);
      break;
    case 'x':
      p.px(ex - 1, ey - 1, EYE); p.px(ex + 1, ey - 1, EYE); p.px(ex, ey, EYE);
      p.px(ex - 1, ey + 1, EYE); p.px(ex + 1, ey + 1, EYE);
      break;
    case 'wide':
      p.rect(ex - 1, ey - 1, 2, 3, EYE);
      p.px(ex - 1, ey - 1, '#ffffff');
      break;
    case 'up':
      p.rect(ex, ey - 1, 1, 2, EYE);
      break;
    case 'down':
      p.rect(ex, ey + 1, 1, 2, EYE);
      break;
    default:
      p.rect(ex, ey, 1, 2, EYE);
  }
}

function drawHat(p, bx, top, hat, look, colors) {
  const w = BODY_W;
  const mid = bx + Math.floor(w / 2);
  switch (hat) {
    case 'headphones':
      // A silver band arching clear over the head, down to a big pale ear
      // cup on either side, out past the body so it reads against any color.
      p.rect(bx + 2, top - 3, w - 4, 1, PHONES.band);
      p.px(bx + 1, top - 2, PHONES.band); p.px(bx + w - 2, top - 2, PHONES.band);
      p.px(bx, top - 1, PHONES.band); p.px(bx + w - 1, top - 1, PHONES.band);
      for (const cx of [bx - 2, bx + w]) {
        p.rect(cx, top, 2, 4, PHONES.cup);
        p.rect(cx + (cx < bx ? 0 : 1), top + 1, 1, 2, PHONES.pad);
      }
      break;
    case 'cap':
      p.rect(bx + 2, top - 2, w - 4, 2, '#3a7bd5');
      p.rect(look >= 0 ? bx + w - 3 : bx - 1, top - 1, 4, 1, '#2c5fa8');
      p.px(mid, top - 3, '#2c5fa8');
      break;
    case 'beanie':
      p.rect(bx + 1, top - 3, w - 2, 3, '#4caf7a');
      p.rect(bx + 1, top - 1, w - 2, 1, '#3a8a5f');
      p.rect(mid - 1, top - 5, 2, 2, '#f3efe2');
      break;
    case 'bow':
      p.rect(bx + w - 5, top - 2, 2, 2, '#ff6fa8');
      p.rect(bx + w - 2, top - 2, 2, 2, '#ff6fa8');
      p.px(bx + w - 3, top - 1, '#d94a87');
      break;
    case 'glasses':
      for (const ex of [bx + 3 + look, bx + w - 4 + look]) {
        p.rect(ex - 1, top + 1, 3, 1, '#2a2a2a');
        p.rect(ex - 1, top + 4, 3, 1, '#2a2a2a');
      }
      p.rect(bx + 5 + look, top + 2, w - 10, 1, '#2a2a2a');
      break;
    case 'sprout':
      p.rect(mid, top - 3, 1, 3, '#3f9a4a');
      p.rect(mid - 2, top - 4, 2, 1, '#5cc46a');
      p.rect(mid + 1, top - 5, 2, 1, '#5cc46a');
      break;
    case 'crown':
      p.rect(bx + 3, top - 2, w - 6, 2, '#f5c542');
      p.px(bx + 3, top - 3, '#f5c542'); p.px(mid - 1, top - 4, '#f5c542');
      p.px(mid, top - 3, '#f5c542'); p.px(bx + w - 4, top - 3, '#f5c542');
      p.px(mid - 1, top - 2, '#e0475a');
      break;
    case 'nightcap':
      p.rect(bx + 1, top - 2, w - 3, 2, '#5b6ee1');
      p.rect(bx + 6, top - 4, 6, 2, '#5b6ee1');
      p.rect(bx + 11, top - 5, 3, 1, '#5b6ee1');
      p.rect(bx + 14, top - 5, 2, 2, '#f3efe2');
      p.rect(bx + 1, top - 1, w - 3, 1, '#f3efe2');
      break;
    case 'party':
      p.rect(mid - 2, top - 2, 4, 2, '#ff5c8a');
      p.rect(mid - 1, top - 4, 2, 2, '#ffd166');
      p.px(mid - 1, top - 5, '#5ad1ff');
      break;
    case 'band':
      p.rect(bx, top + 1, w, 1, '#ff4f4f');
      p.px(bx - 1, top + 2, '#ff4f4f');
      break;
  }
}

const PHONES = { band: '#c8ceda', cup: '#f4f4f8', pad: '#e04f5f' };

// Headphones set down (or on their way to or from a head), seen small: the
// band over the two cups, (x, y) their top-left, 5×3.
export function drawHeadphones(p, x, y) {
  p.rect(x + 1, y, 3, 1, PHONES.band);
  p.rect(x, y + 1, 1, 2, PHONES.cup); p.rect(x + 4, y + 1, 1, 2, PHONES.cup);
  p.px(x, y + 2, PHONES.pad); p.px(x + 4, y + 2, PHONES.pad);
}

// An item held up by the right arm.
function drawHeld(p, hx, top, item, arm, lift) {
  const y = (arm === 'up' ? top - 5 : top + 2) - lift;
  switch (item) {
    case 'mug':
      p.rect(hx, y, 3, 3, '#f1ece2');
      p.px(hx + 3, y + 1, '#f1ece2');
      p.px(hx + 1, y, '#5b3a29');
      break;
    case 'book':
      p.rect(hx - 1, y, 4, 5, '#c0392b');
      p.rect(hx, y + 1, 2, 3, '#f6f1e3');
      break;
    case 'can':
      p.rect(hx, y + 1, 4, 3, '#4f9bd9');
      p.rect(hx + 4, y, 2, 1, '#4f9bd9');
      break;
    case 'dumbbell':
      p.rect(hx - 1, y, 4, 1, '#7a7f8a');
      p.rect(hx - 2, y - 1, 1, 3, '#3a3d45');
      p.rect(hx + 3, y - 1, 1, 3, '#3a3d45');
      break;
    case 'trophy':
      p.rect(hx, y - 1, 4, 3, '#f5c542');
      p.rect(hx + 1, y + 2, 2, 1, '#d4a52a');
      p.rect(hx, y + 3, 4, 1, '#8a6a2a');
      break;
    case 'phone':
      // Seen edge-on, its screen turned to the agent and lit (the glow it
      // casts is room.js's).
      p.rect(hx, y - 1, 2, 5, '#24262e');
      p.emissive(() => p.rect(hx, y, 1, 3, '#bcd8ff'));
      break;
    case 'sign':
      p.rect(hx + 1, y - 2, 1, 8, '#8b5a36');
      p.rect(hx - 3, y - 8, 9, 7, '#f6f1e3');
      p.rect(hx - 3, y - 8, 9, 1, '#d8d0bc');
      p.text('?', hx - 1, y - 7, '#3a6fd8');
      break;
  }
}

// A cat toy: a stick held at (hx, hy) with a feather on a string, dangled
// over `cat` (where it stands) for it to bat at.
export function drawWand(p, hx, hy, cat, t) {
  const tipX = cat.x - 1, tipY = Math.min(hy - 4, cat.y - 13);
  line(p, hx, hy, tipX, tipY, '#8b5a36');
  const fx = cat.x + Math.round(Math.sin(t * 2.3) * 2), fy = cat.y - 10 + Math.round(Math.sin(t * 3.7));
  line(p, tipX, tipY, fx, fy - 1, '#e8e2d4');
  p.rect(fx - 1, fy, 2, 2, '#ff6fa8'); p.px(fx + 1, fy + 1, '#5ad1ff'); p.px(fx, fy + 2, '#ff6fa8');
}

// A one-pixel line from (x0, y0) to (x1, y1).
function line(p, x0, y0, x1, y1, c) {
  const n = Math.max(Math.abs(x1 - x0), Math.abs(y1 - y0), 1);
  for (let i = 0; i <= n; i++) p.px(Math.round(x0 + ((x1 - x0) * i) / n), Math.round(y0 + ((y1 - y0) * i) / n), c);
}

// --- The cat -------------------------------------------------------------

const CAT = {
  sit: ['e...e...', 'ee.ee...', 'cpcpc..t', 'ccccc..t', '.cccccct', '.c.c.c..'],
  walkA: ['........', 'e...e...', 'ee.ee..t', 'cpcpcc.t', 'ccccccct', 'c..c..c.'],
  walkB: ['........', 'e...e...', 'ee.ee...', 'cpcpcc.t', 'cccccctt', '.c..c..c'],
  sleep: ['........', '........', '..cccc..', '.cccccc.', 'eccccctt', 'ccccccc.'],
  // Playing: low and ready to pounce, tail up; then a paw raised to bat.
  crouch: ['........', '........', 'e...e..t', 'ee.ee.t.', 'cpcpccc.', 'cccccccc'],
  bat: ['.e...e...', 'cee.ee...', '.cpcpc..t', '.ccccc..t', '..cccccct', '....c.c..'],
};

export function drawCat(p, x, y, frame, facing, colors, blink) {
  const rows = CAT[frame] || CAT.sit;
  const palette = { c: colors.fur, e: colors.ear, t: colors.fur, p: blink ? colors.fur : '#1c1c1c' };
  // The art faces left.
  p.sprite(rows, x - 4, y - rows.length, palette, facing > 0);
}

// --- Bubbles -------------------------------------------------------------

// 5×5 icons, '1' in the icon's color.
const ICONS = {
  question: ['01110', '00010', '00100', '00000', '00100'],
  bang: ['00100', '00100', '00100', '00000', '00100'],
  check: ['00000', '00001', '10010', '01100', '00000'],
  heart: ['01010', '11111', '11111', '01110', '00100'],
  bulb: ['01110', '11111', '01110', '01110', '00100'],
  key: ['01100', '10011', '01101', '00000', '00000'],
  sad: ['00000', '01010', '00000', '01110', '10001'],
};

const ICON_COLORS = {
  question: '#3a6fd8', bang: '#e08a1e', check: '#2f9e48', heart: '#e0475a',
  bulb: '#f2b21b', key: '#c08a1a', sad: '#5b6ee1',
};

function drawIcon(p, icon, x, y) {
  const rows = ICONS[icon];
  if (!rows) return;
  p.sprite(rows, x, y, { 1: ICON_COLORS[icon] });
}

// A speech bubble whose tail points down at (x, y). `content` is an icon
// name, '...' (animated by `t`), or '#@!' for cursing. `thought` draws a
// thought bubble with trailing circles instead of a tail, `bob` bobs it,
// and `edge` colors its border.
export function drawBubble(p, x, y, content, t, opts = {}) {
  const w = content === '#@!' ? 15 : 9, h = 9;
  const bx = Math.round(x - 2), by = Math.round(y - h - 3 + (opts.bob ? Math.round(Math.sin(t * 5)) : 0));
  const edge = opts.edge || '#2a2433';
  p.emissive(() => {
    p.rect(bx + 1, by, w - 2, h, edge);
    p.rect(bx, by + 1, w, h - 2, edge);
    p.rect(bx + 1, by + 1, w - 2, h - 2, '#fbf7ee');
    if (opts.thought) {
      p.rect(x - 1, by + h + 1, 2, 2, edge); p.px(x, by + h + 1, '#fbf7ee');
      p.px(x - 2, by + h + 4, edge);
    } else {
      const tx = bx + 2;
      p.rect(tx, by + h - 1, 3, 1, '#fbf7ee');
      p.rect(tx, by + h, 2, 1, edge);
      p.px(tx, by + h + 1, edge);
      p.px(tx + 2, by + h - 1, edge);
    }
    if (content === '...') {
      const n = Math.floor(t * 3) % 4;
      for (let i = 0; i < 3; i++) p.px(bx + 2 + i * 2, by + 4, i < n ? '#2a2433' : '#d8d2c4');
    } else if (content === '#@!') {
      const colors = ['#d83a3a', '#7a4fd8', '#e08a1e'];
      ['#', '@', '!'].forEach((ch, i) => p.text(ch, bx + 2 + i * 4, by + 2, colors[(i + Math.floor(t * 4)) % 3]));
    } else {
      drawIcon(p, content, bx + 2, by + 2);
    }
  });
}
