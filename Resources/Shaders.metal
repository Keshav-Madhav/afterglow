#include <metal_stdlib>
using namespace metal;

// Must match `Uniforms` in Renderer.swift, field for field.
struct Uniforms {
    float4 colorA, colorB;     // the two light colours
    float4 notch;              // centre x, bottom edge, half width, corner radius, in points; width 0 = none
    float2 size;               // screen size in points
    float  scale;              // pixels per point
    float  time;               // motion clock, seconds
    float  head;               // where the middle of the light is, 0-1 around the screen, clockwise from the top
    float  arc;                // how much of the edge it covers, 0-1
    float  light;              // 0 = no music, nothing there
    float  volume;             // how loud it is right now, 0-1
    float  travel;             // 0 = an even glow all round, 1 = only the patch that goes round
    float  band;               // 0 = quiet: only soft colour. 1 = full: a solid band inside it as well
    float  bass, swell;        // about 0-1; swell rises and falls with each beat
    float  coverAlpha;         // 0 = the normal wallpaper shows through
    float  coverMix;           // 0 = previous cover, 1 = current cover
    float  aspectOld, aspectNew;
    float  coverBrightness;
    float  rimAlpha;
    float  thickness;          // points
    float  glow;               // 0-1
    float  parallax;
    float  titleShade;
    float  opening;            // lock screen: 1 = the password field is uncovered
    float  openingWide;        // 1 = and everything around it
    float  notchOpen;          // 1 = an island is open over the notch: the light steps aside
    float  lyricShade;         // 1 = the middle is darkened so lyrics read well
};

struct VOut { float4 pos [[position]]; float2 uv; };

vertex VOut fullscreen(uint id [[vertex_id]]) {
    float2 uv = float2((id << 1) & 2, id & 2);
    return { float4(uv * float2(2, -2) + float2(-1, 1), 0, 1), uv };
}

constexpr sampler mirrored(address::mirrored_repeat, filter::linear, mip_filter::linear);

// ---------------------------------------------------------------- helpers

// The smaller of two distances, with the corner between them rounded off over k points.
static float smoothMin(float a, float b, float k) {
    float h = max(k - abs(a - b), 0.0) / k;
    return min(a, b) - h * h * k * 0.25;
}

// ---------------------------------------------------------------- the cover

// p: centre origin, y down, measured in screen heights.
static float3 coverColor(float2 p, float aspect, constant Uniforms &u,
                         texture2d<float> sharp, texture2d<float> soft,
                         texture2d<float> haze, texture2d<float> depth) {
    float t = u.time;
    float2 size = float2(1.10 * aspect, 1.10) * (1 + 0.022 * sin(t * 0.17) + 0.012 * u.swell);
    float2 q = p - float2(0.018 * sin(t * 0.113), 0.014 * cos(t * 0.091));
    float a = 0.006 * sin(t * 0.07);
    q = float2(q.x * cos(a) - q.y * sin(a), q.x * sin(a) + q.y * cos(a));
    float2 uv = q / size + 0.5;

    // How far past the side of the cover we are, in cover heights. Past the side the cover is
    // mirrored, and the further out it goes the more it melts.
    float over = (abs(uv.x - 0.5) - 0.5) * aspect;
    float loose = smoothstep(-0.08, 0.45, over);
    uv += loose * 0.032 * float2(sin(uv.y * 5.1 + t * 0.31) + 0.5 * sin(uv.y * 9.7 - t * 0.23),
                                 cos(uv.x * 4.3 - t * 0.27));

    // The subject moves against its background, which is what makes a still cover feel alive.
    float d = depth.sample(mirrored, uv).r - 0.5;
    uv += d * u.parallax * float2(sin(t * 0.43), 0.6 * cos(t * 0.31));

    float3 c = sharp.sample(mirrored, uv).rgb;
    float toSoft = smoothstep(-0.01, 0.11, over), toHaze = smoothstep(0.08, 0.36, over);
    if (toSoft > 0) c = mix(c, soft.sample(mirrored, uv).rgb, toSoft);
    if (toHaze > 0) c = mix(c, haze.sample(mirrored, uv).rgb, toHaze);
    return c * (1 - 0.45 * smoothstep(0.05, 0.5, over));
}

// ---------------------------------------------------------------- the light

// How far around the screen a point near the edge is: 0-1, clockwise from the top centre, at an even
// pace. Corners are treated as wide arcs, so the light glides round them instead of jumping.
static float around(float2 c, float2 half_) {
    float r = min(120.0, min(half_.x, half_.y) * 0.5);
    float2 flat = half_ - r, q = abs(c), k = q - flat;
    float bend = r * M_PI_2_F, side = flat.x + bend + flat.y, l;
    if (k.x > 0 && k.y > 0) l = flat.x + r * atan2(k.x, k.y);
    else if (half_.y - q.y < half_.x - q.x) l = min(q.x, flat.x);
    else l = flat.x + bend + (flat.y - min(q.y, flat.y));
    float s = c.x >= 0 ? (c.y < 0 ? l : 2 * side - l) : (c.y >= 0 ? 2 * side + l : 4 * side - l);
    return s / (4 * side);
}

// One gradient that travels around the screen, from the edge inward and along the notch.
// Returns the colour, and how strong the light is in a.
static float4 rim(float2 pt, constant Uniforms &u) {
    float2 half_ = u.size * 0.5, c = pt - half_;
    float2 e = half_ - abs(c);
    float d = smoothMin(e.x, e.y, 18);                                  // points in from the edge
    float inNotch = 1;
    if (u.notch.z > 0) {
        // The notch is a rounded box hanging from above the screen; light runs along its outline too.
        float2 box = float2(u.notch.z, (u.notch.y + 80) * 0.5);
        float2 k = abs(pt - float2(u.notch.x, u.notch.y - box.y)) - box + u.notch.w;
        float n = length(max(k, 0)) + min(max(k.x, k.y), 0.0) - u.notch.w;
        inNotch = smoothstep(mix(-1.0, 0.0, u.notchOpen), mix(0.5, 26.0, u.notchOpen), n);
        d = smoothMin(d, n + 260 * u.notchOpen, 18);
    }
    d = max(d, 0.0);
    float tail = (7 + 24 * u.glow) * mix(1.7, 1.0, u.band), far = tail * 5.5 + u.thickness * 1.5;
    if (d > far || inNotch <= 0) return 0;

    // A glow all round, and a patch that goes round in it: a short rise at the front (negative q), a long fade behind.
    float q = fract(around(c, half_) - u.head + 0.5) - 0.5, h = u.arc * 0.5;
    float patch = 1;
    if (u.arc < 0.99) {
        float rise = 0.06 + 0.24 * u.arc, fade = 0.08 + 0.55 * u.arc;
        patch = smoothstep(-h, -h + rise, q) * (1 - smoothstep(h - fade, h, q));
    }
    float ring = mix(1.0, 0.0, u.travel) * mix(0.45, 1.0, u.band);      // how much of the light is everywhere
    float lit = ring + (1 - ring) * patch;
    if (lit <= 0.002) return 0;

    // The first colour leads, the second follows, and they meet again on the far side.
    float m = smoothstep(0.08, 0.92, 0.5 + 0.5 * sin(q * 2 * M_PI_F));
    float3 col = sqrt(mix(u.colorA.rgb * u.colorA.rgb, u.colorB.rgb * u.colorB.rgb, m));

    // Long waves in the thickness, moving with the light.
    float wave = 0.5 + 0.5 * (0.6 * sin(q * 4 * M_PI_F + u.time * 0.5) + 0.4 * sin(q * 6 * M_PI_F - u.time * 0.4));
    float power = 0.16 + 0.50 * u.volume + 0.30 * u.bass + 0.75 * u.swell;
    float body = mix(wave * (0.35 + 0.65 * wave), 1.0, patch) * mix(0.75 * ring, 1.0, patch);
    float thick = u.band * u.thickness * 0.42 * body * (0.70 + 0.30 * wave) * power;
    float peak = mix(0.32 + 0.46 * u.volume + 0.22 * u.swell, 0.70 + 0.30 * u.volume, u.band);

    float x = max(0.0, d - thick);
    float near = mix(5.0 + 10.0 * u.glow, 2.0 + 3.2 * u.glow + thick * 0.10, u.band);
    float fall = 0.62 / (1 + (x * x) / (near * near)) + 0.38 * exp(-x / tail);
    fall *= 1 - smoothstep(far * 0.45, far, d);
    return float4(col, saturate(lit * peak * fall) * inNotch);
}

// ---------------------------------------------------------------- frame

fragment float4 frame(VOut in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                      texture2d<float> sharpA [[texture(0)]], texture2d<float> softA [[texture(1)]],
                      texture2d<float> hazeA [[texture(2)]], texture2d<float> depthA [[texture(3)]],
                      texture2d<float> sharpB [[texture(4)]], texture2d<float> softB [[texture(5)]],
                      texture2d<float> hazeB [[texture(6)]], texture2d<float> depthB [[texture(7)]]) {
    float2 pt = in.uv * u.size;
    float3 rgb = 0;
    float alpha = 0;

    if (u.coverAlpha > 0.001) {
        float2 p = (pt - u.size * 0.5) / u.size.y;
        // A new cover opens from the middle outward, with an uneven edge.
        float wob = 0.10 * sin(atan2(p.y, p.x) * 3 + u.time * 0.6) * length(p);
        float m = smoothstep(0.0, 0.45, u.coverMix * 1.75 - length(p) - wob);
        float3 c = 0;
        if (m < 1) c += (1 - m) * coverColor(p, u.aspectOld, u, sharpA, softA, hazeA, depthA);
        if (m > 0) c += m * coverColor(p, u.aspectNew, u, sharpB, softB, hazeB, depthB);

        float2 e2 = min(pt, u.size - pt) / u.size.y;
        c *= 1 - 0.13 * (1 - smoothstep(0.0, 0.20, min(e2.x, e2.y)));
        c *= 1 - u.titleShade * 0.45 * smoothstep(0.18, 0.50, p.y);                 // keeps the song name readable
        c *= 1 - u.lyricShade * (0.12 + 0.38 * exp(-(p.x * p.x * 1.5 + p.y * p.y * 5.0)));
        c *= u.coverBrightness * (1 + 0.05 * u.bass);
        float a = u.coverAlpha;
        if (u.opening > 0) {       // a soft-edged window onto the system's password field
            float w = u.openingWide, r = mix(17.0, 40.0, w);
            float2 k = abs(pt - float2(u.size.x * 0.5, u.size.y - mix(55.0, 120.0, w))) - mix(float2(112, 17), float2(150, 105), w) + r;
            float edge = length(max(k, 0)) + min(max(k.x, k.y), 0.0) - r;
            a *= 1 - u.opening * (1 - smoothstep(-1.0, mix(1.5, 45.0, w), edge));
        }
        rgb = c * a;
        alpha = a;
    }

    if (u.rimAlpha * u.light > 0.001) {
        float4 l = rim(pt, u);
        float i = l.a * u.rimAlpha * u.light;
        rgb = rgb * (1 - i * i) + l.rgb * i * (1 - rgb * (1 - i) * 0.6);     // strong light covers, faint light adds
        alpha = max(alpha, i);
    }

    // A little noise hides banding in the long, dark gradients.
    float g = fract(52.9829189 * fract(dot(in.pos.xy, float2(0.06711056, 0.00583715))));
    float n = (g - 0.5) / 255.0 * step(0.0005, alpha);
    rgb += n;
    if (alpha < 0.998) alpha = saturate(alpha + n);
    return float4(saturate(rgb), alpha);
}

// ---------------------------------------------------------------- blurring a cover once, on load

kernel void blurPass(texture2d<float> src [[texture(0)]], texture2d<float, access::write> dst [[texture(1)]],
                     constant float4 &p [[buffer(0)]],     // direction x, y; sigma in output pixels; source mip
                     uint2 id [[thread_position_in_grid]]) {
    float2 size = float2(dst.get_width(), dst.get_height());
    float2 uv = (float2(id) + 0.5) / size;
    float4 sum = 0;
    float total = 0;
    int n = int(ceil(p.z * 2.8));
    for (int i = -n; i <= n; i++) {
        float w = exp(-float(i * i) / (2 * p.z * p.z));
        sum += w * src.sample(mirrored, uv + p.xy * float(i) / size, level(p.w));
        total += w;
    }
    dst.write(sum / total, id);
}
