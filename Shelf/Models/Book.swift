import Foundation
import SwiftData

/// A PDF in the library. The PDF itself lives in `LibraryPaths.booksDirectory`.
@Model
final class Book {
    @Attribute(.unique) var id: UUID
    var title: String
    var author: String?
    /// File name of the imported copy inside the Books directory.
    var fileName: String
    /// Cover rendered from page 1 at import time.
    var autoCoverFileName: String
    /// User-supplied cover; overrides the auto cover while set.
    var customCoverFileName: String?
    /// Bumped whenever the cover image changes so views reload it.
    var coverVersion: Int
    var pageCount: Int
    var lastPageIndex: Int
    /// nil means "fit to window".
    var zoom: Double?
    var dateAdded: Date
    var lastOpened: Date?

    @Relationship(deleteRule: .nullify, inverse: \ShelfSection.books)
    var sections: [ShelfSection] = []

    @Relationship(deleteRule: .cascade, inverse: \BookAnnotation.book)
    var annotations: [BookAnnotation] = []

    @Relationship(deleteRule: .cascade, inverse: \Bookmark.book)
    var bookmarks: [Bookmark] = []

    init(
        id: UUID = UUID(),
        title: String,
        author: String? = nil,
        fileName: String,
        autoCoverFileName: String,
        pageCount: Int,
        dateAdded: Date = .now
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.fileName = fileName
        self.autoCoverFileName = autoCoverFileName
        self.customCoverFileName = nil
        self.coverVersion = 0
        self.pageCount = pageCount
        self.lastPageIndex = 0
        self.zoom = nil
        self.dateAdded = dateAdded
        self.lastOpened = nil
    }

    var coverFileName: String { customCoverFileName ?? autoCoverFileName }
    var hasCustomCover: Bool { customCoverFileName != nil }

    /// Reading progress from 0 to 1, based on the last page viewed.
    var progress: Double {
        guard pageCount > 1 else { return lastOpened == nil ? 0 : 1 }
        return min(1, Double(lastPageIndex) / Double(pageCount - 1))
    }
}
