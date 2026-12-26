import Foundation
import Synchronization

enum DeskLanguage: String, CaseIterable, Sendable {
    case system
    case chinese = "zh-Hans"
    case english = "en"

    static let key = "SuperSpeakerInterfaceLanguage"
    private static let choice = Mutex<DeskLanguage>(load().resolved())

    static func load(from defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .system
    }

    static var active: Self { choice.withLock { $0 } }

    func resolved(_ preferences: [String] = Locale.preferredLanguages) -> Self {
        guard self == .system else { return self }
        for preference in preferences {
            let language = preference.lowercased().prefix { $0 != "-" && $0 != "_" }
            if language == "zh" { return .chinese }
            if language == "en" { return .english }
        }
        return .english
    }

    func activate(in defaults: UserDefaults) {
        if self == .system { defaults.removeObject(forKey: Self.key) }
        else { defaults.set(rawValue, forKey: Self.key) }
        makeCurrent()
    }

    func makeCurrent() {
        let resolved = resolved()
        Self.choice.withLock { $0 = resolved }
    }

    var title: String {
        switch self {
        case .system: L("跟随系统", "Follow System")
        case .chinese: "简体中文"
        case .english: "English"
        }
    }
}

/// Interface copy only. Speaker names, user labels and transport identifiers
/// are passed through without using their contents as localization keys.
func L(_ chinese: @autoclosure () -> String, _ english: @autoclosure () -> String) -> String {
    DeskLanguage.active == .chinese ? chinese() : english()
}

/// Long-lived receiver state must be rendered in the current language,
/// even if the receiver hasn't reported another change.
struct TVText {
    let chinese: String
    let english: String

    init(_ chinese: String, _ english: String) {
        self.chinese = chinese
        self.english = english
    }

    var localized: String { L(chinese, english) }
}
