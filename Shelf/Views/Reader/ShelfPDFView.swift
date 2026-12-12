import AppKit
import PDFKit

/// PDFView that reports clicks on Shelf annotations and adds annotate items to the context menu.
final class ShelfPDFView: PDFView {
    var onAnnotationClick: ((PDFAnnotation) -> Void)?
    var menuItemsProvider: ((PDFAnnotation?) -> [NSMenuItem])?

    private var pendingHit: PDFAnnotation?
    private var turnOverlay: PageCurlOverlayView?
    private var scrollAccumulator: CGFloat = 0
    private var gestureDidTurn = false
    private var lastWheelTurn: TimeInterval = 0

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
        let oldSnapshot = wantsCurl ? PageSnapshot.capture(self) : nil

        change()

        guard let endPage = currentPage else { return }
        let after = document.index(for: endPage)
        guard after != before else { return }
        if ReaderPreferences.playsPageTurnSound { PageTurnSound.shared.play() }

        guard let oldSnapshot else { return }
        layoutDocumentView()
        guard let newSnapshot = PageSnapshot.capture(self) else { return }
        let overlay = PageCurlOverlayView(frame: bounds, from: oldSnapshot, to: newSnapshot, forward: after > before)
        overlay.autoresizingMask = [.width, .height]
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

    var isTurning: Bool { turnOverlay != nil }

    func turnForward() { turnPage { goToNextPage(nil) } }
    func turnBackward() { turnPage { goToPreviousPage(nil) } }

    /// True when the whole page fits, so there is nothing to scroll within it.
    private var pageFitsInView: Bool {
        guard let documentView else { return true }
        return documentView.frame.height <= bounds.height + 2 && documentView.frame.width <= bounds.width + 2
    }

    override func keyDown(with event: NSEvent) {
        guard isPagedLayout, let key = event.charactersIgnoringModifiers?.unicodeScalars.first else {
            super.keyDown(with: event)
            return
        }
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
        case 0x20 where modifiers.isEmpty:
            turnForward()
        case 0x20 where modifiers == .shift:
            turnBackward()
        default:
            super.keyDown(with: event)
        }
    }

    /// In book layouts a swipe or scroll turns one page per gesture.
    override func scrollWheel(with event: NSEvent) {
        guard isPagedLayout, pageFitsInView else {
            super.scrollWheel(with: event)
            return
        }
        guard event.momentumPhase.isEmpty else { return }
        let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY

        if event.hasPreciseScrollingDeltas {
            if event.phase.contains(.began) {
                scrollAccumulator = 0
                gestureDidTurn = false
            }
            scrollAccumulator += delta
            if !gestureDidTurn, abs(scrollAccumulator) > 40 {
                gestureDidTurn = true
                scrollAccumulator < 0 ? turnForward() : turnBackward()
            }
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                scrollAccumulator = 0
                gestureDidTurn = false
            }
        } else {
            let now = ProcessInfo.processInfo.systemUptime
            guard delta != 0, now - lastWheelTurn > 0.25 else { return }
            lastWheelTurn = now
            delta < 0 ? turnForward() : turnBackward()
        }
    }

    override func swipe(with event: NSEvent) {
        guard isPagedLayout, event.deltaX != 0 else {
            super.swipe(with: event)
            return
        }
        event.deltaX < 0 ? turnForward() : turnBackward()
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
