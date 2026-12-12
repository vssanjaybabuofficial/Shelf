import AppKit
import PDFKit

/// PDFView that reports clicks on Shelf annotations and adds annotate items to the context menu.
final class ShelfPDFView: PDFView {
    var onAnnotationClick: ((PDFAnnotation) -> Void)?
    var menuItemsProvider: ((PDFAnnotation?) -> [NSMenuItem])?

    private var pendingHit: PDFAnnotation?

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
