import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Whether the on-device model can be used, and why not if it can't.
enum CompanionAvailability: Equatable, Sendable {
    case available
    case unsupportedOS
    case deviceNotEligible
    case intelligenceOff
    case modelNotReady

    var isAvailable: Bool { self == .available }

    var title: String {
        switch self {
        case .available: "Reading Companion"
        case .unsupportedOS: "Requires macOS 26"
        case .deviceNotEligible: "Not Supported on This Mac"
        case .intelligenceOff: "Apple Intelligence Is Off"
        case .modelNotReady: "Model Not Ready"
        }
    }

    var message: String {
        switch self {
        case .available:
            "Ask about what you're reading. Everything runs privately on this Mac."
        case .unsupportedOS:
            "The reading companion uses Apple's on-device model, available in macOS 26 and later."
        case .deviceNotEligible:
            "This Mac doesn't support Apple Intelligence, which the reading companion needs."
        case .intelligenceOff:
            "Turn on Apple Intelligence in System Settings to use the reading companion."
        case .modelNotReady:
            "The on-device model is still downloading or preparing. Try again in a few minutes."
        }
    }

    var systemImage: String {
        switch self {
        case .available: "sparkles"
        case .unsupportedOS, .deviceNotEligible: "desktopcomputer.trianglebadge.exclamationmark"
        case .intelligenceOff: "apple.intelligence"
        case .modelNotReady: "arrow.down.circle"
        }
    }

    /// True when the OS can host the companion at all, so its UI should be shown.
    static var isSupportedOS: Bool {
        if #available(macOS 26, *) { true } else { false }
    }

    /// Current state of the on-device model. Only `SystemLanguageModel` (on device) is used;
    /// never a network-backed model.
    static var current: CompanionAvailability {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return .available
            case .unavailable(.deviceNotEligible):
                return .deviceNotEligible
            case .unavailable(.appleIntelligenceNotEnabled):
                return .intelligenceOff
            case .unavailable(.modelNotReady):
                return .modelNotReady
            case .unavailable:
                return .modelNotReady
            }
        }
        #endif
        return .unsupportedOS
    }
}
