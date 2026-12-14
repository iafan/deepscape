# Technical Topics

These pages look under the hood — useful when tuning Deepscape for a heavy workload, diagnosing a
problem, or scripting workspaces by hand.

## In this section

- [List of processes](processes.md) — what runs when Deepscape runs, and how to see it.
- [Memory-based alerts and suspension](memory.md) — how Deepscape keeps many tabs open without exhausting
  memory, and how to control it.
- [Session / layout config file format](config-file-format.md) — the JSON format shared by the session, exported layouts
  and project workspaces, field by field.

## Software updates

Deepscape updates itself, without the App Store and without third-party update frameworks. Choose
**Deepscape → Check for Updates…**: it compares the latest published build with yours, and if
there’s a newer one, downloads it with a progress panel, verifies its signature, and offers
**Install now**. Installing replaces the app in place and relaunches it; if your account can’t
write to the app’s folder, macOS asks for an administrator’s password.

Updates are checked only when you ask — Deepscape never checks or downloads in the background.
Every update is signed, and Deepscape refuses one whose signature doesn’t match.

**Settings → Updates → Update channel** picks which builds you get:

- **Beta** (the default) — builds promoted from Tip once they’ve proven stable: fewer updates,
  more vetting. The deepscape.org download is the latest Beta build.
- **Tip** — every release as soon as it ships.

Switching channels takes effect at the next check. A check only ever offers a newer build, so
switching to a channel whose latest build is older than yours reports that you’re up to date
rather than downgrading.

Only the latest download is kept, in `~/Library/Caches/`; checking again for a build you already
downloaded goes straight to the install prompt.

Next: [List of Processes](processes.md)
