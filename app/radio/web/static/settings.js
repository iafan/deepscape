// The radio's Settings window: the station list and the stream volume, laid out by
// Deepscape's settings renderer (deepscape://ui/settings.js) from the app's schema
// (web/settings.json, which the app also takes defaults and ranges from), with the
// stations in this app's own control, <radio-station-list> (station-list.js). Edits save
// shortly after they stop; the app keeps them in settings.json beside its binary and pushes
// them to every open radio (see main.go).
(() => {
  const container = document.getElementById('settings');
  const saveState = document.createElement('ds-save-state');

  // MARK: Saving

  let settings;
  let saveTimer;
  function scheduleSave() {
    clearTimeout(saveTimer);
    saveTimer = setTimeout(save, 400);
  }

  async function save({ keepalive = false } = {}) {
    clearTimeout(saveTimer);
    saveTimer = undefined;
    try {
      const response = await fetch('../settings', {
        method: 'PUT',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(settings),
        keepalive,
      });
      if (!response.ok) throw new Error(await response.text());
      saveState.show('Saved');
    } catch (e) {
      saveState.show('Couldn’t save: ' + (e.message || e), { error: true });
    }
  }

  // An edit still waiting to save when the window closes is sent on the way out.
  addEventListener('pagehide', () => {
    if (saveTimer !== undefined) save({ keepalive: true });
  });

  // MARK: Restoring

  // The app restores the built-in stations itself (`"stations": null` in settings.json, so
  // the list tracks the app's), and answers with the settings that result.
  async function restore(form) {
    try {
      const response = await fetch('../settings', { method: 'DELETE' });
      if (!response.ok) throw new Error(await response.text());
      settings.stations = (await response.json()).stations;
      form.setValue('stations', settings.stations);
      saveState.show('Restored');
    } catch (e) {
      saveState.show('Couldn’t restore: ' + (e.message || e), { error: true });
    }
  }

  // The app pushes the stations to every tab after a save; this window already has them
  // and only keeps its URL in step with its args.
  addEventListener('message', (e) => {
    if (e.source !== window || !e.data || e.data.type !== 'settings') return;
    history.replaceState(history.state, '', '?' + e.data.query);
  });

  const getJSON = (url) => fetch(url).then((response) => {
    if (!response.ok) throw new Error(response.statusText);
    return response.json();
  });

  Promise.all([getJSON('../settings.json'), getJSON('../settings')])
    .then(([schema, loaded]) => {
      settings = { stations: loaded.stations || [], streamVolume: loaded.streamVolume };
      const form = dsRenderSettings(container, schema, {
        values: settings,
        onChange(key, value) {
          settings[key] = value;
          scheduleSave();
        },
      });
      form.control('stations').addEventListener('restore', () => restore(form));
      container.appendChild(saveState);
    })
    .catch((e) => {
      container.appendChild(saveState);
      saveState.show('Couldn’t load the settings: ' + (e.message || e), { error: true });
    });
})();
