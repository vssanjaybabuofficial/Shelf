import AppKit
import PDFKit

/// Renders and normalises cover images. Pure functions, safe off the main thread.
enum CoverService {
    static let coverHeight: CGFloat = 600
    static let customCoverMaxHeight: CGFloat = 900

    /// Renders the first page of a PDF as PNG data.
    static func renderFirstPagePNG(pdfURL: URL, height: CGFloat = coverHeight) throws -> Data {
        guard let page = PDFDocument(url: pdfURL)?.page(at: 0) else {
            throw ShelfError.unreadablePDF(pdfURL.lastPathComponent)
        }
        return try renderPNG(page: page, height: height)
    }

    static func renderPNG(page: PDFPage, height: CGFloat = coverHeight) throws -> Data {
        let bounds = page.bounds(for: .cropBox)
        let isSideways = page.rotation % 180 != 0
        let width = isSideways ? bounds.height : bounds.width
        let pageHeight = isSideways ? bounds.width : bounds.height
        guard width > 0, pageHeight > 0 else { throw ShelfError.renderFailed }
        let size = CGSize(width: (height * width / pageHeight).rounded(), height: height)
        let image = page.thumbnail(of: size, for: .cropBox)
        return try pngData(from: image, pixelSize: size)
    }

    /// Converts any image the user supplies into a PNG no taller than `maxHeight`.
    static func normalizedCoverPNG(fromImageData data: Data, maxHeight: CGFloat = customCoverMaxHeight) throws -> Data {
        guard let image = NSImage(data: data) else { throw ShelfError.unreadableImage }
        var source = image.size
        if let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            source = CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        }
        guard source.width > 0, source.height > 0 else { throw ShelfError.unreadableImage }
        let scale = min(1, maxHeight / source.height)
        let target = CGSize(width: (source.width * scale).rounded(), height: (source.height * scale).rounded())
        return try pngData(from: image, pixelSize: target)
    }

    static func pngData(from image: NSImage, pixelSize: CGSize) throws -> Data {
        guard pixelSize.width >= 1, pixelSize.height >= 1,
              let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(pixelSize.width),
                pixelsHigh: Int(pixelSize.height),
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
              ),
              let context = NSGraphicsContext(bitmapImageRep: rep)
        else { throw ShelfError.renderFailed }

        rep.size = pixelSize
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let rect = NSRect(origin: .zero, size: pixelSize)
        NSColor.white.setFill()
        rect.fill()
        image.draw(in: rect)
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()

        guard let data = rep.representation(using: .png, properties: [:]) else { throw ShelfError.renderFailed }
        return data
    }
}
