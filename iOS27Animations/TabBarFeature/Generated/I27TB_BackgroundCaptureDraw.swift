import Accelerate
import Metal
import UIKit

/// Captures with `layer.render(in:)` into a reused bitmap, copied into one of
/// three textures so a frame still on the GPU never sees the next one's pixels.
final class I27TBBackgroundCaptureDraw {

    private let device: MTLDevice
    private var context: CGContext?
    private var textures: [MTLTexture] = []
    private var textureIndex = 0
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private var blurScratch: [UInt8] = []

    init(device: MTLDevice) {
        self.device = device
    }

    deinit {
        invalidate()
    }

    func captureTexture(
        from sourceView: UIView,
        region: CGRect,
        scale: CGFloat = 1.0,
        excludedViews: [UIView] = [],
        opaqueBackdrop: Bool = false,
        limitCompensation: Bool = false,
        backdropBlurRadius: CGFloat = 0,
        backdropOverlay: ((CGContext, UIView) -> Void)? = nil
    ) -> (texture: MTLTexture, meanColor: I27TBCaptureColor)? {
        let hiddenStates = excludedViews.map { $0.isHidden }
        excludedViews.forEach { $0.isHidden = true }

        // Must follow the exclusion hiding above so excluded subtrees are skipped.
        let compensation = I27TBCaptureCompensation.begin(in: sourceView, region: limitCompensation ? region : nil)

        var restored = false
        func restoreVisibility() {
            guard !restored else { return }
            restored = true
            I27TBCaptureCompensation.end(compensation)
            for (view, wasHidden) in zip(excludedViews, hiddenStates) {
                view.isHidden = wasHidden
            }
        }
        defer { restoreVisibility() }

        let screenScale = sourceView.window?.screen.scale ?? UIScreen.main.scale
        let effectiveScale = screenScale * scale
        let width = Int(ceil(region.width * effectiveScale - 0.001))
        let height = Int(ceil(region.height * effectiveScale - 0.001))
        guard width > 0, height > 0 else { return nil }

        if context?.width != width || context?.height != height {
            context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            )
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
            descriptor.usage = .shaderRead
            descriptor.storageMode = .shared
            textures = (0..<3).compactMap { _ in device.makeTexture(descriptor: descriptor) }
        }
        guard let ctx = context, let data = ctx.data, textures.count == 3 else { return nil }

        ctx.saveGState()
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
        I27TBCaptureEdges.extend(
            data,
            width: width,
            height: height,
            bytesPerRow: ctx.bytesPerRow,
            region: region,
            visible: I27TBCaptureEdges.visibleBounds(of: sourceView),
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
        ctx.restoreGState()

        textureIndex = (textureIndex + 1) % 3
        let texture = textures[textureIndex]
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: data, bytesPerRow: ctx.bytesPerRow)
        return (texture, Self.meanColor(of: data, width: width, height: height, bytesPerRow: ctx.bytesPerRow))
    }

    /// Premultiplied average over a 16 x 16 grid of samples.
    private static func meanColor(of data: UnsafeMutableRawPointer, width: Int, height: Int, bytesPerRow: Int) -> I27TBCaptureColor {
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        var red = 0, green = 0, blue = 0, count = 0
        for row in 0..<16 {
            let y = min(height - 1, (row * 2 + 1) * height / 32)
            for column in 0..<16 {
                let x = min(width - 1, (column * 2 + 1) * width / 32)
                let offset = y * bytesPerRow + x * 4
                blue += Int(pixels[offset])
                green += Int(pixels[offset + 1])
                red += Int(pixels[offset + 2])
                count += 1
            }
        }
        let scale = CGFloat(count) * 255
        return I27TBCaptureColor(red: CGFloat(red) / scale, green: CGFloat(green) / scale, blue: CGFloat(blue) / scale)
    }

    /// Fast 3-pass box blur approximating a Gaussian of `sigmaPoints` in premultiplied BGRA8888.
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
}
