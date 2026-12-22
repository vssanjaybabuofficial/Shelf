import AppKit
import PDFKit

/// PDFView that reports clicks on Shelf annotations and adds annotate items to the context menu.
final class ShelfPDFView: PDFView {
    var onAnnotationClick: ((PDFAnnotation) -> Void)?
    var menuItemsProvider: ((PDFAnnotation?) -> [NSMenuItem])?

    private var pendingHit: PDFAnnotation?
    private var turnOverlay: PageCurlOverlayView?
    private var eventMonitor: Any?
    private var scrollAccumulator = CGSize.zero
    private var gestureDidTurn = false
    private var lastWheelTurn: TimeInterval = 0

    enum TurnDirection: Equatable { case forward, backward }

    // MARK: Fitting the page to the window

    /// In book layouts the whole page (or spread) is scaled to fit the window,
    /// and refitted as the window is resized. Zooming in turns this off.
    var fitsPageToWindow = true {
        didSet { applyFit() }
    }

    override var displayMode: PDFDisplayMode {
        didSet { applyFit() }
    }

    override func layout() {
        super.layout()
        applyFit()
        applyTheme()
    }

    var theme = ReadingTheme.original {
        didSet {
            guard theme != oldValue else { return }
            finishTurn()
            themedView = nil
            applyTheme()
        }
    }

    /// The view the current theme was last applied to. PDFView may replace it.
    private weak var themedView: NSView?

    /// Filters the scrolling viewport, which holds the page tiles and the highlights and selection
    /// PDFKit draws over them. It is only ever window-sized, however long the book is.
    private func applyTheme() {
        guard let viewport = documentView?.enclosingScrollView?.contentView, viewport !== themedView else { return }
        themedView = viewport
        // Original leaves the view exactly as PDFKit made it.
        guard theme != .original || !viewport.contentFilters.isEmpty else { return }
        backgroundColor = theme.backgroundColor
        viewport.wantsLayer = true
        viewport.layerUsesCoreImageFilters = true
        viewport.contentFilters = theme.filters
    }

    /// Book layouts: scale so the whole page fits. Scroll layouts: fit the width.
    func applyFit() {
        guard fitsPageToWindow else { return }
        guard isPagedLayout else {
            if !autoScales { autoScales = true }
            return
        }
        guard let scale = fittingScale(), scale.isFinite, scale > 0 else { return }
        if autoScales { autoScales = false }
        if abs(scaleFactor - scale) > 0.002 { scaleFactor = scale }
    }

    /// The scale at which the current page (or two-page spread) fits entirely in the view.
    func fittingScale() -> CGFloat? {
        guard let page = currentPage ?? document?.page(at: 0) else { return nil }
        let box = page.bounds(for: displayBox)
        let sideways = page.rotation % 180 != 0
        let pageSize = CGSize(width: sideways ? box.height : box.width, height: sideways ? box.width : box.height)
        guard pageSize.width > 0, pageSize.height > 0 else { return nil }

        let pagesAcross: CGFloat = displayMode == .twoUp ? 2 : 1
        let margins = pageBreakMargins
        let padding: CGFloat = 12
        let availableWidth = bounds.width - padding * 2
        let availableHeight = bounds.height - padding * 2
        guard availableWidth > 50, availableHeight > 50 else { return nil }

        let neededWidth = (pageSize.width + margins.left + margins.right) * pagesAcross
        let neededHeight = pageSize.height + margins.top + margins.bottom
        return min(availableWidth / neededWidth, availableHeight / neededHeight)
    }

    // MARK: Page turning

    /// Single Page and Two Pages layouts behave like a book: pages turn instead of scroll.
    var isPagedLayout: Bool { displayMode == .singlePage || displayMode == .twoUp }

    /// Runs `change`; if it moved to another page in a book layout, plays the
    /// page-turn sound and curls the old page away to reveal the new one.
    func turnPage(animated: Bool = true, _ change: () -> Void) {
        finishTurn()
        guard isPagedLayout, window != nil, let document, let startPage = currentPage else {
            change()
            return
        }
        let before = document.index(for: startPage)
        let wantsCurl = animated
            && ReaderPreferences.animatesPageTurns
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let oldSnapshot = wantsCurl ? PageSnapshot.capture(self, theme: theme) : nil

        change()

        guard let endPage = currentPage else { return }
        let after = document.index(for: endPage)
        guard after != before else { return }
        if ReaderPreferences.playsPageTurnSound { PageTurnSound.shared.play() }

        applyFit() // pages can differ in size
        guard let oldSnapshot else { return }
        layoutDocumentView()
        guard let newSnapshot = PageSnapshot.capture(self, theme: theme) else { return }
        let overlay = PageCurlOverlayView(frame: bounds, from: oldSnapshot, to: newSnapshot, forward: after > before)
        overlay.frame = overlay.frame(inViewBounds: bounds, flipped: isFlipped)
        addSubview(overlay)
        turnOverlay = overlay
        overlay.run { [weak self, weak overlay] in
            if let self, self.turnOverlay === overlay { self.turnOverlay = nil }
        }
    }

    func finishTurn() {
        turnOverlay?.finish()
        turnOverlay = nil
    }

    /// Returns true when Esc was used, so it isn't passed on.
    var onEscape: (() -> Bool)?

    var isTurning: Bool { turnOverlay != nil }

    func turnForward() { turnPage { goToNextPage(nil) } }
    func turnBackward() { turnPage { goToPreviousPage(nil) } }

    func turn(_ direction: TurnDirection) {
        direction == .forward ? turnForward() : turnBackward()
    }

    /// True when the whole page fits, so there is nothing to scroll within it.
    var pageFitsInView: Bool {
        guard let documentView else { return true }
        let visible = documentView.visibleRect
        return documentView.bounds.height <= visible.height + 2 && documentView.bounds.width <= visible.width + 2
    }

    // MARK: Gestures and keys

    /// Which way a scroll or swipe turns the page.
    /// Horizontal: follows the fingers (swipe right-to-left = next page), whatever the
    /// natural-scrolling setting. Vertical: follows the content (scroll down/swipe up = next page).
    nonisolated static func turnDirection(deltaX: CGFloat, deltaY: CGFloat, invertedFromDevice: Bool) -> TurnDirection? {
        if abs(deltaX) > abs(deltaY) {
            let finger = invertedFromDevice ? deltaX : -deltaX
            if finger < 0 { return .forward }
            if finger > 0 { return .backward }
            return nil
        }
        if deltaY < 0 { return .forward }
        if deltaY > 0 { return .backward }
        return nil
    }

    /// PDFView's internal scroll view receives scroll events directly, so the reader
    /// watches its window's events instead of overriding scrollWheel.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = nil
        guard window != nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .swipe, .keyDown]) { [weak self] event in
            // Local monitors run on the main thread, inside the app's event loop.
            nonisolated(unsafe) let event = event
            let handled = MainActor.assumeIsolated { self?.handle(event) ?? false }
            return handled ? nil : event
        }
        applyFit()
    }

    /// Returns true if the event turned (or was absorbed by) a page turn.
    func handle(_ event: NSEvent) -> Bool {
        guard isPagedLayout, event.window === window, document != nil else { return false }
        switch event.type {
        case .scrollWheel:
            guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return false }
            return handleScroll(event)
        case .swipe:
            guard bounds.contains(convert(event.locationInWindow, from: nil)), event.deltaX != 0 else { return false }
            // For swipe events deltaX is +1 for a swipe to the left.
            turn(event.deltaX > 0 ? .forward : .backward)
            return true
        case .keyDown:
            return handleKey(event)
        default:
            return false
        }
    }

    /// One page per gesture on a trackpad or Magic Mouse; one per notch on a wheel.
    /// When zoomed in (page larger than the window) scrolling moves around the page instead.
    private func handleScroll(_ event: NSEvent) -> Bool {
        guard pageFitsInView else { return false }
        guard event.momentumPhase.isEmpty else { return true } // swallow inertia after a turn

        if event.hasPreciseScrollingDeltas {
            if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
                scrollAccumulator = .zero
                gestureDidTurn = false
            }
            scrollAccumulator.width += event.scrollingDeltaX
            scrollAccumulator.height += event.scrollingDeltaY
            if !gestureDidTurn, max(abs(scrollAccumulator.width), abs(scrollAccumulator.height)) > 30,
               let direction = Self.turnDirection(
                   deltaX: scrollAccumulator.width,
                   deltaY: scrollAccumulator.height,
                   invertedFromDevice: event.isDirectionInvertedFromDevice
               ) {
                gestureDidTurn = true
                turn(direction)
            }
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) || event.phase.isEmpty {
                scrollAccumulator = .zero
                gestureDidTurn = false
            }
        } else {
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastWheelTurn > 0.25,
                  let direction = Self.turnDirection(
                      deltaX: event.scrollingDeltaX,
                      deltaY: event.scrollingDeltaY,
                      invertedFromDevice: event.isDirectionInvertedFromDevice
                  ) else { return true }
            lastWheelTurn = now
            turn(direction)
        }
        return true
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard let responder = window?.firstResponder as? NSView,
              responder === self || responder.isDescendant(of: self),
              let key = event.charactersIgnoringModifiers?.unicodeScalars.first else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch Int(key.value) {
        case NSRightArrowFunctionKey where modifiers.isEmpty, NSPageDownFunctionKey:
            turnForward()
        case NSLeftArrowFunctionKey where modifiers.isEmpty, NSPageUpFunctionKey:
            turnBackward()
        case NSDownArrowFunctionKey where modifiers.isEmpty && pageFitsInView:
            turnForward()
        case NSUpArrowFunctionKey where modifiers.isEmpty && pageFitsInView:
            turnBackward()
        case 0x1B where modifiers.isEmpty:
            return onEscape?() ?? false
        case 0x20 where modifiers.isEmpty:
            turnForward()
        case 0x20 where modifiers == .shift:
            turnBackward()
        default:
            return false
        }
        return true
    }

    override func mouseDown(with event: NSEvent) {
        pendingHit = event.clickCount == 1 ? shelfAnnotation(at: event) : nil
        super.mouseDown(with: event)
        // PDFView may track the drag itself; if the button is already up, resolve now.
        if NSEvent.pressedMouseButtons & 1 == 0 { resolvePendingHit() }
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        resolvePendingHit()
    }

    /// A plain click on a highlight selects it; a drag that selects text does not.
    private func resolvePendingHit() {
        guard let hit = pendingHit else { return }
        pendingHit = nil
        let selected = currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if selected.isEmpty { onAnnotationClick?(hit) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        let extra = menuItemsProvider?(shelfAnnotation(at: event)) ?? []
        guard !extra.isEmpty else { return menu }
        for (index, item) in extra.enumerated() { menu.insertItem(item, at: index) }
        menu.insertItem(.separator(), at: extra.count)
        return menu
    }

    private func shelfAnnotation(at event: NSEvent) -> PDFAnnotation? {
        let point = convert(event.locationInWindow, from: nil)
        guard let page = page(for: point, nearest: false) else { return nil }
        let pagePoint = convert(point, to: page)
        guard let hit = page.annotation(at: pagePoint), AnnotationMapper.shelfID(of: hit) != nil else { return nil }
        return hit
    }
}

/// An NSMenuItem that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, image: NSImage? = nil, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(ClosureMenuItem.fire), keyEquivalent: "")
        self.target = self
        self.image = image
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func fire() { handler() }
}
