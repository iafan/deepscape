// The radio's Settings window: the station list and the stream volume, edited in place and
// saved as they change — typing and the volume slider after a short pause, adding, removing
// and reordering at once. The app keeps them in settings.json beside its binary and pushes
// them to every open radio (see main.go).
// A URL typed or pasted into a row is looked up (the app's `meta`, see meta.go): the row
// takes the URL trimmed to what identifies the station, the station's own name while the
// name field is empty or still holds the last name filled in, and a thumbnail.
(() => {
  const list = document.getElementById('stations');
  const saveState = document.getElementById('save-state');

  // The list as the user edits it, in order: `{ name, url }` per row, as saved, plus what
  // the lookup found — `thumbnail`, and `filledName`, the name it last filled in.
  let entries = [];
  // The volume direct streams play at, 0–100.
  let streamVolume = 100;
  const volumeSlider = document.getElementById('stream-volume');
  const volumeValue = document.getElementById('stream-volume-value');

  const isPlayable = (url) => /^https?:\/\/[^/\s]+/i.test(url.trim());

  // MARK: Saving

  let saveTimer;
  function scheduleSave() {
    clearTimeout(saveTimer);
    saveTimer = setTimeout(save, 400);
  }

  async function save() {
    clearTimeout(saveTimer);
    try {
      const response = await fetch('../settings', {
        method: 'PUT',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          stations: entries.map(({ name, url }) => ({ name, url })),
          streamVolume,
        }),
      });
      if (!response.ok) throw new Error(await response.text());
      showState('Saved');
    } catch (e) {
      showState('Couldn’t save: ' + (e.message || e), true);
    }
  }

  function showState(text, error = false) {
    saveState.textContent = text;
    saveState.classList.toggle('error', error);
  }

  // MARK: Rows

  const handleIcon = '<svg viewBox="0 0 10 14" fill="currentColor" aria-hidden="true">'
    + [2, 7, 12].map((y) => `<circle cx="2.5" cy="${y}" r="1.3"/><circle cx="7.5" cy="${y}" r="1.3"/>`).join('')
    + '</svg>';

  function render() {
    list.replaceChildren(...entries.map(row));
  }

  function row(entry) {
    const item = document.createElement('li');
    item.className = 'station';

    const handle = document.createElement('button');
    handle.className = 'handle';
    handle.title = 'Drag to move, or press ↑ ↓';
    handle.setAttribute('aria-label', 'Move station');
    handle.innerHTML = handleIcon;
    handle.addEventListener('pointerdown', (e) => startDrag(e, item));
    handle.addEventListener('keydown', (e) => {
      const step = e.key === 'ArrowUp' ? -1 : e.key === 'ArrowDown' ? 1 : 0;
      if (!step) return;
      e.preventDefault();
      move(indexOf(item), indexOf(item) + step);
      list.children[indexOf(entry)]?.querySelector('.handle').focus();
    });

    const thumb = document.createElement('div');
    thumb.className = 'thumb';

    const name = input('name', 'Name', entry.name, (value) => { entry.name = value; });
    let lookupTimer;
    const url = input('url', 'Paste a YouTube or stream URL', entry.url, (value) => {
      entry.url = value;
      url.classList.toggle('invalid', value.trim() !== '' && !isPlayable(value));
      clearTimeout(lookupTimer);
      if (isPlayable(value)) lookupTimer = setTimeout(() => describe(entry, true), 600);
    });
    url.classList.toggle('invalid', entry.url.trim() !== '' && !isPlayable(entry.url));
    url.addEventListener('change', () => {
      clearTimeout(lookupTimer);
      if (isPlayable(url.value)) describe(entry, true);
    });
    showThumbnail(thumb, entry);

    const remove = document.createElement('button');
    remove.className = 'remove';
    remove.title = 'Remove station';
    remove.setAttribute('aria-label', 'Remove station');
    remove.textContent = '×';
    remove.addEventListener('click', () => {
      entries.splice(indexOf(item), 1);
      render();
      save();
    });

    item.append(handle, thumb, name, url, remove);
    return item;
  }

  function showThumbnail(thumb, entry) {
    if (!entry.thumbnail) {
      thumb.replaceChildren();
      return;
    }
    const img = document.createElement('img');
    img.src = entry.thumbnail;
    img.alt = '';
    img.onerror = () => img.remove();
    thumb.replaceChildren(img);
  }

  // MARK: Lookup

  // Looks the entry's URL up and shows what's found in its row. `tidy` also rewrites the URL
  // to its canonical form and fills in the name, for a URL the user just entered; rows loaded
  // from the saved list only get their thumbnails. A lookup overtaken by a later edit of the
  // URL is dropped.
  async function describe(entry, tidy) {
    const asked = entry.url;
    let meta;
    try {
      const response = await fetch(`../meta?url=${encodeURIComponent(asked.trim())}`);
      if (!response.ok) return;
      meta = await response.json();
    } catch {
      return;
    }
    if (entry.url !== asked) return;
    const item = list.children[indexOf(entry)];
    entry.thumbnail = meta.thumbnail || '';
    if (item) showThumbnail(item.querySelector('.thumb'), entry);
    if (!tidy) return;
    let changed = false;
    if (meta.url && meta.url !== entry.url.trim()) {
      entry.url = meta.url;
      if (item) item.querySelector('input.url').value = meta.url;
      changed = true;
    }
    const found = meta.author ? `${meta.author} / ${meta.title}` : meta.title;
    if (found && (!entry.name.trim() || entry.name === entry.filledName)) {
      entry.name = entry.filledName = found;
      if (item) item.querySelector('input.name').value = found;
      changed = true;
    }
    if (changed) save();
  }

  function input(className, placeholder, value, onChange) {
    const field = document.createElement('input');
    field.type = 'text';
    field.className = className;
    field.placeholder = placeholder;
    field.value = value;
    field.spellcheck = false;
    field.addEventListener('input', () => {
      onChange(field.value);
      scheduleSave();
    });
    return field;
  }

  // A row's position, by its element or its entry.
  function indexOf(itemOrEntry) {
    return itemOrEntry instanceof Element
      ? [...list.children].indexOf(itemOrEntry)
      : entries.indexOf(itemOrEntry);
  }

  function move(from, to) {
    if (to < 0 || to >= entries.length || from === to) return;
    const [entry] = entries.splice(from, 1);
    entries.splice(to, 0, entry);
    render();
    save();
  }

  // MARK: Dragging

  // The handle drags its row: the row follows the pointer, and the rows it passes make way.
  // The new order is saved on release.
  function startDrag(e, item) {
    if (e.button !== 0) return;
    e.preventDefault();
    const handle = e.currentTarget;
    handle.setPointerCapture(e.pointerId);
    const from = indexOf(item);
    const startY = e.clientY;
    item.classList.add('dragging');

    // How far reflows have moved the row from where the drag started, so the transform
    // keeps it under the pointer.
    let reflow = 0;
    const onMove = (event) => {
      item.style.transform = `translateY(${event.clientY - startY - reflow}px)`;
      // The row goes before the first other row whose middle is below the pointer.
      const anchor = [...list.children].find((other) => {
        if (other === item) return false;
        const box = other.getBoundingClientRect();
        return event.clientY < box.top + box.height / 2;
      }) || null;
      if (item.nextElementSibling === anchor) return;
      const top = item.getBoundingClientRect().top;
      list.insertBefore(item, anchor);
      reflow += item.getBoundingClientRect().top - top;
      item.style.transform = `translateY(${event.clientY - startY - reflow}px)`;
    };

    const onUp = () => {
      handle.removeEventListener('pointermove', onMove);
      handle.removeEventListener('pointerup', onUp);
      handle.removeEventListener('pointercancel', onUp);
      item.classList.remove('dragging');
      item.style.transform = '';
      const to = indexOf(item);
      if (to !== from) {
        const [entry] = entries.splice(from, 1);
        entries.splice(to, 0, entry);
        save();
      }
    };

    handle.addEventListener('pointermove', onMove);
    handle.addEventListener('pointerup', onUp);
    handle.addEventListener('pointercancel', onUp);
  }

  // MARK: Actions

  // The field under the list adds a station: a URL pasted, or typed and confirmed with
  // Return or by leaving the field, becomes a new row, which then looks itself up. The field
  // empties and keeps the focus, ready for the next one.
  const addField = document.getElementById('add');

  function addStation() {
    const url = addField.value.trim();
    if (!url) return;
    if (!isPlayable(url)) {
      addField.classList.add('invalid');
      return;
    }
    const entry = { name: '', url };
    entries.push(entry);
    render();
    addField.value = '';
    save();
    describe(entry, true);
  }

  addField.addEventListener('keydown', (e) => {
    if (e.key === 'Enter') addStation();
  });
  addField.addEventListener('change', addStation);
  // The pasted text lands in the field after the paste event.
  addField.addEventListener('paste', () => setTimeout(addStation));
  addField.addEventListener('input', () => addField.classList.remove('invalid'));

  document.getElementById('reset').addEventListener('click', async () => {
    if (!confirm('Replace your stations with the built-in ones?')) return;
    try {
      const response = await fetch('../settings', { method: 'DELETE' });
      if (!response.ok) throw new Error(await response.text());
      entries = (await response.json()).stations;
      render();
      for (const entry of entries) describe(entry, false);
      showState('Restored');
    } catch (e) {
      showState('Couldn’t restore: ' + (e.message || e), true);
    }
  });

  // MARK: Volume

  function showVolume(volume) {
    streamVolume = typeof volume === 'number' ? volume : 100;
    volumeSlider.value = streamVolume;
    volumeValue.textContent = `${streamVolume}%`;
  }

  // Saved while the slider moves, so a stream playing in a radio window follows it.
  volumeSlider.addEventListener('input', () => {
    showVolume(Number(volumeSlider.value));
    scheduleSave();
  });

  // The app pushes the stations to every tab after a save; this window already has them
  // and only keeps its URL in step with its args.
  addEventListener('message', (e) => {
    if (e.source !== window || !e.data || e.data.type !== 'settings') return;
    history.replaceState(history.state, '', '?' + e.data.query);
  });

  fetch('../settings')
    .then((response) => response.json())
    .then((settings) => {
      entries = settings.stations || [];
      showVolume(settings.streamVolume);
      render();
      for (const entry of entries) if (isPlayable(entry.url)) describe(entry, false);
    })
    .catch((e) => showState('Couldn’t load the stations: ' + (e.message || e), true));
})();
