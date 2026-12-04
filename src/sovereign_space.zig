//! sovereign_space.zig — 100% Pure Zig HTTP/1.1 Range Server + Persistent motion_ui.exe Daemon + FFmpeg/AI Pipeline
//! Replaces serve_range.py completely (0% Python).
const std = @import("std");

const WORKSPACE = "c:\\Users\\BASEMENT_ADMIN\\sovereign_studio\\workspaces\\interactions";
const MOTION_UI_EXE = "E:\\interactions_models\\out_bin\\bin\\motion_ui.exe";
const SUBS_CMD = "E:\\interactions_models\\kit-1202\\subs.cmd";
const OUT_ROOT = "E:\\interactions_models\\out";
const DEFAULT_WEB_DIR = "E:\\interactions_models\\out_bin\\web_studio";
const LIVE_BMP = "E:\\interactions_models\\out_bin\\web_studio\\live_frame.bmp";
const BRAND_LOGO = "E:\\interactions_models\\out_bin\\web_studio\\brand_logo.png";

const REPORTER_SUB_INDICES = [_]usize{ 0, 1, 4, 11, 13, 14, 15 };

fn isReporterIdx(idx: usize) bool {
    for (REPORTER_SUB_INDICES) |r| {
        if (r == idx) return true;
    }
    return false;
}

const ServerState = struct {
    io: std.Io,
    gpa: std.mem.Allocator,
    web_dir: []const u8,
    state_mu: std.Io.Mutex = .init,
    daemon_mu: std.Io.Mutex = .init,

    comp_path_buf: [512]u8 = @splat(0),
    comp_path_len: usize = 0,
    bg_mp4_buf: [512]u8 = @splat(0),
    bg_mp4_len: usize = 0,
    final_mp4_buf: [512]u8 = @splat(0),
    final_mp4_len: usize = 0,
    web_mp4_buf: [128]u8 = @splat(0),
    web_mp4_len: usize = 0,

    logo_enabled: bool = true,
    logo_align_buf: [16]u8 = @splat(0),
    logo_align_len: usize = 0,
    logo_path_buf: [512]u8 = @splat(0),
    logo_path_len: usize = 0,
    logo_rev: u64 = 0,
    logo_y: i32 = 76,
    logo_h: i32 = 76,

    ffmpeg_ok: bool = false,
    daemon_child: ?std.process.Child = null,

    fn initDefaults(self: *ServerState) void {
        self.setSlice(&self.comp_path_buf, &self.comp_path_len, WORKSPACE ++ "\\out\\img9913\\img9913_final.comp.json");
        self.setSlice(&self.bg_mp4_buf, &self.bg_mp4_len, "E:/interactions_models/out/img9913_edited.mp4");
        self.setSlice(&self.final_mp4_buf, &self.final_mp4_len, "E:/interactions_models/out/img9913_final.mp4");
        self.setSlice(&self.web_mp4_buf, &self.web_mp4_len, "img9913_final.mp4");
        self.setSlice(&self.logo_align_buf, &self.logo_align_len, "center");
        self.setSlice(&self.logo_path_buf, &self.logo_path_len, BRAND_LOGO);
    }

    fn setSlice(_: *ServerState, buf: anytype, len: *usize, s: []const u8) void {
        const n = @min(s.len, buf.len);
        @memcpy(buf[0..n], s[0..n]);
        len.* = n;
    }

    fn compPath(self: *const ServerState) []const u8 {
        return self.comp_path_buf[0..self.comp_path_len];
    }
    fn bgMp4(self: *const ServerState) []const u8 {
        return self.bg_mp4_buf[0..self.bg_mp4_len];
    }
    fn finalMp4(self: *const ServerState) []const u8 {
        return self.final_mp4_buf[0..self.final_mp4_len];
    }
    fn webMp4(self: *const ServerState) []const u8 {
        return self.web_mp4_buf[0..self.web_mp4_len];
    }
    fn logoAlign(self: *const ServerState) []const u8 {
        return self.logo_align_buf[0..self.logo_align_len];
    }
    fn logoPath(self: *const ServerState) []const u8 {
        return self.logo_path_buf[0..self.logo_path_len];
    }

    fn ensureDaemonLocked(self: *ServerState) !void {
        if (self.daemon_child != null) return;
        var child = try std.process.spawn(self.io, .{
            .argv = &.{ MOTION_UI_EXE, "--daemon" },
            .cwd = .{ .path = WORKSPACE },
            .stdin = .pipe,
            .stdout = .pipe,
            .stderr = .ignore,
            .create_no_window = true,
        });
        var line_buf: [256]u8 = undefined;
        const ready = try readLineFromFile(child.stdout.?, self.io, &line_buf);
        const trimmed = std.mem.trim(u8, ready, " \r\n\t");
        if (!std.mem.eql(u8, trimmed, "READY")) {
            child.kill(self.io);
            return error.DaemonNotReady;
        }
        self.daemon_child = child;
    }

    fn render1f(self: *ServerState, frame_idx: i64) !void {
        self.daemon_mu.lockUncancelable(self.io);
        defer self.daemon_mu.unlock(self.io);

        var attempt: usize = 0;
        while (attempt < 2) : (attempt += 1) {
            self.ensureDaemonLocked() catch |err| {
                self.daemon_child = null;
                if (attempt == 1) return err;
                continue;
            };
            const child = &(self.daemon_child.?);

            self.state_mu.lockUncancelable(self.io);
            var cp_buf: [512]u8 = undefined;
            const cp = copySlice(&cp_buf, self.compPath());
            var bg_buf: [512]u8 = undefined;
            const bg = copySlice(&bg_buf, self.bgMp4());
            var al_buf: [16]u8 = undefined;
            const al = copySlice(&al_buf, self.logoAlign());
            var lp_buf: [512]u8 = undefined;
            const cur_lp = copySlice(&lp_buf, self.logoPath());
            const ly = self.logo_y;
            const lh = self.logo_h;
            const l_on = self.logo_enabled;
            self.state_mu.unlock(self.io);

            const lp: []const u8 = if (l_on and fileExists(self.io, cur_lp)) cur_lp else "";
            var req_buf: [2048]u8 = undefined;
            const line = try std.fmt.bufPrint(&req_buf, "{s}\t{s}\t{s}\t{d}\t{s}\t{d}\t{d}\t{s}\n", .{
                cp, LIVE_BMP, bg, frame_idx, lp, ly, lh, al,
            });

            var wb: [2048]u8 = undefined;
            var w = std.Io.File.Writer.initStreaming(child.stdin.?, self.io, &wb);
            w.interface.writeAll(line) catch {
                child.kill(self.io);
                self.daemon_child = null;
                if (attempt == 1) return error.DaemonWriteFailed;
                continue;
            };
            w.interface.flush() catch {
                child.kill(self.io);
                self.daemon_child = null;
                if (attempt == 1) return error.DaemonFlushFailed;
                continue;
            };

            var resp_buf: [256]u8 = undefined;
            const resp = readLineFromFile(child.stdout.?, self.io, &resp_buf) catch {
                child.kill(self.io);
                self.daemon_child = null;
                if (attempt == 1) return error.DaemonReadFailed;
                continue;
            };
            const trimmed = std.mem.trim(u8, resp, " \r\n\t");
            if (std.mem.eql(u8, trimmed, "OK")) return;
            child.kill(self.io);
            self.daemon_child = null;
            if (attempt == 1) return error.DaemonRenderFailed;
        }
    }
};

fn copySlice(buf: []u8, src: []const u8) []const u8 {
    const n = @min(buf.len, src.len);
    @memcpy(buf[0..n], src[0..n]);
    return buf[0..n];
}

fn fileExists(io: std.Io, path: []const u8) bool {
    std.Io.Dir.cwd().access(io, path, .{}) catch return false;
    return true;
}

fn readLineFromFile(file: std.Io.File, io: std.Io, buf: []u8) ![]const u8 {
    var pos: usize = 0;
    while (pos < buf.len) {
        var b: [1]u8 = undefined;
        const n = try file.readStreaming(io, &.{&b});
        if (n == 0) break;
        if (b[0] == '\n') break;
        buf[pos] = b[0];
        pos += 1;
    }
    if (pos == 0) return error.EndOfStream;
    return buf[0..pos];
}

fn nowMs(io: std.Io) i64 {
    const ts = std.Io.Clock.real.now(io);
    return @intCast(@divTrunc(ts.nanoseconds, 1_000_000));
}

fn checkFfmpeg(io: std.Io) bool {
    var p = std.process.spawn(io, .{
        .argv = &.{ "ffmpeg", "-version" },
        .stdout = .ignore,
        .stderr = .ignore,
        .create_no_window = true,
    }) catch return false;
    const term = p.wait(io) catch return false;
    return term == .exited and term.exited == 0;
}

fn probeDuration(io: std.Io, mp4_path: []const u8) f64 {
    var p = std.process.spawn(io, .{
        .argv = &.{ "ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "default=noprint_wrappers=1:nokey=1", mp4_path },
        .stdout = .pipe,
        .stderr = .ignore,
        .create_no_window = true,
    }) catch return 30.0;
    var buf: [128]u8 = undefined;
    const line = readLineFromFile(p.stdout.?, io, &buf) catch "";
    _ = p.wait(io) catch {};
    const trimmed = std.mem.trim(u8, line, " \r\n\t");
    const v = std.fmt.parseFloat(f64, trimmed) catch return 30.0;
    return @max(3.0, @round(v * 100.0) / 100.0);
}

fn jsonFloat(val: std.json.Value, default: f64) f64 {
    return switch (val) {
        .float => |f| f,
        .integer => |i| @floatFromInt(i),
        else => default,
    };
}

fn jsonInt(val: std.json.Value, default: i64) i64 {
    return switch (val) {
        .integer => |i| i,
        .float => |f| @intFromFloat(@round(f)),
        else => default,
    };
}

fn jsonBool(val: std.json.Value, default: bool) bool {
    return switch (val) {
        .bool => |b| b,
        .integer => |i| i != 0,
        else => default,
    };
}

fn makeFloatArray4(alloc: std.mem.Allocator, vals: [4]f64) !std.json.Value {
    var arr = std.json.Array.init(alloc);
    for (vals) |v| try arr.append(.{ .float = v });
    return .{ .array = arr };
}

fn saveJsonValue(io: std.Io, alloc: std.mem.Allocator, path: []const u8, val: std.json.Value) !void {
    const out = try std.fmt.allocPrint(alloc, "{f}\n", .{std.json.fmt(val, .{ .whitespace = .indent_2 })});
    defer alloc.free(out);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = out });
}

fn updateCompStyle(state: *ServerState, alloc: std.mem.Allocator, sub_y: i64, speaker_color: bool) !void {
    state.state_mu.lockUncancelable(state.io);
    defer state.state_mu.unlock(state.io);

    const raw = try std.Io.Dir.cwd().readFileAlloc(state.io, state.compPath(), alloc, .limited(4 * 1024 * 1024));
    defer alloc.free(raw);
    var parsed = try std.json.parseFromSlice(std.json.Value, alloc, raw, .{});
    defer parsed.deinit();

    const arena = parsed.arena.allocator();
    if (parsed.value == .object) {
        if (parsed.value.object.getPtr("clips")) |clips_val| {
            if (clips_val.* == .array) {
                var sub_i: usize = 0;
                for (clips_val.array.items) |*clip| {
                    if (clip.* != .object) continue;
                    const kind = clip.object.get("kind") orelse continue;
                    if (kind != .string or !std.mem.eql(u8, kind.string, "subtitle")) continue;
                    try clip.object.put(arena, "y", .{ .integer = sub_y });
                    if (speaker_color and isReporterIdx(sub_i)) {
                        try clip.object.put(arena, "fg", try makeFloatArray4(arena, .{ 1.0, 0.88, 0.42, 1.0 }));
                        try clip.object.put(arena, "accent", try makeFloatArray4(arena, .{ 1.0, 0.76, 0.28, 1.0 }));
                    } else {
                        try clip.object.put(arena, "fg", try makeFloatArray4(arena, .{ 1.0, 1.0, 1.0, 1.0 }));
                        try clip.object.put(arena, "accent", try makeFloatArray4(arena, .{ 0.88, 0.98, 0.68, 1.0 }));
                    }
                    sub_i += 1;
                }
            }
        }
    }
    try saveJsonValue(state.io, alloc, state.compPath(), parsed.value);
}

const NudgeResult = struct { start: f64 = 0, duration: f64 = 0 };

fn nudgeCompTiming(state: *ServerState, alloc: std.mem.Allocator, t: f64, d_start: f64, d_dur: f64) !NudgeResult {
    state.state_mu.lockUncancelable(state.io);
    defer state.state_mu.unlock(state.io);

    const raw = try std.Io.Dir.cwd().readFileAlloc(state.io, state.compPath(), alloc, .limited(4 * 1024 * 1024));
    defer alloc.free(raw);
    var parsed = try std.json.parseFromSlice(std.json.Value, alloc, raw, .{});
    defer parsed.deinit();
    const arena = parsed.arena.allocator();

    var res: NudgeResult = .{};
    if (parsed.value == .object) {
        if (parsed.value.object.getPtr("clips")) |clips_val| {
            if (clips_val.* == .array) {
                var best_idx: ?usize = null;
                var best_dist: f64 = 1e18;
                for (clips_val.array.items, 0..) |*clip, i| {
                    if (clip.* != .object) continue;
                    const kind = clip.object.get("kind") orelse continue;
                    if (kind != .string or !std.mem.eql(u8, kind.string, "subtitle")) continue;
                    const st = jsonFloat(clip.object.get("start") orelse continue, 0);
                    const dur = jsonFloat(clip.object.get("duration") orelse continue, 1);
                    if (t >= st and t <= st + dur) {
                        best_idx = i;
                        break;
                    }
                    const dist = @abs((st + dur * 0.5) - t);
                    if (dist < best_dist) {
                        best_dist = dist;
                        best_idx = i;
                    }
                }
                if (best_idx) |bi| {
                    var target = &clips_val.array.items[bi];
                    const st = jsonFloat(target.object.get("start") orelse .{ .float = 0 }, 0);
                    const dur = jsonFloat(target.object.get("duration") orelse .{ .float = 1 }, 1);
                    const nst = @max(0.0, @round((st + d_start) * 100.0) / 100.0);
                    const ndur = @max(0.3, @round((dur + d_dur) * 100.0) / 100.0);
                    try target.object.put(arena, "start", .{ .float = nst });
                    try target.object.put(arena, "duration", .{ .float = ndur });
                    res = .{ .start = nst, .duration = ndur };
                }
            }
        }
    }
    try saveJsonValue(state.io, alloc, state.compPath(), parsed.value);
    return res;
}

fn editSubIdx(state: *ServerState, alloc: std.mem.Allocator, req_obj: std.json.ObjectMap) !f64 {
    state.state_mu.lockUncancelable(state.io);
    defer state.state_mu.unlock(state.io);

    const idx_i = jsonInt(req_obj.get("sub_idx") orelse .{ .integer = 0 }, 0);
    if (idx_i < 0) return error.InvalidSubIdx;
    const target_idx: usize = @intCast(idx_i);

    const raw = try std.Io.Dir.cwd().readFileAlloc(state.io, state.compPath(), alloc, .limited(4 * 1024 * 1024));
    defer alloc.free(raw);
    var parsed = try std.json.parseFromSlice(std.json.Value, alloc, raw, .{});
    defer parsed.deinit();
    const arena = parsed.arena.allocator();

    var mid_t: f64 = 1.5;
    var found = false;
    if (parsed.value == .object) {
        if (parsed.value.object.getPtr("clips")) |clips_val| {
            if (clips_val.* == .array) {
                var sub_i: usize = 0;
                for (clips_val.array.items) |*clip| {
                    if (clip.* != .object) continue;
                    const kind = clip.object.get("kind") orelse continue;
                    if (kind != .string or !std.mem.eql(u8, kind.string, "subtitle")) continue;
                    if (sub_i == target_idx) {
                        if (req_obj.get("start")) |sv| {
                            const nst = @max(0.0, @round(jsonFloat(sv, 0) * 100.0) / 100.0);
                            try clip.object.put(arena, "start", .{ .float = nst });
                        }
                        if (req_obj.get("duration")) |dv| {
                            const ndur = @max(0.3, @round(jsonFloat(dv, 1) * 100.0) / 100.0);
                            try clip.object.put(arena, "duration", .{ .float = ndur });
                        }
                        if (req_obj.get("text")) |tv| {
                            if (tv == .string) try clip.object.put(arena, "text", .{ .string = try arena.dupe(u8, tv.string) });
                        }
                        if (req_obj.get("line2")) |lv| {
                            if (lv == .string) {
                                const dup = try arena.dupe(u8, lv.string);
                                if (clip.object.contains("hl")) {
                                    try clip.object.put(arena, "hl", .{ .string = dup });
                                } else if (clip.object.contains("sub")) {
                                    try clip.object.put(arena, "sub", .{ .string = dup });
                                } else if (dup.len > 0) {
                                    try clip.object.put(arena, "hl", .{ .string = dup });
                                }
                            }
                        }
                        const st = jsonFloat(clip.object.get("start") orelse .{ .float = 0 }, 0);
                        const dur = jsonFloat(clip.object.get("duration") orelse .{ .float = 1 }, 1);
                        mid_t = @round((st + dur * 0.5) * 100.0) / 100.0;
                        found = true;
                        break;
                    }
                    sub_i += 1;
                }
            }
        }
    }
    if (!found) return error.InvalidSubIdx;
    try saveJsonValue(state.io, alloc, state.compPath(), parsed.value);
    return mid_t;
}

fn editClip(state: *ServerState, alloc: std.mem.Allocator, req_obj: std.json.ObjectMap) !f64 {
    state.state_mu.lockUncancelable(state.io);
    defer state.state_mu.unlock(state.io);

    const mode = if (req_obj.get("mode")) |m| (if (m == .string) m.string else "subtitle") else "subtitle";
    var t = jsonFloat(req_obj.get("t") orelse .{ .float = 1.5 }, 1.5);

    const raw = try std.Io.Dir.cwd().readFileAlloc(state.io, state.compPath(), alloc, .limited(4 * 1024 * 1024));
    defer alloc.free(raw);
    var parsed = try std.json.parseFromSlice(std.json.Value, alloc, raw, .{});
    defer parsed.deinit();
    const arena = parsed.arena.allocator();

    if (parsed.value == .object) {
        if (std.mem.eql(u8, mode, "poster")) {
            if (req_obj.get("bg_line1")) |v| if (v == .string) try parsed.value.object.put(arena, "bg_line1", .{ .string = try arena.dupe(u8, v.string) });
            if (req_obj.get("bg_line2")) |v| if (v == .string) try parsed.value.object.put(arena, "bg_line2", .{ .string = try arena.dupe(u8, v.string) });
            if (req_obj.get("bg_line3")) |v| if (v == .string) try parsed.value.object.put(arena, "bg_line3", .{ .string = try arena.dupe(u8, v.string) });
            t = 1.5;
        } else if (parsed.value.object.getPtr("clips")) |clips_val| {
            if (clips_val.* == .array) {
                var best_idx: ?usize = null;
                var best_dist: f64 = 1e18;
                for (clips_val.array.items, 0..) |*clip, i| {
                    if (clip.* != .object) continue;
                    const kind = clip.object.get("kind") orelse continue;
                    if (kind != .string or !std.mem.eql(u8, kind.string, "subtitle")) continue;
                    const st = jsonFloat(clip.object.get("start") orelse continue, 0);
                    const dur = jsonFloat(clip.object.get("duration") orelse continue, 1);
                    if (t >= st and t <= st + dur) {
                        best_idx = i;
                        break;
                    }
                    const dist = @abs((st + dur * 0.5) - t);
                    if (dist < best_dist) {
                        best_dist = dist;
                        best_idx = i;
                    }
                }
                if (best_idx) |bi| {
                    var target = &clips_val.array.items[bi];
                    if (req_obj.get("text")) |tv| if (tv == .string) try target.object.put(arena, "text", .{ .string = try arena.dupe(u8, tv.string) });
                    if (req_obj.get("line2")) |lv| if (lv == .string) {
                        const dup = try arena.dupe(u8, lv.string);
                        if (target.object.contains("hl")) {
                            try target.object.put(arena, "hl", .{ .string = dup });
                        } else if (target.object.contains("sub")) {
                            try target.object.put(arena, "sub", .{ .string = dup });
                        } else if (dup.len > 0) {
                            try target.object.put(arena, "hl", .{ .string = dup });
                        }
                    };
                }
            }
        }
    }
    try saveJsonValue(state.io, alloc, state.compPath(), parsed.value);
    return t;
}

fn runMotionExport(state: *ServerState, alloc: std.mem.Allocator, comp_path: []const u8, out_mp4: []const u8, bg_mp4: []const u8) !bool {
    var argv: std.ArrayList([]const u8) = .empty;
    defer argv.deinit(alloc);
    try argv.appendSlice(alloc, &.{ MOTION_UI_EXE, comp_path, out_mp4, "--bg", bg_mp4 });

    var y_buf: [16]u8 = undefined;
    var h_buf: [16]u8 = undefined;
    var al_buf: [16]u8 = undefined;
    state.state_mu.lockUncancelable(state.io);
    const l_on = state.logo_enabled;
    const ly = state.logo_y;
    const lh = state.logo_h;
    const al = copySlice(&al_buf, state.logoAlign());
    var lp_buf: [512]u8 = undefined;
    const cur_lp = copySlice(&lp_buf, state.logoPath());
    state.state_mu.unlock(state.io);

    if (l_on and fileExists(state.io, cur_lp)) {
        const ys = try std.fmt.bufPrint(&y_buf, "{d}", .{ly});
        const hs = try std.fmt.bufPrint(&h_buf, "{d}", .{lh});
        try argv.appendSlice(alloc, &.{ "--logo", cur_lp, "--logo-y", ys, "--logo-h", hs, "--logo-align", al });
    }
    var p = try std.process.spawn(state.io, .{
        .argv = argv.items,
        .cwd = .{ .path = WORKSPACE },
        .stdout = .ignore,
        .stderr = .ignore,
        .create_no_window = true,
    });
    const term = try p.wait(state.io);
    return term == .exited and term.exited == 0;
}

fn mimeForPath(path: []const u8) []const u8 {
    if (std.mem.endsWith(u8, path, ".html")) return "text/html; charset=utf-8";
    if (std.mem.endsWith(u8, path, ".wasm")) return "application/wasm";
    if (std.mem.endsWith(u8, path, ".js")) return "application/javascript; charset=utf-8";
    if (std.mem.endsWith(u8, path, ".css")) return "text/css; charset=utf-8";
    if (std.mem.endsWith(u8, path, ".mp4")) return "video/mp4";
    if (std.mem.endsWith(u8, path, ".bmp")) return "image/bmp";
    if (std.mem.endsWith(u8, path, ".png")) return "image/png";
    if (std.mem.endsWith(u8, path, ".ttf")) return "font/ttf";
    if (std.mem.endsWith(u8, path, ".json")) return "application/json; charset=utf-8";
    return "application/octet-stream";
}

fn sendResponse(sw: *std.Io.net.Stream.Writer, status: []const u8, ctype: []const u8, body: []const u8) !void {
    var hdr: [512]u8 = undefined;
    const h = try std.fmt.bufPrint(&hdr, "HTTP/1.1 {s}\r\nContent-Type: {s}\r\nContent-Length: {d}\r\nAccept-Ranges: bytes\r\nCache-Control: no-cache\r\nConnection: close\r\n\r\n", .{ status, ctype, body.len });
    try sw.interface.writeAll(h);
    if (body.len > 0) try sw.interface.writeAll(body);
    try sw.interface.flush();
}

fn sendJson(sw: *std.Io.net.Stream.Writer, status: []const u8, body: []const u8) !void {
    try sendResponse(sw, status, "application/json; charset=utf-8", body);
}

fn findHeader(headers_raw: []const u8, name: []const u8) ?[]const u8 {
    var lines = std.mem.splitSequence(u8, headers_raw, "\r\n");
    _ = lines.next(); // request line
    while (lines.next()) |line| {
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
        const k = std.mem.trim(u8, line[0..colon], " \t");
        if (std.ascii.eqlIgnoreCase(k, name)) {
            return std.mem.trim(u8, line[colon + 1 ..], " \t");
        }
    }
    return null;
}

fn readHttpRequest(stream: std.Io.net.Stream, io: std.Io, alloc: std.mem.Allocator) !struct {
    method: []const u8,
    path: []const u8,
    headers: []const u8,
    body: []const u8,
    raw_buf: []u8,
} {
    var buf: std.ArrayList(u8) = .empty;
    errdefer buf.deinit(alloc);
    var tmp: [8192]u8 = undefined;
    var hdr_end: ?usize = null;

    while (hdr_end == null) {
        var vecs = [1][]u8{&tmp};
        const res = try stream.readWithControl(io, &vecs, &.{});
        const n = res.data_len;
        if (n == 0) return error.EndOfStream;
        try buf.appendSlice(alloc, tmp[0..n]);
        if (std.mem.indexOf(u8, buf.items, "\r\n\r\n")) |pos| {
            hdr_end = pos + 4;
            break;
        }
        if (buf.items.len > 65536) return error.HeadersTooLarge;
    }

    const he = hdr_end.?;
    const headers_slice = buf.items[0..he];
    var clen: usize = 0;
    if (findHeader(headers_slice, "Content-Length")) |cl_str| {
        clen = std.fmt.parseInt(usize, cl_str, 10) catch 0;
    }
    if (clen > 512 * 1024 * 1024) return error.BodyTooLarge;

    const total_needed = he + clen;
    if (buf.items.len < total_needed) {
        try buf.ensureTotalCapacity(alloc, total_needed);
        while (buf.items.len < total_needed) {
            var chunk: [65536]u8 = undefined;
            const want = @min(chunk.len, total_needed - buf.items.len);
            var vecs = [1][]u8{chunk[0..want]};
            const res = try stream.readWithControl(io, &vecs, &.{});
            const n = res.data_len;
            if (n == 0) break;
            try buf.appendSlice(alloc, chunk[0..n]);
        }
    }

    const owned = try buf.toOwnedSlice(alloc);
    const first_crlf = std.mem.indexOf(u8, owned[0..he], "\r\n") orelse he;
    var parts = std.mem.splitScalar(u8, owned[0..first_crlf], ' ');
    const method = parts.next() orelse "GET";
    const full_path = parts.next() orelse "/";
    const path = if (std.mem.indexOfScalar(u8, full_path, '?')) |q| full_path[0..q] else full_path;
    const body_end = @min(owned.len, he + clen);
    return .{
        .method = method,
        .path = path,
        .headers = owned[0..he],
        .body = owned[he..body_end],
        .raw_buf = owned,
    };
}

fn serveStatic(state: *ServerState, sw: *std.Io.net.Stream.Writer, alloc: std.mem.Allocator, req_path: []const u8, range_hdr: ?[]const u8) !void {
    const rel = if (std.mem.eql(u8, req_path, "/")) "index.html" else std.mem.trimStart(u8, req_path, "/");
    if (std.mem.indexOf(u8, rel, "..") != null) {
        try sendResponse(sw, "403 Forbidden", "text/plain", "Forbidden");
        return;
    }
    const full_path = try std.fmt.allocPrint(alloc, "{s}\\{s}", .{ state.web_dir, rel });
    defer alloc.free(full_path);

    var f = std.Io.Dir.cwd().openFile(state.io, full_path, .{}) catch {
        try sendResponse(sw, "404 Not Found", "text/plain", "Not Found");
        return;
    };
    defer f.close(state.io);

    const size = try f.length(state.io);
    const ctype = mimeForPath(full_path);

    var start: u64 = 0;
    var end: u64 = if (size > 0) size - 1 else 0;
    var is_range = false;

    if (range_hdr) |rng| {
        if (std.mem.startsWith(u8, rng, "bytes=")) {
            const spec = rng["bytes=".len..];
            const first = if (std.mem.indexOfScalar(u8, spec, ',')) |c| spec[0..c] else spec;
            if (std.mem.indexOfScalar(u8, first, '-')) |dash| {
                const s_str = std.mem.trim(u8, first[0..dash], " \t");
                const e_str = std.mem.trim(u8, first[dash + 1 ..], " \t");
                start = if (s_str.len > 0) (std.fmt.parseInt(u64, s_str, 10) catch 0) else 0;
                end = if (e_str.len > 0) (std.fmt.parseInt(u64, e_str, 10) catch (if (size > 0) size - 1 else 0)) else (if (size > 0) size - 1 else 0);
                if (size > 0 and end >= size) end = size - 1;
                if (start > end or start >= size) {
                    var h416: [256]u8 = undefined;
                    const s416 = try std.fmt.bufPrint(&h416, "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */{d}\r\nConnection: close\r\n\r\n", .{size});
                    try sw.interface.writeAll(s416);
                    try sw.interface.flush();
                    return;
                }
                is_range = true;
            }
        }
    }

    const length: u64 = if (size == 0) 0 else (end - start + 1);
    var hdr: [512]u8 = undefined;
    const h = if (is_range)
        try std.fmt.bufPrint(&hdr, "HTTP/1.1 206 Partial Content\r\nContent-Type: {s}\r\nContent-Range: bytes {d}-{d}/{d}\r\nContent-Length: {d}\r\nAccept-Ranges: bytes\r\nCache-Control: no-cache\r\nConnection: close\r\n\r\n", .{ ctype, start, end, size, length })
    else
        try std.fmt.bufPrint(&hdr, "HTTP/1.1 200 OK\r\nContent-Type: {s}\r\nContent-Length: {d}\r\nAccept-Ranges: bytes\r\nCache-Control: no-cache\r\nConnection: close\r\n\r\n", .{ ctype, length });
    try sw.interface.writeAll(h);

    var offset = start;
    var left = length;
    var chunk: [65536]u8 = undefined;
    while (left > 0) {
        const want: usize = @intCast(@min(@as(u64, chunk.len), left));
        const n = try f.readPositional(state.io, &.{chunk[0..want]}, offset);
        if (n == 0) break;
        try sw.interface.writeAll(chunk[0..n]);
        offset += n;
        left -= n;
    }
    try sw.interface.flush();
}

fn handleClient(state: *ServerState, stream: std.Io.net.Stream) void {
    defer stream.close(state.io);
    const alloc = state.gpa;

    const req = readHttpRequest(stream, state.io, alloc) catch return;
    defer alloc.free(req.raw_buf);

    var wbuf: [65536]u8 = undefined;
    var sw = stream.writer(state.io, &wbuf);

    if (std.mem.eql(u8, req.method, "GET")) {
        if (std.mem.eql(u8, req.path, "/api/health")) {
            const body = std.fmt.allocPrint(alloc, "{{\"ok\":true,\"engine\":\"pure_zig\",\"os\":\"Sovereign Canvas OS v1.0\",\"ffmpeg_ok\":{s},\"daemon_ok\":{s},\"web_dir\":\"{s}\"}}", .{
                if (state.ffmpeg_ok) "true" else "false",
                if (state.daemon_child != null) "true" else "false",
                "web_studio",
            }) catch return;
            defer alloc.free(body);
            sendJson(&sw, "200 OK", body) catch {};
            return;
        }
        if (std.mem.eql(u8, req.path, "/api/os/status")) {
            handleOsStatus(state, &sw, alloc) catch {
                sendJson(&sw, "500 Internal Server Error", "{\"ok\":false,\"error\":\"os_status_failed\"}") catch {};
            };
            return;
        }
        if (std.mem.eql(u8, req.path, "/api/os/midi")) {
            handleOsMidi(state, &sw, alloc) catch {
                sendJson(&sw, "500 Internal Server Error", "{\"ok\":false,\"error\":\"os_midi_failed\"}") catch {};
            };
            return;
        }
        if (std.mem.eql(u8, req.path, "/api/os/auth")) {
            handleOsAuth(state, &sw, alloc) catch {
                sendJson(&sw, "500 Internal Server Error", "{\"ok\":false,\"error\":\"os_auth_failed\"}") catch {};
            };
            return;
        }
        if (std.mem.eql(u8, req.path, "/api/os/export/hyperframes")) {
            handleExportHyperFrames(state, &sw, alloc) catch {
                sendJson(&sw, "500 Internal Server Error", "{\"ok\":false,\"error\":\"export_hf_failed\"}") catch {};
            };
            return;
        }
        if (std.mem.eql(u8, req.path, "/api/os/export/remotion")) {
            handleExportRemotion(state, &sw, alloc) catch {
                sendJson(&sw, "500 Internal Server Error", "{\"ok\":false,\"error\":\"export_remotion_failed\"}") catch {};
            };
            return;
        }
        if (std.mem.eql(u8, req.path, "/api/comp")) {
            state.state_mu.lockUncancelable(state.io);
            const raw = std.Io.Dir.cwd().readFileAlloc(state.io, state.compPath(), alloc, .limited(4 * 1024 * 1024)) catch {
                state.state_mu.unlock(state.io);
                sendJson(&sw, "500 Internal Server Error", "{\"ok\":false,\"error\":\"comp_read_failed\"}") catch {};
                return;
            };
            const l_on = state.logo_enabled;
            var al_buf: [16]u8 = undefined;
            const al = copySlice(&al_buf, state.logoAlign());
            const ly = state.logo_y;
            state.state_mu.unlock(state.io);
            defer alloc.free(raw);

            const body = std.fmt.allocPrint(alloc, "{{\"ok\":true,\"comp\":{s},\"logo\":{{\"enabled\":{s},\"align\":\"{s}\",\"y\":{d}}}}}", .{
                std.mem.trim(u8, raw, " \r\n\t"),
                if (l_on) "true" else "false",
                al,
                ly,
            }) catch return;
            defer alloc.free(body);
            sendJson(&sw, "200 OK", body) catch {};
            return;
        }
        const rng = findHeader(req.headers, "Range");
        serveStatic(state, &sw, alloc, req.path, rng) catch {};
        return;
    }

    if (std.mem.eql(u8, req.method, "POST")) {
        if (std.mem.eql(u8, req.path, "/api/upload_logo")) {
            state.state_mu.lockUncancelable(state.io);
            state.logo_rev += 1;
            const rev = state.logo_rev;
            state.state_mu.unlock(state.io);

            const raw_path = DEFAULT_WEB_DIR ++ "\\brand_logo_raw.png";
            const ver_path = std.fmt.allocPrint(alloc, "{s}\\brand_logo_v{d}.png", .{ DEFAULT_WEB_DIR, rev }) catch return;
            defer alloc.free(ver_path);
            const ver_orig = std.fmt.allocPrint(alloc, "{s}\\brand_logo_orig_v{d}.png", .{ DEFAULT_WEB_DIR, rev }) catch return;
            defer alloc.free(ver_orig);

            std.Io.Dir.cwd().writeFile(state.io, .{ .sub_path = raw_path, .data = req.body }) catch {
                sendJson(&sw, "500 Internal Server Error", "{\"ok\":false,\"error\":\"logo_write_failed\"}") catch {};
                return;
            };
            if (fileExists(state.io, "E:\\interactions_models\\sovereign-shorts-skill\\tools\\crop_logo.ps1")) {
                var cp_proc = std.process.spawn(state.io, .{
                    .argv = &.{ "powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "E:\\interactions_models\\sovereign-shorts-skill\\tools\\crop_logo.ps1", "-InputPng", raw_path, "-OutOrig", ver_orig, "-OutWhite", ver_path },
                    .stdin = .ignore,
                    .stdout = .ignore,
                    .stderr = .ignore,
                    .create_no_window = true,
                }) catch null;
                if (cp_proc) |*p| _ = p.wait(state.io) catch {};
            }
            if (!fileExists(state.io, ver_path)) {
                std.Io.Dir.cwd().writeFile(state.io, .{ .sub_path = ver_path, .data = req.body }) catch {
                    sendJson(&sw, "500 Internal Server Error", "{\"ok\":false,\"error\":\"logo_ver_write_failed\"}") catch {};
                    return;
                };
            }

            state.state_mu.lockUncancelable(state.io);
            state.setSlice(&state.logo_path_buf, &state.logo_path_len, ver_path);
            state.logo_enabled = true;
            state.state_mu.unlock(state.io);

            const t_str = findHeader(req.headers, "X-Time") orelse "6.5";
            var t = std.fmt.parseFloat(f64, t_str) catch 6.5;
            if (t < 3.5) t = 6.5;
            const fi: i64 = @max(0, @as(i64, @intFromFloat(@round(t * 30.0))));
            state.render1f(fi) catch {
                sendJson(&sw, "500 Internal Server Error", "{\"ok\":false,\"error\":\"daemon_render_failed\"}") catch {};
                return;
            };
            const body = std.fmt.allocPrint(alloc, "{{\"ok\":true,\"url\":\"./live_frame.bmp?v={d}\",\"frame\":{d},\"t\":{d:.2},\"logo_rev\":{d}}}", .{ nowMs(state.io), fi, t, rev }) catch return;
            defer alloc.free(body);
            sendJson(&sw, "200 OK", body) catch {};
            return;
        }

        if (std.mem.eql(u8, req.path, "/api/ingest_video")) {
            handleIngestVideo(state, &sw, alloc, req.headers, req.body) catch {
                sendJson(&sw, "500 Internal Server Error", "{\"ok\":false,\"error\":\"ingest_failed\"}") catch {};
            };
            return;
        }
        if (std.mem.eql(u8, req.path, "/api/os/import_comp")) {
            handleImportComp(state, &sw, alloc, req.body) catch {
                sendJson(&sw, "500 Internal Server Error", "{\"ok\":false,\"error\":\"import_comp_failed\"}") catch {};
            };
            return;
        }

        const raw_json = if (req.body.len > 0) req.body else "{}";
        var parsed = std.json.parseFromSlice(std.json.Value, alloc, raw_json, .{}) catch {
            sendJson(&sw, "400 Bad Request", "{\"ok\":false,\"error\":\"invalid_json\"}") catch {};
            return;
        };
        defer parsed.deinit();
        const obj = if (parsed.value == .object) parsed.value.object else std.json.ObjectMap.empty;

        if (std.mem.eql(u8, req.path, "/api/preview_frame")) {
            const t = jsonFloat(obj.get("t") orelse .{ .float = 1.5 }, 1.5);
            const sub_y = jsonInt(obj.get("sub_y") orelse .{ .integer = 1120 }, 1120);
            const spk = jsonBool(obj.get("speaker_color") orelse .{ .bool = true }, true);
            updateCompStyle(state, alloc, sub_y, spk) catch {
                sendJson(&sw, "500 Internal Server Error", "{\"ok\":false,\"error\":\"style_update_failed\"}") catch {};
                return;
            };
            const fi: i64 = @max(0, @as(i64, @intFromFloat(@round(t * 30.0))));
            state.render1f(fi) catch {
                sendJson(&sw, "500 Internal Server Error", "{\"ok\":false,\"error\":\"daemon_render_failed\"}") catch {};
                return;
            };
            const body = std.fmt.allocPrint(alloc, "{{\"ok\":true,\"url\":\"./live_frame.bmp?v={d}\",\"frame\":{d}}}", .{ nowMs(state.io), fi }) catch return;
            defer alloc.free(body);
            sendJson(&sw, "200 OK", body) catch {};
            return;
        }

        if (std.mem.eql(u8, req.path, "/api/nudge_timing")) {
            const t = jsonFloat(obj.get("t") orelse .{ .float = 1.5 }, 1.5);
            const ds = jsonFloat(obj.get("d_start") orelse .{ .float = 0.0 }, 0.0);
            const dd = jsonFloat(obj.get("d_dur") orelse .{ .float = 0.0 }, 0.0);
            const info = nudgeCompTiming(state, alloc, t, ds, dd) catch {
                sendJson(&sw, "500 Internal Server Error", "{\"ok\":false,\"error\":\"nudge_failed\"}") catch {};
                return;
            };
            const fi: i64 = @max(0, @as(i64, @intFromFloat(@round(t * 30.0))));
            state.render1f(fi) catch {
                sendJson(&sw, "500 Internal Server Error", "{\"ok\":false,\"error\":\"daemon_render_failed\"}") catch {};
                return;
            };
            const body = std.fmt.allocPrint(alloc, "{{\"ok\":true,\"url\":\"./live_frame.bmp?v={d}\",\"frame\":{d},\"clip\":{{\"start\":{d:.2},\"duration\":{d:.2}}}}}", .{ nowMs(state.io), fi, info.start, info.duration }) catch return;
            defer alloc.free(body);
            sendJson(&sw, "200 OK", body) catch {};
            return;
        }

        if (std.mem.eql(u8, req.path, "/api/edit_sub_idx")) {
            const mid_t = editSubIdx(state, alloc, obj) catch {
                sendJson(&sw, "400 Bad Request", "{\"ok\":false,\"error\":\"invalid_sub_idx\"}") catch {};
                return;
            };
            const fi: i64 = @max(0, @as(i64, @intFromFloat(@round(mid_t * 30.0))));
            state.render1f(fi) catch {
                sendJson(&sw, "500 Internal Server Error", "{\"ok\":false,\"error\":\"daemon_render_failed\"}") catch {};
                return;
            };
            const body = std.fmt.allocPrint(alloc, "{{\"ok\":true,\"url\":\"./live_frame.bmp?v={d}\",\"t\":{d:.2},\"frame\":{d}}}", .{ nowMs(state.io), mid_t, fi }) catch return;
            defer alloc.free(body);
            sendJson(&sw, "200 OK", body) catch {};
            return;
        }

        if (std.mem.eql(u8, req.path, "/api/edit_clip")) {
            const t = editClip(state, alloc, obj) catch {
                sendJson(&sw, "500 Internal Server Error", "{\"ok\":false,\"error\":\"edit_clip_failed\"}") catch {};
                return;
            };
            const fi: i64 = @max(0, @as(i64, @intFromFloat(@round(t * 30.0))));
            state.render1f(fi) catch {
                sendJson(&sw, "500 Internal Server Error", "{\"ok\":false,\"error\":\"daemon_render_failed\"}") catch {};
                return;
            };
            const body = std.fmt.allocPrint(alloc, "{{\"ok\":true,\"url\":\"./live_frame.bmp?v={d}\",\"frame\":{d}}}", .{ nowMs(state.io), fi }) catch return;
            defer alloc.free(body);
            sendJson(&sw, "200 OK", body) catch {};
            return;
        }

        if (std.mem.eql(u8, req.path, "/api/logo_config")) {
            state.state_mu.lockUncancelable(state.io);
            if (obj.get("enabled")) |v| state.logo_enabled = jsonBool(v, state.logo_enabled);
            if (obj.get("align")) |v| if (v == .string) state.setSlice(&state.logo_align_buf, &state.logo_align_len, v.string);
            if (obj.get("y")) |v| state.logo_y = @intCast(jsonInt(v, state.logo_y));
            if (obj.get("h")) |v| state.logo_h = @intCast(jsonInt(v, state.logo_h));
            const l_on = state.logo_enabled;
            state.state_mu.unlock(state.io);

            var t = jsonFloat(obj.get("t") orelse .{ .float = 6.5 }, 6.5);
            if (t < 3.5) t = 6.5;
            const fi: i64 = @max(0, @as(i64, @intFromFloat(@round(t * 30.0))));
            state.render1f(fi) catch {
                sendJson(&sw, "500 Internal Server Error", "{\"ok\":false,\"error\":\"daemon_render_failed\"}") catch {};
                return;
            };
            const body = std.fmt.allocPrint(alloc, "{{\"ok\":true,\"url\":\"./live_frame.bmp?v={d}\",\"frame\":{d},\"logo\":{s}}}", .{ nowMs(state.io), fi, if (l_on) "true" else "false" }) catch return;
            defer alloc.free(body);
            sendJson(&sw, "200 OK", body) catch {};
            return;
        }

        if (std.mem.eql(u8, req.path, "/api/os/run")) {
            handleOsRun(state, &sw, alloc, obj) catch {
                sendJson(&sw, "500 Internal Server Error", "{\"ok\":false,\"error\":\"os_run_failed\"}") catch {};
            };
            return;
        }
        if (std.mem.eql(u8, req.path, "/api/os/auth_login")) {
            handleOsAuthLogin(state, &sw, alloc, obj) catch {
                sendJson(&sw, "500 Internal Server Error", "{\"ok\":false,\"error\":\"os_auth_login_failed\"}") catch {};
            };
            return;
        }

        if (std.mem.eql(u8, req.path, "/api/export")) {
            if (obj.contains("sub_y") or obj.contains("speaker_color")) {
                const sub_y = jsonInt(obj.get("sub_y") orelse .{ .integer = 1120 }, 1120);
                const spk = jsonBool(obj.get("speaker_color") orelse .{ .bool = true }, true);
                updateCompStyle(state, alloc, sub_y, spk) catch {};
            }
            state.state_mu.lockUncancelable(state.io);
            var cp_b: [512]u8 = undefined;
            const cp = copySlice(&cp_b, state.compPath());
            var fm_b: [512]u8 = undefined;
            const fm = copySlice(&fm_b, state.finalMp4());
            var bg_b: [512]u8 = undefined;
            const bg = copySlice(&bg_b, state.bgMp4());
            var wm_b: [128]u8 = undefined;
            const wm = copySlice(&wm_b, state.webMp4());
            state.state_mu.unlock(state.io);

            const ok = runMotionExport(state, alloc, cp, fm, bg) catch false;
            if (!ok) {
                sendJson(&sw, "500 Internal Server Error", "{\"ok\":false,\"error\":\"export_failed\"}") catch {};
                return;
            }
            const body = std.fmt.allocPrint(alloc, "{{\"ok\":true,\"url\":\"./{s}?v={d}\"}}", .{ wm, nowMs(state.io) }) catch return;
            defer alloc.free(body);
            sendJson(&sw, "200 OK", body) catch {};
            return;
        }
    }

    sendJson(&sw, "404 Not Found", "{\"ok\":false,\"error\":\"not_found\"}") catch {};
}

fn sendDownload(sw: *std.Io.net.Stream.Writer, ctype: []const u8, filename: []const u8, body: []const u8) !void {
    try sw.interface.print(
        "HTTP/1.1 200 OK\r\nContent-Type: {s}\r\nContent-Disposition: attachment; filename=\"{s}\"\r\nContent-Length: {d}\r\nAccess-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n",
        .{ ctype, filename, body.len },
    );
    try sw.interface.writeAll(body);
    try sw.interface.flush();
}

fn handleExportHyperFrames(state: *ServerState, sw: *std.Io.net.Stream.Writer, alloc: std.mem.Allocator) !void {
    state.state_mu.lockUncancelable(state.io);
    var cp_b: [512]u8 = undefined;
    const cp = copySlice(&cp_b, state.compPath());
    state.state_mu.unlock(state.io);

    const raw = try std.Io.Dir.cwd().readFileAlloc(state.io, cp, alloc, .limited(4 * 1024 * 1024));
    defer alloc.free(raw);
    var parsed = try std.json.parseFromSlice(std.json.Value, alloc, raw, .{});
    defer parsed.deinit();
    const root = parsed.value.object;
    const w = jsonInt(root.get("width") orelse .{ .integer = 1080 }, 1080);
    const h = jsonInt(root.get("height") orelse .{ .integer = 1920 }, 1920);
    const fps = jsonInt(root.get("fps") orelse .{ .integer = 30 }, 30);
    const dur = jsonFloat(root.get("duration") orelse .{ .float = 60.0 }, 60.0);

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(alloc);
    try out.print(alloc,
        \\<!doctype html>
        \\<html lang="ko">
        \\<head>
        \\  <meta charset="utf-8" />
        \\  <title>Sovereign Export — HyperFrames Composition</title>
        \\  <style>
        \\    @font-face {{ font-family: "Freesentation8"; src: url("./Freesentation-8ExtraBold.ttf") format("truetype"); font-weight: 800; }}
        \\    html, body {{ margin: 0; padding: 0; width: 100%; height: 100%; background: #000; overflow: hidden; font-family: "Freesentation8", sans-serif; }}
        \\    #root {{ position: relative; width: 100%; height: 100%; }}
        \\    .clip {{ position: absolute; inset: 0; display: flex; flex-direction: column; align-items: center; justify-content: center; pointer-events: none; }}
        \\    .clip-inner {{ color: #fff; text-align: center; text-shadow: 0 6px 20px rgba(0,0,0,0.75); }}
        \\  </style>
        \\</head>
        \\<body>
        \\  <div id="root" data-composition-id="sovereign-main" data-width="{d}" data-height="{d}" data-fps="{d}" data-duration="{d:.2}">
        \\
    , .{ w, h, fps, dur });

    if (root.get("clips")) |cv| {
        if (cv == .array) {
            for (cv.array.items, 0..) |item, idx| {
                if (item != .object) continue;
                const co = item.object;
                const kind = if (co.get("kind")) |v| (if (v == .string) v.string else "subtitle") else "subtitle";
                const st = jsonFloat(co.get("start") orelse .{ .float = 0.0 }, 0.0);
                const du = jsonFloat(co.get("duration") orelse .{ .float = 2.0 }, 2.0);
                const y = jsonInt(co.get("y") orelse .{ .integer = 1120 }, 1120);
                const sz = jsonInt(co.get("size") orelse .{ .integer = 60 }, 60);
                const txt = if (co.get("text")) |v| (if (v == .string) v.string else "") else "";
                const hl = if (co.get("hl")) |v| (if (v == .string) v.string else "") else "";
                const track: i32 = if (std.mem.eql(u8, kind, "subtitle")) 1 else if (std.mem.eql(u8, kind, "topbar")) 2 else 3;
                try out.print(alloc, "    <div id=\"sovereign-main-c{d}\" class=\"clip\" data-kind=\"{s}\" data-start=\"{d:.2}\" data-duration=\"{d:.2}\" data-track-index=\"{d}\"><div class=\"clip-inner\" style=\"position:absolute;top:{d}px;font-size:{d}px;\">{s}", .{
                    idx, kind, st, du, track, y, sz, txt,
                });
                if (hl.len > 0) try out.print(alloc, " | {s}", .{hl});
                try out.appendSlice(alloc, "</div></div>\n");
            }
        }
    }

    try out.appendSlice(alloc,
        \\  </div>
        \\  <script>
        \\    window.__timelines = window.__timelines || {};
        \\    if (window.gsap) { window.__timelines["sovereign-main"] = window.gsap.timeline({ paused: true }); }
        \\  </script>
        \\</body>
        \\</html>
        \\
    );
    try sendDownload(sw, "text/html; charset=utf-8", "hyperframes_index.html", out.items);
}

fn handleExportRemotion(state: *ServerState, sw: *std.Io.net.Stream.Writer, alloc: std.mem.Allocator) !void {
    state.state_mu.lockUncancelable(state.io);
    var cp_b: [512]u8 = undefined;
    const cp = copySlice(&cp_b, state.compPath());
    state.state_mu.unlock(state.io);

    const raw = try std.Io.Dir.cwd().readFileAlloc(state.io, cp, alloc, .limited(4 * 1024 * 1024));
    defer alloc.free(raw);
    var parsed = try std.json.parseFromSlice(std.json.Value, alloc, raw, .{});
    defer parsed.deinit();
    const root = parsed.value.object;
    const w = jsonInt(root.get("width") orelse .{ .integer = 1080 }, 1080);
    const h = jsonInt(root.get("height") orelse .{ .integer = 1920 }, 1920);
    const fps = jsonInt(root.get("fps") orelse .{ .integer = 30 }, 30);
    const dur = jsonFloat(root.get("duration") orelse .{ .float = 60.0 }, 60.0);
    const total_f: i64 = @max(30, @as(i64, @intFromFloat(@round(dur * @as(f64, @floatFromInt(fps))))));

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(alloc);
    try out.print(alloc,
        \\import React from "react";
        \\import {{ AbsoluteFill, Composition, Sequence }} from "remotion";
        \\
        \\export const SovereignMain: React.FC = () => {{
        \\  return (
        \\    <AbsoluteFill style={{{{ backgroundColor: "#000", fontFamily: "Freesentation 8, sans-serif" }}}}>
        \\
    , .{});

    if (root.get("clips")) |cv| {
        if (cv == .array) {
            for (cv.array.items) |item| {
                if (item != .object) continue;
                const co = item.object;
                const st = jsonFloat(co.get("start") orelse .{ .float = 0.0 }, 0.0);
                const du = jsonFloat(co.get("duration") orelse .{ .float = 2.0 }, 2.0);
                const sf: i64 = @max(0, @as(i64, @intFromFloat(@round(st * @as(f64, @floatFromInt(fps))))));
                const df: i64 = @max(1, @as(i64, @intFromFloat(@round(du * @as(f64, @floatFromInt(fps))))));
                const y = jsonInt(co.get("y") orelse .{ .integer = 1120 }, 1120);
                const sz = jsonInt(co.get("size") orelse .{ .integer = 60 }, 60);
                const txt = if (co.get("text")) |v| (if (v == .string) v.string else "") else "";
                const hl = if (co.get("hl")) |v| (if (v == .string) v.string else "") else "";
                try out.print(alloc, "      <Sequence from={{{d}}} durationInFrames={{{d}}}><div style={{{{ position: \"absolute\", top: {d}, width: \"100%\", textAlign: \"center\", color: \"#fff\", fontSize: {d} }}}}>{s}", .{
                    sf, df, y, sz, txt,
                });
                if (hl.len > 0) try out.print(alloc, " | {s}", .{hl});
                try out.appendSlice(alloc, "</div></Sequence>\n");
            }
        }
    }

    try out.print(alloc,
        \\    </AbsoluteFill>
        \\  );
        \\}};
        \\
        \\export const SovereignRoot: React.FC = () => (
        \\  <Composition id="SovereignMain" component={{SovereignMain}} durationInFrames={{{d}}} fps={{{d}}} width={{{d}}} height={{{d}}} />
        \\);
        \\
    , .{ total_f, fps, w, h });
    try sendDownload(sw, "text/plain; charset=utf-8", "SovereignComp.tsx", out.items);
}

fn findAttrFloat(slice: []const u8, key: []const u8, default: f64) f64 {
    const idx = std.mem.indexOf(u8, slice, key) orelse return default;
    var p = idx + key.len;
    while (p < slice.len and (slice[p] == '"' or slice[p] == '\'' or slice[p] == '{' or slice[p] == ' ')) : (p += 1) {}
    var e = p;
    while (e < slice.len and ((slice[e] >= '0' and slice[e] <= '9') or slice[e] == '.' or slice[e] == '-')) : (e += 1) {}
    if (e <= p) return default;
    return std.fmt.parseFloat(f64, slice[p..e]) catch default;
}

fn stripTags(alloc: std.mem.Allocator, html: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var in_tag = false;
    for (html) |ch| {
        if (ch == '<') {
            in_tag = true;
            continue;
        }
        if (ch == '>') {
            in_tag = false;
            continue;
        }
        if (!in_tag and ch != '\r' and ch != '\n' and ch != '"' and ch != '\\') {
            try out.append(alloc, ch);
        }
    }
    return out.toOwnedSlice(alloc);
}

fn handleImportComp(state: *ServerState, sw: *std.Io.net.Stream.Writer, alloc: std.mem.Allocator, body: []const u8) !void {
    const is_hf = std.mem.indexOf(u8, body, "data-start=") != null;
    const is_rem = std.mem.indexOf(u8, body, "<Sequence") != null;
    if (!is_hf and !is_rem) {
        try sendJson(sw, "400 Bad Request", "{\"ok\":false,\"error\":\"unsupported_format_expected_hyperframes_or_remotion\"}");
        return;
    }

    var comp_out: std.ArrayList(u8) = .empty;
    defer comp_out.deinit(alloc);
    try comp_out.appendSlice(alloc, "{\"width\":1080,\"height\":1920,\"fps\":30,\"duration\":63.0,\"shadow_px\":20,\"shadow_alpha\":0.64,\"grain\":0,\"depth_fx\":1,\"bg_line1\":\"SOVEREIGN\",\"bg_line2\":\"CANVAS\",\"bg_line3\":\"OS\",\"bg_size\":190,\"brand\":\"베가베리 러닝팀\",\"clips\":[\n");

    var count: usize = 0;
    var pos: usize = 0;
    if (is_hf) {
        while (std.mem.indexOfPos(u8, body, pos, "data-start=")) |hit| {
            const seg_end = std.mem.indexOfPos(u8, body, hit, "</div></div>") orelse @min(body.len, hit + 400);
            const seg = body[hit..seg_end];
            const st = findAttrFloat(seg, "data-start=", 0.0);
            const du = @max(0.4, findAttrFloat(seg, "data-duration=", 2.0));
            const gt = std.mem.indexOf(u8, seg, ">") orelse 0;
            const raw_txt = if (gt + 1 < seg.len) seg[gt + 1 ..] else "";
            const clean = try stripTags(alloc, raw_txt);
            defer alloc.free(clean);
            const trimmed = std.mem.trim(u8, clean, " \t");
            if (trimmed.len > 0) {
                if (count > 0) try comp_out.appendSlice(alloc, ",\n");
                try comp_out.print(alloc, "{{\"kind\":\"subtitle\",\"start\":{d:.2},\"duration\":{d:.2},\"enter_sec\":0.16,\"ease\":\"cubic_out\",\"slide_y\":8,\"y\":1120,\"size\":60,\"text\":\"{s}\",\"fg\":[1,1,1,1],\"accent\":[0.88,0.98,0.68,1]}}", .{
                    st, du, trimmed,
                });
                count += 1;
            }
            pos = seg_end + 1;
        }
    } else {
        while (std.mem.indexOfPos(u8, body, pos, "<Sequence")) |hit| {
            const seg_end = std.mem.indexOfPos(u8, body, hit, "</Sequence>") orelse @min(body.len, hit + 400);
            const seg = body[hit..seg_end];
            const sf = findAttrFloat(seg, "from=", 0.0);
            const df = @max(12.0, findAttrFloat(seg, "durationInFrames=", 60.0));
            const st = sf / 30.0;
            const du = df / 30.0;
            const gt = std.mem.indexOf(u8, seg, ">") orelse 0;
            const raw_txt = if (gt + 1 < seg.len) seg[gt + 1 ..] else "";
            const clean = try stripTags(alloc, raw_txt);
            defer alloc.free(clean);
            const trimmed = std.mem.trim(u8, clean, " \t");
            if (trimmed.len > 0) {
                if (count > 0) try comp_out.appendSlice(alloc, ",\n");
                try comp_out.print(alloc, "{{\"kind\":\"subtitle\",\"start\":{d:.2},\"duration\":{d:.2},\"enter_sec\":0.16,\"ease\":\"cubic_out\",\"slide_y\":8,\"y\":1120,\"size\":60,\"text\":\"{s}\",\"fg\":[1,1,1,1],\"accent\":[0.88,0.98,0.68,1]}}", .{
                    st, du, trimmed,
                });
                count += 1;
            }
            pos = seg_end + 1;
        }
    }
    try comp_out.appendSlice(alloc, "\n]}\n");

    const imp_path = WORKSPACE ++ "\\out\\imported_comp.json";
    try std.Io.Dir.cwd().writeFile(state.io, .{ .sub_path = imp_path, .data = comp_out.items });
    state.render1f(195) catch {};
    const resp = try std.fmt.allocPrint(alloc, "{{\"ok\":true,\"format\":\"{s}\",\"clips\":{d},\"saved\":\"out/imported_comp.json\",\"url\":\"./live_frame.bmp?v={d}\"}}", .{
        if (is_hf) "hyperframes" else "remotion",
        count,
        nowMs(state.io),
    });
    defer alloc.free(resp);
    try sendJson(sw, "200 OK", resp);
}

fn cmdExists(io: std.Io, name: []const u8) bool {
    var p = std.process.spawn(io, .{
        .argv = &.{ "where.exe", name },
        .stdout = .ignore,
        .stderr = .ignore,
        .create_no_window = true,
    }) catch return false;
    const term = p.wait(io) catch return false;
    return term == .exited and term.exited == 0;
}

fn ghLoggedIn(io: std.Io) bool {
    var p = std.process.spawn(io, .{
        .argv = &.{ "gh", "auth", "status" },
        .stdout = .ignore,
        .stderr = .ignore,
        .create_no_window = true,
    }) catch return false;
    const term = p.wait(io) catch return false;
    return term == .exited and term.exited == 0;
}

fn handleOsAuth(state: *ServerState, sw: *std.Io.net.Stream.Writer, alloc: std.mem.Allocator) !void {
    const io = state.io;
    const b = struct {
        fn s(v: bool) []const u8 {
            return if (v) "true" else "false";
        }
    };
    const claude_inst = cmdExists(io, "claude");
    const gemini_inst = cmdExists(io, "gemini");
    const codex_inst = cmdExists(io, "codex");
    const gh_inst = cmdExists(io, "gh");

    const claude_ok = osFileExists(io, "C:\\Users\\BASEMENT_ADMIN\\.claude\\.credentials.json") or claude_inst;
    const gemini_ok = osFileExists(io, "C:\\Users\\BASEMENT_ADMIN\\.gemini\\oauth_creds.json");
    const codex_ok = osFileExists(io, "C:\\Users\\BASEMENT_ADMIN\\.codex\\auth.json");
    const gh_ok = if (gh_inst) ghLoggedIn(io) else false;

    const body = try std.fmt.allocPrint(
        alloc,
        "{{\"ok\":true,\"clis\":{{\"claude\":{{\"installed\":{s},\"logged_in\":{s}}},\"gemini\":{{\"installed\":{s},\"logged_in\":{s}}},\"codex\":{{\"installed\":{s},\"logged_in\":{s}}},\"gh\":{{\"installed\":{s},\"logged_in\":{s}}}}}}}",
        .{
            b.s(claude_inst), b.s(claude_ok),
            b.s(gemini_inst), b.s(gemini_ok),
            b.s(codex_inst),  b.s(codex_ok),
            b.s(gh_inst),     b.s(gh_ok),
        },
    );
    defer alloc.free(body);
    try sendJson(sw, "200 OK", body);
}

fn handleOsAuthLogin(state: *ServerState, sw: *std.Io.net.Stream.Writer, alloc: std.mem.Allocator, obj: std.json.ObjectMap) !void {
    const cli_val = obj.get("cli") orelse {
        try sendJson(sw, "400 Bad Request", "{\"ok\":false,\"error\":\"missing_cli\"}");
        return;
    };
    if (cli_val != .string) {
        try sendJson(sw, "400 Bad Request", "{\"ok\":false,\"error\":\"invalid_cli\"}");
        return;
    }
    const cli = cli_val.string;
    const ps_cmd: []const u8 = if (std.mem.eql(u8, cli, "claude"))
        "claude login"
    else if (std.mem.eql(u8, cli, "gh"))
        "gh auth login --web"
    else if (std.mem.eql(u8, cli, "codex"))
        "codex login"
    else if (std.mem.eql(u8, cli, "gemini"))
        "gemini"
    else {
        try sendJson(sw, "400 Bad Request", "{\"ok\":false,\"error\":\"unsupported_cli\"}");
        return;
    };

    const launch = try std.fmt.allocPrint(alloc, "start \"Sovereign CLI OAuth ({s})\" powershell -NoExit -Command \"{s}\"", .{ cli, ps_cmd });
    defer alloc.free(launch);
    var p = try std.process.spawn(state.io, .{
        .argv = &.{ "cmd.exe", "/c", launch },
        .stdin = .ignore,
        .stdout = .ignore,
        .stderr = .ignore,
    });
    _ = p.wait(state.io) catch {};
    const body = try std.fmt.allocPrint(alloc, "{{\"ok\":true,\"cli\":\"{s}\",\"launched\":\"{s}\"}}", .{ cli, ps_cmd });
    defer alloc.free(body);
    try sendJson(sw, "200 OK", body);
}

fn osFileExists(io: std.Io, path: []const u8) bool {
    const f = std.Io.Dir.cwd().openFile(io, path, .{}) catch return false;
    f.close(io);
    return true;
}

fn handleOsStatus(state: *ServerState, sw: *std.Io.net.Stream.Writer, alloc: std.mem.Allocator) !void {
    const io = state.io;
    const b = struct {
        fn s(v: bool) []const u8 {
            return if (v) "true" else "false";
        }
    };
    const body = try std.fmt.allocPrint(
        alloc,
        "{{\"ok\":true,\"os\":\"Sovereign Canvas OS v1.0\",\"port\":8765,\"midi_path\":\"out/anatomy/zEzDcElrYgs_v2_245s.mid\",\"engines\":{{\"motion_ui\":{s},\"space_app\":{s},\"rgb_mocap\":{s},\"editorial_reverse\":{s},\"full_reverse_245s\":{s},\"asset_resolver\":{s},\"sovereign_assemble\":{s},\"gate_verify\":{s},\"timeline_audit\":{s},\"kit_1202_u2\":{s},\"audit_subs\":{s},\"ffmpeg\":{s}}}}}",
        .{
            b.s(osFileExists(io, MOTION_UI_EXE)),
            b.s(osFileExists(io, "E:\\interactions_models\\out_bin\\bin\\space_app.exe")),
            b.s(osFileExists(io, "E:\\interactions_models\\out_bin\\bin\\rgb_mocap.exe")),
            b.s(osFileExists(io, "E:\\interactions_models\\out_bin\\bin\\editorial_reverse.exe")),
            b.s(osFileExists(io, "E:\\interactions_models\\out_bin\\bin\\full_reverse_245s.exe")),
            b.s(osFileExists(io, WORKSPACE ++ "\\out\\bin\\asset_resolver.exe")),
            b.s(osFileExists(io, "E:\\interactions_models\\out_bin\\bin\\sovereign_assemble.exe")),
            b.s(osFileExists(io, WORKSPACE ++ "\\out\\bin\\gate_verify.exe")),
            b.s(osFileExists(io, WORKSPACE ++ "\\out\\bin\\timeline_audit.exe")),
            b.s(osFileExists(io, "E:\\interactions_models\\kit-1202\\kit\\model\\10th\\u2.bin")),
            b.s(osFileExists(io, "E:\\interactions_models\\sovereign-shorts-skill\\tools\\audit_subs.ps1")),
            b.s(state.ffmpeg_ok),
        },
    );
    defer alloc.free(body);
    try sendJson(sw, "200 OK", body);
}

fn readBe16(buf: []const u8, off: usize) u16 {
    return (@as(u16, buf[off]) << 8) | @as(u16, buf[off + 1]);
}

fn readBe32(buf: []const u8, off: usize) u32 {
    return (@as(u32, buf[off]) << 24) | (@as(u32, buf[off + 1]) << 16) | (@as(u32, buf[off + 2]) << 8) | @as(u32, buf[off + 3]);
}

fn readVlq(buf: []const u8, pos: *usize, end: usize) u32 {
    var val: u32 = 0;
    var i: usize = 0;
    while (pos.* < end and i < 4) : (i += 1) {
        const byte = buf[pos.*];
        pos.* += 1;
        val = (val << 7) | @as(u32, byte & 0x7F);
        if ((byte & 0x80) == 0) break;
    }
    return val;
}

fn handleOsMidi(state: *ServerState, sw: *std.Io.net.Stream.Writer, alloc: std.mem.Allocator) !void {
    const midi_path = WORKSPACE ++ "\\out\\anatomy\\zEzDcElrYgs_v2_245s.mid";
    const data = std.Io.Dir.cwd().readFileAlloc(state.io, midi_path, alloc, .limited(4 * 1024 * 1024)) catch {
        try sendJson(sw, "404 Not Found", "{\"ok\":false,\"error\":\"midi_not_found\"}");
        return;
    };
    defer alloc.free(data);

    if (data.len < 14 or !std.mem.eql(u8, data[0..4], "MThd")) {
        try sendJson(sw, "400 Bad Request", "{\"ok\":false,\"error\":\"invalid_smf\"}");
        return;
    }
    const ntracks = readBe16(data, 10);
    const tpq_raw = readBe16(data, 12);
    const tpq: f64 = if (tpq_raw == 0) 480.0 else @floatFromInt(tpq_raw);
    const sec_per_tick: f64 = 0.5 / tpq; // 120 BPM default

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(alloc);
    try out.print(alloc, "{{\"ok\":true,\"tracks\":{d},\"tpq\":{d},\"events\":[", .{ ntracks, tpq_raw });

    var pos: usize = 8 + readBe32(data, 4);
    var emitted: usize = 0;
    var total_events: usize = 0;
    var trk: usize = 0;
    while (trk < ntracks and pos + 8 <= data.len) : (trk += 1) {
        if (!std.mem.eql(u8, data[pos .. pos + 4], "MTrk")) break;
        const tlen = readBe32(data, pos + 4);
        pos += 8;
        const tend = @min(data.len, pos + tlen);
        var tick: u64 = 0;
        var running: u8 = 0;
        while (pos < tend) {
            const dt = readVlq(data, &pos, tend);
            tick += dt;
            if (pos >= tend) break;
            var status = data[pos];
            if ((status & 0x80) != 0) {
                pos += 1;
                if (status < 0xF0) running = status;
            } else {
                status = running;
            }
            if (status == 0xFF) {
                if (pos >= tend) break;
                pos += 1; // meta type
                const mlen = readVlq(data, &pos, tend);
                pos = @min(tend, pos + mlen);
            } else if (status == 0xF0 or status == 0xF7) {
                const slen = readVlq(data, &pos, tend);
                pos = @min(tend, pos + slen);
            } else {
                const hi = status & 0xF0;
                const ch = status & 0x0F;
                if (hi == 0xC0 or hi == 0xD0) {
                    if (pos < tend) pos += 1;
                } else {
                    if (pos + 2 > tend) break;
                    const d1 = data[pos];
                    const d2 = data[pos + 1];
                    pos += 2;
                    if ((hi == 0x90 and d2 > 0) or hi == 0xB0) {
                        total_events += 1;
                        if (emitted < 300 and (hi == 0x90 or (total_events % 8 == 0))) {
                            if (emitted > 0) try out.append(alloc, ',');
                            const sec = @as(f64, @floatFromInt(tick)) * sec_per_tick;
                            try out.print(alloc, "{{\"t\":{d:.2},\"ch\":{d},\"type\":\"{s}\",\"k\":{d},\"v\":{d}}}", .{
                                sec, ch, if (hi == 0x90) "note" else "cc", d1, d2,
                            });
                            emitted += 1;
                        }
                    }
                }
            }
        }
        pos = tend;
    }

    try out.print(alloc, "],\"total_events\":{d}}}", .{total_events});
    try sendJson(sw, "200 OK", out.items);
}

fn handleOsRun(state: *ServerState, sw: *std.Io.net.Stream.Writer, alloc: std.mem.Allocator, obj: std.json.ObjectMap) !void {
    const eng_val = obj.get("engine") orelse {
        try sendJson(sw, "400 Bad Request", "{\"ok\":false,\"error\":\"missing_engine\"}");
        return;
    };
    if (eng_val != .string) {
        try sendJson(sw, "400 Bad Request", "{\"ok\":false,\"error\":\"invalid_engine\"}");
        return;
    }
    const eng = eng_val.string;

    if (std.mem.eql(u8, eng, "rgb_mocap")) {
        state.state_mu.lockUncancelable(state.io);
        var bg_b: [512]u8 = undefined;
        const bg = copySlice(&bg_b, state.bgMp4());
        state.state_mu.unlock(state.io);

        var child = try std.process.spawn(state.io, .{
            .argv = &.{
                "E:\\interactions_models\\out_bin\\bin\\rgb_mocap.exe",
                bg,
                WORKSPACE ++ "\\out\\img9913\\mocap_3d.json",
                "--preview",
                DEFAULT_WEB_DIR ++ "\\os_mocap_preview.mp4",
                "--max-sec",
                "5",
            },
            .cwd = .{ .path = WORKSPACE },
            .stdin = .ignore,
            .stdout = .ignore,
            .stderr = .ignore,
            .create_no_window = true,
        });
        const term = try child.wait(state.io);
        const ok = switch (term) {
            .exited => |c| c == 0,
            else => false,
        };
        const body = try std.fmt.allocPrint(alloc, "{{\"ok\":{s},\"engine\":\"rgb_mocap\",\"url\":\"./os_mocap_preview.mp4?v={d}\"}}", .{
            if (ok) "true" else "false",
            nowMs(state.io),
        });
        defer alloc.free(body);
        try sendJson(sw, if (ok) "200 OK" else "500 Internal Server Error", body);
        return;
    }

    if (std.mem.eql(u8, eng, "audit_subs")) {
        var child = try std.process.spawn(state.io, .{
            .argv = &.{
                "powershell",
                "-NoProfile",
                "-ExecutionPolicy",
                "Bypass",
                "-File",
                "E:\\interactions_models\\sovereign-shorts-skill\\tools\\audit_subs.ps1",
                "-TsvPath",
                "E:\\interactions_models\\sovereign-shorts-skill\\out\\audio_16k.subs.tsv",
                "-OutJsonPath",
                "E:\\interactions_models\\sovereign-shorts-skill\\out\\subs_audited.json",
                "-ReportPath",
                "E:\\interactions_models\\sovereign-shorts-skill\\out\\audit_report.json",
            },
            .cwd = .{ .path = "E:\\interactions_models\\sovereign-shorts-skill" },
            .stdin = .ignore,
            .stdout = .ignore,
            .stderr = .ignore,
            .create_no_window = true,
        });
        const term = try child.wait(state.io);
        const ok = switch (term) {
            .exited => |c| c == 0,
            else => false,
        };
        const body = try std.fmt.allocPrint(alloc, "{{\"ok\":{s},\"engine\":\"audit_subs\",\"report\":\"E:/interactions_models/sovereign-shorts-skill/out/audit_report.json\"}}", .{
            if (ok) "true" else "false",
        });
        defer alloc.free(body);
        try sendJson(sw, if (ok) "200 OK" else "500 Internal Server Error", body);
        return;
    }

    try sendJson(sw, "400 Bad Request", "{\"ok\":false,\"error\":\"unknown_engine\"}");
}

fn handleIngestVideo(state: *ServerState, sw: *std.Io.net.Stream.Writer, alloc: std.mem.Allocator, headers: []const u8, body: []const u8) !void {
    const ts = @divTrunc(nowMs(state.io), 1000);
    const in_mp4 = try std.fmt.allocPrint(alloc, "{s}\\ingest_{d}.mp4", .{ OUT_ROOT, ts });
    defer alloc.free(in_mp4);
    const wav_path = try std.fmt.allocPrint(alloc, "{s}\\ingest_{d}.wav", .{ OUT_ROOT, ts });
    defer alloc.free(wav_path);
    const tsv_path = try std.fmt.allocPrint(alloc, "{s}\\ingest_{d}.subs.tsv", .{ OUT_ROOT, ts });
    defer alloc.free(tsv_path);
    const comp_path = try std.fmt.allocPrint(alloc, "{s}\\out\\ingest_{d}.comp.json", .{ WORKSPACE, ts });
    defer alloc.free(comp_path);
    const out_mp4 = try std.fmt.allocPrint(alloc, "{s}\\ingest_{d}_final.mp4", .{ OUT_ROOT, ts });
    defer alloc.free(out_mp4);

    const ctype = findHeader(headers, "Content-Type") orelse "";
    if (std.mem.indexOf(u8, ctype, "application/json") != null) {
        var parsed = try std.json.parseFromSlice(std.json.Value, alloc, body, .{});
        defer parsed.deinit();
        const src = if (parsed.value == .object) (if (parsed.value.object.get("path")) |pv| (if (pv == .string) pv.string else "") else "") else "";
        if (src.len == 0 or !fileExists(state.io, src)) {
            try sendJson(sw, "400 Bad Request", "{\"ok\":false,\"error\":\"file_not_found\"}");
            return;
        }
        const data = try std.Io.Dir.cwd().readFileAlloc(state.io, src, alloc, .limited(512 * 1024 * 1024));
        defer alloc.free(data);
        try std.Io.Dir.cwd().writeFile(state.io, .{ .sub_path = in_mp4, .data = data });
    } else {
        try std.Io.Dir.cwd().writeFile(state.io, .{ .sub_path = in_mp4, .data = body });
    }

    // 1. FFmpeg 16kHz mono WAV
    var ff = try std.process.spawn(state.io, .{
        .argv = &.{ "ffmpeg", "-y", "-v", "error", "-i", in_mp4, "-ac", "1", "-ar", "16000", wav_path },
        .stdout = .ignore,
        .stderr = .ignore,
        .create_no_window = true,
    });
    _ = ff.wait(state.io) catch {};

    // 2. kit-1202 STT
    if (fileExists(state.io, SUBS_CMD)) {
        var stt = try std.process.spawn(state.io, .{
            .argv = &.{ "cmd.exe", "/c", SUBS_CMD, wav_path },
            .cwd = .{ .path = OUT_ROOT },
            .stdout = .ignore,
            .stderr = .ignore,
            .create_no_window = true,
        });
        _ = stt.wait(state.io) catch {};
    }

    const dur = probeDuration(state.io, in_mp4);

    // 3. Build comp.json from TSV
    var jb: std.ArrayList(u8) = .empty;
    defer jb.deinit(alloc);
    const top_dur = @max(1.0, @round((dur - 4.0) * 100.0) / 100.0);
    try jb.print(alloc,
        \\{{"width":1080,"height":1920,"fps":30,"duration":{d:.2},"shadow_px":20.0,"shadow_alpha":0.64,"grain":0.0,"depth_fx":1.0,"bg_line1":"AI 자동","bg_line2":"쇼츠","bg_line3":"완성!","bg_size":215,"clips":[
        \\{{"kind":"topbar","start":2.95,"duration":{d:.2},"enter_sec":0.55,"exit_sec":0.50,"ease":"cubic_out","y":165,"align":"center","sub":"SOVEREIGN SPACE","text":"Pure Zig FFmpeg 자동 편집","size":84,"sub_size":46,"fg":[0.985,0.975,0.955,1.0],"accent":[0.88,0.98,0.68,1.0]}}
    , .{ dur, top_dur });

    if (std.Io.Dir.cwd().readFileAlloc(state.io, tsv_path, alloc, .limited(4 * 1024 * 1024))) |tsv| {
        defer alloc.free(tsv);
        var lines = std.mem.tokenizeAny(u8, tsv, "\r\n");
        _ = lines.next(); // header
        while (lines.next()) |line| {
            var cols = std.mem.splitScalar(u8, line, '\t');
            const c0 = cols.next() orelse continue;
            const c1 = cols.next() orelse continue;
            const c2 = cols.next() orelse continue;
            const c3 = cols.next() orelse continue;
            const st = std.fmt.parseFloat(f64, c0) catch continue;
            const ed = std.fmt.parseFloat(f64, c1) catch continue;
            const txt = std.mem.trim(u8, c3, " \t\"");
            if (txt.len == 0) continue;
            const is_rep = std.mem.indexOf(u8, c2, "화자1") != null;
            const d = @max(0.4, @round((ed - st - 0.04) * 100.0) / 100.0);
            try jb.print(alloc,
                \\,{{"kind":"subtitle","start":{d:.2},"duration":{d:.2},"enter_sec":0.16,"ease":"cubic_out","slide_y":8,"y":1120,"size":60,"text":"{s}","fg":{s},"accent":{s}}}
            , .{
                st,
                d,
                txt,
                if (is_rep) "[1.0,0.88,0.42,1.0]" else "[1.0,1.0,1.0,1.0]",
                if (is_rep) "[1.0,0.76,0.28,1.0]" else "[0.88,0.98,0.68,1.0]",
            });
        }
    } else |_| {}

    try jb.appendSlice(alloc, "]}\n");
    try std.Io.Dir.cwd().writeFile(state.io, .{ .sub_path = comp_path, .data = jb.items });

    const ok = try runMotionExport(state, alloc, comp_path, out_mp4, in_mp4);
    if (!ok) {
        try sendJson(sw, "500 Internal Server Error", "{\"ok\":false,\"error\":\"motion_export_failed\"}");
        return;
    }

    const web_mp4 = try std.fmt.allocPrint(alloc, "{s}\\active_final.mp4", .{state.web_dir});
    defer alloc.free(web_mp4);
    const out_bytes = try std.Io.Dir.cwd().readFileAlloc(state.io, out_mp4, alloc, .limited(512 * 1024 * 1024));
    defer alloc.free(out_bytes);
    try std.Io.Dir.cwd().writeFile(state.io, .{ .sub_path = web_mp4, .data = out_bytes });

    state.state_mu.lockUncancelable(state.io);
    state.setSlice(&state.comp_path_buf, &state.comp_path_len, comp_path);
    state.setSlice(&state.bg_mp4_buf, &state.bg_mp4_len, in_mp4);
    state.setSlice(&state.final_mp4_buf, &state.final_mp4_len, out_mp4);
    state.setSlice(&state.web_mp4_buf, &state.web_mp4_len, "active_final.mp4");
    state.state_mu.unlock(state.io);

    const resp = try std.fmt.allocPrint(alloc, "{{\"ok\":true,\"url\":\"./active_final.mp4?v={d}\",\"ai_engine\":\"pure_zig\",\"duration\":{d:.2}}}", .{ nowMs(state.io), dur });
    defer alloc.free(resp);
    try sendJson(sw, "200 OK", resp);
}

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    const port: u16 = if (args.len >= 2) (std.fmt.parseInt(u16, args[1], 10) catch 8765) else 8765;
    const web_dir: []const u8 = if (args.len >= 3) args[2] else DEFAULT_WEB_DIR;

    const state = try init.gpa.create(ServerState);
    state.* = .{
        .io = init.io,
        .gpa = init.gpa,
        .web_dir = web_dir,
    };
    state.initDefaults();
    state.ffmpeg_ok = checkFfmpeg(init.io);

    // Pre-warm persistent motion_ui.exe --daemon
    state.daemon_mu.lockUncancelable(init.io);
    state.ensureDaemonLocked() catch |err| {
        std.debug.print("[sovereign_space] daemon pre-warm warning: {any}\n", .{err});
    };
    state.daemon_mu.unlock(init.io);

    const addr = try std.Io.net.IpAddress.parseIp4("127.0.0.1", port);
    var server = try addr.listen(init.io, .{ .reuse_address = true });
    defer server.deinit(init.io);

    std.debug.print("Sovereign Space (100% Pure Zig + FFmpeg + Persistent DX11 Daemon) on http://127.0.0.1:{d} ({s}) | ffmpeg={s}\n", .{
        port, web_dir, if (state.ffmpeg_ok) "OK" else "MISSING",
    });

    while (true) {
        const stream = server.accept(init.io) catch continue;
        const t = std.Thread.spawn(.{}, handleClient, .{ state, stream }) catch {
            stream.close(init.io);
            continue;
        };
        t.detach();
    }
}
