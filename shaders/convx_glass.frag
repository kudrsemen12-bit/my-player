#include <flutter/runtime_effect.glsl>
uniform vec2 uSize;
uniform float uRefractAmount;
uniform float uRefractHeight;
uniform float uChromatic;
uniform float uDepth;
uniform float uGlare;
uniform float uRadius;
uniform vec4 uTint;
out vec4 fragColor;

float sdRoundBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + r;
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

void main() {
  vec2 safeSize = max(uSize, vec2(1.0));
  vec2 local = FlutterFragCoord().xy;
  vec2 halfSize = safeSize * 0.5;
  vec2 center = local - halfSize;
  float r = min(uRadius, min(halfSize.x, halfSize.y));
  float dist = sdRoundBox(center, halfSize, r);
  float inside = 1.0 - smoothstep(-1.0, 0.5, dist);

  float edge = clamp(1.0 + dist / max(uRefractHeight, 1.0), 0.0, 1.0) * inside;
  float lens = pow(edge, 2.2);
  vec2 dir = normalize(center + vec2(0.0001));

  // iOS 26 / Convx краевая хроматическая аберрация (радужная призма)
  float prismBand = smoothstep(-6.0, -0.5, dist) * inside * uChromatic;
  vec3 rainbow = vec3(
    0.5 + 0.5 * sin(dir.x * 4.2 + dir.y * 2.4),
    0.5 + 0.5 * sin(dir.x * 4.2 + dir.y * 2.4 + 2.09),
    0.5 + 0.5 * sin(dir.x * 4.2 + dir.y * 2.4 + 4.18)
  ) * prismBand * 0.42;

  // Зеркальный блик iOS 26 (Specular Rim Light) сверху-слева и снизу-справа
  float specTop = pow(max(0.0, -dir.y * 0.88 - dir.x * 0.35), 2.4) * edge * uGlare * 0.85;
  float specBot = pow(max(0.0, dir.y * 0.88 + dir.x * 0.35), 3.0) * edge * uGlare * 0.45;
  float rim = smoothstep(-2.2, 0.0, dist) * inside * (0.18 + uGlare * 0.55);

  // Глубина 3D-линзы (рефракционный градиент)
  vec3 baseCol = uTint.rgb + vec3(lens * (uRefractAmount / 160.0));
  baseCol -= vec3(lens * 0.08 * uDepth);
  vec3 finalCol = baseCol + rainbow + vec3(specTop + specBot + rim);
  float alpha = clamp((uTint.a + lens * 0.14 + rim * 0.45 + prismBand * 0.25) * inside, 0.0, 0.92);

  fragColor = vec4(finalCol * alpha, alpha);
}
