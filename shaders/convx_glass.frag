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
  vec2 safeSize = max(uSize, vec2(1.0));
  vec2 local = FlutterFragCoord().xy - uOffset;
  vec2 halfSize = safeSize * 0.5;
  vec2 center = local - halfSize;
  float dist = sdRoundBox(center, halfSize, uRadius);
  vec2 uv = clamp(local / safeSize, 0.001, 0.999);
  if (dist > 0.0) { fragColor = texture(uTexture, uv); return; }

  float edge = clamp(1.0 + dist / max(uRefractHeight, 1.0), 0.0, 1.0);
  float lens = pow(edge, 2.4);
  vec2 dir = normalize(center + vec2(0.0001));
  vec2 refractOffset = dir * lens * (uRefractAmount / safeSize);

  vec2 caShift = dir * pow(edge, 1.5) * (uChromatic * 16.0 / safeSize);
  float r = texture(uTexture, clamp(uv - refractOffset - caShift, 0.001, 0.999)).r;
  float g = texture(uTexture, clamp(uv - refractOffset, 0.001, 0.999)).g;
  float b = texture(uTexture, clamp(uv - refractOffset + caShift, 0.001, 0.999)).b;
  vec3 col = vec3(r, g, b);

  float prismRim = smoothstep(-6.0, 0.0, dist) * uChromatic;
  vec3 rainbow = vec3(
    0.5 + 0.5 * sin(dir.x * 4.5 + dir.y * 2.0),
    0.5 + 0.5 * sin(dir.x * 4.5 + dir.y * 2.0 + 2.1),
    0.5 + 0.5 * sin(dir.x * 4.5 + dir.y * 2.0 + 4.2)
  ) * prismRim * 0.55;

  float specTop = pow(max(0.0, -dir.y * 0.92 - dir.x * 0.25), 2.6) * edge * uGlare * 1.65;
  float rim = smoothstep(-2.2, 0.0, dist) * (0.35 + uGlare * 0.85);

  col = mix(col, uTint.rgb, uTint.a);
  col -= vec3(lens * 0.05 * uDepth);
  col += rainbow + vec3(specTop + rim * 0.62);
  fragColor = vec4(col, 1.0);
}
