import Foundation
import SwiftData

/// A user-defined group of books. A book can belong to many sections.
@Model
final class ShelfSection {
    @Attribute(.unique) var id: UUID
    var name: String
    var symbol: String
    var colorName: String
    var sortOrder: Int
    var books: [Book] = []

    init(id: UUID = UUID(), name: String, symbol: String = "folder", color: PaletteColor = .blue, sortOrder: Int = 0) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.colorName = color.rawValue
        self.sortOrder = sortOrder
    }

    var palette: PaletteColor {
        get { PaletteColor(rawValue: colorName) ?? .blue }
        set { colorName = newValue.rawValue }
    }
}
