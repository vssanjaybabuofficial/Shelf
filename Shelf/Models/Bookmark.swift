import Foundation
import SwiftData

@Model
final class Bookmark {
    @Attribute(.unique) var id: UUID
    var pageIndex: Int
    var label: String?
    var createdAt: Date
    var book: Book?

    init(id: UUID = UUID(), pageIndex: Int, label: String? = nil, createdAt: Date = .now) {
        self.id = id
        self.pageIndex = pageIndex
        self.label = label
        self.createdAt = createdAt
    }
}
