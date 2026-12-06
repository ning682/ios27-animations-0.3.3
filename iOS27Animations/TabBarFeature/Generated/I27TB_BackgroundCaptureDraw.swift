import Accelerate
import Metal
import QuartzCore
import UIKit

/// Captures with `layer.render(in:)` into a reused bitmap, copied into one of
/// three textures so a frame still on the GPU never sees the next one's pixels.
final class I27TBBackgroundCaptureDraw {

    private final class I27TBCaptureResources {
        let width: Int
        let height: Int
        let byteCost: Int
        let context: CGContext
        let textures: [MTLTexture]
        var textureIndex = 0
        var lastUsed: UInt64

        init?(device: MTLDevice, width: Int, height: Int, colorSpace: CGColorSpace, lastUsed: UInt64) {
            let (pixels, pixelsOverflow) = width.multipliedReportingOverflow(by: height)
            let (byteCost, bytesOverflow) = pixels.multipliedReportingOverflow(by: 16)
            guard !pixelsOverflow, !bytesOverflow else { return nil }
            guard let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            ) else { return nil }
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
            descriptor.usage = .shaderRead
            descriptor.storageMode = .shared
            var textures: [MTLTexture] = []
            for _ in 0..<3 {
                guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
                textures.append(texture)
            }
            self.width = width
            self.height = height
            self.byteCost = byteCost
            self.context = context
            self.textures = textures
            self.lastUsed = lastUsed
        }
    }

    private let device: MTLDevice
    private var resources: [I27TBCaptureResources] = []
    private var resourceClock: UInt64 = 0
    private let maxCachedSizes = 3
    private let maxCachedBytes = 16 * 1024 * 1024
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
        var compensation: [I27TBCaptureCompensation.I27TBEntry] = []
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        UIView.performWithoutAnimation {
            excludedViews.forEach { $0.isHidden = true }
            // Must follow the exclusion hiding above so excluded subtrees are skipped.
            compensation = I27TBCaptureCompensation.begin(in: sourceView, region: limitCompensation ? region : nil)
        }
        CATransaction.commit()

        var restored = false
        func restoreVisibility() {
            guard !restored else { return }
            restored = true
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            UIView.performWithoutAnimation {
                I27TBCaptureCompensation.end(compensation)
                for (view, wasHidden) in zip(excludedViews, hiddenStates) {
                    view.isHidden = wasHidden
                }
            }
            CATransaction.commit()
        }
        defer { restoreVisibility() }

        let screenScale = sourceView.window?.screen.scale ?? UIScreen.main.scale
        let effectiveScale = screenScale * scale
        let width = Int(ceil(region.width * effectiveScale - 0.001))
        let height = Int(ceil(region.height * effectiveScale - 0.001))
        guard width > 0, height > 0 else { return nil }

        resourceClock &+= 1
        let capture: I27TBCaptureResources
        if let cached = resources.first(where: { $0.width == width && $0.height == height }) {
            cached.lastUsed = resourceClock
            capture = cached
        } else {
            guard let created = I27TBCaptureResources(device: device, width: width, height: height,
                                                 colorSpace: colorSpace, lastUsed: resourceClock) else { return nil }
            if created.byteCost <= maxCachedBytes {
                while !resources.isEmpty,
                      resources.count >= maxCachedSizes || resources.reduce(0, { $0 + $1.byteCost }) > maxCachedBytes - created.byteCost {
                    guard let oldest = resources.indices.min(by: { resources[$0].lastUsed < resources[$1].lastUsed }) else { break }
                    resources.remove(at: oldest)
                }
                resources.append(created)
            }
            capture = created
        }
        let ctx = capture.context
        guard let data = ctx.data else { return nil }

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

        capture.textureIndex = (capture.textureIndex + 1) % capture.textures.count
        let texture = capture.textures[capture.textureIndex]
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: data, bytesPerRow: ctx.bytesPerRow)
        return (texture, Self.meanColor(of: data, width: width, height: height, bytesPerRow: ctx.bytesPerRow))
    }

    /// Premultiplied average over a 16 x 16 grid of samples.
    static func meanColor(of data: UnsafeMutableRawPointer, width: Int, height: Int, bytesPerRow: Int) -> I27TBCaptureColor {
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
    /// Reuses a single backing buffer for both the ping-pong pixels and vImage's
    /// internal temporary workspace (zero heap allocations per drag frame).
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
        var probe = vImage_Buffer(
            data: data,
            height: vImagePixelCount(height),
            width: vImagePixelCount(width),
            rowBytes: bytesPerRow
        )
        let tempQuery = vImageBoxConvolve_ARGB8888(
            &primary, &probe, nil, 0, 0, kernel, kernel, nil,
            vImage_Flags(kvImageEdgeExtend) | vImage_Flags(kvImageGetTempBufferSize)
        )
        let tempBytes = tempQuery > 0 ? Int(tempQuery) : 0
        let alignedPixels = (byteCount + 15) & ~15
        let totalNeeded = alignedPixels + tempBytes
        if scratch.count < totalNeeded {
            scratch = [UInt8](repeating: 0, count: totalNeeded)
        }
        scratch.withUnsafeMutableBytes { raw in
            guard let scratchBase = raw.baseAddress else { return }
            let workBuffer: UnsafeMutableRawPointer? = tempBytes > 0 ? scratchBase.advanced(by: alignedPixels) : nil
            var temp = vImage_Buffer(
                data: scratchBase,
                height: vImagePixelCount(height),
                width: vImagePixelCount(width),
                rowBytes: bytesPerRow
            )
            guard vImageBoxConvolve_ARGB8888(&primary, &temp, workBuffer, 0, 0, kernel, kernel, nil, flags) == ok else { return }
            guard vImageBoxConvolve_ARGB8888(&temp, &primary, workBuffer, 0, 0, kernel, kernel, nil, flags) == ok else { return }
            guard vImageBoxConvolve_ARGB8888(&primary, &temp, workBuffer, 0, 0, kernel, kernel, nil, flags) == ok else { return }
            memcpy(data, scratchBase, byteCount)
        }
    }

    func invalidate() {
        resources.removeAll()
        resourceClock = 0
        blurScratch.removeAll(keepingCapacity: false)
    }
}
