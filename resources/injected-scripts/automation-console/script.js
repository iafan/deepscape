// Reads a page's console for `AutomationPage+Console`, in the front end of the page's inspector: the
// body of an async function whose variables are `since`, a time in seconds or null, and `level`, the
// least serious to return. Returns JSON.
//
// WebKit keeps a page's latest messages, and sends them all again when the console is turned off and
// on. Taking them here, before the front end does, leaves the list in an inspector the user has open
// as it is.
window.__dsUsed = true;

const LEVELS = ["debug", "log", "info", "warning", "error"];
const MAX_TEXT = 10000;
const rest = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds));
const orAfter = (milliseconds, promise) => Promise.race([Promise.resolve(promise).catch(() => {}), rest(milliseconds)]);

const now = Date.now() / 1000;
const found = [];
// One the front end was still to receive when the console was turned off comes a second time.
const seen = new Set();
let dropped = 0;
const add = WI.consoleManager.messageWasAdded;
WI.consoleManager.messageWasAdded = function (
  target, source, level, text, type, url, line, column, repeat, parameters, stack, request, time
) {
  // What WebKit says in place of messages it no longer has, as of now.
  const missing = /^(\d+) console messages are not shown\.$/.exec(text);
  if (missing && !(parameters || []).length) { dropped += Number(missing[1]); return; }
  // One that's new belongs to the front end, and to the next read.
  if (time > now) return add.apply(this, arguments);
  const key = JSON.stringify([time, text, url, line, column]);
  if (seen.has(key)) return;
  seen.add(key);
  found.push({ target, source, level, text, url, line, column, repeat, parameters: parameters || [], stack, time });
};
try {
  // Frames from another site and workers can be targets of their own.
  const consoles = Array.from(WI.targets).filter((target) => target.ConsoleAgent).map((target) => target.ConsoleAgent);
  for (const console of consoles) await orAfter(1000, console.disable());
  for (const console of consoles) await orAfter(1000, console.enable());
  await rest(50);
} finally {
  WI.consoleManager.messageWasAdded = add;
}

// A value that isn't an object, `null` among them, or else its description.
function plain(value) {
  return "value" in value ? String(value.value) : value.description ?? value.type;
}

function shown(value) {
  if (value.type === "string") return JSON.stringify(value.value);
  return value.valuePreview ? drawn(value.valuePreview) : plain(value);
}

// An object as it could be written in a script: {a: 1, list: [1, 2]}.
function drawn(preview) {
  if (preview.type === "string") return JSON.stringify(preview.description);
  const more = preview.overflow ? ", …" : "";
  if (preview.entries) {
    const entries = preview.entries.map((entry) => (entry.key ? drawn(entry.key) + " => " : "") + drawn(entry.value));
    return `${preview.description} {${entries.join(", ")}${more}}`;
  }
  const isPlain = preview.type !== "function" && !["node", "error", "regexp", "date"].includes(preview.subtype);
  if (!preview.properties || !isPlain) {
    return preview.description ?? preview.type;
  }
  if (preview.subtype === "array") return `[${preview.properties.map(shown).join(", ")}${more}]`;
  const name = preview.description === "Object" ? "" : `${preview.description} `;
  return `${name}{${preview.properties.map((property) => `${property.name}: ${shown(property)}`).join(", ")}${more}}`;
}

async function written(target, parameter) {
  if (parameter.type === "string") return parameter.value;
  if (!parameter.objectId) return plain(parameter);
  const reply = await orAfter(500, target.RuntimeAgent.getPreview(parameter.objectId));
  return reply && reply.preview ? drawn(reply.preview) : parameter.description ?? parameter.type;
}

const messages = [];
found.sort((a, b) => a.time - b.time);
for (const message of found) {
  if (since !== null && message.time <= since) continue;
  if (LEVELS.indexOf(message.level) < LEVELS.indexOf(level)) continue;
  const parts = await Promise.all(message.parameters.map((parameter) => written(message.target, parameter)));
  const text = parts.length ? parts.join(" ") : message.text;
  const result = {
    level: message.level,
    text: text.length > MAX_TEXT ? text.slice(0, MAX_TEXT) + "…" : text,
    source: { "console-api": "console", javascript: "exception" }[message.source] ?? message.source,
    time: message.time,
  };
  if (message.url) Object.assign(result, { url: message.url, line: message.line, column: message.column });
  if (message.repeat > 1) result.repeat = message.repeat;
  const frames = message.stack && (message.stack.callFrames || message.stack);
  if (message.level === "error" && Array.isArray(frames) && frames.length) {
    result.stack = frames.slice(0, 20).map((frame) =>
      `${frame.functionName || "(anonymous)"} (${frame.url}:${frame.lineNumber}:${frame.columnNumber})`);
  }
  messages.push(result);
}
return JSON.stringify({ messages, dropped, time: now });
