# Memory-based Alerts and Suspension

Every browser and app tab runs its page in its own process, and that process holds its memory for
as long as the tab is open — a long-running web app can grow to gigabytes. Deepscape gives you ways
to reclaim it, and steps in on its own before the Mac runs out.

## Reload, Recycle and Suspend

Suppose a web app you keep open all day — a chat or a mail client — has grown to several gigabytes.
Reloading it doesn’t help: the page loads again, but in the same process, which keeps its memory.
**Recycle** (⌃⌘R) moves the page to a new process and puts it back where it was; the old process
ends and its memory goes back to the system. If you don’t need the tab for a while, **Suspend
Tab** ends its process altogether until you come back to it.

| Action | How | What happens to memory |
|---|---|---|
| **Reload** | ⌘R, or the tab menu | The page loads again in the same process. Frees nothing |
| **Recycle** | ⌃⌘R, or hold ⌃ on the tab menu’s **Reload** | The page moves to a fresh process and is put back where it was — scroll position, form input and back/forward history. Returns the old process’s memory to the system |
| **Suspend Tab** | Hold ⌃ on the tab menu’s **Close Tab** | The process ends and the tab shows a card with its address. Click it or press Enter to bring the page back where it left off |

An app tab that’s recycled or suspended starts afresh with its current settings.

A tab using the microphone or camera is never recycled or suspended, so a call can’t be dropped by
accident.

## Automatic suspension

Deepscape also suspends tabs on its own. It only ever picks a tab that has been **off screen for at
least a minute**, isn’t using the microphone, camera or playing sound, and has no program [running a
command in its page](../automation/control-socket.md#controlling-a-page). The tab’s card says why it
was suspended, so it doesn’t look crashed.

- **When memory runs critically low**, Deepscape suspends the largest such tabs, one at a time,
  until macOS reports that memory has recovered. Turn this off with **Settings → Memory → Suspend
  background tabs when memory runs low**.
- **When a tab grows past the per-tab limit** — **Settings → Memory → Memory limit per tab**, 5 GB
  by default — it’s suspended once it has been off screen for a minute. If you’re looking at it, you
  get a notification offering **Recycle** or **Suspend** instead. Turn this off with **Limit memory
  per tab**.
- **When macOS unloads a hidden tab’s page** to free memory, the tab stays suspended until you open
  it, rather than reloading straight away into a system that’s short of memory.

## Keeping the screen awake

While a tab has the microphone or camera live, the display doesn’t sleep, start the screensaver or
lock — for the whole call, even if you switch to another tab or app. A visible tab playing video
with sound keeps the screen on too. Tabs using the microphone, camera or audio show a small
activity icon, and a group shows the icons of everything inside it.

If a call has audio glitches, such as a buzz over Bluetooth headphones, try **Settings → Debug →
Downgrade microphone audio processing** (experimental), which turns off the browser’s echo
cancellation and noise suppression for newly opened tabs.

Next: [Session / Layout Config File Format](config-file-format.md)
