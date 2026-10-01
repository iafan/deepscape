//! EXPERIMENTAL — OSC 8 hyperlinks under the pointer while a program captures
//! the mouse.
//!
//! Upstream looks for links only when mouse reporting is off, or while Shift
//! takes the mouse back from the program, and an OSC 8 link only with Cmd/Ctrl
//! held. A full-screen program that captures the mouse (Claude Code, for one)
//! often makes its own hyperlinks clickable with a plain click, which gives no
//! hint of where they lead. With this on,
//! `patches/0003-experimental-osc8-hover.patch` has such a program's OSC 8
//! links underlined, the pointer a hand, and their address reported through
//! `mouse_over_link` on a plain hover. Clicks are untouched: opening a link
//! still requires the modifiers, so a plain click goes to the program.
//!
//! Set from Deepscape's settings through `ghostty_deepscape_set_osc8_hover`
//! (ext.zig); read on the surface and renderer threads, hence atomic.

const std = @import("std");

var enabled: std.atomic.Value(bool) = .init(false);

pub fn setEnabled(value: bool) void {
    enabled.store(value, .monotonic);
}

/// Whether hovering an OSC 8 link in a program that captures the mouse
/// previews it without modifiers. `mouse_event` is the terminal's mouse
/// reporting mode (`terminal.Terminal.flags.mouse_event`); `.none` means no
/// program has the mouse, where upstream's own rules already apply.
pub fn active(mouse_event: anytype) bool {
    return enabled.load(.monotonic) and mouse_event != .none;
}
