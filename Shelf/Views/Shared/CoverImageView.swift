import AppKit
import SwiftUI

/// Decoded covers keyed by file name + version, so scrolling the grid stays smooth.
@MainActor
private enum CoverCache {
    static var images: [String: NSImage] = [:]
}

struct CoverImageView: View {
    let book: Book
    var cornerRadius: CGFloat = 4

    @Environment(\.libraryPaths) private var paths
    @State private var image: NSImage?

    private var cacheKey: String { "\(book.coverFileName)#\(book.coverVersion)" }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            } else {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(.quaternary)
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .overlay {
                        Image(systemName: "book.closed")
                            .font(.title)
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .task(id: cacheKey) {
            let key = cacheKey
            if let cached = CoverCache.images[key] {
                image = cached
                return
            }
            let url = paths.coverURL(for: book.coverFileName)
            let data = await Task.detached(priority: .utility) { try? Data(contentsOf: url) }.value
            let loaded = data.flatMap(NSImage.init(data:))
            if let loaded { CoverCache.images[key] = loaded }
            image = loaded
        }
    }
}
