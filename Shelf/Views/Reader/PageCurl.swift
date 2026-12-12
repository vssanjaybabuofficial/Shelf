import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import PDFKit
import QuartzCore

/// A picture of what a PDFView currently shows, drawn straight from its pages.
struct PageSnapshot {
    let image: CGImage
    /// The visible pages, in image pixels (origin bottom-left).
    let pageRect: CGRect

    @MainActor
    static func capture(_ view: PDFView) -> PageSnapshot? {
        let size = view.bounds.size
        let pages = view.visiblePages
        guard size.width >= 1, size.height >= 1, !pages.isEmpty else { return nil }
        let scale = view.window?.backingScaleFactor ?? 2
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * scale),
            pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        // Set the point size before making the context so drawing fills the whole bitmap.
        rep.size = size
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }

        var union = CGRect.null
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            (view.backgroundColor).setFill()
            NSRect(origin: .zero, size: size).fill()
        }
        for page in pages {
            var rect = view.convert(page.bounds(for: view.displayBox), from: page)
            if view.isFlipped { rect.origin.y = size.height - rect.maxY }
            guard rect.width >= 1, rect.height >= 1 else { continue }

            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowBlurRadius = 6
            shadow.shadowOffset = NSSize(width: 0, height: -2)
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
            shadow.set()
            NSColor.white.setFill()
            rect.fill()
            NSGraphicsContext.restoreGraphicsState()

            let thumbnail = page.thumbnail(of: CGSize(width: rect.width * scale, height: rect.height * scale), for: view.displayBox)
            thumbnail.draw(in: rect)
            union = union.union(rect)
        }
        NSGraphicsContext.restoreGraphicsState()

        guard !union.isNull, let image = rep.cgImage else { return nil }
        let pixelRect = CGRect(x: union.minX * scale, y: union.minY * scale, width: union.width * scale, height: union.height * scale)
        return PageSnapshot(image: image, pageRect: pixelRect)
    }
}

/// Covers the PDFView during a turn and plays a page curl from the old page to the new one.
final class PageCurlOverlayView: NSView {
    private static let ciContext = CIContext(options: [.cacheIntermediates: false])
    /// Peels from the lower-right corner toward the spine, like a book page.
    static let curlAngle = Float.pi - 0.34

    private let filter = CIFilter.pageCurlWithShadowTransition()
    private let finalImage: CIImage
    private let fullExtent: CGRect
    private let pageExtent: CGRect
    private let forward: Bool
    private let duration: CFTimeInterval
    private var startTime: CFTimeInterval?
    private var link: CADisplayLink?
    private var completion: (() -> Void)?

    init(frame: NSRect, from old: PageSnapshot, to new: PageSnapshot, forward: Bool, duration: CFTimeInterval = 0.6) {
        let oldImage = CIImage(cgImage: old.image)
        let newImage = CIImage(cgImage: new.image)
        self.forward = forward
        self.duration = duration
        finalImage = newImage
        fullExtent = newImage.extent
        pageExtent = old.pageRect.union(new.pageRect)

        // Forward: the old page lifts away to reveal the new one.
        // Backward: the same curl played in reverse, so the previous page settles back down.
        let lifting = forward ? oldImage : newImage
        let liftingRect = forward ? old.pageRect : new.pageRect
        filter.inputImage = lifting
        filter.targetImage = forward ? newImage : oldImage
        filter.backsideImage = Self.backside(of: lifting, pageRect: liftingRect)
        filter.extent = pageExtent
        filter.angle = Self.curlAngle
        filter.radius = Float(max(pageExtent.width * 0.14, 40))
        filter.shadowSize = 0.5
        filter.shadowAmount = 0.7

        super.init(frame: frame)
        wantsLayer = true
        layer?.contentsGravity = .resize
        layer?.contents = old.image
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Paper-coloured back of the page with the print showing through faintly, mirrored.
    private static func backside(of image: CIImage, pageRect: CGRect) -> CIImage {
        let mirror = CGAffineTransform(translationX: 2 * pageRect.midX, y: 0).scaledBy(x: -1, y: 1)
        let showThrough = image.cropped(to: pageRect)
            .transformed(by: mirror)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
            .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.12)])
        let paper = CIImage(color: CIColor(red: 0.95, green: 0.94, blue: 0.91))
        return showThrough.composited(over: paper)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func run(completion: @escaping () -> Void) {
        self.completion = completion
        let link = displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        let now = link.timestamp
        if startTime == nil { startTime = now }
        let raw = min(1, (now - (startTime ?? now)) / duration)
        if let frame = renderFrame(progress: Self.ease(raw)) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.contents = frame
            CATransaction.commit()
        }
        if raw >= 1 { finish() }
    }

    /// Renders the turn at `progress` (0 = old page, 1 = new page).
    func renderFrame(progress: Double) -> CGImage? {
        filter.time = Float(forward ? progress : 1 - progress)
        guard let output = filter.outputImage else { return nil }
        let composed = output.cropped(to: pageExtent).composited(over: finalImage)
        return Self.ciContext.createCGImage(composed, from: fullExtent)
    }

    /// Ends the turn immediately (also used when another turn starts mid-animation).
    func finish() {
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
