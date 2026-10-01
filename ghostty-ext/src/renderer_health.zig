//! EXPERIMENTAL — per-renderer health counters for Deepscape's terminal watchdog.
//!
//! Upstream's renderer can wedge forever inside `CVDisplayLinkStop`
//! (ghostty-org/ghostty#14150). The surface then stops drawing, and once its
//! 64-slot mailbox fills, the next blocking push from the main thread
//! (`ghostty_surface_set_size`, `_set_focus`, …) freezes the whole app.
//! `patches/0002-experimental-renderer-health.patch` gives every renderer a
//! `RendererHealth`, brackets its display-link calls with `begin`/`end` and
//! stamps each mailbox drain, so `ghostty_deepscape_renderer_health`
//! (ext.zig) can report a wedge from another thread while it is happening.
//!
//! Every field is an atomic written by the thread making the call and read by
//! the watchdog. Nothing here takes a lock, so a reader can never block behind
//! a wedged renderer.
//!
//! See docs/internal/libghostty-deadlock-issue.md.

const std = @import("std");
const builtin = @import("builtin");

/// The display-link call a renderer is inside, as reported over the C API.
pub const Call = enum(u32) {
    none = 0,
    stop = 1,
    set_display = 2,
    start = 3,
};

pub const RendererHealth = struct {
    /// The display-link call in progress (`Call`), `.none` between calls.
    /// Stored last by `begin` (release) so a reader that sees a call also
    /// sees its start time and display.
    call: std.atomic.Value(u32) = .init(@intFromEnum(Call.none)),
    /// `now()` when the in-progress call began.
    call_started: std.atomic.Value(u64) = .init(0),
    /// The display a `.set_display` call retargets to; 0 for other calls.
    call_display: std.atomic.Value(u32) = .init(0),
    /// Completed display-link calls, and the longest of them in ns.
    calls: std.atomic.Value(u64) = .init(0),
    slowest_call: std.atomic.Value(u64) = .init(0),
    /// `now()` when the renderer thread last drained its mailbox; 0 if never.
    last_drain: std.atomic.Value(u64) = .init(0),

    pub fn begin(self: *RendererHealth, call: Call, display: u32) void {
        self.call_display.store(display, .monotonic);
        self.call_started.store(now(), .monotonic);
        self.call.store(@intFromEnum(call), .release);
    }

    pub fn end(self: *RendererHealth) void {
        const elapsed = now() -| self.call_started.load(.monotonic);
        self.call.store(@intFromEnum(Call.none), .release);
        _ = self.calls.fetchAdd(1, .monotonic);
        _ = self.slowest_call.fetchMax(elapsed, .monotonic);
    }

    pub fn noteDrain(self: *RendererHealth) void {
        self.last_drain.store(now(), .monotonic);
    }
};

/// Nanoseconds of system uptime. CLOCK_UPTIME_RAW doesn't advance while the
/// machine sleeps, so a call that merely spans a sleep doesn't read as stuck.
pub fn now() u64 {
    if (comptime !builtin.os.tag.isDarwin()) return 0;
    return clock_gettime_nsec_np(@intFromEnum(std.c.CLOCK.UPTIME_RAW));
}

extern "c" fn clock_gettime_nsec_np(clock_id: c_uint) u64;
