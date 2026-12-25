# Privacy Mode

A privacy window keeps your browsing out of your regular session and off the disk. Open one with
**⌘⇧N** (**File → New Privacy Window**). A blank New Tab in a privacy window says **You are in
privacy mode.** above its Browser / Terminal choice.

## What stays private

Browser tabs in privacy windows share one throwaway session:

- No cookies, local storage, cache or saved sign-ins are written to disk, and nothing is shared
  with your regular tabs. A password you enter for a site’s HTTP sign-in is kept only until
  Deepscape quits.
- Pages you visit aren’t added to the address bar’s history.
- Privacy windows aren’t saved in the session, so they don’t come back on the next launch.

All privacy windows use the same session while Deepscape runs, so signing in from one privacy tab
carries over to another. Everything is discarded when Deepscape quits.

Private windows opened by a program through the [control socket](../automation/control-socket.md#private-windows)
don’t share this session: each program’s connection gets its own.

## Privacy stays with the tab

A tab opened in a privacy window stays private wherever it goes:

- A link opened in a new tab or window from a privacy tab stays private, and a pop-up from a
  privacy tab opens as a privacy window.
- A privacy tab dragged into a regular window stays private, and keeps its privacy badge.
- A layout opened or pasted in a privacy window opens as privacy tabs.
- Popping a privacy tab out with **<img src="/docs/user/images/leader-key.svg" alt="Leader key" height="16"> Enter** (the leader key, then Enter) or dragging it off its tab bar makes a privacy
  window.

Terminal tabs work the same in a privacy window as anywhere else.

Next: [Built-in Ad Blocking](ad-blocking.md)
