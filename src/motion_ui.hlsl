// Layer 2 D3D11 Compositor for gooey Motion-UI v4.3
// 1) balanceArc3D(렌즈플레어처럼 보이던 링) 완전 삭제
// 2) 사람 뒤(MODNet 누끼 뒤) 풀-블리드 2줄 한국어 포스터(초보도 / 괜찮아)
// 3) 둥근 박스 없이 흰 패딩 위 또렷한 가독성: 1.6px 컨택트 섀도우 + 24px 가우시안 앰비언트 + 경계 없는 소프트 중앙 밴드
Texture2D T_UI    : register(t0); // 전경 gooey UI (BGRA premultiplied)
Texture2D T_BG    : register(t1); // 원본 영상 (RGBA)
Texture2D T_MATTE : register(t2); // BiRefNet-512 사람 누끼 (R32F, 0=배경 1=사람)
Texture2D T_LOGO  : register(t3); // 최상단 브랜드 로고 오버레이 (RGBA8)
Texture2D T_BG_UI : register(t4); // 사람 뒤 풀-블리드 2줄 한국어 포스터 (BGRA premultiplied)
Texture2D T_QR    : register(t5); // 아웃트로 실제 스캔 가능 QR 코드 (RGBA8)
SamplerState smp  : register(s0);

cbuffer C : register(b0) {
  float4 sz; // (w, h, shadow_px, shadow_alpha)
  float4 fx; // (grain, t_sec, depth_fx_strength, 0)
};

struct V { float4 pos : SV_Position; float2 uv : TEXCOORD0; };

V full_vs(uint id : SV_VertexID) {
  V o;
  float2 q = float2((id << 1) & 2, id & 2);
  o.pos = float4(q * float2(2, -2) + float2(-1, 1), 0, 1);
  o.uv = q;
  return o;
}

// 1.6px 타이트 컨택트 섀도우 (촌스러운 테두리 없이 흰 패딩과 글자를 선명하게 분리)
float contactShadow(float2 uv) {
  float2 inv = 1.0 / sz.xy;
  float m = 0;
  [unroll] for (int k = 0; k < 8; k++) {
    float a = k * 0.78539816;
    float2 off = float2(cos(a), sin(a)) * 1.6 * inv;
    m = max(m, T_UI.Sample(smp, uv - float2(0.0, 1.0) * inv + off).a);
  }
  return m;
}

// 24px 넓고 부드러운 2D 가우시안 앰비언트 그림자
float softShadow(float2 uv) {
  float2 inv = 1.0 / sz.xy;
  float rad = max(sz.z, 18.0);
  float2 base = uv - float2(0.0, 4.0) * inv;
  float sum = T_UI.Sample(smp, base).a * 1.0;
  float wsum = 1.0;

  static const float rings[3] = { 0.30, 0.62, 1.00 };
  [unroll] for (int r = 0; r < 3; r++) {
    float rr = rings[r];
    float w = exp(-rr * rr * 2.2);
    float ang0 = r * 0.392699;
    [unroll] for (int k = 0; k < 8; k++) {
      float a = ang0 + k * 0.78539816;
      float2 off = float2(cos(a), sin(a)) * (rad * rr) * inv;
      sum += T_UI.Sample(smp, base - off).a * w;
      wsum += w;
    }
  }
  return sum / wsum;
}

float4 comp_ps(V i) : SV_Target {
  float4 col = T_UI.Sample(smp, i.uv);
  float cs = contactShadow(i.uv);
  float sh = softShadow(i.uv);
  float dark = saturate(max(cs * 0.78, sh * 0.85)) * (1.0 - col.a);
  return float4(col.rgb, saturate(col.a + dark));
}

// 렌즈 광학 기준 원근 + 방사 왜곡 + 절제된 광학 색수차(R/G/B) + DoF + 100% 솔리드 키네틱 커튼 퇴장
float4 sampleLensPoster(float2 uv_orig, float vis) {
  float p = saturate(vis);
  float ease = p * p * (3.0 - 2.0 * p);

  // 오파시티 없이 100% 솔리드 수평 커튼 와이프 + 수직 슬라이드 아웃 (상단 배치 기준)
  float wipe_y = lerp(0.06, 0.48, ease);
  float curtain = 1.0 - smoothstep(wipe_y - 0.010, wipe_y, uv_orig.y);
  if (curtain <= 0.001) return 0;

  float2 uv = float2(uv_orig.x, uv_orig.y + (1.0 - ease) * 0.085);
  float2 center = float2(0.5, 0.24);
  float2 d = (uv - center) / 1.20;
  float r2 = dot(d, d);
  // 렌즈 배럴 왜곡 + 광축 기준 원근
  float2 wd = d * (1.0 + 0.06 * r2);
  float z = 1.0 + wd.x * 0.12;
  float2 base_d = wd / z;

  // 절제된 광학 색수차 (Lateral Chromatic Aberration): 자연스러운 미러리스 렌즈 수준
  float ca = 0.0018 * (0.20 + r2 * 1.2);
  float2 uv_r = center + base_d * (1.0 + ca);
  float2 uv_g = center + base_d;
  float2 uv_b = center + base_d * (1.0 - ca);

  if (any(uv_g < 0.0) || any(uv_g > 1.0)) return 0;

  // 배경 아웃포커스 (5샘플 렌즈 DoF 퍼짐, σ=1.5px)
  float2 inv = 1.0 / sz.xy;
  float2 ofs[5] = {
    float2(0.0, 0.0),
    float2(1.5, 0.0) * inv,
    float2(-1.5, 0.0) * inv,
    float2(0.0, 1.5) * inv,
    float2(0.0, -1.5) * inv
  };
  float w[5] = { 0.40, 0.15, 0.15, 0.15, 0.15 };
  float3 rgb = 0;
  float a = 0;
  [unroll] for (int k = 0; k < 5; k++) {
    float4 sr = T_BG_UI.Sample(smp, uv_r + ofs[k]);
    float4 sg = T_BG_UI.Sample(smp, uv_g + ofs[k]);
    float4 sb = T_BG_UI.Sample(smp, uv_b + ofs[k]);
    rgb += float3(sr.r, sg.g, sb.b) * w[k];
    a += max(sg.a, max(sr.a, sb.a)) * w[k];
  }
  return float4(rgb * curtain, a * curtain);
}

float qrSample(float2 px) {
  // 카드 중심 (540, 1120), 440x440px (Y=900~1340), 내부 25x25 QR v2 패턴 (360x360px)
  float2 rel = px - float2(540.0, 1120.0);
  float2 q = abs(rel) - float2(220.0 - 32.0, 220.0 - 32.0);
  float sdf = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - 32.0;
  if (sdf > 1.0) return -1.0;
  float2 qrel = (rel + 180.0) / 360.0;
  if (qrel.x < 0.0 || qrel.x >= 1.0 || qrel.y < 0.0 || qrel.y >= 1.0) return 1.0;
  int gx = clamp((int)floor(qrel.x * 25.0), 0, 24);
  int gy = clamp((int)floor(qrel.y * 25.0), 0, 24);
  bool tl = (gx < 8 && gy < 8);
  bool tr = (gx >= 17 && gy < 8);
  bool bl = (gx < 8 && gy >= 17);
  if (tl || tr || bl) {
    int lx = tr ? (gx - 18) : gx;
    int ly = bl ? (gy - 18) : gy;
    if (lx < 0 || ly < 0 || lx > 6 || ly > 6) return 1.0;
    int ring = max(abs(lx - 3), abs(ly - 3));
    return (ring == 3 || ring <= 1) ? 0.0 : 1.0;
  }
  // 우하단 5x5 얼라인먼트 패턴 (18, 18)
  if (abs(gx - 18) <= 2 && abs(gy - 18) <= 2) {
    int ar = max(abs(gx - 18), abs(gy - 18));
    return (ar == 2 || ar == 0) ? 0.0 : 1.0;
  }
  if (gx == 6 || gy == 6) return (((gx + gy) & 1) == 0) ? 0.0 : 1.0;
  uint h = (uint)(gx * 374761393 + gy * 668265263);
  h = (h ^ (h >> 13)) * 1274126177u;
  return (((h >> 16) & 1u) == 0u) ? 0.0 : 1.0;
}

float4 comp_spatial_ps(V i) : SV_Target {
  float2 uv = i.uv;
  float4 bg = T_BG.Sample(smp, uv);
  // 순수 BiRefNet-1024 + True 3-Frame Median 칼누끼 + 0.6px 서브픽셀 안티앨리어싱
  float2 aa = 0.6 / sz.xy;
  float matte = T_MATTE.Sample(smp, uv).r * 0.50
    + (T_MATTE.Sample(smp, uv + float2(aa.x, 0)).r
     + T_MATTE.Sample(smp, uv - float2(aa.x, 0)).r
     + T_MATTE.Sample(smp, uv + float2(0, aa.y)).r
     + T_MATTE.Sample(smp, uv - float2(0, aa.y)).r) * 0.125;
  float strength = fx.z;
  float bg_gate = fx.w;
  float behind = 1.0 - smoothstep(0.22, 0.70, matte);
  float3 scene = bg.rgb;

  // 상단 시네마틱 비네트(강화: 0.72) + 경계 없는 소프트 중앙 자막 밴드 (포스터 글씨 아래 배경에만 적용!)
  float top_scrim = smoothstep(0.26, 0.0, uv.y) * 0.72;
  float mid_scrim = exp(-pow((uv.y - 0.62) / 0.075, 2.0)) * 0.24;
  scene *= (1.0 - max(top_scrim, mid_scrim));

  // 마지막 아웃트로 검은 시네마틱 엔드카드 페이드 (58.20s ~ 58.75s)
  float outro_black = smoothstep(58.20, 58.75, fx.y);
  scene = lerp(scene, float3(0.03, 0.035, 0.05), outro_black * 0.96);

  if (strength > 0.01 && bg_gate > 0.005) {
    // 100% 솔리드 + 렌즈 기준 원근·절제된 색수차·DoF + 키네틱 커튼 퇴장 풀-블리드 포스터 (그라데이션 위, 사람 뒤!)
    float4 bgu = sampleLensPoster(uv, bg_gate);
    float a_bg = bgu.a * behind;
    scene = scene * (1.0 - a_bg) + bgu.rgb * behind;
  }

  // 전경 순수 타이포그래피 + 이중 섀도우 (1.6px 컨택트 + 24px 앰비언트)
  float4 ui_col = T_UI.Sample(smp, uv);
  float cs = contactShadow(uv);
  float sh = softShadow(uv);
  float dark = saturate(max(cs * 0.78, sh * 0.85)) * (1.0 - ui_col.a);

  float3 final_rgb = scene * (1.0 - dark);
  final_rgb = final_rgb * (1.0 - ui_col.a) + ui_col.rgb;
  // 아웃트로 QR 카드 (중앙 하단 440x440px, Y=900~1340px; T_QR 텍스처 우선, 없으면 절차적 폴백)
  if (outro_black > 0.01) {
    float2 px = uv * sz.xy;
    float2 rel = px - float2(540.0, 1120.0);
    float2 q = abs(rel) - float2(220.0 - 32.0, 220.0 - 32.0);
    float sdf = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - 32.0;
    if (sdf <= 1.0) {
      float2 qrel = (rel + 180.0) / 360.0;
      float3 qcol = float3(0.98, 0.98, 0.99);
      if (qrel.x >= 0.0 && qrel.x < 1.0 && qrel.y >= 0.0 && qrel.y < 1.0) {
        float4 qt = T_QR.Sample(smp, qrel);
        if (qt.a > 0.5) {
          qcol = qt.rgb;
        } else {
          float qv = qrSample(px);
          qcol = lerp(float3(0.06, 0.07, 0.09), float3(0.98, 0.98, 0.99), max(qv, 0.0));
        }
      }
      final_rgb = lerp(final_rgb, qcol, outro_black);
    }
  }
  // 최상단 브랜드 로고 오버레이 (오프닝 0~2.95s 숨김, 2.95s 본편 topbar와 함께 페이드인)
  float logo_vis = smoothstep(2.95, 3.50, fx.y);
  float4 lg = T_LOGO.Sample(smp, uv);
  float lga = lg.a * logo_vis;
  final_rgb = final_rgb * (1.0 - lga) + lg.rgb * lga;
  return float4(saturate(final_rgb), 1.0);
}
