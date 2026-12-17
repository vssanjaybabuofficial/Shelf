import Foundation

enum ShelfError: LocalizedError {
    case notAPDF(String)
    case unreadablePDF(String)
    case lockedPDF(String)
    case unreadableImage
    case renderFailed
    case backupUnreadable
    case backupTooNew
    case backupDamaged(String)
    case backupInsideLibrary

    var errorDescription: String? {
        switch self {
        case .notAPDF(let name): "“\(name)” is not a PDF."
        case .unreadablePDF(let name): "“\(name)” could not be opened as a PDF."
        case .lockedPDF(let name): "“\(name)” is password-protected."
        case .unreadableImage: "The image could not be read."
        case .renderFailed: "The cover could not be rendered."
        case .backupUnreadable: "This is not a Shelf backup, or its manifest is damaged."
        case .backupTooNew: "This backup was made by a newer version of Shelf. Update Shelf, then try again."
        case .backupDamaged(let detail): "This backup is incomplete or damaged: \(detail)"
        case .backupInsideLibrary: "Choose a place outside Shelf's own library folder."
        }
    }
}
