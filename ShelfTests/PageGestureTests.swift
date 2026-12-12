import AppKit
import PDFKit
import Testing
@testable import Shelf

struct TurnDirectionTests {
    typealias Direction = ShelfPDFView.TurnDirection

    @Test func swipeRightToLeftTurnsForwardWithNaturalScrolling() {
        // Natural scrolling (the Mac default): fingers moving left give a negative deltaX.
        #expect(ShelfPDFView.turnDirection(deltaX: -50, deltaY: 2, invertedFromDevice: true) == .forward)
        #expect(ShelfPDFView.turnDirection(deltaX: 50, deltaY: 2, invertedFromDevice: true) == .backward)
    }

    @Test func swipeRightToLeftTurnsForwardWithoutNaturalScrolling() {
        // Natural scrolling off: fingers moving left give a positive deltaX.
        #expect(ShelfPDFView.turnDirection(deltaX: 50, deltaY: 0, invertedFromDevice: false) == .forward)
        #expect(ShelfPDFView.turnDirection(deltaX: -50, deltaY: 0, invertedFromDevice: false) == .backward)
    }

    @Test func scrollingDownTheContentTurnsForward() {
        #expect(ShelfPDFView.turnDirection(deltaX: 0, deltaY: -40, invertedFromDevice: true) == .forward)
        #expect(ShelfPDFView.turnDirection(deltaX: 0, deltaY: 40, invertedFromDevice: true) == .backward)
        #expect(ShelfPDFView.turnDirection(deltaX: 0, deltaY: 0, invertedFromDevice: true) == nil)
    }
}

@MainActor
struct PageFitAndGestureTests {
    let window: NSWindow
    let pdfView: ShelfPDFView

    init() throws {
        let directory = try Fixtures.tempDirectory()
        let url = try Fixtures.makePDF(pages: ["One", "Two", "Three"], in: directory)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        pdfView = ShelfPDFView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        window.contentView = pdfView
        pdfView.displayMode = .singlePage
        pdfView.document = PDFDocument(url: url)
        pdfView.applyFit()
        pdfView.layoutDocumentView()
        UserDefaults.standard.set(false, forKey: ReaderPreferences.soundKey)
    }

    private var pageIndex: Int { pdfView.document!.index(for: pdfView.currentPage!) }

    private func pageRect() -> CGRect {
        let page = pdfView.currentPage!
        return pdfView.convert(page.bounds(for: pdfView.displayBox), from: page)
    }

    @Test func wholePageFitsAWideWindow() {
        // A portrait page in a landscape window: height is the limit.
        let rect = pageRect()
        #expect(rect.height <= pdfView.bounds.height)
        #expect(rect.height > pdfView.bounds.height * 0.85, "the page should fill the window's height")
        #expect(pdfView.pageFitsInView)
    }

    @Test func refitsWhenTheWindowIsResized() {
        window.setContentSize(NSSize(width: 500, height: 1000))
        pdfView.layoutSubtreeIfNeeded()
        pdfView.applyFit()
        pdfView.layoutDocumentView()
        let rect = pageRect()
        #expect(rect.width <= pdfView.bounds.width)
        #expect(rect.width > pdfView.bounds.width * 0.85, "the page should fill the window's width")
        #expect(pdfView.pageFitsInView)
    }

    @Test func twoPageSpreadFits() {
        pdfView.displayMode = .twoUp
        pdfView.layoutDocumentView()
        let rect = pageRect()
        #expect(rect.width * 2 <= pdfView.bounds.width)
        #expect(rect.height <= pdfView.bounds.height)
    }

    @Test func zoomingInStopsFitting() {
        pdfView.fitsPageToWindow = false
        pdfView.scaleFactor *= 2
        pdfView.layoutDocumentView()
        #expect(!pdfView.pageFitsInView, "a zoomed page scrolls instead of turning")
        pdfView.fitsPageToWindow = true
        pdfView.layoutDocumentView()
        #expect(pdfView.pageFitsInView)
    }

    @Test func mouseWheelTurnsPages() throws {
        let down = try Self.wheelEvent(lines: -1, in: window, at: CGPoint(x: 450, y: 300))
        #expect(pdfView.handle(down))
        #expect(pageIndex == 1)

        // A second notch straight away is ignored, so one notch never skips two pages.
        #expect(pdfView.handle(down))
        #expect(pageIndex == 1)
    }

    @Test func scrollingOutsideTheReaderIsIgnored() throws {
        pdfView.setFrameSize(NSSize(width: 400, height: 600))
        let outside = try Self.wheelEvent(lines: -1, in: window, at: CGPoint(x: 800, y: 300))
        #expect(!pdfView.handle(outside))
        #expect(pageIndex == 0)
    }

    @Test func threeFingerSwipeTurnsBothWays() throws {
        let left = try #require(Self.swipeEvent(deltaX: 1, in: window))
        #expect(pdfView.handle(left))
        #expect(pageIndex == 1)
        let right = try #require(Self.swipeEvent(deltaX: -1, in: window))
        #expect(pdfView.handle(right))
        #expect(pageIndex == 0)
    }

    @Test func scrollLayoutsKeepNormalScrolling() throws {
        pdfView.displayMode = .singlePageContinuous
        let down = try Self.wheelEvent(lines: -1, in: window, at: CGPoint(x: 450, y: 300))
        #expect(!pdfView.handle(down))
    }

    // MARK: Event helpers

    static func wheelEvent(lines: Int32, in window: NSWindow, at point: CGPoint) throws -> NSEvent {
        let cg = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0))
        let screenPoint = window.convertPoint(toScreen: point)
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        cg.location = CGPoint(x: screenPoint.x, y: mainHeight - screenPoint.y)
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber))
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.windowNumber))
        let event = try #require(NSEvent(cgEvent: cg))
        return try #require(NSEvent.retarget(event, to: window, at: point))
    }

    static func swipeEvent(deltaX: CGFloat, in window: NSWindow) -> NSEvent? {
        TestSwipeEvent(deltaX: deltaX, window: window, location: CGPoint(x: 450, y: 300))
    }
}

/// NSEvent can't build swipe events directly, so this stands in for one.
private final class TestSwipeEvent: NSEvent {
    private let _deltaX: CGFloat
    private weak var _window: NSWindow?
    private let _location: CGPoint

    init?(deltaX: CGFloat, window: NSWindow, location: CGPoint) {
        _deltaX = deltaX
        _window = window
        _location = location
        super.init()
    }

    required init?(coder: NSCoder) { nil }

    override var type: NSEvent.EventType { .swipe }
    override var deltaX: CGFloat { _deltaX }
    override var window: NSWindow? { _window }
    override var locationInWindow: NSPoint { _location }
}

@MainActor
private extension NSEvent {
    /// Gives a CGEvent-built event the right window and location.
    static func retarget(_ event: NSEvent, to window: NSWindow, at point: CGPoint) -> NSEvent? {
        if event.window === window { return event }
        guard let cg = event.cgEvent?.copy() else { return nil }
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber))
        return RetargetedEvent(base: NSEvent(cgEvent: cg) ?? event, window: window, location: point)
    }
}

private final class RetargetedEvent: NSEvent {
    private let base: NSEvent
    private weak var _window: NSWindow?
    private let _location: CGPoint

    init?(base: NSEvent, window: NSWindow, location: CGPoint) {
        self.base = base
        _window = window
        _location = location
        super.init()
    }

    required init?(coder: NSCoder) { nil }

    override var type: NSEvent.EventType { base.type }
    override var window: NSWindow? { _window }
    override var locationInWindow: NSPoint { _location }
    override var scrollingDeltaX: CGFloat { base.scrollingDeltaX }
    override var scrollingDeltaY: CGFloat { base.scrollingDeltaY }
    override var hasPreciseScrollingDeltas: Bool { base.hasPreciseScrollingDeltas }
    override var phase: NSEvent.Phase { base.phase }
    override var momentumPhase: NSEvent.Phase { base.momentumPhase }
    override var isDirectionInvertedFromDevice: Bool { base.isDirectionInvertedFromDevice }
}
