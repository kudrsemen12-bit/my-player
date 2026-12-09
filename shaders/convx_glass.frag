#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform vec2 uOffset;
uniform float uRefractAmount;
uniform float uRefractHeight;
uniform float uChromatic;
uniform float uDepth;
uniform float uGlare;
uniform float uRadius;
uniform vec4 uTint;
uniform sampler2D uTexture;

out vec4 fragColor;

float sdRoundBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + r;
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

void main() {
  vec2 local = FlutterFragCoord().xy - uOffset;
  vec2 halfSize = uSize * 0.5;
  vec2 center = local - halfSize;
  float dist = sdRoundBox(center, halfSize, uRadius);

  vec2 uv = FlutterFragCoord().xy / textureSize(uTexture, 0);
  if (dist > 0.0) {
    fragColor = texture(uTexture, uv);
    return;
  }

  float edge = clamp(1.0 + dist / max(uRefractHeight, 1.0), 0.0, 1.0);
  float lens = pow(edge, 2.4);
  vec2 dir = normalize(center + vec2(0.0001));
  vec2 refractOffset = dir * lens * (uRefractAmount / textureSize(uTexture, 0));

  // Хроматическая аберрация RGB (как на 1-м скрине Convx)
  vec2 caShift = refractOffset * (uChromatic * 0.65);
  float r = texture(uTexture, clamp(uv - refractOffset - caShift, 0.001, 0.999)).r;
  float g = texture(uTexture, clamp(uv - refractOffset, 0.001, 0.999)).g;
  float b = texture(uTexture, clamp(uv - refractOffset + caShift, 0.001, 0.999)).b;
  vec3 col = vec3(r, g, b);

  // Глубина и зеркальный ободок (Specular Rim)
  float specTop = pow(max(0.0, -dir.y * 0.85 - dir.x * 0.35), 3.0) * edge * uGlare * 1.4;
  float specBot = pow(max(0.0, dir.y * 0.85 + dir.x * 0.35), 3.5) * edge * uGlare * 0.8;
  float rim = smoothstep(-2.4, 0.0, dist) * (0.35 + uGlare * 0.75);

  col = mix(col, uTint.rgb, uTint.a);
  col -= vec3(lens * 0.08 * uDepth);
  col += vec3(specTop + specBot + rim * 0.65);
  fragColor = vec4(col, 1.0);
}
