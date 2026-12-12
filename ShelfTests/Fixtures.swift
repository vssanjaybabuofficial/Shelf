import AppKit
import CoreText
import Foundation
import SwiftData
@testable import Shelf

enum Fixtures {
    static func tempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "ShelfTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Writes a US-Letter PDF with one line of real (searchable) text per page.
    static func makePDF(pages: [String], title: String? = nil, author: String? = nil, fileName: String = "Fixture.pdf", in directory: URL) throws -> URL {
        let url = directory.appending(path: fileName)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        var info: [CFString: Any] = [:]
        if let title { info[kCGPDFContextTitle] = title }
        if let author { info[kCGPDFContextAuthor] = author }
        guard let context = CGContext(url as CFURL, mediaBox: &box, info as CFDictionary) else {
            throw CocoaError(.fileWriteUnknown)
        }
        for text in pages {
            context.beginPDFPage(nil)
            let attributed = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 24)])
            let line = CTLineCreateWithAttributedString(attributed)
            context.textPosition = CGPoint(x: 72, y: 700)
            CTLineDraw(line, context)
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    static func makePNG(width: Int, height: Int, in directory: URL, name: String = "cover.png") throws -> URL {
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { rect in
            NSColor.systemTeal.setFill()
            rect.fill()
            return true
        }
        let data = try CoverService.pngData(from: image, pixelSize: CGSize(width: width, height: height))
        let url = directory.appending(path: name)
        try data.write(to: url)
        return url
    }

    @MainActor
    static func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Book.self, ShelfSection.self, BookAnnotation.self, Bookmark.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }
}
