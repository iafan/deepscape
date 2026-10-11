// Make-believe tenants for the `demo` setting: a few agents that change state
// every so often, as real ones report it, so the tower can be watched (and
// worked on) without any program running.
import { rand, weighted, chance, pick } from './pixel.js';
import { furnish } from './personality.js';

// What a working make-believe tenant says it's doing.
const DOING = [
  'Running cd ~/Documents/Projects/compiler && cargo test --workspace',
  'Reading src/parser/expression.rs',
  'Editing app/webapp/login_test.go: retry the flaky assertion',
  'Searching for "TODO" in docs/',
  'Running npm run build',
  'Thinking about how the cache invalidation should work',
];

const CAST = [
  { app: 'claude-code', title: 'Refactor the parser', folder: 'compiler' },
  { app: 'claude-code', title: 'Fix the flaky login test', folder: 'webapp' },
  { app: 'codex', title: 'Write the migration guide', folder: 'docs' },
  { app: 'cargo', title: 'cargo build --release', folder: 'engine' },
];

const NEXT = {
  working: [['working', 2], ['blocked', 2], ['done', 2], ['error', 1], ['idle', 0.5]],
  blocked: [['working', 1]],
  done: [['idle', 2], ['working', 1]],
  error: [['working', 2], ['idle', 1]],
  idle: [['working', 2], ['idle', 1]],
};

// A key for a make-believe tenant whose room has a personality none of the
// others has (see furnish), so the demo shows a few kinds of room; `taken`
// collects the personalities used so far.
function distinctKey(base, taken) {
  for (let n = 0; ; n++) {
    const key = `${base}-${n}`;
    const { personality } = furnish(key, ['front']);
    if (!taken.has(personality)) {
      taken.add(personality);
      return key;
    }
  }
}

// Make-believe tenants are marked `demo`, which keeps their words out of the
// caption bubbles (see Tenant.caption), so a real program's always read clearly.
export class Demo {
  // `staggered` has them move in one after another, a second or three apart,
  // as when the setting is turned on; otherwise (a page loading with it on)
  // they're all already home.
  constructor({ staggered = false } = {}) {
    const now = Date.now();
    const taken = new Set();
    let due = now + 500;
    this.tenants = CAST.map((who, i) => {
      const d = {
        key: distinctKey(`demo-${i}`, taken), ...who, demo: true, state: i === 2 ? 'blocked' : 'working', kind: i === 2 ? 'question' : '',
        progress: who.app === 'cargo' ? 10 : -1, since: new Date(now).toISOString(), arrived: new Date(now).toISOString(),
        done: i, errors: i % 2, next: now + rand(6, 20) * 1000, away: 0, due: 0, message: i === 2 ? '' : pick(DOING),
      };
      if (staggered) {
        d.due = due;
        due += rand(1, 3) * 1000;
      }
      return d;
    });
  }

  // Moves the story along; true when something changed.
  tick() {
    const now = Date.now();
    let changed = false;
    for (const d of this.tenants) {
      if (d.due) {
        if (now >= d.due) { d.due = 0; d.arrived = d.since = new Date(now).toISOString(); d.next = now + rand(6, 20) * 1000; changed = true; }
        continue;
      }
      if (d.away) {
        if (now >= d.away) { d.away = 0; d.key = `${d.key.split('~')[0]}~${now}`; d.arrived = d.since = new Date(now).toISOString(); d.next = now + 8000; changed = true; }
        continue;
      }
      if (d.progress >= 0 && d.state === 'working') d.progress = Math.min(99, d.progress + 1);
      if (now < d.next) continue;
      d.next = now + rand(8, 26) * 1000;
      if (chance(0.06)) { d.away = now + 15000; changed = true; continue; }
      const state = weighted(NEXT[d.state]);
      const kind = state === 'blocked' ? weighted([['question', 2], ['permission', 2], ['auth', 1]]) : '';
      // A working program reports each step it moves on to.
      if (state === 'working') {
        d.message = pick(DOING);
        changed = true;
      }
      if (state === d.state && kind === d.kind) continue;
      d.state = state;
      d.kind = kind;
      d.since = new Date(now).toISOString();
      if (state === 'done') d.done++;
      if (state === 'error') d.errors++;
      if (state === 'working' && d.app === 'cargo') d.progress = 0;
      // Blocked, finished or failed, half say so in words, half leave it to the agent.
      if (state !== 'working') d.message = chance(0.5) ? { blocked: 'May I run the tests?', done: 'All green.', error: 'Build failed.' }[state] || '' : '';
      changed = true;
    }
    return changed;
  }

  // The tenants present, as the app sends real ones.
  list() {
    return this.tenants.filter(d => !d.away && !d.due);
  }
}
