// A tenant: one floor's agent and what it gets up to.
//
// The program status sets the tenant's mood — working, blocked on the user,
// done, failed, idle — and the tenant acts it out as a string of activities,
// each picked at random from those that suit the mood (and the hour), so no
// two minutes in the tower look quite alike. An activity walks to its spot in
// the room, plays for a while, then hands over to the next.
import { rng, hash, weighted, chance, rand } from './pixel.js';
import { drawAgent, drawBubble, drawWand, drawHeadphones, bodyTop, agentLook, BODY_W, LEG_H } from './sprites.js';
import { Particles } from './particles.js';
import { FLOOR_Y } from './layout.js';
import { furnish } from './personality.js';

// Where things are in a room (see room.js), as the x an agent stands at.
// The desk's seat and the plant's spot depend on how the room is arranged
// (`DESKS`, `PLANT_SPOTS`).
export const SPOTS = { door: 8, bed: 29, bedEdge: 40, center: 58, mat: 58, window: 58, deskStand: 68, bin: 50 };
export const BED_Y = 31;   // the mattress

// The ways a room's desk can be arranged, each seen from the viewer:
//   front  the agent sits behind the desk, facing us over a laptop; we see
//          the desk from behind, its drawers on our left
//   back   the agent sits with its back to us, the monitor beyond it; we see
//          the desk's front, its drawers on our right
// Either way, the agent sits at the desk's open end, beside its drawers.
// The chair rolls between `parked` (as far back as it goes) and `in` (pulled
// up to the desk), and its seat between seatY[0] and seatY[1] (further back
// is higher up). It stays wherever the agent leaves it.
// `kb` is the keyboard, `screen` where smoke rises from a failing screen,
// `cat` where the cat sits on the desk while nobody's at it, `phones` where
// the headphones are kept (the top-left of drawHeadphones): beside the
// laptop, or hung on the monitor's corner.
export const DESKS = {
  front: { parked: 68, in: 99, seatY: [28, 27], kb: { x: 95, y: 22 }, screen: { x: 99, y: 21 }, cat: { x: 91, y: 26, behind: false }, phones: { x: 105, y: 23 } },
  back: { parked: 68, in: 88, seatY: [28, 30], kb: { x: 84, y: 25 }, screen: { x: 88, y: 13 }, cat: { x: 102, y: 26, behind: true }, phones: { x: 93, y: 12 }, back: true },
};
const LAYOUTS = Object.keys(DESKS);

// Where the plant stands: on the floor in the room's right corner, or — when
// something else stands there — on the windowsill. `stand` is where the
// agent waters it from, `dropY` where the water falls from, and `high`
// whether the agent reaches up to it.
export const PLANT_SPOTS = {
  floor: { x: 111, base: 37, stand: 102, dropY: 25, high: false },
  sill: { x: 63, base: 20, stand: 52, dropY: 18, high: true },
};

const WALK_SPEED = 20;

// What each activity needs: where it happens, which way the agent faces
// there (0 is toward the viewer), whether it sits, and how long it lasts.
const ACTS = {
  enter: { dur: [0.7, 0.9] },
  leave: { spot: 'door', face: 0, dur: [1.4, 1.4] },
  type: { spot: 'desk', face: 1, seat: true, dur: [4, 12] },
  think: { spot: 'desk', face: 1, seat: true, dur: [3, 7] },
  sip: { spot: 'desk', face: 1, seat: true, dur: [2.6, 3.4] },
  duck: { spot: 'desk', face: 1, seat: true, dur: [3, 4.5] },
  stretch: { spot: 'deskStand', face: 0, dur: [2, 2.6] },
  pace: { spot: 'mat', face: 1, dur: [5, 9] },
  ask: { spot: 'center', face: 0, dur: [Infinity, Infinity] },
  celebrate: { spot: 'center', face: 0, dur: [4.5, 5.5] },
  trophy: { spot: 'door', face: 0, dur: [1.8, 1.8] },
  panic: { spot: 'deskStand', face: 0, dur: [4, 5] },
  slump: { spot: 'desk', face: 1, seat: true, dur: [6, 14] },
  crumple: { spot: 'deskStand', face: -1, dur: [1.6, 1.6] },
  sleep: { spot: 'bed', face: 0, dur: [35, 110] },
  read: { spot: 'bedEdge', face: 1, dur: [12, 30] },
  tv: { spot: 'bedEdge', face: 0, dur: [20, 45] },
  phone: { face: 0, dur: [8, 20] },
  sit: { spot: 'bedEdge', face: 0, dur: [6, 14] },
  lift: { spot: 'mat', face: 0, dur: [8, 15] },
  jacks: { spot: 'mat', face: 0, dur: [6, 10] },
  yoga: { spot: 'mat', face: 0, dur: [7, 11] },
  water: { spot: 'plant', face: 1, dur: [3.6, 4.4] },
  gaze: { spot: 'window', face: 0, dur: [6, 12] },
  game: { spot: 'desk', face: 1, seat: true, dur: [12, 25] },
  dance: { spot: 'center', face: 0, dur: [6, 10] },
  pet: { face: 1, dur: [4, 6] },
  phonesOn: { spot: 'desk', face: 1, seat: true, dur: [1.3, 1.3] },
  phonesOff: { face: 0, dur: [1.2, 1.2] },
  play: { face: 1, dur: [6, 11] },
  wander: { face: 0, dur: [1, 3] },
};

const SEATED = new Set(['type', 'think', 'sip', 'duck', 'slump', 'game', 'phonesOn']);

// Headphones go on for desk work (see Tenant.phones) and stay on through the
// rest of the work: pacing, stretching.
const DESK_WORK = new Set(['type', 'think', 'sip', 'duck']);
const WORK = new Set([...DESK_WORK, 'stretch', 'pace']);

// Pastimes spent sitting on the edge of the bed (and 'phone', when it's
// taken there — see start).
const ON_BED = new Set(['read', 'tv', 'sit']);

// How far left of the cat the agent stands to reach it: a hand for petting,
// a wand's length for playing.
const CAT_REACH = { pet: 9, play: 14 };

// How long an agent idles before it starts dozing off (see pickLeisure).
const SLEEP_AFTER = 5 * 60 * 1000;

// The TV stands where the room's missing front wall would be, so we see only
// its light on the agent watching it. Each shot has a color and a look on the
// viewer's face; they cut every couple of seconds (see Tenant.tvShot).
const TV_SHOTS = [
  { color: '#7fb2ff', eyes: 'open' }, { color: '#9affc8', eyes: 'open' }, { color: '#d8a8ff', eyes: 'open' },
  { color: '#ffd27a', eyes: 'happy' }, { color: '#ff6a5a', eyes: 'wide' }, { color: '#f4f4ff', eyes: 'wide' },
];
const TV_SHOT_LEN = 2.2;

// Claude's own orange for Claude agents; anything else gets its own color.
const COLORS = ['#5aa9e6', '#7bc67e', '#b48cff', '#f2b134', '#e86f9a', '#4fc1b5', '#9aa5b1'];

function colorFor(data, r) {
  if (/claude/i.test(data.app || '')) return '#d97757';
  return COLORS[r.int(0, COLORS.length - 1)];
}

// How long a caption stays up after the program's last report.
const CAPTION_FOR = 5 * 60 * 1000;

// What an agent says when its program starts, finishes or fails without a
// message of its own (see Tenant.caption). Working with no message means
// it's just been asked to start.
const START_LINES = [
  'On it!', 'Let me take a look.', 'Rolling up my sleeves.', "Here we go.", 'Coffee first, then code.',
  "Let's do this!", 'Reading the code...', 'Hmm, interesting.', 'Leave it with me.', 'Starting now!',
];
const DONE_LINES = [
  "I'm done!", 'Check my work!', 'Me happy.', 'Ta-da!', 'All yours.', 'Nailed it.',
  'Done and dusted.', 'Your turn!', 'Shipped it. Probably.', 'Look what I made!',
];
const ERROR_LINES = [
  'Oops.', "That didn't go well.", 'Something broke.', 'Help?', 'Uh-oh.',
  'Red text everywhere.', 'Not my fault! (Maybe.)', 'It worked on my machine.',
];

export class Tenant {
  constructor(data, t, { arriving }) {
    this.key = data.key;
    this.data = data;
    const r = rng(hash(data.key));
    this.style = furnish(data.key, LAYOUTS);
    this.look = agentLook(colorFor(data, r), this.style.hat);
    this.desk = DESKS[this.style.desk];
    this.plantSpot = this.style.plantSpot && PLANT_SPOTS[this.style.plantSpot];
    this.roll = 0; // where the chair is: 0 pushed all the way back … 1 at the desk
    this.inChair = false;
    this.scoot = null; // the push under way, see scootToward
    this.scootRest = 0;
    this.rollOut = null; // how far back to push before getting up
    this.particles = new Particles();
    this.x = arriving ? SPOTS.door : this.chairX;
    this.facing = 1;
    this.walkTo = null;
    this.act = null;
    this.leaving = false;
    this.gone = false;
    this.mood = '';
    this.blinkAt = t + rand(1, 4);
    this.lampLevel = 0; // 0 off … 1 on
    this.plant = r.int(1, 4); // grows a stage each time it's watered
    this.code = [];
    this.codeAt = 0;
    this.carry = null; // the trophy on its way to the shelf
    this.toyAt = null; // the cat the wand is dangled over, while playing with it
    // Where the headphones are: on the 'desk' or the 'head' — or 'own' for a
    // tenant that always wears its own (its accessory), and keeps none on the desk.
    this.phones = this.style.hat === 'headphones' ? 'own' : 'desk';
    if (arriving) {
      this.mood = moodOf(data);
      this.start('enter', t);
    } else {
      this.react(t, { loaded: true });
    }
  }

  get state() { return this.data.state; }

  update(data) {
    this.data = data;
  }

  leave(t) {
    if (this.leaving) return;
    this.leaving = true;
    this.start('leave', t);
  }

  // --- Choosing what to do -------------------------------------------------

  start(name, t, opts = {}) {
    // Putting the headphones on, or taking them off, comes first, then what
    // was asked for (see next).
    if (this.phones === 'desk' && DESK_WORK.has(name)) {
      opts = { then: name, thenOpts: opts };
      name = 'phonesOn';
    } else if (this.phones === 'head' && !WORK.has(name) && name !== 'phonesOff') {
      // Taken off where the agent is: set down from the chair, or tossed
      // onto the desk from across the room.
      opts = { then: name, thenOpts: opts, seated: this.inChair };
      name = 'phonesOff';
    }
    const spec = ACTS[name];
    if (name !== 'trophy') this.carry = null;
    this.act = { name, spec, at: 0, dur: rand(spec.dur[0], spec.dur[1]), started: t, ...opts };
    let spot = opts.spot ?? this.spotX(spec.spot);
    if (name === 'wander') spot = rand(20, 100);
    if (name === 'phone') {
      this.act.onBed = chance(0.5);
      spot = this.act.onBed ? SPOTS.bedEdge : rand(52, 72);
    }
    if (name === 'sit') this.act.hum = chance(0.4);
    // An agent in its chair stays put for more desk work; anything else it
    // walks to once it has pushed back and got up (see tick).
    if (this.sitsFor(this.act) && this.inChair) spot = null;
    this.walkTo = spot === null || spot === undefined || Math.abs(spot - this.x) < 0.5 ? null : spot;
    if (name === 'think') this.act.eureka = chance(0.35);
  }

  // Where the agent stands for a spot named in `ACTS`, or null for none.
  spotX(name) {
    switch (name) {
      case undefined: return null;
      case 'desk': return this.chairX;
      case 'plant': return this.plantSpot.stand;
      default: return SPOTS[name];
    }
  }

  // Starts what the current mood calls for. A page that loads onto a state
  // reached a while ago skips the moment of finishing or failing — the
  // confetti is long swept up.
  react(t, { loaded = false } = {}) {
    const d = this.data;
    this.mood = moodOf(d);
    const stale = loaded && !((Date.now() - Date.parse(d.since)) / 1000 < 30);
    switch (d.state) {
      case 'working': this.start(this.pickWork(), t); break;
      case 'blocked': this.start('ask', t); break;
      case 'done': this.start(stale ? this.pickLeisure(t, null) : 'celebrate', t); break;
      case 'error': this.start(stale ? 'slump' : 'panic', t); break;
      default: this.start(this.pickLeisure(t, null), t);
    }
  }

  pickWork() {
    // A room lit by a desk lamp has no rubber duck to talk to (see room.js).
    const duck = this.style.light === 'desk' ? 0 : 3;
    return weighted([['type', 55], ['think', 24], ['sip', 8], ['stretch', 4], ['duck', duck], ['pace', 5]]);
  }

  // A pastime for an agent with nothing to do. Just done, it winds down
  // actively — sports, a game, a dance. Idle, it lounges — reads, watches
  // TV, scrolls its phone — and after SLEEP_AFTER of that it mostly sleeps,
  // the more so at night. Sleep is the one pastime that follows itself, so
  // an agent that has dozed off stays asleep.
  pickLeisure(t, env) {
    const hour = env ? env.light.hour : new Date().getHours();
    const night = hour >= 23 || hour < 7;
    const evening = hour >= 18 && !night;
    const cat = env && env.cat && env.cat.petable;
    let options;
    if (this.state === 'done') {
      options = [
        ['lift', 1.2], ['jacks', 1.1], ['yoga', 1], ['dance', 1], ['game', 1.3], ['wander', 0.5],
        ['water', !this.plantSpot ? 0 : this.plant < 6 ? 1 : 0.3],
      ];
      if (cat) options.push(['play', 2.5]);
    } else {
      const idleFor = Date.now() - Date.parse(this.data.since);
      const sleepy = idleFor < SLEEP_AFTER ? 0 : night ? 20 : 6;
      options = [
        ['sleep', sleepy], ['read', 1.6], ['tv', evening ? 2.6 : 1], ['phone', 1.3], ['sit', 0.8], ['gaze', 1.2],
      ];
      if (cat) options.push(['pet', 2]);
    }
    const last = this.act && this.act.name;
    return weighted(options.filter(([name]) => name !== last || name === 'sleep'));
  }

  next(t, env) {
    const name = this.act.name;
    if (name === 'phonesOn' || name === 'phonesOff') {
      this.phones = name === 'phonesOn' ? 'head' : 'desk';
      this.start(this.act.then, t, this.act.thenOpts);
      return;
    }
    if (name === 'leave') { this.gone = true; return; }
    if (name === 'celebrate') { this.carry = 'trophy'; this.start('trophy', t); return; }
    if (name === 'water') this.plant = Math.min(7, this.plant + 1);
    switch (this.state) {
      case 'working': this.start(this.pickWork(), t); break;
      case 'blocked': this.start('ask', t); break;
      case 'error': this.start(weighted([['slump', 6], ['crumple', 2], ['think', 2]]), t); break;
      default: {
        const pastime = this.pickLeisure(t, env);
        this.start(pastime, t, pastime in CAT_REACH ? { spot: env.cat.x - CAT_REACH[pastime] } : {});
      }
    }
  }

  // --- Each frame ----------------------------------------------------------

  // env: { t, light, cat (the building cat, when it's in this room) }
  tick(dt, env) {
    const t = env.t;
    this.particles.update(dt);
    if (this.gone) return;

    const d = this.data;
    if (!this.leaving && this.act.name !== 'enter' && moodOf(d) !== this.mood) this.react(t);

    const seat = this.sitsFor(this.act);
    if (this.inChair && !seat) {
      // Pushes back from the desk before getting up: mostly just a little,
      // now and then all the way.
      if (this.rollOut === null) this.rollOut = chance(0.25) ? 0 : Math.max(0, this.roll - rand(0.12, 0.35));
      if (this.scootToward(this.rollOut, dt, t)) {
        this.inChair = false;
        this.rollOut = null;
      }
    } else if (this.walkTo !== null) {
      const dir = Math.sign(this.walkTo - this.x);
      this.x += dir * WALK_SPEED * dt;
      this.facing = dir;
      if (Math.sign(this.walkTo - this.x) !== dir) {
        this.x = this.walkTo;
        this.walkTo = null;
      }
    } else if (seat && (!this.inChair || this.roll < 1)) {
      // Sits down, then scoots up to the desk.
      this.inChair = true;
      this.rollOut = null;
      this.scootToward(1, dt, t);
    } else {
      const act = this.act;
      this.facing = act.spec.face;
      act.at += dt;
      this.effects(dt, env);
      if (act.at >= act.dur) this.next(t, env);
    }

    if (t >= this.blinkAt) this.blinkAt = t + rand(2, 6);

    // The lamp is on after dark unless the tenant is asleep or gone, and
    // fades up or down rather than snapping. It's off for the TV, too, which
    // plays best in the dark.
    const want = env.light.day < 0.55 && !this.asleep && !this.watching && !this.leaving ? 1 : 0;
    this.lampLevel += (want - this.lampLevel) * Math.min(1, dt * 2.5);
  }

  // Moves the chair toward `target` the way a kid does from the seat: one
  // long push, or several short ones — a kick of the legs, a glide, a pause —
  // until it's there. True once it is.
  scootToward(target, dt, t) {
    if (!this.scoot && Math.abs(target - this.roll) < 0.001) return true;
    if (!this.scoot) {
      if (t < this.scootRest) return false;
      const gap = target - this.roll;
      const step = chance(0.3) ? Math.abs(gap) : Math.min(Math.abs(gap), rand(0.15, 0.35));
      this.scoot = { from: this.roll, to: this.roll + Math.sign(gap) * step, at: 0, dur: 0.25 + step * 0.5 };
      return false;
    }
    const s = this.scoot;
    s.at += dt;
    const f = Math.min(1, s.at / s.dur);
    this.rollTo(s.from + (s.to - s.from) * (1 - (1 - f) ** 2)); // a quick push, then a glide
    if (f >= 1) {
      this.scoot = null;
      this.scootRest = t + rand(0.12, 0.4);
    }
    return false;
  }

  rollTo(roll) {
    this.roll = roll;
    this.x = this.chairX;
  }

  // Legs kick while a push is starting.
  get kicking() {
    return this.scoot !== null && this.scoot.at < this.scoot.dur * 0.5;
  }

  // Where the chair is: pushed back, pulled up to the desk, or between.
  get chairX() {
    return this.desk.parked + (this.desk.in - this.desk.parked) * this.roll;
  }

  get seatY() {
    const [parked, atDesk] = this.desk.seatY;
    return parked + (atDesk - parked) * this.roll;
  }

  // Whether `act` is carried out sitting at the desk: desk work, and taking the
  // headphones off there.
  sitsFor(act) {
    return SEATED.has(act.name) || !!act.seated;
  }

  // How far the headphones are on their way between the desk and the head
  // (0…1), or null while they're at one or the other.
  get phonesFlight() {
    const act = this.act;
    if (this.walkTo !== null || (act.name !== 'phonesOn' && act.name !== 'phonesOff')) return null;
    const f = (act.at - 0.25) / 0.6;
    return f > 0 && f < 1 ? f : null;
  }

  // Where the headphones are in flight, for an agent at x whose body tops out
  // at `top`: they lift off the desk (or the head), arc over, and land.
  phonesAt(f, x, top) {
    const act = this.act;
    const desk = this.desk.phones, head = { x: Math.round(x) - 2, y: top - 6 };
    const [from, to] = act.name === 'phonesOn' ? [desk, head] : [head, desk];
    const e = f * f * (3 - 2 * f);
    const lift = 4 + Math.abs(to.x - from.x) / 5;
    return { x: Math.round(from.x + (to.x - from.x) * e), y: Math.round(from.y + (to.y - from.y) * e - Math.sin(Math.PI * f) * lift) };
  }

  // Whether the headphones are on the head this moment, or on the desk.
  get phonesWorn() {
    const act = this.act, here = this.walkTo === null;
    if (here && act.name === 'phonesOn') return act.at >= 0.85;
    if (here && act.name === 'phonesOff') return act.at < 0.25;
    return this.phones === 'head';
  }

  get asleep() {
    return this.act && this.act.name === 'sleep' && this.walkTo === null;
  }

  get watching() {
    return this.act && this.act.name === 'tv' && this.walkTo === null;
  }

  // Whether the agent sits on the edge of the bed.
  get onBed() {
    const act = this.act;
    return this.walkTo === null && (ON_BED.has(act.name) || (act.name === 'phone' && act.onBed));
  }

  // What's on the TV this moment (see TV_SHOTS); the cuts are seeded by when
  // the watching started, so a shot's color and the face it pulls agree.
  tvShot() {
    const i = Math.floor(this.act.at / TV_SHOT_LEN);
    return TV_SHOTS[hash(`${this.act.started}|${i}`) % TV_SHOTS.length];
  }

  // The light a screen in the agent's hands or across the room casts on it,
  // for room.js to draw: the TV's, in the color of its shot, or the phone's.
  get screenLight() {
    if (this.walkTo !== null || this.gone) return null;
    switch (this.act.name) {
      case 'tv': return { kind: 'tv', color: this.tvShot().color };
      case 'phone': return { kind: 'phone' };
    }
    return null;
  }

  // Whether the agent is in its chair, at the desk or scooting about.
  get seated() {
    return this.inChair;
  }

  // Particles and props an activity sets off as it plays.
  effects(dt, env) {
    const act = this.act, at = act.at, ps = this.particles;
    const every = s => Math.floor(at / s) !== Math.floor((at - dt) / s);
    switch (act.name) {
      case 'type':
        if (every(0.5) && chance(0.6) && !this.desk.back) ps.add('spark', this.desk.kb.x + rand(0, 8), this.desk.kb.y);
        if (every(rand(0.35, 0.9))) this.addCodeLine();
        break;
      case 'sip':
        if (every(0.3)) ps.add('steam', this.x + 10, 18);
        break;
      case 'celebrate':
        if (at < 3 && every(0.08)) ps.add('confetti', this.x + rand(-10, 10), 12);
        break;
      case 'panic':
        if (every(0.25)) ps.add('smoke', this.desk.screen.x + rand(-3, 3), this.desk.screen.y);
        if (every(0.6)) ps.add('sweat', this.x + 6, 22);
        break;
      case 'slump':
        if (every(1.3) && chance(0.5)) ps.add('smoke', this.desk.screen.x, this.desk.screen.y);
        break;
      case 'crumple':
        if (every(0.8)) ps.add('paper', this.x - 4, 24, { tx: SPOTS.bin - 3, ty: 33 });
        break;
      case 'sleep':
        if (every(1.7)) ps.add('z', this.x + 4, BED_Y - 10);
        break;
      case 'lift': case 'jacks':
        if (every(1.1) && at > 2) ps.add('sweat', this.x + rand(-6, 6), 25);
        break;
      case 'water':
        if (at > 0.6 && every(0.12)) ps.add('drop', this.x + 12, this.plantSpot.dropY);
        break;
      case 'dance':
        if (every(0.7)) ps.add('note', this.x + rand(-6, 6), 22);
        break;
      case 'pet': case 'play':
        // The cat may get up and go mid-way, which ends it.
        if (!env.cat || !env.cat.petable) { act.at = act.dur; this.toyAt = null; break; }
        if (act.name === 'pet') {
          if (every(0.8)) ps.add('heart', this.x + 9, 26);
        } else {
          env.cat.tease(env.t);
          this.toyAt = { x: env.cat.x, y: env.cat.y };
          if (every(2.4) && chance(0.4)) ps.add('heart', this.x + 4, 22);
        }
        break;
      case 'tv':
        // A kernel slips now and then on its way from the bowl.
        if (every(3) && chance(0.35)) ps.add('popcorn', this.x - 8, BED_Y - 5);
        break;
      case 'phone':
        if (every(2.5) && chance(0.3)) ps.add('heart', this.x + 9, this.headY() + 2);
        break;
      case 'sit':
        if (act.hum && every(1.1)) ps.add('note', this.x + rand(-4, 4), BED_Y - 10);
        break;
      case 'gaze':
        if (every(4) && chance(0.4)) ps.add('heart', this.x, 20);
        break;
    }
  }

  addCodeLine() {
    const colors = ['#7ee081', '#5ad1ff', '#ffd166', '#f4f1e8', '#ff8fb1'];
    const indent = Math.floor(rand(0, 3)) * 2;
    this.code.push({ indent, len: Math.floor(rand(2, 11 - indent)), color: colors[Math.floor(rand(0, colors.length))] });
    if (this.code.length > 4) this.code.shift();
  }

  // What the monitor shows (see room.js).
  get screen() {
    if (this.leaving || this.gone) return 'off';
    if (this.state === 'blocked') return 'ask';
    if (this.state === 'error') return 'error';
    const name = this.act && this.act.name;
    switch (name) {
      case 'type': case 'sip': case 'duck': case 'stretch': case 'pace': return 'code';
      case 'think': return 'spin';
      case 'celebrate': case 'trophy': return 'check';
      case 'game': return this.walkTo === null ? 'game' : 'saver';
      case 'sleep': return 'off';
    }
    return this.state === 'working' ? 'code' : 'saver';
  }

  // What the bubble at the top of the room says (see captions.js), or null:
  // what the program reports while working, and when it's done or failed —
  // in its own words, or else in one of the agent's, kept for as long as the
  // state lasts, up to CAPTION_FOR after the program's last report — a
  // program gone quiet would otherwise leave its last line up for good. A
  // make-believe tenant (demo.js) says nothing, leaving the bubbles to real
  // programs.
  get caption() {
    const d = this.data;
    if (d.demo) return null;
    if (Date.now() - Date.parse(d.updated) > CAPTION_FOR) return null;
    const lines = { working: START_LINES, done: DONE_LINES, error: ERROR_LINES }[d.state];
    if (!lines) return null;
    return d.message || lines[hash(`${this.key}|${d.since}`) % lines.length];
  }

  // What the room shows differently while the tenant is busy with it.
  get props() {
    const name = this.act && this.act.name, here = this.walkTo === null;
    return {
      mugHeld: name === 'sip' && here,
      dumbbellHeld: name === 'lift' && here,
      inBed: name === 'sleep' && here,
      curtains: name === 'sleep' && here,
      duckTalk: name === 'duck' && here,
      popcorn: name === 'tv' && here,
      phonesOnDesk: this.phones !== 'own' && !this.phonesWorn && this.phonesFlight === null,
      doorOpen: (name === 'enter') || (name === 'leave' && here) || (this.leaving && this.x < 16),
      trophies: (this.data.done || 0) - (this.carry ? 1 : 0),
    };
  }

  // --- Drawing -------------------------------------------------------------

  // The agent itself, in the room's coordinates and light.
  draw(p, t) {
    if (this.gone || (this.act.name === 'leave' && this.walkTo === null && this.act.at > 1.0)) return;
    const { x, y, pose } = this.pose(t);
    pose.headphones = this.phonesWorn;
    drawAgent(p, Math.round(x), Math.round(y), pose, { ...this.look, accessory: this.accessory });
    const top = bodyTop(Math.round(y), pose);
    // The wand is held in the hand that holds items (see drawHeld), and
    // dangles its feather over the cat's head.
    if (pose.wand) drawWand(p, Math.round(x) - BODY_W / 2 + BODY_W + 1, top + 3 - pose.armDy.r, pose.wand, t);
    const f = this.phonesFlight;
    if (f !== null) {
      const at = this.phonesAt(f, x, top);
      p.outlined('#100a08', () => drawHeadphones(p, at.x, at.y));
    }
  }

  // Bubbles and particles, above the furniture.
  drawOverlay(p, t) {
    this.particles.draw(p, t);
    if (this.gone) return;
    const bubble = this.bubble(t);
    if (bubble) {
      const top = this.headY();
      drawBubble(p, Math.round(this.x) + 3, top - 1, bubble.content, t, bubble);
    }
  }

  headY() {
    const name = this.act.name, here = this.walkTo === null;
    if (this.seated) return Math.round(this.seatY) - 8;
    if (here && name === 'sleep') return BED_Y - 6;
    if (this.onBed) return BED_Y - 8;
    return FLOOR_Y - 11;
  }

  bubble(t) {
    const act = this.act;
    if (!act || this.walkTo !== null && act.name !== 'ask') return null;
    switch (act.name) {
      case 'ask': {
        const kind = this.data.kind;
        const content = kind === 'auth' ? 'key' : kind === 'permission' ? 'bang' : 'question';
        // An amber edge marks a bubble that waits on the user.
        return { content, bob: true, edge: '#e08a1e' };
      }
      case 'think':
        return act.eureka && act.at > act.dur - 1.2 ? { content: 'bulb' } : { content: '...', thought: true };
      case 'pace':
        return { content: '...', thought: true };
      case 'celebrate':
        return { content: 'check', bob: true };
      case 'panic':
        return { content: '#@!' };
      case 'slump':
        return act.at < 2.5 ? { content: 'sad' } : null;
      case 'duck':
        return { content: '...' };
      case 'leave':
        return act.at > 0.2 ? { content: 'heart' } : null;
      case 'enter':
        return null;
    }
    if (this.state === 'done' && act.name !== 'sleep' && Math.sin(t * 0.5) > 0.92) return { content: 'check' };
    return null;
  }

  // Where the agent is and how it holds itself this frame.
  pose(t) {
    const act = this.act, at = act.at;
    const blink = t < this.blinkAt && t > this.blinkAt - 0.13;
    const eyes = e => (blink && (e === 'open' || e === 'up' || e === 'down') ? 'closed' : e);
    let x = this.x, y = FLOOR_Y;
    const look = this.facing;
    const pose = { legs: 'stand', armL: 'side', armR: 'side', eyes: eyes('open'), look };

    // In the chair but not settled at the desk: scooting in or out.
    if (this.inChair && !(this.sitsFor(act) && this.roll >= 1 && !this.scoot)) {
      const kick = this.kicking ? (Math.floor(t * 12) % 2 ? 'kickA' : 'kickB') : 'none';
      Object.assign(pose, { legs: kick, look: 0 });
      return this.atDesk({ x: this.chairX, y: this.seatY, pose });
    }

    if (this.walkTo !== null) {
      pose.legs = Math.floor(t * 8) % 2 ? 'walkA' : 'walkB';
      pose.dy = Math.floor(t * 8) % 2 ? -1 : 0;
      if (act.name === 'water') { pose.hold = 'can'; pose.armR = 'hold'; }
      if (this.carry === 'trophy') { pose.hold = 'trophy'; pose.armR = 'hold'; }
      return { x, y, pose };
    }

    const beat = (hz, phase = 0) => Math.sin(t * hz * 2 * Math.PI + phase);
    switch (act.name) {
      case 'type':
        y = this.seatY; pose.legs = 'none';
        pose.armR = 'forward'; pose.armL = 'forward';
        pose.armDy = { r: beat(5) > 0 ? 1 : 0, l: beat(5, 1.6) > 0 ? 1 : 0 };
        pose.look = 1;
        break;
      case 'think':
        y = this.seatY; pose.legs = 'none';
        pose.armR = 'chin'; pose.eyes = eyes('up'); pose.look = beat(0.25) > 0 ? 1 : 0;
        if (act.eureka && at > act.dur - 1.2) { pose.eyes = 'wide'; pose.armR = 'up'; pose.dy = -1; }
        break;
      case 'sip': {
        y = this.seatY; pose.legs = 'none';
        pose.armR = 'hold'; pose.hold = 'mug';
        const sipping = at > 0.8 && at < 2;
        pose.armDy = { r: sipping ? 3 : 0 };
        pose.eyes = sipping ? 'closed' : eyes('open');
        break;
      }
      case 'duck':
        y = this.seatY; pose.legs = 'none'; pose.look = 1; pose.armR = beat(1.5) > 0 ? 'forward' : 'side';
        break;
      case 'slump':
        y = this.seatY + 1; pose.legs = 'none'; pose.armL = 'down'; pose.armR = 'down';
        pose.eyes = at < 2.5 ? 'down' : eyes('closed'); pose.squash = 1; pose.look = 1;
        break;
      case 'game':
        y = this.seatY; pose.legs = 'none'; pose.look = 1; pose.armR = 'forward'; pose.armL = 'forward';
        pose.armDy = { r: Math.random() < 0.3 ? 1 : 0, l: Math.random() < 0.3 ? 1 : 0 };
        pose.eyes = beat(0.13) > 0.9 ? 'happy' : eyes('open');
        break;
      case 'stretch':
        pose.armL = 'up'; pose.armR = 'up'; pose.eyes = 'happy';
        pose.squash = beat(0.8) > 0 ? 0 : 1;
        break;
      case 'pace':
        x = SPOTS.mat + Math.sin(at * 0.9) * 12;
        this.x = x;
        pose.look = Math.cos(at * 0.9) > 0 ? 1 : -1;
        pose.legs = Math.floor(t * 7) % 2 ? 'walkA' : 'walkB';
        pose.armR = 'chin'; pose.eyes = eyes('up');
        break;
      case 'ask': {
        // Cycles through ways of getting attention: waving, tapping a foot,
        // holding up a sign, staring.
        const variant = Math.floor(at / 5) % 4;
        pose.look = 0;
        if (variant === 0) {
          pose.armR = 'up'; pose.armDy = { r: beat(2.5) > 0 ? 1 : 0 }; pose.dy = beat(2.5) > 0.7 ? -1 : 0;
        } else if (variant === 1) {
          pose.legs = beat(3) > 0 ? 'walkA' : 'stand'; pose.eyes = eyes('open'); pose.look = Math.floor(at) % 2 ? 1 : -1;
        } else if (variant === 2) {
          pose.armR = 'up'; pose.hold = 'sign';
        } else {
          pose.eyes = 'wide'; pose.armL = 'up'; pose.armR = 'up'; pose.dy = beat(1.5) > 0 ? -1 : 0;
        }
        break;
      }
      case 'celebrate': {
        const jump = Math.abs(Math.sin(at * 6));
        pose.dy = -Math.round(jump * 6);
        pose.legs = jump > 0.3 ? 'spread' : 'stand';
        pose.squash = jump < 0.15 ? 1 : 0;
        pose.armL = 'up'; pose.armR = 'up'; pose.eyes = 'happy'; pose.hat = 'party';
        break;
      }
      case 'trophy':
        pose.armR = 'up'; pose.hold = at < 1.2 ? 'trophy' : undefined; pose.eyes = 'happy';
        if (at >= 1.2) this.carry = null;
        break;
      case 'panic':
        pose.shake = Math.floor(t * 16) % 2 ? 1 : -1;
        pose.eyes = at % 1.4 < 0.7 ? 'x' : 'wide';
        pose.armL = 'up'; pose.armR = 'up'; pose.armDy = { l: beat(4) > 0 ? 1 : 0, r: beat(4) > 0 ? 0 : 1 };
        break;
      case 'crumple':
        pose.armR = at < 0.7 ? 'up' : 'forward'; pose.look = -1; pose.eyes = 'closed';
        break;
      case 'sleep':
        x = SPOTS.bed; y = BED_Y + 3; pose.legs = 'none'; pose.eyes = 'closed'; pose.hat = 'nightcap';
        pose.squash = beat(0.3) > 0.2 ? 1 : 0; pose.armL = 'down'; pose.armR = 'down';
        break;
      case 'tv': {
        // Popcorn from the bowl beside it on the bed, a handful every few
        // seconds, then chewing; the face follows the show.
        y = BED_Y + LEG_H; pose.legs = 'dangle';
        const bite = at % 3, shot = this.tvShot();
        pose.armL = bite < 0.5 ? 'down' : bite < 1.3 ? 'chin' : 'side';
        pose.squash = bite > 1.3 && bite < 2.1 && beat(4) > 0 ? 1 : 0;
        pose.eyes = shot.eyes === 'open' ? eyes('open') : shot.eyes;
        if (shot.eyes === 'happy') pose.dy = beat(3) > 0.4 ? -1 : 0;
        break;
      }
      case 'phone': {
        // Scrolls with its thumb, eyes on the screen; something's funny now
        // and then.
        if (act.onBed) { y = BED_Y + LEG_H; pose.legs = 'dangle'; }
        pose.armR = 'hold'; pose.hold = 'phone'; pose.look = 1;
        pose.armDy = { r: Math.floor(at * 1.5) % 4 === 0 ? 1 : 0 };
        const laugh = at % 9 > 7.6;
        pose.eyes = laugh ? 'happy' : eyes('down');
        if (laugh) pose.dy = beat(3) > 0 ? -1 : 0;
        break;
      }
      case 'sit': {
        // Hands on the bed, looking about the room, swinging its legs a while
        // and then letting them hang; a sigh, or a hummed tune.
        const swing = Math.floor(at / 4) % 2 === 0;
        y = swing ? BED_Y : BED_Y + LEG_H;
        pose.legs = swing ? (beat(1.2) > 0 ? 'kickA' : 'kickB') : 'dangle';
        pose.armL = 'down'; pose.armR = 'down';
        pose.look = [0, -1, 0, 1][Math.floor(at / 2.5) % 4];
        pose.eyes = act.hum ? 'happy' : eyes('open');
        if (at % 7 > 5.2 && at % 7 < 6) { pose.squash = 1; pose.eyes = 'closed'; }
        break;
      }
      case 'read': {
        y = BED_Y + LEG_H; pose.legs = 'dangle'; pose.look = 1;
        pose.armR = 'hold'; pose.hold = 'book'; pose.eyes = at % 7 > 6.3 ? 'happy' : eyes('down');
        break;
      }
      case 'lift': {
        const up = beat(0.7) > 0;
        pose.hat = 'band'; pose.hold = 'dumbbell'; pose.armR = up ? 'up' : 'hold';
        pose.eyes = up ? 'closed' : eyes('open'); pose.squash = up ? 0 : 1;
        break;
      }
      case 'jacks': {
        const out = beat(1.4) > 0;
        pose.hat = 'band'; pose.legs = out ? 'spread' : 'stand';
        pose.armL = out ? 'up' : 'side'; pose.armR = out ? 'up' : 'side'; pose.dy = out ? -2 : 0;
        break;
      }
      case 'yoga':
        pose.legs = 'walkA'; pose.armL = 'up'; pose.armR = 'up'; pose.eyes = 'closed';
        pose.shake = Math.round(Math.sin(at * 1.3) * 0.6);
        break;
      case 'water':
        pose.armR = this.plantSpot.high ? 'up' : 'hold'; pose.hold = 'can'; pose.armDy = { r: at > 0.6 ? -1 : 0 }; pose.look = 1;
        break;
      case 'gaze':
        pose.eyes = eyes('up'); pose.look = beat(0.1) > 0 ? 1 : -1;
        break;
      case 'dance': {
        const b = beat(1.6) > 0;
        pose.dy = b ? -1 : 0; pose.legs = b ? 'walkA' : 'walkB';
        pose.armL = b ? 'up' : 'side'; pose.armR = b ? 'side' : 'up'; pose.eyes = 'happy';
        break;
      }
      case 'pet':
        pose.armR = 'forward'; pose.armDy = { r: beat(1.5) > 0 ? 1 : 0 }; pose.eyes = 'happy'; pose.look = 1;
        break;
      case 'phonesOn': case 'phonesOff': {
        // Reaches for them, lifts them over its head, and pulls them down
        // over its ears; or the other way round, setting them down.
        if (this.sitsFor(act)) { y = this.seatY; pose.legs = 'none'; }
        const on = act.name === 'phonesOn';
        const reach = on ? at < 0.25 : at > 0.7 && at < 1;
        pose.armR = reach ? 'hold' : 'up';
        pose.armL = reach ? 'side' : 'up';
        if (at > 1.05) { pose.armR = 'side'; pose.armL = 'side'; }
        pose.eyes = on && at > 0.85 ? 'happy' : eyes('up');
        break;
      }
      case 'play':
        pose.armR = 'hold'; pose.armDy = { r: beat(1.2) > 0 ? 1 : 0 }; pose.eyes = 'happy'; pose.look = 1;
        if (this.toyAt) pose.wand = this.toyAt;
        break;
      case 'leave':
        pose.armR = 'up'; pose.armDy = { r: beat(2.5) > 0 ? 1 : 0 }; pose.eyes = 'happy';
        break;
    }
    return this.sitsFor(act) ? this.atDesk({ x, y, pose }) : { x, y, pose };
  }

  // A seated pose turned to suit how the room's desk is arranged: facing us
  // over a laptop, the hands stay on its keys rather than reaching sideways;
  // with its back to us, the agent shows no face.
  atDesk(frame) {
    const { pose } = frame;
    if (pose.look === 1) pose.look = 0;
    if (pose.armL === 'forward') pose.armL = 'side';
    if (pose.armR === 'forward') pose.armR = 'side';
    if (this.desk.back) pose.back = true;
    return frame;
  }

  get accessory() {
    return (this.data.done || 0) >= 5 ? 'crown' : this.look.accessory;
  }
}

// A tenant reacts afresh whenever its state, kind or the time it entered them
// changes.
function moodOf(data) {
  return `${data.state}:${data.kind || ''}:${data.since}`;
}
