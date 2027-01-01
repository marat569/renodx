#include "../../common.hlsli"

// NVIDIA Image Scaling (NVSharpen), PAYDAY 3
// The sharpening thresholds are absolute SDR values, so they are evaluated without the UI brightness scaling
// that the lutbuilder applies on the SDR path.

#define NIS_BLOCK_WIDTH       32
#define NIS_BLOCK_HEIGHT      32
#define NIS_THREAD_GROUP_SIZE 128
#define kSupportSize          5
#define kNumPixelsX           (NIS_BLOCK_WIDTH + kSupportSize + 1)
#define kNumPixelsY           (NIS_BLOCK_HEIGHT + kSupportSize + 1)

Texture2D<float4> in_texture : register(t0);
RWTexture2D<float4> out_texture : register(u0);
SamplerState samplerLinearClamp : register(s0);

cbuffer cb0 : register(b0) {
  float4 cb0_unused[2];
  float kDetectRatio;
  float kDetectThres;
  float kMinContrastRatio;
  float kRatioNorm;
  float kContrastBoost;
  float kEps;
  float kSharpStartY;
  float kSharpScaleY;
  float kSharpStrengthMin;
  float kSharpStrengthScale;
  float kSharpLimitMin;
  float kSharpLimitScale;
  float4 cb0_unused2;
  float kSrcNormX;
  float kSrcNormY;
};

groupshared float shPixelsY[kNumPixelsY * kNumPixelsX];

// Matches ScaleScene() in lutbuildercommon.hlsli, which is a constant factor on the encoded color.
float GetSceneScale() {
  if (PROCESSING_PATH == 0.f) return 1.f;
  return renodx::color::gamma::Encode(RENODX_DIFFUSE_WHITE_NITS / RENODX_GRAPHICS_WHITE_NITS);
}

float LoadLuma(uint2 pixel, float inverse_scene_scale) {
  float2 uv = (float2(pixel) - 1.5f) * float2(kSrcNormX, kSrcNormY);
  float3 color = in_texture.SampleLevel(samplerLinearClamp, uv, 0).rgb;
  return dot(color, float3(0.2126f, 0.7152f, 0.0722f)) * inverse_scene_scale;
}

float CalcLTIFast(const float y[5]) {
  const float a_min = min(min(y[0], y[1]), y[2]);
  const float a_max = max(max(y[0], y[1]), y[2]);
  const float b_min = min(min(y[2], y[3]), y[4]);
  const float b_max = max(max(y[2], y[3]), y[4]);
  const float a_cont = a_max - a_min;
  const float b_cont = b_max - b_min;
  const float cont_ratio = max(a_cont, b_cont) / (min(a_cont, b_cont) + kEps);
  return (1.f - saturate((cont_ratio - kMinContrastRatio) * kRatioNorm)) * kContrastBoost;
}

float EvalUSM(const float pxl[5], const float sharpness_strength, const float sharpness_limit) {
  float y_usm = -0.6001f * pxl[1] + 1.2002f * pxl[2] - 0.6001f * pxl[3];
  y_usm *= sharpness_strength;
  y_usm = min(sharpness_limit, max(-sharpness_limit, y_usm));
  return y_usm * CalcLTIFast(pxl);
}

// x: 0 degrees, y: 90 degrees, z: 45 degrees, w: 135 degrees
float4 GetDirUSM(const float p[5][5]) {
  const float scale_y = 1.f - saturate((p[2][2] - kSharpStartY) * kSharpScaleY);
  const float sharpness_strength = scale_y * kSharpStrengthScale + kSharpStrengthMin;
  const float sharpness_limit = (scale_y * kSharpLimitScale + kSharpLimitMin) * p[2][2];

  const float interp_0[5] = {p[0][2], p[1][2], p[2][2], p[3][2], p[4][2]};
  const float interp_90[5] = {p[2][0], p[2][1], p[2][2], p[2][3], p[2][4]};
  const float interp_45[5] = {p[1][1], lerp(p[2][1], p[1][2], 0.5f), p[2][2], lerp(p[3][2], p[2][3], 0.5f), p[3][3]};
  const float interp_135[5] = {p[3][1], lerp(p[3][2], p[2][1], 0.5f), p[2][2], lerp(p[2][3], p[1][2], 0.5f), p[1][3]};

  return float4(
      EvalUSM(interp_0, sharpness_strength, sharpness_limit),
      EvalUSM(interp_90, sharpness_strength, sharpness_limit),
      EvalUSM(interp_45, sharpness_strength, sharpness_limit),
      EvalUSM(interp_135, sharpness_strength, sharpness_limit));
}

// Same component order as GetDirUSM
float4 GetEdgeMap(const float p[5][5]) {
  const float g_0 = abs(p[1][1] + p[1][2] + p[1][3] - p[3][1] - p[3][2] - p[3][3]);
  const float g_45 = abs(p[1][1] + p[1][2] + p[2][1] - p[2][3] - p[3][2] - p[3][3]);
  const float g_90 = abs(p[1][1] - p[1][3] + p[2][1] - p[2][3] + p[3][1] - p[3][3]);
  const float g_135 = abs(-p[1][2] - p[1][3] + p[2][1] - p[2][3] + p[3][1] + p[3][2]);

  const float g_0_90_max = max(g_0, g_90);
  const float g_0_90_min = min(g_0, g_90);
  const float g_45_135_max = max(g_45, g_135);
  const float g_45_135_min = min(g_45, g_135);

  if (g_0_90_max + g_45_135_max == 0.f) return 0.f;

  const float e_0_90 = min(g_0_90_max / (g_0_90_max + g_45_135_max), 1.f);
  const float e_45_135 = 1.f - e_0_90;

  const bool c_0_90 = (g_0_90_max > g_0_90_min * kDetectRatio)
                      && (g_0_90_max > kDetectThres)
                      && (g_0_90_max > g_45_135_min);
  const bool c_45_135 = (g_45_135_max > g_45_135_min * kDetectRatio)
                        && (g_45_135_max > kDetectThres)
                        && (g_45_135_max > g_0_90_min);
  const bool c_g_0_90 = (g_0_90_max == g_0);
  const bool c_g_45_135 = (g_45_135_max == g_45);

  const float f_e_0_90 = (c_0_90 && c_45_135) ? e_0_90 : 1.f;
  const float f_e_45_135 = (c_0_90 && c_45_135) ? e_45_135 : 1.f;

  return float4(
      (c_0_90 && c_g_0_90) ? f_e_0_90 : 0.f,
      (c_0_90 && !c_g_0_90) ? f_e_0_90 : 0.f,
      (c_45_135 && c_g_45_135) ? f_e_45_135 : 0.f,
      (c_45_135 && !c_g_45_135) ? f_e_45_135 : 0.f);
}

[numthreads(NIS_THREAD_GROUP_SIZE, 1, 1)]
void main(uint3 block_index: SV_GroupID, uint3 thread_id: SV_GroupThreadID) {
  const uint2 dst_block = uint2(NIS_BLOCK_WIDTH, NIS_BLOCK_HEIGHT) * block_index.xy;
  const float scene_scale = GetSceneScale();
  const float inverse_scene_scale = 1.f / scene_scale;

  // Each iteration fills a 2x2 quad of luma
  for (uint i = thread_id.x * 2u; i < kNumPixelsX * kNumPixelsY / 2u; i += NIS_THREAD_GROUP_SIZE * 2u) {
    const uint2 pos = uint2(i % kNumPixelsX, i / kNumPixelsX * 2u);
    [unroll]
    for (uint y = 0u; y < 2u; ++y) {
      [unroll]
      for (uint x = 0u; x < 2u; ++x) {
        const uint2 offset_pos = pos + uint2(x, y);
        shPixelsY[offset_pos.y * kNumPixelsX + offset_pos.x] = LoadLuma(dst_block + offset_pos, inverse_scene_scale);
      }
    }
  }
  GroupMemoryBarrierWithGroupSync();

  for (uint k = thread_id.x; k < NIS_BLOCK_WIDTH * NIS_BLOCK_HEIGHT; k += NIS_THREAD_GROUP_SIZE) {
    const uint2 pos = uint2(k % NIS_BLOCK_WIDTH, k / NIS_BLOCK_WIDTH);

    float p[5][5];
    [unroll]
    for (uint row = 0u; row < 5u; ++row) {
      [unroll]
      for (uint column = 0u; column < 5u; ++column) {
        p[row][column] = shPixelsY[(pos.y + row) * kNumPixelsX + pos.x + column];
      }
    }

    const float usm_y = dot(GetDirUSM(p), GetEdgeMap(p));

    const uint2 dst = dst_block + pos;
    float4 color = in_texture.SampleLevel(
        samplerLinearClamp, (float2(dst) + 0.5f) * float2(kSrcNormX, kSrcNormY), 0);
    color.rgb += usm_y * scene_scale;
    out_texture[dst] = color;
  }
}
