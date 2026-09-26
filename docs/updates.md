---
website-description: How Deepscape keeps itself up to date, and the update channels you can follow.
---

# Software Updates

Deepscape has a built-in updater that keeps the app current without going through the App
Store. It is intentionally minimal and fully in-house (no Sparkle or other third-party update
framework): updates are signed with an Ed25519 key and verified on-device with Apple's CryptoKit
before anything is installed.

## Checking for updates

Choose **Deepscape → Check for Updates…** from the menu bar. Deepscape then:

1. Contacts the release server and compares the latest published build with the one you're
   running.
2. If you're current, it says so — showing the same version details as the About window.
3. If a newer build exists, it downloads it (with a progress panel), verifies its signature,
   and offers **Install now** or **Cancel**.

Choosing **Install now** replaces the app in place and relaunches it on the new version. If the
app lives in a location your account can't write to (for example a standard, non-admin user, or a
system-managed `/Applications`), macOS shows its standard administrator prompt for the swap.

Updates are user-initiated only — Deepscape does not check or download in the background.

## Update channels

**Settings → Updates → Update channel** picks which release stream **Check for Updates…** follows:

- **Tip (latest)** — every release the moment it ships: the newest features and fixes, with the
  least testing.
- **Beta (vetted)** — hand-picked builds promoted from Tip once they’ve proven stable: fewer
  updates, more vetting.

The choice takes effect on the next check — no relaunch needed. Because a check only offers a
strictly newer build, switching to a channel whose latest build is older than what you’re running
reports “up to date” rather than downgrading.

## Downloads never pile up

The updater keeps a single cached copy (`~/Library/Caches/<bundle id>/Updates/Deepscape.zip`
plus its manifest). Each check overwrites it, so downloads don't accumulate. If you check again
for a version you've already downloaded, Deepscape skips the download and goes straight to the
install prompt.

---

## Publishing updates (maintainers)

See the **Release** and **Updates** sections of `CLAUDE.md` for the one-time key generation, the
`rclone`/R2 setup, and how `scripts/release.sh` signs and publishes each build.

`scripts/release.sh` publishes to the `tip` channel. To promote whatever `tip` currently
advertises to the `beta` channel, run `scripts/promote.sh`. Promotion is a pure republish — it
copies the versioned zip into the `beta/` folder and points a `beta` manifest at it, without
rebuilding or re-signing (the signature covers the zip bytes, so it survives the move).
