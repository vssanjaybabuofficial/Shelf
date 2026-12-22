import AppKit
import Metal
import PDFKit
import QuartzCore
import SwiftData
import SwiftUI
import Testing
@testable import Shelf

@MainActor
struct ReadingThemeTests {
    let window: NSWindow
    let pdfView: ShelfPDFView
    private static let size = CGSize(width: 600, height: 760)

    init() throws {
        let url = try Fixtures.makePDF(pages: ["Page one", "Page two", "Page three"], in: try Fixtures.tempDirectory())
        window = NSWindow(contentRect: CGRect(origin: .zero, size: Self.size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        pdfView = ShelfPDFView(frame: CGRect(origin: .zero, size: Self.size))
        pdfView.pageShadowsEnabled = false
        window.contentView = pdfView
        pdfView.displayMode = .singlePage
        pdfView.document = PDFDocument(url: url)
        pdfView.layoutDocumentView()
        pdfView.applyFit()
        pdfView.layoutDocumentView()
    }

    private func luminance(_ colour: SIMD3<Double>) -> Double {
        let linear = (0..<3).map { colour[$0] <= 0.04045 ? colour[$0] / 12.92 : pow((colour[$0] + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }

    private func components(_ colour: NSColor?) -> SIMD3<Double> {
        guard let colour else { return .zero }
        return SIMD3(colour.redComponent, colour.greenComponent, colour.blueComponent)
    }

    private func distance(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { ((a - b) * (a - b)).sum().squareRoot() }

    @Test func textStaysReadable() {
        for theme in ReadingTheme.allCases {
            let paper = luminance(theme.apply(to: .one)), ink = luminance(theme.apply(to: .zero))
            #expect((max(paper, ink) + 0.05) / (min(paper, ink) + 0.05) > 7, "\(theme) needs strong contrast")
        }
        #expect(luminance(ReadingTheme.night.apply(to: .one)) < 0.02)
    }

    @Test(arguments: ReadingTheme.allCases)
    func highlightColoursStayApart(_ theme: ReadingTheme) {
        let colours = [SIMD3<Double>.one] + HighlightColor.allCases.map { color in
            let base = components(color.nsColor.usingColorSpace(.sRGB))
            return base * 0.45 + 0.55
        }
        let shown = colours.map { theme.apply(to: $0) }
        for i in shown.indices { for j in shown.indices where j > i { #expect(distance(shown[i], shown[j]) > 0.08) } }
    }

    @Test(arguments: ReadingTheme.allCases)
    func curlStartsAndEndsOnThemedPages(_ theme: ReadingTheme) throws {
        pdfView.theme = theme
        let old = try #require(PageSnapshot.capture(pdfView, theme: theme))
        pdfView.goToNextPage(nil)
        pdfView.layoutDocumentView()
        let new = try #require(PageSnapshot.capture(pdfView, theme: theme))
        let overlay = PageCurlOverlayView(frame: pdfView.bounds, from: old, to: new, forward: true)
        let middle = CGPoint(x: old.pageRect.midX, y: old.pageRect.midY)
        for image in [old.image, overlay.renderFrame(progress: 0), overlay.renderFrame(progress: 1)] {
            let rep = NSBitmapImageRep(cgImage: try #require(image))
            #expect(distance(components(rep.colorAt(x: Int(middle.x), y: Int(middle.y))), theme.apply(to: .one)) < 0.03)
        }
    }

    /// Draws the real layers, including PDFKit's page tiles, so this is what the reader sees.
    @Test(arguments: ReadingTheme.allCases)
    func livePageMatchesTheCurlPicture(_ theme: ReadingTheme) async throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        window.orderFront(nil)
        defer { window.close() }
        pdfView.theme = theme
        var paper = SIMD3<Double>.zero
        for _ in 0..<20 {
            try await Task.sleep(for: .milliseconds(100))
            paper = try livePaper(device)
            if distance(paper, theme.apply(to: .one)) < 0.03 { break }
        }
        #expect(distance(paper, theme.apply(to: .one)) < 0.03, "\(theme) shows \(paper)")
    }

    private func livePaper(_ device: MTLDevice) throws -> SIMD3<Double> {
        let width = Int(Self.size.width), height = Int(Self.size.height)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead, .shaderWrite]
        descriptor.storageMode = .shared
        let texture = try #require(device.makeTexture(descriptor: descriptor))
        let queue = try #require(device.makeCommandQueue())
        let renderer = CARenderer(mtlTexture: texture, options: [
            kCARendererMetalCommandQueue: queue,
            kCARendererColorSpace: try #require(CGColorSpace(name: CGColorSpace.sRGB)),
        ])
        renderer.layer = pdfView.layer
        renderer.bounds = CGRect(origin: .zero, size: Self.size)
        CATransaction.flush()
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()
        // An empty buffer on the same queue finishes after the render.
        let fence = try #require(queue.makeCommandBuffer())
        fence.commit()
        fence.waitUntilCompleted()
        var pixel = [UInt8](repeating: 0, count: 4)
        texture.getBytes(&pixel, bytesPerRow: width * 4, from: MTLRegionMake2D(width / 2, height / 2, 1, 1), mipmapLevel: 0)
        return SIMD3(Double(pixel[2]), Double(pixel[1]), Double(pixel[0])) / 255
    }

    @Test func switchingThemeKeepsPageAndZoom() {
        pdfView.goToNextPage(nil)
        pdfView.fitsPageToWindow = false
        pdfView.scaleFactor = 1.4
        let page = pdfView.currentPage
        for theme in [ReadingTheme.night, .sepia, .original] {
            pdfView.theme = theme
            pdfView.layoutDocumentView()
            #expect(pdfView.currentPage === page)
            #expect(abs(pdfView.scaleFactor - 1.4) < 0.001)
        }
        #expect(pdfView.documentView?.enclosingScrollView?.contentView.contentFilters.isEmpty == true)
    }

    @Test func themeSurvivesALayoutChange() {
        pdfView.theme = .night
        for mode in [PDFDisplayMode.singlePageContinuous, .twoUp, .twoUpContinuous, .singlePage] {
            pdfView.displayMode = mode
            pdfView.layoutSubtreeIfNeeded()
            pdfView.layout()
            #expect(pdfView.documentView?.enclosingScrollView?.contentView.contentFilters.count == 3)
        }
    }
}

@MainActor
struct FocusModeTests {
    @Test func bringsBackExactlyWhatWasShowing() throws {
        let container = try Fixtures.makeContainer()
        let url = try Fixtures.makePDF(pages: ["One"], in: try Fixtures.tempDirectory())
        let book = Book(title: "Book", fileName: "x.pdf", autoCoverFileName: "x.png", pageCount: 1)
        container.mainContext.insert(book)
        let model = ReaderModel(book: book, documentURL: url, context: container.mainContext)

        #expect(model.pdfView.onEscape?() == false, "Esc does nothing special outside focus mode")
        for (sidebar, inspector) in [(NavigationSplitViewVisibility.all, true), (.detailOnly, false), (.all, false)] {
            model.sidebarVisibility = sidebar
            model.showInspector = inspector
            model.toggleFocusMode()
            #expect(model.isFocusMode)
            #expect(model.sidebarVisibility == .detailOnly)
            #expect(!model.showInspector)
            #expect(model.pdfView.onEscape?() == true)
            #expect(!model.isFocusMode)
            #expect(model.sidebarVisibility == sidebar)
            #expect(model.showInspector == inspector)
        }
        model.leaveFocusMode()
        #expect(!model.isFocusMode)
    }
}
