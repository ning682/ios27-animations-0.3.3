#!/usr/bin/env python3
"""Deterministic post-stage patch for hosted TabBar drag-lens backdrop capture.

Keeps immutable Upstream/ (including original TheseusShaders.metal) untouched.
Fixes the long-press lens seeing sharp page text/icons through ngHostedPlatter
(and dark-mode lightVeil leak) without pure-color fallback outside the bar:
  1. Exclude the TabBar itself during the lens's local page capture, extend
     visible edges, then run a fast 3-pass vImageBoxConvolve_ARGB8888 blur
     (16pt Gaussian approximation) on the tiny 0.5x capture buffer.
  2. Composite the crisp hosted TabBar platter (light/dark matched, 94% opaque
     over the blurred page so zero page text/icons leak while colorful cards
     stay natural) + sharp bar rim (shade & plusLighter glow) + fading pill
     onto the blurred backdrop before handing it to the unmodified Metal shader.
"""


def replace_once(text, old, new, label):
    count = text.count(old)
    if count != 1:
        raise ValueError(f'lens_backdrop_patch anchor {label!r} matched {count} times (expected 1)')
    return text.replace(old, new, 1)


def patch_background_capture_draw(s):
    s = replace_once(
        s,
        'import Metal\nimport UIKit\n',
        'import Accelerate\nimport Metal\nimport UIKit\n',
        'BackgroundCaptureDraw imports',
    )
    s = replace_once(
        s,
        '    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()\n',
        '    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()\n'
        '    private var blurScratch: [UInt8] = []\n',
        'BackgroundCaptureDraw blurScratch',
    )
    s = replace_once(
        s,
        '''    func captureTexture(
        from sourceView: UIView,
        region: CGRect,
        scale: CGFloat = 1.0,
        excludedViews: [UIView] = [],
        opaqueBackdrop: Bool = false,
        limitCompensation: Bool = false
    ) -> (texture: MTLTexture, meanColor: CaptureColor)? {
        let hiddenStates = excludedViews.map { $0.isHidden }
        excludedViews.forEach { $0.isHidden = true }

        // Must follow the exclusion hiding above so excluded subtrees are skipped.
        let compensation = CaptureCompensation.begin(in: sourceView, region: limitCompensation ? region : nil)

        defer {
            CaptureCompensation.end(compensation)
            for (view, wasHidden) in zip(excludedViews, hiddenStates) {
                view.isHidden = wasHidden
            }
        }''',
        '''    func captureTexture(
        from sourceView: UIView,
        region: CGRect,
        scale: CGFloat = 1.0,
        excludedViews: [UIView] = [],
        opaqueBackdrop: Bool = false,
        limitCompensation: Bool = false,
        backdropBlurRadius: CGFloat = 0,
        backdropOverlay: ((CGContext, UIView) -> Void)? = nil
    ) -> (texture: MTLTexture, meanColor: CaptureColor)? {
        let hiddenStates = excludedViews.map { $0.isHidden }
        excludedViews.forEach { $0.isHidden = true }

        // Must follow the exclusion hiding above so excluded subtrees are skipped.
        let compensation = CaptureCompensation.begin(in: sourceView, region: limitCompensation ? region : nil)

        var restored = false
        func restoreVisibility() {
            guard !restored else { return }
            restored = true
            CaptureCompensation.end(compensation)
            for (view, wasHidden) in zip(excludedViews, hiddenStates) {
                view.isHidden = wasHidden
            }
        }
        defer { restoreVisibility() }''',
        'BackgroundCaptureDraw signature and restore',
    )
    s = replace_once(
        s,
        '''        ctx.saveGState()
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        if opaqueBackdrop {
            ctx.setFillColor(UIColor.systemBackground.resolvedColor(with: sourceView.traitCollection).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: effectiveScale, y: -effectiveScale)
        ctx.translateBy(x: -region.origin.x, y: -region.origin.y)

        // layer.render(in:), not drawHierarchy: drawHierarchy snapshots the screen,
        // including this glass's own last frame, and feeds the glass back into itself.
        UIGraphicsPushContext(ctx)
        sourceView.layer.render(in: ctx)
        UIGraphicsPopContext()
        ctx.restoreGState()
        CaptureEdges.extend(
            data,
            width: width,
            height: height,
            bytesPerRow: ctx.bytesPerRow,
            region: region,
            visible: CaptureEdges.visibleBounds(of: sourceView),
            scale: effectiveScale
        )''',
        '''        ctx.saveGState()
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        if opaqueBackdrop || backdropBlurRadius > 0 {
            let winBg = sourceView.window?.backgroundColor?.resolvedColor(with: sourceView.traitCollection)
            let floorColor = (winBg != nil && winBg!.cgColor.alpha >= 0.99)
                ? winBg!
                : UIColor.systemBackground.resolvedColor(with: sourceView.traitCollection)
            ctx.setFillColor(floorColor.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: effectiveScale, y: -effectiveScale)
        ctx.translateBy(x: -region.origin.x, y: -region.origin.y)

        // layer.render(in:), not drawHierarchy: drawHierarchy snapshots the screen,
        // including this glass's own last frame, and feeds the glass back into itself.
        UIGraphicsPushContext(ctx)
        sourceView.layer.render(in: ctx)
        UIGraphicsPopContext()
        restoreVisibility()
        CaptureEdges.extend(
            data,
            width: width,
            height: height,
            bytesPerRow: ctx.bytesPerRow,
            region: region,
            visible: CaptureEdges.visibleBounds(of: sourceView),
            scale: effectiveScale
        )
        if backdropBlurRadius > 0 {
            Self.blurPremultipliedBGRA(
                data,
                width: width,
                height: height,
                bytesPerRow: ctx.bytesPerRow,
                sigmaPoints: backdropBlurRadius,
                effectiveScale: effectiveScale,
                scratch: &blurScratch
            )
        }
        if let backdropOverlay {
            UIGraphicsPushContext(ctx)
            backdropOverlay(ctx, sourceView)
            UIGraphicsPopContext()
        }
        ctx.restoreGState()''',
        'BackgroundCaptureDraw two-step capture',
    )
    s = replace_once(
        s,
        '''    func invalidate() {
        context = nil
        textures = []
    }
}''',
        '''    /// Fast 3-pass box blur approximating a Gaussian of `sigmaPoints` in premultiplied BGRA8888.
    static func blurPremultipliedBGRA(
        _ data: UnsafeMutableRawPointer,
        width: Int,
        height: Int,
        bytesPerRow: Int,
        sigmaPoints: CGFloat,
        effectiveScale: CGFloat,
        scratch: inout [UInt8]
    ) {
        guard sigmaPoints > 0.1, effectiveScale > 0, width >= 3, height >= 3, bytesPerRow >= width * 4 else { return }
        let byteCount = bytesPerRow * height
        if scratch.count < byteCount {
            scratch = [UInt8](repeating: 0, count: byteCount)
        }
        let sigmaPx = sigmaPoints * effectiveScale
        var k = Int(floor(sigmaPx * 3.0 * sqrt(2.0 * CGFloat.pi) / 4.0 + 0.5))
        if k < 3 { k = 3 }
        if k > 65 { k = 65 }
        if (k & 1) == 0 { k += 1 }
        let kernel = UInt32(k)
        let flags = vImage_Flags(kvImageEdgeExtend)
        let ok = vImage_Error(kvImageNoError)
        var primary = vImage_Buffer(
            data: data,
            height: vImagePixelCount(height),
            width: vImagePixelCount(width),
            rowBytes: bytesPerRow
        )
        scratch.withUnsafeMutableBytes { raw in
            guard let scratchBase = raw.baseAddress else { return }
            var temp = vImage_Buffer(
                data: scratchBase,
                height: vImagePixelCount(height),
                width: vImagePixelCount(width),
                rowBytes: bytesPerRow
            )
            guard vImageBoxConvolve_ARGB8888(&primary, &temp, nil, 0, 0, kernel, kernel, nil, flags) == ok else { return }
            guard vImageBoxConvolve_ARGB8888(&temp, &primary, nil, 0, 0, kernel, kernel, nil, flags) == ok else { return }
            guard vImageBoxConvolve_ARGB8888(&primary, &temp, nil, 0, 0, kernel, kernel, nil, flags) == ok else { return }
            memcpy(data, scratchBase, byteCount)
        }
    }

    func invalidate() {
        context = nil
        textures = []
        blurScratch.removeAll(keepingCapacity: false)
    }
}''',
        'BackgroundCaptureDraw blur helper and invalidate',
    )
    return s


def patch_view_layer_capture(s):
    s = replace_once(
        s,
        '    private let surfacePool = SurfacePool()\n',
        '    private let surfacePool = SurfacePool()\n    private var blurScratch: [UInt8] = []\n',
        'ViewLayerCapture blurScratch',
    )
    s = replace_once(
        s,
        '''    func captureTexture(
        from sourceView: UIView,
        region: CGRect,
        scale: CGFloat = 1.0,
        excludedViews: [UIView] = [],
        opaqueBackdrop: Bool = false,
        limitCompensation: Bool = false
    ) -> CaptureResult? {
        let previousVisibility = excludedViews.map { $0.isHidden }
        excludedViews.forEach { $0.isHidden = true }

        // Must follow the exclusion hiding above so excluded subtrees are skipped.
        let compensation = CaptureCompensation.begin(in: sourceView, region: limitCompensation ? region : nil)

        defer {
            CaptureCompensation.end(compensation)
            for (view, wasHidden) in zip(excludedViews, previousVisibility) {
                view.isHidden = wasHidden
            }
        }''',
        '''    func captureTexture(
        from sourceView: UIView,
        region: CGRect,
        scale: CGFloat = 1.0,
        excludedViews: [UIView] = [],
        opaqueBackdrop: Bool = false,
        limitCompensation: Bool = false,
        backdropBlurRadius: CGFloat = 0,
        backdropOverlay: ((CGContext, UIView) -> Void)? = nil
    ) -> CaptureResult? {
        let previousVisibility = excludedViews.map { $0.isHidden }
        excludedViews.forEach { $0.isHidden = true }

        // Must follow the exclusion hiding above so excluded subtrees are skipped.
        let compensation = CaptureCompensation.begin(in: sourceView, region: limitCompensation ? region : nil)

        var restored = false
        func restoreVisibility() {
            guard !restored else { return }
            restored = true
            CaptureCompensation.end(compensation)
            for (view, wasHidden) in zip(excludedViews, previousVisibility) {
                view.isHidden = wasHidden
            }
        }
        defer { restoreVisibility() }''',
        'ViewLayerCapture signature and restore',
    )
    s = replace_once(
        s,
        '''        ctx.clear(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        if opaqueBackdrop {
            ctx.setFillColor(UIColor.systemBackground.resolvedColor(with: sourceView.traitCollection).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        }
        ctx.translateBy(x: 0, y: CGFloat(pixelHeight))
        ctx.scaleBy(x: renderScale, y: -renderScale)
        ctx.translateBy(x: -region.origin.x, y: -region.origin.y)

        sourceView.layer.render(in: ctx)
        CaptureEdges.extend(
            baseAddress,
            width: pixelWidth,
            height: pixelHeight,
            bytesPerRow: bytesPerRow,
            region: region,
            visible: CaptureEdges.visibleBounds(of: sourceView),
            scale: renderScale
        )''',
        '''        ctx.saveGState()
        ctx.clear(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        if opaqueBackdrop || backdropBlurRadius > 0 {
            let winBg = sourceView.window?.backgroundColor?.resolvedColor(with: sourceView.traitCollection)
            let floorColor = (winBg != nil && winBg!.cgColor.alpha >= 0.99)
                ? winBg!
                : UIColor.systemBackground.resolvedColor(with: sourceView.traitCollection)
            ctx.setFillColor(floorColor.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        }
        ctx.translateBy(x: 0, y: CGFloat(pixelHeight))
        ctx.scaleBy(x: renderScale, y: -renderScale)
        ctx.translateBy(x: -region.origin.x, y: -region.origin.y)

        UIGraphicsPushContext(ctx)
        sourceView.layer.render(in: ctx)
        UIGraphicsPopContext()
        restoreVisibility()
        CaptureEdges.extend(
            baseAddress,
            width: pixelWidth,
            height: pixelHeight,
            bytesPerRow: bytesPerRow,
            region: region,
            visible: CaptureEdges.visibleBounds(of: sourceView),
            scale: renderScale
        )
        if backdropBlurRadius > 0 {
            BackgroundCaptureDraw.blurPremultipliedBGRA(
                baseAddress,
                width: pixelWidth,
                height: pixelHeight,
                bytesPerRow: bytesPerRow,
                sigmaPoints: backdropBlurRadius,
                effectiveScale: renderScale,
                scratch: &blurScratch
            )
        }
        if let backdropOverlay {
            UIGraphicsPushContext(ctx)
            backdropOverlay(ctx, sourceView)
            UIGraphicsPopContext()
        }
        ctx.restoreGState()''',
        'ViewLayerCapture two-step capture',
    )
    s = replace_once(
        s,
        '''    func invalidate() {
        surfacePool.clearCache()
    }
}''',
        '''    func invalidate() {
        surfacePool.clearCache()
        blurScratch.removeAll(keepingCapacity: false)
    }
}''',
        'ViewLayerCapture invalidate',
    )
    return s


def patch_theseus_renderer(s):
    s = replace_once(
        s,
        '    var ngBackdropHeld = false\n',
        '    var ngBackdropHeld = false\n'
        '    var ngBackdropBlurRadius: CGFloat = 0\n'
        '    var ngBackdropOverlay: ((CGContext, UIView) -> Void)?\n',
        'TheseusRenderer properties',
    )
    s = replace_once(
        s,
        '''                    opaqueBackdrop: (hostView as? TheseusView)?.ngOpaqueBackdrop == true,
                    limitCompensation: ngNonblockingRendering
                  ) else {
                return false
            }
            sourceTexture = captureResult.texture''',
        '''                    opaqueBackdrop: (hostView as? TheseusView)?.ngOpaqueBackdrop == true,
                    limitCompensation: ngNonblockingRendering,
                    backdropBlurRadius: ngBackdropBlurRadius,
                    backdropOverlay: ngBackdropOverlay
                  ) else {
                return false
            }
            sourceTexture = captureResult.texture''',
        'TheseusRenderer surfaceBased call',
    )
    s = replace_once(
        s,
        '''                    opaqueBackdrop: (hostView as? TheseusView)?.ngOpaqueBackdrop == true,
                    limitCompensation: ngNonblockingRendering
                  ) else {
                return false
            }
            sourceTexture = capture.texture''',
        '''                    opaqueBackdrop: (hostView as? TheseusView)?.ngOpaqueBackdrop == true,
                    limitCompensation: ngNonblockingRendering,
                    backdropBlurRadius: ngBackdropBlurRadius,
                    backdropOverlay: ngBackdropOverlay
                  ) else {
                return false
            }
            sourceTexture = capture.texture''',
        'TheseusRenderer layerRendering call',
    )
    return s


def patch_theseus_view(s):
    s = replace_once(
        s,
        '    var ngCaptureScale: CGFloat = 1 { didSet { renderer?.ngCaptureScale = ngCaptureScale } }\n',
        '    var ngCaptureScale: CGFloat = 1 { didSet { renderer?.ngCaptureScale = ngCaptureScale } }\n'
        '    var ngBackdropBlurRadius: CGFloat = 0 { didSet { renderer?.ngBackdropBlurRadius = ngBackdropBlurRadius } }\n'
        '    var ngBackdropOverlay: ((CGContext, UIView) -> Void)? { didSet { renderer?.ngBackdropOverlay = ngBackdropOverlay } }\n',
        'TheseusView properties',
    )
    s = replace_once(
        s,
        '        renderer?.ngCaptureScale = ngCaptureScale\n',
        '        renderer?.ngCaptureScale = ngCaptureScale\n'
        '        renderer?.ngBackdropBlurRadius = ngBackdropBlurRadius\n'
        '        renderer?.ngBackdropOverlay = ngBackdropOverlay\n',
        'TheseusView setupRenderer',
    )
    return s


def patch_theseus_tabbar(s):
    s = replace_once(
        s,
        '        if let bar = ngExcludedBar { theseusView?.setCaptureExcludedViews([bar]) }\n',
        '        if ngUseHostPosition { theseusView?.setCaptureExcludedViews(exclusions) }\n'
        '        else if let bar = ngExcludedBar { theseusView?.setCaptureExcludedViews([bar]) }\n',
        'TheseusTabBar layoutSubviews exclusions',
    )
    s = replace_once(
        s,
        '''        glassView.ngCaptureScale = ngUseHostPosition ? 0.5 : 1
        if let bar = ngExcludedBar { glassView.setCaptureExcludedViews([bar]) }''',
        '''        glassView.ngCaptureScale = ngUseHostPosition ? 0.5 : 1
        if ngUseHostPosition {
            glassView.ngBackdropBlurRadius = 16.0
            glassView.ngBackdropOverlay = { [weak self] context, sourceView in
                self?.ngDrawHostedLensBackdrop(in: context, from: sourceView)
            }
            glassView.setCaptureExcludedViews([self, ngExcludedBar].compactMap { $0 })
        } else if let bar = ngExcludedBar {
            glassView.setCaptureExcludedViews([bar])
        }''',
        'TheseusTabBar setupTheseus',
    )
    s = replace_once(
        s,
        '''    private func drawLensItems(in context: CGContext, from sourceView: UIView) {
        guard itemsHiddenForCapture else { return }
        Self.render(itemViews.map(\\.captureTwinView), in: context, to: sourceView, within: context.boundingBoxOfClipPath)
    }''',
        '''    private func drawLensItems(in context: CGContext, from sourceView: UIView) {
        guard itemsHiddenForCapture else { return }
        Self.render(itemViews.map(\\.captureTwinView), in: context, to: sourceView, within: context.boundingBoxOfClipPath)
    }

    /// Step 2 of hosted lens capture: draws the crisp opaque-matched bar platter,
    /// sharp rim shade/glow, shadow and fading selection pill onto the blurred page.
    private func ngDrawHostedLensBackdrop(in context: CGContext, from sourceView: UIView) {
        guard ngUseHostPosition, !backgroundView.isHidden, backgroundView.alpha > 0.01 else { return }
        let clipRect = context.boundingBoxOfClipPath

        if !barShadowLayer.isHidden,
           let rawShadow = barShadowLayer.contents,
           CFGetTypeID(rawShadow as CFTypeRef) == CGImage.typeID {
            let shadowImage = rawShadow as! CGImage
            let contentToSource = Self.affineTransform(from: contentView, to: sourceView)
            let shadowFrame = barShadowLayer.frame
            if !shadowFrame.isEmpty, shadowFrame.applying(contentToSource).intersects(clipRect) {
                context.saveGState()
                context.concatenate(contentToSource)
                if barShadowLayer.opacity < 1 { context.setAlpha(CGFloat(barShadowLayer.opacity)) }
                context.translateBy(x: shadowFrame.minX, y: shadowFrame.maxY)
                context.scaleBy(x: 1, y: -1)
                context.draw(shadowImage, in: CGRect(origin: .zero, size: shadowFrame.size))
                context.restoreGState()
            }
        }

        let platterFrame = ngHostedPlatter.frame
        guard !platterFrame.isEmpty else { return }
        let bgToSource = Self.affineTransform(from: backgroundView, to: sourceView)
        let dark = systemIsDark
        let reduce = UIAccessibility.isReduceTransparencyEnabled
        let platterColor = UIColor(white: dark ? 0.16 : 0.98, alpha: reduce ? 1.0 : 0.94)
        let radius = max(0, min(ngHostedPlatter.layer.cornerRadius, min(platterFrame.width, platterFrame.height) * 0.5))

        context.saveGState()
        context.concatenate(bgToSource)
        if backgroundView.alpha < 1 { context.setAlpha(backgroundView.alpha) }
        let platterPath = CGPath(roundedRect: platterFrame, cornerWidth: radius, cornerHeight: radius, transform: nil)
        context.addPath(platterPath)
        context.setFillColor(platterColor.cgColor)
        context.fillPath()

        if !barEdgeShadeLayer.isHidden,
           let rawShade = barEdgeShadeLayer.contents,
           CFGetTypeID(rawShade as CFTypeRef) == CGImage.typeID {
            let shadeImage = rawShade as! CGImage
            let shadeFrame = barEdgeShadeLayer.frame
            if !shadeFrame.isEmpty {
                context.saveGState()
                context.translateBy(x: shadeFrame.minX, y: shadeFrame.maxY)
                context.scaleBy(x: 1, y: -1)
                context.draw(shadeImage, in: CGRect(origin: .zero, size: shadeFrame.size))
                context.restoreGState()
            }
        }

        if !barEdgeGlowLayer.isHidden,
           let rawGlow = barEdgeGlowLayer.contents,
           CFGetTypeID(rawGlow as CFTypeRef) == CGImage.typeID {
            let glowImage = rawGlow as! CGImage
            let glowFrame = barEdgeGlowLayer.frame
            if !glowFrame.isEmpty {
                context.saveGState()
                context.setBlendMode(.plusLighter)
                context.translateBy(x: glowFrame.minX, y: glowFrame.maxY)
                context.scaleBy(x: 1, y: -1)
                context.draw(glowImage, in: CGRect(origin: .zero, size: glowFrame.size))
                context.restoreGState()
            }
        }
        context.restoreGState()

        if !selectionView.isHidden, selectionView.alpha > 0.005 {
            let selToSource = Self.affineTransform(from: selectionView, to: sourceView)
            if !selectionView.bounds.isEmpty, selectionView.bounds.applying(selToSource).intersects(clipRect) {
                context.saveGState()
                context.concatenate(selToSource)
                selectionView.layer.render(in: context)
                context.restoreGState()
            }
        }
    }''',
        'TheseusTabBar ngDrawHostedLensBackdrop',
    )
    return s


def apply_lens_backdrop_patch(staged):
    patched = dict(staged)
    patched['BackgroundCaptureDraw.swift'] = patch_background_capture_draw(patched['BackgroundCaptureDraw.swift'])
    patched['ViewLayerCapture.swift'] = patch_view_layer_capture(patched['ViewLayerCapture.swift'])
    patched['TheseusRenderer.swift'] = patch_theseus_renderer(patched['TheseusRenderer.swift'])
    patched['TheseusView.swift'] = patch_theseus_view(patched['TheseusView.swift'])
    patched['TheseusTabBar.swift'] = patch_theseus_tabbar(patched['TheseusTabBar.swift'])
    return patched
