// Deepscape's additions to the libghostty C API, implemented in
// ghostty-ext/src/ext.zig. scripts/build-ghostty.mjs installs this header into
// GhosttyKit.xcframework and adds it to the GhosttyKit module, so Swift sees
// these through `import GhosttyKit` alongside ghostty.h.

#ifndef GHOSTTY_DEEPSCAPE_H
#define GHOSTTY_DEEPSCAPE_H

#include "ghostty.h"

#ifdef __cplusplus
extern "C" {
#endif

// Load config from an in-memory buffer in config-file syntax. `label` names the
// source in diagnostics and may be NULL. Relative paths are not expanded.
GHOSTTY_API void ghostty_config_load_string(ghostty_config_t,
                                            const char* str,
                                            uintptr_t len,
                                            const char* label);

// EXPERIMENTAL (patches/0002-experimental-renderer-health.patch).

// The experimental patches compiled into this library, comma-separated.
GHOSTTY_API const char* ghostty_deepscape_experimental(void);

// The display-link call a renderer is inside (display_link_call).
typedef enum {
  GHOSTTY_DEEPSCAPE_DISPLAY_LINK_NONE = 0,
  GHOSTTY_DEEPSCAPE_DISPLAY_LINK_STOP = 1,
  GHOSTTY_DEEPSCAPE_DISPLAY_LINK_SET_DISPLAY = 2,
  GHOSTTY_DEEPSCAPE_DISPLAY_LINK_START = 3,
} ghostty_deepscape_display_link_call_e;

// A snapshot of a surface's renderer health. Durations are uptime nanoseconds.
typedef struct {
  // The display-link call in progress (ghostty_deepscape_display_link_call_e),
  // the display it retargets to (SET_DISPLAY only), and how long it has run.
  uint32_t display_link_call;
  uint32_t display_link_display_id;
  uint64_t display_link_call_ns;
  // Completed display-link calls, and the slowest of them.
  uint64_t display_link_calls;
  uint64_t display_link_slowest_ns;
  // Messages waiting in the renderer's mailbox, out of its capacity. A full
  // mailbox blocks the next main-thread push to this surface.
  uint32_t mailbox_len;
  uint32_t mailbox_capacity;
  // Time since the renderer last drained its mailbox; 0 if it never has.
  uint64_t since_mailbox_drain_ns;
} ghostty_deepscape_renderer_health_s;

// Read a surface's renderer health without blocking, from any thread. The
// surface must stay alive for the duration of the call.
GHOSTTY_API ghostty_deepscape_renderer_health_s
ghostty_deepscape_renderer_health(ghostty_surface_t);

// EXPERIMENTAL (patches/0003-experimental-osc8-hover.patch).

// While a program captures the mouse, underline an OSC 8 hyperlink under the
// pointer and report it through GHOSTTY_ACTION_MOUSE_OVER_LINK on a plain hover,
// without the modifiers upstream requires. Clicks still go to the program.
// App-wide; off by default.
GHOSTTY_API void ghostty_deepscape_set_osc8_hover(bool enabled);

// Every link visible in a surface's viewport, for keyboard hint navigation:
// OSC 8 hyperlinks (target URI) and matches of the configured `link` regexes
// (matched text), regardless of modifiers or mouse capture. A regex match
// overlapping an OSC 8 link or an earlier match is left out.

typedef enum {
  GHOSTTY_DEEPSCAPE_LINK_OSC8 = 0,
  GHOSTTY_DEEPSCAPE_LINK_REGEX = 1,
} ghostty_deepscape_link_kind_e;

// One link. Cells are viewport coordinates, inclusive, in reading order: a
// soft-wrapped link ends on a later row than it starts.
typedef struct {
  uint32_t start_col;
  uint32_t start_row;
  uint32_t end_col;
  uint32_t end_row;
  uint32_t kind;  // ghostty_deepscape_link_kind_e
  const char* url;
  uintptr_t url_len;
} ghostty_deepscape_link_s;

// The links and the grid geometry to place them, in points: the cell at
// (col, row) has its top-left at (origin_x + col * cell_width,
// origin_y + row * cell_height) within the surface view.
typedef struct {
  ghostty_deepscape_link_s* links;
  uintptr_t len;
  double cell_width;
  double cell_height;
  double origin_x;
  double origin_y;
  void* _arena;  // owns every allocation; released by the free call
} ghostty_deepscape_links_s;

// Collect the viewport's links (empty on failure). Call from the main thread;
// it takes the surface's renderer lock briefly.
GHOSTTY_API ghostty_deepscape_links_s
ghostty_deepscape_viewport_links(ghostty_surface_t);

// Release a list returned by ghostty_deepscape_viewport_links.
GHOSTTY_API void ghostty_deepscape_viewport_links_free(ghostty_deepscape_links_s*);

#ifdef __cplusplus
}
#endif

#endif  // GHOSTTY_DEEPSCAPE_H
