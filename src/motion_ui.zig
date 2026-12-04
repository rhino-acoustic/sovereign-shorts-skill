//! motion_ui v4 — Kinetic Native Motion-UI (gooey Layer 1 + D3D11 Spatial 3D Layer 2 + ONNX Depth/Matte)
//!   1) 상단 키네틱 헤더: 어절별 스태거 마스크 리빌 + 6.5초 주기 슬롯 롤링(ticker) + 브리딩 포인트
//!   2) 어절별 실시간 키네틱 자막: 말하는 리듬에 맞춰 어절이 하나씩 켜지며 써짐
//!   3) 사람 뒤(MODNet 누끼 뒤) 거대 3D 공간 타이포(RUN EASY) + 코치 뒤 3D 밸런스 아크
const std = @import("std");
const gooey = @import("gooey");
const d3d = @import("d3d");
const ort = @import("ort.zig");
const L = std.unicode.utf8ToUtf16LeStringLiteral;

const BW = 512;
const BH = 512;

fn runBiRefNet(o: *const ort.Ort, s: *ort.c.OrtSession, src: []const u8, bx: []f32, dst: []f32) !void {
    shrinkBiRefNet(src, bx);
    try o.run(s, "input_image", bx, &.{ 1, 3, BH, BW }, "output_image", dst);
    for (dst) |*v| v.* = 1.0 / (1.0 + @exp(-std.math.clamp(v.*, -20.0, 20.0)));
}

fn shrinkBiRefNet(src: []const u8, out: []f32) void {
    const mean = [3]f32{ 0.485, 0.456, 0.406 };
    const inv_sd = [3]f32{ 1.0 / 0.229, 1.0 / 0.224, 1.0 / 0.225 };
    const plane: usize = BW * BH;
    for (0..BH) |y| {
        const sy0: usize = y * SH / BH;
        const sy1: usize = @min(SH, @max(sy0 + 1, (y + 1) * SH / BH));
        for (0..BW) |x| {
            const sx0: usize = x * SW / BW;
            const sx1: usize = @min(SW, @max(sx0 + 1, (x + 1) * SW / BW));
            var r_sum: u32 = 0;
            var g_sum: u32 = 0;
            var b_sum: u32 = 0;
            var cnt: u32 = 0;
            var sy = sy0;
            while (sy < sy1) : (sy += 1) {
                const row: usize = sy * SW;
                var sx = sx0;
                while (sx < sx1) : (sx += 1) {
                    const p: usize = (row + sx) * 4;
                    r_sum += src[p];
                    g_sum += src[p + 1];
                    b_sum += src[p + 2];
                    cnt += 1;
                }
            }
            const inv_c: f32 = 1.0 / (@as(f32, @floatFromInt(cnt)) * 255.0);
            const idx: usize = y * BW + x;
            out[idx] = (@as(f32, @floatFromInt(r_sum)) * inv_c - mean[0]) * inv_sd[0];
            out[plane + idx] = (@as(f32, @floatFromInt(g_sum)) * inv_c - mean[1]) * inv_sd[1];
            out[2 * plane + idx] = (@as(f32, @floatFromInt(b_sum)) * inv_c - mean[2]) * inv_sd[2];
        }
    }
}

const in = gooey.internals;
const ui = gooey.ui;
const Color = ui.Color;
const Renderer = in.platform.windows_renderer;

const SW = 1080;
const SH = 1920;
const MIN_MAIN_PX: f32 = 64.0; // 최소 글씨 단위 하한 (본문/자막)
const MIN_SUB_PX: f32 = 48.0; // 최소 글씨 단위 하한 (서브/보조)

const Clip = struct {
    kind: []const u8 = "subtitle", // topbar | hook | quote | typewriter | pill | cta | subtitle
    start: f64 = 0,
    duration: f64 = 3.0,
    enter_sec: f64 = 0.20,
    exit_sec: f64 = 0.18,
    ease: []const u8 = "cubic_out",
    slide_x: f32 = 0,
    slide_y: f32 = 12,
    x: f32 = 0,
    y: f32 = 1140,
    w: f32 = 960,
    @"align": []const u8 = "center",
    text: []const u8 = "",
    hl: []const u8 = "",
    tag: []const u8 = "",
    sub: []const u8 = "",
    ticker: []const []const u8 = &.{},
    size: f32 = 58,
    sub_size: f32 = 40,
    fg: [4]f32 = .{ 1.0, 1.0, 1.0, 1.0 },
    accent: [4]f32 = .{ 0.88, 0.98, 0.68, 1.0 },
    bg: [4]f32 = .{ 0.05, 0.055, 0.07, 0.56 },
};

const Comp = struct {
    width: u32 = SW,
    height: u32 = SH,
    fps: u32 = 30,
    duration: f64 = 3.0,
    shadow_px: f32 = 14.0,
    shadow_alpha: f32 = 0.58,
    grain: f32 = 0.0,
    depth_fx: f32 = 1.0,
    bg_line1: []const u8 = "초보도",
    bg_line2: []const u8 = "괜찮아",
    bg_line3: []const u8 = "",
    bg_size: f32 = 340.0,
    brand: []const u8 = "베가베리 러닝팀",
    clips: []const Clip = &.{},
};

fn computeOutroBlack(t: f64) f32 {
    for (g_comp.clips) |c| {
        if (std.mem.eql(u8, c.kind, "cta")) {
            const p = std.math.clamp((t - (c.start - 0.15)) / 0.55, 0.0, 1.0);
            return @floatCast(p * p * (3.0 - 2.0 * p));
        }
    }
    return 0.0;
}

var g_comp: Comp = .{};

const State = struct { t: f64 = 0, bg_pass: bool = false };
const App = gooey.App(State, render, .{
    .title = "motion_ui",
    .width = SW,
    .height = SH,
    .fonts = .{ .name = "Freesentation 8" },
    .limits = .standard,
    .theme = &gooey.Theme.catppuccin_latte,
});

fn evalEase(name: []const u8, raw: f64) f32 {
    const x: f32 = @floatCast(std.math.clamp(raw, 0, 1));
    if (std.mem.eql(u8, name, "linear")) return x;
    if (std.mem.eql(u8, name, "smoothstep")) return x * x * (3.0 - 2.0 * x);
    if (std.mem.eql(u8, name, "cubic_in_out")) {
        return if (x < 0.5) 4.0 * x * x * x else 1.0 - std.math.pow(f32, -2.0 * x + 2.0, 3.0) / 2.0;
    }
    if (std.mem.eql(u8, name, "expo_out")) {
        return if (x >= 1.0) 1.0 else 1.0 - std.math.pow(f32, 2.0, -10.0 * x);
    }
    if (std.mem.eql(u8, name, "spring")) {
        const d = @exp(-6.5 * x) * @cos(10.5 * x);
        return std.math.clamp(1.0 - d, 0, 1.04);
    }
    const inv = 1.0 - x;
    return 1.0 - inv * inv * inv;
}

fn rgba(v: [4]f32, mul_a: f32) ui.ColorToken {
    return .{ .rgba = Color.rgba(v[0], v[1], v[2], std.math.clamp(v[3] * mul_a, 0, 1)) };
}

const WordItem = struct {
    text: []const u8,
    size: u16,
    col: ui.ColorToken,
    top_pad: f32,
    pub fn render(self: WordItem, cx: *gooey.Cx) void {
        cx.render(ui.box(.{ .style = .{ .padding = .{ .left = 0, .right = 0, .top = @max(0, self.top_pad), .bottom = 0 } } }, .{
            ui.text(self.text, .{ .size = self.size, .color = self.col }),
        }));
    }
};

fn splitWords(s: []const u8, out: [][]const u8) usize {
    var n: usize = 0;
    var it = std.mem.tokenizeScalar(u8, s, ' ');
    while (it.next()) |w| {
        if (n >= out.len) break;
        out[n] = w;
        n += 1;
    }
    return n;
}

const LayerClip = struct {
    c: Clip,
    t: f64,

    pub fn render(self: LayerClip, cx: *gooey.Cx) void {
        const local = self.t - self.c.start;
        if (local < 0 or local > self.c.duration) return;

        const e_in = evalEase(self.c.ease, local / @max(0.04, self.c.enter_sec));
        const left = self.c.duration - local;
        const e_out: f32 = if (left < self.c.exit_sec) evalEase("cubic_out", left / @max(0.04, self.c.exit_sec)) else 1.0;
        const a = std.math.clamp(e_in, 0, 1) * std.math.clamp(e_out, 0, 1);
        const dx: f32 = (1.0 - e_in) * self.c.slide_x;
        const dy: f32 = (1.0 - e_in) * self.c.slide_y;

        const main_px = @max(MIN_MAIN_PX, self.c.size);
        const sub_px = @max(MIN_SUB_PX, self.c.sub_size);
        const top_pad = @max(0, self.c.y + dy);
        const align_box = ui.Alignment{ .cross = if (std.mem.eql(u8, self.c.@"align", "left")) .start else if (std.mem.eql(u8, self.c.@"align", "right")) .end else .center };

        if (std.mem.eql(u8, self.c.kind, "topbar")) {
            // 단어별 순차 디졸브 (위치 이동·클리핑 제거)
            var raw_words: [8][]const u8 = undefined;
            const wn = splitWords(self.c.text, &raw_words);
            var witems: [8]WordItem = undefined;
            const sz_u: u16 = @intFromFloat(main_px);
            for (0..wn) |wi| {
                const delay = 0.08 + @as(f64, @floatFromInt(wi)) * 0.08;
                const we = evalEase("cubic_out", (local - delay) / 0.28);
                const wa = std.math.clamp(we, 0, 1) * std.math.clamp(e_out, 0, 1);
                witems[wi] = .{
                    .text = raw_words[wi],
                    .size = sz_u,
                    .col = rgba(self.c.fg, wa),
                    .top_pad = 0,
                };
            }
            const wslice: []const WordItem = witems[0..wn];
            const sub_e = evalEase("cubic_out", local / 0.28);
            const sub_a = std.math.clamp(sub_e, 0, 1) * std.math.clamp(e_out, 0, 1);

            cx.render(ui.box(.{ .style = .{
                .width = .{ .fixed = @floatFromInt(SW) },
                .padding = .{ .left = 18, .right = 18, .top = @max(0, self.c.y), .bottom = 0 },
                .alignment = align_box,
                .gap = 4,
            } }, .{
                ui.box(.{ .style = .{ .height = .{ .fixed = sub_px * 1.12 }, .alignment = .{ .cross = .center } } }, .{
                    ui.text(self.c.sub, .{ .size = @intFromFloat(sub_px), .color = rgba(self.c.fg, sub_a) }),
                }),
                ui.box(.{ .style = .{ .direction = .row, .gap = 18, .height = .{ .fixed = main_px * 1.12 }, .alignment = .{ .cross = .start } } }, wslice),
            }));
        } else if (std.mem.eql(u8, self.c.kind, "subtitle")) {
            // 단어별 순차 디졸브 (밑에서 올라오는 이동·클리핑 제거)
            const sz_u: u16 = @intFromFloat(main_px);
            var w1: [8][]const u8 = undefined;
            var w2: [8][]const u8 = undefined;
            const n1 = splitWords(self.c.text, &w1);
            const line2_src = if (self.c.hl.len > 0) self.c.hl else self.c.sub;
            const n2 = if (line2_src.len > 0) splitWords(line2_src, &w2) else 0;

            var items1: [8]WordItem = undefined;
            for (0..n1) |wi| {
                const delay = @as(f64, @floatFromInt(wi)) * 0.055;
                const we = evalEase("cubic_out", (local - delay) / 0.24);
                const wa = std.math.clamp(we, 0, 1) * std.math.clamp(e_out, 0, 1);
                items1[wi] = .{
                    .text = w1[wi],
                    .size = sz_u,
                    .col = rgba(self.c.fg, wa),
                    .top_pad = 0,
                };
            }
            var items2: [8]WordItem = undefined;
            const l2_col = if (self.c.hl.len > 0) self.c.accent else self.c.fg;
            for (0..n2) |wi| {
                const delay = @as(f64, @floatFromInt(n1 + wi)) * 0.055;
                const we = evalEase("cubic_out", (local - delay) / 0.24);
                const wa = std.math.clamp(we, 0, 1) * std.math.clamp(e_out, 0, 1);
                items2[wi] = .{
                    .text = w2[wi],
                    .size = sz_u,
                    .col = rgba(l2_col, wa),
                    .top_pad = 0,
                };
            }
            const s1: []const WordItem = items1[0..n1];
            const s2: []const WordItem = items2[0..n2];
            const fixed_top = @max(0, self.c.y);

            if (n2 > 0) {
                cx.render(ui.box(.{ .style = .{
                    .width = .{ .fixed = @floatFromInt(SW) },
                    .padding = .{ .left = 24, .right = 24, .top = fixed_top, .bottom = 0 },
                    .alignment = align_box,
                    .gap = 4,
                } }, .{
                    ui.box(.{ .style = .{ .direction = .row, .gap = 14, .height = .{ .fixed = main_px * 1.12 } } }, s1),
                    ui.box(.{ .style = .{ .direction = .row, .gap = 14, .height = .{ .fixed = main_px * 1.12 } } }, s2),
                }));
            } else {
                cx.render(ui.box(.{ .style = .{
                    .width = .{ .fixed = @floatFromInt(SW) },
                    .padding = .{ .left = 24, .right = 24, .top = fixed_top, .bottom = 0 },
                    .alignment = align_box,
                } }, .{
                    ui.box(.{ .style = .{ .direction = .row, .gap = 14, .height = .{ .fixed = main_px * 1.12 } } }, s1),
                }));
            }
        } else if (std.mem.eql(u8, self.c.kind, "bio")) {
            const bio_vis = std.math.clamp(e_out, 0, 1);
            const fade_a = std.math.clamp(e_in, 0, 1) * bio_vis * bio_vis;
            const slot_h: f32 = 112.0 * bio_vis;
            const base_top: f32 = @max(0, self.c.y);
            cx.render(ui.box(.{ .style = .{
                .width = .{ .fixed = @floatFromInt(SW) },
                .height = .{ .fixed = base_top + slot_h },
                .padding = .{ .left = 24, .right = 24, .top = base_top, .bottom = 0 },
                .alignment = .{ .cross = .center },
                .gap = 4,
            } }, .{
                ui.text(self.c.text, .{ .size = @intFromFloat(@max(24.0, self.c.size)), .color = rgba(self.c.fg, fade_a) }),
                ui.text(self.c.sub, .{ .size = @intFromFloat(@max(28.0, self.c.sub_size)), .color = rgba(self.c.accent, fade_a) }),
            }));
        } else if (std.mem.eql(u8, self.c.kind, "cta")) {
            cx.render(ui.box(.{ .style = .{
                .width = .{ .fixed = @floatFromInt(SW) },
                .height = .{ .fixed = @floatFromInt(SH) },
                .padding = .{ .left = 24, .right = 24, .top = @max(0, self.c.y), .bottom = 0 },
                .alignment = .{ .cross = .center },
                .gap = 0,
            } }, .{
                ui.box(.{ .style = .{ .height = .{ .fixed = 44 }, .alignment = .{ .cross = .center } } }, .{
                    ui.text(g_comp.brand, .{ .size = 36, .color = rgba(self.c.accent, a * 0.85) }),
                }),
                ui.box(.{ .style = .{ .height = .{ .fixed = 28 } } }, .{}),
                ui.box(.{ .style = .{ .height = .{ .fixed = 112 }, .alignment = .{ .cross = .center } } }, .{
                    ui.text(self.c.text, .{ .size = @intFromFloat(main_px), .color = rgba(self.c.fg, a) }),
                }),
                ui.box(.{ .style = .{ .height = .{ .fixed = 112 }, .alignment = .{ .cross = .center } } }, .{
                    ui.text(self.c.hl, .{ .size = @intFromFloat(main_px), .color = rgba(self.c.accent, a) }),
                }),
                ui.box(.{ .style = .{ .height = .{ .fixed = 58 } } }, .{}),
                ui.box(.{ .style = .{ .height = .{ .fixed = 60 }, .alignment = .{ .cross = .center } } }, .{
                    ui.text(self.c.sub, .{ .size = @intFromFloat(sub_px), .color = rgba(self.c.fg, a * 0.94) }),
                }),
                ui.box(.{ .style = .{ .height = .{ .fixed = 573 } } }, .{}),
                ui.box(.{ .style = .{ .height = .{ .fixed = 48 }, .alignment = .{ .cross = .center } } }, .{
                    ui.text("QR 스캔 또는 프로필 링크 바로가기", .{ .size = 38, .color = rgba(self.c.fg, a * 0.84) }),
                }),
                ui.box(.{ .style = .{ .height = .{ .fixed = 10 } } }, .{}),
                ui.box(.{ .style = .{ .height = .{ .fixed = 40 }, .alignment = .{ .cross = .center } } }, .{
                    ui.text(g_comp.brand, .{ .size = 32, .color = rgba(self.c.accent, a * 0.74) }),
                }),
            }));
        } else if (std.mem.eql(u8, self.c.kind, "hook") or std.mem.eql(u8, self.c.kind, "quote")) {
            cx.render(ui.box(.{ .style = .{
                .width = .{ .fixed = @floatFromInt(SW) },
                .padding = .{ .left = 24, .right = 24, .top = @max(0, self.c.y), .bottom = 0 },
                .alignment = .{ .cross = .center },
                .gap = 8,
            } }, .{
                ui.text(self.c.text, .{ .size = @intFromFloat(main_px), .color = rgba(self.c.fg, a) }),
                ui.text(self.c.sub, .{ .size = @intFromFloat(sub_px), .color = rgba(self.c.accent, a) }),
            }));
        } else {
            _ = dx;
            cx.render(ui.box(.{ .style = .{
                .width = .{ .fixed = @floatFromInt(SW) },
                .padding = .{ .left = 56, .right = 56, .top = top_pad, .bottom = 0 },
                .alignment = .{ .cross = .center },
                .gap = 18,
            } }, .{
                ui.text(self.c.text, .{ .size = @intFromFloat(main_px), .color = rgba(self.c.fg, a) }),
                ui.text(self.c.sub, .{ .size = @intFromFloat(sub_px), .color = rgba(self.c.fg, a * 0.88) }),
            }));
        }
    }
};

fn render(cx: *gooey.Cx) void {
    const s = cx.state(State);
    if (s.bg_pass) {
        const sz_u: u16 = @intFromFloat(g_comp.bg_size);
        const lh = g_comp.bg_size * 0.86;
        cx.render(ui.box(.{ .style = .{
            .width = .{ .fixed = @floatFromInt(SW) },
            .height = .{ .fixed = @floatFromInt(SH) },
            .padding = .{ .left = 0, .right = 0, .top = if (g_comp.bg_line3.len > 0) 185.0 else 230.0, .bottom = 0 },
            .alignment = .{ .cross = .center },
            .gap = 0,
        } }, .{
            ui.box(.{ .style = .{ .height = .{ .fixed = lh }, .alignment = .{ .cross = .center } } }, .{
                ui.text(g_comp.bg_line1, .{ .size = sz_u, .color = rgba(.{ 0.99, 0.985, 0.97, 1.0 }, 1.0) }),
            }),
            ui.box(.{ .style = .{ .height = .{ .fixed = lh }, .alignment = .{ .cross = .center } } }, .{
                ui.text(g_comp.bg_line2, .{ .size = sz_u, .color = rgba(.{ 0.99, 0.985, 0.97, 1.0 }, 1.0) }),
            }),
            ui.box(.{ .style = .{ .height = .{ .fixed = if (g_comp.bg_line3.len > 0) lh else 0.0 }, .alignment = .{ .cross = .center } } }, .{
                ui.text(g_comp.bg_line3, .{ .size = sz_u, .color = rgba(.{ 0.99, 0.985, 0.97, 1.0 }, 1.0) }),
            }),
        }));
        return;
    }

    for (g_comp.clips) |c| {
        const local = s.t - c.start;
        if (local < 0 or local > c.duration) continue;
        if (std.mem.eql(u8, c.kind, "cta")) {
            cx.render(ui.box(.{ .style = .{ .width = .{ .fixed = @floatFromInt(SW) }, .height = .{ .fixed = @floatFromInt(SH) } } }, .{
                LayerClip{ .c = c, .t = s.t },
            }));
            return;
        }
    }

    var top_clips: [8]LayerClip = undefined;
    var top_n: usize = 0;
    var bot_clips: [16]LayerClip = undefined;
    var bot_n: usize = 0;

    var has_bio = false;
    for (g_comp.clips) |c| {
        const local = s.t - c.start;
        if (local < 0 or local > c.duration) continue;
        if (std.mem.eql(u8, c.kind, "bio") and c.y >= 560) {
            has_bio = true;
            if (bot_n < bot_clips.len) {
                var adj = c;
                adj.y = @max(0, c.y - 560);
                bot_clips[bot_n] = .{ .c = adj, .t = s.t };
                bot_n += 1;
            }
        }
    }
    for (g_comp.clips) |c| {
        const local = s.t - c.start;
        if (local < 0 or local > c.duration) continue;
        if (std.mem.eql(u8, c.kind, "bio") and c.y >= 560) continue;
        if (c.y < 560) {
            if (top_n < top_clips.len) {
                top_clips[top_n] = .{ .c = c, .t = s.t };
                top_n += 1;
            }
        } else {
            if (bot_n < bot_clips.len) {
                var adj = c;
                adj.y = if (has_bio and std.mem.eql(u8, c.kind, "subtitle")) 0 else @max(0, c.y - 560);
                bot_clips[bot_n] = .{ .c = adj, .t = s.t };
                bot_n += 1;
            }
        }
    }
    const top_slice: []const LayerClip = top_clips[0..top_n];
    const bot_slice: []const LayerClip = bot_clips[0..bot_n];
    cx.render(ui.box(.{ .style = .{ .width = .{ .fixed = @floatFromInt(SW) }, .height = .{ .fixed = @floatFromInt(SH) } } }, .{
        ui.box(.{ .style = .{ .width = .{ .fixed = @floatFromInt(SW) }, .height = .{ .fixed = 560 } } }, top_slice),
        ui.box(.{ .style = .{ .width = .{ .fixed = @floatFromInt(SW) }, .height = .{ .fixed = @floatFromInt(SH - 560) } } }, bot_slice),
    }));
}

const Sink = struct {
    r: *Renderer,
    core: *in.window.Window,
    g: d3d.Device,
    target: d3d.Target,
    bg_target: d3d.Target,
    use_bg_target: bool = false,
    fn present(context: *anyopaque, frame: *const in.window.PackedFrame, _: *const in.records.Frame, _: gooey.Color) void {
        const k: *Sink = @ptrCast(@alignCast(context));
        in.backend.uploadPendingAtlases(k.r, k.core.resources.atlas_uploads, k.core.atlas_consumer_key);
        const dst = if (k.use_bg_target) k.bg_target.rtv else k.target.rtv;
        _ = k.r.encode(@ptrCast(@alignCast(dst)), frame, .{ .size_px = .{ .width = SW, .height = SH }, .scale_factor = 1 }, Color.rgba(0, 0, 0, 0));
    }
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

fn writeBmp24(io: std.Io, path: []const u8, rgba_buf: []const u8, out_bmp: []u8) !void {
    const img_size: u32 = SW * SH * 3;
    const file_size: u32 = 54 + img_size;
    @memset(out_bmp[0..54], 0);
    out_bmp[0] = 'B';
    out_bmp[1] = 'M';
    std.mem.writeInt(u32, out_bmp[2..6], file_size, .little);
    std.mem.writeInt(u32, out_bmp[10..14], 54, .little);
    std.mem.writeInt(u32, out_bmp[14..18], 40, .little);
    std.mem.writeInt(i32, out_bmp[18..22], @intCast(SW), .little);
    std.mem.writeInt(i32, out_bmp[22..26], -@as(i32, @intCast(SH)), .little); // top-down
    std.mem.writeInt(u16, out_bmp[26..28], 1, .little);
    std.mem.writeInt(u16, out_bmp[28..30], 24, .little);
    std.mem.writeInt(u32, out_bmp[34..38], img_size, .little);
    var si: usize = 0;
    var di: usize = 54;
    const px_cnt: usize = SW * SH;
    const blocks4: usize = px_cnt / 4;
    for (0..blocks4) |_| {
        // 4-pixel batched RGBA->BGR24 unroll (adopted from batched SIMD loop pattern)
        out_bmp[di + 0] = rgba_buf[si + 2];
        out_bmp[di + 1] = rgba_buf[si + 1];
        out_bmp[di + 2] = rgba_buf[si + 0];
        out_bmp[di + 3] = rgba_buf[si + 6];
        out_bmp[di + 4] = rgba_buf[si + 5];
        out_bmp[di + 5] = rgba_buf[si + 4];
        out_bmp[di + 6] = rgba_buf[si + 10];
        out_bmp[di + 7] = rgba_buf[si + 9];
        out_bmp[di + 8] = rgba_buf[si + 8];
        out_bmp[di + 9] = rgba_buf[si + 14];
        out_bmp[di + 10] = rgba_buf[si + 13];
        out_bmp[di + 11] = rgba_buf[si + 12];
        si += 16;
        di += 12;
    }
    var f = try std.Io.Dir.cwd().createFile(io, path, .{});
    defer f.close(io);
    try f.writePositionalAll(io, out_bmp, 0);
}

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    const is_daemon = (args.len >= 2 and std.mem.eql(u8, args[1], "--daemon"));
    if (!is_daemon) {
        if (args.len < 3) return error.Usage;
        const json_bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, args[1], a, .limited(4 * 1024 * 1024));
        g_comp = try std.json.parseFromSliceLeaky(Comp, a, json_bytes, .{ .ignore_unknown_fields = true });
    }

    var bg_video: ?[]const u8 = null;
    var logo_path: ?[]const u8 = null;
    var logo_y: i32 = 76;
    var logo_h: i32 = 76;
    var logo_align: []const u8 = "center";
    var qr_path: ?[]const u8 = null;
    var only: ?usize = null;
    var use_depth: bool = true;
    var i: usize = 3;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--bg") and i + 1 < args.len) {
            bg_video = args[i + 1];
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--logo") and i + 1 < args.len) {
            logo_path = args[i + 1];
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--logo-y") and i + 1 < args.len) {
            logo_y = std.fmt.parseInt(i32, args[i + 1], 10) catch 64;
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--logo-h") and i + 1 < args.len) {
            logo_h = std.fmt.parseInt(i32, args[i + 1], 10) catch 44;
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--logo-align") and i + 1 < args.len) {
            logo_align = args[i + 1];
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--qr") and i + 1 < args.len) {
            qr_path = args[i + 1];
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--no-depth")) {
            use_depth = false;
        } else {
            only = try std.fmt.parseInt(usize, args[i], 10);
        }
    }

    const app = try init.gpa.create(App);
    try app.initHeadless(init.gpa, init.io, .{ .scale_factor = 1 });
    const r = try init.gpa.create(Renderer);
    try r.initInPlace(&.{ .native = null, .size_px = .{ .width = SW, .height = SH }, .scale_factor = 1 }, &in.backend.RenderLimits.fromResourceLimits(&App.limits_reserved));
    var k = Sink{ .r = r, .core = &app.window, .g = try .adopt(r.device.device, r.device.context), .target = undefined, .bg_target = undefined };
    k.target = try k.g.target(SW, SH, 87);
    k.bg_target = try k.g.target(SW, SH, 87);
    const screen = try k.g.target(SW, SH, d3d.fmt_rgba8);
    const stage = try k.g.staging(SW, SH, d3d.fmt_rgba8);
    const hlsl = @embedFile("motion_ui.hlsl");
    const vs = try k.g.shader(hlsl, "full_vs", false);
    const ps_ui = try k.g.shader(hlsl, "comp_ps", true);
    const ps_sp = try k.g.shader(hlsl, "comp_spatial_ps", true);
    const cb = try k.g.constants(32);

    app.window.resources.registerAtlasConsumer(@intFromPtr(&k));
    app.window.atlas_consumer_key = @intFromPtr(&k);
    app.window.presenter = .{ .context = &k, .draw = Sink.present };

    const buf = try a.alloc(u8, SW * SH * 4);
    const base: u64 = 1_000_000_000;

    if (is_daemon) {
        const device = std.fmt.parseInt(c_int, init.environ_map.get("LIVE_DEVICE") orelse "1", 10) catch 1;
        var o_opt: ?ort.Ort = null;
        var matte_s_opt: ?*ort.c.OrtSession = null;
        const tex_bg = try k.g.sheet(SW, SH, d3d.fmt_rgba8);
        const tex_m = try k.g.sheet(BW, BH, 41);
        const tex_d = try k.g.sheet(SW, SH, d3d.fmt_rgba8);
        const tex_qr = try k.g.sheet(360, 360, d3d.fmt_rgba8);
        {
            const qr_rgba = try a.alloc(u8, 360 * 360 * 4);
            @memset(qr_rgba, 0);
            if (std.Io.Dir.cwd().access(init.io, "assets/taling_vegavery_qr.png", .{})) |_| {
                var qproc = try std.process.spawn(init.io, .{
                    .argv = &.{ "ffmpeg", "-v", "error", "-i", "assets/taling_vegavery_qr.png", "-vf", "scale=360:360:flags=neighbor,format=rgba", "-frames:v", "1", "-f", "rawvideo", "-pix_fmt", "rgba", "-" },
                    .stdout = .pipe,
                    .stderr = .ignore,
                    .create_no_window = true,
                });
                var qrb: [1 << 16]u8 = undefined;
                var qdr: std.Io.File.Reader = .initStreaming(qproc.stdout.?, init.io, &qrb);
                _ = readExact(&qdr, qr_rgba) catch false;
                _ = qproc.wait(init.io) catch {};
            } else |_| {}
            k.g.enter();
            k.g.fill(tex_qr, qr_rgba.ptr, 360 * 4);
        }
        const bg_curr = try a.alloc(u8, SW * SH * 4);
        const logo_rgba = try a.alloc(u8, SW * SH * 4);
        const bmp_buf = try a.alloc(u8, 54 + SW * SH * 3);
        const bx = try a.alloc(f32, BW * BH * 3);
        const a_med = try a.alloc(f32, BW * BH);
        @memset(logo_rgba, 0);
        @memset(a_med, 0);
        k.g.enter();
        k.g.fill(tex_d, logo_rgba.ptr, SW * 4);

        var cached_fi: ?usize = null;
        var cached_bg_buf: [512]u8 = undefined;
        var cached_bg_len: usize = 0;
        var cached_matte_ok: bool = false;
        var cached_logo_buf: [512]u8 = undefined;
        var cached_logo_len: usize = 0;

        var in_buf: [4096]u8 = undefined;
        var out_buf: [256]u8 = undefined;
        var stdin_r: std.Io.File.Reader = .initStreaming(std.Io.File.stdin(), init.io, &in_buf);
        var stdout_w: std.Io.File.Writer = .initStreaming(std.Io.File.stdout(), init.io, &out_buf);
        try stdout_w.interface.writeAll("READY\n");
        try stdout_w.interface.flush();

        var line_buf: [2048]u8 = undefined;
        while (true) {
            var line_len: usize = 0;
            var eof = false;
            while (line_len < line_buf.len) {
                var ch: [1]u8 = undefined;
                const n = stdin_r.interface.readSliceShort(&ch) catch {
                    eof = true;
                    break;
                };
                if (n == 0) {
                    eof = true;
                    break;
                }
                if (ch[0] == '\n') break;
                if (ch[0] != '\r') {
                    line_buf[line_len] = ch[0];
                    line_len += 1;
                }
            }
            if (eof and line_len == 0) break;
            if (line_len == 0) continue;

            var req_arena = std.heap.ArenaAllocator.init(init.gpa);
            defer req_arena.deinit();
            const ra = req_arena.allocator();

            var it = std.mem.splitScalar(u8, line_buf[0..line_len], '\t');
            const comp_path = it.next() orelse continue;
            const out_png = it.next() orelse continue;
            const bg_p = it.next() orelse continue;
            const fi_str = it.next() orelse "0";
            const lp_str = it.next() orelse "";
            const ly_str = it.next() orelse "64";
            const lh_str = it.next() orelse "54";
            const la_str = it.next() orelse "center";

            const fi = std.fmt.parseInt(usize, fi_str, 10) catch 0;
            const ly = std.fmt.parseInt(i32, ly_str, 10) catch 64;
            const lh = std.fmt.parseInt(i32, lh_str, 10) catch 54;

            const jbytes = std.Io.Dir.cwd().readFileAlloc(init.io, comp_path, ra, .limited(4 * 1024 * 1024)) catch {
                try stdout_w.interface.writeAll("ERR_COMP\n");
                try stdout_w.interface.flush();
                continue;
            };
            g_comp = std.json.parseFromSliceLeaky(Comp, ra, jbytes, .{ .ignore_unknown_fields = true }) catch {
                try stdout_w.interface.writeAll("ERR_JSON\n");
                try stdout_w.interface.flush();
                continue;
            };

            const t = @as(f64, @floatFromInt(fi)) / @as(f64, @floatFromInt(g_comp.fps));
            const bg_same = (cached_fi != null and cached_fi.? == fi and std.mem.eql(u8, cached_bg_buf[0..cached_bg_len], bg_p));
            if (!bg_same) {
                const t_str = try std.fmt.allocPrint(ra, "{d:.3}", .{t});
                var dec1 = try std.process.spawn(init.io, .{
                    .argv = &.{ "ffmpeg", "-v", "error", "-ss", t_str, "-i", bg_p, "-vf", "scale=1080:1920:force_original_aspect_ratio=increase,crop=1080:1920", "-frames:v", "1", "-f", "rawvideo", "-pix_fmt", "rgba", "-" },
                    .stdout = .pipe,
                    .stderr = .ignore,
                    .create_no_window = true,
                });
                var rb1: [1 << 16]u8 = undefined;
                var dr1: std.Io.File.Reader = .initStreaming(dec1.stdout.?, init.io, &rb1);
                _ = readExact(&dr1, bg_curr) catch false;
                _ = dec1.wait(init.io) catch {};
                k.g.enter();
                k.g.fill(tex_bg, bg_curr.ptr, SW * 4);
                cached_fi = fi;
                cached_bg_len = @min(bg_p.len, cached_bg_buf.len);
                @memcpy(cached_bg_buf[0..cached_bg_len], bg_p[0..cached_bg_len]);
                cached_matte_ok = false;
            }

            const bg_gate: f32 = if (t < 2.2) 1.0 else if (t < 2.6) @floatCast((2.6 - t) / 0.4) else 0.0;
            if (g_comp.depth_fx > 0.01 and bg_gate > 0.005) {
                if (!cached_matte_ok) {
                    if (o_opt == null) {
                        o_opt = try ort.Ort.init(L("models/ort/onnxruntime.dll"));
                        matte_s_opt = try o_opt.?.open(L("models/birefnet512/model_fp16.onnx"), device, &.{});
                    }
                    try runBiRefNet(&o_opt.?, matte_s_opt.?, bg_curr, bx, a_med);
                    k.g.enter();
                    k.g.fill(tex_m, a_med.ptr, BW * 4);
                    cached_matte_ok = true;
                }
                k.use_bg_target = true;
                app.state = .{ .t = t, .bg_pass = true };
                app.window.render_requested = true;
                app.tick(base + @as(u64, @intFromFloat(t * 1e9)));
            }

            const lkey = try std.fmt.allocPrint(ra, "{s}|{d}|{d}|{s}", .{ lp_str, ly, lh, la_str });
            if (!std.mem.eql(u8, cached_logo_buf[0..cached_logo_len], lkey)) {
                @memset(logo_rgba, 0);
                if (lp_str.len > 0) {
                    const ov_x = if (std.mem.eql(u8, la_str, "right")) "W-w-48" else if (std.mem.eql(u8, la_str, "left")) "48" else "(W-w)/2";
                    const fc = try std.fmt.allocPrint(ra, "color=c=black@0.0:s=1080x1920:d=1,format=rgba[bg];[0:v]scale=-1:{d},format=rgba[lg];[bg][lg]overlay={s}:{d}:format=auto", .{ lh, ov_x, ly });
                    var lproc = try std.process.spawn(init.io, .{
                        .argv = &.{ "ffmpeg", "-v", "error", "-i", lp_str, "-filter_complex", fc, "-frames:v", "1", "-f", "rawvideo", "-pix_fmt", "rgba", "-" },
                        .stdout = .pipe,
                        .stderr = .ignore,
                        .create_no_window = true,
                    });
                    var lrb: [1 << 16]u8 = undefined;
                    var ldr: std.Io.File.Reader = .initStreaming(lproc.stdout.?, init.io, &lrb);
                    _ = readExact(&ldr, logo_rgba) catch false;
                    _ = lproc.wait(init.io) catch {};
                }
                k.g.enter();
                k.g.fill(tex_d, logo_rgba.ptr, SW * 4);
                cached_logo_len = @min(lkey.len, cached_logo_buf.len);
                @memcpy(cached_logo_buf[0..cached_logo_len], lkey[0..cached_logo_len]);
            }

            k.use_bg_target = false;
            app.state = .{ .t = t, .bg_pass = false };
            app.window.render_requested = true;
            app.tick(base + @as(u64, @intFromFloat(t * 1e9)) + 500);

            const g = &k.g;
            g.enter();
            const cb_d = [8]f32{ @floatFromInt(SW), @floatFromInt(SH), g_comp.shadow_px, g_comp.shadow_alpha, computeOutroBlack(t), @floatCast(t), g_comp.depth_fx, bg_gate };
            g.constantsOn(cb);
            g.update(cb, &cb_d);
            g.begin(screen, vs, ps_sp, .off);
            g.bindPixel(0, k.target.srv);
            g.bindPixel(1, tex_bg.srv);
            g.bindPixel(2, tex_m.srv);
            g.bindPixel(3, tex_d.srv);
            g.bindPixel(4, k.bg_target.srv);
            g.bindPixel(5, tex_qr.srv);
            g.draw(3, 1);
            g.unbindPixel(0);
            g.unbindPixel(1);
            g.unbindPixel(2);
            g.unbindPixel(3);
            g.unbindPixel(4);
            g.unbindPixel(5);
            try g.read(stage, screen, buf);

            if (std.mem.endsWith(u8, out_png, ".bmp")) {
                try writeBmp24(init.io, out_png, buf, bmp_buf);
            } else {
                var c1 = try std.process.spawn(init.io, .{
                    .argv = &.{ "ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgba", "-s", "1080x1920", "-i", "-", "-frames:v", "1", out_png },
                    .stdin = .pipe,
                    .stdout = .ignore,
                    .create_no_window = true,
                });
                var wb1: [1 << 16]u8 = undefined;
                var w1: std.Io.File.Writer = .initStreaming(c1.stdin.?, init.io, &wb1);
                try w1.interface.writeAll(buf);
                try w1.interface.flush();
                c1.stdin.?.close(init.io);
                c1.stdin = null;
                _ = try c1.wait(init.io);
            }

            try stdout_w.interface.writeAll("OK\n");
            try stdout_w.interface.flush();
        }
        std.process.exit(0);
    }

    const total: usize = @intFromFloat(@ceil(g_comp.duration * @as(f64, @floatFromInt(g_comp.fps))));
    const fps_str = try std.fmt.allocPrint(a, "{d}", .{g_comp.fps});

    if (bg_video) |bg| {
        if (use_depth) {
            const need_ort = if (only) |fi| (@as(f64, @floatFromInt(fi)) / @as(f64, @floatFromInt(g_comp.fps)) < 2.6) else true;
            const device = std.fmt.parseInt(c_int, init.environ_map.get("LIVE_DEVICE") orelse "1", 10) catch 1;
            var o_opt: ?ort.Ort = if (need_ort) try ort.Ort.init(L("models/ort/onnxruntime.dll")) else null;
            const matte_s_opt: ?*ort.c.OrtSession = if (o_opt) |*ov| try ov.open(L("models/birefnet512/model_fp16.onnx"), device, &.{}) else null;
            const tex_bg = try k.g.sheet(SW, SH, d3d.fmt_rgba8);
            const tex_m = try k.g.sheet(BW, BH, 41);
            const tex_d = if (logo_path != null) try k.g.sheet(SW, SH, d3d.fmt_rgba8) else try k.g.sheet(1, 1, d3d.fmt_rgba8);
            const tex_qr = if (qr_path != null) try k.g.sheet(360, 360, d3d.fmt_rgba8) else try k.g.sheet(1, 1, d3d.fmt_rgba8);
            if (qr_path) |qp| {
                const qr_rgba = try a.alloc(u8, 360 * 360 * 4);
                @memset(qr_rgba, 0);
                var qproc = try std.process.spawn(init.io, .{
                    .argv = &.{ "ffmpeg", "-v", "error", "-i", qp, "-vf", "scale=360:360:flags=neighbor,format=rgba", "-frames:v", "1", "-f", "rawvideo", "-pix_fmt", "rgba", "-" },
                    .stdout = .pipe,
                    .stderr = .ignore,
                    .create_no_window = true,
                });
                var qrb: [1 << 16]u8 = undefined;
                var qdr: std.Io.File.Reader = .initStreaming(qproc.stdout.?, init.io, &qrb);
                _ = readExact(&qdr, qr_rgba) catch false;
                _ = qproc.wait(init.io) catch {};
                k.g.enter();
                k.g.fill(tex_qr, qr_rgba.ptr, 360 * 4);
            } else {
                const empty_qr = [4]u8{ 0, 0, 0, 0 };
                k.g.enter();
                k.g.fill(tex_qr, &empty_qr, 4);
            }
            if (logo_path) |lp| {
                const logo_rgba = try a.alloc(u8, SW * SH * 4);
                @memset(logo_rgba, 0);
                const ov_x = if (std.mem.eql(u8, logo_align, "right")) "W-w-48" else if (std.mem.eql(u8, logo_align, "left")) "48" else "(W-w)/2";
                const fc = try std.fmt.allocPrint(a, "color=c=black@0.0:s=1080x1920:d=1,format=rgba[bg];[0:v]scale=-1:{d},format=rgba[lg];[bg][lg]overlay={s}:{d}:format=auto", .{ logo_h, ov_x, logo_y });
                var lproc = try std.process.spawn(init.io, .{
                    .argv = &.{ "ffmpeg", "-v", "error", "-i", lp, "-filter_complex", fc, "-frames:v", "1", "-f", "rawvideo", "-pix_fmt", "rgba", "-" },
                    .stdout = .pipe,
                    .stderr = .ignore,
                    .create_no_window = true,
                });
                var lrb: [1 << 16]u8 = undefined;
                var ldr: std.Io.File.Reader = .initStreaming(lproc.stdout.?, init.io, &lrb);
                _ = readExact(&ldr, logo_rgba) catch false;
                _ = lproc.wait(init.io) catch {};
                k.g.enter();
                k.g.fill(tex_d, logo_rgba.ptr, SW * 4);
            } else {
                const empty_px = [4]u8{ 0, 0, 0, 0 };
                k.g.enter();
                k.g.fill(tex_d, &empty_px, 4);
            }
            const bg_curr = try a.alloc(u8, SW * SH * 4);
            const bg_next = try a.alloc(u8, SW * SH * 4);
            const prev_rgba = try a.alloc(u8, SW * SH * 4);
            const bx = try a.alloc(f32, BW * BH * 3);
            const a_prev = try a.alloc(f32, BW * BH);
            const a_curr = try a.alloc(f32, BW * BH);
            const a_next = try a.alloc(f32, BW * BH);
            const a_med = try a.alloc(f32, BW * BH);
            @memset(a_prev, 0);
            @memset(a_curr, 0);
            @memset(a_next, 0);
            @memset(a_med, 0);
            var has_prev = false;
            var has_curr_a = false;
            var has_next_a = false;
            var has_prev_a = false;
            var intro_open = true;
            var bg_vis: f32 = 1.0;

            if (only) |fi| {
                const t = @as(f64, @floatFromInt(fi)) / @as(f64, @floatFromInt(g_comp.fps));
                const t_str = try std.fmt.allocPrint(a, "{d:.3}", .{t});
                var dec1 = try std.process.spawn(init.io, .{
                    .argv = &.{ "ffmpeg", "-v", "error", "-ss", t_str, "-i", bg, "-vf", "scale=1080:1920:force_original_aspect_ratio=increase,crop=1080:1920", "-frames:v", "1", "-f", "rawvideo", "-pix_fmt", "rgba", "-" },
                    .stdout = .pipe,
                    .stderr = .ignore,
                    .create_no_window = true,
                });
                var rb1: [1 << 16]u8 = undefined;
                var dr1: std.Io.File.Reader = .initStreaming(dec1.stdout.?, init.io, &rb1);
                _ = try readExact(&dr1, bg_curr);
                _ = dec1.wait(init.io) catch {};

                const bg_gate: f32 = if (t < 2.2) 1.0 else if (t < 2.6) @floatCast((2.6 - t) / 0.4) else 0.0;
                if (g_comp.depth_fx > 0.01 and bg_gate > 0.005) {
                    if (o_opt) |*ov| {
                        try runBiRefNet(ov, matte_s_opt.?, bg_curr, bx, a_med);
                    }
                    k.use_bg_target = true;
                    app.state = .{ .t = t, .bg_pass = true };
                    app.window.render_requested = true;
                    app.tick(base + @as(u64, @intFromFloat(t * 1e9)));
                }
                k.use_bg_target = false;
                app.state = .{ .t = t, .bg_pass = false };
                app.window.render_requested = true;
                app.tick(base + @as(u64, @intFromFloat(t * 1e9)) + 500);

                const g = &k.g;
                g.enter();
                g.fill(tex_bg, bg_curr.ptr, SW * 4);
                if (bg_gate > 0.005) g.fill(tex_m, a_med.ptr, BW * 4);
                const cb_d = [8]f32{ @floatFromInt(SW), @floatFromInt(SH), g_comp.shadow_px, g_comp.shadow_alpha, computeOutroBlack(t), @floatCast(t), g_comp.depth_fx, bg_gate };
                g.constantsOn(cb);
                g.update(cb, &cb_d);
                g.begin(screen, vs, ps_sp, .off);
                g.bindPixel(0, k.target.srv);
                g.bindPixel(1, tex_bg.srv);
                g.bindPixel(2, tex_m.srv);
                g.bindPixel(3, tex_d.srv);
                g.bindPixel(4, k.bg_target.srv);
                g.bindPixel(5, tex_qr.srv);
                g.draw(3, 1);
                g.unbindPixel(0);
                g.unbindPixel(1);
                g.unbindPixel(2);
                g.unbindPixel(3);
                g.unbindPixel(4);
                g.unbindPixel(5);
                try g.read(stage, screen, buf);

                var c1 = try std.process.spawn(init.io, .{
                    .argv = &.{ "ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgba", "-s", "1080x1920", "-i", "-", "-frames:v", "1", args[2] },
                    .stdin = .pipe,
                    .stdout = .ignore,
                    .create_no_window = true,
                });
                var wb1: [1 << 16]u8 = undefined;
                var w1: std.Io.File.Writer = .initStreaming(c1.stdin.?, init.io, &wb1);
                try w1.interface.writeAll(buf);
                try w1.interface.flush();
                c1.stdin.?.close(init.io);
                c1.stdin = null;
                _ = try c1.wait(init.io);
                std.debug.print("{s} · frame={d} (t={d:.2}s) · real_engine_1f=ON\n", .{ args[2], fi, t });
                std.process.exit(0);
            }

            var dec = try std.process.spawn(init.io, .{
                .argv = &.{ "ffmpeg", "-v", "error", "-i", bg, "-vf", "scale=1080:1920:force_original_aspect_ratio=increase,crop=1080:1920", "-f", "rawvideo", "-pix_fmt", "rgba", "-" },
                .stdout = .pipe,
                .stderr = .ignore,
                .create_no_window = true,
            });
            var rb: [1 << 16]u8 = undefined;
            var dr: std.Io.File.Reader = .initStreaming(dec.stdout.?, init.io, &rb);

            var enc = try std.process.spawn(init.io, .{
                .argv = &.{
                    "ffmpeg", "-v", "error", "-y",
                    "-f", "rawvideo", "-pix_fmt", "rgba", "-s", "1080x1920", "-r", fps_str, "-i", "-",
                    "-i", bg,
                    "-map", "0:v", "-map", "1:a?",
                    "-c:a", "copy",
                    "-c:v", "h264_nvenc", "-preset", "p4", "-cq", "19", "-rc", "vbr", "-g", "30",
                    "-pix_fmt", "yuv420p", "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709",
                    "-movflags", "+faststart", args[2],
                },
                .stdin = .pipe,
                .stdout = .ignore,
                .create_no_window = true,
            });
            var wb: [1 << 16]u8 = undefined;
            var w: std.Io.File.Writer = .initStreaming(enc.stdin.?, init.io, &wb);

            var has_next_bg = try readExact(&dr, bg_next);
            var f: usize = 0;
            while (f < total and has_next_bg) : (f += 1) {
                @memcpy(bg_curr, bg_next);
                has_next_bg = if (f + 1 < total) (try readExact(&dr, bg_next)) else false;
                const t = @as(f64, @floatFromInt(f)) / @as(f64, @floatFromInt(g_comp.fps));
                const need_matte = intro_open or (bg_vis > 0.005);
                if (need_matte) {
                    if (has_next_a) {
                        @memcpy(a_curr, a_next);
                        has_curr_a = true;
                    } else {
                        try runBiRefNet(&o_opt.?, matte_s_opt.?, bg_curr, bx, a_curr);
                        has_curr_a = true;
                    }
                    if (has_next_bg) {
                        try runBiRefNet(&o_opt.?, matte_s_opt.?, bg_next, bx, a_next);
                        has_next_a = true;
                    } else {
                        @memcpy(a_next, a_curr);
                        has_next_a = false;
                    }
                    if (!has_prev_a) {
                        @memcpy(a_prev, a_curr);
                    }
                    // True 3-Frame Temporal Median (t-1, t, t+1): 릴리즈·잔상 0%, 1프레임 깜빡임 100% 소거
                    for (a_med, a_prev, a_curr, a_next) |*m, p0, p1, p2| {
                        m.* = @max(@min(p0, p1), @min(@max(p0, p1), p2));
                    }
                } else {
                    has_prev_a = false;
                    has_curr_a = false;
                    has_next_a = false;
                }

                // 자동 컷·에너지 노이즈 게이트 (frame_mad + matte_noise)
                var frame_mad: f64 = 0;
                var matte_noise: f64 = 0;
                if (has_prev) {
                    var fsum: u64 = 0;
                    var fcnt: u64 = 0;
                    var pi: usize = 0;
                    while (pi < bg_curr.len) : (pi += 256) {
                        const d0: i32 = @as(i32, bg_curr[pi]) - @as(i32, prev_rgba[pi]);
                        const d1: i32 = @as(i32, bg_curr[pi + 1]) - @as(i32, prev_rgba[pi + 1]);
                        const d2: i32 = @as(i32, bg_curr[pi + 2]) - @as(i32, prev_rgba[pi + 2]);
                        fsum += @abs(d0) + @abs(d1) + @abs(d2);
                        fcnt += 3;
                    }
                    frame_mad = @as(f64, @floatFromInt(fsum)) / @as(f64, @floatFromInt(@max(1, fcnt)));

                    if (need_matte and has_prev_a) {
                        var msum: f64 = 0;
                        var mcnt: u64 = 0;
                        var mi: usize = 0;
                        while (mi < a_curr.len) : (mi += 128) {
                            msum += @abs(a_curr[mi] - a_prev[mi]);
                            mcnt += 1;
                        }
                        matte_noise = msum / @as(f64, @floatFromInt(@max(1, mcnt)));
                    }
                }
                @memcpy(prev_rgba, bg_curr);
                has_prev = true;
                if (need_matte and has_curr_a) {
                    @memcpy(a_prev, a_curr);
                    has_prev_a = true;
                }

                if (intro_open and t > 1.2 and (frame_mad > 28.0 or matte_noise > 0.16 or t > 2.55)) {
                    intro_open = false;
                    std.debug.print("[GATE] intro closed at t={d:.2}s (frame_mad={d:.1}, matte_noise={d:.3})\n", .{ t, frame_mad, matte_noise });
                }
                const bg_target: f32 = if (intro_open) 1.0 else 0.0;
                const dt: f32 = 1.0 / @as(f32, @floatFromInt(g_comp.fps));
                if (bg_vis < bg_target) {
                    bg_vis = @min(bg_target, bg_vis + dt / 0.30);
                } else if (bg_vis > bg_target) {
                    bg_vis = @max(bg_target, bg_vis - dt / 0.40);
                }
                const bg_gate: f32 = bg_vis;

                // Pass 1: 사람 뒤 풀-블리드 2줄 한국어 포스터 (게이트가 열려 있거나 퇴장 모션 중일 때 렌더)
                if (g_comp.depth_fx > 0.01 and bg_gate > 0.005) {
                    k.use_bg_target = true;
                    app.state = .{ .t = t, .bg_pass = true };
                    app.window.render_requested = true;
                    app.tick(base + @as(u64, @intFromFloat(t * 1e9)));
                }

                // Pass 2: 전경 순수 타이포그래피
                k.use_bg_target = false;
                app.state = .{ .t = t, .bg_pass = false };
                app.window.render_requested = true;
                app.tick(base + @as(u64, @intFromFloat(t * 1e9)) + 500);

                const g = &k.g;
                g.enter();
                g.fill(tex_bg, bg_curr.ptr, SW * 4);
                if (need_matte) g.fill(tex_m, a_med.ptr, BW * 4);
                const cb_d = [8]f32{ @floatFromInt(SW), @floatFromInt(SH), g_comp.shadow_px, g_comp.shadow_alpha, computeOutroBlack(t), @floatCast(t), g_comp.depth_fx, bg_gate };
                g.constantsOn(cb);
                g.update(cb, &cb_d);
                g.begin(screen, vs, ps_sp, .off);
                g.bindPixel(0, k.target.srv);
                g.bindPixel(1, tex_bg.srv);
                g.bindPixel(2, tex_m.srv);
                g.bindPixel(3, tex_d.srv);
                g.bindPixel(4, k.bg_target.srv);
                g.bindPixel(5, tex_qr.srv);
                g.draw(3, 1);
                g.unbindPixel(0);
                g.unbindPixel(1);
                g.unbindPixel(2);
                g.unbindPixel(3);
                g.unbindPixel(4);
                g.unbindPixel(5);
                try g.read(stage, screen, buf);
                try w.interface.writeAll(buf);
            }
            try w.interface.flush();
            enc.stdin.?.close(init.io);
            enc.stdin = null;
            _ = try enc.wait(init.io);
            _ = dec.wait(init.io) catch {};
            std.debug.print("{s} · {d}장 · {d}fps · kinetic_v4=ON\n", .{ args[2], f, g_comp.fps });
            std.process.exit(0);
        }
    }

    // fallback: 단일 PNG
    if (only) |fi| {
        const t = @as(f64, @floatFromInt(fi)) / @as(f64, @floatFromInt(g_comp.fps));
        app.state = .{ .t = t, .bg_pass = false };
        app.window.render_requested = true;
        app.tick(base + @as(u64, @intFromFloat(t * 1e9)));
        const g = &k.g;
        g.enter();
        const cb_d = [8]f32{ @floatFromInt(SW), @floatFromInt(SH), g_comp.shadow_px, g_comp.shadow_alpha, g_comp.grain, @floatCast(t), 0, 0 };
        g.constantsOn(cb);
        g.update(cb, &cb_d);
        g.begin(screen, vs, ps_ui, .off);
        g.bindPixel(0, k.target.srv);
        g.draw(3, 1);
        g.unbindPixel(0);
        try g.read(stage, screen, buf);
        var c = try std.process.spawn(init.io, .{ .argv = &.{ "ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgba", "-s", "1080x1920", "-i", "-", "-frames:v", "1", args[2] }, .stdin = .pipe, .stdout = .ignore, .create_no_window = true });
        var wb: [1 << 16]u8 = undefined;
        var w: std.Io.File.Writer = .initStreaming(c.stdin.?, init.io, &wb);
        try w.interface.writeAll(buf);
        try w.interface.flush();
        c.stdin.?.close(init.io);
        c.stdin = null;
        _ = try c.wait(init.io);
        std.process.exit(0);
    }
    std.process.exit(0);
}
