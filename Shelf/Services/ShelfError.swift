import Foundation

enum ShelfError: LocalizedError {
    case notAPDF(String)
    case unreadablePDF(String)
    case lockedPDF(String)
    case unreadableImage
    case renderFailed

    var errorDescription: String? {
        switch self {
        case .notAPDF(let name): "“\(name)” is not a PDF."
        case .unreadablePDF(let name): "“\(name)” could not be opened as a PDF."
        case .lockedPDF(let name): "“\(name)” is password-protected."
        case .unreadableImage: "The image could not be read."
        case .renderFailed: "The cover could not be rendered."
        }
    }
}
