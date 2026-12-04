//! web_studio.zig — Sovereign Space (Single Gooey Zig Codebase for Web WebGPU + Native Windows DX11 App)
//! - Web (wasm32): Gooey WebGPU UI + WebGPU WGSL 3D Canvas (#canvas3d) + 60fps DAW MIDI Timeline + 60ms WYSIWYG
//! - Native App (x86_64-windows): Gooey DX11 Native Window + HLSL 3D Raymarching Canvas + Native Timeline + FFmpeg/MotionUI
const std = @import("std");
const builtin = @import("builtin");
const gooey = @import("gooey");
const components = @import("gooey-components");

const is_wasm = (builtin.cpu.arch == .wasm32);

const ui = gooey.ui;
const Cx = gooey.Cx;
const Color = ui.Color;
const Button = components.Button;
const TextInput = components.TextInput;

// -----------------------------------------------------------------------------
// Web (WASM) JS Bridge — only linked on wasm32
// -----------------------------------------------------------------------------
const js = if (is_wasm) struct {
    extern "env" fn js_video_seek(sec: f32) void;
    extern "env" fn js_video_toggle() i32;
    extern "env" fn js_video_time() f32;
    extern "env" fn js_video_aspect(mode: i32) void;
    extern "env" fn js_preview_frame(sub_y: i32, speaker_color: i32) void;
    extern "env" fn js_export_mp4(sub_y: i32, speaker_color: i32) void;
    extern "env" fn js_nudge_timing(d_start_ms: i32, d_dur_ms: i32, sub_y: i32, speaker_color: i32) void;
    extern "env" fn js_pick_logo() void;
    extern "env" fn js_logo_config(enabled: i32, align_mode: i32, logo_y: i32) void;
    extern "env" fn js_pick_video_ai() void;
    extern "env" fn js_edit_sub_text() void;
    extern "env" fn js_edit_poster() void;
    extern "env" fn js_download_mp4() void;
    extern "env" fn js_set_view_mode(mode: i32, scene: i32) void;
    extern "env" fn js_nudge_camera(dyaw: f32, dpitch: f32, ddist: f32) void;
} else struct {};

// -----------------------------------------------------------------------------
// Native Windows DX11 3D Shader (Gooey Custom Shader — 3D Stage / City / Bio)
// -----------------------------------------------------------------------------
const Space3DParams = extern struct {
    cam: [4]f32, // (yaw, pitch, dist, scene_id)
    cfg: [4]f32, // (playhead_sec, duration, view_mode, 0)
};

const Space3DShader = if (!is_wasm) gooey.Shader(.{
    .name = "space_3d_canvas",
    .Params = Space3DParams,
    .animated = true,
    .source = .{ .hlsl =
    \\float sdBox3(float3 p, float3 b) {
    \\    float3 q = abs(p) - b;
    \\    return length(max(q, 0.0)) + min(max(q.x, max(q.y, q.z)), 0.0);
    \\}
    \\float sdTorus(float3 p, float2 t) {
    \\    float2 q = float2(length(p.xz) - t.x, p.y);
    \\    return length(q) - t.y;
    \\}
    \\float hash21(float2 p) {
    \\    p = frac(p * float2(123.34, 456.21));
    \\    p += dot(p, p + 45.32);
    \\    return frac(p.x * p.y);
    \\}
    \\float2 mapScene(float3 p, float scene_id, float t) {
    \\    float2 res = float2(1e5, 0.0);
    \\    if (scene_id < 0.5) {
    \\        // Scene 0: 3D Studio Stage (9:16 Hologram Screen + Floor + Ring)
    \\        float floor_d = p.y + 1.15;
    \\        res = float2(floor_d, 1.0);
    \\        float scr = sdBox3(p - float3(0.0, 0.05 + sin(t * 1.4) * 0.04, 0.0), float3(0.58, 1.02, 0.035));
    \\        if (scr < res.x) res = float2(scr, 2.0);
    \\        float ring = sdTorus(p - float3(0.0, -1.08, 0.0), float2(1.45, 0.025));
    \\        if (ring < res.x) res = float2(ring, 3.0);
    \\    } else if (scene_id < 1.5) {
    \\        // Scene 1: 3D Isometric City
    \\        float base = sdBox3(p - float3(0.0, -0.8, 0.0), float3(2.8, 0.2, 2.8));
    \\        res = float2(base, 1.0);
    \\        float2 cid = clamp(floor(p.xz + 0.5), -2.0, 2.0);
    \\        float2 cl = p.xz - cid;
    \\        float h0 = hash21(cid + 7.1);
    \\        float bh = 0.35 + h0 * 1.15;
    \\        float bld = sdBox3(float3(cl.x, p.y - (bh * 0.5 - 0.6), cl.y), float3(0.26, bh * 0.5, 0.26));
    \\        if (bld < res.x) res = float2(bld, 4.0);
    \\    } else {
    \\        // Scene 2: 4-Act Anatomy (FullBody X-Ray -> 45-deg Heart -> Artery Cutaway + Plaque + RBC + Diamond Stent)
    \\        float act = frac(t / 60.0);
    \\        if (act < 0.25) {
    \\            float torso = length(float3(p.x * 1.15, (p.y + 0.05) * 0.65, p.z * 1.6)) - 0.88;
    \\            float body = torso + abs(sin(p.y * 14.0)) * 0.03;
    \\            float beat = 1.0 + 0.08 * pow(max(0.0, sin(t * 6.2)), 4.0);
    \\            float heart = length((p - float3(0.12, 0.14, 0.16)) / beat) - 0.24;
    \\            res = (body < heart) ? float2(body, 7.0) : float2(heart, 5.0);
    \\        } else if (act < 0.50) {
    \\            float beat = 1.0 + 0.07 * pow(max(0.0, sin(t * 6.5)), 4.0);
    \\            float3 hp = p / beat;
    \\            float h1 = length(hp * float3(1.05, 0.92, 1.15) - float3(0.0, 0.05, 0.0)) - 0.78;
    \\            float h2 = length(hp - float3(-0.22, -0.45, 0.08)) - 0.52;
    \\            float heart = min(h1, h2);
    \\            float vessel = length(float2(hp.x - 0.18 * sin(hp.y * 3.5), hp.z - 0.72)) - 0.065;
    \\            res = (heart < vessel) ? float2(heart, 5.0) : float2(vessel, 6.0);
    \\        } else {
    \\            float pulse = 0.06 * sin(p.z * 2.5 - t * 4.5);
    \\            float tubeOuter = abs(length(p.xy) - (0.95 + pulse)) - 0.14;
    \\            float tube = max(tubeOuter, p.y - 0.15);
    \\            float plaque = length((p - float3(0.0, -0.62, 0.0)) * float3(0.85, 1.5, 0.55)) - 0.42;
    \\            res = (tube < plaque) ? float2(tube, 5.0) : float2(plaque, 6.0);
    \\            float zFlow = frac(p.z * 0.45 - t * 0.55) * 2.2 - 1.1;
    \\            float3 rbcP = float3(p.x - 0.22 * sin(t + p.z), p.y + 0.08, zFlow);
    \\            float rbc = length(float3(rbcP.x, rbcP.y * 2.1, rbcP.z)) - 0.19;
    \\            if (rbc < res.x) res = float2(rbc, 8.0);
    \\            float stentR = 0.62 + 0.18 * saturate(sin(t * 0.7) * 0.5 + 0.5);
    \\            float ang = atan2(p.y, p.x);
    \\            float meshPat = abs(sin(ang * 6.0 + p.z * 8.0)) * abs(sin(ang * 6.0 - p.z * 8.0));
    \\            float stent = max(abs(length(p.xy) - stentR) - 0.025, max(abs(p.z) - 0.85, meshPat - 0.18));
    \\            if (stent < res.x) res = float2(stent, 9.0);
    \\        }
    \\    }
    \\    return res;
    \\}
    \\float3 calcN(float3 p, float sid, float t) {
    \\    float2 e = float2(0.004, 0.0);
    \\    return normalize(float3(
    \\        mapScene(p + e.xyy, sid, t).x - mapScene(p - e.xyy, sid, t).x,
    \\        mapScene(p + e.yxy, sid, t).x - mapScene(p - e.yxy, sid, t).x,
    \\        mapScene(p + e.yyx, sid, t).x - mapScene(p - e.yyx, sid, t).x
    \\    ));
    \\}
    \\float4 shade(ShadeInput inp, uint pbase) {
    \\    float4 cam = params_buf[pbase + 0];
    \\    float4 cfg = params_buf[pbase + 1];
    \\    float yaw = cam.x, pitch = cam.y, dist = cam.z, sid = cam.w;
    \\    float t = cfg.x, dur = max(cfg.y, 1.0);
    \\    float prog = frac(t / dur);
    \\    float aspect = inp.size.x / max(inp.size.y, 1.0);
    \\    float3 tgt = float3(0.0, 0.0, 0.0);
    \\    float3 ro = tgt + float3(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw)) * dist;
    \\    float3 fwd = normalize(tgt - ro);
    \\    float3 rgt = normalize(cross(float3(0, 1, 0), fwd));
    \\    float3 up = cross(fwd, rgt);
    \\    float2 ndc = float2((inp.uv.x - 0.5) * 2.0 * aspect, (0.5 - inp.uv.y) * 2.0);
    \\    float3 rd = normalize(fwd * 2.0 + rgt * ndc.x + up * ndc.y);
    \\    float3 bg = lerp(float3(0.05, 0.07, 0.12), float3(0.11, 0.13, 0.21), saturate(0.5 - rd.y));
    \\    float3 col = bg;
    \\    float d = 0.1, mat = 0.0;
    \\    bool hit = false;
    \\    [loop] for (int i = 0; i < 72; i++) {
    \\        float2 h = mapScene(ro + rd * d, sid, t);
    \\        if (h.x < 0.004) { mat = h.y; hit = true; break; }
    \\        d += h.x * 0.85;
    \\        if (d > 20.0) break;
    \\    }
    \\    if (hit) {
    \\        float3 pos = ro + rd * d;
    \\        float3 n = calcN(pos, sid, t);
    \\        float3 lightDir = normalize(float3(0.6, 0.8, 0.5));
    \\        float diff = saturate(dot(n, lightDir));
    \\        float fres = pow(1.0 - saturate(dot(n, -rd)), 3.0);
    \\        if (mat < 1.5) {
    \\            float2 g = abs(frac(pos.xz * 1.5 - 0.5) - 0.5) / 0.05;
    \\            float line = 1.0 - saturate(min(g.x, g.y));
    \\            float fade = exp(-length(pos.xz) * 0.22);
    \\            col = lerp(float3(0.07, 0.08, 0.13), float3(0.35, 0.78, 1.0), line * 0.55 * fade);
    \\        } else if (mat < 2.5) {
    \\            float2 suv = float2((pos.x / 0.58) * 0.5 + 0.5, 0.5 - (pos.y - 0.05) / 2.04);
    \\            float wave = 0.5 + 0.5 * sin(suv.y * 12.0 - t * 2.5 + suv.x * 4.0);
    \\            float3 scrCol = lerp(float3(0.10, 0.16, 0.28), float3(0.52, 0.88, 0.96), wave * 0.45);
    \\            float bar = smoothstep(0.02, 0.0, abs(suv.x - prog));
    \\            scrCol += float3(0.88, 0.98, 0.68) * bar * 0.65;
    \\            col = scrCol * (0.65 + 0.35 * diff) + float3(0.55, 0.85, 1.0) * fres * 0.8;
    \\        } else if (mat < 3.5) {
    \\            col = float3(0.88, 0.98, 0.68) * (0.8 + 0.6 * fres);
    \\        } else if (mat < 4.5) {
    \\            col = lerp(float3(0.22, 0.28, 0.42), float3(0.55, 0.80, 1.0), diff) + float3(1.0, 0.82, 0.38) * fres * 0.35;
    \\        } else if (mat < 5.5) {
    \\            col = float3(0.78, 0.16, 0.24) * (0.35 + 0.75 * diff) + float3(1.0, 0.45, 0.55) * fres * 0.7;
    \\        } else if (mat < 6.5) {
    \\            col = float3(0.96, 0.78, 0.22) * (0.45 + 0.65 * diff) + float3(1.0, 0.92, 0.55) * fres * 0.6;
    \\        } else if (mat < 7.5) {
    \\            col = float3(0.14, 0.48, 0.72) * (0.25 + 0.5 * diff) + float3(0.45, 0.88, 1.0) * fres * 1.1;
    \\        } else if (mat < 8.5) {
    \\            col = float3(0.88, 0.09, 0.14) * (0.3 + 0.8 * diff) + float3(1.0, 0.55, 0.55) * fres * 0.8;
    \\        } else {
    \\            col = float3(0.82, 0.90, 0.98) * (0.5 + 0.7 * diff) + float3(1.0, 1.0, 1.0) * fres * 0.9;
    \\        }
    \\        float fog = 1.0 - exp(-max(d - 4.0, 0.0) * 0.08);
    \\        col = lerp(col, bg, fog * 0.55);
    \\    }
    \\    return float4(saturate(col), 1.0);
    \\}
    },
}) else struct {};

var g_native_io = if (!is_wasm) std.Io.Threaded.init_single_threaded else {};

pub const State = struct {
    active_sec_x10: i32 = 15,
    is_playing: bool = false,
    sub_y_mode: i32 = 1, // 0=880, 1=1120, 2=1360
    speaker_color: bool = true,
    logo_on: bool = true,
    logo_align: i32 = 1,
    logo_y_hi: bool = false,

    // 3D Space & Camera
    view_mode: i32 = if (is_wasm) 0 else 1, // 0=2D WYSIWYG, 1=3D Space
    scene_3d: i32 = 0, // 0=Stage, 1=City, 2=Bio
    cam_yaw: f32 = 0.42,
    cam_pitch: f32 = 0.24,
    cam_dist: f32 = 3.8,

    // Native app fields
    playhead_sec: f32 = 1.5,
    duration_sec: f32 = 63.1,
    native_sub_l1: []const u8 = "더 강하게 밀어낼 수 있게",
    native_sub_l2: []const u8 = "만들어 주는 보강 동작을",
    status_buf: [160]u8 = @splat(0),
    status_len: usize = 0,
    busy: bool = false,

    fn setStatus(self: *State, comptime fmt: []const u8, args: anytype) void {
        const s = std.fmt.bufPrint(&self.status_buf, fmt, args) catch self.status_buf[0..0];
        self.status_len = s.len;
    }

    fn statusText(self: *const State) []const u8 {
        if (self.status_len == 0) return "Pure Zig + Gooey DX11 + FFmpeg Ready";
        return self.status_buf[0..self.status_len];
    }

    fn currentSubY(self: *const State) i32 {
        return switch (self.sub_y_mode) {
            0 => 880,
            2 => 1360,
            else => 1120,
        };
    }

    pub fn toggleViewMode(self: *State) void {
        self.view_mode = if (self.view_mode == 0) 1 else 0;
        if (is_wasm) js.js_set_view_mode(self.view_mode, self.scene_3d);
    }

    pub fn setScene3D(self: *State, sid: i32) void {
        self.scene_3d = sid;
        self.view_mode = 1;
        if (is_wasm) js.js_set_view_mode(1, sid);
    }

    pub fn orbitLeft(self: *State) void {
        self.cam_yaw -= 0.28;
        if (is_wasm) js.js_nudge_camera(-0.28, 0, 0);
    }

    pub fn orbitRight(self: *State) void {
        self.cam_yaw += 0.28;
        if (is_wasm) js.js_nudge_camera(0.28, 0, 0);
    }

    pub fn zoomIn(self: *State) void {
        self.cam_dist = @max(1.8, self.cam_dist - 0.45);
        if (is_wasm) js.js_nudge_camera(0, 0, -0.45);
    }

    pub fn zoomOut(self: *State) void {
        self.cam_dist = @min(9.0, self.cam_dist + 0.45);
        if (is_wasm) js.js_nudge_camera(0, 0, 0.45);
    }

    pub fn seekTo(self: *State, sec_x10: i32) void {
        self.active_sec_x10 = @max(0, sec_x10);
        self.playhead_sec = @as(f32, @floatFromInt(self.active_sec_x10)) / 10.0;
        if (is_wasm) js.js_video_seek(self.playhead_sec);
    }

    pub fn stepBack(self: *State) void {
        if (is_wasm) {
            const cur: i32 = @intFromFloat(@round(js.js_video_time() * 10.0));
            self.active_sec_x10 = @max(0, cur - 30);
            js.js_video_seek(@as(f32, @floatFromInt(self.active_sec_x10)) / 10.0);
        } else {
            self.playhead_sec = @max(0.0, self.playhead_sec - 3.0);
            self.active_sec_x10 = @intFromFloat(@round(self.playhead_sec * 10.0));
        }
    }

    pub fn stepFwd(self: *State) void {
        if (is_wasm) {
            const cur: i32 = @intFromFloat(@round(js.js_video_time() * 10.0));
            self.active_sec_x10 = cur + 30;
            js.js_video_seek(@as(f32, @floatFromInt(self.active_sec_x10)) / 10.0);
        } else {
            self.playhead_sec = @min(self.duration_sec, self.playhead_sec + 3.0);
            self.active_sec_x10 = @intFromFloat(@round(self.playhead_sec * 10.0));
        }
    }

    pub fn togglePlay(self: *State) void {
        if (is_wasm) {
            self.is_playing = (js.js_video_toggle() != 0);
        } else {
            self.is_playing = !self.is_playing;
        }
    }

    pub fn setYMode(self: *State, m: i32) void {
        self.sub_y_mode = m;
        self.is_playing = false;
        if (is_wasm) js.js_preview_frame(self.currentSubY(), if (self.speaker_color) 1 else 0) else self.setStatus("자막 Y={d} 설정됨", .{self.currentSubY()});
    }

    pub fn toggleSpeakerColor(self: *State) void {
        self.speaker_color = !self.speaker_color;
        self.is_playing = false;
        if (is_wasm) js.js_preview_frame(self.currentSubY(), if (self.speaker_color) 1 else 0) else self.setStatus("화자색 {s}", .{if (self.speaker_color) "ON" else "OFF"});
    }

    pub fn nudgeStart(self: *State, d_ms: i32) void {
        self.is_playing = false;
        if (is_wasm) js.js_nudge_timing(d_ms, 0, self.currentSubY(), if (self.speaker_color) 1 else 0) else self.setStatus("시작 {d}ms 보정", .{d_ms});
    }

    pub fn nudgeDur(self: *State, d_ms: i32) void {
        self.is_playing = false;
        if (is_wasm) js.js_nudge_timing(0, d_ms, self.currentSubY(), if (self.speaker_color) 1 else 0) else self.setStatus("길이 {d}ms 보정", .{d_ms});
    }

    pub fn pickLogo(self: *State) void {
        self.is_playing = false;
        self.logo_on = true;
        if (is_wasm) js.js_pick_logo() else self.setStatus("로고 ON (brand_logo.png)", .{});
    }

    pub fn toggleLogo(self: *State) void {
        self.logo_on = !self.logo_on;
        self.is_playing = false;
        if (is_wasm) js.js_logo_config(if (self.logo_on) 1 else 0, self.logo_align, if (self.logo_y_hi) 120 else 64) else self.setStatus("로고 {s}", .{if (self.logo_on) "ON" else "OFF"});
    }

    pub fn setLogoAlign(self: *State, al: i32) void {
        self.logo_align = al;
        self.logo_on = true;
        self.is_playing = false;
        if (is_wasm) js.js_logo_config(1, self.logo_align, if (self.logo_y_hi) 120 else 64);
    }

    pub fn toggleLogoY(self: *State) void {
        self.logo_y_hi = !self.logo_y_hi;
        self.logo_on = true;
        self.is_playing = false;
        if (is_wasm) js.js_logo_config(1, self.logo_align, if (self.logo_y_hi) 120 else 64);
    }

    pub fn pickVideoAi(self: *State) void {
        self.is_playing = false;
        if (is_wasm) js.js_pick_video_ai() else self.setStatus("웹 스튜디오(http://127.0.0.1:8765)에서 MP4 드롭 가능", .{});
    }

    pub fn editSubText(self: *State) void {
        self.is_playing = false;
        if (is_wasm) js.js_edit_sub_text() else self.setStatus("좌측 자막 편집기에서 수정 가능", .{});
    }

    pub fn editPoster(self: *State) void {
        self.is_playing = false;
        if (is_wasm) js.js_edit_poster() else self.setStatus("포스터 편집 (comp.json)", .{});
    }

    pub fn exportMp4(self: *State) void {
        self.is_playing = false;
        if (is_wasm) {
            js.js_export_mp4(self.currentSubY(), if (self.speaker_color) 1 else 0);
        } else {
            if (self.busy) return;
            self.busy = true;
            self.setStatus("motion_ui.exe + FFmpeg NVENC MP4 익스포트 중...", .{});
            const t = std.Thread.spawn(.{}, nativeExportWorker, .{self}) catch {
                self.busy = false;
                self.setStatus("익스포트 스레드 실패", .{});
                return;
            };
            t.detach();
        }
    }

    pub fn downloadMp4(self: *State) void {
        if (is_wasm) {
            js.js_download_mp4();
        } else {
            const io = g_native_io.io();
            var p = std.process.spawn(io, .{
                .argv = &.{ "cmd.exe", "/c", "start", "http://127.0.0.1:8765/" },
                .create_no_window = true,
            }) catch return;
            _ = p.wait(io) catch {};
            self.setStatus("웹 스튜디오 오픈 (127.0.0.1:8765)", .{});
        }
    }
};

fn nativeExportWorker(self: *State) void {
    if (is_wasm) return;
    defer self.busy = false;
    const io = g_native_io.io();
    var p = std.process.spawn(io, .{
        .argv = &.{
            "E:\\interactions_models\\out_bin\\bin\\motion_ui.exe",
            "out\\img9913\\img9913_final.comp.json",
            "E:/interactions_models/out/img9913_final.mp4",
            "--bg",
            "E:/interactions_models/out/img9913_edited.mp4",
        },
        .create_no_window = true,
    }) catch {
        self.setStatus("motion_ui.exe 실행 실패", .{});
        return;
    };
    const term = p.wait(io) catch {
        self.setStatus("렌더링 대기 오류", .{});
        return;
    };
    if (term == .exited and term.exited == 0) {
        self.setStatus("NVENC MP4 익스포트 완료!", .{});
    } else {
        self.setStatus("MP4 익스포트 실패", .{});
    }
}

pub const App = gooey.App(State, render, .{
    .title = if (is_wasm) "Sovereign Space (WebGPU 3D + Timeline)" else "Sovereign Space (Native DX11 3D + Timeline + FFmpeg)",
    .width = 1360,
    .height = 840,
    .fonts = .{ .name = if (is_wasm) "Freesentation8" else "Freesentation 8" },
    .limits = .standard,
    .theme = &gooey.Theme.catppuccin_macchiato,
    .shaders = if (is_wasm) &.{} else &.{ gooey.shaders.LinearGradient, Space3DShader },
});

pub const main = App.main;

fn rgba(r: f32, g: f32, b: f32, a: f32) ui.ColorToken {
    return .{ .rgba = Color.rgba(r, g, b, std.math.clamp(a, 0.0, 1.0)) };
}

pub fn render(cx: *Cx) void {
    const s = cx.state(State);
    if (s.is_playing) {
        if (is_wasm) {
            cx.requestRenderAfter(100);
        } else {
            s.playhead_sec += 0.033;
            if (s.playhead_sec > s.duration_sec) s.playhead_sec = 0.0;
            cx.requestRenderAfter(33);
        }
    }
    cx.render(ui.box(.{ .style = .{
        .width = .{ .grow = 1 },
        .height = .{ .grow = 1 },
        .padding = .all(12),
        .gap = 10,
        .background = if (is_wasm) rgba(0, 0, 0, 0) else rgba(0.09, 0.10, 0.15, 1.0),
    } }, .{
        HeaderBar{},
        ui.box(.{ .style = .{
            .direction = .row,
            .width = .{ .grow = 1 },
            .height = .{ .grow = 1 },
            .gap = 10,
        } }, .{
            LeftPanel{},
            CenterViewport{},
            InspectorPanel{},
        }),
        BottomTimeline{},
    }));
}

const HeaderBar = struct {
    pub fn render(_: HeaderBar, cx: *Cx) void {
        const s = cx.state(State);
        cx.render(ui.box(.{ .style = .{
            .direction = .row,
            .width = .{ .grow = 1 },
            .height = .{ .fixed = 44 },
            .padding = .symmetric(12, 6),
            .gap = 6,
            .alignment = .center_cross,
            .background = .surface,
            .border = .{},
            .corner_radius = .all(10),
        } }, .{
            ui.text("SOVEREIGN SPACE", .{ .size = 15, .color = .text }),
            ui.text(if (is_wasm) "WebGPU · Pure Zig" else "DX11 Native · FFmpeg", .{ .size = 11, .color = rgba(0.88, 0.98, 0.68, 1.0) }),
            Button{
                .label = if (s.view_mode == 1) "3D 공간 ON" else "2D WYSIWYG",
                .size = .small,
                .variant = if (s.view_mode == 1) .primary else .secondary,
                .on_click = cx.on(State.toggleViewMode, .{}),
            },
            Button{ .label = "스테이지", .size = .small, .variant = if (s.view_mode == 1 and s.scene_3d == 0) .primary else .secondary, .on_click = cx.on(State.setScene3D, .{ .arg = @as(i32, 0) }) },
            Button{ .label = "시티3D", .size = .small, .variant = if (s.view_mode == 1 and s.scene_3d == 1) .primary else .secondary, .on_click = cx.on(State.setScene3D, .{ .arg = @as(i32, 1) }) },
            Button{ .label = "동맥3D", .size = .small, .variant = if (s.view_mode == 1 and s.scene_3d == 2) .primary else .secondary, .on_click = cx.on(State.setScene3D, .{ .arg = @as(i32, 2) }) },
            ui.box(.{ .style = .{ .width = .{ .grow = 1 } } }, .{}),
            Button{ .label = "+ 영상 (FFmpeg)", .size = .small, .variant = .primary, .on_click = cx.on(State.pickVideoAi, .{}) },
            Button{
                .label = if (s.is_playing) "Pause ||" else "Play >",
                .size = .small,
                .variant = if (s.is_playing) .danger else .secondary,
                .on_click = cx.on(State.togglePlay, .{}),
            },
            Button{ .label = "-3s", .size = .small, .variant = .secondary, .on_click = cx.on(State.stepBack, .{}) },
            Button{ .label = "+3s", .size = .small, .variant = .secondary, .on_click = cx.on(State.stepFwd, .{}) },
        }));
    }
};

const LeftPanel = struct {
    pub fn render(_: LeftPanel, cx: *Cx) void {
        if (is_wasm) {
            // Left reserved 320px for HTML scrollable subtitle editor (#subEditor)
            cx.render(ui.box(.{ .style = .{
                .width = .{ .fixed = 320 },
                .height = .{ .grow = 1 },
                .background = rgba(0, 0, 0, 0),
            } }, .{}));
            return;
        }
        const s = cx.state(State);
        cx.render(ui.box(.{ .style = .{
            .width = .{ .fixed = 320 },
            .height = .{ .grow = 1 },
            .padding = .all(10),
            .gap = 8,
            .background = .surface,
            .border = .{},
            .corner_radius = .all(10),
        } }, .{
            ui.text("자막 · 3D 카메라 컨트롤", .{ .size = 13, .color = rgba(0.88, 0.98, 0.68, 1.0) }),
            TextInput{ .key = "nat-sub-1", .bind = &s.native_sub_l1, .placeholder = "1줄 자막", .width = 296 },
            TextInput{ .key = "nat-sub-2", .bind = &s.native_sub_l2, .placeholder = "2줄 자막", .width = 296 },
            ui.box(.{ .style = .{ .direction = .row, .gap = 6 } }, .{
                Button{ .label = "◀ 회전", .size = .small, .variant = .secondary, .on_click = cx.on(State.orbitLeft, .{}) },
                Button{ .label = "회전 ▶", .size = .small, .variant = .secondary, .on_click = cx.on(State.orbitRight, .{}) },
                Button{ .label = "줌+", .size = .small, .variant = .secondary, .on_click = cx.on(State.zoomIn, .{}) },
                Button{ .label = "줌-", .size = .small, .variant = .secondary, .on_click = cx.on(State.zoomOut, .{}) },
            }),
            ui.box(.{ .style = .{ .height = .{ .grow = 1 } } }, .{}),
            ui.text(s.statusText(), .{ .size = 11, .color = rgba(0.75, 0.82, 0.96, 1.0) }),
        }));
    }
};

const CenterViewport = struct {
    pub fn render(_: CenterViewport, cx: *Cx) void {
        if (is_wasm) {
            // Center transparent dynamic viewport (#bgVideo + #liveFrame + #canvas3d)
            cx.render(ui.box(.{ .style = .{
                .width = .{ .grow = 1 },
                .height = .{ .grow = 1 },
                .background = rgba(0, 0, 0, 0),
            } }, .{}));
            return;
        }
        const s = cx.state(State);
        cx.render(ui.box(.{ .style = .{
            .width = .{ .grow = 1 },
            .height = .{ .grow = 1 },
            .corner_radius = .all(10),
            .border = .{},
            .fill = Space3DShader.fill(.{
                .cam = .{ s.cam_yaw, s.cam_pitch, s.cam_dist, @floatFromInt(s.scene_3d) },
                .cfg = .{ s.playhead_sec, s.duration_sec, @floatFromInt(s.view_mode), 0 },
            }),
        } }, .{}));
    }
};

const BottomTimeline = struct {
    pub fn render(_: BottomTimeline, cx: *Cx) void {
        if (is_wasm) {
            // Bottom reserved 132px for 60fps DAW MIDI timeline (#midiCanvas)
            cx.render(ui.box(.{ .style = .{
                .width = .{ .grow = 1 },
                .height = .{ .fixed = 132 },
                .background = rgba(0, 0, 0, 0),
            } }, .{}));
            return;
        }
        const s = cx.state(State);
        const prog = std.math.clamp(s.playhead_sec / @max(s.duration_sec, 1.0), 0.02, 1.0);
        cx.render(ui.box(.{ .style = .{
            .width = .{ .grow = 1 },
            .height = .{ .fixed = 132 },
            .padding = .all(10),
            .gap = 6,
            .background = .surface,
            .border = .{},
            .corner_radius = .all(10),
        } }, .{
            ui.box(.{ .style = .{ .direction = .row, .gap = 6, .alignment = .center_cross } }, .{
                ui.text("DAW TIMELINE", .{ .size = 12, .color = rgba(0.88, 0.98, 0.68, 1.0) }),
                Button{ .label = "0s", .size = .small, .variant = .secondary, .on_click = cx.on(State.seekTo, .{ .arg = @as(i32, 0) }) },
                Button{ .label = "1.5s", .size = .small, .variant = .secondary, .on_click = cx.on(State.seekTo, .{ .arg = @as(i32, 15) }) },
                Button{ .label = "15s", .size = .small, .variant = .secondary, .on_click = cx.on(State.seekTo, .{ .arg = @as(i32, 150) }) },
                Button{ .label = "30s", .size = .small, .variant = .secondary, .on_click = cx.on(State.seekTo, .{ .arg = @as(i32, 300) }) },
                Button{ .label = "45s", .size = .small, .variant = .secondary, .on_click = cx.on(State.seekTo, .{ .arg = @as(i32, 450) }) },
                Button{ .label = "60s", .size = .small, .variant = .secondary, .on_click = cx.on(State.seekTo, .{ .arg = @as(i32, 600) }) },
            }),
            ui.box(.{ .style = .{
                .width = .{ .fixed = @max(24.0, prog * 900.0) },
                .height = .{ .fixed = 14 },
                .corner_radius = .all(6),
                .fill = gooey.shaders.linearGradient(.{
                    .start = Color.rgba(0.35, 0.85, 1.0, 1.0),
                    .end = Color.rgba(0.88, 0.98, 0.68, 1.0),
                    .angle_degrees = 0,
                }),
            } }, .{}),
            ui.text("CH1 SUB (자막)  |  CH2 CHP (챕터)  |  CH3 3D/FX (스테이지·시티·동맥)", .{ .size = 11, .color = rgba(0.68, 0.74, 0.88, 1.0) }),
        }));
    }
};

const InspectorPanel = struct {
    pub fn render(_: InspectorPanel, cx: *Cx) void {
        const s = cx.state(State);
        const t = if (is_wasm) js.js_video_time() else s.playhead_sec;
        var tbuf: [24]u8 = undefined;
        const tstr = std.fmt.bufPrint(&tbuf, "PLAYHEAD {d:.1}s", .{t}) catch "0.0s";

        cx.render(ui.box(.{ .style = .{
            .width = .{ .fixed = 330 },
            .height = .{ .grow = 1 },
            .padding = .all(10),
            .gap = 6,
            .background = .surface,
            .border = .{},
            .corner_radius = .all(10),
        } }, .{
            ui.text(tstr, .{ .size = 13, .color = rgba(0.88, 0.98, 0.68, 1.0) }),
            ui.box(.{ .style = .{ .direction = .row, .gap = 6 } }, .{
                Button{ .label = "시작 -0.1s", .size = .small, .variant = .secondary, .on_click = cx.on(State.nudgeStart, .{ .arg = @as(i32, -100) }) },
                Button{ .label = "시작 +0.1s", .size = .small, .variant = .secondary, .on_click = cx.on(State.nudgeStart, .{ .arg = @as(i32, 100) }) },
            }),
            ui.box(.{ .style = .{ .direction = .row, .gap = 6 } }, .{
                Button{ .label = "길이 -0.1s", .size = .small, .variant = .secondary, .on_click = cx.on(State.nudgeDur, .{ .arg = @as(i32, -100) }) },
                Button{ .label = "길이 +0.1s", .size = .small, .variant = .secondary, .on_click = cx.on(State.nudgeDur, .{ .arg = @as(i32, 100) }) },
            }),
            ui.box(.{ .style = .{ .direction = .row, .gap = 6 } }, .{
                Button{ .label = "포스터 수정", .size = .small, .variant = .secondary, .on_click = cx.on(State.editPoster, .{}) },
                Button{ .label = if (s.speaker_color) "화자색 ON" else "화자색 OFF", .size = .small, .variant = if (s.speaker_color) .primary else .secondary, .on_click = cx.on(State.toggleSpeakerColor, .{}) },
            }),
            ui.box(.{ .style = .{ .direction = .row, .gap = 6 } }, .{
                Button{ .label = "Y880", .size = .small, .variant = if (s.sub_y_mode == 0) .primary else .secondary, .on_click = cx.on(State.setYMode, .{ .arg = @as(i32, 0) }) },
                Button{ .label = "Y1120", .size = .small, .variant = if (s.sub_y_mode == 1) .primary else .secondary, .on_click = cx.on(State.setYMode, .{ .arg = @as(i32, 1) }) },
                Button{ .label = "Y1360", .size = .small, .variant = if (s.sub_y_mode == 2) .primary else .secondary, .on_click = cx.on(State.setYMode, .{ .arg = @as(i32, 2) }) },
            }),
            ui.box(.{ .style = .{ .direction = .row, .gap = 6 } }, .{
                Button{ .label = "로고 PNG", .size = .small, .variant = .primary, .on_click = cx.on(State.pickLogo, .{}) },
                Button{ .label = if (s.logo_on) "로고 ON" else "로고 OFF", .size = .small, .variant = if (s.logo_on) .primary else .secondary, .on_click = cx.on(State.toggleLogo, .{}) },
                Button{ .label = if (s.logo_y_hi) "Y120" else "Y64", .size = .small, .variant = .secondary, .on_click = cx.on(State.toggleLogoY, .{}) },
            }),
            ui.box(.{ .style = .{ .direction = .row, .gap = 6 } }, .{
                Button{ .label = "좌", .size = .small, .variant = if (s.logo_align == 0) .primary else .secondary, .on_click = cx.on(State.setLogoAlign, .{ .arg = @as(i32, 0) }) },
                Button{ .label = "중", .size = .small, .variant = if (s.logo_align == 1) .primary else .secondary, .on_click = cx.on(State.setLogoAlign, .{ .arg = @as(i32, 1) }) },
                Button{ .label = "우", .size = .small, .variant = if (s.logo_align == 2) .primary else .secondary, .on_click = cx.on(State.setLogoAlign, .{ .arg = @as(i32, 2) }) },
            }),
            ui.box(.{ .style = .{ .height = .{ .grow = 1 } } }, .{}),
            ui.box(.{ .style = .{ .direction = .row, .gap = 6 } }, .{
                Button{ .label = "Export MP4", .size = .small, .variant = .primary, .on_click = cx.on(State.exportMp4, .{}) },
                Button{ .label = if (is_wasm) "다운로드" else "웹 열기", .size = .small, .variant = .secondary, .on_click = cx.on(State.downloadMp4, .{}) },
            }),
        }));
    }
};
