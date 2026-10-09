//! Deepscape's additions to the libghostty C API.
//!
//! Upstream only adds C APIs the Ghostty macOS app itself needs, so these live
//! in Deepscape's overlay. `scripts/build-ghostty.mjs` copies this directory to
//! `ghostty/src/deepscape/` and patches `src/main_c.zig` to reference this file,
//! which is what makes the `export fn`s below part of the library.
//!
//! Stick to Ghostty's public (`pub`) Zig APIs here so the overlay needs as few
//! patches to upstream as possible. The exceptions are exports backed by a
//! patch: renderer-health reads state that
//! `0002-experimental-renderer-health.patch` adds, osc8-hover sets a switch
//! `0003-experimental-osc8-hover.patch` reads, and program-status sets the
//! callback `0005-program-status.patch` calls. Declarations for every export
//! live in `ghostty-ext/include/ghostty_deepscape.h`.

const std = @import("std");
const global = @import("../global.zig");
const cli = @import("../cli.zig");
const Config = @import("../config.zig").Config;
const EmbeddedSurface = @import("../apprt/embedded.zig").Surface;
const renderer_health = @import("renderer_health.zig");
const osc8_hover = @import("osc8_hover.zig");
const viewport_links = @import("viewport_links.zig");
const program_status = @import("program_status.zig");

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

/// The experimental patches compiled into this library, comma-separated, so a
/// session log records which instrumented build produced it.
export fn ghostty_deepscape_experimental() [*:0]const u8 {
    return "renderer-health,osc8-hover";
}

/// EXPERIMENTAL: preview OSC 8 hyperlinks on a plain hover while a program
/// captures the mouse (see osc8_hover.zig). Off until Deepscape turns it on.
export fn ghostty_deepscape_set_osc8_hover(enabled: bool) void {
    osc8_hover.setEnabled(enabled);
}

/// Receive every program status report (OSC 7501) from every surface, and
/// answer programs' support query while set (see program_status.zig). Null
/// stops both.
export fn ghostty_deepscape_set_program_status_cb(cb: ?program_status.Callback) void {
    program_status.setCallback(cb);
}

/// Every link visible in the surface's viewport, with the grid geometry to
/// place them (see viewport_links.zig). Release it with
/// `ghostty_deepscape_viewport_links_free`; on failure the list is empty.
export fn ghostty_deepscape_viewport_links(surface: *EmbeddedSurface) viewport_links.List {
    const scale = surface.getContentScale() catch return viewport_links.empty;
    return viewport_links.collect(&surface.core_surface, scale.x, scale.y) catch |err| {
        log.err("error collecting viewport links err={}", .{err});
        return viewport_links.empty;
    };
}

export fn ghostty_deepscape_viewport_links_free(list: *viewport_links.List) void {
    viewport_links.free(list);
}

/// A snapshot of a surface's renderer health; mirrors
/// `ghostty_deepscape_renderer_health_s` in ghostty_deepscape.h.
const RendererHealthC = extern struct {
    display_link_call: u32,
    display_link_display_id: u32,
    display_link_call_ns: u64,
    display_link_calls: u64,
    display_link_slowest_ns: u64,
    mailbox_len: u32,
    mailbox_capacity: u32,
    since_mailbox_drain_ns: u64,
};

/// EXPERIMENTAL: report a surface's renderer health without blocking, from any
/// thread (see renderer_health.zig). The caller must keep the surface alive for
/// the duration of the call.
export fn ghostty_deepscape_renderer_health(surface: *EmbeddedSurface) RendererHealthC {
    const core = &surface.core_surface;
    const health = &core.renderer.deepscape_health;
    const now = renderer_health.now();

    const call = health.call.load(.acquire);
    const idle = call == @intFromEnum(renderer_health.Call.none);
    const started = health.call_started.load(.monotonic);
    const last_drain = health.last_drain.load(.monotonic);

    // The queue's length is guarded by its mutex, which a wedged producer may
    // be holding while it waits; read the word unlocked instead. A torn or
    // stale value only skews one diagnostic sample.
    const mailbox = core.renderer_thread.mailbox;
    const len = @atomicLoad(@TypeOf(mailbox.len), &mailbox.len, .monotonic);

    return .{
        .display_link_call = call,
        .display_link_display_id = if (idle) 0 else health.call_display.load(.monotonic),
        .display_link_call_ns = if (idle) 0 else now -| started,
        .display_link_calls = health.calls.load(.monotonic),
        .display_link_slowest_ns = health.slowest_call.load(.monotonic),
        .mailbox_len = len,
        .mailbox_capacity = @typeInfo(@TypeOf(mailbox.data)).array.len,
        .since_mailbox_drain_ns = if (last_drain == 0) 0 else now -| last_drain,
    };
}
