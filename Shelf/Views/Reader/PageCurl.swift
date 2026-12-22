import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Metal
import PDFKit
import QuartzCore

/// A picture of what a PDFView currently shows, drawn straight from its pages.
struct PageSnapshot {
    let image: CGImage
    /// The visible pages, in image pixels (origin bottom-left).
    let pageRect: CGRect
    var theme = ReadingTheme.original

    private static let themeContext = CIContext()

    @MainActor
    static func capture(_ view: PDFView, theme: ReadingTheme = .original) -> PageSnapshot? {
        let size = view.bounds.size
        let pages = view.visiblePages
        guard size.width >= 1, size.height >= 1, !pages.isEmpty else { return nil }
        let scale = view.window?.backingScaleFactor ?? 2
        let width = Int(size.width * scale), height = Int(size.height * scale)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              )
        else { return nil }

        // Background, resolved for the view's light or dark appearance.
        var background = NSColor.windowBackgroundColor.cgColor
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            background = view.backgroundColor.usingColorSpace(.sRGB)?.cgColor ?? background
        }
        context.setFillColor(background)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.scaleBy(x: scale, y: scale)

        var union = CGRect.null
        var pageRects: [CGRect] = []
        for page in pages {
            var rect = view.convert(page.bounds(for: view.displayBox), from: page)
            if view.isFlipped { rect.origin.y = size.height - rect.maxY }
            guard rect.width >= 1, rect.height >= 1 else { continue }

            context.setFillColor(CGColor.white)
            context.fill(rect)
            // Draw the page directly: faster and sharper than going through a thumbnail.
            let box = page.bounds(for: view.displayBox)
            let sideways = page.rotation % 180 != 0
            let pageWidth = sideways ? box.height : box.width
            context.saveGState()
            context.translateBy(x: rect.minX, y: rect.minY)
            context.scaleBy(x: rect.width / pageWidth, y: rect.width / pageWidth)
            context.concatenate(page.transform(for: view.displayBox))
            page.draw(with: view.displayBox, to: context)
            context.restoreGState()
            union = union.union(rect)
            pageRects.append(rect.applying(CGAffineTransform(scaleX: scale, y: scale)))
        }

        guard !union.isNull, var image = context.makeImage() else { return nil }
        if theme != .original {
            // Only the pages change colour, as in the live view; the background is already themed.
            let plain = CIImage(cgImage: image)
            let themed = theme.apply(to: plain)
            let combined = pageRects.reduce(plain) { themed.cropped(to: $1).composited(over: $0) }
            image = themeContext.createCGImage(combined, from: plain.extent, format: .BGRA8, colorSpace: space) ?? image
        }
        let pixelRect = CGRect(x: union.minX * scale, y: union.minY * scale, width: union.width * scale, height: union.height * scale)
        return PageSnapshot(image: image, pageRect: pixelRect, theme: theme)
    }
}

/// Covers the PDFView during a turn and plays a page curl from the old page to the new one.
/// Frames are rendered on the GPU straight into a Metal layer, so the main thread stays free.
final class PageCurlOverlayView: NSView {
    private static let device = MTLCreateSystemDefaultDevice()
    private static let commandQueue = device?.makeCommandQueue()
    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let gpuContext = device.map {
        CIContext(mtlDevice: $0, options: [.cacheIntermediates: false, .workingColorSpace: colorSpace, .outputColorSpace: colorSpace])
    }
    private static let cpuContext = CIContext(options: [.cacheIntermediates: false, .workingColorSpace: colorSpace])
    /// Peels from the lower-right corner toward the spine, like a book page.
    static let curlAngle = Float.pi - 0.34
    /// After the curl, the last frame fades into the live page (which may still be drawing).
    static let settleDelay: TimeInterval = 0.06
    static let fadeDuration: TimeInterval = 0.16

    /// CPU filter (tests and fallback) reads the snapshots directly.
    private let cpuFilter = CIFilter.pageCurlWithShadowTransition()
    /// GPU filter reads copies of the snapshots uploaded to textures once, not every frame.
    private var gpuFilter: (CIFilter & CIPageCurlWithShadowTransition)?
    private var gpuFinalImage: CIImage?
    private let finalImage: CIImage
    private let fullExtent: CGRect
    private let pageExtent: CGRect
    /// The pixels the overlay covers: only the page area, where the curl happens.
    let region: CGRect
    private let forward: Bool
    private let duration: CFTimeInterval
    private var startTime: CFTimeInterval?
    private var link: CADisplayLink?
    private var completion: (() -> Void)?
    private var isFinished = false

    private var metalLayer: CAMetalLayer? { layer as? CAMetalLayer }

    init(frame: NSRect, from old: PageSnapshot, to new: PageSnapshot, forward: Bool, duration: CFTimeInterval = 0.6) {
        let oldImage = CIImage(cgImage: old.image)
        let newImage = CIImage(cgImage: new.image)
        self.forward = forward
        self.duration = duration
        finalImage = newImage
        fullExtent = newImage.extent
        pageExtent = old.pageRect.union(new.pageRect)
        region = pageExtent.integral.intersection(newImage.extent)

        // Forward: the old page lifts away to reveal the new one.
        // Backward: the same curl played in reverse, so the previous page settles back down.
        let liftingRect = forward ? old.pageRect : new.pageRect
        Self.configure(cpuFilter, old: oldImage, new: newImage, forward: forward, liftingRect: liftingRect, pageExtent: pageExtent, theme: new.theme)

        if let gpuOld = Self.uploaded(oldImage), let gpuNew = Self.uploaded(newImage) {
            let filter = CIFilter.pageCurlWithShadowTransition()
            Self.configure(filter, old: gpuOld, new: gpuNew, forward: forward, liftingRect: liftingRect, pageExtent: pageExtent, theme: new.theme)
            // The paper colour is infinite; crop to the window before uploading.
            let fullExtent = newImage.extent
            if let backside = filter.backsideImage.flatMap({ Self.uploaded($0.cropped(to: fullExtent)) }) {
                filter.backsideImage = backside
            }
            gpuFilter = filter
            gpuFinalImage = gpuNew
        }

        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        if let metalLayer {
            metalLayer.drawableSize = region.size
        } else {
            layer?.contentsGravity = .resize
            layer?.contents = renderFrame(progress: 0, cropToRegion: true)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func makeBackingLayer() -> CALayer {
        guard let device = Self.device else { return CALayer() }
        let layer = CAMetalLayer()
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = Self.colorSpace
        layer.framebufferOnly = false
        layer.isOpaque = true
        layer.contentsGravity = .resize
        // Show each frame in the same Core Animation update as the page change,
        // so the live page never flashes before the curl appears.
        layer.presentsWithTransaction = true
        return layer
    }

    private static func configure(
        _ filter: CIFilter & CIPageCurlWithShadowTransition,
        old: CIImage, new: CIImage, forward: Bool, liftingRect: CGRect, pageExtent: CGRect, theme: ReadingTheme
    ) {
        let lifting = forward ? old : new
        filter.inputImage = lifting
        filter.targetImage = forward ? new : old
        filter.backsideImage = backside(of: lifting, pageRect: liftingRect, theme: theme)
        filter.extent = pageExtent
        filter.angle = curlAngle
        filter.radius = Float(max(pageExtent.width * 0.14, 40))
        filter.shadowSize = 0.5
        filter.shadowAmount = 0.7
    }

    /// Renders an image into a GPU texture once and returns an image backed by it,
    /// so frames don't re-upload full-window bitmaps.
    private static func uploaded(_ image: CIImage) -> CIImage? {
        guard let device, let queue = commandQueue, let context = gpuContext else { return nil }
        guard !image.extent.isInfinite, !image.extent.isNull else { return nil }
        let extent = image.extent.integral
        guard extent.width >= 1, extent.height >= 1, extent.width <= 16_384, extent.height <= 16_384 else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: Int(extent.width), height: Int(extent.height), mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead, .shaderWrite]
        descriptor.storageMode = .private
        guard let texture = device.makeTexture(descriptor: descriptor), let buffer = queue.makeCommandBuffer() else { return nil }
        let destination = CIRenderDestination(mtlTexture: texture, commandBuffer: buffer)
        destination.colorSpace = colorSpace
        let source = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        guard (try? context.startTask(toRender: source, to: destination)) != nil else { return nil }
        buffer.commit()
        guard let result = CIImage(mtlTexture: texture, options: [.colorSpace: colorSpace]) else { return nil }
        return result.transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
    }

    /// Paper-coloured back of the page with the print showing through faintly, mirrored.
    private static func backside(of image: CIImage, pageRect: CGRect, theme: ReadingTheme) -> CIImage {
        let mirror = CGAffineTransform(translationX: 2 * pageRect.midX, y: 0).scaledBy(x: -1, y: 1)
        let showThrough = image.cropped(to: pageRect)
            .transformed(by: mirror)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
            .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.12)])
        let paper = CIImage(color: theme.paperBackColor)
        return showThrough.composited(over: paper)
    }

    /// Compiles the curl's GPU kernels ahead of time so the first turn doesn't stall.
    static func prewarm() {
        guard let device, let queue = commandQueue, let context = gpuContext else { return }
        let size = 64
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: size, height: size, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderWrite, .shaderRead]
        guard let texture = device.makeTexture(descriptor: descriptor), let buffer = queue.makeCommandBuffer() else { return }
        let image = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: size, height: size))
        let warm = CIFilter.pageCurlWithShadowTransition()
        warm.inputImage = image
        warm.targetImage = image
        warm.backsideImage = image
        warm.extent = image.extent
        warm.time = 0.5
        warm.angle = curlAngle
        guard let output = warm.outputImage?.cropped(to: image.extent) else { return }
        let destination = CIRenderDestination(mtlTexture: texture, commandBuffer: buffer)
        _ = try? context.startTask(toRender: output, to: destination)
        buffer.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Where to place the overlay in its PDFView so it sits exactly over the page area.
    func frame(inViewBounds bounds: CGRect, flipped: Bool) -> CGRect {
        let scale = fullExtent.width / max(bounds.width, 1)
        var rect = CGRect(x: region.minX / scale, y: region.minY / scale, width: region.width / scale, height: region.height / scale)
        if flipped { rect.origin.y = bounds.height - rect.maxY }
        return rect
    }

    /// The frame image limited to `region`, moved to the origin.
    private func regionImage(progress: Double, gpu: Bool) -> CIImage {
        composedImage(progress: progress, gpu: gpu)
            .cropped(to: region)
            .transformed(by: CGAffineTransform(translationX: -region.minX, y: -region.minY))
    }

    func run(completion: @escaping () -> Void) {
        self.completion = completion
        metalLayer?.contentsScale = window?.backingScaleFactor ?? 2
        present(progress: 0)
        let link = displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        let now = link.targetTimestamp
        if startTime == nil { startTime = link.timestamp }
        let raw = min(1, (now - (startTime ?? now)) / duration)
        present(progress: Self.ease(raw))
        if raw >= 1 { settle() }
    }

    /// The image for `progress` (0 = old page, 1 = new page).
    private func composedImage(progress: Double, gpu: Bool) -> CIImage {
        let filter: CIFilter & CIPageCurlWithShadowTransition = (gpu ? gpuFilter : nil) ?? cpuFilter
        let background = (gpu ? gpuFinalImage : nil) ?? finalImage
        filter.time = Float(forward ? progress : 1 - progress)
        guard let output = filter.outputImage else { return background }
        return output.cropped(to: pageExtent).composited(over: background)
    }

    private func present(progress: Double) {
        let image = regionImage(progress: progress, gpu: true)
        guard let metalLayer, let queue = Self.commandQueue, let context = Self.gpuContext,
              let drawable = metalLayer.nextDrawable(), let buffer = queue.makeCommandBuffer()
        else {
            if let frame = renderFrame(progress: progress, cropToRegion: true) {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer?.contents = frame
                CATransaction.commit()
            }
            return
        }
        let destination = CIRenderDestination(mtlTexture: drawable.texture, commandBuffer: buffer)
        destination.isFlipped = true
        destination.colorSpace = Self.colorSpace
        _ = try? context.startTask(toRender: image, to: destination)
        buffer.commit()
        buffer.waitUntilScheduled()
        drawable.present()
    }

    /// Renders the turn at `progress` on the CPU. Used for tests and when Metal is unavailable.
    func renderFrame(progress: Double, cropToRegion: Bool = false) -> CGImage? {
        Self.cpuContext.createCGImage(composedImage(progress: progress, gpu: false), from: cropToRegion ? region : fullExtent)
    }

    /// Encodes the region of one frame into a Metal texture, exactly as on screen (exposed for tests).
    func encodeFrame(progress: Double, into texture: MTLTexture) -> Bool {
        guard let queue = Self.commandQueue, let context = Self.gpuContext, let buffer = queue.makeCommandBuffer() else { return false }
        let destination = CIRenderDestination(mtlTexture: texture, commandBuffer: buffer)
        destination.isFlipped = true
        destination.colorSpace = Self.colorSpace
        guard (try? context.startTask(toRender: regionImage(progress: progress, gpu: true), to: destination)) != nil else { return false }
        buffer.commit()
        buffer.waitUntilCompleted()
        return true
    }

    /// The curl has ended: hold the last frame a moment, then fade into the live page.
    private func settle() {
        link?.invalidate()
        link = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settleDelay) { [weak self] in
            guard let self, !self.isFinished else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Self.fadeDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                self.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                MainActor.assumeIsolated { self?.finish() }
            }
        }
    }

    /// Ends the turn immediately (also used when another turn starts mid-animation).
    func finish() {
        guard !isFinished else { return }
        isFinished = true
        link?.invalidate()
        link = nil
        removeFromSuperview()
        completion?()
        completion = nil
    }

    private static func ease(_ t: Double) -> Double {
        t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
    }
}
