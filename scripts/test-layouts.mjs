// Tests splitting, wrapping and closing panes (docs/user/automation/control-socket.md) against a
// running debug build with Settings → Automation on. Run it from any terminal:
//   node scripts/test-layouts.mjs              everything
//   node scripts/test-layouts.mjs undo name    only the sections whose titles contain one of these words
// Click Allow once; the rest needs nobody. It works in private windows of its own, and closes them.
// Don't change any layout in the debug build meanwhile: undo and redo cover the whole app.
//
// Layouts are compared as text: [A 50 | B 50] is a side-by-side split with sizes in percent, [A 50 / B 50]
// a stacked one, {A, B} a group with several tabs or a tab holding a layout, and Name:… such a tab.
import { connect } from "node:net";
import { createServer } from "node:http";
import { createInterface } from "node:readline";
import { homedir, tmpdir } from "node:os";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";

const socketPath = `${homedir()}/.deepscape/ds-debug.sock`;
const server = createServer((request, response) => {
  response.setHeader("content-type", "text/html");
  const name = new URL(request.url, "http://x").pathname.slice(1);
  response.end(`<!doctype html><title>${name}</title><h1>${name}</h1>`);
});
await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
const base = `http://127.0.0.1:${server.address().port}`;
// Only a trusted page, such as a local file, may place panes. It opens them itself, since what a page
// opens while a program controls it stays a background tab.
const folder = mkdtempSync(`${tmpdir()}/ds-layouts-`);
writeFileSync(`${folder}/opener.html`, `<!doctype html><title>Opener</title><h1>Opener</h1><script>
  setTimeout(() => window.open("${base}/B", "one", "x-deepscape-split=right"), 500);
  setTimeout(() => window.open("${base}/C", "two", "x-deepscape-split=right,x-deepscape-of=one"), 2500);
</script>`);
const pause = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

const socket = connect(socketPath);
const waiting = new Map();
let lastId = 0;
socket.on("error", (error) => { console.error(`Can't reach the debug build: ${error.message}. Is it running, with Automation on?`); process.exit(1); });
socket.on("close", () => { console.error("Deepscape closed the connection."); process.exit(1); });
createInterface({ input: socket }).on("line", (line) => {
  const reply = JSON.parse(line);
  if (reply.status) return console.log("▶ Click Allow in the dialog about controlling Deepscape.");
  waiting.get(reply.id)?.(reply);
});
const request = (cmd, parameters = {}) => {
  const id = ++lastId;
  socket.write(JSON.stringify({ id, cmd, ...parameters }) + "\n");
  return new Promise((resolve) => waiting.set(id, resolve));
};
async function send(cmd, parameters) {
  const reply = await request(cmd, parameters);
  if (!reply.ok) throw new Error(`${cmd}: ${reply.error.code}: ${reply.error.message}`);
  return reply.result;
}
const errorCode = async (cmd, parameters) => (await request(cmd, parameters)).error?.code;

let failures = 0;
function check(name, got, expected) {
  const passed = got === expected;
  if (!passed) failures++;
  console.log(`${passed ? "  ok  " : " FAIL "} ${name}${passed ? "" : `\n         expected ${expected}\n         got      ${got}`}`);
}

// MARK: Reading the tree

const opened = new Set();
const windowNamed = async (id) => (await send("tree")).windows.find((window) => window.id === id);
const groupsIn = (node) => node.type === "group" ? [node, ...node.tabs.flatMap((tab) => groupsIn(tab.content))]
  : (node.children ?? []).flatMap(groupsIn);
const splitsIn = (node) => node.type === "split" ? [node, ...node.children.flatMap(splitsIn)]
  : (node.tabs ?? []).flatMap((tab) => splitsIn(tab.content));
function describe(node) {
  if (node.type === "split") {
    const panes = node.children.map((child, i) => `${describe(child)} ${Math.round(node.ratios[i] * 100)}`);
    return `[${panes.join(node.orientation === "horizontal" ? " | " : " / ")}]`;
  }
  const tabs = node.tabs.map((tab) => tab.content.type === "surface" ? tab.title : `${tab.title}:${describe(tab.content)}`);
  return tabs.length === 1 && node.tabs[0].content.type === "surface" ? tabs[0] : `{${tabs.join(", ")}}`;
}

/** A test window and shortcuts to what's in it, looked up afresh each time since ids can change. */
async function openWindow(scene) {
  const { windows: [id] } = await send("open-layout", { private: true, layout: { windows: [{ scene }] } });
  opened.add(id);
  await pause(300);
  const content = async () => (await windowNamed(id)).content;
  const view = {
    id, content,
    layout: async () => describe(await content()),
    group: async (title) => {
      const group = groupsIn(await content()).find((g) => g.tabs.some((tab) => tab.title === title));
      if (!group) throw new Error(`no tab “${title}” in ${await view.layout()}`);
      return group.id;
    },
    tab: async (title) => {
      const tab = groupsIn(await content()).flatMap((g) => g.tabs).find((t) => t.title === title);
      if (!tab) throw new Error(`no tab “${title}” in ${await view.layout()}`);
      return tab.id;
    },
    split: async (index = 0) => splitsIn(await content())[index].id,
    active: async () => {
      const window = await windowNamed(id);
      return groupsIn(window.content).find((g) => g.id === window.activeGroup)?.tabs.find((tab) => tab.selected)?.title;
    },
    /** Wait for the layout, since pages take a moment to load and name their tabs. */
    settles: async (expected) => {
      for (let tries = 0; tries < 50 && await view.layout() !== expected; tries++) await pause(100);
      return view.layout();
    },
    /** Put a page called `title` in a pane a command opened. */
    fill: async ({ group }, title) => {
      await send("open-layout", { group, layout: page(title) });
      for (let tries = 0; tries < 50 && !(await view.layout()).includes(title); tries++) await pause(100);
    },
  };
  return view;
}
const page = (name, more = {}) => ({ type: "surface", kind: "browser", initialUrl: `${base}/${name}`, autoOpen: true, ...more });
const group = (...children) => ({ type: "group", children });
const row = (children, ratios) => ({ type: "split", orientation: "horizontal", ratios, children });

/** Close a window's tabs one at a time, which never asks, unlike closing it whole. */
async function closeWindow(id) {
  for (let window; (window = await windowNamed(id));) {
    const leaf = groupsIn(window.content).flatMap((g) => g.tabs).find((tab) => tab.content.type === "surface");
    await send("close-tab", { tab: leaf.id });
    await pause(50);
  }
  opened.delete(id);
}

const only = process.argv.slice(2).map((word) => word.toLowerCase());
async function section(title, scene, test) {
  if (only.length && !only.some((word) => title.toLowerCase().includes(word))) return;
  console.log(`\n▶ ${title}`);
  try {
    const window = await openWindow(scene);
    await test(window);
    if (opened.has(window.id)) await closeWindow(window.id);
  } catch (error) {
    failures++;
    console.log(` FAIL  stopped: ${error.message}`);
  }
}
const run = (tab, script) => send("run-script", { tab, script }).then((result) => result.value);
const horizontal = { orientation: "horizontal" };
const vertical = { orientation: "vertical" };

await send("tree");

// MARK: Splitting

await section("A lone tab splits without a wrapper", group(page("A")), async (w) => {
  check("one page", await w.settles("A"), "A");
  await run(await w.tab("A"), "window.mark = 1");
  const added = await send("split", { tab: await w.tab("A"), ...horizontal });
  check("split", await w.layout(), "[A 50 | New Tab 50]");
  check("focus stays with the page", await w.active(), "A");
  await w.fill(added, "C");
  check("a layout opens in the new pane", await w.layout(), "[A 50 | C 50]");
  const second = await send("split", { tab: await w.tab("A"), ...horizontal });
  check("splitting again divides only that pane", await w.layout(), "[[A 50 | New Tab 50] 50 | C 50]");
  await send("close-tab", { tab: second.tab });
  check("closing gives the space back", await w.layout(), "[A 50 | C 50]");
  await send("resize-panes", { split: await w.split(), ratios: [3, 1] });
  const third = await send("split", { group: await w.group("A"), ...vertical });
  check("splitting a group the other way", await w.layout(), "[[A 50 / New Tab 50] 75 | C 25]");
  await send("close-tab", { tab: third.tab });
  check("closing keeps sizes set by hand", await w.layout(), "[A 75 | C 25]");
  await send("close-tab", { tab: await w.tab("C") });
  check("closing down to one pane", await w.layout(), "A");
  check("the page never reloaded", await run(await w.tab("A"), "return window.mark"), 1);
});

await section("A renamed tab keeps its name", group(page("A", { title: "My project" })), async (w) => {
  await run(await w.tab("My project"), "window.mark = 1");
  const added = await send("split", { tab: await w.tab("My project"), ...horizontal });
  const split = "{My project:[A 50 | New Tab 50]}";
  check("the split goes inside, and the page names its pane", await w.settles(split), split);
  check("the page didn't reload", await run(await w.tab("A"), "return window.mark"), 1);
  check("a tab holding a layout can't split", await errorCode("split", { tab: await w.tab("My project"), ...horizontal }), "not-allowed");
  await send("edit-tab", { tab: await w.tab("A"), title: "Inner" });
  await send("close-tab", { tab: added.tab });
  check("the outer name wins when the split closes", await w.layout(), "My project");
});

await section("A renamed New Tab", group({ type: "surface", kind: "new", title: "My project" }), async (w) => {
  await send("split", { tab: await w.tab("My project"), ...vertical });
  check("holds two New Tabs", await w.layout(), "{My project:[New Tab 50 / New Tab 50]}");
});

await section("A tab with a sibling", group(page("A"), page("B")), async (w) => {
  // A page loads, and names its tab, only once it's shown.
  await w.settles("{A, Browser}");
  await send("select-tab", { tab: await w.tab("Browser") });
  check("opened", await w.settles("{A, B}"), "{A, B}");
  await send("select-tab", { tab: await w.tab("A") });
  const added = await send("split", { tab: await w.tab("A"), ...horizontal });
  check("the split goes inside the tab", await w.layout(), "{Group:[A 50 | New Tab 50], B}");
  await send("close-tab", { tab: added.tab });
  check("closing it gives the tab its label back", await w.layout(), "{A, B}");
  await send("split", { group: await w.group("A"), ...horizontal });
  check("splitting the group keeps its tabs together", await w.layout(), "[{A, B} 50 | New Tab 50]");
});

// MARK: Panes

await section("Adding, swapping and resizing panes", row([group(page("A")), group(page("B"))], [0.6, 0.4]), async (w) => {
  check("opened", await w.settles("[A 60 | B 40]"), "[A 60 | B 40]");
  const added = await send("add-pane", { split: await w.split(), index: 1 });
  check("all panes make room", await w.layout(), "[A 40 | New Tab 33 | B 27]");
  await send("close-tab", { tab: added.tab });
  check("closing it restores the sizes", await w.layout(), "[A 60 | B 40]");
  await w.fill(await send("add-pane", { split: await w.split() }), "C");
  check("added last by default", await w.layout(), "[A 40 | B 27 | C 33]");
  await send("swap-panes", { split: await w.split(), index: 1 });
  check("swapped panes keep their sizes", await w.layout(), "[A 40 | C 33 | B 27]");
  await send("add-pane", { split: await w.split(), index: 0 });
  check("added first", await w.layout(), "[New Tab 25 | A 30 | C 25 | B 20]");
  await send("close-tab", { tab: await w.tab("New Tab") });
  await send("resize-panes", { split: await w.split() });
  check("made equal", await w.layout(), "[A 33 | C 33 | B 33]");
  await send("split", { group: await w.group("B"), ...vertical });
  await send("swap-panes", { split: await w.split(), index: 1 });
  check("a nested split swaps as one", await w.layout(), "[A 33 | [B 50 / New Tab 50] 33 | C 33]");
  const split = await w.split();
  check("no pane after the last", await errorCode("swap-panes", { split, index: 2 }), "bad-index");
  check("an index past the end", await errorCode("add-pane", { split, index: 4 }), "bad-index");
  check("too few ratios", await errorCode("resize-panes", { split, ratios: [1, 1] }), "bad-value");
  check("a pane too small", await errorCode("resize-panes", { split, ratios: [100, 100, 1] }), "bad-value");
  check("an unknown split", await errorCode("add-pane", { split: "none" }), "not-found");
  check("a bad orientation", await errorCode("split", { group: await w.group("A"), orientation: "up" }), "bad-value");
});

// MARK: Wrapping

await section("Wrapping and unwrapping", row([group(page("A")), group(page("B"))]), async (w) => {
  await w.settles("[A 50 | B 50]");
  const whole = await send("wrap", { split: await w.split() });
  check("a root split", await w.layout(), "{Group:[A 50 | B 50]}");
  await send("unwrap", { group: whole.group });
  check("unwrapped", await w.layout(), "[A 50 | B 50]");
  const one = await send("wrap", { group: await w.group("A") });
  check("one group", await w.layout(), "[{Group:A} 50 | B 50]");
  await send("unwrap", { group: one.group });
  check("unwrapped", await w.layout(), "[A 50 | B 50]");
  check("a group holding a page can't be unwrapped", await errorCode("unwrap", { group: await w.group("A") }), "not-allowed");
  await send("split", { group: await w.group("B"), ...vertical });
  const nested = await send("wrap", { split: await w.split(1) });
  check("a nested split", await w.layout(), "[A 50 | {Group:[B 50 / New Tab 50]} 50]");
  await send("unwrap", { group: nested.group });
  check("unwrapped", await w.layout(), "[A 50 | [B 50 / New Tab 50] 50]");
});

await section("Wrapping a renamed tab", group(page("A", { title: "Named" })), async (w) => {
  await run(await w.tab("Named"), "return 1");
  await send("wrap", { tab: await w.tab("Named") });
  check("the outer tab keeps the name", await w.settles("{Named:A}"), "{Named:A}");
  await send("close-tab", { tab: await w.tab("A") });
  check("and keeps it as a New Tab", await w.layout(), "Named");
});

await section("Unwrapping a tab's own group", group(page("A"), page("B", { title: "Named" })), async (w) => {
  await w.settles("{A, Named}");
  await run(await w.tab("A"), "window.mark = 1");
  const outer = await send("wrap", { tab: await w.tab("A") });
  check("wrapped", await w.layout(), "{Group:A, Named}");
  await send("unwrap", { group: outer.group });
  check("the outer tab takes the page and its label", await w.layout(), "{A, Named}");
  check("the page didn't reload", await run(await w.tab("A"), "return window.mark"), 1);
  const inner = await send("wrap", { tab: await w.tab("A") });
  await send("edit-tab", { tab: inner.tab, title: "Inner" });
  await send("unwrap", { group: inner.group });
  check("a name given inside moves out", await w.layout(), "{Inner, Named}");
  check("a group with several tabs stays", await errorCode("unwrap", { group: await w.group("Named") }), "not-allowed");
});

const openWindowLayout = async (w, scene) =>
  send("open-layout", { group: await w.group("First"), layout: { windows: [{ scene }] } });

await section("Opening a window layout as a tab", group({ type: "surface", kind: "new", title: "First" }), async (w) => {
  await openWindowLayout(w, { ...group(page("B", { title: "Lone" })), toolbarHidden: true });
  check("a single-tab group is dropped", await w.layout(), "Lone");
});

await section("Opening larger window layouts as tabs", group(page("A", { title: "First" })), async (w) => {
  const named = (title) => ({ type: "surface", kind: "new", title });
  await openWindowLayout(w, group(named("One"), named("Two")));
  check("a group with several tabs is kept", await w.layout(), "{First, Group:{One, Two}}");
  await openWindowLayout(w, row([group(named("Left")), group(named("Right"))]));
  check("a split is kept", await w.layout(), "{First, Group:{One, Two}, Group:[Left 50 | Right 50]}");
  await openWindowLayout(w, group(row([group(named("East")), group(named("West"))])));
  check("a split inside a single-tab group is taken out", await w.layout(),
    "{First, Group:{One, Two}, Group:[Left 50 | Right 50], Group:[East 50 | West 50]}");
});

// MARK: Named targets

await section("Panes a page opens by name", group(page("Opener", { initialUrl: `file://${folder}/opener.html` })), async (w) => {
  check("the first splits the group", await w.settles("[Opener 50 | B 50]"), "[Opener 50 | B 50]");
  check("the second makes three even panes", await w.settles("[Opener 33 | B 33 | C 33]"), "[Opener 33 | B 33 | C 33]");
});

// MARK: Undo

await section("Undo and redo", row([group(page("A")), group(page("B"))], [0.7, 0.3]), async (w) => {
  // The history records a change once the app has been quiet for 300 ms.
  const settle = () => pause(600);
  const windowCount = async () => (await send("tree")).windows.length;
  await w.settles("[A 70 | B 30]");
  await run(await w.tab("A"), "window.mark = 1");
  await pause(2000);
  const windows = await windowCount();
  const steps = [
    ["split", async () => send("split", { group: await w.group("A"), ...horizontal }), "[[A 50 | New Tab 50] 70 | B 30]"],
    ["add-pane", async () => send("add-pane", { split: await w.split(1), index: 2 }), "[[A 33 | New Tab 33 | New Tab 33] 70 | B 30]"],
    ["swap-panes", async () => send("swap-panes", { split: await w.split(), index: 0 }), "[B 30 | [A 33 | New Tab 33 | New Tab 33] 70]"],
    ["wrap", async () => send("wrap", { split: await w.split() }), "{Group:[B 30 | [A 33 | New Tab 33 | New Tab 33] 70]}"],
  ];
  const states = [await w.layout()];
  for (const [name, change, expected] of steps) {
    await change();
    await settle();
    states.push(await w.layout());
    check(name, states.at(-1), expected);
  }
  for (let i = steps.length - 1; i >= 0; i--) {
    await send("undo");
    await settle();
    check(`undo ${steps[i][0]}`, await w.layout(), states[i]);
  }
  check("undoing reopened no closed window", await windowCount(), windows);
  for (let i = 0; i < steps.length; i++) {
    await send("redo");
    await settle();
    check(`redo ${steps[i][0]}`, await w.layout(), states[i + 1]);
  }
  check("the page never reloaded", await run(await w.tab("A"), "return window.mark"), 1);
});

await section("Undo closing a window", group(page("A")), async (w) => {
  await w.settles("A");
  await run(await w.tab("A"), "window.mark = 1");
  await pause(2000);
  check("closed", (await send("close-tab", { tab: await w.tab("A") })).status, "window-closed");
  await pause(600);
  check("the window is gone", await windowNamed(w.id), undefined);
  await send("undo");
  await pause(600);
  check("undo brings it back", (await windowNamed(w.id)) && await w.layout(), "A");
  check("with its page still loaded", await run(await w.tab("A"), "return window.mark"), 1);
  await send("redo");
  await pause(600);
  check("redo closes it again", await windowNamed(w.id), undefined);
  if (!await windowNamed(w.id)) opened.delete(w.id);
});

for (const id of [...opened]) await closeWindow(id).catch(() => console.log(`A test window stays open for you to close.`));
socket.removeAllListeners("close");
socket.destroy();
server.close();
rmSync(folder, { recursive: true });
server.closeAllConnections();
console.log(failures ? `\n${failures} FAILED` : "\nAll checks passed.");
process.exit(failures ? 1 : 0);
