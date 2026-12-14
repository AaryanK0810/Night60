#include <metal_stdlib>
using namespace metal;

struct ResolveParams {
    uint frameCount;
    float gain;
    uint isTrails;
};

/// Resets the floating-point accumulation buffer to zero before a new capture.
kernel void clearAccumulation(
    texture2d<float, access::write> accumTex [[texture(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= accumTex.get_width() || gid.y >= accumTex.get_height()) {
        return;
    }
    accumTex.write(float4(0.0, 0.0, 0.0, 1.0), gid);
}

/// Accumulates linear-light RGB frames for Night Mode (low-light averaging & noise reduction).
kernel void accumulateNight(
    texture2d<float, access::read> inputTex [[texture(0)]],
    texture2d<float, access::read_write> accumTex [[texture(1)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= accumTex.get_width() || gid.y >= accumTex.get_height()) {
        return;
    }

    float3 srgbIn = inputTex.read(gid).rgb;
    float3 linearIn = pow(max(srgbIn, float3(0.0)), float3(2.2));
    float3 current = accumTex.read(gid).rgb;

    accumTex.write(float4(current + linearIn, 1.0), gid);
}

/// Accumulates maximum linear brightness per pixel for Light Trails mode.
kernel void accumulateTrails(
    texture2d<float, access::read> inputTex [[texture(0)]],
    texture2d<float, access::read_write> accumTex [[texture(1)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= accumTex.get_width() || gid.y >= accumTex.get_height()) {
        return;
    }

    float3 srgbIn = inputTex.read(gid).rgb;
    float3 linearIn = pow(max(srgbIn, float3(0.0)), float3(2.2));
    float3 current = accumTex.read(gid).rgb;

    accumTex.write(float4(max(current, linearIn), 1.0), gid);
}

/// Resolves the 32-bit float accumulation texture to an 8-bit BGRA display/save texture
/// with soft highlight roll-off and sRGB gamma encoding.
kernel void resolveOutput(
    texture2d<float, access::read> accumTex [[texture(0)]],
    texture2d<float, access::write> outputTex [[texture(1)]],
    constant ResolveParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= outputTex.get_width() || gid.y >= outputTex.get_height()) {
        return;
    }

    float3 accum = accumTex.read(gid).rgb;
    float3 linearColor;

    if (params.isTrails != 0) {
        linearColor = accum * max(params.gain, 1.0);
    } else {
        float denom = max(float(params.frameCount), 1.0);
        linearColor = (accum / denom) * params.gain;
    }

    // Preserve shadows & midtones faithfully while smoothly compressing highlights above 0.65
    float3 excess = max(linearColor - float3(0.65), float3(0.0));
    float3 toneMapped = linearColor / (float3(1.0) + excess * 0.85);

    float3 srgb = pow(clamp(toneMapped, 0.0, 1.0), float3(1.0 / 2.2));
    outputTex.write(float4(srgb, 1.0), gid);
}
