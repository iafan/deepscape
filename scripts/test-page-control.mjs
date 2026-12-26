// Tests the control socket's page commands (docs/user/automation/control-socket.md) against a running
// debug build with Settings → Automation on. Run it from any terminal:
//   node scripts/test-page-control.mjs            everything
//   node scripts/test-page-control.mjs auto       only the checks that need nobody
//   node scripts/test-page-control.mjs 3          only that step
import { connect } from "node:net";
import { createServer } from "node:http";
import { createInterface } from "node:readline";
import { homedir, tmpdir } from "node:os";
import { isDeepStrictEqual } from "node:util";
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";

const socketPath = `${homedir()}/.deepscape/ds-debug.sock`;
const page = (title, body = "") => `<!doctype html><title>${title}</title><body style="font:16px system-ui;padding:32px"><h1>${title}</h1>${body}`;
const actingPage = `<style>body{height:4000px}</style>
<button id="go">Go</button> <button id="late" disabled>Late</button> <button id="never" disabled>Never</button> <button id="gone" style="display:none">Gone</button>
<div style="position:relative;width:120px"><button id="under">Under</button><div id="cover" style="position:absolute;inset:0;background:#ccc"></div></div>
<button id="far" style="position:absolute;top:3000px">Far</button><button id="ask" onclick="log.push('ask:' + confirm('Really?'))">Ask</button>
<a id="link" href="/arrived">Link</a> <a id="tab" href="/new-tab" target="_blank">New tab</a>
<input id="name" value="Ann"> <input id="mail" type="email" value="a@b.c"> <textarea id="notes"></textarea> <div id="rich" contenteditable>Rich</div>
<input id="day" type="date"> <input id="box" type="checkbox"> <input id="file" type="file"> <input id="files" type="file" multiple>
<select id="size"><option value="s">Small</option><option value="l">Large</option><option disabled>None</option></select>
<form action="/submitted"><input id="query" name="q"></form><div id="host"></div><iframe id="frame" srcdoc="<input id='inner'>" style="margin:20px;padding:10px"></iframe>
<script>log = [];
for (const type of ["click", "dblclick", "keydown", "input", "change"]) document.addEventListener(type, (e) => log.push(type + " " + (e.target.id || e.target.tagName) + (e.key ? " " + e.key : "") + (e.metaKey ? " cmd" : "") + (e.isTrusted ? "" : " untrusted")), true);
setTimeout(() => late.disabled = false, 600);
host.attachShadow({ mode: "open" }).innerHTML = "<button>Shadow</button>"; host.shadowRoot.firstChild.onclick = () => log.push("shadow");
for (const el of [file, files]) el.onchange = () => log.push("chosen " + [...el.files].map((f) => f.name));
</script>`;
const server = createServer((request, response) => {
  const path = new URL(request.url, "http://x").pathname;
  response.setHeader("content-type", "text/html");
  if (path === "/redirect") { response.writeHead(302, { location: "/form" }); return response.end(); }
  if (path === "/late.svg") {
    response.setHeader("content-type", "image/svg+xml");
    return setTimeout(() => response.end(`<svg xmlns="http://www.w3.org/2000/svg" width="60" height="60"><rect width="60" height="60" fill="#00f"/></svg>`), 300);
  }
  if (path === "/missing") response.statusCode = 404;
  const send = () => response.end(page(path.slice(1), path === "/form" ? `<h1>Order</h1><p>Some text</p><label>Email <input id="email" type="email" value="a@b.c"></label><input type="password" value="secret"><button>Buy</button><a href="/next">Next</a><p hidden>Secret</p><p class="twice">1</p><p class="twice">2</p>`
    : path === "/changing" ? `<p id="old">Old</p><script>setTimeout(() => { old.remove(); document.body.insertAdjacentHTML("beforeend", "<p id=new>Brand new</p>"); }, 700); setTimeout(() => location.href = "/arrived", 1800)</script>`
    : path === "/greeting" ? `<script>alert("Hello")</script>` : path === "/acting" ? actingPage : path === "/picture" ? `<style>body{padding:0!important;margin:0;background:#fff}h1{display:none}div{position:absolute}</style><div style="left:10px;top:10px;width:120px;height:50px;background:#f00" id="box"></div><div id="far" style="top:3000px;width:80px;height:40px;background:#00f"></div><div id="tall" style="top:4000px;left:200px;width:60px;height:9000px;background:#030"></div><img id="late" loading="lazy" src="/late.svg" width="60" height="60" style="position:absolute;top:11000px;left:20px"><div id="icon" style="top:5000px;left:20px;width:60px;height:60px;background:#00f;-webkit-mask-image:linear-gradient(90deg,#000 50%,transparent 50%)"></div><i id="none" style="display:none">x</i>`
    : path === "/shifting" ? `<style>body{margin:0;background:#fff}</style><div id="spacer"></div><div id="shifting" style="width:60px;height:2000px;background:#f00"></div><script>let n = 0; const t = setInterval(() => { spacer.style.height = 150 * ++n + "px"; if (n === 15) clearInterval(t); }, 40)</script>`
    : path === "/noisy" ? `<script>
console.debug("a debug"); console.log("a log", 5, null); console.info("an info"); console.warn("a warning"); console.error("an error");
console.log({ a: 1, list: [1, { deep: true }] }, ["x"], new Map([["k", 1]]));
function broken() { missingFunction(); } setTimeout(broken, 10);
Promise.reject(new Error("rejected"));
</script><img src="http://127.0.0.1:9/none.png"><iframe src="http://localhost:${server.address().port}/framed"></iframe>`
    : path === "/framed" ? `<script>console.log("from another site")</script>`
    : path === "/chatty" ? `<script>for (let i = 1; i <= 300; i++) console.log("n" + i)</script>`
    : path === "/stopping" ? `<script>passes = 0; console.log("stopping"); setInterval(() => { debugger; passes++; }, 5)</script>`
    : path === "/linking" ? `<p><a href="/linked" target="_blank">Click this link</a></p>` : path === "/alerting"
    ? "<p>An alert opens after 2 seconds.</p><script>setTimeout(() => alert('Wait 10 seconds, then click OK.'), 2000)</script>" : ""));
  path === "/slow" ? setTimeout(send, 1500) : send();
});
await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
const base = `http://127.0.0.1:${server.address().port}`;

function open() {
  const socket = connect(socketPath);
  const waiting = new Map();
  let lastId = 0;
  const client = { socket, onStatus: () => {} };
  socket.on("error", (error) => { console.error(`Can't reach the debug build: ${error.message}. Is it running, with Automation on?`); process.exit(1); });
  createInterface({ input: socket }).on("line", (line) => {
    const reply = JSON.parse(line);
    if (reply.status) return client.onStatus(reply);
    waiting.get(reply.id)?.(reply);
  });
  client.send = (cmd, parameters = {}) => {
    const id = ++lastId;
    socket.write(JSON.stringify({ id, cmd, ...parameters }) + "\n");
    return new Promise((resolve) => waiting.set(id, resolve));
  };
  return client;
}

let failures = 0;
function check(name, reply, expected) {
  const got = reply.ok ? reply.result.value : reply.error.code;
  const passed = isDeepStrictEqual(got, expected);
  if (!passed) failures++;
  console.log(`${passed ? "  ok  " : " FAIL "} ${name}${passed ? "" : `: expected ${JSON.stringify(expected)}, got ${JSON.stringify(reply)}`}`);
}
const step = (text) => console.log(`\n▶ ${text}`);
const only = process.argv[2];
const wants = (part) => !only || only === part;
const input = createInterface({ input: process.stdin, output: process.stdout });
const ready = () => new Promise((resolve) => input.question("  Press Return here to start this step. ", resolve));

const tabsOf = (node) => node.type === "group" ? node.tabs : (node.children ?? []).flatMap(tabsOf);
async function openTabs(client, paths, options = {}) {
  const children = paths.map((path) => ({ type: "surface", kind: "browser", title: path, initialUrl: path.includes(":") ? path : `${base}/${path}`, autoOpen: path !== "carded" }));
  const { result } = await client.send("open-layout", { layout: { type: "group", children: [{ type: "surface", kind: "new", title: "Blank" }, ...children] }, ...options });
  await new Promise((resolve) => setTimeout(resolve, 1000));
  const { result: tree } = await client.send("tree");
  // A tab layout opens as a tab of a window, so its group sits inside that window's own.
  const flatten = (tabs) => tabs.flatMap((tab) => [tab, ...flatten(tab.content ? tabsOf(tab.content) : [])]);
  const window = tree.windows.find((w) => w.id === result.windows[0]);
  const tabs = flatten(tabsOf(window.content));
  return { window: window.id, tabs: Object.fromEntries(tabs.map((tab) => [tab.title, tab.id])) };
}

const client = open();
client.onStatus = (status) => { if (!status.tab) console.log("▶ Click Allow in the dialog about controlling Deepscape."); };
await client.send("tree");
const run = (tab, script, more = {}, from = client) => from.send("run-script", { tab, script, ...more });

if (wants("auto")) {
step("Private tabs: no question should appear, and no tab should be selected.");
const own = await openTabs(client, ["private", "carded", "slow", "deepscape://settings/index.html"], { private: true });
check("a background tab that was never shown", await run(own.tabs.private, "return document.title"), "private");
check("a tab waiting on its card", await run(own.tabs.carded, "return document.title"), "carded");
check("a slow page is waited for", await run(own.tabs.slow, "return document.title"), "slow");
check("the page has a size", await run(own.tabs.private, "return innerWidth > 100 && innerHeight > 100"), true);
check("await and args", await run(own.tabs.private, "await new Promise(r => setTimeout(r, 200)); return a + b", { args: { a: 1, b: 2 } }), 3);
check("a structured value", await run(own.tabs.private, "return { a: [1, true, null, 'x'] }"), { a: [1, true, null, "x"] });
check("no value", await run(own.tabs.private, "let x = 1"), null);
check("a trailing comment", await run(own.tabs.private, "return 1 // one"), 1);
await run(own.tabs.private, "window.mine = 5");
check("the page's world", await run(own.tabs.private, "return window.mine"), 5);
check("the isolated world", await run(own.tabs.private, "return typeof window.mine", { world: "isolated" }), "undefined");
check("an exception", await run(own.tabs.private, "throw new Error('boom')"), "script-error");
check("a syntax error", await run(own.tabs.private, "return 1 +"), "script-error");
check("a value that contains itself", await run(own.tabs.private, "const o = {}; o.o = o; return o"), "script-error");
check("a timeout", await run(own.tabs.private, "await new Promise(() => {})", { timeout: 500 }), "timeout");
check("a bad timeout", await run(own.tabs.private, "return 1", { timeout: 0 }), "bad-value");
check("a missing script", await run(own.tabs.private, undefined), "bad-value");
check("a blank tab", await run(own.tabs.Blank, "return 1"), "not-a-page");
check("Deepscape's own page", await run(own.tabs["deepscape://settings/index.html"], "return 1"), "not-a-page");
check("timers run at full speed", await run(own.tabs.private, "let n = 0; const t = setInterval(() => n++, 50); await new Promise(r => setTimeout(r, 2000)); clearInterval(t); return n > 25"), true);
const look = async () => {
  const { result: { windows } } = await client.send("tree");
  const window = windows.find((w) => w.id === own.window);
  const flatten = (tabs) => tabs.flatMap((tab) => [tab, ...flatten(tab.content ? tabsOf(tab.content) : [])]);
  return { windows: windows.length, tabs: flatten(tabsOf(window.content)) };
};
const before = await look();
await run(own.tabs.private, `window.open("${base}/popup-plain"); window.open("${base}/popup-sized", "", "width=300,height=300"); return 1`);
await new Promise((resolve) => setTimeout(resolve, 1000));
const after = await look();
const selected = (state) => state.tabs.filter((tab) => tab.selected).map((tab) => tab.id);
check("pop-ups open as tabs, not windows", { ok: true, result: { value: [after.windows - before.windows, after.tabs.length - before.tabs.length] } }, [0, 2]);
check("pop-ups aren't selected", { ok: true, result: { value: selected(after) } }, selected(before));
for (const tab of after.tabs.filter((tab) => !before.tabs.some((old) => old.id === tab.id))) {
  check("a pop-up loads and has a size", await run(tab.id, "return location.pathname.startsWith('/popup-') && innerWidth > 100"), true);
}
const T = own.tabs.private;
const say = (cmd, parameters, pick) => client.send(cmd, { tab: T, ...parameters }).then((reply) => reply.ok ? { ok: true, result: { value: pick(reply.result) } } : reply);
const path = (result) => new URL(result.url).pathname;

check("navigate waits for a slow page", await say("navigate", { url: `${base}/slow` }, (r) => [path(r), r.title, r.status]), ["/slow", "slow", 200]);
check("navigate follows a redirect", await say("navigate", { url: `${base}/redirect` }, (r) => [path(r), r.status]), ["/form", 200]);
check("back", await say("navigate", { action: "back" }, path), "/slow");
check("forward", await say("navigate", { action: "forward" }, path), "/form");
check("reload", await say("navigate", { action: "reload" }, (r) => [path(r), r.status]), ["/form", 200]);
check("a place within the page", await say("navigate", { url: `${base}/form#there` }, (r) => new URL(r.url).hash), "#there");
check("a missing page has its status", await say("navigate", { url: `${base}/missing` }, (r) => r.status), 404);
check("a blocked port", await say("navigate", { url: "http://127.0.0.1:9/" }, path), "load-failed");
const closed = createServer();
await new Promise((resolve) => closed.listen(0, "127.0.0.1", resolve));
const closedPort = closed.address().port;
await new Promise((resolve) => closed.close(resolve));
check("no server", await say("navigate", { url: `http://127.0.0.1:${closedPort}/` }, path), "load-failed");
check("commands say so until it's left", await run(T, "return 1"), "load-failed");
check("leaving a failed page", await say("navigate", { url: `${base}/form` }, path), "/form");
check("Deepscape's pages can't be opened", await say("navigate", { url: "deepscape://settings" }, path), "bad-value");
check("a partial address", await say("navigate", { url: "example.com" }, path), "bad-value");
check("a bad action", await say("navigate", { action: "up" }, path), "bad-value");
check("without waiting", await say("navigate", { url: `${base}/slow`, wait: false }, () => "returned"), "returned");
check("wait-for loaded", await say("wait-for", { state: "loaded" }, (r) => r.title), "slow");

await say("navigate", { url: `${base}/form` }, path);
const outline = await client.send("read-page", { tab: T });
const lines = (outline.result?.content ?? "").split("\n");
const has = (name, pattern) => check(`outline: ${name}`, { ok: true, result: { value: lines.some((line) => pattern.test(line)) } }, true);
has("a heading", /^# form$/);
has("text", /^Some text$/);
has("a field with its label and value", /^\[e\d+\] textbox \(email\) "Email" = "a@b.c"$/);
has("a password stays hidden", /^\[e\d+\] textbox \(password\).* = \(hidden\)$/);
has("a button", /^\[e\d+\] button "Buy"$/);
has("a link", /^\[e\d+\] link "Next" → \/next$/);
check("outline: nothing hidden", { ok: true, result: { value: /secret/i.test(outline.result?.content) } }, false);
const refs = (text) => [...text.matchAll(/\[e(\d+)\]/g)].map((match) => +match[1]);
check("the same element keeps its ref", await say("read-page", {}, (r) => r.content === outline.result.content), true);
await say("navigate", { action: "reload" }, path);
check("refs aren't used again after a reload", await say("read-page", {}, (r) => Math.min(...refs(r.content)) > Math.max(...refs(outline.result.content))), true);
check("text of one element", await say("read-page", { format: "text", selector: "button" }, (r) => r.content), "Buy");
check("html of one element", await say("read-page", { format: "html", selector: "button" }, (r) => r.content), "<button>Buy</button>");
check("two matches", await say("read-page", { selector: ".twice" }, (r) => r.content), "ambiguous");
check("no match", await say("read-page", { selector: "#none" }, (r) => r.content), "not-found");
check("not a selector", await say("read-page", { selector: "[[" }, (r) => r.content), "bad-value");
check("a bad format", await say("read-page", { format: "pdf" }, (r) => r.content), "bad-value");

await say("navigate", { url: `${base}/changing` }, path);
check("wait-for a selector", await say("wait-for", { selector: "#new" }, path), "/changing");
check("wait-for gone", await say("wait-for", { selector: "#old", gone: true }, path), "/changing");
check("wait-for text", await say("wait-for", { text: "Brand  new" }, path), "/changing");
check("wait-for something on the next page", await say("wait-for", { text: "arrived" }, path), "/arrived");
check("wait-for an address", await say("wait-for", { url: "/arr" }, path), "/arrived");
check("wait-for times out", await say("wait-for", { selector: "#never", timeout: 700 }, path), "timeout");
check("wait-for two things", await say("wait-for", { selector: "a", text: "b" }, path), "bad-request");
check("wait-for a bad selector", await say("wait-for", { selector: "[[" }, path), "bad-value");

const dialogOf = (reply) => ({ ok: true, result: { value: [reply.error?.code, reply.error?.dialog?.type, reply.error?.dialog?.message] } });
check("no dialog", await say("answer-dialog", {}, (r) => r.type), "no-dialog");
check("a script that opens a confirm", dialogOf(await run(T, "window.answer = confirm('Sure?')")), ["dialog-open", "confirm", "Sure?"]);
check("other commands wait for the answer", dialogOf(await client.send("read-page", { tab: T })), ["dialog-open", "confirm", "Sure?"]);
check("text for a confirm", await say("answer-dialog", { text: "x" }, (r) => r.type), "bad-request");
check("answering it", await say("answer-dialog", {}, (r) => [r.type, r.message]), ["confirm", "Sure?"]);
check("the page got it", await run(T, "return window.answer"), true);
await run(T, "window.answer = confirm('Again?')");
await say("answer-dialog", { accept: false }, (r) => r.type);
check("cancelling", await run(T, "return window.answer"), false);
await run(T, "window.answer = prompt('Name?', 'Ann')");
check("a prompt", await say("answer-dialog", { text: "Bob" }, (r) => [r.type, r.defaultText]), ["prompt", "Ann"]);
check("its text", await run(T, "return window.answer"), "Bob");
await run(T, "window.answer = prompt('Name?', 'Ann')");
await say("answer-dialog", {}, (r) => r.type);
check("its default", await run(T, "return window.answer"), "Ann");
check("a page that opens with an alert", dialogOf(await client.send("navigate", { tab: T, url: `${base}/greeting` })), ["dialog-open", "alert", "Hello"]);
await say("answer-dialog", {}, (r) => r.type);
check("it goes on loading", await say("wait-for", { state: "loaded" }, path), "/greeting");
await say("navigate", { url: `${base}/picture` }, path);
const { result: { value: [viewWidth, viewHeight] } } = await run(T, "return [innerWidth, innerHeight]");
const whole = await client.send("screenshot", { tab: T });
const scale = whole.result?.width / viewWidth;
const bytes = (reply) => Buffer.from(reply.result?.image ?? "", "base64");
check("screenshot of the view", { ok: true, result: { value: [[1, 2].includes(scale), whole.result?.height === viewHeight * scale, bytes(whole).subarray(1, 4).toString()] } }, [true, true, "PNG"]);
check("one element", await say("screenshot", { selector: "#box" }, (r) => [r.width / scale, r.height / scale]), [120, 50]);
const box = () => client.send("screenshot", { tab: T, selector: "#box" }).then((reply) => reply.result?.image);
const red = await box();
check("the same page gives the same picture", { ok: true, result: { value: red !== undefined && red === await box() } }, true);
await run(T, "document.querySelector('#box').style.background = '#00f'");
check("a change shows at once", { ok: true, result: { value: red !== await box() } }, true);
check("one far down the page", await say("screenshot", { selector: "#far" }, (r) => [r.width / scale, r.height / scale]), [80, 40]);
// Without the scrollbar, which isn't part of the page.
const { result: { value: pageWidth } } = await run(T, "return document.documentElement.clientWidth");
// The size of a picture in CSS pixels, and its color at some points, read by drawing it in the page.
const examine = async (parameters, points) => {
  const { result, error } = await client.send("screenshot", { tab: T, ...parameters });
  if (error) return { ok: false, error };
  return run(T, `const image = new Image(); image.src = "data:image/png;base64," + data; await image.decode();
    const canvas = document.createElement("canvas"); canvas.width = canvas.height = 1;
    const context = canvas.getContext("2d"), colors = [];
    for (const [x, y] of points) {
      context.drawImage(image, -x * image.width / width, -y * image.width / width);
      colors.push([...context.getImageData(0, 0, 1, 1).data].slice(0, 3).map((c) => c > 200 ? 1 : c < 100 ? 0 : "?").join(""));
    }
    return [Math.round(image.height * width / image.width), ...colors]`,
    { args: { data: result.image, points, width: parameters.selector ? 60 : pageWidth } });
};
check("one taller than the view is whole", await examine({ selector: "#tall" }, [[30, 10], [30, 4000], [30, 8900]]), [9000, "000", "000", "000"]);
check("a picture far down isn't loaded yet", await run(T, "return late.naturalWidth"), 0);
check("the whole page, with that picture", await examine({ full: true }, [[50, 30], [40, 3020], [230, 8000], [230, 12900], [600, 6000], [50, 11030]]), [13000, "001", "001", "000", "000", "111", "001"]);
await run(T, "tall.style.height = '16000px'");
check("a very long page", await examine({ full: true }, [[50, 30], [230, 13990], [230, 14010], [230, 19950], [600, 14000]]), [20000, "001", "000", "000", "000", "111"]);
check("a masked icon, beyond the view", await examine({ full: true }, [[35, 5030], [65, 5030]]), [20000, "001", "111"]);
check("and the page stays as it was", await run(T, "return [innerWidth, innerHeight]"), [viewWidth, viewHeight]);
await say("navigate", { url: `${base}/shifting`, wait: false }, path);
await say("wait-for", { selector: "#shifting" }, path);
check("an element that moves meanwhile", await examine({ selector: "#shifting" }, [[30, 5], [30, 1000], [30, 1990]]), [2000, "100", "100", "100"]);
await say("navigate", { url: `${base}/picture` }, path);
check("a full element", await say("screenshot", { selector: "#box", full: true }, () => 0), "bad-request");
check("one that isn't visible", await say("screenshot", { selector: "#none" }, () => 0), "not-found");
check("several", await say("screenshot", { selector: "div" }, () => 0), "ambiguous");
const jpeg = await client.send("screenshot", { tab: T, format: "jpeg" });
check("as jpeg", { ok: true, result: { value: bytes(jpeg).subarray(0, 2).toString("hex") } }, "ffd8");
check("a bad image format", await say("screenshot", { format: "gif" }, () => 0), "bad-value");
const folder = mkdtempSync(`${tmpdir()}/page-control-`);
const picture = `${folder}/box.jpg`;
check("to a file", await say("screenshot", { selector: "#box", file: picture }, (r) => [r.file === picture, r.image === undefined, existsSync(picture)]), [true, true, true]);
check("its name sets the format", { ok: true, result: { value: readFileSync(picture).subarray(0, 2).toString("hex") } }, "ffd8");
check("not over a file", await say("screenshot", { file: picture }, () => 0), "file-exists");
check("unless told to", await say("screenshot", { file: picture, overwrite: true }, (r) => r.file === picture), true);
check("no such folder", await say("screenshot", { file: `${folder}/none/x.png` }, () => 0), "file-error");
const saved = `${folder}/layout.json`;
const { result: { windows: [plain] } } = await client.send("open-layout", { layout: { type: "surface", kind: "new", title: "Layout test" } });
const save = () => client.send("save-layout", { window: plain, file: saved }).then((reply) => reply.ok ? { ok: true, result: { value: existsSync(saved) } } : reply);
check("save-layout still saves", await save(), true);
check("and not over a file", await save(), "file-exists");
await client.send("close-window", { window: plain });
rmSync(folder, { recursive: true });
await say("navigate", { url: `${base}/acting` }, path);
const startedInFront = (await client.send("tree")).result.windows.find((w) => w.id === own.window).frontmost;
const logged = async (script = "return log") => run(T, `const l = await (async () => { ${script} })(); log = []; return l`);
const act = async (cmd, parameters) => { const reply = await client.send(cmd, { tab: T, timeout: 2000, ...parameters }); return reply.ok ? "ok" : `${reply.error.code}: ${reply.error.message}`; };
const value = (id) => run(T, `const el = document.getElementById("${id}"); return el.value ?? el.innerText`);
const fails = async (name, code, cmd, parameters, words = "") => { const got = await act(cmd, { timeout: 500, ...parameters }); check(name, { ok: true, result: { value: got.startsWith(code) && got.includes(words) ? code : got } }, code); };

await act("click", { selector: "#go" });
check("a click is real", await logged(), ["click go"]);
await act("click", { selector: "#go", count: 2 });
check("a double click", await logged(), ["click go", "click go", "dblclick go"]);
await act("click", { selector: "#go", modifiers: ["cmd"] });
check("a click with cmd", await logged(), ["click go cmd"]);
await act("click", { selector: "#late" });
check("a click waits for a button to be enabled", await logged(), ["click late"]);
await fails("a disabled button", "not-clickable", "click", { selector: "#never" }, "disabled");
await fails("a hidden button", "not-clickable", "click", { selector: "#gone" }, "hidden");
await fails("a covered button", "not-clickable", "click", { selector: "#under" }, 'covered by <div id="cover"');
await fails("nothing to click", "not-found", "click", { selector: "#none", timeout: 300 });
await fails("a select isn't clicked", "not-clickable", "click", { selector: "#size" }, "select-option");
await fails("nor a date field", "not-clickable", "click", { selector: "#day" }, "type");
await fails("a click with ctrl", "bad-value", "click", { selector: "#go", modifiers: ["ctrl"] });
await logged();
await act("click", { selector: "#far" });
check("a button far down the page", await logged(), ["click far"]);
await act("click", { selector: "#box" });
check("a checkbox", await run(T, "return box.checked"), true);
const page = await client.send("read-page", { tab: T });
const refOf = (name) => page.result.content.match(new RegExp(`\\[(e\\d+)\\] \\S+ "${name}"`))?.[1];
await logged();
await act("click", { ref: refOf("Go") });
check("a click by ref", await logged(), ["click go"]);
await act("click", { ref: refOf("Shadow") });
check("inside a shadow root", await logged("return log.includes('shadow')"), true);
await fails("an unknown ref", "not-found", "click", { ref: "e99999" }, "read the page again");
check("a dialog comes with the click", await say("click", { selector: "#ask" }, (r) => r.dialog), { type: "confirm", message: "Really?" });
await say("answer-dialog", {}, () => 0);
check("and gets its answer", await logged("return log.includes('ask:true')"), true);

await act("type", { selector: "#name", text: " Lee" });
check("typing goes at the end", await value("name"), "Ann Lee");
await act("type", { selector: "#name", text: "Zoë “ж” 日本 😀 €", clear: true });
check("typing any characters, instead of the old ones", await value("name"), "Zoë “ж” 日本 😀 €");
await act("type", { selector: "#mail", text: "om" });
check("into an email field", await value("mail"), "a@b.com");
await logged();
await act("type", { selector: "#query", text: "ab" });
check("each key is real", await logged("return log.filter((l) => /^(keydown|input)/.test(l))"), ["keydown query a", "input query", "keydown query b", "input query"]);
const long = "The quick brown fox jumps over the lazy dog. ".repeat(5) + "\nSecond line";
await act("type", { selector: "#notes", text: long });
check("a long text of two lines", await value("notes"), long);
await act("type", { selector: "#rich", text: " text" });
check("into a rich editor", await value("rich"), "Rich text");
await act("type", { selector: "#rich", text: "New", clear: true });
check("replacing it", await value("rich"), "New");
await act("type", { selector: "#day", text: "2026-03-04" });
check("a date", await value("day"), "2026-03-04");
await fails("a bad date", "bad-value", "type", { selector: "#day", text: "tomorrow" }, "2026-01-31");
await fails("into a button", "not-clickable", "type", { selector: "#go", text: "x" });
await run(T, "frame.contentDocument.querySelector('#inner').focus()");
await act("type", { text: "framed" });
check("where the caret is, inside a frame", await run(T, "return frame.contentDocument.querySelector('#inner').value"), "framed");

await act("type", { selector: "#name", text: "one two", clear: true });
await act("press-key", { key: "backspace" });
check("backspace", await value("name"), "one tw");
await act("press-key", { key: "left" });
check("an arrow", await run(T, "return document.querySelector('#name').selectionStart"), 5);
await act("press-key", { key: "cmd+a", selector: "#name" });
check("cmd+a selects the field", await run(T, "const el = document.querySelector('#name'); return [el.selectionStart, el.selectionEnd]"), [0, 6]);
await act("press-key", { key: "delete" });
check("delete", await value("name"), "");
await fails("a bad key", "bad-value", "press-key", { key: "entr" });
await run(T, "document.activeElement.blur()");
for (const key of ["cmd+w", "cmd+q", "cmd+t", "x"]) await act("press-key", { key });
check("keys the page doesn't use go nowhere else", await run(T, "return 1"), 1);

await logged();
await act("select-option", { selector: "#size", label: "Large" });
check("an option by label", await value("size"), "l");
check("the page hears of it", await logged("return log.map((l) => l.split(' ').slice(0, 2).join(' '))"), ["input size", "change size"]);
check("an option by value", await say("select-option", { selector: "#size", value: "s" }, (r) => [r.value, r.label]), ["s", "Small"]);
await fails("no such option", "not-found", "select-option", { selector: "#size", label: "Huge", timeout: 300 });
await fails("a disabled option", "not-clickable", "select-option", { selector: "#size", label: "None", timeout: 300 });

for (const key of ["space", "down", "up"]) await fails(`${key} on a list that has focus`, "not-clickable", "press-key", { selector: "#size", key }, "select-option");
await fails("typing a space there", "not-clickable", "type", { text: "a b" }, "select-option");
await fails("a key in a date field", "not-clickable", "press-key", { selector: "#day", key: "space" });
check("tab leaves the list", (await act("press-key", { selector: "#size", key: "tab" })) === "ok" ? await run(T, "return document.activeElement.id !== 'size'") : { ok: false, error: {} }, true);
check("the window didn't come forward", await client.send("tree").then((r) => ({ ok: true, result: { value: r.result.windows.find((w) => w.id === own.window).frontmost } })), startedInFront);

const uploads = mkdtempSync(`${tmpdir()}/page-control-`);
const names = ["one.txt", "two.txt"].map((name) => (writeFileSync(`${uploads}/${name}`, name), `${uploads}/${name}`));
await logged();
check("a file picker waits for the program", await say("click", { selector: "#file" }, (r) => r.dialog), { type: "file", multiple: false, folders: false });
check("other commands go on meanwhile", await run(T, "return 1"), 1);
await fails("two files for one", "bad-request", "answer-dialog", { files: names });
await fails("a missing file", "file-error", "answer-dialog", { files: [`${uploads}/none`] });
await fails("a folder", "file-error", "answer-dialog", { files: [uploads] });
await act("answer-dialog", { files: [names[0]] });
check("one file", await logged("await new Promise(r => setTimeout(r, 200)); return log.filter((l) => l.startsWith('chosen'))"), ["chosen one.txt"]);
await act("click", { selector: "#files" });
await act("answer-dialog", { files: names });
check("two files", await logged("await new Promise(r => setTimeout(r, 200)); return log.filter((l) => l.startsWith('chosen'))"), ["chosen one.txt,two.txt"]);
await act("click", { selector: "#file" });
check("cancelling a picker", await say("answer-dialog", { accept: false }, (r) => r.type), "file");
rmSync(uploads, { recursive: true });

const tabsBefore = (await look()).tabs.length;
await act("click", { selector: "#tab" });
await new Promise((resolve) => setTimeout(resolve, 500));
check("a link to a new tab", { ok: true, result: { value: [(await look()).tabs.length - tabsBefore] } }, [1]);
await act("type", { selector: "#query", text: "hi", clear: true });
await act("press-key", { key: "enter" });
check("enter submits a form", await say("wait-for", { url: "/submitted?q=hi" }, path), "/submitted");
await say("navigate", { action: "back" }, path);
await act("click", { selector: "#link" });
check("a link", await say("wait-for", { url: "/arrived" }, path), "/arrived");
await say("navigate", { url: `${base}/noisy` }, path);
await new Promise((resolve) => setTimeout(resolve, 500));
const windowsBefore = (await client.send("tree")).result.windows.map((w) => [w.id, w.frontmost]);
const noisy = await client.send("read-console", { tab: T });
const written = noisy.result?.messages ?? [];
const wrote = (name, wanted) => {
  const passed = written.some((message) => Object.entries(wanted).every(([key, value]) => value instanceof RegExp ? value.test(message[key]) : isDeepStrictEqual(message[key], value)));
  check(`console: ${name}`, passed ? { ok: true, result: { value: true } } : { ok: false, error: { code: "missing" }, written: noisy.error ?? written }, true);
};
wrote("a debug message", { level: "debug", text: "a debug", source: "console" });
wrote("several values", { level: "log", text: "a log 5 null" });
wrote("an info", { level: "info", text: "an info" });
wrote("a warning", { level: "warning", text: "a warning" });
wrote("an error, with its place", { level: "error", text: "an error", line: 2, url: `${base}/noisy` });
wrote("objects, with their contents", { text: /^\{a: 1, list: \[1, \{deep: true\}\]\} \["x"\] Map.*"k" => 1/ });
wrote("an uncaught error, with its stack", { level: "error", source: "exception", text: /missingFunction/, line: 4 });
check("console: that stack names the function", { ok: true, result: { value: written.find((m) => /missingFunction/.test(m.text))?.stack?.[0]?.startsWith(`broken (${base}/noisy:4:`) } }, true);
wrote("a rejected promise", { level: "error", text: /rejected/ });
wrote("a blocked request", { level: "error", text: /port 9/ });
wrote("a frame from another site", { text: "from another site" });
check("console: oldest first", { ok: true, result: { value: written.every((m, i) => !i || m.time >= written[i - 1].time) } }, true);
check("console: only errors", await say("read-console", { level: "error" }, (r) => [...new Set(r.messages.map((m) => m.level))]), ["error"]);
check("console: nothing new", await say("read-console", { since: noisy.result?.time }, (r) => r.messages), []);
await run(T, "console.log('later')");
check("console: only what's new", await say("read-console", { since: noisy.result?.time }, (r) => r.messages.map((m) => m.text)), ["later"]);
check("console: a bad level", await say("read-console", { level: "loud" }, () => 0), "bad-value");
await say("navigate", { url: `${base}/chatty` }, path);
check("console: the last of many", await say("read-console", {}, (r) => [r.messages.at(-1).text, r.messages.length + r.dropped, r.messages.length > 50]), ["n300", 300, true]);
await say("navigate", { url: `${base}/stopping` }, path);
for (const round of [1, 2]) {
  check(`console: a page with a debugger line, read ${round}`, await say("read-console", {}, (r) => r.messages.map((m) => m.text)), ["stopping"]);
  check("console: it keeps running", await run(T, "const a = passes; await new Promise(r => setTimeout(r, 200)); return passes > a", { timeout: 3000 }), true);
}
for (const delay of [0, 40, 100, 160, 250]) {
  await run(T, `setTimeout(() => location.reload(), ${delay})`);
  check(`console: while the page loads again, ${delay} ms on`, await say("read-console", {}, (r) => r.messages.map((m) => m.text)), ["stopping"]);
  await new Promise((resolve) => setTimeout(resolve, 300));
}
check("console: no window came or moved", { ok: true, result: { value: (await client.send("tree")).result.windows.map((w) => [w.id, w.frontmost]) } }, windowsBefore);
const order = [];
await Promise.all([
  run(own.tabs.private, "await new Promise(r => setTimeout(r, 500)); return 1").then(() => order.push("slow")),
  client.send("tree").then(() => order.push("tree")),
]);
check("commands run in order", { ok: true, result: { value: order } }, ["slow", "tree"]);
await client.send("close-window", { window: own.window });
}

if (only !== "auto") {
  const { tabs } = await openTabs(client, ["allow-me", "refuse-me", "alerting", "vanishing"]);

  if (wants("1")) {
    step("1. After you press Return, switch to another app. 5 seconds later a notification appears, and the\n  tab “allow-me” is highlighted. Click the notification: it leads to the tab. Then click Allow.");
    await ready();
    await new Promise((resolve) => setTimeout(resolve, 5000));
    check("an allowed tab", await run(tabs["allow-me"], "return document.title"), "allow-me");
    check("it isn't asked about again", await run(tabs["allow-me"], "return 2"), 2);
  }
  if (wants("2")) {
    step("2. The tab “refuse-me” will be highlighted. Click the tab, then Don’t Allow.");
    await ready();
    check("a refused tab", await run(tabs["refuse-me"], "return 1"), "not-allowed");
    check("it stays refused, without a question", await run(tabs["refuse-me"], "return 1"), "not-allowed");
  }
  if (wants("3")) {
    step("3. Two dialogs in one tab, one after the other. After you press Return:\n"
      + "  a. Click the tab “alerting” in the test window.\n"
      + "  b. After 2 seconds a web page dialog opens: “This page says…”. DON’T close it for 10 seconds:\n"
      + "     it has to stay there by itself, and no notification should appear.\n"
      + "  c. Click OK. Right away a second dialog takes its place: “Allow page-control.mjs to control this tab?”\n"
      + "  d. Click Allow.");
    await ready();
    // Long enough to reach the tab and for its alert to open, so the question comes second.
    await new Promise((resolve) => setTimeout(resolve, 10000));
    check("a question behind an alert", await run(tabs.alerting, "return document.title"), "alerting");
  }
  if (wants("4")) {
    step("4. After you press Return, click the tab “vanishing”. A question appears; don’t answer it.\n  It should vanish by itself 15 seconds after you pressed Return.");
    await ready();
    void run(tabs.vanishing, "return 1");
    await new Promise((resolve) => setTimeout(resolve, 15000));
    console.log("  Did it vanish?");
  }
  if (wants("5")) {
    step("5. The badge: a small pointer icon on controlled tabs.");
    const nested = await openTabs(client, [`${base}/unused`], { layout: { type: "group", children: [
      { type: "surface", kind: "new", title: "Blank" },
      { type: "group", title: "Group", children: [
        { type: "surface", kind: "new", title: "Inner blank" },
        { type: "surface", kind: "browser", title: "controlled", initialUrl: `${base}/controlled`, autoOpen: true }] }] } });
    console.log("  A second window opened, with the tabs “Blank” and “Group”. After you press Return, open “Group”,\n"
      + "  click its tab “controlled”, and Allow.");
    await ready();
    check("a tab inside a group", await run(nested.tabs.controlled, "return document.title"), "controlled");
    console.log("  Both “controlled” and “Group” should have the icon now. Select “Blank”, then click the icon on\n"
      + "  “Group”: it should lead to “controlled”. Press Return when done; the program disconnects, and\n  every icon should disappear.");
    await ready();
  }
  if (wants("6")) {
    step("6. Your own clicks in a controlled tab. After you press Return, click the tab “linking” and Allow.");
    const { tabs: links } = await openTabs(client, ["linking"]);
    await ready();
    check("a tab with a link", await run(links.linking, "return document.title"), "linking");
    console.log("  Click “Click this link” on the page. Its tab should open selected, as usual. Press Return when done.");
    await ready();
  }
  console.log(`\nThe test window stays open for you to close.`);
}
input.close();
client.socket.end();
client.socket.destroy();
server.close();
server.closeAllConnections();
console.log(failures ? `\n${failures} FAILED` : "\nAll checks passed.");
process.exit(failures ? 1 : 0);
