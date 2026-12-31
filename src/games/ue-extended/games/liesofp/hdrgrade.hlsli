#ifndef SRC_GAMES_UE_EXTENDED_GAMES_LIESOFP_HDRGRADE_HLSLI_
#define SRC_GAMES_UE_EXTENDED_GAMES_LIESOFP_HDRGRADE_HLSLI_

#include "../../shared.h"

struct HDRGrade {
  float contrast;                    // r.CustomContrast.Shadows, .Midtones and .Highlights
  float shadow_gamma;                // r.CustomGamma.Shadows
  float highlight_green_saturation;  // r.CustomSaturation.Highlights.G
};

// While HDR output is on, Lies of P multiplies these console variables (DefaultEngine.ini) into the final color grading.
// SDR never gets them, so the lutbuilders divide them out again to keep the SDR look.
HDRGrade GetHDRGrade(uint outputdevice) {
  HDRGrade grade = {1.f, 1.f, 1.f};
  if (CUSTOM_SLIDER_1 != 0.f && outputdevice >= 3u) {  // 3 and up are HDR outputs
    grade.contrast = 1.1f;
    grade.shadow_gamma = 0.95f;
    grade.highlight_green_saturation = 0.3f;
  }
  return grade;
}

#endif  // SRC_GAMES_UE_EXTENDED_GAMES_LIESOFP_HDRGRADE_HLSLI_
