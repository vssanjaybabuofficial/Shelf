import AppKit
import AVFoundation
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
            #expect(pdfView.subviews.contains { $0 is PageCurlOverlayView })
        }

        pdfView.turnBackward() // finishes the running turn first
        #expect(pageIndex == 0)
        pdfView.finishTurn()
        #expect(!pdfView.isTurning)
        #expect(!pdfView.subviews.contains { $0 is PageCurlOverlayView })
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
