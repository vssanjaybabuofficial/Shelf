import Foundation

/// Reader settings shared by the Settings window and the PDF view.
enum ReaderPreferences {
    static let animationKey = "pageTurnAnimation"
    static let soundKey = "pageTurnSound"
    static let volumeKey = "pageTurnVolume"
    static let themeKey = "readingTheme"

    static var animatesPageTurns: Bool { UserDefaults.standard.object(forKey: animationKey) as? Bool ?? true }
    static var playsPageTurnSound: Bool { UserDefaults.standard.object(forKey: soundKey) as? Bool ?? true }
    static var soundVolume: Double { UserDefaults.standard.object(forKey: volumeKey) as? Double ?? 0.6 }
}
