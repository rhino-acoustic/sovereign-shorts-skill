//! 신경망 실행 — onnxruntime C API(MIT)를 Zig 에서 바로. 파이썬 없음. 그래픽 장치는 DirectML.
const std = @import("std");
pub const c = @import("ort_c");

extern "kernel32" fn LoadLibraryExW(name: [*:0]const u16, file: ?*anyopaque, flags: u32) callconv(.winapi) ?*anyopaque;
extern "kernel32" fn GetProcAddress(module: *anyopaque, name: [*:0]const u8) callconv(.winapi) ?*anyopaque;

/// 그래프를 한 번 찍어 되풀이 발행(발행 비용을 없앤다)
pub var capture = false;

pub const Ort = struct {
    api: *const c.OrtApi,
    env: *c.OrtEnv,
    mem: *c.OrtMemoryInfo,
    dml: *const fn (?*c.OrtSessionOptions, c_int) callconv(.c) c.OrtStatusPtr,

    pub fn init(dll: [*:0]const u16) !Ort {
        const lib = LoadLibraryExW(dll, null, 8) orelse return error.NoOnnxRuntime; // 8 = 그 폴더의 DirectML 을 같이 찾는다
        const base: *const fn () callconv(.c) *const c.OrtApiBase = @ptrCast(@alignCast(GetProcAddress(lib, "OrtGetApiBase") orelse return error.NoOnnxRuntime));
        var self: Ort = undefined;
        self.api = base().GetApi.?(c.ORT_API_VERSION) orelse return error.OrtVersion;
        self.dml = @ptrCast(@alignCast(GetProcAddress(lib, "OrtSessionOptionsAppendExecutionProvider_DML") orelse return error.NoDml));
        var env: ?*c.OrtEnv = null;
        try self.ok(self.api.CreateEnv.?(c.ORT_LOGGING_LEVEL_ERROR, "see", &env));
        self.env = env.?;
        var mem: ?*c.OrtMemoryInfo = null;
        try self.ok(self.api.CreateCpuMemoryInfo.?(c.OrtArenaAllocator, c.OrtMemTypeDefault, &mem));
        self.mem = mem.?;
        return self;
    }

    pub fn ok(self: *const Ort, st: c.OrtStatusPtr) !void {
        if (st) |s| {
            std.debug.print("ort: {s}\n", .{std.mem.span(self.api.GetErrorMessage.?(s))});
            self.api.ReleaseStatus.?(s);
            return error.Ort;
        }
    }

    pub const Dim = struct { [*:0]const u8, i64 };
    pub fn open(self: *const Ort, path: [*:0]const u16, device: c_int, dims: []const Dim) !*c.OrtSession {
        var o: ?*c.OrtSessionOptions = null;
        try self.ok(self.api.CreateSessionOptions.?(&o));
        defer self.api.ReleaseSessionOptions.?(o);
        try self.ok(self.api.DisableMemPattern.?(o));
        try self.ok(self.api.SetSessionExecutionMode.?(o, c.ORT_SEQUENTIAL));
        for (dims) |d| try self.ok(self.api.AddFreeDimensionOverrideByName.?(o, d[0], d[1]));
        if (capture) try self.ok(self.api.AddSessionConfigEntry.?(o, "ep.dml.enable_graph_capture", "1"));
        try self.ok(self.dml(o, device));
        var s: ?*c.OrtSession = null;
        try self.ok(self.api.CreateSession.?(self.env, path, o, &s));
        return s.?;
    }

    /// 입력 하나 · 출력 하나. 나온 값은 out 에 베낀다.
    pub fn run(self: *const Ort, s: *c.OrtSession, in: [*:0]const u8, x: []f32, shape: []const i64, name: [*:0]const u8, out: []f32) !void {
        var v: ?*c.OrtValue = null;
        try self.ok(self.api.CreateTensorWithDataAsOrtValue.?(self.mem, x.ptr, x.len * 4, shape.ptr, shape.len, c.ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &v));
        defer self.api.ReleaseValue.?(v);
        var y: ?*c.OrtValue = null;
        const ins = [1][*c]const u8{in};
        const outs = [1][*c]const u8{name};
        const vs = [1]?*const c.OrtValue{v};
        try self.ok(self.api.Run.?(s, null, &ins, &vs, 1, &outs, 1, &y));
        defer self.api.ReleaseValue.?(y);
        var p: ?*anyopaque = null;
        try self.ok(self.api.GetTensorMutableData.?(y, &p));
        @memcpy(out, @as([*]const f32, @ptrCast(@alignCast(p.?)))[0..out.len]);
    }

    /// 입력 하나 · 출력 세 개 (RTMW3D SimCC X/Y/Z 3D 모캡용)
    pub fn run3(self: *const Ort, s: *c.OrtSession, in: [*:0]const u8, x: []f32, shape: []const i64, out_names: [3][*:0]const u8, outs: [3][]f32) !void {
        var v: ?*c.OrtValue = null;
        try self.ok(self.api.CreateTensorWithDataAsOrtValue.?(self.mem, x.ptr, x.len * 4, shape.ptr, shape.len, c.ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &v));
        defer self.api.ReleaseValue.?(v);
        var y: [3]?*c.OrtValue = .{ null, null, null };
        const ins = [1][*c]const u8{in};
        const onames = [3][*c]const u8{ out_names[0], out_names[1], out_names[2] };
        const vs = [1]?*const c.OrtValue{v};
        try self.ok(self.api.Run.?(s, null, &ins, &vs, 1, &onames, 3, &y));
        defer for (y) |yv| if (yv != null) self.api.ReleaseValue.?(yv);
        inline for (0..3) |i| {
            var p: ?*anyopaque = null;
            try self.ok(self.api.GetTensorMutableData.?(y[i], &p));
            @memcpy(outs[i], @as([*]const f32, @ptrCast(@alignCast(p.?)))[0..outs[i].len]);
        }
    }

    /// MoGe: 그림 + 토큰 수 → 점 · 면 · 가림 · 크기
    pub fn runMoge(self: *const Ort, s: *c.OrtSession, x: []f32, shape: []const i64, tokens: *[1]i64, out: anytype) !void {
        var v: [2]?*c.OrtValue = .{ null, null };
        try self.ok(self.api.CreateTensorWithDataAsOrtValue.?(self.mem, x.ptr, x.len * 4, shape.ptr, shape.len, c.ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &v[0]));
        try self.ok(self.api.CreateTensorWithDataAsOrtValue.?(self.mem, tokens, 8, shape.ptr, 0, c.ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64, &v[1]));
        var y: [4]?*c.OrtValue = .{ null, null, null, null };
        const ins = [2][*c]const u8{ "image", "num_tokens" };
        const outs = [4][*c]const u8{ "points", "normal", "mask", "metric_scale" };
        try self.ok(self.api.Run.?(s, null, &ins, @ptrCast(&v), 2, &outs, 4, &y));
        inline for (0..4) |i| {
            var p: ?*anyopaque = null;
            try self.ok(self.api.GetTensorMutableData.?(y[i], &p));
            const dst: []f32 = out[i];
            @memcpy(dst, @as([*]const f32, @ptrCast(@alignCast(p.?)))[0..dst.len]);
        }
    }
};
