// iOS 27 (24A437) MediaCoreUI.Backdrop.CompositeRenderer.
// Reconstructed from the original Metal AIR programs with namespaced symbols.
#include <metal_stdlib>
using namespace metal;

struct NativeAppleBackdropModel {
    float4x4 matrix;
    short parent;
    float timeScale;
};

struct NativeAppleBackdropUniforms {
    float time;
    float4x4 viewMatrix;
    NativeAppleBackdropModel models[3];
    float textureTransitionMix;
    float warpMix;
    float pinchMix;
    float downsample;
    short width;
    short height;
    float saturation;
    float whiteScrimAlpha;
    float blackScrimAlpha;
    float4 spectrumPower;
};
static_assert(sizeof(NativeAppleBackdropUniforms) == 368, "AIR layout");

struct NativeAppleBackdropInput {
    float4 position [[attribute(0)]];
    float2 uv [[attribute(1)]];
    float4 fromPosition [[attribute(2)]];
    float4 toPosition [[attribute(3)]];
};

struct NativeAppleBackdropOut {
    float4 position [[position]];
    float2 uv;
    float2 mask;
    uint id [[flat]];
};

constexpr sampler nativeAppleBackdropSampler(coord::normalized, address::clamp_to_edge, filter::linear);

inline float4 nativeAppleBackdropSpin(float4 p, float a) {
    float c = cos(a), s = sin(a);
    return float4(p.x * c + p.y * s, p.y * c - p.x * s, p.zw);
}

inline half3 nativeAppleBackdropWhiteScrim(half4 c, float a) {
    return mix(c.rgb / max(c.a, half(1e-4)), half3(1.0h), half(a));
}

inline float nativeAppleBackdropIGN(float2 p) {
    return fract(52.9829189f * fract(dot(p, float2(0.06711056f, 0.00583715f))));
}

inline half3 nativeAppleBackdropDither8(half3 c, float2 pixelPos) {
    // Achromatic Triangular-PDF IGN in [-1, +1] / 255 (zero mean, breaks 8-bit bands cleanly).
    float n1 = nativeAppleBackdropIGN(pixelPos);
    float n2 = nativeAppleBackdropIGN(pixelPos + float2(17.0f, 31.0f));
    float tri = (n1 + n2 - 1.0f) / 255.0f;
    return clamp(c + half3(half(tri)), half3(0.0h), half3(1.0h));
}

vertex NativeAppleBackdropOut nativeAppleBackdropRotationVertex(
    NativeAppleBackdropInput v [[stage_in]],
    uint id [[instance_id]],
    constant NativeAppleBackdropUniforms& u [[buffer(1)]]
) {
    NativeAppleBackdropModel m = u.models[id];
    float t = 6.28318530718f * u.time;
    float4 p = m.matrix * nativeAppleBackdropSpin(v.position, t / m.timeScale);
    if (m.parent != -1) {
        p = nativeAppleBackdropSpin(p, t / u.models[m.parent].timeScale);
    }
    p = u.viewMatrix * p;
    float x = mix(u.spectrumPower.x, u.spectrumPower.y, 0.1f);
    p.xy *= 1.0f + 0.33f * x * x;
    p.z = float(id / 3u);
    return { p, v.uv, float2(0.0f), id };
}

fragment half4 nativeAppleBackdropRotationFragment(
    NativeAppleBackdropOut v [[stage_in]],
    constant NativeAppleBackdropUniforms& u [[buffer(1)]],
    texture2d<half> src [[texture(0)]]
) {
    half3 c = half3(0.3h);
    if (!is_null_texture(src)) {
        c = src.sample(nativeAppleBackdropSampler, v.uv).rgb;
    }
    c = mix(c, half3(0.0h), half(u.blackScrimAlpha + 0.0075f * float(v.id)));
    c = (c - 0.5h) * half(1.0f + 0.076f * u.spectrumPower.x) + 0.5h;
    float s = float(half(u.saturation + 0.166f * u.spectrumPower.z));
    float3 q = float3(0.2126f, 0.7152f, 0.0722f) * (1.0f - s);
    half3x3 m = half3x3(
        half3(float3(0.2126f + 0.7873f * s, q.xx)),
        half3(float3(q.y, 0.7152f + 0.2848f * s, q.y)),
        half3(float3(q.zz, 0.0722f + 0.9278f * s))
    );
    return half4(m * c, 1.0h);
}

vertex NativeAppleBackdropOut nativeAppleBackdropPinchVertex(
    NativeAppleBackdropInput v [[stage_in]],
    constant NativeAppleBackdropUniforms& u [[buffer(1)]]
) {
    float2 target = mix(v.fromPosition.xy, v.toPosition.xy, u.warpMix);
    float2 base = (v.position.xy - 0.5f) * (2.0f + 0.5f * (1.0f - u.pinchMix));
    return { float4(mix(base, target, u.pinchMix), v.position.zw), v.uv, v.fromPosition.xy, 0 };
}

fragment half4 nativeAppleBackdropPinchFragment(
    NativeAppleBackdropOut v [[stage_in]],
    constant NativeAppleBackdropUniforms& u [[buffer(1)]],
    texture2d<half> src [[texture(0)]],
    texture3d<half> lut [[texture(1)]]
) {
    float3 p = clamp(float3(nativeAppleBackdropWhiteScrim(src.sample(nativeAppleBackdropSampler, v.uv), u.whiteScrimAlpha)), 0.0f, 1.0f);
    return half4(lut.sample(nativeAppleBackdropSampler, p).rgb, 1.0h);
}

fragment half4 nativeAppleBackdropPinchDitheredFragment(
    NativeAppleBackdropOut v [[stage_in]],
    constant NativeAppleBackdropUniforms& u [[buffer(1)]],
    texture2d<half> src [[texture(0)]],
    texture3d<half> lut [[texture(1)]]
) {
    float3 p = clamp(float3(nativeAppleBackdropWhiteScrim(src.sample(nativeAppleBackdropSampler, v.uv), u.whiteScrimAlpha)), 0.0f, 1.0f);
    return half4(nativeAppleBackdropDither8(lut.sample(nativeAppleBackdropSampler, p).rgb, v.position.xy), 1.0h);
}

vertex NativeAppleBackdropOut nativeAppleBackdropIdentityVertex(
    NativeAppleBackdropInput v [[stage_in]]
) {
    return { v.position, v.uv, float2(0.0f), 0 };
}

fragment half4 nativeAppleBackdropTexturedFragment(
    NativeAppleBackdropOut v [[stage_in]],
    texture2d<half> src [[texture(0)]]
) {
    half4 sampled = src.sample(nativeAppleBackdropSampler, v.uv);
    return half4(nativeAppleBackdropDither8(sampled.rgb, v.position.xy), 1.0h);
}

fragment half4 nativeAppleBackdropBlendedFragment(
    NativeAppleBackdropOut v [[stage_in]],
    constant NativeAppleBackdropUniforms& u [[buffer(1)]],
    texture2d<half> src [[texture(0)]],
    texture2d<half> dst [[texture(1)]]
) {
    return mix(dst.sample(nativeAppleBackdropSampler, v.uv), src.sample(nativeAppleBackdropSampler, v.uv), half(u.textureTransitionMix));
}
