//! Every link visible in a surface's viewport, for Deepscape's keyboard hint
//! navigation: it labels each link on screen and opens the one whose label is
//! typed, without the pointer.
//!
//! Upstream only finds a link at one position (`Surface.linkAtPos`, for hover
//! and click), so this walks the whole viewport for the same two kinds:
//!
//!   - OSC 8 hyperlinks: runs of cells carrying the same URI, joined across a
//!     soft wrap. The URI is the link's target, whatever its visible text.
//!   - Matches of the configured `link` regexes (`link-url` among them) over
//!     the viewport's text, line by line as `Surface.linkAtPos` searches it.
//!     A match overlapping an OSC 8 link, or an earlier match, is dropped,
//!     since that text already has a link.
//!
//! Modifiers and mouse capture are ignored: a hint opens the link natively,
//! so it works in a program that has taken the mouse too.

const std = @import("std");
const Allocator = std.mem.Allocator;
const global = @import("../global.zig");
const terminal = @import("../terminal/main.zig");
const CoreSurface = @import("../Surface.zig");

pub const Kind = enum(u32) {
    osc8 = 0,
    regex = 1,
};

/// One link; mirrors `ghostty_deepscape_link_s` in ghostty_deepscape.h.
/// Cells are viewport coordinates, inclusive, in reading order: a link that
/// soft-wraps ends on a later row than it starts.
pub const Link = extern struct {
    start_col: u32,
    start_row: u32,
    end_col: u32,
    end_row: u32,
    kind: Kind,
    url: [*:0]const u8,
    url_len: usize,
};

/// The links plus the grid geometry to place them, in points (unscaled), so
/// the caller needn't repeat the padding math; mirrors
/// `ghostty_deepscape_links_s`. `arena` owns every allocation and is released
/// by `free`.
pub const List = extern struct {
    links: ?[*]Link,
    len: usize,
    cell_width: f64,
    cell_height: f64,
    origin_x: f64,
    origin_y: f64,
    arena: ?*anyopaque,
};

pub const empty: List = .{
    .links = null,
    .len = 0,
    .cell_width = 0,
    .cell_height = 0,
    .origin_x = 0,
    .origin_y = 0,
    .arena = null,
};

pub fn collect(core: *CoreSurface, content_scale_x: f64, content_scale_y: f64) !List {
    const gpa = global.alloc();
    const arena = try gpa.create(std.heap.ArenaAllocator);
    arena.* = .init(gpa);
    errdefer {
        arena.deinit();
        gpa.destroy(arena);
    }
    const alloc = arena.allocator();

    var links: std.ArrayList(Link) = .empty;
    {
        core.renderer_state.mutex.lockUncancelable(global.io());
        defer core.renderer_state.mutex.unlock(global.io());

        const screen: *terminal.Screen = core.renderer_state.terminal.screens.active;
        const cols: u32 = @intCast(screen.pages.cols);
        const rows: u32 = @intCast(screen.pages.rows);

        // Cells already claimed by a link, indexed `row * cols + col`.
        var taken = try std.DynamicBitSetUnmanaged.initEmpty(gpa, cols * rows);
        defer taken.deinit(gpa);

        if (core.config.link_osc8) try collectOsc8(alloc, screen, cols, rows, &links, &taken);
        try collectRegex(alloc, gpa, core, screen, cols, rows, &links, &taken);
    }

    return .{
        .links = if (links.items.len == 0) null else links.items.ptr,
        .len = links.items.len,
        .cell_width = @as(f64, @floatFromInt(core.size.cell.width)) / content_scale_x,
        .cell_height = @as(f64, @floatFromInt(core.size.cell.height)) / content_scale_y,
        .origin_x = @as(f64, @floatFromInt(core.size.padding.left)) / content_scale_x,
        .origin_y = @as(f64, @floatFromInt(core.size.padding.top)) / content_scale_y,
        .arena = arena,
    };
}

pub fn free(list: *List) void {
    const ptr = list.arena orelse return;
    const arena: *std.heap.ArenaAllocator = @ptrCast(@alignCast(ptr));
    arena.deinit();
    global.alloc().destroy(arena);
    list.* = empty;
}

/// OSC 8 runs, in reading order. A run continues while consecutive cells
/// carry the same URI, across a row only when the row soft-wraps; a wide
/// character's spacer cell carries no hyperlink of its own, so it extends the
/// run it sits in. Requires the renderer state mutex.
fn collectOsc8(
    alloc: Allocator,
    screen: *terminal.Screen,
    cols: u32,
    rows: u32,
    links: *std.ArrayList(Link),
    taken: *std.DynamicBitSetUnmanaged,
) !void {
    // The link the previous cell belongs to, if any.
    var run: ?usize = null;
    var prev_wrapped = false;
    var y: u32 = 0;
    while (y < rows) : (y += 1) {
        if (!prev_wrapped) run = null;
        const row_pin = screen.pages.pin(.{ .viewport = .{ .x = 0, .y = y } }) orelse {
            run = null;
            prev_wrapped = false;
            continue;
        };
        const row = row_pin.rowAndCell().row;
        prev_wrapped = row.wrap;
        if (!row.hyperlink) {
            run = null;
            continue;
        }

        const page = row_pin.node.page();
        const cells = row_pin.cells(.all);
        for (cells, 0..) |*cell, xi| {
            const x: u32 = @intCast(xi);
            if (cell.wide == .spacer_tail or cell.wide == .spacer_head) {
                if (run) |i| extend(&links.items[i], x, y, cols, taken);
                continue;
            }
            const uri = uri: {
                if (!cell.hyperlink) break :uri null;
                const id = page.lookupHyperlink(cell) orelse break :uri null;
                break :uri page.hyperlink_set.get(page.memory, id).uri.slice(page.memory);
            } orelse {
                run = null;
                continue;
            };

            if (run) |i| {
                const link = &links.items[i];
                if (std.mem.eql(u8, link.url[0..link.url_len], uri)) {
                    extend(link, x, y, cols, taken);
                    continue;
                }
            }

            const url = try alloc.dupeZ(u8, uri);
            try links.append(alloc, .{
                .start_col = x,
                .start_row = y,
                .end_col = x,
                .end_row = y,
                .kind = .osc8,
                .url = url.ptr,
                .url_len = url.len,
            });
            taken.set(y * cols + x);
            run = links.items.len - 1;
        }
    }
}

fn extend(link: *Link, x: u32, y: u32, cols: u32, taken: *std.DynamicBitSetUnmanaged) void {
    link.end_col = x;
    link.end_row = y;
    taken.set(y * cols + x);
}

/// Matches of the surface's `open` link regexes over the viewport text, one
/// line at a time — a soft-wrapped run of rows is one line — as
/// `Surface.linkAtPos` searches. Each search has a fixed backtracking budget
/// (`StringMap.SearchIterator`) and an overrun ends the iteration silently;
/// searched as one string, a screenful of link-free prose between two links
/// exhausts it and every link below is lost. Requires the renderer state
/// mutex.
fn collectRegex(
    alloc: Allocator,
    gpa: Allocator,
    core: *CoreSurface,
    screen: *terminal.Screen,
    cols: u32,
    rows: u32,
    links: *std.ArrayList(Link),
    taken: *std.DynamicBitSetUnmanaged,
) !void {
    if (core.config.links.len == 0) return;
    var y: u32 = 0;
    while (y < rows) {
        const first_row = y;
        while (y + 1 < rows) : (y += 1) {
            const pin = screen.pages.pin(.{ .viewport = .{ .x = 0, .y = y } }) orelse break;
            if (!pin.rowAndCell().row.wrap) break;
        }
        const last_row = y;
        y += 1;

        const start = screen.pages.pin(.{ .viewport = .{ .x = 0, .y = first_row } }) orelse continue;
        const end = screen.pages.pin(.{ .viewport = .{ .x = @intCast(cols - 1), .y = last_row } }) orelse continue;
        try collectRegexInLine(alloc, gpa, core, screen, cols, start, end, links, taken);
    }
}

/// The regex matches in one line, from `start_pin` to `end_pin`.
fn collectRegexInLine(
    alloc: Allocator,
    gpa: Allocator,
    core: *CoreSurface,
    screen: *terminal.Screen,
    cols: u32,
    start_pin: terminal.Pin,
    end_pin: terminal.Pin,
    links: *std.ArrayList(Link),
    taken: *std.DynamicBitSetUnmanaged,
) !void {
    const strmap = try screen.selectionStringMap(gpa, .{
        .sel = terminal.Selection.init(start_pin, end_pin, false),
        .trim = false,
    });
    defer strmap.deinit(gpa);

    // Every branch of the URL regex (`config/url.zig`) needs a `:` (a
    // scheme) or a `/` (a path), so a line with neither can't match. It's
    // the only `link` regex, since upstream's `link` option can't be set;
    // skipping such lines roughly halves the scan of a screen of prose.
    if (std.mem.indexOfAny(u8, strmap.string, "/:") == null) return;

    for (core.config.links) |link| {
        if (link.action != .open) continue;
        var it = strmap.searchIterator(link.regex);
        while (try it.next()) |m| {
            var match = m;
            defer match.deinit();
            const sel = match.selection();
            const start = (screen.pages.pointFromPin(.viewport, sel.start()) orelse continue).coord();
            const end = (screen.pages.pointFromPin(.viewport, sel.end()) orelse continue).coord();
            const start_x: u32 = start.x;
            const start_y: u32 = @intCast(start.y);
            const end_x: u32 = end.x;
            const end_y: u32 = @intCast(end.y);
            const first = start_y * cols + start_x;
            const last = end_y * cols + end_x;
            if (last < first) continue;

            const overlaps = for (first..last + 1) |i| {
                if (taken.isSet(i)) break true;
            } else false;
            if (overlaps) continue;
            taken.setRangeValue(.{ .start = first, .end = last + 1 }, true);

            const from = match.offset + @as(usize, @intCast(match.region.starts()[0]));
            const to = match.offset + @as(usize, @intCast(match.region.ends()[0]));
            const url = try alloc.dupeZ(u8, strmap.string[from..to]);
            try links.append(alloc, .{
                .start_col = start_x,
                .start_row = start_y,
                .end_col = end_x,
                .end_row = end_y,
                .kind = .regex,
                .url = url.ptr,
                .url_len = url.len,
            });
        }
    }
}
