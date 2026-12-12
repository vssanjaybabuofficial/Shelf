import AppKit
import SwiftUI

/// The five highlight colours offered in the reader.
enum HighlightColor: String, CaseIterable, Identifiable, Sendable {
    case yellow, green, blue, pink, purple

    var id: Self { self }
    var label: String { rawValue.capitalized }

    var nsColor: NSColor {
        switch self {
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .blue: .systemBlue
        case .pink: .systemPink
        case .purple: .systemPurple
        }
    }

    var color: Color { Color(nsColor: nsColor) }

    /// A small coloured dot for menus (SF Symbols render monochrome there).
    var swatch: NSImage {
        let color = nsColor
        let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}

/// Colours a section can be tagged with.
enum PaletteColor: String, CaseIterable, Identifiable, Sendable {
    case red, orange, yellow, green, mint, teal, blue, indigo, purple, pink, brown, gray

    var id: Self { self }

    var color: Color {
        switch self {
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .mint: .mint
        case .teal: .teal
        case .blue: .blue
        case .indigo: .indigo
        case .purple: .purple
        case .pink: .pink
        case .brown: .brown
        case .gray: .gray
        }
    }
}
