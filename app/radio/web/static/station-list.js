// <radio-station-list>: the Settings window's station list, a custom control of the
// settings schema (see deepscape://ui/settings.js). Its value is the stations, `{ name, url }`
// each, in order; adding, removing, reordering and typing report `change` with the new list.
// **Restore Built-in Stations** dispatches `restore`, which the page answers by replacing
// the stations (settings.js).
// A URL typed or pasted into a row is looked up (the app's `meta`, see meta.go): the row
// takes the URL trimmed to what identifies the station, the station's own name while the
// name field is empty or still holds the last name filled in, and a thumbnail.
(() => {
  const isPlayable = (url) => /^https?:\/\/[^/\s]+/i.test(url.trim());

  class RadioStationList extends HTMLElement {
    constructor() {
      super();
      // The stations as edited: `{ name, url }` as saved, plus what the lookup found —
      // `thumbnail`, and `filledName`, the name it last filled in.
      this._entries = [];
      // Each entry's row content, for a lookup to fill in.
      this._rows = new Map();
    }

    connectedCallback() {
      if (this._list) return;
      this._list = document.createElement('ds-list');
      this._list.setAttribute('item-label', 'station');
      this._list.renderItem = (entry) => this._row(entry);
      // The fields in the rows let their own `change` bubble through the list; only the
      // list's reports a move or removal.
      this._list.addEventListener('change', (e) => {
        if (e.target !== this._list) return;
        this._entries = this._list.value;
        this._emit();
      });

      // The field under the list adds a station, in the place a new row will appear.
      const adding = document.createElement('div');
      adding.className = 'row adding';
      adding.innerHTML = '<span class="add-icon" aria-hidden="true">+</span>';
      this._add = this._field('url', 'Paste a YouTube or stream URL to add a station', '');
      adding.appendChild(this._add);
      this._list.appendChild(adding);
      this._wireAdd();

      const restore = document.createElement('ds-button');
      restore.setAttribute('variant', 'quiet');
      restore.textContent = 'Restore Built-in Stations';
      restore.addEventListener('click', () => {
        if (confirm('Replace your stations with the built-in ones?')) {
          this.dispatchEvent(new CustomEvent('restore'));
        }
      });
      const actions = document.createElement('div');
      actions.className = 'actions';
      actions.appendChild(restore);

      this.append(this._list, actions);
      this._render();
    }

    get value() {
      return this._entries.map(({ name, url }) => ({ name, url }));
    }

    // Loaded rows only get their thumbnails looked up; their URLs and names stay as saved.
    set value(stations) {
      this._entries = (stations || []).map(({ name, url }) => ({ name, url }));
      this._render();
      for (const entry of this._entries) if (isPlayable(entry.url)) this._describe(entry, false);
    }

    _render() {
      if (!this._list) return;
      this._rows.clear();
      this._list.value = this._entries;
    }

    _emit() {
      this.dispatchEvent(new CustomEvent('change', { detail: this.value }));
    }

    _row(entry) {
      const content = document.createElement('div');
      content.className = 'station';

      const thumb = document.createElement('div');
      thumb.className = 'thumb';

      const name = this._field('name', 'Name', entry.name);
      name.addEventListener('input', () => {
        entry.name = name.value;
        this._emit();
      });

      const url = this._field('url', 'Paste a YouTube or stream URL', entry.url);
      let lookupTimer;
      const markInvalid = () => {
        url.classList.toggle('invalid', url.value.trim() !== '' && !isPlayable(url.value));
      };
      markInvalid();
      url.addEventListener('input', () => {
        entry.url = url.value;
        markInvalid();
        this._emit();
        clearTimeout(lookupTimer);
        if (isPlayable(url.value)) lookupTimer = setTimeout(() => this._describe(entry, true), 600);
      });
      url.addEventListener('change', () => {
        clearTimeout(lookupTimer);
        if (isPlayable(url.value)) this._describe(entry, true);
      });

      content.append(thumb, name, url);
      this._rows.set(entry, { thumb, name, url });
      this._showThumbnail(entry);
      return content;
    }

    _field(className, placeholder, value) {
      const field = document.createElement('input');
      field.type = 'text';
      field.className = className;
      field.placeholder = placeholder;
      field.value = value;
      field.spellcheck = false;
      return field;
    }

    _showThumbnail(entry) {
      const thumb = this._rows.get(entry)?.thumb;
      if (!thumb) return;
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

    // Looks the entry's URL up and shows what's found in its row. `tidy` also rewrites the
    // URL to its canonical form and fills in the name, for a URL the user just entered. A
    // lookup overtaken by a later edit of the URL is dropped.
    async _describe(entry, tidy) {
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
      entry.thumbnail = meta.thumbnail || '';
      this._showThumbnail(entry);
      if (!tidy) return;
      const row = this._rows.get(entry);
      let changed = false;
      if (meta.url && meta.url !== entry.url.trim()) {
        entry.url = meta.url;
        if (row) row.url.value = meta.url;
        changed = true;
      }
      const found = meta.author ? `${meta.author} / ${meta.title}` : meta.title;
      if (found && (!entry.name.trim() || entry.name === entry.filledName)) {
        entry.name = entry.filledName = found;
        if (row) row.name.value = found;
        changed = true;
      }
      if (changed) this._emit();
    }

    // A URL pasted, or typed and confirmed with Return or by leaving the field, becomes a
    // new row, which then looks itself up. The field empties and keeps the focus, ready for
    // the next one.
    _wireAdd() {
      const field = this._add;
      const add = () => {
        const url = field.value.trim();
        if (!url) return;
        if (!isPlayable(url)) {
          field.classList.add('invalid');
          return;
        }
        const entry = { name: '', url };
        this._entries.push(entry);
        this._render();
        field.value = '';
        this._emit();
        this._describe(entry, true);
      };
      field.addEventListener('keydown', (e) => {
        if (e.key === 'Enter') add();
      });
      field.addEventListener('change', add);
      // The pasted text lands in the field after the paste event.
      field.addEventListener('paste', () => setTimeout(add));
      field.addEventListener('input', () => field.classList.remove('invalid'));
    }
  }

  customElements.define('radio-station-list', RadioStationList);
})();
