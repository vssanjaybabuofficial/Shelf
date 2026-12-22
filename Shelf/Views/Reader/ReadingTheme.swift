import AppKit
import CoreImage

/// Page colours for reading. A colour filter over what is on screen; the PDF never changes.
/// The live view and the page-curl pictures use the same filter, so they always match.
enum ReadingTheme: String, CaseIterable, Identifiable, Sendable {
    case original, sepia, night

    var id: Self { self }

    var label: String {
        switch self {
        case .original: "Original"
        case .sepia: "Sepia"
        case .night: "Night"
        }
    }

    var symbol: String {
        switch self {
        case .original: "sun.max"
        case .sepia: "book.pages"
        case .night: "moon"
        }
    }

    private static let sepiaPaper = SIMD3<Double>(0.96, 0.91, 0.80)
    private static let nightPaper = SIMD3<Double>(0.11, 0.11, 0.12)
    private static let nightInk = SIMD3<Double>(0.86, 0.85, 0.82)

    /// The colour each theme turns `colour` into (sRGB, 0…1).
    ///
    /// Night swaps light and dark but keeps hues: adding `1 - 2/3 (r+g+b)` to every channel sends
    /// white to black and back, so a yellow highlight stays yellow. Then paper and ink are softened.
    func apply(to colour: SIMD3<Double>) -> SIMD3<Double> {
        switch self {
        case .original: colour
        case .sepia: colour * Self.sepiaPaper
        case .night: Self.nightPaper + (colour + (1 - 2 / 3 * colour.sum())) * (Self.nightInk - Self.nightPaper)
        }
    }

    /// Fresh filters each time, because a layer keeps the ones it is given. Core Image works in
    /// linear light, so the colours are converted to sRGB for the theme and back again.
    var filters: [CIFilter] {
        guard self != .original else { return [] }
        // The mapping is linear, so its matrix can be read off from black and the primaries.
        let bias = apply(to: .zero)
        let red = apply(to: [1, 0, 0]) - bias, green = apply(to: [0, 1, 0]) - bias, blue = apply(to: [0, 0, 1]) - bias
        func row(_ channel: Int) -> CIVector { CIVector(x: red[channel], y: green[channel], z: blue[channel], w: 0) }
        return [
            CIFilter(name: "CILinearToSRGBToneCurve"),
            CIFilter(name: "CIColorMatrix", parameters: [
                "inputRVector": row(0), "inputGVector": row(1), "inputBVector": row(2),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: bias.x, y: bias.y, z: bias.z, w: 0),
            ]),
            CIFilter(name: "CISRGBToneCurveToLinear"),
        ].compactMap { $0 }
    }

    func apply(to image: CIImage) -> CIImage {
        filters.reduce(image) { input, filter in
            filter.setValue(input, forKey: kCIInputImageKey)
            return filter.outputImage ?? input
        }
    }

    /// Around the page.
    var backgroundColor: NSColor {
        switch self {
        case .original: .underPageBackgroundColor
        case .sepia: NSColor(srgbRed: 0.80, green: 0.74, blue: 0.62, alpha: 1)
        case .night: NSColor(srgbRed: 0.05, green: 0.05, blue: 0.055, alpha: 1)
        }
    }

    /// The back of a turning page.
    var paperBackColor: CIColor {
        let colour = apply(to: SIMD3(0.95, 0.94, 0.91))
        return CIColor(red: colour.x, green: colour.y, blue: colour.z)
    }
}
