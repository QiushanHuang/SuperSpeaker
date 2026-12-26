import Foundation

@main
struct LanguageChecks {
    static func main() {
        let suite = "SuperSpeaker.LanguageChecks." + UUID().uuidString
        let storage = UserDefaults(suiteName: suite)!
        defer { storage.removePersistentDomain(forName: suite) }
        precondition(DeskLanguage.load(from: storage) == .system)
        precondition(DeskLanguage.system.resolved(["zh-Hans-CN", "en"]) == .chinese)
        precondition(DeskLanguage.system.resolved(["fr", "en-GB", "zh-Hant"]) == .english)
        precondition(DeskLanguage.system.resolved(["zh-Hant-TW"]) == .chinese)
        precondition(DeskLanguage.system.resolved(["de"]) == .english)
        let labels = TVText("已暂停", "Paused")
        for choice in [DeskLanguage.english, .chinese, .english] {
            choice.activate(in: storage)
            precondition(DeskLanguage.load(from: storage) == choice)
            precondition(L("你好", "Hello") == (choice == .chinese ? "你好" : "Hello"))
            precondition(Room.portable.transport == (choice == .chinese ? "蓝牙" : "Bluetooth"))
            precondition(labels.localized == (choice == .chinese ? "已暂停" : "Paused"))
        }
        DeskLanguage.system.activate(in: storage)
        precondition(storage.string(forKey: DeskLanguage.key) == nil)
        print("Language preferences, fallback, session updates and TV messages passed")
    }
}
