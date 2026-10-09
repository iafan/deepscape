// Shows the Deepscape events the app receives, oldest at the top, each with
// its payload pretty-printed as JSON. A page scrolled to the bottom follows new
// events; one scrolled up stays where it is.
//
// The log so far arrives embedded in the page (`window.EVENTS.events`), then
// each new event as an `{ type: 'event', event }` message Deepscape posts to
// this window. Events carry a `seq`; one already shown is skipped, since an
// event can arrive both ways around a page load.
(() => {
  const MAX_EVENTS = 500; // matches maxEvents in log.go
  const log = document.getElementById('log');
  const empty = document.getElementById('empty');
  const scroller = document.scrollingElement;
  let lastSeq = 0;

  // Within a pixel of the bottom counts, as fractional scroll offsets rarely
  // land exactly on it.
  function atBottom() {
    return scroller.scrollHeight - scroller.scrollTop - scroller.clientHeight <= 1;
  }

  function el(tag, className, text) {
    const node = document.createElement(tag);
    if (className) node.className = className;
    if (text !== undefined) node.textContent = text;
    return node;
  }

  // Appends `value` to `parent` as indented JSON, a span per token for the
  // syntax colors. Built from text nodes, never markup: payloads carry text
  // from web pages and terminal programs.
  function appendJSON(parent, value, indent) {
    const pad = '  '.repeat(indent + 1);
    const close = '  '.repeat(indent);
    if (Array.isArray(value) || (value && typeof value === 'object')) {
      const isArray = Array.isArray(value);
      const entries = isArray ? value.map((v, i) => [i, v]) : Object.entries(value);
      if (entries.length === 0) {
        parent.append(el('span', 'json-punct', isArray ? '[]' : '{}'));
        return;
      }
      parent.append(el('span', 'json-punct', isArray ? '[' : '{'), '\n');
      entries.forEach(([key, v], i) => {
        parent.append(pad);
        if (!isArray) {
          parent.append(el('span', 'json-key', JSON.stringify(key)), el('span', 'json-punct', ': '));
        }
        appendJSON(parent, v, indent + 1);
        if (i < entries.length - 1) parent.append(el('span', 'json-punct', ','));
        parent.append('\n');
      });
      parent.append(close, el('span', 'json-punct', isArray ? ']' : '}'));
      return;
    }
    const kind = typeof value === 'string' ? 'string' : typeof value === 'number' ? 'number' : 'constant';
    parent.append(el('span', `json-${kind}`, JSON.stringify(value)));
  }

  // "14:03:27.512" in local time.
  function formatTime(iso) {
    const date = new Date(iso);
    if (isNaN(date)) return iso;
    const two = n => String(n).padStart(2, '0');
    return `${two(date.getHours())}:${two(date.getMinutes())}:${two(date.getSeconds())}` +
      `.${String(date.getMilliseconds()).padStart(3, '0')}`;
  }

  // Adds `event` at the bottom; false when it's already shown.
  function show(event) {
    if (event.seq <= lastSeq) return false;
    lastSeq = event.seq;

    const item = el('article', 'event');
    const header = el('header');
    const time = el('time', 'time', formatTime(event.time));
    time.dateTime = event.time;
    header.append(time, el('span', 'type', event.type));
    if (event.sourceTab) {
      const source = el('span', 'source', `tab ${event.sourceTab.slice(0, 8)}`);
      source.title = event.sourceTab;
      header.append(source);
    }
    const payload = el('pre', 'payload');
    appendJSON(payload, event.payload || {}, 0);
    item.append(header, payload);

    log.append(item);
    empty.hidden = true;
    return true;
  }

  // Drops the oldest events over the limit, keeping what's in view in place:
  // they sit above it, so the page scrolls up by the height they took.
  function trim() {
    if (log.childElementCount <= MAX_EVENTS) return;
    const before = scroller.scrollHeight;
    while (log.childElementCount > MAX_EVENTS) log.firstElementChild.remove();
    scroller.scrollTop -= before - scroller.scrollHeight;
  }

  addEventListener('message', e => {
    // Deepscape posts into this window itself; ignore anything else.
    if (e.source !== window || !e.data || e.data.type !== 'event') return;
    const follow = atBottom();
    if (!show(e.data.event)) return;
    trim();
    if (follow) scroller.scrollTop = scroller.scrollHeight;
  });

  for (const event of window.EVENTS.events || []) show(event);
  scroller.scrollTop = scroller.scrollHeight;
})();
