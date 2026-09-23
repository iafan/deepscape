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

#ifdef __cplusplus
}
#endif

#endif  // GHOSTTY_DEEPSCAPE_H
