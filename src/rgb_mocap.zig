//! rgb_mocap.zig — 100% Pure Zig + DirectML GPU Monocular RGB 3D Motion Capture (RTMW3D-X 133-Keypoint SimCC)
//! Zero Python, Zero PyTorch. Direct ffmpeg RGBA decode -> RTMW3D-X ONNX (DirectML GPU) -> 3D Joints JSON + Skeleton Preview MP4.
const std = @import("std");
const ort = @import("ort.zig");
const L = std.unicode.utf8ToUtf16LeStringLiteral;

const SW: usize = 1080;
const SH: usize = 1920;
const MW: usize = 288;
const MH: usize = 384;
const NK: usize = 133;
const BX: usize = 576; // MW * 2
const BY: usize = 768; // MH * 2
const BZ: usize = 576;

const Joint3D = struct {
    x: f32 = 0,
    y: f32 = 0,
    z: f32 = 0,
    score: f32 = 0,
};

const BONES = [_][2]usize{
    .{ 0, 1 }, .{ 0, 2 }, .{ 1, 3 }, .{ 2, 4 },
    .{ 5, 6 }, .{ 5, 7 }, .{ 7, 9 }, .{ 6, 8 }, .{ 8, 10 },
    .{ 5, 11 }, .{ 6, 12 }, .{ 11, 12 },
    .{ 11, 13 }, .{ 13, 15 }, .{ 12, 14 }, .{ 14, 16 },
};

fn readExact(r: *std.Io.File.Reader, dst: []u8) !bool {
    var got: usize = 0;
    while (got < dst.len) {
        const n = r.interface.readSliceShort(dst[got..]) catch return false;
        if (n == 0) return false;
        got += n;
    }
    return true;
}

// Crop 3:4 center region (1080 x 1440, y=240..1680) -> resize to 288x384 BGR ImageNet normalized
const CROP_Y0: usize = 240;
const CROP_H: usize = 1440; // 1080 * 4 / 3

fn prepRtmw3d(src: []const u8, out: []f32) void {
    // MMPose RTMPose/RTMW3D standard BGR normalization: mean=[123.675, 116.28, 103.53], std=[58.395, 57.12, 57.375]
    const mean = [3]f32{ 123.675, 116.28, 103.53 };
    const inv_sd = [3]f32{ 1.0 / 58.395, 1.0 / 57.12, 1.0 / 57.375 };
    const plane: usize = MW * MH;
    for (0..MH) |y| {
        const sy: usize = CROP_Y0 + (y * CROP_H) / MH;
        const row: usize = sy * SW;
        for (0..MW) |x| {
            const sx: usize = (x * SW) / MW;
            const p: usize = (row + sx) * 4;
            const r: f32 = @floatFromInt(src[p]);
            const g: f32 = @floatFromInt(src[p + 1]);
            const b: f32 = @floatFromInt(src[p + 2]);
            const idx: usize = y * MW + x;
            // Channel order: R, G, B (standard MMPose to_rgb=True)
            out[idx] = (r - mean[0]) * inv_sd[0];
            out[plane + idx] = (g - mean[1]) * inv_sd[1];
            out[2 * plane + idx] = (b - mean[2]) * inv_sd[2];
        }
    }
}

fn decodeSimcc(sx: []const f32, sy: []const f32, sz: []const f32, out: *[23]Joint3D) void {
    for (0..23) |k| {
        const ox = sx[k * BX .. (k + 1) * BX];
        const oy = sy[k * BY .. (k + 1) * BY];
        const oz = sz[k * BZ .. (k + 1) * BZ];

        var ix: usize = 0;
        var mx: f32 = ox[0];
        for (1..BX) |i| {
            if (ox[i] > mx) { mx = ox[i]; ix = i; }
        }
        var iy: usize = 0;
        var my: f32 = oy[0];
        for (1..BY) |i| {
            if (oy[i] > my) { my = oy[i]; iy = i; }
        }
        var iz: usize = 0;
        var mz: f32 = oz[0];
        for (1..BZ) |i| {
            if (oz[i] > mz) { mz = oz[i]; iz = i; }
        }

        const px = (@as(f32, @floatFromInt(ix)) * 0.5) * (@as(f32, @floatFromInt(SW)) / @as(f32, @floatFromInt(MW)));
        const py = @as(f32, @floatFromInt(CROP_Y0)) + (@as(f32, @floatFromInt(iy)) * 0.5) * (@as(f32, @floatFromInt(CROP_H)) / @as(f32, @floatFromInt(MH)));
        const pz = (@as(f32, @floatFromInt(iz)) / @as(f32, @floatFromInt(BZ)) - 0.5) * 2.0;
        const sc = @min(mx, my);
        out[k] = .{ .x = px, .y = py, .z = pz, .score = sc };
    }
}

fn putPx(buf: []u8, x: i32, y: i32, r: u8, g: u8, b: u8) void {
    if (x < 0 or y < 0 or x >= @as(i32, @intCast(SW)) or y >= @as(i32, @intCast(SH))) return;
    const p: usize = (@as(usize, @intCast(y)) * SW + @as(usize, @intCast(x))) * 4;
    buf[p] = r;
    buf[p + 1] = g;
    buf[p + 2] = b;
    buf[p + 3] = 255;
}

fn drawDisk(buf: []u8, cx: i32, cy: i32, rad: i32, r: u8, g: u8, b: u8) void {
    var dy: i32 = -rad;
    while (dy <= rad) : (dy += 1) {
        var dx: i32 = -rad;
        while (dx <= rad) : (dx += 1) {
            if (dx * dx + dy * dy <= rad * rad) putPx(buf, cx + dx, cy + dy, r, g, b);
        }
    }
}

fn drawLine(buf: []u8, x0: i32, y0: i32, x1: i32, y1: i32, r: u8, g: u8, b: u8) void {
    const dx = @as(f32, @floatFromInt(x1 - x0));
    const dy = @as(f32, @floatFromInt(y1 - y0));
    const steps: i32 = @max(1, @as(i32, @intFromFloat(@max(@abs(dx), @abs(dy)))));
    var i: i32 = 0;
    while (i <= steps) : (i += 1) {
        const t = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(steps));
        const px: i32 = x0 + @as(i32, @intFromFloat(dx * t));
        const py: i32 = y0 + @as(i32, @intFromFloat(dy * t));
        drawDisk(buf, px, py, 3, r, g, b);
    }
}

fn drawSkeleton(buf: []u8, joints: *const [23]Joint3D) void {
    for (BONES) |b| {
        const a = joints[b[0]];
        const c = joints[b[1]];
        if (a.score < 0.25 or c.score < 0.25) continue;
        drawLine(buf, @intFromFloat(a.x), @intFromFloat(a.y), @intFromFloat(c.x), @intFromFloat(c.y), 224, 250, 176);
    }
    for (0..17) |k| {
        const j = joints[k];
        if (j.score < 0.25) continue;
        // Depth-tinted joint color: closer=cyan, deeper=gold
        const near: u8 = @intFromFloat(std.math.clamp((0.5 - j.z) * 255.0, 40.0, 255.0));
        drawDisk(buf, @intFromFloat(j.x), @intFromFloat(j.y), 7, 255 - near / 2, 230, near);
    }
}

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    if (args.len < 3) {
        std.debug.print("Usage: rgb_mocap.exe <input_video> <out_mocap.json> [--preview <out_skel.mp4>] [--max-sec 10]\n", .{});
        return;
    }
    const in_vid = args[1];
    const out_json = args[2];
    var preview_mp4: ?[]const u8 = null;
    var max_sec: f64 = 10.0;
    var i: usize = 3;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--preview") and i + 1 < args.len) {
            preview_mp4 = args[i + 1];
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--max-sec") and i + 1 < args.len) {
            max_sec = std.fmt.parseFloat(f64, args[i + 1]) catch 10.0;
            i += 1;
        }
    }

    const o = try ort.Ort.init(L("models/ort/onnxruntime.dll"));
    const sess = try o.open(L("models/rtmw3d/rtmw3d-x-fp16w.onnx"), 0, &.{});

    const frame_rgba = try a.alloc(u8, SW * SH * 4);
    const in_tensor = try a.alloc(f32, 3 * MH * MW);
    const out_x = try a.alloc(f32, NK * BX);
    const out_y = try a.alloc(f32, NK * BY);
    const out_z = try a.alloc(f32, NK * BZ);

    const max_frames: usize = @intFromFloat(@ceil(max_sec * 30.0));
    var dec = try std.process.spawn(init.io, .{
        .argv = &.{ "ffmpeg", "-v", "error", "-i", in_vid, "-vf", "scale=1080:1920:force_original_aspect_ratio=increase,crop=1080:1920,fps=30", "-f", "rawvideo", "-pix_fmt", "rgba", "-" },
        .stdout = .pipe,
        .stderr = .ignore,
        .create_no_window = true,
    });
    var rb: [1 << 16]u8 = undefined;
    var dr: std.Io.File.Reader = .initStreaming(dec.stdout.?, init.io, &rb);

    var enc_opt: ?std.process.Child = null;
    var wb: [1 << 16]u8 = undefined;
    var ew_opt: ?std.Io.File.Writer = null;
    if (preview_mp4) |pm| {
        enc_opt = try std.process.spawn(init.io, .{
            .argv = &.{
                "ffmpeg", "-v", "error", "-y",
                "-f", "rawvideo", "-pix_fmt", "rgba", "-s", "1080x1920", "-r", "30", "-i", "-",
                "-c:v", "h264_nvenc", "-preset", "p4", "-cq", "19", "-pix_fmt", "yuv420p",
                "-movflags", "+faststart", pm,
            },
            .stdin = .pipe,
            .stdout = .ignore,
            .stderr = .ignore,
            .create_no_window = true,
        });
        ew_opt = std.Io.File.Writer.initStreaming(enc_opt.?.stdin.?, init.io, &wb);
    }

    var jb: std.ArrayList(u8) = .empty;
    defer jb.deinit(a);
    try jb.appendSlice(a, "{\"fps\":30,\"width\":1080,\"height\":1920,\"model\":\"rtmw3d-x-fp16\",\"joints_count\":23,\"frames\":[\n");

    const t0 = std.Io.Clock.awake.now(init.io);
    var f: usize = 0;
    while (f < max_frames) : (f += 1) {
        if (!(try readExact(&dr, frame_rgba))) break;
        prepRtmw3d(frame_rgba, in_tensor);
        try o.run3(sess, "input", in_tensor, &.{ 1, 3, MH, MW }, .{ "output", "1554", "1556" }, .{ out_x, out_y, out_z });

        var joints: [23]Joint3D = undefined;
        decodeSimcc(out_x, out_y, out_z, &joints);

        if (f > 0) try jb.appendSlice(a, ",\n");
        try jb.print(a, "{{\"f\":{d},\"t\":{d:.3},\"joints\":[", .{ f, @as(f64, @floatFromInt(f)) / 30.0 });
        for (0..23) |k| {
            if (k > 0) try jb.append(a, ',');
            const j = joints[k];
            try jb.print(a, "[{d:.1},{d:.1},{d:.3},{d:.2}]", .{ j.x, j.y, j.z, j.score });
        }
        try jb.appendSlice(a, "]}");

        if (ew_opt) |*ew| {
            drawSkeleton(frame_rgba, &joints);
            try ew.interface.writeAll(frame_rgba);
        }
    }

    try jb.appendSlice(a, "\n]}\n");
    if (std.fs.path.dirname(out_json)) |dir| {
        std.Io.Dir.cwd().createDirPath(init.io, dir) catch {};
    }
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = out_json, .data = jb.items });

    if (ew_opt) |*ew| {
        try ew.interface.flush();
        enc_opt.?.stdin.?.close(init.io);
        enc_opt.?.stdin = null;
        _ = enc_opt.?.wait(init.io) catch {};
    }
    dec.kill(init.io);

    const ms = @divTrunc(t0.durationTo(std.Io.Clock.awake.now(init.io)).nanoseconds, 1_000_000);
    const per_f = if (f > 0) @divTrunc(ms, @as(i96, f)) else 0;
    std.debug.print("[rgb_mocap] {s} · {d} frames · total {d} ms ({d} ms/frame)\n", .{ out_json, f, ms, per_f });
}
