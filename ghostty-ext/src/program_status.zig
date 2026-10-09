//! Program status reports (OSC 7501) for the embedding app.
//!
//! libghostty-vt hands these reports to its embedder, but the termio stream
//! handler behind `ghostty.h` drops them and leaves the support query
//! unanswered. `patches/0005-program-status.patch` routes them here instead,
//! and every valid report reaches the callback set through
//! `ghostty_deepscape_set_program_status_cb` (ext.zig) unfiltered: each state,
//! including `clear`, with every field. Keeping records and deciding what to
//! show is the app's job, as the protocol intends.
//!
//! The callback runs on the surface's IO thread with the terminal locked, so it
//! must copy what it keeps and must not call back into the surface.

const std = @import("std");
const terminal = @import("../terminal/main.zig");
const parser = @import("../terminal/osc/parsers/program_status.zig");
const EmbeddedSurface = @import("../apprt/embedded.zig").Surface;
const StreamHandler = @import("../termio/stream_handler.zig").StreamHandler;

const ProgramStatus = terminal.osc.Command.ProgramStatus;

/// One report; mirrors `ghostty_deepscape_program_status_s` in
/// ghostty_deepscape.h. Text the program didn't send is empty (len 0).
pub const Report = extern struct {
    state: u32,
    kind: u32,
    progress: i8,
    id: [*]const u8,
    id_len: usize,
    app: [*]const u8,
    app_len: usize,
    title: [*]const u8,
    title_len: usize,
    message: [*]const u8,
    message_len: usize,
};

pub const Callback = *const fn (*EmbeddedSurface, *const Report) callconv(.c) void;

/// Set once by the app, read on every surface's IO thread, hence atomic.
var callback: std.atomic.Value(?Callback) = .init(null);

pub fn setCallback(cb: ?Callback) void {
    callback.store(cb, .release);
}

/// Handle an OSC 7501 sequence from `handler`'s stream.
pub fn handle(handler: *StreamHandler, cmd: ProgramStatus) void {
    // Without a callback nothing reads reports, so the query stays unanswered
    // and programs don't send any (mirrors `stream_terminal.Handler`).
    const cb = callback.load(.acquire) orelse return;
    switch (cmd) {
        .query => |terminator| switch (terminator) {
            // The reply is fixed bytes; the protocol never echoes report
            // contents back to the program.
            inline else => |t| {
                handler.termio_mailbox.send(
                    .{ .write_stable = "\x1b]7501;?" ++ comptime t.string() },
                    handler.renderer_state.mutex,
                );
                handler.termio_messaged = true;
            },
        },
        .report => |report| deliver(handler, cb, report),
    }
}

/// A full reset (RIS) removes every record: report a `clear` without an id, as
/// libghostty-vt does before its reset callback.
pub fn fullReset(handler: *StreamHandler) void {
    const cb = callback.load(.acquire) orelse return;
    cb(surface(handler), &.{
        .state = @intCast(@intFromEnum(ProgramStatus.State.clear)),
        .kind = kind_none,
        .progress = -1,
        .id = "",
        .id_len = 0,
        .app = "",
        .app_len = 0,
        .title = "",
        .title_len = 0,
        .message = "",
        .message_len = 0,
    });
}

const kind_none: u32 = 0;

fn deliver(handler: *StreamHandler, cb: Callback, report: ProgramStatus.Report) void {
    // `title` and `msg` arrive base64-encoded; the parser already checked that
    // they decode to safe UTF-8 within these limits, so writing can't fail.
    var title_buf: [parser.max_title_bytes]u8 = undefined;
    var title: std.Io.Writer = .fixed(&title_buf);
    report.writeText(.title, &title) catch return;
    var message_buf: [parser.max_msg_bytes]u8 = undefined;
    var message: std.Io.Writer = .fixed(&message_buf);
    report.writeText(.msg, &message) catch return;

    const id = report.readOption(.id) orelse "";
    const app = report.readOption(.app) orelse "";
    cb(surface(handler), &.{
        .state = @intCast(@intFromEnum(report.state)),
        .kind = if (report.readOption(.kind)) |k| switch (k) {
            .permission => 1,
            .question => 2,
            .auth => 3,
        } else kind_none,
        .progress = if (report.readOption(.progress)) |p| @intCast(p) else -1,
        .id = id.ptr,
        .id_len = id.len,
        .app = app.ptr,
        .app_len = app.len,
        .title = title.buffered().ptr,
        .title_len = title.buffered().len,
        .message = message.buffered().ptr,
        .message_len = message.buffered().len,
    });
}

/// The embedded surface the app knows, behind the core surface that owns this
/// stream handler.
fn surface(handler: *StreamHandler) *EmbeddedSurface {
    return handler.surface_mailbox.surface.rt_surface;
}
