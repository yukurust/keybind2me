#include <metal_stdlib>
using namespace metal;

// One quadrant of the measured 71-pixel Dock. The first three values are
// responses to neutral inputs 32, 128 and 224 in display-referred sRGB.
struct Cell {
    float dark, mid, light, dx, dy, sigmaX, sigmaY, coverage, refraction;
};

// Interpolate the measured optics, never the rendered backdrop.
Cell blend(Cell a, Cell b, float t) {
    return {mix(a.dark, b.dark, t), mix(a.mid, b.mid, t), mix(a.light, b.light, t),
            mix(a.dx, b.dx, t), mix(a.dy, b.dy, t), mix(a.sigmaX, b.sigmaX, t),
            mix(a.sigmaY, b.sigmaY, t), mix(a.coverage, b.coverage, t),
            mix(a.refraction, b.refraction, t)};
}

kernel void dockGlass(texture2d<float, access::sample> source [[texture(0)]],
                      texture2d<float, access::write> output [[texture(1)]],
                      const device Cell *profile [[buffer(0)]],
                      constant float &backingScale [[buffer(1)]],
                      uint2 p [[thread_position_in_grid]]) {
    const uint2 size(output.get_width(), output.get_height());
    if (any(p >= size)) return;
    const float scale = min(float(size.y) / 71.f, float(size.x) / 42.6f);
    const uint2 edge = min(p, size - 1 - p);
    const float2 pos = clamp((float2(edge) + .5f) / scale - .5f, 0.f, 35.f);
    const uint2 lo = uint2(pos), hi = min(lo + 1, uint2(35));
    const float2 t = fract(pos);
    const Cell l = blend(
        blend(profile[lo.y * 36 + lo.x], profile[lo.y * 36 + hi.x], t.x),
        blend(profile[hi.y * 36 + lo.x], profile[hi.y * 36 + hi.x], t.x), t.y);
    if (l.coverage < .001f) {
        output.write(float4(0), p);
        return;
    }

    // Fetch only inside the source rectangle. Near the antialiased rim,
    // superimpose an unrefracted ray on the refracted, softly filtered ray.
    constexpr sampler s(coord::pixel, address::clamp_to_edge, filter::linear);
    float2 uv = float2(p) + .5f;
    float2 side = sign(float2(size) * .5f - uv);
    float2 center = uv + float2(l.dx, l.dy) * scale * side;
    float2 sigma = float2(l.sigmaX, l.sigmaY) * min(scale, backingScale);
    float2 f = fract(center - .5f);
    float2 step = sqrt(2 * max(sigma * sigma - f * (1 - f), float2(0)));
    float3 c(0);
    for (int y = -1; y <= 1; ++y) {
        for (int x = -1; x <= 1; ++x) {
            float weight = (x == 0 ? .5f : .25f) * (y == 0 ? .5f : .25f);
            c += weight * source.sample(s, center + step * float2(x, y)).rgb;
        }
    }
    float3 base = source.sample(s, uv).rgb;
    c = mix(base, c, l.refraction);

    // Neutral transfer plus saturation fitted separately on 24 color patches.
    float luma = dot(c, float3(.23239f, .70183f, .06578f));
    float v = (luma * 255.f - 128.f) / 96.f;
    float3 color = (l.mid + .5f * (l.light - l.dark) * v
                    + (.5f * (l.light + l.dark) - l.mid) * v * v) / 255.f;
    color += (c - luma) * (1.12384f - .07147f * v) * (l.light - l.dark) / 122.f;
    // Output premultiplied alpha. The compositor adds the real background
    // back at partially covered pixels.
    float mask = l.coverage;
    output.write(float4(clamp(color - base * (1 - mask), 0.f, mask), mask), p);
}
