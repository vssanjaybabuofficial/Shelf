import AppKit
import AVFoundation
import Metal
import PDFKit
import Testing
@testable import Shelf

struct PageTurnSynthTests {
    @Test func producesAClipOfTheExpectedLengthAndLevel() {
        let samples = PageTurnSynth.samples(seed: 1)
        #expect(samples.count == Int(PageTurnSynth.sampleRate * PageTurnSynth.duration))
        let peak = samples.map(abs).max() ?? 0
        #expect(peak > 0.8 && peak <= 0.86)
        // Starts and ends quietly, so there are no clicks.
        #expect(abs(samples.first ?? 1) < 0.05)
        #expect(abs(samples.last ?? 1) < 0.01)
    }

    @Test func variantsAreReproducibleButDifferent() {
        #expect(PageTurnSynth.samples(seed: 2) == PageTurnSynth.samples(seed: 2))
        #expect(PageTurnSynth.samples(seed: 2) != PageTurnSynth.samples(seed: 3))
    }

    @Test func encodesAPlayableWAV() throws {
        let wav = PageTurnSynth.wav(seed: 1)
        #expect(String(decoding: wav.prefix(4), as: UTF8.self) == "RIFF")
        #expect(String(decoding: wav[8..<12], as: UTF8.self) == "WAVE")
        #expect(wav.count == 44 + PageTurnSynth.samples(seed: 1).count * 2)
        let player = try AVAudioPlayer(data: wav)
        #expect(abs(player.duration - PageTurnSynth.duration) < 0.01)
    }
}

@MainActor
struct PageCurlTests {
    let window: NSWindow
    let pdfView: ShelfPDFView

    init() throws {
        let directory = try Fixtures.tempDirectory()
        let url = try Fixtures.makePDF(pages: ["Page one", "Page two", "Page three"], in: directory)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        pdfView = ShelfPDFView(frame: NSRect(x: 0, y: 0, width: 700, height: 900))
        window.contentView = pdfView
        pdfView.displayMode = .singlePage
        pdfView.autoScales = true
        pdfView.backgroundColor = .black
        pdfView.document = PDFDocument(url: url)
        pdfView.layoutDocumentView()
        // Settle the fitted scale now, as ReaderModel.restorePosition does, instead of
        // leaving it to whenever the next layout pass happens to run.
        pdfView.applyFit()
        pdfView.layoutDocumentView()
    }

    private var pageIndex: Int { pdfView.document!.index(for: pdfView.currentPage!) }

    @Test func snapshotDrawsThePageOverTheBackground() throws {
        let snapshot = try #require(PageSnapshot.capture(pdfView))
        let scale = window.backingScaleFactor
        #expect(snapshot.image.width == Int(700 * scale))
        #expect(snapshot.image.height == Int(900 * scale))
        let imageBounds = CGRect(x: 0, y: 0, width: snapshot.image.width, height: snapshot.image.height)
        #expect(imageBounds.contains(snapshot.pageRect))
        #expect(snapshot.pageRect.width > 300 * scale)

        // The middle of the (blank) page is opaque white paper...
        let rep = NSBitmapImageRep(cgImage: snapshot.image)
        let center = rep.colorAt(x: Int(snapshot.pageRect.midX), y: rep.pixelsHigh - Int(snapshot.pageRect.midY))?.usingColorSpace(.deviceRGB)
        #expect((center?.brightnessComponent ?? 0) > 0.95)
        #expect((center?.alphaComponent ?? 0) > 0.99)
        // ...and every corner of the image is opaque background, so the drawing fills the whole bitmap.
        for (x, y) in [(1, 1), (rep.pixelsWide - 2, 1), (1, rep.pixelsHigh - 2), (rep.pixelsWide - 2, rep.pixelsHigh - 2)] {
            let corner = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)
            #expect((corner?.alphaComponent ?? 0) > 0.99)
            #expect((corner?.brightnessComponent ?? 1) < 0.1)
        }
    }

    @Test func turningForwardAndBackChangesPageAndCurls() throws {
        let defaults = UserDefaults.standard
        let saved = (defaults.object(forKey: ReaderPreferences.animationKey), defaults.object(forKey: ReaderPreferences.soundKey))
        defaults.set(true, forKey: ReaderPreferences.animationKey)
        defaults.set(false, forKey: ReaderPreferences.soundKey)
        defer {
            defaults.set(saved.0, forKey: ReaderPreferences.animationKey)
            defaults.set(saved.1, forKey: ReaderPreferences.soundKey)
        }

        #expect(pageIndex == 0)
        pdfView.turnForward()
        #expect(pageIndex == 1)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            #expect(pdfView.isTurning)
            let overlay = try #require(pdfView.subviews.first { $0 is PageCurlOverlayView })
            // The overlay sits exactly over the page.
            let page = pdfView.currentPage!
            let pageRect = pdfView.convert(page.bounds(for: pdfView.displayBox), from: page)
            #expect(abs(overlay.frame.midX - pageRect.midX) < 2)
            #expect(abs(overlay.frame.midY - pageRect.midY) < 2)
            #expect(abs(overlay.frame.width - pageRect.width) < 2)
        }

        pdfView.turnBackward() // finishes the running turn first
        #expect(pageIndex == 0)
        pdfView.finishTurn()
        #expect(!pdfView.isTurning)
        #expect(!pdfView.subviews.contains { $0 is PageCurlOverlayView })
    }

    @Test func overlayCoversBothPagesWhenTheScaleChangesDuringATurn() throws {
        let defaults = UserDefaults.standard
        let saved = (defaults.object(forKey: ReaderPreferences.animationKey), defaults.object(forKey: ReaderPreferences.soundKey))
        defaults.set(true, forKey: ReaderPreferences.animationKey)
        defaults.set(false, forKey: ReaderPreferences.soundKey)
        defer {
            defaults.set(saved.0, forKey: ReaderPreferences.animationKey)
            defaults.set(saved.1, forKey: ReaderPreferences.soundKey)
            pdfView.finishTurn()
        }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }

        // A stale, larger scale (e.g. before a refit has run): the turn refits the new page.
        let fitted = pdfView.scaleFactor
        pdfView.scaleFactor = fitted * 1.02
        pdfView.layoutDocumentView()
        let oldPage = pdfView.currentPage!
        let oldRect = pdfView.convert(oldPage.bounds(for: pdfView.displayBox), from: oldPage)

        pdfView.turnForward()
        #expect(pageIndex == 1)
        let overlay = try #require(pdfView.subviews.first { $0 is PageCurlOverlayView })
        let newPage = pdfView.currentPage!
        let newRect = pdfView.convert(newPage.bounds(for: pdfView.displayBox), from: newPage)
        // The curl must cover the old page as it lifts away and the new page underneath.
        #expect(overlay.frame.insetBy(dx: -1, dy: -1).contains(oldRect))
        #expect(overlay.frame.insetBy(dx: -1, dy: -1).contains(newRect))
    }

    @Test func noTurnAtTheFirstPageOrInScrollLayouts() {
        pdfView.turnBackward()
        #expect(pageIndex == 0)
        #expect(!pdfView.isTurning)

        pdfView.displayMode = .singlePageContinuous
        pdfView.turnForward()
        #expect(!pdfView.isTurning, "continuous layouts scroll, they don't curl")
    }

    @Test func curlFramesStartOnOldPageAndEndOnNewPage() throws {
        let old = try #require(PageSnapshot.capture(pdfView))
        pdfView.goToNextPage(nil)
        pdfView.layoutDocumentView()
        let new = try #require(PageSnapshot.capture(pdfView))

        for forward in [true, false] {
            let overlay = PageCurlOverlayView(frame: pdfView.bounds, from: old, to: new, forward: forward)
            let start = try #require(overlay.renderFrame(progress: 0))
            let middle = try #require(overlay.renderFrame(progress: 0.5))
            let end = try #require(overlay.renderFrame(progress: 1))
            #expect(Self.difference(start, old.image) < 0.02)
            #expect(Self.difference(end, new.image) < 0.02)
            #expect(Self.difference(middle, old.image) > 0.01, "the middle of the turn is a curl, not either page")
            #expect(Self.difference(middle, new.image) > 0.01)
        }
    }

    @Test func gpuFramesMatchCPUFramesTheRightWayUp() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let old = try #require(PageSnapshot.capture(pdfView))
        pdfView.goToNextPage(nil)
        pdfView.layoutDocumentView()
        let new = try #require(PageSnapshot.capture(pdfView))
        let overlay = PageCurlOverlayView(frame: pdfView.bounds, from: old, to: new, forward: true)

        let region = overlay.region
        #expect(region.width < CGFloat(old.image.width), "the overlay covers only the page, not the whole window")
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(region.width), height: Int(region.height), mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderWrite, .shaderRead]
        descriptor.storageMode = .shared
        let texture = try #require(device.makeTexture(descriptor: descriptor))

        for progress in [0.0, 0.4] {
            #expect(overlay.encodeFrame(progress: progress, into: texture))
            let gpu = try #require(Self.image(from: texture))
            let cpu = try #require(overlay.renderFrame(progress: progress, cropToRegion: true))
            #expect(Self.difference(gpu, cpu) < 0.03, "GPU frame at \(progress) should match the CPU frame (not flipped)")
        }
    }

    private static func image(from texture: MTLTexture) -> CGImage? {
        let bytesPerRow = texture.width * 4
        var bytes = [UInt8](repeating: 0, count: bytesPerRow * texture.height)
        texture.getBytes(&bytes, bytesPerRow: bytesPerRow, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(
            width: texture.width, height: texture.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }

    /// Mean absolute brightness difference over a sparse grid of pixels, 0…1.
    private static func difference(_ a: CGImage, _ b: CGImage) -> Double {
        let ra = NSBitmapImageRep(cgImage: a), rb = NSBitmapImageRep(cgImage: b)
        var total = 0.0, count = 0
        for y in stride(from: 0, to: min(ra.pixelsHigh, rb.pixelsHigh), by: 23) {
            for x in stride(from: 0, to: min(ra.pixelsWide, rb.pixelsWide), by: 23) {
                let ca = ra.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)
                let cb = rb.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)
                total += abs((ca?.brightnessComponent ?? 0) - (cb?.brightnessComponent ?? 0))
                count += 1
            }
        }
        return count == 0 ? 1 : total / Double(count)
    }
}
