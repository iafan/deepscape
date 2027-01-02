# Browser History and Permissions

## Deepscape’s database

`~/.deepscape/data.db3` is a SQLite database with a few small tables:

| Table | What it holds |
|---|---|
| `visits` | Address bar history: each address you went to, its page title, how many times you visited, and when |
| `permissions` | Your answer to each site that asked to show notifications |
| `synced_layouts` | For each [file a tab is kept in](../layouts/synced-tabs.md): which commands and pages may start by themselves, and the tab’s last ports |
| `https_downgraded_hosts` | Sites found to work only over plain http, so they aren’t retried over https for a while |

History records only the pages you go to yourself (see [Working in a browser](../browser/README.md)), and nothing from
privacy windows. To forget one page, pick it in the address bar’s suggestions with ↑ or ↓ and
press **fn-Delete**. To clear everything, quit Deepscape and delete the file — it’s recreated empty.

## Website data

Cookies, local storage, caches and sign-ins belong to WebKit and live in
`~/Library/WebKit/com.ittylab.Deepscape/`, shared by every regular browser tab. Privacy windows
use a separate session held only in memory (see [Privacy mode](../browser/privacy-mode.md)).

Passwords for HTTP sign-in prompts (the browser’s own sign-in form, not a website’s login page) are
saved in your macOS keychain, except in privacy windows.

## Permissions

| Permission | How it’s decided |
|---|---|
| **Notifications** | Each site asks once; your answer is remembered per site in `data.db3`. macOS separately asks once whether Deepscape may show banners |
| **Camera and microphone** | Allowed for every site. macOS asks once whether Deepscape may use them |
| **Files** | A site can read a file only after you pick it in an open panel, and write one only after you pick it in a save panel or confirm editing it |
| **Opening other apps** | Asked every time, never remembered |
| **Controlling Deepscape** | Each program asks every time it connects; never remembered (see [Letting programs control Deepscape](../automation/control-socket.md)) |

Next: [Session Log](session-log.md)
