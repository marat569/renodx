#include "../../shared.h"

Texture2D<float4> t0 : register(t0);
Texture2D<float4> t1 : register(t1);
Texture2D<float4> t2 : register(t2);

SamplerState s0 : register(s0);
SamplerState s1 : register(s1);
SamplerState s2 : register(s2);

cbuffer cb0 : register(b0) {
  float4 cb0_005 : packoffset(c5);
  float4 cb0_006 : packoffset(c6);
  float4 cb0_007 : packoffset(c7);
  float4 cb0_008 : packoffset(c8);
  float4 cb0_009 : packoffset(c9);
};

float4 main(noperspective float4 texcoord : TEXCOORD0) : SV_Target0 {
  float y = t0.Sample(s0, texcoord.xy).x;
  float u = t1.Sample(s1, texcoord.zw).x;
  float v = t2.Sample(s2, texcoord.zw).x;
  float4 color = (cb0_009 * y + cb0_006 * u + cb0_007 * v + cb0_008) * cb0_005;

  [branch]
  if (PROCESSING_PATH == 0.f) {
    float3 sdr_encoded = saturate(select(isfinite(color.rgb), color.rgb, 0.f));
    float3 linear_video = (RENODX_GAMMA_CORRECTION != 0.f)
                              ? renodx::color::gamma::DecodeSafe(sdr_encoded, 2.2f)
                              : renodx::color::srgb::DecodeSafe(sdr_encoded);
    float3 bt2020 = max(0.f, renodx::color::bt2020::from::BT709(linear_video));
    color.rgb = renodx::color::pq::EncodeSafe(bt2020, max(RENODX_DIFFUSE_WHITE_NITS, 1.f));
  }

  return color;
}
