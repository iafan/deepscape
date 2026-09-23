//! Deepscape's additions to the libghostty C API.
//!
//! Upstream only adds C APIs the Ghostty macOS app itself needs, so these live
//! in Deepscape's overlay. `scripts/build-ghostty.mjs` copies this directory to
//! `ghostty/src/deepscape/` and patches `src/main_c.zig` to reference this file,
//! which is what makes the `export fn`s below part of the library.
//!
//! Stick to Ghostty's public (`pub`) Zig APIs here so the overlay needs no
//! patches to upstream beyond that one import. Declarations for every export
//! live in `ghostty-ext/include/ghostty_deepscape.h`.

const std = @import("std");
const global = @import("../global.zig");
const cli = @import("../cli.zig");
const Config = @import("../config.zig").Config;

const log = std.log.scoped(.deepscape_ext);

/// Load configuration from an in-memory buffer in config-file syntax, the
/// in-memory counterpart of `ghostty_config_load_file`. `label` names the
/// source in diagnostics (it may be null).
///
/// Relative paths in the buffer (e.g. `config-file`) are not expanded: that
/// step (`Config.expandPaths`) is private upstream and needs a base directory
/// a buffer doesn't have, so callers must write absolute paths.
export fn ghostty_config_load_string(
    self: *Config,
    str: [*]const u8,
    len: usize,
    label: ?[*:0]const u8,
) void {
    loadString(self, global.alloc(), str[0..len], if (label) |l| std.mem.span(l) else "") catch |err| {
        log.err("error loading config from string err={}", .{err});
    };
}

fn loadString(self: *Config, alloc: std.mem.Allocator, data: []const u8, label: []const u8) !void {
    var reader: std.Io.Reader = .fixed(data);
    var iter: cli.args.LineIterator = .{ .r = &reader, .filepath = label };
    try self.loadIter(alloc, &iter);
}
