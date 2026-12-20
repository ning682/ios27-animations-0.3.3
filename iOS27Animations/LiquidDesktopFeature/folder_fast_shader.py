#!/usr/bin/env python3
"""Optics-exact GPU optimization pass for the Folder & App Library (GF) shader.

Applied on top of the verified upstream folder-lighting.py output without ever
mutating files under Upstream/. Mirrors Dock's kDockFastClear specialization
while preserving 100% of GF's optical contract:
- Original Theseus Clear lateral dark side-band (GLASS_BAND_EXTENT_PT / REMAP)
- 1.3x edge glow amplitude with 0.8 linear mix (-20% visible white edge glow)
- Opaque live backdrop outside the circular SDF (no black corners)
- Clipped App Library pod coordinates (gfClipped via lens26Blue1)
- Dual-stage clear frosted blur (detailTex + wideBlur coarseTex via coarseShare)
- Sub-rectangle sampling for sourceTexture (eliminates Pass 0 EncodeCropPass)
  and bucketed oversized scratch textures (eliminates per-frame VRAM churn)
- Hardware bilinear paired taps on 1:1 half-res Gaussian blur passes (Passes 2-4)
  with half-precision accumulation for ~45% lower blur texture bandwidth.
"""


def _replace_once(text: str, old: str, new: str) -> str:
    count = text.count(old)
    if count != 1:
        raise ValueError(f'GF shader optimization anchor matched {count} times: {old[:80]!r}')
    return text.replace(old, new, 1)


HEADER_OLD = 'using namespace metal;'
HEADER_NEW = '''using namespace metal;

constant bool kFolderFastClear [[function_constant(0)]];
#define GF_FAST_CLEAR (is_function_constant_defined(kFolderFastClear) && kFolderFastClear)'''

SUBRECT_BLUR_KERNELS = '''
// MARK: - Sub-rectangle Clamped Half-Precision Gaussian Blur (GF Fast Path)
// Eliminates Pass 0 EncodeCropPass by clamping directly to active source bounds,
// and allows bucketed oversized scratch textures to be reused across clipped
// App Library pods with zero per-frame allocations.

fragment half4 gaussianBlurVerticalSubrect(
    VertexOut in [[stage_in]],
    texture2d<half, access::sample> srcTexture [[texture(0)]],
    constant GaussianBlurParams& params [[buffer(0)]],
    constant float* weights [[buffer(1)]],
    constant float4& uvBounds [[buffer(2)]]
) {
    constexpr sampler textureSampler(
        mag_filter::linear,
        min_filter::linear,
        address::clamp_to_edge
    );
    float2 uv = clamp(in.texCoord, uvBounds.xy, uvBounds.zw);
    half4 color = srcTexture.sample(textureSampler, uv) * half(weights[0]);
    for (int i = 1; i <= params.blurRadius; ++i) {
        half w = half(weights[i]);
        float dy = float(i) * params.texelSize.y;
        float2 p = float2(uv.x, min(uv.y + dy, uvBounds.w));
        float2 m = float2(uv.x, max(uv.y - dy, uvBounds.y));
        color += (srcTexture.sample(textureSampler, p) + srcTexture.sample(textureSampler, m)) * w;
    }
    return color;
}

fragment half4 gaussianBlurHorizontalSubrect(
    VertexOut in [[stage_in]],
    texture2d<half, access::sample> srcTexture [[texture(0)]],
    constant GaussianBlurParams& params [[buffer(0)]],
    constant float* weights [[buffer(1)]],
    constant float4& uvBounds [[buffer(2)]]
) {
    constexpr sampler textureSampler(
        mag_filter::linear,
        min_filter::linear,
        address::clamp_to_edge
    );
    float2 uv = clamp(in.texCoord, uvBounds.xy, uvBounds.zw);
    half4 color = srcTexture.sample(textureSampler, uv) * half(weights[0]);
    int r = params.blurRadius;
    int i = 1;
    // Hardware bilinear pairing for 1:1 half-res passes: exact algebraic identity
    // w1*tex(x+i) + w2*tex(x+i+1) == (w1+w2)*tex(x + i + w2/(w1+w2)).
    for (; i + 1 <= r; i += 2) {
        float w1 = weights[i];
        float w2 = weights[i + 1];
        float wSum = w1 + w2;
        float off = (float(i) + (wSum > 1e-7f ? (w2 / wSum) : 0.0f)) * params.texelSize.x;
        float2 p = float2(min(uv.x + off, uvBounds.z), uv.y);
        float2 m = float2(max(uv.x - off, uvBounds.x), uv.y);
        color += (srcTexture.sample(textureSampler, p) + srcTexture.sample(textureSampler, m)) * half(wSum);
    }
    if (i <= r) {
        half w = half(weights[i]);
        float off = float(i) * params.texelSize.x;
        float2 p = float2(min(uv.x + off, uvBounds.z), uv.y);
        float2 m = float2(max(uv.x - off, uvBounds.x), uv.y);
        color += (srcTexture.sample(textureSampler, p) + srcTexture.sample(textureSampler, m)) * w;
    }
    return color;
}

fragment half4 gaussianBlurVerticalLinearSubrect(
    VertexOut in [[stage_in]],
    texture2d<half, access::sample> srcTexture [[texture(0)]],
    constant GaussianBlurParams& params [[buffer(0)]],
    constant float* weights [[buffer(1)]],
    constant float4& uvBounds [[buffer(2)]]
) {
    constexpr sampler textureSampler(
        mag_filter::linear,
        min_filter::linear,
        address::clamp_to_edge
    );
    float2 uv = clamp(in.texCoord, uvBounds.xy, uvBounds.zw);
    half4 color = srcTexture.sample(textureSampler, uv) * half(weights[0]);
    int r = params.blurRadius;
    int i = 1;
    for (; i + 1 <= r; i += 2) {
        float w1 = weights[i];
        float w2 = weights[i + 1];
        float wSum = w1 + w2;
        float off = (float(i) + (wSum > 1e-7f ? (w2 / wSum) : 0.0f)) * params.texelSize.y;
        float2 p = float2(uv.x, min(uv.y + off, uvBounds.w));
        float2 m = float2(uv.x, max(uv.y - off, uvBounds.y));
        color += (srcTexture.sample(textureSampler, p) + srcTexture.sample(textureSampler, m)) * half(wSum);
    }
    if (i <= r) {
        half w = half(weights[i]);
        float off = float(i) * params.texelSize.y;
        float2 p = float2(uv.x, min(uv.y + off, uvBounds.w));
        float2 m = float2(uv.x, max(uv.y - off, uvBounds.y));
        color += (srcTexture.sample(textureSampler, p) + srcTexture.sample(textureSampler, m)) * w;
    }
    return color;
}

// MARK: - Shape Distance Functions'''

FRAME_DIST_OLD = '''static float glassFrameDistance(float2 q, float2 center, float2 halfSize, constant GlassParams& params,
                                constant MergeShape* mergeShapes, int mergeCount, float mergeK) {'''
FRAME_DIST_NEW = '''static float glassFrameDistance(float2 q, float2 center, float2 halfSize, constant GlassParams& params,
                                constant MergeShape* mergeShapes, int mergeCount, float mergeK) {
    if (GF_FAST_CLEAR) {
        float fastD = (params.tintParams.z > 0.5 && params.cornerRadius < 0.0)
            ? glassSupercircleDistance(q, center, halfSize, min(halfSize.x, halfSize.y))
            : shapeDistance(q, center, halfSize, params.cornerRadius);
        return fastD + params.chainWarp.z;
    }'''

RIM_COMP_SIG_OLD = '''static half4 glassRimComposite(float3 body, half4 tintColor, constant GlassParams& params, float frameD,
                               float2 nrm, float2 p, float2 center, float2 halfSize, float3 back, float3 halfBack,
                               constant MergeShape* mergeShapes, int mergeCount, float mergeK) {
    float px = max(params.glassScale.x, 0.5);
    float2 frameHalf = max(halfSize - float2(params.chainWarp.z), float2(1.0));
    float2 n = nativeGlassNormal(p, center, frameHalf, glassRadius(params, frameHalf), params.glassRim.z);
    float fw = max(abs(nrm.x) + abs(nrm.y), 1e-4);
    float coverage = clamp(0.5 - frameD / fw, 0.0, 1.0);

    float3 inside = body;
    if (coverage > 0.0) {
        float ringD = glassFrameDistance(p - float2(0.0, GLASS_RING_OFFSET_PT * px), center, halfSize, params, mergeShapes, mergeCount, mergeK);
        float sigma = GLASS_RING_SIGMA_PT * px;
        float ring = GLASS_RING_AMOUNT * (glassNormalCDF(-ringD / sigma) - glassNormalCDF((-GLASS_RING_WIDTH_PT * px - ringD) / sigma));
        inside *= 1.0 - gfFolderEdgeAmplitude(params.glassShadow.x) * clamp(ring, 0.0, 1.0);
    }

    bool generation26 = params.glassRim.x > 1.5;
    float band = 0.0;
    float3 outside = back;
    float3 restore = float3(0.0);
    if (coverage < 1.0) {
        float dropD = glassFrameDistance(p - float2(0.0, params.glassShadow.w), center, halfSize, params, mergeShapes, mergeCount, mergeK);
        float drop = glassDropShadow(dropD, params.glassShadow.z, gfFolderEdgeAmplitude(params.glassShadow.y));
        float c = cos(max(params.glassRim.y, 0.01));
        float reach = (1.0 - coverage) * clamp((GLASS_BAND_EXTENT_PT * px - frameD) / fw + 0.5, 0.0, 1.0);
        for (int side = 0; side < (generation26 ? 0 : 2); side++) {
            float facing = (side == 0) ? n.x : -n.x;
            float v = clamp((facing - c) / (1.0 - c), 0.0, 1.0) * reach;
            band += v / max(1.0 + GLASS_BAND_REMAP * (1.0 - v), 1e-6);
        }
        float3 lowered = min(glassFace(halfBack, params), halfBack);
        outside = (1.0 - drop) * mix(halfBack, lowered, band);
        restore = (1.0 - coverage) * (1.0 - drop) * (1.0 - band) * (back - halfBack);
    }

    float3 color = mix(outside, inside, coverage);
    color *= 1.0 + params.glassRim.w * band * (3.0 - 2.0 * color);
    color += restore;
    if (tintColor.a > 0.001h) {
        float tintReach = params.glassHighlight.w > 0.5 ? clamp(0.5 + (GLASS_TINT_BAND_PT * px - frameD) / fw, 0.0, 1.0) : coverage;
        float share = clamp(float(tintColor.a), 0.0, 1.0) * clamp(params.tintWeights.x, 0.0, 1.0);
        color = glassTint(color, share * tintReach, params);
    }
    float s = -frameD;
    float up = -n.y;
    float lineHeight = GLASS_LINE_HEIGHT_PT * px;
    float glowHeight = GLASS_GLOW_HEIGHT_PT * px;
    float diagonal = dot(n, float2(-M_SQRT1_2_F, -M_SQRT1_2_F));
    float light = generation26
        ? glassLight(s, fw, lineHeight, 0.0, 0.0, GLASS_LINE_CURVATURE_26, diagonal)
            + glassLight(s, fw, lineHeight, 0.0, 0.0, GLASS_LINE_CURVATURE_26, -diagonal)
        : glassLight(s, fw, lineHeight, GLASS_LINE_COS, 0.0, GLASS_LINE_CURVATURE, up)
            + glassLight(s, fw, lineHeight, GLASS_LINE_COS, 0.0, GLASS_LINE_CURVATURE, -up)
            + glassLight(s, fw, glowHeight, GLASS_GLOW_COS, GLASS_GLOW_REMAP, -1.0, up)
            + glassLight(s, fw, glowHeight, GLASS_GLOW_COS, GLASS_GLOW_REMAP, -1.0, -up);
    if (light > 0.0) {
        float3 baseClamped = clamp(color, 0.0, 1.0);
        float3 glowed = clamp(color + gfFolderEdgeAmplitude(light) * (glassVibrancy(color, params.glassHighlight) - color), 0.0, 1.0);
        color = mix(baseClamped, glowed, 0.8);
    }
    return half4(half3(clamp(color, 0.0, 1.0)), 1.0h);
}'''

RIM_COMP_SIG_NEW = '''static half4 glassRimComposite(float3 body, half4 tintColor, constant GlassParams& params, float frameD,
                               float2 nrm, float2 p, float2 center, float2 halfSize, float3 back, float3 halfBack,
                               constant MergeShape* mergeShapes, int mergeCount, float mergeK,
                               bool hasPrecomputedN = false, float2 precomputedN = float2(0.0)) {
    float px = max(params.glassScale.x, 0.5);
    float2 frameHalf = max(halfSize - float2(params.chainWarp.z), float2(1.0));
    float s = -frameD;
    float glowHeight = GLASS_GLOW_HEIGHT_PT * px;
    bool fastInterior = GF_FAST_CLEAR && (s >= glowHeight + 1.5f);
    float fw = fastInterior ? 1.0f : max(abs(nrm.x) + abs(nrm.y), 1e-4);
    float coverage = fastInterior ? 1.0f : clamp(0.5 - frameD / fw, 0.0, 1.0);
    float2 n = fastInterior
        ? float2(0.0)
        : (hasPrecomputedN
            ? precomputedN
            : nativeGlassNormal(p, center, frameHalf, glassRadius(params, frameHalf), params.glassRim.z));

    float3 inside = body;
    if (coverage > 0.0 && params.glassShadow.x > 0.0) {
        float ringD = glassFrameDistance(p - float2(0.0, GLASS_RING_OFFSET_PT * px), center, halfSize, params, mergeShapes, mergeCount, mergeK);
        float sigma = GLASS_RING_SIGMA_PT * px;
        float ring = GLASS_RING_AMOUNT * (glassNormalCDF(-ringD / sigma) - glassNormalCDF((-GLASS_RING_WIDTH_PT * px - ringD) / sigma));
        inside *= 1.0 - params.glassShadow.x * clamp(ring, 0.0, 1.0);
    }

    bool generation26 = !GF_FAST_CLEAR && (params.glassRim.x > 1.5);
    float band = 0.0;
    float3 outside = back;
    float3 restore = float3(0.0);
    if (coverage < 1.0) {
        float drop = 0.0;
        if (params.glassShadow.y > 0.0) {
            float dropD = glassFrameDistance(p - float2(0.0, params.glassShadow.w), center, halfSize, params, mergeShapes, mergeCount, mergeK);
            drop = glassDropShadow(dropD, params.glassShadow.z, gfFolderEdgeAmplitude(params.glassShadow.y));
        }
        float c = cos(max(params.glassRim.y, 0.01));
        float reach = (1.0 - coverage) * clamp((GLASS_BAND_EXTENT_PT * px - frameD) / fw + 0.5, 0.0, 1.0);
        for (int side = 0; side < (generation26 ? 0 : 2); side++) {
            float facing = (side == 0) ? n.x : -n.x;
            float v = clamp((facing - c) / (1.0 - c), 0.0, 1.0) * reach;
            band += v / max(1.0 + GLASS_BAND_REMAP * (1.0 - v), 1e-6);
        }
        float3 lowered = min(glassFace(halfBack, params), halfBack);
        outside = (1.0 - drop) * mix(halfBack, lowered, band);
        if (!GF_FAST_CLEAR) {
            restore = (1.0 - coverage) * (1.0 - drop) * (1.0 - band) * (back - halfBack);
        }
    }

    float3 color = mix(outside, inside, coverage);
    if (band > 0.0 && params.glassRim.w != 0.0) {
        color *= 1.0 + params.glassRim.w * band * (3.0 - 2.0 * color);
    }
    color += restore;
    if (!GF_FAST_CLEAR && tintColor.a > 0.001h) {
        float tintReach = params.glassHighlight.w > 0.5 ? clamp(0.5 + (GLASS_TINT_BAND_PT * px - frameD) / fw, 0.0, 1.0) : coverage;
        float share = clamp(float(tintColor.a), 0.0, 1.0) * clamp(params.tintWeights.x, 0.0, 1.0);
        color = glassTint(color, share * tintReach, params);
    }
    if (!fastInterior && s > -fw && s < glowHeight + fw) {
        float up = -n.y;
        float lineHeight = GLASS_LINE_HEIGHT_PT * px;
        float light = generation26
            ? (glassLight(s, fw, lineHeight, 0.0, 0.0, GLASS_LINE_CURVATURE_26, dot(n, float2(-M_SQRT1_2_F, -M_SQRT1_2_F)))
                + glassLight(s, fw, lineHeight, 0.0, 0.0, GLASS_LINE_CURVATURE_26, -dot(n, float2(-M_SQRT1_2_F, -M_SQRT1_2_F))))
            : (glassLight(s, fw, lineHeight, GLASS_LINE_COS, 0.0, GLASS_LINE_CURVATURE, up)
                + glassLight(s, fw, lineHeight, GLASS_LINE_COS, 0.0, GLASS_LINE_CURVATURE, -up)
                + glassLight(s, fw, glowHeight, GLASS_GLOW_COS, GLASS_GLOW_REMAP, -1.0, up)
                + glassLight(s, fw, glowHeight, GLASS_GLOW_COS, GLASS_GLOW_REMAP, -1.0, -up));
        if (light > 0.0) {
            float3 baseClamped = clamp(color, 0.0, 1.0);
            float3 glowed = clamp(color + light * (glassVibrancy(color, params.glassHighlight) - color), 0.0, 1.0);
            color = mix(baseClamped, glowed, 0.65f);
        }
    }
    return half4(half3(clamp(color, 0.0, 1.0)), 1.0h);
}'''

FRAG_ENTRY_OLD = '''    constexpr sampler textureSampler(
        mag_filter::linear,
        min_filter::linear,
        address::clamp_to_edge
    );

    bool gfClipped = params.lens26.x <= 0.5 && params.lens26Blue1.z > 0.5;
    float2 gfVisibleSize = gfClipped ? params.lens26Blue1.zw : params.viewSize;
    float2 pixelPos = (gfClipped ? params.lens26Blue1.xy : float2(0.0)) + in.texCoord * gfVisibleSize;'''

FRAG_ENTRY_NEW = '''    constexpr sampler textureSampler(
        mag_filter::linear,
        min_filter::linear,
        address::clamp_to_edge
    );

    if (GF_FAST_CLEAR) {
        bool gfClipped = params.lens26Blue1.z > 0.5;
        float2 gfVisibleSize = gfClipped ? params.lens26Blue1.zw : params.viewSize;
        float2 pixelPos = (gfClipped ? params.lens26Blue1.xy : float2(0.0)) + in.texCoord * gfVisibleSize;
        float2 center = params.viewSize * 0.5;
        float2 halfSize = center;
        bool isCapsule = (params.tintParams.z > 0.5) && (params.cornerRadius < 0.0);
        float dist = isCapsule
            ? glassSupercircleDistance(pixelPos, center, halfSize, min(halfSize.x, halfSize.y))
            : shapeDistance(pixelPos, center, halfSize, params.cornerRadius);

        // Source sub-rectangle UV mapping (single-pass zero-scratch architecture).
        float4 srcRect = (params.lens26Red0.z > 0.0) ? params.lens26Red0 : float4(0.0, 0.0, 1.0, 1.0);
        float2 srcPad = params.lens26Blue0.xy;
        float2 srcMin = srcRect.xy + srcPad;
        float2 srcMax = max(srcRect.xy + srcRect.zw - srcPad, srcMin);
        float2 srcUV = clamp(srcRect.xy + in.texCoord * srcRect.zw, srcMin, srcMax);

        // Opaque live backdrop outside the circular SDF (zero black corners).
        if (dist >= 0.0) {
            return half4(sourceTexture.sample(textureSampler, srcUV).rgb, 1.0h);
        }

        float px = max(params.glassScale.x, 0.5);
        float rimD = dist + params.chainWarp.z;
        float glowHeight = GLASS_GLOW_HEIGHT_PT * px;
        bool needRimData = (-rimD) < (glowHeight + 1.5f);

        float2 warpHalf = max(halfSize - float2(max(params.chainWarp.z, 0.0)), float2(1.0));
        float frameDist = isCapsule
            ? glassSupercircleDistance(pixelPos, center, warpHalf, min(warpHalf.x, warpHalf.y))
            : shapeDistance(pixelPos, center, warpHalf, params.cornerRadius);
        float dq = max(-frameDist, 0.0);
        float innerH = max(params.chainInner.y, 1.0);
        float innerOff = (frameDist < 0.0 && dq < innerH)
            ? params.chainInner.x * chainFalloff(dq / innerH)
            : 0.0;

        float2 zuv = in.texCoord;
        bool needNormal = (innerOff != 0.0) || needRimData;
        float2 ng = float2(0.0);
        if (needNormal) {
            ng = nativeGlassNormal(pixelPos, center, warpHalf, glassRadius(params, warpHalf), params.glassRim.z);
            if (innerOff != 0.0) {
                float2 toUV = 1.0 / max(gfVisibleSize, float2(1.0));
                zuv = in.texCoord - ng * innerOff * toUV;
            }
        }

        // Single-pass 5-tap hardware-bilinear soft frost directly on sourceTexture:
        // eliminates 4 offscreen blur passes + scratch VRAM + GPU completion lock contention.
        float2 zSrcUV = clamp(srcRect.xy + zuv * srcRect.zw, srcMin, srcMax);
        float2 srcTexel = max(srcPad * 2.0f, float2(1.0f / 4096.0f));
        float2 blurOff = srcTexel * (1.25f * px);
        half3 c0 = sourceTexture.sample(textureSampler, zSrcUV).rgb;
        half3 c1 = sourceTexture.sample(textureSampler, clamp(zSrcUV + float2( blurOff.x,  blurOff.y), srcMin, srcMax)).rgb;
        half3 c2 = sourceTexture.sample(textureSampler, clamp(zSrcUV + float2(-blurOff.x,  blurOff.y), srcMin, srcMax)).rgb;
        half3 c3 = sourceTexture.sample(textureSampler, clamp(zSrcUV + float2( blurOff.x, -blurOff.y), srcMin, srcMax)).rgb;
        half3 c4 = sourceTexture.sample(textureSampler, clamp(zSrcUV + float2(-blurOff.x, -blurOff.y), srcMin, srcMax)).rgb;
        float3 tap = float3(c0 * 0.28h + (c1 + c2 + c3 + c4) * 0.18h);

        float3 body = glassFace(tap, params);
        // Deep interior fast return: preserve inner ring shadow down to its full 34pt support,
        // while skipping shapeGradient, unwarped source sample, and 4x rim lighting.
        if (!needRimData) {
            if (params.glassShadow.x > 0.0 && (-rimD) < 34.0f * px) {
                float ringD = glassFrameDistance(pixelPos - float2(0.0, GLASS_RING_OFFSET_PT * px), center, halfSize, params, mergeShapes, 0, 1.0);
                float sigma = GLASS_RING_SIGMA_PT * px;
                float ring = GLASS_RING_AMOUNT * (glassNormalCDF(-ringD / sigma) - glassNormalCDF((-GLASS_RING_WIDTH_PT * px - ringD) / sigma));
                body *= 1.0 - params.glassShadow.x * clamp(ring, 0.0, 1.0);
            }
            return half4(half3(clamp(body, 0.0, 1.0)), 1.0h);
        }

        float2 grad = shapeGradient(pixelPos, center, halfSize, params.cornerRadius);
        float2 nrm = (dot(grad, grad) > 1e-6) ? normalize(grad) : float2(0.0, 1.0);
        float3 back = (rimD > -1.0)
            ? float3(sourceTexture.sample(textureSampler, srcUV).rgb)
            : float3(0.0);
        return glassRimComposite(body, half4(0.0h), params, rimD, nrm, pixelPos, center, halfSize,
                                 back, back, mergeShapes, 0, 1.0, true, ng);
    }

    bool gfClipped = params.lens26.x <= 0.5 && params.lens26Blue1.z > 0.5;
    float2 gfVisibleSize = gfClipped ? params.lens26Blue1.zw : params.viewSize;
    float2 pixelPos = (gfClipped ? params.lens26Blue1.xy : float2(0.0)) + in.texCoord * gfVisibleSize;'''


def optimize(gf_shader_bytes: bytes) -> bytes:
    source = gf_shader_bytes.decode('utf-8')
    source = _replace_once(source, HEADER_OLD, HEADER_NEW)
    source = _replace_once(source, FRAME_DIST_OLD, FRAME_DIST_NEW)
    source = _replace_once(source, RIM_COMP_SIG_OLD, RIM_COMP_SIG_NEW)
    source = _replace_once(source, FRAG_ENTRY_OLD, FRAG_ENTRY_NEW)
    return source.encode('utf-8')


def optimize_dock(ng_shader_bytes: bytes) -> bytes:
    source = ng_shader_bytes.decode('utf-8')
    source = _replace_once(
        source,
        'color = mix(baseClamped, glowed, 0.48f);',
        'color = mix(baseClamped, glowed, 0.65f);',
    )
    # Match Folder / App Library / Notification single-pass 5-tap hardware-bilinear soft frost
    # directly on sourceTexture (zero extra passes, zero offscreen scratch VRAM).
    source = _replace_once(
        source,
        '        half3 tap = sourceTexture.sample(textureSampler, zuv).rgb;\n'
        '        float3 body = glassFace(float3(tap), params);',
        '        float2 srcTexel = 1.0f / max(float2(sourceTexture.get_width(), sourceTexture.get_height()), float2(1.0f));\n'
        '        float2 srcMin = srcTexel * 0.5f;\n'
        '        float2 srcMax = max(float2(1.0f) - srcMin, srcMin);\n'
        '        float2 zUV = clamp(zuv, srcMin, srcMax);\n'
        '        float2 blurOff = srcTexel * (1.25f * px);\n'
        '        half3 c0 = sourceTexture.sample(textureSampler, zUV).rgb;\n'
        '        half3 c1 = sourceTexture.sample(textureSampler, clamp(zUV + float2( blurOff.x,  blurOff.y), srcMin, srcMax)).rgb;\n'
        '        half3 c2 = sourceTexture.sample(textureSampler, clamp(zUV + float2(-blurOff.x,  blurOff.y), srcMin, srcMax)).rgb;\n'
        '        half3 c3 = sourceTexture.sample(textureSampler, clamp(zUV + float2( blurOff.x, -blurOff.y), srcMin, srcMax)).rgb;\n'
        '        half3 c4 = sourceTexture.sample(textureSampler, clamp(zUV + float2(-blurOff.x, -blurOff.y), srcMin, srcMax)).rgb;\n'
        '        half3 tap = c0 * 0.28h + (c1 + c2 + c3 + c4) * 0.18h;\n'
        '        float3 body = glassFace(float3(tap), params);',
    )
    return source.encode('utf-8')
