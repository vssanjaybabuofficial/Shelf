import Foundation

/// A PDF picked for import that the library already has.
struct DuplicateImport: Equatable, Sendable {
    let url: URL
    let existingTitle: String
}

/// Finds identical PDFs by size first, then SHA-256, so most files are never read.
enum DuplicateFinder {
    struct LibraryFile: Sendable {
        let url: URL
        let title: String
    }

    static func split(_ urls: [URL], against library: [LibraryFile]) -> (new: [URL], duplicates: [DuplicateImport]) {
        var bySize: [Int: [LibraryFile]] = [:]
        for file in library {
            if let size = FileDigest.size(of: file.url) { bySize[size, default: []].append(file) }
        }
        var digests: [URL: String] = [:]
        func digest(_ url: URL) -> String? {
            if let known = digests[url] { return known }
            let value = try? FileDigest.sha256(of: url)
            digests[url] = value
            return value
        }

        var new: [URL] = []
        var duplicates: [DuplicateImport] = []
        for url in urls {
            let didAccess = url.startAccessingSecurityScopedResource()
            defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
            let size = FileDigest.size(of: url)
            let candidates = size.flatMap { bySize[$0] } ?? []
            if let match = candidates.first(where: { digest($0.url) != nil && digest($0.url) == digest(url) }) {
                duplicates.append(DuplicateImport(url: url, existingTitle: match.title))
            } else {
                new.append(url)
                // Also catches the same PDF twice in one import.
                if let size { bySize[size, default: []].append(LibraryFile(url: url, title: url.deletingPathExtension().lastPathComponent)) }
            }
        }
        return (new, duplicates)
    }
}
